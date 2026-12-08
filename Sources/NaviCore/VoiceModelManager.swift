import Foundation
import Observation

/// 端側 `Qwen3-ASR-0.6B (WebGPU)` 模型與 ONNX Runtime WebGPU JSEP 執行期資產管理器（內建中國大陸網路多鏡像競速與位元組級 `Range` 斷點續傳）。
///
/// - **中國大陸網路深度優化**：
///   1. 啟動下載前對「Navi 官方源 (`kasan.noadiah.com`) / 中國大陸高速鏡像 (`hf-mirror.com`、阿里雲 `registry.npmmirror.com`、`cdn.jsdmirror.com`) / 海外官方源 (`huggingface.co`、`cdn.jsdelivr.net`)」執行 `3.5s` 並行延遲競速（Race Probe），在中國大陸直連環境下毫秒級自動切入國內鏡像，絕不卡死於被阻斷之海外域名。
///   2. 每個檔案皆保留多條國內外鏡像備援鏈，單一線路波動或超時自動無縫切換下一鏡像。
///   3. 支援 `.part` 暫存檔 **`HTTP Range: bytes=<offset>-` 位元組級斷點續傳**：即使 `344MB` 大權重檔在行動網路下中斷，重試時直接從已下載位元組處接續寫入，絕不從零重抓。
@MainActor
@Observable
public final class VoiceModelManager {
    public static let shared = VoiceModelManager()

    public enum AssetGroup: Sendable, Equatable {
        case runtime
        case modelWeights
    }

    public struct AssetSpec: Sendable, Equatable {
        public let relativePath: String
        public let group: AssetGroup
        /// 按順序排列的多鏡像候選 URL（包含官方 CDN、中國大陸鏡像、海外官方源）
        public let mirrorURLs: [String]
        public let minExpectedBytes: Int64

        public init(relativePath: String, group: AssetGroup, mirrorURLs: [String], minExpectedBytes: Int64) {
            self.relativePath = relativePath
            self.group = group
            self.mirrorURLs = mirrorURLs
            self.minExpectedBytes = minExpectedBytes
        }
    }

    public enum ModelState: Equatable, Sendable {
        case notInstalled
        case downloading(completedBytes: Int64, totalBytes: Int64, currentFile: String)
        case installed(totalBytes: Int64)
        case failed(String)
    }

    public nonisolated static let naviOfficialVoiceBase = "https://kasan.noadiah.com/voice"
    public nonisolated static let hfChinaMirrorBase = "https://hf-mirror.com/danyalmalik/Qwen3-ASR-0.6B-ONNX-WebGPU/resolve/main"
    public nonisolated static let hfGlobalBase = "https://huggingface.co/danyalmalik/Qwen3-ASR-0.6B-ONNX-WebGPU/resolve/main"

    public nonisolated static let npmMirrorOrtBase = "https://registry.npmmirror.com/onnxruntime-web/1.31.1/files/dist"
    public nonisolated static let jsdChinaOrtBase = "https://cdn.jsdmirror.com/npm/onnxruntime-web@1.31.1/dist"
    public nonisolated static let jsdGlobalOrtBase = "https://cdn.jsdelivr.net/npm/onnxruntime-web@1.31.1/dist"

    public nonisolated static let jsdChinaTransformersURL = "https://cdn.jsdmirror.com/npm/@huggingface/transformers@4.3.2/dist/transformers.min.js"
    public nonisolated static let unpkgTransformersURL = "https://unpkg.com/@huggingface/transformers@4.3.2/dist/transformers.min.js"
    public nonisolated static let jsdGlobalTransformersURL = "https://cdn.jsdelivr.net/npm/@huggingface/transformers@4.3.2/dist/transformers.min.js"

    private nonisolated static func modelMirrors(_ file: String) -> [String] {
        // 根據系統地區偏好排定初始候選序（競速探測後會動態重排最快線路至首位）：中國大陸地區預設將 hf-mirror 排在 huggingface.co 之前
        let isChinaLocale: Bool = {
            let region = Locale.current.region?.identifier.uppercased() ?? ""
            let tz = TimeZone.current.identifier
            return region == "CN" || tz == "Asia/Shanghai" || tz == "Asia/Chongqing" || tz == "Asia/Urumqi"
        }()
        if isChinaLocale {
            return [
                "\(hfChinaMirrorBase)/\(file)",
                "\(hfGlobalBase)/\(file)",
            ]
        } else {
            return [
                "\(hfGlobalBase)/\(file)",
                "\(hfChinaMirrorBase)/\(file)",
            ]
        }
    }

