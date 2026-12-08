import NaviCore
import SwiftUI

#if canImport(AVFoundation)
import AVFoundation
#endif
#if canImport(UIKit)
import UIKit
#endif

/// 設定頁「輸入 → 語音輸入」摘要列。
struct VoiceInputSummaryRow: View {
    let script: ScriptOutput
    @AppStorage(NaviSettingsKey.voiceInputEnabled, store: NaviSettingsStore.defaults)
    private var voiceEnabled = false
    private var modelManager: VoiceModelManager { VoiceModelManager.shared }

    private func t(_ key: String) -> String {
        NaviI18n.text(key, script: script)
    }

    private var statusText: String {
        switch modelManager.state {
        case .downloading:
            return t("扗許下載")
        case .installed:
            return voiceEnabled ? t("準備好仔") : t("嘸沒開啓")
        case .notInstalled, .failed:
            return t("嘸沒下載")
        }
    }

    var body: some View {
        LabeledContent(t("增強語音輸入"), value: statusText)
            .onAppear {
                modelManager.refreshState()
            }
    }
}

/// 增強語音輸入設定與 `Qwen3-ASR-0.6B (WebGPU)` 離線模型管理頁。
struct VoiceInputSettingsView: View {
    let script: ScriptOutput

    @AppStorage(NaviSettingsKey.voiceInputEnabled, store: NaviSettingsStore.defaults)
    private var voiceInputEnabled = false
    @AppStorage(NaviSettingsKey.voiceTouchRadiusThreshold, store: NaviSettingsStore.defaults)
    private var touchRadiusThreshold: Double = 30.0
    @State private var micPermissionState: MicPermissionStatus = .undetermined
    @State private var debugLogText: String = ""
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    private var modelManager: VoiceModelManager { VoiceModelManager.shared }

    enum MicPermissionStatus {
        case undetermined
        case granted
        case denied
    }

    private func t(_ key: String) -> String {
        NaviI18n.text(key, script: script)
    }

    private func formatMegabytes(_ bytes: Int64) -> String {
        let mb = Double(bytes) / 1_000_000.0
        return String(format: "%.0f MB", mb)
    }

    var body: some View {
        Form {
            Section {
                Toggle(t("大面積指腹撳牢講閑話"), isOn: $voiceInputEnabled)
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(t("大拇指指腹撳牢鍵盤就好開始聽寫；轉好仔之後好扗候選欄揀別它寫法。"))
                    Text(t("假使弗去用增強語音輸入，儂好繼續使用 iOS 个上海閑話「聽寫」來語音輸入。"))
                }
            }

            Section {
                HStack {
                    Label(t("麥克風權限"), systemImage: "mic.fill")
                    Spacer()
                    switch micPermissionState {
                    case .granted:
                        Text(t("已授權"))
                            .foregroundStyle(.secondary)
                    case .undetermined:
                        Button(t("未授權（點此開啓）")) {
                            requestMicrophoneAccess()
                        }
                    case .denied:
                        Button(t("前往系統設定開啓")) {
                            #if canImport(UIKit)
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                openURL(url)
                            }
                            #endif
                        }
                    }
                }
            }

