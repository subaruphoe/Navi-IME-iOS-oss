import Foundation
import Testing
@testable import NaviCore
import NaviKeyboardUI
import NaviLexiconData

struct ASRConfusionRescorerTests {
    private func makeTestEngine(preset: OrthographyPreset = .common, script: ScriptOutput = .traditional) throws -> NaviLexiconEngine {
        let url = try #require(NaviLexiconData.databaseURL)
        let groups = FunctionWordGroup.load(databaseURL: url)
        var opts = EngineOptions()
        opts.preferredVariants = preset.selections(for: groups)
        opts.script = script
        return try NaviLexiconEngine(
            databaseURL: url,
            t9DatabaseURL: NaviLexiconData.t9DatabaseURL,
            options: opts,
            memory: UserMemoryStore(defaults: nil)
        )
    }

    @Test func glottalCodaDropPenaltyIsLowerThanCrossVowelCheckedConfusion() throws {
        let dropPen = try #require(ASRPhoneticConfusion.syllablePenalty(from: "chi", to: "chiq"))
        let closeCheckedPen = try #require(ASRPhoneticConfusion.syllablePenalty(from: "faeq", to: "feq"))
        let crossVowelCheckedPen = try #require(ASRPhoneticConfusion.syllablePenalty(from: "koq", to: "keq"))
        let distantCheckedPen = try #require(ASRPhoneticConfusion.syllablePenalty(from: "paq", to: "poq"))

        #expect(dropPen < closeCheckedPen)
        #expect(closeCheckedPen < crossVowelCheckedPen)
        #expect(crossVowelCheckedPen < distantCheckedPen)
    }

    @Test func rescuesVoicingAndGlottalDropCompoundsAndPreservesCleanContext() throws {
        let engine = try makeTestEngine(preset: .common, script: .traditional)

        // 1. 清濁混淆成詞：八想 (paeq sian) -> 白相 (baq sian)，並附原字與異寫備選
        let r1 = engine.rescoreASR(units: [
            ASRObservedUnit(text: "侬", prob: 0.96),
            ASRObservedUnit(text: "去", prob: 0.85),
            ASRObservedUnit(text: "八", prob: 0.90),
            ASRObservedUnit(text: "想", prob: 0.89),
            ASRObservedUnit(text: "伐", prob: 0.95),
        ])
        #expect(r1.text == "儂去白相伐")
        let baqSianSeg = try #require(r1.segments.first(where: { $0.text == "白相" }))
        #expect(baqSianSeg.autoCorrected)
        #expect(baqSianSeg.uncertain)
        #expect(baqSianSeg.alternatives.contains(where: { $0.text == "八想" && $0.source == "asr_raw" }))
        #expect(baqSianSeg.alternatives.contains(where: { $0.text == "薄相" && $0.source == "wu_variant" }))

        // 2. 促音脫落成詞：去饭 (chi vae) -> 喫飯 (chiq vae)
        let r2 = engine.rescoreASR(units: [
            ASRObservedUnit(text: "阿拉", prob: 0.95),
            ASRObservedUnit(text: "一道", prob: 0.91),
            ASRObservedUnit(text: "去", prob: 0.74),
            ASRObservedUnit(text: "饭", prob: 0.93),
        ])
        #expect(r2.text == "阿拉一道喫飯")

        // 3. 反事實局部邊際隔離：「伊会」保持不變，「上海盐话」糾正為「上海閒話」
        let r3 = engine.rescoreASR(units: [
            ASRObservedUnit(text: "伊", prob: 0.95),
            ASRObservedUnit(text: "会", prob: 0.90),
            ASRObservedUnit(text: "讲", prob: 0.92),
            ASRObservedUnit(text: "上海", prob: 0.98),
            ASRObservedUnit(text: "盐", prob: 0.76),
            ASRObservedUnit(text: "话", prob: 0.94),
        ])
        #expect(r3.text == "伊會講上海閒話")

        // 4. 通順原句零誤標藍線
        let r4 = engine.rescoreASR(units: [
            ASRObservedUnit(text: "今朝", prob: 0.98),
            ASRObservedUnit(text: "天气", prob: 0.97),
            ASRObservedUnit(text: "老", prob: 0.95),
            ASRObservedUnit(text: "好", prob: 0.96),
        ])
        #expect(r4.text == "今朝天氣老好")
        #expect(r4.segments.allSatisfy { !$0.uncertain })
    }