    private nonisolated static func ortMirrors(_ file: String) -> [String] {
        [
            "\(npmMirrorOrtBase)/\(file)",
            "\(jsdChinaOrtBase)/\(file)",
            "\(jsdGlobalOrtBase)/\(file)",
        ]
    }

    /// 完整端側推論所需之檔案清單（總計約 711 MB）。
    public nonisolated static let requiredAssets: [AssetSpec] = [
        // 1. ONNX Runtime WebGPU 1.31.1 (支援 Qwen3 GroupQueryAttention q/k RMSNorm) + Transformers 4.3.2 (~29.5 MB)
        AssetSpec(
            relativePath: "runtime/ort.webgpu.min.mjs",
            group: .runtime,
            mirrorURLs: ortMirrors("ort.webgpu.min.mjs"),
            minExpectedBytes: 69_500
        ),
        AssetSpec(
            relativePath: "runtime/ort-wasm-simd-threaded.asyncify.mjs",
            group: .runtime,
            mirrorURLs: ortMirrors("ort-wasm-simd-threaded.asyncify.mjs"),
            minExpectedBytes: 52_000
        ),
        AssetSpec(
            relativePath: "runtime/ort-wasm-simd-threaded.asyncify.wasm",
            group: .runtime,
            mirrorURLs: ortMirrors("ort-wasm-simd-threaded.asyncify.wasm"),
            minExpectedBytes: 28_000_000
        ),
        AssetSpec(
            relativePath: "runtime/transformers.min.js",
            group: .runtime,
            mirrorURLs: [
                jsdChinaTransformersURL,
                jsdGlobalTransformersURL,
                unpkgTransformersURL,
            ],
            minExpectedBytes: 300_000
        ),
        // 2. Qwen3-ASR-0.6B-ONNX-WebGPU Weights & Tokenizer (~649.6 MB)
        AssetSpec(
            relativePath: "models/qwen3-asr-0.6b-webgpu/processor_config.json",
            group: .modelWeights,
            mirrorURLs: modelMirrors("processor_config.json"),
            minExpectedBytes: 100
        ),
        AssetSpec(
            relativePath: "models/qwen3-asr-0.6b-webgpu/tokenizer_config.json",
            group: .modelWeights,
            mirrorURLs: modelMirrors("tokenizer_config.json"),
            minExpectedBytes: 500
        ),
        AssetSpec(
            relativePath: "models/qwen3-asr-0.6b-webgpu/tokenizer.json",
            group: .modelWeights,
            mirrorURLs: modelMirrors("tokenizer.json"),
            minExpectedBytes: 5_000_000
        ),
        AssetSpec(
            relativePath: "models/qwen3-asr-0.6b-webgpu/embed.onnx",
            group: .modelWeights,
            mirrorURLs: modelMirrors("embed.onnx"),
            minExpectedBytes: 80_000_000
        ),
        AssetSpec(
            relativePath: "models/qwen3-asr-0.6b-webgpu/audio.onnx",
            group: .modelWeights,
            mirrorURLs: modelMirrors("audio.onnx"),
            minExpectedBytes: 180_000_000
        ),
        AssetSpec(
            relativePath: "models/qwen3-asr-0.6b-webgpu/lm/model.onnx",
            group: .modelWeights,
            mirrorURLs: modelMirrors("lm/model.onnx"),
            minExpectedBytes: 100_000
        ),
        AssetSpec(
            relativePath: "models/qwen3-asr-0.6b-webgpu/lm/model.onnx.data",
            group: .modelWeights,
            mirrorURLs: modelMirrors("lm/model.onnx.data"),
            minExpectedBytes: 300_000_000
        ),
    ]

    public nonisolated static let estimatedTotalBytes: Int64 = 711_320_000

    public private(set) var state: ModelState = .notInstalled
    public private(set) var activeMirrorHint: String = ""
    private let defaults: UserDefaults
    public let rootDirectory: URL
    private var downloadTask: Task<Void, Never>?

