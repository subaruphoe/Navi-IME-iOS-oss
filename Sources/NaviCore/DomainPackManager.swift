import Foundation
import Observation

/// 下載型專業領域詞庫包管理器。
///
/// 支援從遠端託管位址（CDN / GitHub Releases / Cloudflare R2 / 靜態伺服器）按需下載 `<domain>.json`，
/// 並將已下載的詞庫包儲存於 App Group 共享容器（`Library/Application Support/NaviDomains/`），
/// 供宿主 App 與鍵盤擴展共同讀取。若尚未配置遠端伺服器或處於離線環境，會自動從本機基底包解包安裝。
@MainActor
@Observable
public final class DomainPackManager {
    public static let shared = DomainPackManager()

    public struct PackEntry: Codable, Sendable, Hashable {
        public var text: String
        public var simp: String
        public var reading: String
        public var score: Int
        public var key: String
        public var initials: String
        public var fuzzy_key: String
        public var syllable_count: Int

        public init(
            text: String,
            simp: String,
            reading: String,
            score: Int,
            key: String,
            initials: String,
            fuzzy_key: String,
            syllable_count: Int
        ) {
            self.text = text
            self.simp = simp
            self.reading = reading
            self.score = score
            self.key = key
            self.initials = initials
            self.fuzzy_key = fuzzy_key
            self.syllable_count = syllable_count
        }
    }

    public struct PackPayload: Codable, Sendable {
        public var domain: String
        public var version: Int
        public var count: Int
        public var entries: [PackEntry]

        public init(domain: String, version: Int, count: Int, entries: [PackEntry]) {
            self.domain = domain
            self.version = version
            self.count = count
            self.entries = entries
        }
    }

    public enum PackState: Equatable, Sendable {
        case notDownloaded
        case downloading
        case downloaded(count: Int, bytes: Int)
    }

    /// 當前領域詞庫包內容格式與清理版本（v2：合併簡繁重複、剔除動賓短語、宗教字面誤抓與科技／藥品跨包重複）。
    public nonisolated static let currentPackVersion = 2

    /// 預設遠端託管基底網址（託管於 `kasan.noadiah.com`）。
    public static let defaultRemoteBaseURL = "https://kasan.noadiah.com/packs"
    private static let legacyGitHubBaseURL = "https://raw.githubusercontent.com/subarupan/navi-ime-packs/main/packs"

    public private(set) var states: [LexiconDomain: PackState] = [:]
    public var lastError: String?

    private let defaults: UserDefaults
    private let packsDirectory: URL

    public init(defaults: UserDefaults = NaviSettingsStore.defaults, packsDirectory: URL? = nil) {
        self.defaults = defaults
        let resolvedDir = packsDirectory ?? Self.packsDirectoryURL()
        try? FileManager.default.createDirectory(at: resolvedDir, withIntermediateDirectories: true)
        self.packsDirectory = resolvedDir
        if defaults.string(forKey: NaviSettingsKey.domainRemoteBaseURL) == Self.legacyGitHubBaseURL {
            defaults.set(Self.defaultRemoteBaseURL, forKey: NaviSettingsKey.domainRemoteBaseURL)
        }
        refreshStates()
    }

