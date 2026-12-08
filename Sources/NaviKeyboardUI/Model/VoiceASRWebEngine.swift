import Foundation
import NaviCore
import Network

#if canImport(UIKit) && canImport(WebKit) && !os(watchOS)
#if canImport(AVFoundation)
import AVFoundation
#endif
import UIKit
import WebKit

/// 僅綁定於 `127.0.0.1:<動態埠>` 的極輕量零拷貝檔案伺服器。
///
/// - 搭配 `Info.plist` `NSAllowsLocalNetworking = YES` 提供符合 W3C Secure Context 的 `http://127.0.0.1` WebGPU 與 `getUserMedia` 執行環境；
/// - 以 `FileHandle` `256KB` 分塊串流 App Group 內的 `201MB / 345MB` 權重檔，並於結尾送出標準 TCP `FIN`（等待對端 WebKit 讀完緩衝區送回 EOF 後才關閉），徹底杜絕 `NWConnection.cancel()` 提前送出 TCP `RST` 截斷權重導致 ONNX `Can't create a session (ERROR_CODE: 6)`。
final class LocalASRResourceServer: @unchecked Sendable {
    private let queue = DispatchQueue(label: "org.noadiah.navi.open.asr-loopback", qos: .userInitiated)
    private var listener: NWListener?
    private(set) var port: UInt16 = 0
    private let appGroupModelRoot: URL

    init(modelRoot: URL = VoiceModelManager.defaultRootDirectoryURL()) {
        self.appGroupModelRoot = modelRoot
    }

    func start() async throws -> UInt16 {
        if port != 0, listener != nil {
            return port
        }
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)

        let nwListener = try NWListener(using: params)
        self.listener = nwListener

        nwListener.newConnectionHandler = { [weak self] conn in
            self?.handleConnection(conn)
        }

        return try await withCheckedThrowingContinuation { (cont: CheckedContinuation<UInt16, Error>) in
            final class OnceBox: @unchecked Sendable { var resumed = false }
            let box = OnceBox()
            nwListener.stateUpdateHandler = { [weak self] state in
                switch state {
                case .ready:
                    if !box.resumed, let assigned = nwListener.port?.rawValue, assigned != 0 {
                        box.resumed = true
                        self?.port = assigned
                        cont.resume(returning: assigned)
                    }
                case .failed(let err):
                    if !box.resumed {
                        box.resumed = true
                        cont.resume(throwing: err)
                    }
                case .cancelled:
                    if !box.resumed {
                        box.resumed = true
                        cont.resume(throwing: CancellationError())
                    }
                default:
                    break
                }
            }
            nwListener.start(queue: queue)
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        port = 0
    }

    private func handleConnection(_ conn: NWConnection) {
        conn.start(queue: queue)
        receiveHTTPHeader(on: conn, accumulated: Data())
    }