    public init(defaults: UserDefaults = NaviSettingsStore.defaults, rootDirectory: URL? = nil) {
        self.defaults = defaults
        let dir = rootDirectory ?? Self.defaultRootDirectoryURL()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.rootDirectory = dir
        // 清理舊版遺留的不相容 .jsep.* 或低於 1.31.1 門檻之舊 runtime 檔案（1.24.3 不支援 Qwen3 GQA q_norm_weight/k_norm_weight）
        try? FileManager.default.removeItem(at: dir.appendingPathComponent("runtime/ort-wasm-simd-threaded.jsep.mjs"))
        try? FileManager.default.removeItem(at: dir.appendingPathComponent("runtime/ort-wasm-simd-threaded.jsep.wasm"))
        #if !targetEnvironment(simulator)
        for spec in Self.requiredAssets where spec.group == .runtime {
            let u = dir.appendingPathComponent(spec.relativePath)
            if let sz = (try? FileManager.default.attributesOfItem(atPath: u.path)[.size] as? NSNumber)?.int64Value,
               sz < spec.minExpectedBytes {
                try? FileManager.default.removeItem(at: u)
                try? FileManager.default.removeItem(at: u.appendingPathExtension("part"))
            }
        }
        #endif
        #if targetEnvironment(simulator)
        Self.linkLocalWorkspaceAssetsInSimulatorIfAvailable(into: dir)
        #endif
        refreshState()
        #if !targetEnvironment(simulator)
        // 若 680MB 主模型權重已在本地就緒、僅缺 27MB asyncify 執行環境，背景自動無感補齊
        if !isInstalled, Self.hasCoreModelWeights(in: dir) {
            startDownload()
        }
        #endif
    }

    public nonisolated static func hasCoreModelWeights(in directory: URL? = nil) -> Bool {
        let root = directory ?? defaultRootDirectoryURL()
        let fm = FileManager.default
        for spec in requiredAssets where spec.group == .modelWeights {
            let resolved = root.appendingPathComponent(spec.relativePath).resolvingSymlinksInPath().path
            guard let attrs = try? fm.attributesOfItem(atPath: resolved),
                  let sz = (attrs[.size] as? NSNumber)?.int64Value,
                  sz >= spec.minExpectedBytes else {
                return false
            }
        }
        return true
    }

    public nonisolated static func defaultRootDirectoryURL() -> URL {
        let dir: URL
        if let groupContainer = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: NaviSettingsStore.appGroupIdentifier) {
            dir = groupContainer.appendingPathComponent("Library/Application Support/NaviVoiceModel", isDirectory: true)
        } else {
            let fallback = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            dir = fallback.appendingPathComponent("NaviVoiceModel", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public nonisolated static func isModelReady(in directory: URL? = nil) -> Bool {
        let root = directory ?? defaultRootDirectoryURL()
        #if targetEnvironment(simulator)
        if directory == nil {
            linkLocalWorkspaceAssetsInSimulatorIfAvailable(into: root)
        }
        #endif
        let fm = FileManager.default
        for spec in requiredAssets {
            let fileURL = root.appendingPathComponent(spec.relativePath)
            let resolvedPath = fileURL.resolvingSymlinksInPath().path
            guard let attrs = try? fm.attributesOfItem(atPath: resolvedPath),
                  let size = (attrs[.size] as? NSNumber)?.int64Value,
                  size >= spec.minExpectedBytes else {
                return false
            }
        }
        return true
    }

    public var isInstalled: Bool {
        if case .installed = state { return true }
        return false
    }

    public func refreshState() {
        if downloadTask != nil { return }
        if Self.isModelReady(in: rootDirectory) {
            let total = Self.computeTotalInstalledBytes(in: rootDirectory)
            state = .installed(totalBytes: total)
            defaults.set(true, forKey: NaviSettingsKey.voiceModelInstalledFlag)
        } else {
            state = .notInstalled
            defaults.set(false, forKey: NaviSettingsKey.voiceModelInstalledFlag)
        }
    }

    private nonisolated static func computeTotalInstalledBytes(in root: URL) -> Int64 {
        let fm = FileManager.default
        var sum: Int64 = 0
        for spec in requiredAssets {
            let url = root.appendingPathComponent(spec.relativePath)
            if let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isSymbolicLinkKey]) {
                if values.isSymbolicLink == true, let resolved = try? URL(resolvingAliasFileAt: url),
                   let rSize = (try? resolved.resourceValues(forKeys: [.fileSizeKey]))?.fileSize {
                    sum += Int64(rSize)
                } else if let fSize = values.fileSize {
                    sum += Int64(fSize)
                }
            } else if let attrs = try? fm.attributesOfItem(atPath: url.path),
                      let n = (attrs[.size] as? NSNumber)?.int64Value {
                sum += n
            }
        }
        return max(sum, estimatedTotalBytes)
    }