    @Test func alignsNegationSlotWithOrthographyPreset() throws {
        let commonEngine = try makeTestEngine(preset: .common, script: .traditional)
        let dictEngine = try makeTestEngine(preset: .dictionary, script: .traditional)

        let input = [
            ASRObservedUnit(text: "我", prob: 0.99),
            ASRObservedUnit(text: "法", prob: 0.78),
            ASRObservedUnit(text: "晓得", prob: 0.94),
            ASRObservedUnit(text: "客", prob: 0.81),
            ASRObservedUnit(text: "算", prob: 0.90),
            ASRObservedUnit(text: "伐", prob: 0.92),
        ]

        let resCommon = commonEngine.rescoreASR(units: input)
        let resDict = dictEngine.rescoreASR(units: input)

        // 謂詞前否定槽位強語境：自動糾正為正字法對應之「弗／勿」；
        // 無程度副詞修飾之送氣混淆「客算」保守不強改，改以藍線推薦「合算」！
        #expect(resCommon.text.hasPrefix("我弗曉得"))
        #expect(resDict.text.hasPrefix("我勿曉得"))
        let khaqSoeSeg = try #require(resDict.segments.first(where: { $0.rawText == "客算" }))
        #expect(khaqSoeSeg.uncertain)
        #expect(khaqSoeSeg.text == "合算" || khaqSoeSeg.alternatives.first?.text == "合算")
    }

    @Test func breaksBadBPEBoundariesAndRescuesKeqSoeWithoutSwallowingFinalParticle() throws {
        let engine = try makeTestEngine(preset: .dictionary, script: .traditional)

        // 模擬真實惡劣情況：ASR BPE 錯誤黏連為「頂 / 頂搿 / 算個」，且附帶低機率噪音備選（頂->跌、算->生）
        let units: [ASRObservedUnit] = [
            ASRObservedUnit(text: "我", prob: 0.99),
            ASRObservedUnit(text: "帮", prob: 0.95),
            ASRObservedUnit(text: "侬", prob: 0.97),
            ASRObservedUnit(text: "讲", prob: 0.96),
            ASRObservedUnit(text: "搿", prob: 0.91),
            ASRObservedUnit(text: "块", prob: 0.95),
            ASRObservedUnit(text: "地方", prob: 0.98),
            ASRObservedUnit(text: "是", prob: 0.97),
            ASRObservedUnit(text: "顶", prob: 0.92),
            ASRObservedUnit(text: "顶搿", prob: 0.68, alternatives: [
                ASRCandidateToken(text: "跌个", prob: 0.14),
            ]),
            ASRObservedUnit(text: "算个", prob: 0.72, alternatives: [
                ASRCandidateToken(text: "生个", prob: 0.11),
            ]),
            ASRObservedUnit(text: "。", prob: 0.99),
        ]

        let res = engine.rescoreASR(units: units)
        #expect(res.text == "我幫儂講搿塊地方是頂頂合算个。" || res.text == "我幫儂講搿塊地方是頂頂合算個。")
        #expect(!res.text.contains("迭個"))
        #expect(!res.text.contains("生活"))
        #expect(!res.text.contains("適合"))

        let keqSoeSeg = try #require(res.segments.first(where: { $0.text == "合算" }))
        #expect(keqSoeSeg.autoCorrected)
        #expect(keqSoeSeg.alternatives.contains(where: { $0.text == "格算" }))
        #expect(keqSoeSeg.alternatives.contains(where: { $0.text == "佮算" }))
    }