    /// 優雅結束 HTTP/1.1 回應：先發送 `isComplete: true`（TCP `FIN`），待對端 `com.apple.WebKit.Networking` 排空核心接收緩衝區並關閉連線後再 `cancel()`，絕不發送 TCP `RST` 截斷大型權重檔尾端。
    private func finishConnection(_ conn: NWConnection) {
        conn.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in
            conn.receive(minimumIncompleteLength: 1, maximumLength: 1024) { _, _, _, _ in
                conn.cancel()
            }
        })
        queue.asyncAfter(deadline: .now() + 5.0) {
            conn.cancel()
        }
    }

    private func receiveHTTPHeader(on conn: NWConnection, accumulated: Data) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, isComplete, error in
            guard let self else {
                conn.cancel()
                return
            }
            if error != nil {
                conn.cancel()
                return
            }
            var buffer = accumulated
            if let data, !data.isEmpty {
                buffer.append(data)
            }
            let delimiter = Data("\r\n\r\n".utf8)
            if let range = buffer.range(of: delimiter) {
                let headerData = buffer.subdata(in: 0..<range.lowerBound)
                self.respondToRequest(headerData: headerData, on: conn)
            } else if isComplete || buffer.count > 65_536 {
                conn.cancel()
            } else {
                self.receiveHTTPHeader(on: conn, accumulated: buffer)
            }
        }
    }

    private func respondToRequest(headerData: Data, on conn: NWConnection) {
        guard let headerStr = String(data: headerData, encoding: .utf8) else {
            conn.cancel()
            return
        }
        let lines = headerStr.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else {
            conn.cancel()
            return
        }
        let parts = requestLine.split(separator: " ")
        guard parts.count >= 2 else {
            conn.cancel()
            return
        }
        let method = String(parts[0]).uppercased()
        let rawTarget = String(parts[1])
        let cleanPath = (rawTarget.split(separator: "?").first.map(String.init) ?? rawTarget)
            .removingPercentEncoding ?? rawTarget

        if (method == "GET" || method == "HEAD") && cleanPath == "/capture" {
            let body = Data(VoiceASRWebEngine.inlineCaptureHTML.utf8)
            let hdr = [
                "HTTP/1.1 200 OK",
                "Content-Type: text/html; charset=utf-8",
                "Content-Length: \(body.count)",
                "Cache-Control: no-store",
                "Connection: close",
                "\r\n",
            ].joined(separator: "\r\n")
            let payload = method == "HEAD" ? Data(hdr.utf8) : (Data(hdr.utf8) + body)
            conn.send(content: payload, completion: .contentProcessed { [weak self] _ in
                self?.finishConnection(conn)
            })
            return
        }

        guard method == "GET" || method == "HEAD",
              !cleanPath.contains(".."),
              let fileURL = resolveLocalFile(for: cleanPath),
              FileManager.default.fileExists(atPath: fileURL.resolvingSymlinksInPath().path) else {
            let body = Data("Not Found".utf8)
            let hdr = "HTTP/1.1 404 Not Found\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
            conn.send(content: Data(hdr.utf8) + body, completion: .contentProcessed { [weak self] _ in
                self?.finishConnection(conn)
            })
            return
        }

        let resolvedURL = fileURL.resolvingSymlinksInPath()
        let fileSize: Int64 = (try? FileManager.default.attributesOfItem(atPath: resolvedURL.path)[.size] as? NSNumber)?.int64Value ?? 0
        let mime = Self.mimeType(for: resolvedURL.pathExtension)

        var rangeHeader: String?
        for line in lines.dropFirst() {
            if line.lowercased().hasPrefix("range:") {
                rangeHeader = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
                break
            }
        }

        if let rangeStr = rangeHeader,
           rangeStr.hasPrefix("bytes="),
           fileSize > 0 {
            let spec = rangeStr.dropFirst(6).split(separator: "-", omittingEmptySubsequences: false)
            let start = (spec.first.flatMap { Int64($0) }) ?? 0
            let end = (spec.count > 1 && !spec[1].isEmpty ? Int64(spec[1]) : nil) ?? (fileSize - 1)
            let clampedEnd = min(end, fileSize - 1)
            guard start >= 0, start <= clampedEnd else {
                let hdr = "HTTP/1.1 416 Range Not Satisfiable\r\nContent-Range: bytes */\(fileSize)\r\nConnection: close\r\n\r\n"
                conn.send(content: Data(hdr.utf8), completion: .contentProcessed { [weak self] _ in
                    self?.finishConnection(conn)
                })
                return
            }
            let length = clampedEnd - start + 1
            let hdr = [
                "HTTP/1.1 206 Partial Content",
                "Content-Type: \(mime)",
                "Content-Length: \(length)",
                "Content-Range: bytes \(start)-\(clampedEnd)/\(fileSize)",
                "Accept-Ranges: bytes",
                "Cache-Control: no-store",
                "Connection: close",
                "\r\n",
            ].joined(separator: "\r\n")

            conn.send(content: Data(hdr.utf8), completion: .contentProcessed { [weak self] err in
                guard let self else {
                    conn.cancel()
                    return
                }
                if err != nil {
                    conn.cancel()
                    return
                }
                if method == "HEAD" {
                    self.finishConnection(conn)
                    return
                }
                self.streamFileRange(url: resolvedURL, offset: UInt64(start), remaining: length, on: conn)
            })
            return
        }

        let hdr = [
            "HTTP/1.1 200 OK",
            "Content-Type: \(mime)",
            "Content-Length: \(fileSize)",
            "Accept-Ranges: bytes",
            "Cache-Control: no-store",
            "Connection: close",
            "\r\n",
        ].joined(separator: "\r\n")

        conn.send(content: Data(hdr.utf8), completion: .contentProcessed { [weak self] err in
            guard let self else {
                conn.cancel()
                return
            }
            if err != nil {
                conn.cancel()
                return
            }
            if method == "HEAD" || fileSize == 0 {
                self.finishConnection(conn)
                return
            }
            self.streamFileRange(url: resolvedURL, offset: 0, remaining: fileSize, on: conn)
        })
    }

    private func streamFileRange(url: URL, offset: UInt64, remaining: Int64, on conn: NWConnection) {
        guard let handle = try? FileHandle(forReadingFrom: url) else {
            conn.cancel()
            return
        }
        try? handle.seek(toOffset: offset)
        sendNextChunk(handle: handle, remaining: remaining, on: conn)
    }

    private func sendNextChunk(handle: FileHandle, remaining: Int64, on conn: NWConnection) {
        guard remaining > 0 else {
            try? handle.close()
            finishConnection(conn)
            return
        }
        let chunkLen = Int(min(262_144, remaining))
        let chunkData: Data? = autoreleasepool {
            try? handle.read(upToCount: chunkLen)
        }
        guard let data = chunkData, !data.isEmpty else {
            try? handle.close()
            finishConnection(conn)
            return
        }
        let nextRem = remaining - Int64(data.count)
        conn.send(content: data, completion: .contentProcessed { [weak self] err in
            guard let self, err == nil else {
                try? handle.close()
                conn.cancel()
                return
            }
            self.sendNextChunk(handle: handle, remaining: nextRem, on: conn)
        })
    }

    private func resolveLocalFile(for path: String) -> URL? {
        if path == "/" || path == "/worker/asr_worker.html" {
            return Bundle.module.url(forResource: "asr_worker", withExtension: "html")
                ?? Bundle.module.url(forResource: "asr_worker", withExtension: "html", subdirectory: "ASRWorker")
        }
        if path.hasPrefix("/worker/") {
            let file = String(path.dropFirst("/worker/".count))
            let ns = file as NSString
            let name = ns.deletingPathExtension
            let ext = ns.pathExtension
            return Bundle.module.url(forResource: name, withExtension: ext)
                ?? Bundle.module.url(forResource: name, withExtension: ext, subdirectory: "ASRWorker")
        }
        if path.hasPrefix("/runtime/") || path.hasPrefix("/models/") {
            let rel = String(path.dropFirst(1))
            return appGroupModelRoot.appendingPathComponent(rel)
        }
        return nil
    }

    private static func mimeType(for ext: String) -> String {
        switch ext.lowercased() {
        case "html": "text/html; charset=utf-8"
        case "js", "mjs": "text/javascript; charset=utf-8"
        case "json": "application/json; charset=utf-8"
        case "wasm": "application/wasm"
        case "onnx", "data": "application/octet-stream"
        default: "application/octet-stream"
        }
    }
}

/// 鍵盤內語音輸入引擎：
/// 1. **收音平面（`captureWebView`）**：隱藏 `1×1 pt` `WKWebView`（`alpha = 0.01`，無觸控互動，`websiteDataStore = .nonPersistent()`，`allowsInlineMediaPlayback = true`，`mediaTypesRequiringUserActionForPlayback = []`），
///    於鍵盤出現時預載入 `https://keyboard-dictation.invalid/` 內嵌頁並保持置頂無遮擋；
///    呼叫 `getUserMedia`（單聲道、`autoGainControl: true`，失敗時自動降級重試 `{ audio: true }`）與 `ScriptProcessor` 即時降採樣為 `16 kHz Int16`，將 Base64 音訊塊送回 `WKScriptMessageHandler`；
///    內建 `1.6 秒` 鍵盤內無感自癒重建重試機制，全程絕不外跳至主 App。
/// 2. **識別平面**：鬆手後立即關閉麥克風，於 Swift 端正規化音量增益：
///    - **本地模式（開源版唯一路徑）**：將增益正規化後之 `16 kHz Int16` Base64 送入獨立無音訊之 `localWebView` WebGPU 推論（`audio.onnx` 按需分段釋放防 Jetsam OOM）。
@MainActor
public final class VoiceASRWebEngine: NSObject {
    public struct AudioMeterFrame: Sendable {
        public var level: Float
        public var low: Float
        public var mid: Float
        public var high: Float

        public init(level: Float = 0, low: Float = 0, mid: Float = 0, high: Float = 0) {
            self.level = level
            self.low = low
            self.mid = mid
            self.high = high
        }
    }

    public enum StartFailureKind: Sendable {
        case micPermissionDenied
        case micBusyInCall
        case workerUnavailable(String)
    }

    private static let captureBaseURL = URL(string: "https://keyboard-dictation.invalid/")!

