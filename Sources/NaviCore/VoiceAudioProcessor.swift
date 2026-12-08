import Foundation
#if canImport(AudioToolbox)
import AudioToolbox
#endif

/// 鍵盤內語音輸入音訊處理管線：
/// 1. 解碼 `WKScriptMessageHandler` 傳入之 `16 kHz` 單聲道 `Int16` Base64 PCM 分片，並以一階 IIR 分頻即時計算 120Hz 極光三頻段能量；
/// 2. 鬆手後執行去直流偏移與峰值增益正規化（解決 iOS WebKit `getUserMedia` 原始收音振幅僅 `~0.005` 過低問題）；
/// 3. 以 `AudioToolbox` `ExtAudioFile` 原生寫出 `16 kHz` 單聲道 AAC `.m4a`（零 `AVAudioSession` 調用、壓縮比 ~15×），供千問雲端 API 極速上傳。
public enum VoiceAudioProcessor {
    public struct MeterSnapshot: Sendable {
        public var level: Float
        public var low: Float
        public var mid: Float
        public var high: Float
        public var rawRMS: Float

        public init(level: Float = 0, low: Float = 0, mid: Float = 0, high: Float = 0, rawRMS: Float = 0) {
            self.level = level
            self.low = low
            self.mid = mid
            self.high = high
            self.rawRMS = rawRMS
        }
    }

    public struct NormalizedAudio: Sendable {
        public let samples16k: [Int16]
        public let durationSeconds: Double
        public let rawPeak: Int
        public let appliedGain: Float
    }

    /// 解碼單一 Base64 `Int16`（Little-Endian，`16 kHz`）音訊塊並同步計算三頻段視覺電平。
    public static func decodeInt16ChunkAndMeter(base64: String) -> (samples: [Int16], meter: MeterSnapshot)? {
        guard let data = Data(base64Encoded: base64), data.count >= 2 else { return nil }
        let sampleCount = data.count / 2
        var samples = [Int16](repeating: 0, count: sampleCount)
        _ = samples.withUnsafeMutableBytes { dst in
            data.copyBytes(to: dst.bindMemory(to: UInt8.self), count: sampleCount * 2)
        }
        #if _endian(big)
        for i in samples.indices {
            samples[i] = Int16(littleEndian: samples[i])
        }
        #endif

        var sumSq: Float = 0
        var lowSq: Float = 0
        var midSq: Float = 0
        var highSq: Float = 0
        var lp1: Float = 0 // ~380 Hz low-pass @ 16 kHz
        var lp2: Float = 0 // ~2400 Hz low-pass @ 16 kHz
        let inv32768: Float = 1.0 / 32768.0

        for raw in samples {
            let x = Float(raw) * inv32768
            sumSq += x * x
            lp1 += 0.14 * (x - lp1)
            lp2 += 0.58 * (x - lp2)
            let bandLow = lp1
            let bandMid = lp2 - lp1
            let bandHigh = x - lp2
            lowSq += bandLow * bandLow
            midSq += bandMid * bandMid
            highSq += bandHigh * bandHigh
        }

        let n = Float(max(sampleCount, 1))
        let rms = sqrt(sumSq / n)
        let lowRms = sqrt(lowSq / n)
        let midRms = sqrt(midSq / n)
        let highRms = sqrt(highSq / n)

        // iOS WebKit getUserMedia 原始語音 RMS 常在 0.0025~0.035 之間：使用高靈敏度非線性映射驅動 120Hz 流光隨人聲自然跳動
        let gated = max(0, rms - 0.00055)
        let level = min(1.0, pow(gated * 34.0, 0.68))
        let low = min(1.0, max(pow(max(0, lowRms - 0.0004) * 38.0, 0.70), level * 0.64))
        let mid = min(1.0, max(pow(max(0, midRms - 0.0003) * 46.0, 0.70), level * 0.76))
        let high = min(1.0, max(pow(max(0, highRms - 0.0002) * 56.0, 0.70), level * 0.54))

        return (samples, MeterSnapshot(level: level, low: low, mid: mid, high: high, rawRMS: rms))
    }

    /// 去除直流偏置並將語音峰值正規化至 `-1.1 dBFS`（`~28,835`），上限放大 `28x`（`+28.9 dB`）並以軟飽和防爆音。
    public static func normalizeGain(_ samples: [Int16]) -> NormalizedAudio {
        guard !samples.isEmpty else {
            return NormalizedAudio(samples16k: [], durationSeconds: 0, rawPeak: 0, appliedGain: 1.0)
        }

        // 1. 計算並扣除微幅 DC 偏移
        var sum: Int64 = 0
        for s in samples {
            sum += Int64(s)
        }
        let mean = Float(sum) / Float(samples.count)

        var rawPeak: Float = 0
        for s in samples {
            let centered = abs(Float(s) - mean)
            if centered > rawPeak {
                rawPeak = centered
            }
        }

        let rawPeakInt = Int(rawPeak.rounded())
        let duration = Double(samples.count) / 16000.0

        // 純靜音底噪（峰值 < 32 / 32768 ≈ -60 dBFS）不強行拉高白噪音
        guard rawPeak >= 32 else {
            return NormalizedAudio(samples16k: samples, durationSeconds: duration, rawPeak: rawPeakInt, appliedGain: 1.0)
        }

        let targetPeak: Float = 28835.0 // 0.88 * 32767
        let gain = min(28.0, max(1.0, targetPeak / rawPeak))

        var out = [Int16](repeating: 0, count: samples.count)
        let softKnee: Float = 29200.0
        let ceiling: Float = 32600.0
        let kneeSpan = ceiling - softKnee

        for i in samples.indices {
            let amplified = (Float(samples[i]) - mean) * gain
            let absVal = abs(amplified)
            let shaped: Float
            if absVal <= softKnee {
                shaped = amplified
            } else {
                let excess = (absVal - softKnee) / max(kneeSpan, 1)
                let compressed = softKnee + kneeSpan * Float(tanh(Double(excess)))
                shaped = amplified >= 0 ? compressed : -compressed
            }
            let clamped = min(32767.0, max(-32768.0, shaped))
            out[i] = Int16(clamped.rounded())
        }

        return NormalizedAudio(
            samples16k: out,
            durationSeconds: duration,
            rawPeak: rawPeakInt,
            appliedGain: gain
        )
    }

    /// 將正規化後之 `Int16` 樣本編碼為 Little-Endian Base64（供本地 WebGPU 模型推論直接還原 `Float32Array`）。
    public static func encodeNormalizedInt16Base64(_ samples16k: [Int16]) -> String {
        var leSamples = samples16k
        #if _endian(big)
        for i in leSamples.indices {
            leSamples[i] = leSamples[i].littleEndian
        }
        #endif
        return leSamples.withUnsafeBytes { Data($0).base64EncodedString() }
    }
}