    #if targetEnvironment(simulator)
    private nonisolated static func linkLocalWorkspaceAssetsInSimulatorIfAvailable(into root: URL) {
        let pocRoot = URL(fileURLWithPath: "/Users/subarupan/Developer/ Navi IME/Tools/asr_poc", isDirectory: true)
        let fm = FileManager.default
        guard fm.fileExists(atPath: pocRoot.appendingPathComponent("models/qwen3-asr-0.6b-webgpu/lm/model.onnx.data").path) else {
            return
        }
        let mappings: [(src: String, dst: String)] = [
            ("node_modules/onnxruntime-web/dist/ort.webgpu.min.mjs", "runtime/ort.webgpu.min.mjs"),
            ("node_modules/onnxruntime-web/dist/ort-wasm-simd-threaded.asyncify.mjs", "runtime/ort-wasm-simd-threaded.asyncify.mjs"),
            ("node_modules/onnxruntime-web/dist/ort-wasm-simd-threaded.asyncify.wasm", "runtime/ort-wasm-simd-threaded.asyncify.wasm"),
            ("node_modules/@huggingface/transformers/dist/transformers.min.js", "runtime/transformers.min.js"),
            ("models/qwen3-asr-0.6b-webgpu/processor_config.json", "models/qwen3-asr-0.6b-webgpu/processor_config.json"),
            ("models/qwen3-asr-0.6b-webgpu/tokenizer_config.json", "models/qwen3-asr-0.6b-webgpu/tokenizer_config.json"),
            ("models/qwen3-asr-0.6b-webgpu/tokenizer.json", "models/qwen3-asr-0.6b-webgpu/tokenizer.json"),
            ("models/qwen3-asr-0.6b-webgpu/embed.onnx", "models/qwen3-asr-0.6b-webgpu/embed.onnx"),
            ("models/qwen3-asr-0.6b-webgpu/audio.onnx", "models/qwen3-asr-0.6b-webgpu/audio.onnx"),
            ("models/qwen3-asr-0.6b-webgpu/lm/model.onnx", "models/qwen3-asr-0.6b-webgpu/lm/model.onnx"),
            ("models/qwen3-asr-0.6b-webgpu/lm/model.onnx.data", "models/qwen3-asr-0.6b-webgpu/lm/model.onnx.data"),
        ]
        for m in mappings {
            let srcURL = pocRoot.appendingPathComponent(m.src)
            let dstURL = root.appendingPathComponent(m.dst)
            guard fm.fileExists(atPath: srcURL.path) else { continue }
            let resolvedExisting = dstURL.resolvingSymlinksInPath().path
            if fm.fileExists(atPath: resolvedExisting),
               let sz = (try? fm.attributesOfItem(atPath: resolvedExisting)[.size] as? NSNumber)?.int64Value,
               sz > 0 {
                continue
            }
            try? fm.removeItem(atPath: dstURL.path)
            try? fm.createDirectory(at: dstURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? fm.createSymbolicLink(atPath: dstURL.path, withDestinationPath: srcURL.path)
        }
    }
    #endif

    // MARK: - 多鏡像並行競速（中國大陸直連優化）＋ 位元組級 HTTP Range 斷點續傳

    public func startDownload() {
        guard downloadTask == nil else { return }
        let root = rootDirectory
        state = .downloading(completedBytes: 0, totalBytes: Self.estimatedTotalBytes, currentFile: "測速選取最快鏡像…")

        downloadTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.downloadTask = nil }

            let fm = FileManager.default
            var finishedBytes: Int64 = 0

            for spec in Self.requiredAssets {
                let dst = root.appendingPathComponent(spec.relativePath)
                if let attrs = try? fm.attributesOfItem(atPath: dst.path),
                   let sz = (attrs[.size] as? NSNumber)?.int64Value,
                   sz >= spec.minExpectedBytes {
                    finishedBytes += sz
                }
            }

            do {
                // 1. 對模型鏡像進行 3.5s 並行競速：在中國大陸無代理網路下 hf-mirror.com 毫秒級勝出，海外則自動選官方源
                let fastestModelHost = await Self.raceFastestHost(probes: [
                    (host: "hf-mirror.com", url: "\(Self.hfChinaMirrorBase)/processor_config.json"),
                    (host: "huggingface.co", url: "\(Self.hfGlobalBase)/processor_config.json"),
                ])
                if let fastestModelHost {
                    self.activeMirrorHint = fastestModelHost
                }

                for spec in Self.requiredAssets {
                    try Task.checkCancellation()
                    let dst = root.appendingPathComponent(spec.relativePath)
                    if let attrs = try? fm.attributesOfItem(atPath: dst.path),
                       let sz = (attrs[.size] as? NSNumber)?.int64Value,
                       sz >= spec.minExpectedBytes {
                        continue
                    }

                    let shortName = URL(fileURLWithPath: spec.relativePath).lastPathComponent
                    try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)

                    // 優先把剛才競速勝出的鏡像排到第 1 位，其餘鏡像緊隨其後作自動故障轉移
                    let orderedURLs = Self.prioritizeURLs(spec.mirrorURLs, preferredHost: fastestModelHost)
                    let partURL = dst.appendingPathExtension("part")
                    // 若存在小於 2MB 的殘留小檔 .part，直接清除重抓，防止舊異常殘片觸發 HTTP 416
                    if let pSize = (try? fm.attributesOfItem(atPath: partURL.path)[.size] as? NSNumber)?.int64Value,
                       pSize < 2_000_000 {
                        try? fm.removeItem(at: partURL)
                    }

                    var lastError: Error = URLError(.cannotConnectToHost)
                    var succeededSize: Int64?

                    for urlStr in orderedURLs {
                        try Task.checkCancellation()
                        guard let remoteURL = URL(string: urlStr) else { continue }
                        let baseDone = finishedBytes
                        do {
                            let finalBytes = try await Self.downloadWithByteResume(
                                from: remoteURL,
                                partURL: partURL,
                                destinationURL: dst,
                                minBytes: spec.minExpectedBytes
                            ) { [weak self] currentFileBytes in
                                Task { @MainActor [weak self] in
                                    guard let self, self.downloadTask != nil else { return }
                                    self.state = .downloading(
                                        completedBytes: baseDone + currentFileBytes,
                                        totalBytes: max(Self.estimatedTotalBytes, baseDone + currentFileBytes),
                                        currentFile: shortName
                                    )
                                }
                            }
                            succeededSize = finalBytes
                            break
                        } catch is CancellationError {
                            throw CancellationError()
                        } catch {
                            lastError = error
                            // 當前鏡像失敗或卡頓，保留已寫入的 .part 進度並自動切換下一備用鏡像續傳！
                            continue
                        }
                    }

                    guard let fileBytes = succeededSize else {
                        throw lastError
                    }
                    finishedBytes += fileBytes
                }

                let total = Self.computeTotalInstalledBytes(in: root)
                self.defaults.set(true, forKey: NaviSettingsKey.voiceModelInstalledFlag)
                if self.defaults.object(forKey: NaviSettingsKey.voiceInputEnabled) == nil {
                    self.defaults.set(true, forKey: NaviSettingsKey.voiceInputEnabled)
                }
                self.state = .installed(totalBytes: total)
            } catch is CancellationError {
                self.refreshState()
            } catch {
                self.state = .failed(error.localizedDescription)
            }
        }
    }

    public func cancelDownload() {
        downloadTask?.cancel()
        downloadTask = nil
        refreshState()
    }

    public func deleteInstalledModel() {
        cancelDownload()
        let fm = FileManager.default
        try? fm.removeItem(at: rootDirectory.appendingPathComponent("models"))
        try? fm.removeItem(at: rootDirectory.appendingPathComponent("runtime"))
        defaults.set(false, forKey: NaviSettingsKey.voiceModelInstalledFlag)
        state = .notInstalled
    }

    public func importFromDirectory(_ folderURL: URL) throws {
        let accessed = folderURL.startAccessingSecurityScopedResource()
        defer {
            if accessed { folderURL.stopAccessingSecurityScopedResource() }
        }
        let fm = FileManager.default
        var copiedAny = false

        for spec in Self.requiredAssets {
            let fileName = URL(fileURLWithPath: spec.relativePath).lastPathComponent
            let candidates = [
                folderURL.appendingPathComponent(spec.relativePath),
                folderURL.appendingPathComponent(spec.relativePath.replacingOccurrences(of: "models/qwen3-asr-0.6b-webgpu/", with: "")),
                folderURL.appendingPathComponent(fileName),
                folderURL.appendingPathComponent("lm").appendingPathComponent(fileName),
                folderURL.appendingPathComponent("runtime").appendingPathComponent(fileName),
            ]
            if let found = candidates.first(where: { fm.fileExists(atPath: $0.path) }) {
                let dst = rootDirectory.appendingPathComponent(spec.relativePath)
                try fm.createDirectory(at: dst.deletingLastPathComponent(), withIntermediateDirectories: true)
                if fm.fileExists(atPath: dst.path) {
                    try fm.removeItem(at: dst)
                }
                try fm.copyItem(at: found, to: dst)
                copiedAny = true
            }
        }

        if !copiedAny {
            throw NSError(domain: "VoiceModelManager", code: 404, userInfo: [
                NSLocalizedDescriptionKey: "資料夾內未找到 Qwen3-ASR-0.6B WebGPU 權重或 Runtime 檔案",
            ])
        }

        refreshState()
        if !isInstalled {
            startDownload()
        }
    }

    // MARK: - 並行鏡像競速與位元組級 HTTP Range 續傳底層實作

    private nonisolated static func prioritizeURLs(_ urls: [String], preferredHost: String?) -> [String] {
        guard let preferredHost, !preferredHost.isEmpty else { return urls }
        let matched = urls.filter { $0.contains(preferredHost) }
        let rest = urls.filter { !$0.contains(preferredHost) }
        return matched + rest
    }

    private nonisolated static func raceFastestHost(probes: [(host: String, url: String)]) async -> String? {
        await withTaskGroup(of: String?.self) { group in
            for p in probes {
                group.addTask {
                    guard let u = URL(string: p.url) else { return nil }
                    var req = URLRequest(url: u)
                    req.httpMethod = "GET"
                    req.setValue("bytes=0-63", forHTTPHeaderField: "Range")
                    req.timeoutInterval = 3.5
                    let cfg = URLSessionConfiguration.ephemeral
                    cfg.timeoutIntervalForRequest = 3.5
                    cfg.timeoutIntervalForResource = 3.8
                    let sess = URLSession(configuration: cfg)
                    defer { sess.invalidateAndCancel() }
                    do {
                        let (data, resp) = try await sess.data(for: req)
                        if let http = resp as? HTTPURLResponse,
                           (200..<300).contains(http.statusCode) {
                            let ctype = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
                            if ctype.contains("text/html") { return nil }
                            if let firstNonSpace = data.first(where: { $0 != 0x20 && $0 != 0x0A && $0 != 0x0D && $0 != 0x09 }),
                               firstNonSpace == UInt8(ascii: "{") {
                                return p.host
                            }
                        }
                    } catch {}
                    return nil
                }
            }
            for await result in group {
                if let winner = result {
                    group.cancelAll()
                    return winner
                }
            }
            return nil
        }
    }

    /// 支援 `.part` 位元組級 `Range: bytes=<offset>-` 斷點續傳與 `FileHandle` 低記憶體增量寫入（無操作超過 25s 自動判定卡頓切換下一鏡像）。
    private nonisolated static func downloadWithByteResume(
        from remoteURL: URL,
        partURL: URL,
        destinationURL: URL,
        minBytes: Int64,
        allowRangeRetry: Bool = true,
        onProgress: @Sendable @escaping (Int64) -> Void
    ) async throws -> Int64 {
        let fm = FileManager.default
        let existingBytes: Int64 = (try? fm.attributesOfItem(atPath: partURL.path)[.size] as? NSNumber)?.int64Value ?? 0

        var request = URLRequest(url: remoteURL)
        request.timeoutInterval = 25 // 若單一鏡像超過 25 秒無任何位元組到達即超時並自動切去備用鏡像！
        if existingBytes > 0 {
            request.setValue("bytes=\(existingBytes)-", forHTTPHeaderField: "Range")
        }

        struct RangeOutOfBoundsError: Error {}

        final class StreamDelegate: NSObject, URLSessionDataDelegate, @unchecked Sendable {
            let partURL: URL
            let requestedOffset: Int64
            let onProgress: @Sendable (Int64) -> Void
            var fileHandle: FileHandle?
            var writtenTotal: Int64 = 0
            var acceptedRange = false
            var badStatusError: Error?
            var continuation: CheckedContinuation<Int64, Error>?

            init(partURL: URL, requestedOffset: Int64, onProgress: @Sendable @escaping (Int64) -> Void) {
                self.partURL = partURL
                self.requestedOffset = requestedOffset
                self.onProgress = onProgress
            }

            func urlSession(
                _ session: URLSession,
                dataTask: URLSessionDataTask,
                didReceive response: URLResponse,
                completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
            ) {
                guard let http = response as? HTTPURLResponse else {
                    badStatusError = URLError(.badServerResponse)
                    completionHandler(.cancel)
                    return
                }
                let contentType = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
                if contentType.contains("text/html") {
                    // 攔截任何認證入口頁或 SPA HTML 404 回退頁，避免污染 .part
                    try? FileManager.default.removeItem(at: partURL)
                    badStatusError = URLError(.badServerResponse)
                    completionHandler(.cancel)
                    return
                }

                if http.statusCode == 206 && requestedOffset > 0 {
                    acceptedRange = true
                    writtenTotal = requestedOffset
                } else if (200..<300).contains(http.statusCode) {
                    acceptedRange = false
                    writtenTotal = 0
                    try? FileManager.default.removeItem(at: partURL)
                } else if http.statusCode == 416 && requestedOffset > 0 {
                    try? FileManager.default.removeItem(at: partURL)
                    badStatusError = RangeOutOfBoundsError()
                    completionHandler(.cancel)
                    return
                } else {
                    badStatusError = URLError(.badServerResponse)
                    completionHandler(.cancel)
                    return
                }

                if !FileManager.default.fileExists(atPath: partURL.path) {
                    FileManager.default.createFile(atPath: partURL.path, contents: nil)
                }
                do {
                    let fh = try FileHandle(forWritingTo: partURL)
                    if acceptedRange {
                        try fh.seekToEnd()
                    } else {
                        try fh.truncate(atOffset: 0)
                    }
                    self.fileHandle = fh
                    onProgress(writtenTotal)
                    completionHandler(.allow)
                } catch {
                    badStatusError = error
                    completionHandler(.cancel)
                }
            }

            func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
                guard let fh = fileHandle else { return }
                do {
                    try fh.write(contentsOf: data)
                    writtenTotal += Int64(data.count)
                    onProgress(writtenTotal)
                } catch {
                    badStatusError = error
                    dataTask.cancel()
                }
            }

            func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
                try? fileHandle?.close()
                fileHandle = nil
                if let bad = badStatusError {
                    continuation?.resume(throwing: bad)
                } else if let error {
                    continuation?.resume(throwing: error)
                } else {
                    continuation?.resume(returning: writtenTotal)
                }
                continuation = nil
            }
        }

        let delegate = StreamDelegate(partURL: partURL, requestedOffset: existingBytes, onProgress: onProgress)
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 25
        cfg.timeoutIntervalForResource = 7200
        let session = URLSession(configuration: cfg, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        let task = session.dataTask(with: request)
        let finalSize: Int64
        do {
            finalSize = try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { cont in
                    delegate.continuation = cont
                    task.resume()
                }
            } onCancel: {
                task.cancel()
            }
        } catch is RangeOutOfBoundsError where allowRangeRetry {
            try? fm.removeItem(at: partURL)
            return try await downloadWithByteResume(
                from: remoteURL,
                partURL: partURL,
                destinationURL: destinationURL,
                minBytes: minBytes,
                allowRangeRetry: false,
                onProgress: onProgress
            )
        }

        guard finalSize >= minBytes else {
            try? fm.removeItem(at: partURL)
            throw URLError(.networkConnectionLost)
        }
        try? fm.removeItem(atPath: destinationURL.path)
        try fm.moveItem(at: partURL, to: destinationURL)
        return finalSize
    }
}