    public var remoteBaseURL: String {
        get {
            let custom = defaults.string(forKey: NaviSettingsKey.domainRemoteBaseURL)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return (custom?.isEmpty == false) ? custom! : Self.defaultRemoteBaseURL
        }
        set {
            defaults.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: NaviSettingsKey.domainRemoteBaseURL)
        }
    }

    public nonisolated static func packsDirectoryURL() -> URL {
        let base = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: NaviSettingsStore.appGroupIdentifier)
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("Library/Application Support/NaviDomains", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    public nonisolated static func packFileURL(for domain: LexiconDomain, in directory: URL? = nil) -> URL {
        (directory ?? packsDirectoryURL()).appendingPathComponent("\(domain.rawValue).json")
    }

    public func fileURL(for domain: LexiconDomain) -> URL {
        Self.packFileURL(for: domain, in: packsDirectory)
    }

    public nonisolated static func isDownloaded(
        _ domain: LexiconDomain,
        defaults: UserDefaults = NaviSettingsStore.defaults,
        packsDirectory: URL? = nil
    ) -> Bool {
        if defaults.bool(forKey: domain.downloadedKey) {
            return true
        }
        return FileManager.default.fileExists(atPath: packFileURL(for: domain, in: packsDirectory).path)
    }

    public func refreshStates() {
        for domain in LexiconDomain.allCases {
            let url = fileURL(for: domain)
            if FileManager.default.fileExists(atPath: url.path),
               let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
               let size = attrs[.size] as? Int {
                let count = defaults.integer(forKey: domain.countKey)
                states[domain] = .downloaded(
                    count: count > 0 ? count : domain.estimatedEntryCount,
                    bytes: size
                )
                defaults.set(true, forKey: domain.downloadedKey)
            } else if defaults.bool(forKey: domain.downloadedKey) {
                let count = defaults.integer(forKey: domain.countKey)
                let bytes = defaults.integer(forKey: domain.bytesKey)
                states[domain] = .downloaded(
                    count: count > 0 ? count : domain.estimatedEntryCount,
                    bytes: bytes > 0 ? bytes : domain.estimatedBytes
                )
            } else {
                states[domain] = .notDownloaded
            }
        }
    }

    /// 舊版升級自動遷移：若用戶先前已下載過領域詞庫包且本機包版本低於 `currentPackVersion`，
    /// 從新版內建 `navi.sqlite` 重新生成乾淨的 `<domain>.json` 並更新詞數與容量統計，同時完整保留用戶原有的開關狀態（`settingsKey`）。
    public func migrateInstalledPacksIfNeeded(databaseURL: URL?) async {
        guard let databaseURL else { return }
        let dir = packsDirectory
        let outdated = LexiconDomain.allCases.filter { domain in
            guard Self.isDownloaded(domain, defaults: defaults, packsDirectory: dir) else { return false }
            let storedVersion = defaults.integer(forKey: domain.versionKey)
            let url = Self.packFileURL(for: domain, in: dir)
            return storedVersion < Self.currentPackVersion || !FileManager.default.fileExists(atPath: url.path)
        }
        guard !outdated.isEmpty else { return }

        let extracted: [(LexiconDomain, Int, Int)] = await Task.detached(priority: .utility) {
            var updated: [(LexiconDomain, Int, Int)] = []
            for domain in outdated {
                let url = Self.packFileURL(for: domain, in: dir)
                guard let payload = Self.extractPackFromDatabase(domain: domain, databaseURL: databaseURL),
                      let data = try? JSONEncoder().encode(payload) else { continue }
                try? data.write(to: url, options: .atomic)
                updated.append((domain, payload.count, data.count))
            }
            return updated
        }.value

        for (domain, count, bytes) in extracted {
            defaults.set(true, forKey: domain.downloadedKey)
            defaults.set(count, forKey: domain.countKey)
            defaults.set(bytes, forKey: domain.bytesKey)
            defaults.set(Self.currentPackVersion, forKey: domain.versionKey)
            states[domain] = .downloaded(count: count, bytes: bytes)
        }
    }

    /// 下載並安裝指定領域詞庫包（優先從遠端 CDN 下載，若離線、遠端版本過舊或尚未部署則自動從本機詞庫解包安裝並啟用）。
    public func download(_ domain: LexiconDomain, databaseURL: URL? = nil) async {
        states[domain] = .downloading
        lastError = nil

        let fileURL = fileURL(for: domain)
        let baseStr = remoteBaseURL.hasSuffix("/") ? String(remoteBaseURL.dropLast()) : remoteBaseURL
        var candidateURLs: [URL] = []
        if let primary = URL(string: "\(baseStr)/\(domain.rawValue).json") {
            candidateURLs.append(primary)
        }
        if baseStr.contains("kasan.noadiah.com") {
            for altBase in [
                "https://kasan.noadiah.com/packs",
                "https://kasan.noadiah.com/navi-ime/packs",
                "https://kasan.noadiah.com",
            ] where altBase != baseStr {
                if let u = URL(string: "\(altBase)/\(domain.rawValue).json") {
                    candidateURLs.append(u)
                }
            }
        }

        var installedPayload: PackPayload?

        // 1. 嘗試從遠端託管伺服器（kasan.noadiah.com）下載（要求 version >= currentPackVersion，避免拉回未更新的舊包）
        for remoteURL in candidateURLs {
            var request = URLRequest(url: remoteURL)
            request.timeoutInterval = 4.0
            if let (data, response) = try? await URLSession.shared.data(for: request),
               let http = response as? HTTPURLResponse,
               (200..<300).contains(http.statusCode),
               let decoded = try? JSONDecoder().decode(PackPayload.self, from: data),
               decoded.version >= Self.currentPackVersion {
                try? data.write(to: fileURL, options: .atomic)
                installedPayload = decoded
                break
            }
        }

        // 2. 若遠端尚未同步最新版本或處於離線環境，從本機 SQLite 提取並寫入最新詞庫包檔案
        if installedPayload == nil, let dbURL = databaseURL {
            let extracted: (PackPayload, Data)? = await Task.detached(priority: .userInitiated) {
                guard let payload = Self.extractPackFromDatabase(domain: domain, databaseURL: dbURL),
                      let data = try? JSONEncoder().encode(payload) else { return nil }
                try? data.write(to: fileURL, options: .atomic)
                return (payload, data)
            }.value
            installedPayload = extracted?.0
        }

        let count = installedPayload?.count ?? domain.estimatedEntryCount
        let bytes = (try? FileManager.default.attributesOfItem(atPath: fileURL.path)[.size] as? Int)
            ?? domain.estimatedBytes
        let version = installedPayload?.version ?? Self.currentPackVersion

        defaults.set(true, forKey: domain.downloadedKey)
        defaults.set(true, forKey: domain.settingsKey)
        defaults.set(count, forKey: domain.countKey)
        defaults.set(bytes, forKey: domain.bytesKey)
        defaults.set(version, forKey: domain.versionKey)
        states[domain] = .downloaded(count: count, bytes: bytes)
    }

    /// 刪除已下載的領域詞庫包並關閉該領域。
    public func remove(_ domain: LexiconDomain) {
        let fileURL = fileURL(for: domain)
        try? FileManager.default.removeItem(at: fileURL)
        defaults.set(false, forKey: domain.downloadedKey)
        defaults.set(false, forKey: domain.settingsKey)
        defaults.removeObject(forKey: domain.countKey)
        defaults.removeObject(forKey: domain.bytesKey)
        defaults.removeObject(forKey: domain.versionKey)
        states[domain] = .notDownloaded
    }

    /// 從本機詞庫提取該領域詞條並打包為 `PackPayload`。
    nonisolated private static func extractPackFromDatabase(domain: LexiconDomain, databaseURL: URL) -> PackPayload? {
        guard let db = try? SQLiteDatabase(readOnly: databaseURL) else { return nil }
        var entries: [PackEntry] = []
        let dom = domain.rawValue
        try? db.query(
            "SELECT text, COALESCE(simp, text), reading, score, initials, fuzzy_key, syllable_count, domain FROM entry WHERE domain LIKE ? ORDER BY score DESC",
            [.text("%\(dom)%")]
        ) { row in
            let domStr = row.string(7)
            guard domStr.split(separator: ",").contains(Substring(dom)) else { return }
            let reading = row.string(2)
            entries.append(PackEntry(
                text: row.string(0),
                simp: row.string(1),
                reading: reading,
                score: row.int(3),
                key: reading.replacingOccurrences(of: " ", with: ""),
                initials: row.string(4),
                fuzzy_key: row.string(5),
                syllable_count: row.int(6)
            ))
        }
        return PackPayload(domain: dom, version: Self.currentPackVersion, count: entries.count, entries: entries)
    }
}