            Section {
                VoiceModelDownloadRows(script: script)
            } header: {
                Text(t("本地語音模型"))
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(t("增強語音輸入由千問開源模型 Qwen3-ASR 提供，儂會得需要下載模型。"))
                    Text(t("模型完全扗手機本地運行，語音弗會得上傳；需要同時辰光開啓鍵盤「允許完整取用」搭麥克風權限。"))
                }
            }

            Section {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(t("指腹觸發面積門檻"))
                        Spacer()
                        Text("\(Int(touchRadiusThreshold.rounded())) pt")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    Slider(value: $touchRadiusThreshold, in: 22...42, step: 1)
                }
                if abs(touchRadiusThreshold - 30.0) >= 0.5 {
                    Button(t("恢復預設（30pt）")) {
                        touchRadiusThreshold = 30.0
                    }
                }
            }

            Section {
                HStack(spacing: 14) {
                    Button {
                        debugLogText = VoiceDebugLogger.readLog()
                    } label: {
                        Label("刷新", systemImage: "arrow.clockwise")
                    }
                    Spacer()
                    Button {
                        let latest = VoiceDebugLogger.readLog()
                        debugLogText = latest
                        #if canImport(UIKit)
                        UIPasteboard.general.string = latest
                        #endif
                    } label: {
                        Label(t("複製"), systemImage: "doc.on.doc")
                    }
                    Button(role: .destructive) {
                        VoiceDebugLogger.clear()
                        debugLogText = "（已清空）"
                    } label: {
                        Label(t("揩脫"), systemImage: "trash")
                    }
                }
                .buttonStyle(.borderless)
                .font(.footnote.weight(.medium))

                ScrollView(.vertical) {
                    Text(debugLogText)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minHeight: 120, maxHeight: 240)
            } header: {
                Text("Debug Log")
            }
        }
        .navigationTitle(t("增強語音輸入"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .onAppear {
            modelManager.refreshState()
            refreshMicrophoneStatus()
            debugLogText = VoiceDebugLogger.readLog()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                modelManager.refreshState()
                refreshMicrophoneStatus()
                debugLogText = VoiceDebugLogger.readLog()
            }
        }
    }

    private func refreshMicrophoneStatus() {
        #if canImport(AVFoundation) && os(iOS)
        switch AVAudioApplication.shared.recordPermission {
        case .granted:
            micPermissionState = .granted
        case .denied:
            micPermissionState = .denied
        case .undetermined:
            micPermissionState = .undetermined
        @unknown default:
            micPermissionState = .undetermined
        }
        #else
        micPermissionState = .granted
        #endif
    }

    private func requestMicrophoneAccess() {
        #if canImport(AVFoundation) && os(iOS)
        Task { @MainActor in
            _ = await AVAudioApplication.requestRecordPermission()
            refreshMicrophoneStatus()
        }
        #endif
    }
}

/// 可在設定頁與引導頁共用的 `Qwen3-ASR-0.6B (WebGPU)` 模型下載狀態與操作列。
struct VoiceModelDownloadRows: View {
    let script: ScriptOutput

    private var modelManager: VoiceModelManager { VoiceModelManager.shared }

    private func t(_ key: String) -> String {
        NaviI18n.text(key, script: script)
    }

    private func formatMegabytes(_ bytes: Int64) -> String {
        String(format: "%.0f MB", Double(bytes) / 1_000_000.0)
    }

    var body: some View {
        switch modelManager.state {
        case .notInstalled:
            Button {
                modelManager.startDownload()
            } label: {
                HStack {
                    Label("\(t("下載本地語音模型")) (~678 MB)", systemImage: "arrow.down.circle.fill")
                    Spacer()
                }
            }

        case .downloading(let done, let total, let currentFile):
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("\(t("扗許下載")) · \(currentFile)")
                        .font(.subheadline.weight(.medium))
                    Spacer()
                    Text("\(formatMegabytes(done)) / \(formatMegabytes(total))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                ProgressView(value: Double(done), total: Double(max(total, 1)))
            }
            .padding(.vertical, 4)

            Button(role: .destructive) {
                modelManager.cancelDownload()
            } label: {
                Text(t("取消下載"))
            }

        case .installed(let totalBytes):
            HStack {
                Label("Qwen3-ASR-0.6B (WebGPU)", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.primary)
                Spacer()
                Text("\(t("準備好仔")) · \(formatMegabytes(totalBytes))")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Button(role: .destructive) {
                modelManager.deleteInstalledModel()
            } label: {
                Label(t("刪脫語音模型"), systemImage: "trash")
            }

        case .failed(let message):
            VStack(alignment: .leading, spacing: 6) {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(.red)
                Button {
                    modelManager.startDownload()
                } label: {
                    Label("\(t("下載本地語音模型")) (~678 MB)", systemImage: "arrow.clockwise.circle.fill")
                }
            }
        }
    }
}