    /// 讀取系統麥克風授權狀態（純唯讀查詢，絕不啟動鍵盤擴展被禁用的 `AVAudioSession.setActive`）。
    public static var isRecordPermissionGranted: Bool {
        #if canImport(AVFoundation)
        if #available(iOS 17.0, *) {
            return AVAudioApplication.shared.recordPermission == .granted
        } else {
            return AVAudioSession.sharedInstance().recordPermission == .granted
        }
        #else
        return false
        #endif
    }

    public var onAudioFrame: ((AudioMeterFrame) -> Void)?
    public var onLoadProgress: ((String) -> Void)?
    public var onModelLoaded: (() -> Void)?
    public var onRecordingStarted: (() -> Void)?
    public var onStartFailure: ((StartFailureKind) -> Void)?
    public var onPartialTranscript: ((String, String) -> Void)?
    public var onFinalUnits: (([ASRObservedUnit]) -> Void)?
    public var onError: ((String) -> Void)?
    public var onAudioSessionReleased: (() -> Void)?

    // MARK: - Capture Plane (Ephemeral Inline HTTPS 1x1 WKWebView — Zero WebView During Normal Typing)
    public private(set) var captureWebView: WKWebView?
    private weak var hostContainerView: UIView?
    public private(set) var isCapturePageReady = false
    private var isBootingCapturePage = false
    private var pendingCaptureStartID: Int?
    private var hasReportedStartedForCurrentUtterance = false
    private var lastPermissionGrantUptime: TimeInterval = 0
    private var lastMicLiveUptime: TimeInterval = 0
    private var startWatchdogTask: Task<Void, Never>?
    private var prewarmIdleCleanupTask: Task<Void, Never>?
    private var heartbeatTimer: Timer?
    private var capturedSamples16k: [Int16] = []
    private var waitingForCaptureStopBeforeFinalize = false

    // MARK: - Local WebGPU Inference Plane (Two-Stage Isolated Ephemeral Processes)
    private enum PendingLocalJob {
        case stage1Encode(id: Int, pcmBase64: String)
        case stage2Decode(id: Int, embedsBase64: String, audioLen: Int, audioSec: Double)
    }

    private let server = LocalASRResourceServer()
    private var localWebView: WKWebView?
    public private(set) var isLocalWorkerBooted = false
    private var isBootingLocalWorker = false
    public private(set) var isModelLoaded = false
    private var pendingLocalJob: PendingLocalJob?

    // Backwards-compatible alias for host view attachment
    public var webView: WKWebView? { captureWebView }
    public private(set) var isMicRecording = false

    private var currentUtteranceID: Int = 0

    private final class WeakScriptProxy: NSObject, WKScriptMessageHandler {
        enum Channel { case capture, localASR }
        weak var target: VoiceASRWebEngine?
        let channel: Channel
        init(target: VoiceASRWebEngine, channel: Channel) {
            self.target = target
            self.channel = channel
        }
        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            let body = message.body
            let ch = channel
            Task { @MainActor [weak target] in
                guard let target else { return }
                switch ch {
                case .capture:
                    target.handleCaptureMessage(body)
                case .localASR:
                    target.handleLocalASRMessage(body)
                }
            }
        }
    }

    public override init() {
        super.init()
    }

    // MARK: - On-Demand Prewarm & Host Attachment

    public func registerHostContainerView(_ hostView: UIView) {
        hostContainerView = hostView
    }

    /// 僅在單指大面積指腹按下達標（`voiceAreaReached`）的 `330ms` 蓄力視窗內按需預熱 `1×1 pt` 收音頁；
    /// 平時正常指尖敲擊打字期間 `captureWebView == nil`，零 WebKit 進程、零 `mediaserverd` 音訊會話佔用、零震動與按鍵音延遲！
    public func prewarmCaptureForThumbHold() {
        guard Self.isRecordPermissionGranted else { return }
        prewarmIdleCleanupTask?.cancel()
        prewarmIdleCleanupTask = nil
        let wv = ensureHostWebView()
        if let host = hostContainerView {
            if wv.superview !== host {
                host.addSubview(wv)
            }
            host.bringSubviewToFront(wv)
        }
    }

    /// 若指腹未滿 `330ms` 即抬起（普通大拇指快敲單鍵），於短暫靜置後自動回收預熱之 `WKWebView`，確保正常打字零殘留。
    public func scheduleIdleCaptureCleanupIfUnused() {
        guard !isMicRecording, pendingCaptureStartID == nil, startWatchdogTask == nil else { return }
        prewarmIdleCleanupTask?.cancel()
        prewarmIdleCleanupTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled,
                  let self,
                  !self.isMicRecording,
                  self.pendingCaptureStartID == nil,
                  self.startWatchdogTask == nil,
                  !self.waitingForCaptureStopBeforeFinalize else { return }
            self.teardownCaptureWebView()
        }
    }

    @discardableResult
    public func ensureHostWebView() -> WKWebView {
        if let existing = captureWebView {
            if !isCapturePageReady && !isBootingCapturePage {
                loadInlineCapturePage(into: existing)
            }
            return existing
        }

        let config = WKWebViewConfiguration()
        config.allowsInlineMediaPlayback = true
        config.mediaTypesRequiringUserActionForPlayback = []
        config.websiteDataStore = .nonPersistent()
        let contentController = WKUserContentController()
        contentController.add(WeakScriptProxy(target: self, channel: .capture), name: "naviCapture")
        config.userContentController = contentController

        let wv = WKWebView(frame: CGRect(x: 0, y: 0, width: 1, height: 1), configuration: config)
        wv.isOpaque = false
        wv.backgroundColor = .clear
        wv.scrollView.backgroundColor = .clear
        wv.alpha = 0.01
        wv.isUserInteractionEnabled = false
        wv.accessibilityElementsHidden = true
        wv.uiDelegate = self
        wv.navigationDelegate = self
        self.captureWebView = wv

        loadInlineCapturePage(into: wv)
        return wv
    }

    private func loadInlineCapturePage(into wv: WKWebView) {
        isBootingCapturePage = true
        isCapturePageReady = false
        wv.loadHTMLString(Self.inlineCaptureHTML, baseURL: Self.captureBaseURL)
    }

    public func attachWebViewIfUnparented(into hostView: UIView) {
        hostContainerView = hostView
        guard let wv = captureWebView else { return }
        if wv.superview !== hostView {
            hostView.addSubview(wv)
        }
        hostView.bringSubviewToFront(wv)
        if let lwv = localWebView, lwv.superview == nil {
            hostView.insertSubview(lwv, at: 0)
        }
    }

    /// 收音結束或中止時立即強制釋放 WebKit C++ 底層麥克風／媒體播放會話並銷毀 `captureWebView`：
    /// 透過 `setMediaCaptureState(.none)` 與 `setAllMediaPlaybackSuspended(true)` 命 `com.apple.WebKit.GPU` 瞬時關閉 `PlayAndRecord` VoiceProcessingIO，
    /// 隨後通知 `HapticKeyFeedback` 重置 Taptic Engine 產生器，確保語音後第 1 顆按鍵震動與音效 100% 恢復原生零延遲！
    private func teardownCaptureWebView(notifyAudioReleased: Bool = true) {
        prewarmIdleCleanupTask?.cancel()
        prewarmIdleCleanupTask = nil
        stopCaptureHeartbeat()
        isCapturePageReady = false
        isBootingCapturePage = false
        guard let old = captureWebView else { return }
        captureWebView = nil

        old.configuration.userContentController.removeScriptMessageHandler(forName: "naviCapture")
        old.uiDelegate = nil
        old.navigationDelegate = nil
        old.evaluateJavaScript("window.naviStopCapture && window.naviStopCapture(0); 0", completionHandler: nil)

        if #available(iOS 15.0, *) {
            old.setMicrophoneCaptureState(.none) {}
            old.pauseAllMediaPlayback {
                old.setAllMediaPlaybackSuspended(true) {
                    old.stopLoading()
                    old.loadHTMLString("", baseURL: nil)
                    old.removeFromSuperview()
                }
            }
        } else {
            old.stopLoading()
            old.loadHTMLString("", baseURL: nil)
            old.removeFromSuperview()
        }

        if notifyAudioReleased {
            let callback = onAudioSessionReleased
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(90))
                callback?()
            }
        }
    }

    /// 鍵盤內無感自癒重建收音 `WKWebView` 並立即重試當前錄音請求（絕不跳離宿主 App）。
    private func recreateCaptureWebViewAndRetry(utteranceID: Int) {
        guard currentUtteranceID == utteranceID, !hasReportedStartedForCurrentUtterance else { return }
        teardownCaptureWebView(notifyAudioReleased: false)
        pendingCaptureStartID = utteranceID
        let fresh = ensureHostWebView()
        if let host = hostContainerView {
            host.addSubview(fresh)
            host.bringSubviewToFront(fresh)
        }
    }

    private func startCaptureHeartbeat() {
        heartbeatTimer?.invalidate()
        heartbeatTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.captureWebView?.evaluateJavaScript("window.captureHeartbeat && window.captureHeartbeat(); 0", completionHandler: nil)
            }
        }
    }

    private func stopCaptureHeartbeat() {
        heartbeatTimer?.invalidate()
        heartbeatTimer = nil
    }

    private func ensureLocalInferenceWebView() -> WKWebView {
        if let existing = localWebView { return existing }

        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let contentController = WKUserContentController()
        contentController.add(WeakScriptProxy(target: self, channel: .localASR), name: "naviLocalASR")
        config.userContentController = contentController

        let wv = WKWebView(frame: CGRect(x: 1, y: 1, width: 2, height: 2), configuration: config)
        wv.isOpaque = false
        wv.backgroundColor = .clear
        wv.scrollView.backgroundColor = .clear
        wv.alpha = 0.01
        wv.isUserInteractionEnabled = false
        wv.uiDelegate = self
        wv.navigationDelegate = self
        if let host = hostContainerView ?? captureWebView?.superview {
            host.insertSubview(wv, at: 0)
        }
        self.localWebView = wv

        Task { @MainActor [weak self] in
            await self?.bootLocalInferenceWorkerIfNeeded()
        }
        return wv
    }

    private func bootLocalInferenceWorkerIfNeeded() async {
        guard !isLocalWorkerBooted, !isBootingLocalWorker, let lwv = localWebView else { return }
        isBootingLocalWorker = true
        do {
            let p = try await server.start()
            VoiceDebugLogger.log("LOCAL", "loopback server ready on port \(p)")
            if let url = URL(string: "http://127.0.0.1:\(p)/worker/asr_worker.html") {
                lwv.load(URLRequest(url: url))
            } else {
                isBootingLocalWorker = false
            }
        } catch {
            isBootingLocalWorker = false
            VoiceDebugLogger.log("LOCAL", "server start error: \(error.localizedDescription)")
            onError?(error.localizedDescription)
        }
    }

    public func warmUpModelIfInstalled() {
        // 採兩階段按需獨立進程推論，平時絕不預載 WebContent 佔用鍵盤擴展記憶體
    }

    // MARK: - Recording & Finalization

    public func startRecording() {
        guard Self.isRecordPermissionGranted else {
            VoiceDebugLogger.log("CAPTURE", "blocked: AVAudioApplication.recordPermission != .granted")
            onStartFailure?(.micPermissionDenied)
            return
        }

        prewarmIdleCleanupTask?.cancel()
        prewarmIdleCleanupTask = nil
        startWatchdogTask?.cancel()
        startWatchdogTask = nil

        // 開始新收音前確保上一次本地推論 WebView 已完全釋放，讓收音獨享 100% WebKit 音訊通道與低記憶體環境
        teardownLocalInferenceWebView(stopServer: true)

        currentUtteranceID &+= 1
        let uttID = currentUtteranceID
        isMicRecording = false
        hasReportedStartedForCurrentUtterance = false
        lastPermissionGrantUptime = 0
        lastMicLiveUptime = 0
        waitingForCaptureStopBeforeFinalize = false
        pendingLocalJob = nil
        capturedSamples16k.removeAll(keepingCapacity: true)
        capturedSamples16k.reserveCapacity(16000 * 12)

        let wv = ensureHostWebView()
        VoiceDebugLogger.log("CAPTURE", "startRecording(id=\(uttID), pageReady=\(isCapturePageReady), inWindow=\(wv.window != nil))")

        if let host = hostContainerView {
            if wv.superview !== host {
                host.addSubview(wv)
            }
            host.bringSubviewToFront(wv)
        }

        if isCapturePageReady {
            pendingCaptureStartID = nil
            startCaptureHeartbeat()
            dispatchStartCaptureJS(on: wv, utteranceID: uttID)
        } else {
            pendingCaptureStartID = uttID
            if !isBootingCapturePage {
                loadInlineCapturePage(into: wv)
            }
        }

        // 鍵盤內無感自癒保護（絕不外跳主 App）：
        // 預留充足 3.2s 供 iOS CoreAudio 切換 PlayAndRecord 硬體路由（若剛觸發系統 grant 則再順延 1.5s，絕不中途誤殺正在啟動的麥克風！）
        startWatchdogTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(3200))
            guard !Task.isCancelled,
                  let self,
                  self.currentUtteranceID == uttID,
                  !self.hasReportedStartedForCurrentUtterance else { return }

            let now = ProcessInfo.processInfo.systemUptime
            let recentGrant = self.lastPermissionGrantUptime > 0 && (now - self.lastPermissionGrantUptime) < 2.0
            let recentMicLive = self.lastMicLiveUptime > 0 && (now - self.lastMicLiveUptime) < 1.8
            if recentGrant || recentMicLive {
                try? await Task.sleep(for: .milliseconds(1600))
                guard !Task.isCancelled,
                      self.currentUtteranceID == uttID,
                      !self.hasReportedStartedForCurrentUtterance else { return }
            }

            VoiceDebugLogger.log("CAPTURE", "watchdog no audio chunk (id=\(uttID)) -> in-keyboard self-healing WebView recreate & retry")
            self.recreateCaptureWebViewAndRetry(utteranceID: uttID)

            try? await Task.sleep(for: .milliseconds(3800))
            guard !Task.isCancelled,
                  self.currentUtteranceID == uttID,
                  !self.hasReportedStartedForCurrentUtterance else { return }
            VoiceDebugLogger.log("CAPTURE", "retry exhausted (id=\(uttID)) -> inline error & collapse")
            self.abortRecording()
            self.onStartFailure?(.workerUnavailable("麥克風暫時無法啟動，請再試一記"))
        }
    }

    private func dispatchStartCaptureJS(on wv: WKWebView, utteranceID: Int) {
        wv.evaluateJavaScript(
            "typeof window.naviStartCapture === 'function' ? (window.naviStartCapture(\(utteranceID)), 'ok') : 'missing'"
        ) { [weak self] result, error in
            guard let self,
                  self.currentUtteranceID == utteranceID,
                  !self.hasReportedStartedForCurrentUtterance else { return }
            if let error {
                VoiceDebugLogger.log("CAPTURE", "evaluateJavaScript start error: \(error.localizedDescription) -> recreate & retry")
                self.recreateCaptureWebViewAndRetry(utteranceID: utteranceID)
            } else if (result as? String) != "ok" {
                VoiceDebugLogger.log("CAPTURE", "naviStartCapture missing in JS context -> recreate & retry")
                self.recreateCaptureWebViewAndRetry(utteranceID: utteranceID)
            }
        }
    }

    public func stopAndFinalize() {
        let uttID = currentUtteranceID
        startWatchdogTask?.cancel()
        startWatchdogTask = nil
        stopCaptureHeartbeat()
        isMicRecording = false

        if !isCapturePageReady || captureWebView == nil {
            pendingCaptureStartID = nil
            teardownCaptureWebView()
            onFinalUnits?([])
            return
        }
        let wv = captureWebView!

        pendingCaptureStartID = nil
        waitingForCaptureStopBeforeFinalize = true
        wv.evaluateJavaScript("window.naviStopCapture && window.naviStopCapture(\(uttID)); 0", completionHandler: nil)

        // 保底：若 JS `stopped` 訊息於 200ms 內未抵達，立即銷毀收音 WebView 釋放音訊會話並進入識別
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(200))
            guard let self,
                  self.currentUtteranceID == uttID,
                  self.waitingForCaptureStopBeforeFinalize else { return }
            self.waitingForCaptureStopBeforeFinalize = false
            self.teardownCaptureWebView()
            self.processCapturedAudioOnStop(utteranceID: uttID)
        }
    }

    public func abortRecording() {
        startWatchdogTask?.cancel()
        startWatchdogTask = nil
        stopCaptureHeartbeat()
        currentUtteranceID &+= 1
        pendingCaptureStartID = nil
        pendingLocalJob = nil
        waitingForCaptureStopBeforeFinalize = false
        hasReportedStartedForCurrentUtterance = false
        isMicRecording = false
        capturedSamples16k.removeAll(keepingCapacity: false)

        teardownCaptureWebView()
        teardownLocalInferenceWebView(stopServer: true)
    }

    public func trimMemory() {
        abortRecording()
    }

    private func teardownLocalInferenceWebView(stopServer: Bool) {
        isLocalWorkerBooted = false
        isBootingLocalWorker = false
        isModelLoaded = false
        if let lwv = localWebView {
            lwv.configuration.userContentController.removeScriptMessageHandler(forName: "naviLocalASR")
            lwv.uiDelegate = nil
            lwv.navigationDelegate = nil
            lwv.stopLoading()
            lwv.removeFromSuperview()
            localWebView = nil
        }
        if stopServer {
            pendingLocalJob = nil
            server.stop()
        }
    }

    public func teardown() {
        abortRecording()
    }

    // MARK: - Post-Stop Gain Normalization & Streaming Finalization

    private func processCapturedAudioOnStop(utteranceID: Int) {
        guard utteranceID == currentUtteranceID else { return }
        let rawSamples = capturedSamples16k
        capturedSamples16k.removeAll(keepingCapacity: true)

        guard rawSamples.count >= 2400 else { // < 0.15s
            VoiceDebugLogger.log("AUDIO", "too short: samples=\(rawSamples.count) (<0.15s)")
            onFinalUnits?([])
            return
        }

        let norm = VoiceAudioProcessor.normalizeGain(rawSamples)
        let durStr = String(format: "%.2f", norm.durationSeconds)
        let gainStr = String(format: "%.1f", norm.appliedGain)
        VoiceDebugLogger.log(
            "AUDIO",
            "captured(id=\(utteranceID)): dur=\(durStr)s, samples=\(norm.samples16k.count), rawPeak=\(norm.rawPeak), gain=\(gainStr)x"
        )

        guard norm.rawPeak >= 24 else {
            VoiceDebugLogger.log("AUDIO", "digital silence (rawPeak=\(norm.rawPeak))")
            onFinalUnits?([])
            return
        }

        let b64 = VoiceAudioProcessor.encodeNormalizedInt16Base64(norm.samples16k)
        dispatchLocalJob(.stage1Encode(id: utteranceID, pcmBase64: b64))
    }

    private func dispatchLocalJob(_ job: PendingLocalJob) {
        pendingLocalJob = job
        if isLocalWorkerBooted, let lwv = localWebView {
            pendingLocalJob = nil
            runLocalJobImmediately(job, on: lwv)
        } else {
            _ = ensureLocalInferenceWebView()
        }
    }

    private func runLocalJobImmediately(_ job: PendingLocalJob, on lwv: WKWebView) {
        switch job {
        case .stage1Encode(let id, let pcmBase64):
            lwv.evaluateJavaScript(
                "window.naviLocalAsrBridge?.encodeStage1Int16Base64(\(id), '\(pcmBase64)');",
                completionHandler: nil
            )
        case .stage2Decode(let id, let embedsBase64, let audioLen, let audioSec):
            lwv.evaluateJavaScript(
                "window.naviLocalAsrBridge?.decodeStage2EmbedsBase64(\(id), '\(embedsBase64)', \(audioLen), \(audioSec));",
                completionHandler: nil
            )
        }
    }

    // MARK: - Capture Script Messages

    private func handleCaptureMessage(_ rawBody: Any) {
        guard let dict = rawBody as? [String: Any],
              let type = dict["type"] as? String else { return }

        switch type {
        case "debug":
            if let msg = dict["message"] as? String {
                VoiceDebugLogger.log("CAP-JS", msg)
            }

        case "ready":
            isBootingCapturePage = false
            isCapturePageReady = true
            VoiceDebugLogger.log("CAPTURE", "WebAudioCapture page ready (https://keyboard-dictation.invalid/)")
            if let startID = pendingCaptureStartID, startID == currentUtteranceID, let wv = captureWebView {
                pendingCaptureStartID = nil
                startCaptureHeartbeat()
                dispatchStartCaptureJS(on: wv, utteranceID: startID)
            }

        case "micLive":
            let id = (dict["id"] as? Int) ?? currentUtteranceID
            if id == currentUtteranceID {
                lastMicLiveUptime = ProcessInfo.processInfo.systemUptime
            }

        case "started":
            let id = (dict["id"] as? Int) ?? currentUtteranceID
            guard id == currentUtteranceID else { return }
            if !hasReportedStartedForCurrentUtterance {
                hasReportedStartedForCurrentUtterance = true
                startWatchdogTask?.cancel()
                startWatchdogTask = nil
                isMicRecording = true
                onRecordingStarted?()
            }

        case "chunk":
            let id = (dict["id"] as? Int) ?? currentUtteranceID
            guard id == currentUtteranceID,
                  let b64 = dict["b64"] as? String,
                  let decoded = VoiceAudioProcessor.decodeInt16ChunkAndMeter(base64: b64) else { return }
            if !hasReportedStartedForCurrentUtterance {
                hasReportedStartedForCurrentUtterance = true
                startWatchdogTask?.cancel()
                startWatchdogTask = nil
                isMicRecording = true
                onRecordingStarted?()
            }
            if capturedSamples16k.count < 16000 * 45 {
                capturedSamples16k.append(contentsOf: decoded.samples)
            }
            onAudioFrame?(
                AudioMeterFrame(
                    level: decoded.meter.level,
                    low: decoded.meter.low,
                    mid: decoded.meter.mid,
                    high: decoded.meter.high
                )
            )

        case "stopped":
            let id = (dict["id"] as? Int) ?? currentUtteranceID
            isMicRecording = false
            // 立即銷毀收音 WebView，強制 iOS 瞬時關閉 PlayAndRecord 音訊會話，杜絕打字按鍵音／震動延遲！
            teardownCaptureWebView()
            guard id == currentUtteranceID, waitingForCaptureStopBeforeFinalize else { return }
            waitingForCaptureStopBeforeFinalize = false
            processCapturedAudioOnStop(utteranceID: id)

        case "error":
            let id = (dict["id"] as? Int) ?? currentUtteranceID
            guard id == currentUtteranceID else { return }
            startWatchdogTask?.cancel()
            startWatchdogTask = nil
            isMicRecording = false
            teardownCaptureWebView()
            let name = (dict["name"] as? String) ?? ""
            let msg = (dict["message"] as? String) ?? "無法開啓麥克風"
            if name == "NotAllowedError" || name == "PermissionDeniedError" || name == "SecurityError" {
                onStartFailure?(.micPermissionDenied)
            } else if name == "NotReadableError" || name == "TrackStartError" {
                onStartFailure?(.micBusyInCall)
            } else {
                onStartFailure?(.workerUnavailable(msg))
            }

        default:
            break
        }
    }

    // MARK: - Local WebGPU Script Messages

    private func handleLocalASRMessage(_ rawBody: Any) {
        guard let dict = rawBody as? [String: Any],
              let type = dict["type"] as? String else { return }

        switch type {
        case "debug":
            if let msg = dict["message"] as? String {
                VoiceDebugLogger.log("LOC-JS", msg)
            }

        case "ready":
            isBootingLocalWorker = false
            isLocalWorkerBooted = true
            if let job = pendingLocalJob, let lwv = localWebView {
                pendingLocalJob = nil
                runLocalJobImmediately(job, on: lwv)
            }

        case "loadProgress":
            if let status = dict["status"] as? String {
                onLoadProgress?(status)
            }

        case "loaded":
            isModelLoaded = true
            onModelLoaded?()

        case "unloaded":
            isModelLoaded = false

        case "stage1Encoded":
            let uttID = (dict["utteranceId"] as? Int) ?? currentUtteranceID
            guard uttID == currentUtteranceID,
                  let embedsB64 = dict["embedsB64"] as? String,
                  let audioLen = dict["audioLen"] as? Int else {
                teardownLocalInferenceWebView(stopServer: true)
                onFinalUnits?([])
                return
            }
            let audioSec = (dict["audioSec"] as? Double) ?? 1.0
            // 徹底銷毀 Stage 1 WebContent 進程（100% 回收 265MB WASM 線性記憶體與 audio.onnx 緩衝區），
            // 隨即在全新乾淨的 Stage 2 WebContent 進程中載入 embed+lm 並即時串流解碼 token，徹底杜絕 Jetsam OOM！
            teardownLocalInferenceWebView(stopServer: false)
            dispatchLocalJob(.stage2Decode(id: uttID, embedsBase64: embedsB64, audioLen: audioLen, audioSec: audioSec))

        case "partial":
            let uttID = (dict["utteranceId"] as? Int) ?? currentUtteranceID
            guard uttID == currentUtteranceID else { return }
            let stable = (dict["stableText"] as? String) ?? ""
            let tail = (dict["tailText"] as? String) ?? ""
            onPartialTranscript?(stable, tail)

        case "final":
            let uttID = (dict["utteranceId"] as? Int) ?? currentUtteranceID
            teardownLocalInferenceWebView(stopServer: true)
            guard uttID == currentUtteranceID else { return }
            let rawUnits = (dict["units"] as? [[String: Any]]) ?? []
            let parsed: [ASRObservedUnit] = rawUnits.compactMap { item in
                guard let text = item["text"] as? String, !text.isEmpty else { return nil }
                let prob = (item["prob"] as? Double) ?? 0.9
                let rawAlts = (item["alternatives"] as? [[String: Any]]) ?? []
                let alts: [ASRCandidateToken] = rawAlts.compactMap { a in
                    guard let at = a["text"] as? String, !at.isEmpty else { return nil }
                    let ap = (a["prob"] as? Double) ?? 0.1
                    return ASRCandidateToken(text: at, prob: ap)
                }
                return ASRObservedUnit(text: text, prob: prob, alternatives: alts)
            }
            onFinalUnits?(parsed)

        case "error":
            let msg = (dict["message"] as? String) ?? "本地模型推論錯誤"
            VoiceDebugLogger.log("LOCAL", "JS error: \(msg)")
            teardownLocalInferenceWebView(stopServer: true)
            onError?(msg)

        default:
            break
        }
    }

    // MARK: - Inline WebAudioCapture HTML (Dual MediaSession Speaker + Mic Guarantee)

    nonisolated fileprivate static let inlineCaptureHTML: String = """
    <!doctype html><html><body><script>
    (() => {
      const targetRate = 16000;
      const post = (msg) => {
        try { window.webkit.messageHandlers.naviCapture.postMessage(msg); } catch (_) {}
      };
      const dbg = (m) => post({ type: 'debug', message: String(m) });
      const encode = (samples) => {
        const bytes = new Uint8Array(samples.buffer, samples.byteOffset, samples.length * 2);
        let binary = '';
        for (let i = 0; i < bytes.length; i += 0x8000) {
          binary += String.fromCharCode.apply(null, bytes.subarray(i, i + 0x8000));
        }
        return btoa(binary);
      };

      // 建立 160ms 8kHz ±2 LSB 極微抖動靜音 WAV：驅動 HTMLMediaElement 真實播放會話，
      // 100% 穩定點亮靈動島媒體喇叭圖示（Speaker Symbol）並強制解鎖 iOS WebKit AudioContext！
      const buildSilentLoopDataURI = () => {
        const sr = 8000, n = 1280, dataBytes = n * 2;
        const buf = new ArrayBuffer(44 + dataBytes);
        const v = new DataView(buf);
        const wStr = (off, s) => { for (let i = 0; i < s.length; i++) v.setUint8(off + i, s.charCodeAt(i)); };
        wStr(0, 'RIFF'); v.setUint32(4, 36 + dataBytes, true);
        wStr(8, 'WAVE'); wStr(12, 'fmt '); v.setUint32(16, 16, true);
        v.setUint16(20, 1, true); v.setUint16(22, 1, true);
        v.setUint32(24, sr, true); v.setUint32(28, sr * 2, true);
        v.setUint16(32, 2, true); v.setUint16(34, 16, true);
        wStr(36, 'data'); v.setUint32(40, dataBytes, true);
        for (let i = 0; i < n; i++) {
          v.setInt16(44 + i * 2, (i & 1) ? 2 : -2, true);
        }
        const u8 = new Uint8Array(buf);
        let bin = '';
        for (let i = 0; i < u8.length; i++) bin += String.fromCharCode(u8[i]);
        return 'data:audio/wav;base64,' + btoa(bin);
      };

      const silentLoopURI = buildSilentLoopDataURI();

      let lastHeartbeat = performance.now();
      window.captureHeartbeat = () => { lastHeartbeat = performance.now(); };

      let activeCleanup = null;
      let activeId = 0;
      const baseAudioSessionType = (navigator.audioSession?.type && navigator.audioSession.type !== 'play-and-record')
        ? navigator.audioSession.type
        : 'auto';

      window.naviStopCapture = (reqId) => {
        if (reqId && activeId && reqId !== activeId) return;
        const fn = activeCleanup;
        const finishedId = activeId || reqId || 0;
        activeCleanup = null;
        activeId = 0;
        if (fn) fn('stopped');
        post({ type: 'stopped', id: finishedId });
      };

      window.addEventListener('pagehide', () => {
        if (activeCleanup) {
          const fn = activeCleanup;
          activeCleanup = null;
          activeId = 0;
          fn('pagehide');
        }
      });

      const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

      const openMicStreamWithRetry = async (audioSession, id) => {
        try {
          if (audioSession) audioSession.type = 'play-and-record';
        } catch (e) {
          dbg(`audioSession set err: ${e?.message || e}`);
        }
        try {
          return await navigator.mediaDevices.getUserMedia({
            audio: { echoCancellation: true, noiseSuppression: true, autoGainControl: true },
          });
        } catch (firstErr) {
          const errName = `${firstErr?.name || ''}`;
          if (errName === 'NotAllowedError' || errName === 'PermissionDeniedError' || errName === 'SecurityError') {
            throw firstErr;
          }
          dbg(`getUserMedia primary failed(id=${id}, ${errName}), retrying fallback in 120ms`);
          await sleep(120);
          try { if (audioSession) audioSession.type = 'play-and-record'; } catch (_) {}
          return await navigator.mediaDevices.getUserMedia({ audio: true });
        }
      };

      window.naviStartCapture = async (id) => {
        if (activeCleanup) {
          const prev = activeCleanup;
          activeCleanup = null;
          prev('restart');
        }
        activeId = id;
        let stopping = false, stream, context, source, processor, sink, mediaDest, loopAudio, streamAudio, keepAliveTimer;
        let chunksSent = 0, samplesSent = 0;
        const audioSession = navigator.audioSession;

        const cleanup = (reason) => {
          if (stopping) return;
          stopping = true;
          clearInterval(keepAliveTimer);
          try { if (processor) { processor.onaudioprocess = null; processor.disconnect(); } } catch (_) {}
          try { source?.disconnect(); } catch (_) {}
          try { sink?.disconnect(); } catch (_) {}
          try { mediaDest?.disconnect?.(); } catch (_) {}
          try {
            if (streamAudio) {
              streamAudio.pause();
              streamAudio.srcObject = null;
              streamAudio.remove();
            }
          } catch (_) {}
          try {
            if (loopAudio) {
              loopAudio.pause();
              loopAudio.removeAttribute('src');
              loopAudio.load();
              loopAudio.remove();
            }
          } catch (_) {}
          try { stream?.getTracks().forEach((track) => track.stop()); } catch (_) {}
          try { context?.close().catch(() => {}); } catch (_) {}
          try { if (audioSession) audioSession.type = baseAudioSessionType; } catch (_) {}
          dbg(`cleanup(id=${id}, reason=${reason}): chunks=${chunksSent}, samples16k=${samplesSent}, restoredSession=${baseAudioSessionType}`);
        };

        const interrupted = (reason) => {
          if (!stopping) {
            if (activeId === id) { activeCleanup = null; activeId = 0; }
            cleanup(reason);
            post({ type: 'stopped', id });
          }
        };

        activeCleanup = cleanup;
        dbg(`startCapture(id=${id}): secure=${window.isSecureContext}, baseAudioSession=${baseAudioSessionType}`);

        try {
          try { if (audioSession) audioSession.type = 'play-and-record'; } catch (_) {}

          // 1. 先啟動內聯循環靜音 <audio> 鎖定 WebKit MediaPlaybackSession（靈動島喇叭圖示）
          loopAudio = document.createElement('audio');
          loopAudio.playsInline = true;
          loopAudio.setAttribute('playsinline', '');
          loopAudio.loop = true;
          loopAudio.volume = 0.02;
          loopAudio.src = silentLoopURI;
          document.body.appendChild(loopAudio);
          loopAudio.play().catch((e) => dbg(`pre-gum loopAudio.play: ${e?.message || e}`));

          // 2. 開啟麥克風串流
          stream = await openMicStreamWithRetry(audioSession, id);
          if (stopping || activeId !== id) {
            stream.getTracks().forEach((t) => t.stop());
            cleanup('aborted-after-gum');
            return;
          }
          const track = stream.getAudioTracks()[0];
          track.onended = () => interrupted('track-ended');
          post({ type: 'micLive', id });
          dbg(`mic live(id=${id}): state=${track?.readyState}, muted=${track?.muted}`);

          // getUserMedia 切換硬體路由後再次確保 play-and-record 與媒體播放處於活躍狀態（確保靈動島喇叭與麥克風雙雙在線！）
          try { if (audioSession) audioSession.type = 'play-and-record'; } catch (_) {}
          if (loopAudio.paused) {
            loopAudio.play().catch(() => {});
          }

          // 3. 先完整接好 WebAudio 節點與 onaudioprocess，再非阻塞喚醒 context.resume()（絕不卡死在 await context.resume()！）
          const AudioCtx = window.AudioContext || window.webkitAudioContext;
          context = new AudioCtx({ latencyHint: 'interactive' });
          processor = context.createScriptProcessor(1024, 1, 1);
          sink = context.createGain();
          sink.gain.value = 0.00002;
          processor.connect(sink);
          sink.connect(context.destination);

          if (typeof context.createMediaStreamDestination === 'function') {
            mediaDest = context.createMediaStreamDestination();
            sink.connect(mediaDest);
            streamAudio = document.createElement('audio');
            streamAudio.playsInline = true;
            streamAudio.setAttribute('playsinline', '');
            streamAudio.autoplay = true;
            streamAudio.srcObject = mediaDest.stream;
            document.body.appendChild(streamAudio);
            streamAudio.play().catch(() => {});
          }

          source = context.createMediaStreamSource(stream);
          source.connect(processor);

          const step = context.sampleRate / targetRate;
          let position = 0, sum = 0, count = 0, micSignalLive = false;
          processor.onaudioprocess = (event) => {
            if (stopping || activeId !== id) return;
            const input = event.inputBuffer.getChannelData(0);
            if (!micSignalLive) {
              if (track && track.muted) return;
              let maxAbs = 0;
              for (let k = 0; k < input.length; k += 4) {
                const a = Math.abs(input[k]);
                if (a > maxAbs) { maxAbs = a; if (maxAbs > 0) break; }
              }
              if (maxAbs === 0) return;
              micSignalLive = true;
            }
            const output = new Int16Array(Math.ceil(input.length / step) + 1);
            let written = 0;
            for (let i = 0; i < input.length; i++) {
              const sample = input[i];
              sum += sample;
              count += 1;
              position += 1;
              if (position >= step) {
                position -= step;
                const avg = Math.max(-1, Math.min(1, sum / count));
                output[written++] = avg < 0 ? (avg * 0x8000) | 0 : (avg * 0x7fff) | 0;
                sum = 0;
                count = 0;
              }
            }
            if (written > 0) {
              if (chunksSent === 0) {
                dbg(`first live audio chunk(id=${id}): inRate=${context.sampleRate}, outSamples=${written}`);
                post({ type: 'started', id, sampleRate: context.sampleRate });
              }
              chunksSent += 1;
              samplesSent += written;
              post({ type: 'chunk', id, b64: encode(output.subarray(0, written)) });
            }
          };

          context.resume().catch(() => {});

          context.onstatechange = () => {
            if (!stopping && context.state !== 'running') {
              context.resume().catch(() => {});
            }
          };

          lastHeartbeat = performance.now();
          keepAliveTimer = setInterval(() => {
            if (stopping || activeId !== id) return;
            if (performance.now() - lastHeartbeat > 4000) {
              interrupted('native-heartbeat-expired');
              return;
            }
            if (context && context.state !== 'running') {
              try { if (audioSession && audioSession.type !== 'play-and-record') audioSession.type = 'play-and-record'; } catch (_) {}
              context.resume().catch(() => {});
            }
            if (loopAudio && loopAudio.paused) {
              loopAudio.play().catch(() => {});
            }
            if (streamAudio && streamAudio.paused) {
              streamAudio.play().catch(() => {});
            }
          }, 120);
        } catch (err) {
          if (stopping) return;
          const name = `${err?.name || ''}`;
          const msg = `${err?.message || err || ''}`;
          dbg(`startCapture ERROR (${name}): ${msg}`);
          if (activeId === id) { activeCleanup = null; activeId = 0; }
          cleanup('error');
          post({ type: 'error', id, name, message: msg });
        }
      };

      post({ type: 'ready' });
    })();
    </script></body></html>
    """
}