    @Test func preservesLowConfidenceWuMorphemesAgainstMandarinOvercorrectionAndSurfacesLaonShian() throws {
        let dictEngine = try makeTestEngine(preset: .dictionary, script: .traditional)

        // 模擬 Qwen3-ASR 真實表現：對「儕是」「爺管」給出偏低置信度並附帶普通話近音次選（「只」「圍」），同時將「基本浪向呢」轉寫為「基本上講呢」
        let units: [ASRObservedUnit] = [
            ASRObservedUnit(text: "因爲", prob: 0.96),
            ASRObservedUnit(text: "基本上", prob: 0.84),
            ASRObservedUnit(text: "講", prob: 0.72, alternatives: [
                ASRCandidateToken(text: "向", prob: 0.16),
            ]),
            ASRObservedUnit(text: "呢", prob: 0.94),
            ASRObservedUnit(text: "，", prob: 0.99),
            ASRObservedUnit(text: "伊拉", prob: 0.95),
            ASRObservedUnit(text: "屋裏向", prob: 0.91),
            ASRObservedUnit(text: "物事", prob: 0.89),
            ASRObservedUnit(text: "儕是", prob: 0.38, alternatives: [
                ASRCandidateToken(text: "只是", prob: 0.31),
            ]),
            ASRObservedUnit(text: "交給", prob: 0.93),
            ASRObservedUnit(text: "伊拉", prob: 0.92),
            ASRObservedUnit(text: "伊拉", prob: 0.88),
            ASRObservedUnit(text: "爺", prob: 0.39, alternatives: [
                ASRCandidateToken(text: "圍", prob: 0.29),
            ]),
            ASRObservedUnit(text: "管個", prob: 0.52, alternatives: [
                ASRCandidateToken(text: "觀个", prob: 0.27),
            ]),
            ASRObservedUnit(text: "。", prob: 0.99),
        ]

        let res = dictEngine.rescoreASR(units: units)
        #expect(!res.text.contains("只是"))
        #expect(!res.text.contains("圍觀"))
        #expect(res.text.contains("儕是"))
        #expect(res.text.contains("爺管"))

        // 「基本浪向」應直接自動糾正或作為「基本上講」藍線首選備選浮現
        let hasDirectLaonShian = res.text.contains("基本浪向")
        let hasBlueLineLaonShian = res.segments.contains { seg in
            seg.uncertain && seg.alternatives.contains(where: { $0.text.contains("浪向") })
        }
        #expect(hasDirectLaonShian || hasBlueLineLaonShian)

        // 反例保護：當「講」後接真賓語（「我基本上講上海閒話」）時，絕不可誤改為「基本浪向」
        let transitiveUnits: [ASRObservedUnit] = [
            ASRObservedUnit(text: "我", prob: 0.98),
            ASRObservedUnit(text: "基本上", prob: 0.91),
            ASRObservedUnit(text: "講", prob: 0.88),
            ASRObservedUnit(text: "上海", prob: 0.97),
            ASRObservedUnit(text: "閒話", prob: 0.94),
        ]
        let resTransitive = dictEngine.rescoreASR(units: transitiveUnits)
        #expect(resTransitive.text == "我基本上講上海閒話")
    }

    @MainActor
    @Test func voiceMirrorSessionRewritesHostSpanInPlaceAndDismissesOnTyping() async throws {
        let engine = try makeTestEngine(preset: .common, script: .traditional)
        let buffer = BufferTextOutput(text: "哈囉，")
        let session = InputSession(engine: engine, output: buffer)
        let vm = KeyboardViewModel(session: session)

        vm.finalizeVoiceObservedUnits([
            ASRObservedUnit(text: "侬", prob: 0.96),
            ASRObservedUnit(text: "去", prob: 0.88),
            ASRObservedUnit(text: "八", prob: 0.89),
            ASRObservedUnit(text: "想", prob: 0.89),
            ASRObservedUnit(text: "伐", prob: 0.95),
        ])

        // 等待背景重排回主線程上屏
        for _ in 0..<300 where vm.voiceMirrorSession == nil {
            try await Task.sleep(for: .milliseconds(20))
        }

        #expect(buffer.text == "哈囉，儂去白相伐")
        let mirror = try #require(vm.voiceMirrorSession)
        let baqSianSeg = try #require(mirror.segments.first(where: { $0.text == "白相" }))
        #expect(baqSianSeg.showsBlueUnderline)

        // 點擊藍線替換「白相」→「薄相」，應精準改寫中間詞段並保留句首「哈囉，儂去」與句尾「伐」
        vm.applyVoiceMirrorAlternative(segmentID: baqSianSeg.id, replacementText: "薄相")
        #expect(buffer.text == "哈囉，儂去薄相伐")
        // 替換後藍線依然保留且原詞「白相」自動進入備選列表，可隨時再改回「白相」或換成其他異寫
        let mirrorAfterFirst = try #require(vm.voiceMirrorSession)
        let updatedSeg = try #require(mirrorAfterFirst.segments.first(where: { $0.id == baqSianSeg.id }))
        #expect(updatedSeg.showsBlueUnderline)
        #expect(updatedSeg.alternatives.contains(where: { $0.text == "白相" }))

        vm.applyVoiceMirrorAlternative(segmentID: baqSianSeg.id, replacementText: "白相")
        #expect(buffer.text == "哈囉，儂去白相伐")
        #expect(vm.voiceMirrorSession != nil)

        // 用戶開始按鍵打字時，校對條立即自動收起，且絕不覆蓋剛才上屏的聽寫文字
        vm.handle(.character("n"))
        #expect(vm.voiceMirrorSession == nil)
        #expect(buffer.text.hasPrefix("哈囉，儂去白相伐"))
    }