extension VoiceASRWebEngine: WKUIDelegate, WKNavigationDelegate {
    /// 對齊 `stephancill/ios-keyboard-dictation`：直接依 `type == .microphone` 放行 WebKit origin 提示（系統層級 App 麥克風授權仍由 iOS 嚴格把關）。
    public func webView(
        _ webView: WKWebView,
        requestMediaCapturePermissionFor origin: WKSecurityOrigin,
        initiatedByFrame frame: WKFrameInfo,
        type: WKMediaCaptureType,
        decisionHandler: @escaping @MainActor (WKPermissionDecision) -> Void
    ) {
        let granted = (type == .microphone || type == .cameraAndMicrophone)
        if granted {
            lastPermissionGrantUptime = ProcessInfo.processInfo.systemUptime
        }
        VoiceDebugLogger.log("CAPTURE", "requestMediaCapturePermissionFor type=\(type.rawValue) host=\(origin.host) -> \(granted ? "grant" : "deny")")
        decisionHandler(granted ? .grant : .deny)
    }

    public func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        if webView === captureWebView {
            isBootingCapturePage = false
            isCapturePageReady = false
            VoiceDebugLogger.log("CAPTURE", "didFailProvisionalNavigation: \(error.localizedDescription)")
        } else if webView === localWebView {
            isBootingLocalWorker = false
            isLocalWorkerBooted = false
            VoiceDebugLogger.log("LOCAL", "didFailProvisionalNavigation: \(error.localizedDescription)")
            onError?(error.localizedDescription)
        }
    }

    public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        if webView === captureWebView {
            isBootingCapturePage = false
            isCapturePageReady = false
            VoiceDebugLogger.log("CAPTURE", "didFailNavigation: \(error.localizedDescription)")
        } else if webView === localWebView {
            isBootingLocalWorker = false
            isLocalWorkerBooted = false
            VoiceDebugLogger.log("LOCAL", "didFailNavigation: \(error.localizedDescription)")
            onError?(error.localizedDescription)
        }
    }

    public func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if webView === captureWebView {
            isBootingCapturePage = false
            isCapturePageReady = false
            isMicRecording = false
            if startWatchdogTask != nil && !hasReportedStartedForCurrentUtterance {
                pendingCaptureStartID = currentUtteranceID
            }
            VoiceDebugLogger.log("CAPTURE", "captureWebView WebContent terminated; reloading inline page")
            loadInlineCapturePage(into: webView)
        } else if webView === localWebView {
            isBootingLocalWorker = false
            isLocalWorkerBooted = false
            isModelLoaded = false
            VoiceDebugLogger.log("LOCAL", "localWebView WebContent terminated by iOS (Jetsam/OOM)!")
            onError?("本地模型記憶體弗夠重啟仔，請再試一記或者改用雲端模型")
        }
    }
}
#endif