    @Test func voiceModelRequiredAssetsSizeBoundsMatchRealArtifacts() {
        let actualSizes: [String: Int64] = [
            "runtime/ort.webgpu.min.mjs": 70_742,
            "runtime/ort-wasm-simd-threaded.asyncify.mjs": 53_457,
            "runtime/ort-wasm-simd-threaded.asyncify.wasm": 28_747_738,
            "runtime/transformers.min.js": 587_917,
            "models/qwen3-asr-0.6b-webgpu/processor_config.json": 487,
            "models/qwen3-asr-0.6b-webgpu/tokenizer_config.json": 998,
            "models/qwen3-asr-0.6b-webgpu/tokenizer.json": 11_429_653,
            "models/qwen3-asr-0.6b-webgpu/embed.onnx": 97_239_424,
            "models/qwen3-asr-0.6b-webgpu/audio.onnx": 210_584_567,
            "models/qwen3-asr-0.6b-webgpu/lm/model.onnx": 276_541,
            "models/qwen3-asr-0.6b-webgpu/lm/model.onnx.data": 361_562_112,
        ]
        #expect(VoiceModelManager.requiredAssets.count == actualSizes.count)
        for spec in VoiceModelManager.requiredAssets {
            let real = actualSizes[spec.relativePath] ?? 0
            #expect(real >= spec.minExpectedBytes, "minExpectedBytes too high for \(spec.relativePath)")
            #expect(!spec.mirrorURLs.isEmpty)
            #expect(!spec.mirrorURLs.contains(where: { $0.contains("kasan.noadiah.com/voice") }))
        }
    }

    @Test func voiceAudioProcessorDecodesAndNormalizesGain() throws {
        // 模擬 iOS WebKit getUserMedia 低振幅 16 kHz Int16 語音訊號（峰值 ~600 ≈ -34.7 dBFS）
        let sampleCount = 16_000
        var quietSamples = [Int16](repeating: 0, count: sampleCount)
        for i in 0..<sampleCount {
            let t = Double(i) / 16000.0
            let wave = sin(2.0 * .pi * 240.0 * t) * 0.65 + sin(2.0 * .pi * 1100.0 * t) * 0.35
            quietSamples[i] = Int16((wave * 600.0).rounded())
        }

        let b64Chunk = VoiceAudioProcessor.encodeNormalizedInt16Base64(Array(quietSamples.prefix(683)))
        let decoded = try #require(VoiceAudioProcessor.decodeInt16ChunkAndMeter(base64: b64Chunk))
        #expect(decoded.samples.count == 683)
        #expect(decoded.meter.level > 0.25)

        let norm = VoiceAudioProcessor.normalizeGain(quietSamples)
        #expect(norm.appliedGain > 15.0)
        let boostedPeak = norm.samples16k.map { abs(Int($0)) }.max() ?? 0
        #expect(boostedPeak >= 16_000 && boostedPeak <= 32_767)
    }
}
