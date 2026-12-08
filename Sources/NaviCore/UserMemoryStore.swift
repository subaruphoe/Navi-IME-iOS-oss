import Foundation

/// 用戶輸入記憶庫：
/// 1. `unigrams` 僅記錄詞庫外、不含語法虛詞簇的 `2–5` 字用戶自組詞（組 1 趟即記牢，存規範吳語學堂讀音以支援跨方案召回）；
/// 2. `bigrams` 僅記錄實詞間的上下文搭配（供上屏後聯想預測列使用，不干預組字期詞庫固有詞頻與正字法偏好）；
/// 3. 採用雙層 LFU-Aging 高低水位線淘汰（`> 1500` 壓回 `1200`），容量永久封頂；
/// 4. 主體持久化於 App Group 獨立原子檔案 `Library/Application Support/NaviMemory/typing_memory.json`（自動遷移舊版 `UserDefaults` 鍵），
///    平時於鍵盤收起／App 退至背景時非阻塞寫入，並以 20 秒靜止閒置作為保底，支援 iCloud 雲端備份與 JSON 導入／導出。
public final class UserMemoryStore: @unchecked Sendable {
    public struct LearnedItem: Codable, Hashable, Sendable {
        public var text: String
        public var reading: String
        public var count: Int
        public var lastUsed: Int
        public var isUserCoined: Bool

        public init(text: String, reading: String, count: Int, lastUsed: Int, isUserCoined: Bool = true) {
            self.text = text
            self.reading = reading
            self.count = count
            self.lastUsed = lastUsed
            self.isUserCoined = isUserCoined
        }

        private enum CodingKeys: String, CodingKey {
            case text, reading, count, lastUsed, isUserCoined
        }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.text = try container.decode(String.self, forKey: .text)
            self.reading = try container.decode(String.self, forKey: .reading)
            self.count = try container.decode(Int.self, forKey: .count)
            self.lastUsed = try container.decode(Int.self, forKey: .lastUsed)
            self.isUserCoined = try container.decodeIfPresent(Bool.self, forKey: .isUserCoined) ?? false
        }
    }

    public struct BigramStat: Codable, Equatable, Sendable {
        public var count: Int
        public var lastUsed: Int

        public init(count: Int, lastUsed: Int) {
            self.count = count
            self.lastUsed = lastUsed
        }
    }

    public struct Stats: Equatable, Sendable {
        public var wordCount: Int
        public var bigramCount: Int
        public var revision: Int

        public init(wordCount: Int = 0, bigramCount: Int = 0, revision: Int = 0) {
            self.wordCount = wordCount
            self.bigramCount = bigramCount
            self.revision = revision
        }
    }

    public struct LearnedEntrySummary: Identifiable, Equatable, Sendable {
        public var id: String { "\(inputKey):\(text)" }
        public var inputKey: String
        public var text: String
        public var reading: String
        public var count: Int
        public var lastUsed: Int

        public init(inputKey: String, text: String, reading: String, count: Int, lastUsed: Int) {
            self.inputKey = inputKey
            self.text = text
            self.reading = reading
            self.count = count
            self.lastUsed = lastUsed
        }
    }

    public struct BackupArchive: Codable, Equatable, Sendable {
        public var schemaVersion: Int
        public var exportedAt: Date
        public var revision: Int
        public var unigrams: [String: [LearnedItem]]
        public var bigrams: [String: [String: Int]]
        public var bigramStats: [String: [String: BigramStat]]?
        public var selectionPrefs: [String: [String: BigramStat]]?

        public init(
            schemaVersion: Int = 2,
            exportedAt: Date = Date(),
            revision: Int = 0,
            unigrams: [String: [LearnedItem]] = [:],
            bigrams: [String: [String: Int]] = [:],
            bigramStats: [String: [String: BigramStat]]? = nil,
            selectionPrefs: [String: [String: BigramStat]]? = nil
        ) {
            self.schemaVersion = schemaVersion
            self.exportedAt = exportedAt
            self.revision = revision
            self.unigrams = unigrams
            self.bigrams = bigrams
            self.bigramStats = bigramStats
            self.selectionPrefs = selectionPrefs
        }
    }

    public struct ICloudBackupInfo: Equatable, Sendable {
        public var backedUpAt: Date
        public var wordCount: Int
        public var bigramCount: Int

        public init(backedUpAt: Date, wordCount: Int, bigramCount: Int) {
            self.backedUpAt = backedUpAt
            self.wordCount = wordCount
            self.bigramCount = bigramCount
        }
    }

    public enum BackupError: LocalizedError, Equatable {
        case invalidJSONData
        case noICloudBackupFound
        case iCloudUnavailable

        public var errorDescription: String? {
            switch self {
            case .invalidJSONData:
                return "備份檔案格式弗正確，嘸沒辦法解析打字記憶。"
            case .noICloudBackupFound:
                return "iCloud 裏向暫時嘸沒尋着打字記憶備份。"
            case .iCloudUnavailable:
                return "請先扗系統設定裏向登入 iCloud 並開啟 iCloud 雲碟。"
            }
        }
    }

    public struct ICloudKVSState: Equatable, Sendable {
        public var timestamp: Double
        public var wordCount: Int
        public var bigramCount: Int
        public var revision: Int
        public var compressedPayload: Data?
        public var legacyRawPayload: Data?

        public init(
            timestamp: Double = 0,
            wordCount: Int = 0,
            bigramCount: Int = 0,
            revision: Int = 0,
            compressedPayload: Data? = nil,
            legacyRawPayload: Data? = nil
        ) {
            self.timestamp = timestamp
            self.wordCount = wordCount
            self.bigramCount = bigramCount
            self.revision = revision
            self.compressedPayload = compressedPayload
            self.legacyRawPayload = legacyRawPayload
        }
    }

    /// iCloud 儲存後端介面（測試可注入隔離目錄）。
    public protocol ICloudStorageBackend: Sendable {
        /// 主線程安全的快速登入檢查（`FileManager.default.ubiquityIdentityToken != nil`）。
        func isAccountAvailable() -> Bool
        /// 於背景執行緒解析 Ubiquity Container 內的 `Documents/NaviTypingMemory.json`。切勿在主線程直接呼叫。
        func resolveUbiquityDocumentURL() -> URL?
        /// 讀取輕量 KVS 備份元數據（及小型 LZFSE 壓縮後備）。
        func readKVSState() -> ICloudKVSState
        /// 寫入輕量 KVS 備份元數據（及不超額時的壓縮後備），並清理舊版未壓縮大鍵。
        func writeKVSState(_ state: ICloudKVSState)
    }

    public struct SystemICloudStorageBackend: ICloudStorageBackend {
        public init() {}

        public func isAccountAvailable() -> Bool {
            FileManager.default.ubiquityIdentityToken != nil
        }

        public func resolveUbiquityDocumentURL() -> URL? {
            let fm = FileManager.default
            let base = fm.url(forUbiquityContainerIdentifier: NaviSettingsStore.iCloudContainerIdentifier)
                ?? fm.url(forUbiquityContainerIdentifier: nil)
            return base?
                .appendingPathComponent("Documents", isDirectory: true)
                .appendingPathComponent(UserMemoryStore.defaultBackupFilename, isDirectory: false)
        }

        public func readKVSState() -> ICloudKVSState {
            let kvs = NSUbiquitousKeyValueStore.default
            return ICloudKVSState(
                timestamp: kvs.double(forKey: NaviSettingsKey.lastICloudBackupTimestamp),
                wordCount: Int(kvs.longLong(forKey: NaviSettingsKey.lastICloudBackupWordCount)),
                bigramCount: Int(kvs.longLong(forKey: NaviSettingsKey.lastICloudBackupBigramCount)),
                revision: Int(kvs.longLong(forKey: NaviSettingsKey.lastICloudBackupRevision)),
                compressedPayload: kvs.data(forKey: UserMemoryStore.iCloudCompressedStorageKey),
                legacyRawPayload: kvs.data(forKey: UserMemoryStore.iCloudStorageKey)
            )
        }

        public func writeKVSState(_ state: ICloudKVSState) {
            let kvs = NSUbiquitousKeyValueStore.default
            // 移除舊版未壓縮 JSON 大鍵，避免觸及 KVS 1MB 總配額上限
            kvs.removeObject(forKey: UserMemoryStore.iCloudStorageKey)
            if let compressed = state.compressedPayload {
                kvs.set(compressed, forKey: UserMemoryStore.iCloudCompressedStorageKey)
            } else {
                kvs.removeObject(forKey: UserMemoryStore.iCloudCompressedStorageKey)
            }
            kvs.set(state.timestamp, forKey: NaviSettingsKey.lastICloudBackupTimestamp)
            kvs.set(Int64(state.wordCount), forKey: NaviSettingsKey.lastICloudBackupWordCount)
            kvs.set(Int64(state.bigramCount), forKey: NaviSettingsKey.lastICloudBackupBigramCount)
            kvs.set(Int64(state.revision), forKey: NaviSettingsKey.lastICloudBackupRevision)
            kvs.synchronize()
        }
    }

    public static let currentMigrationVersion = 1

    private struct Payload: Codable {
        var schemaVersion: Int = 2
        var migrationVersion: Int = UserMemoryStore.currentMigrationVersion
        var revision: Int = 0
        var unigrams: [String: [LearnedItem]] = [:]
        var bigramStats: [String: [String: BigramStat]] = [:]
        /// 輸入鍵 → 選詞動態偏好（如 `"l" → ["text:了": BigramStat, "tag:{leq/laq}": BigramStat]`），
        /// 採用競爭衰減（上限 `maxSelectionCount = 4`）讓單聲母／同音候選（含不同虛詞組）隨近期選用習慣靈活調整，同時不寫入 `unigrams` 亦不影響正字法組內寫法。
        var selectionPrefs: [String: [String: BigramStat]] = [:]

        init(
            schemaVersion: Int = 2,
            migrationVersion: Int = UserMemoryStore.currentMigrationVersion,
            revision: Int = 0,
            unigrams: [String: [LearnedItem]] = [:],
            bigramStats: [String: [String: BigramStat]] = [:],
            selectionPrefs: [String: [String: BigramStat]] = [:]
        ) {
            self.schemaVersion = schemaVersion
            self.migrationVersion = migrationVersion
            self.revision = revision
            self.unigrams = unigrams
            self.bigramStats = bigramStats
            self.selectionPrefs = selectionPrefs
        }

        private enum CodingKeys: String, CodingKey {
            case schemaVersion, migrationVersion, revision, unigrams, bigramStats, bigrams, selectionPrefs
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let rev = try container.decodeIfPresent(Int.self, forKey: .revision) ?? 0
            self.schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
            // 舊版升級存檔（無 migrationVersion 欄位）預設為 0，觸發一次性詞庫對齊清洗（剔除舊版誤標為自組詞的虛詞短語與既有詞庫詞、正規化跨方案讀音）
            self.migrationVersion = try container.decodeIfPresent(Int.self, forKey: .migrationVersion) ?? 0
            self.revision = rev
            let rawUnigrams = try container.decodeIfPresent([String: [LearnedItem]].self, forKey: .unigrams) ?? [:]
            self.unigrams = UserMemoryStore.sanitizeUnigrams(rawUnigrams)

            if let stats = try container.decodeIfPresent([String: [String: BigramStat]].self, forKey: .bigramStats) {
                self.bigramStats = UserMemoryStore.sanitizeBigramStats(stats)
            } else if let legacy = try container.decodeIfPresent([String: [String: Int]].self, forKey: .bigrams) {
                var migrated: [String: [String: BigramStat]] = [:]
                for (prev, nextMap) in legacy where UserMemoryStore.isCleanBigramContext(prev, maxLen: 8) {
                    var cleanNext: [String: BigramStat] = [:]
                    for (nextWord, count) in nextMap where UserMemoryStore.isCleanTokenText(nextWord, maxLen: 6) && count > 0 {
                        cleanNext[nextWord] = BigramStat(count: count, lastUsed: rev)
                    }
                    if !cleanNext.isEmpty {
                        migrated[prev] = cleanNext
                    }
                }
                self.bigramStats = migrated
            } else {
                self.bigramStats = [:]
            }

            if let rawPrefs = try container.decodeIfPresent([String: [String: BigramStat]].self, forKey: .selectionPrefs) {
                self.selectionPrefs = UserMemoryStore.sanitizeSelectionPrefs(rawPrefs)
            } else {
                self.selectionPrefs = [:]
            }
        }

        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(2, forKey: .schemaVersion)
            try container.encode(migrationVersion, forKey: .migrationVersion)
            try container.encode(revision, forKey: .revision)
            try container.encode(unigrams, forKey: .unigrams)
            try container.encode(bigramStats, forKey: .bigramStats)
            if !selectionPrefs.isEmpty {
                try container.encode(selectionPrefs, forKey: .selectionPrefs)
            }
        }

        var legacyBigramCounts: [String: [String: Int]] {
            var out: [String: [String: Int]] = [:]
            out.reserveCapacity(bigramStats.count)
            for (prev, nextMap) in bigramStats {
                var counts: [String: Int] = [:]
                counts.reserveCapacity(nextMap.count)
                for (word, stat) in nextMap where stat.count > 0 {
                    counts[word] = stat.count
                }
                if !counts.isEmpty {
                    out[prev] = counts
                }
            }
            return out
        }
    }

    private struct UndoSnapshot {
        let previousRevision: Int
        let previousDirty: Bool
        var unigramEntries: [String: [LearnedItem]?] = [:]
        var bigramEntries: [String: [String: BigramStat]?] = [:]
        var selectionPrefEntries: [String: [String: BigramStat]?] = [:]
    }

    /// 舊版 `UserDefaults` 大物件儲存鍵（僅供自動升級遷移讀取並清除，新版本一律寫入 `typing_memory.json`）。
    public static let storageKey = "navi.userMemory.v1"
    private static let testDirectoryDefaultsKey = "navi.userMemory.testStorageDir"
    public static let defaultStorageFilename = "typing_memory.json"
    public static let iCloudStorageKey = "navi.icloud.userMemory.v1"
    public static let iCloudCompressedStorageKey = "navi.icloud.userMemory.lzfse.v1"
    public static let defaultBackupFilename = "NaviTypingMemory.json"
    /// KVS 壓縮後備單鍵安全上限（512KB，遠低於 iCloud KVS 1MB 總額限制；超過時主體僅存 iCloud Documents）。
    public static let maxKVSPayloadBytes = 512 * 1024

    // MARK: - LFU-Aging 水位線與配額參數

    public var maxUnigramsPerKey = 6
    public var unigramHighWatermark = 1500
    public var unigramLowWatermark = 1200
    public var maxBigramsPerContext = 8
    public var bigramPerContextTarget = 6
    public var bigramHighWatermark = 1500
    public var bigramLowWatermark = 1200
    public var maxSelectionCount = 4
    public var maxSelectionTargetsPerKey = 6
    public var selectionHighWatermark = 1200
    public var selectionLowWatermark = 900

    private let lock = NSLock()
    /// 序列化磁碟落盤與跨進程檔案重載操作（鎖序：`persistenceLock` → 短暫取 `lock` 快照／交換 → 釋放 `lock` 後才做磁碟 I/O 與 `UserDefaults` 計數更新）。
    /// 嚴禁在持有 `lock` 期間執行檔案讀寫或 `UserDefaults.set`，確保打字執行緒永不被磁碟或 `cfprefsd` 通知阻塞。
    private let persistenceLock = NSLock()
    private let defaults: UserDefaults?
    public let storageFileURL: URL?
    private let iCloudBackend: any ICloudStorageBackend
    private var payload = Payload()
    private var lastSyncedCounter: Int = -1
    private var mutationGeneration: UInt64 = 0
    private var _unigramRevision: Int = 0
    private var cachedCoinedItems: [(inputKey: String, item: LearnedItem)] = []
    private var lastUndoSnapshot: UndoSnapshot?

    public static func defaultStorageDirectoryURL() -> URL {
        let base = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: NaviSettingsStore.appGroupIdentifier)
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("Library/Application Support/NaviMemory", isDirectory: true)
    }

    private static func resolveStorageFileURL(defaults: UserDefaults?, explicitDirectory: URL?) -> URL? {
        if let explicitDirectory {
            return explicitDirectory.appendingPathComponent(defaultStorageFilename, isDirectory: false)
        }
        guard let defaults else { return nil }
        if defaults === NaviSettingsStore.defaults {
            return defaultStorageDirectoryURL().appendingPathComponent(defaultStorageFilename, isDirectory: false)
        }
        // 單元測試注入獨立 UserDefaults(suiteName:) 時，在該 suite 內綁定專屬臨時目錄，
        // 既讓同一 suite 的多實例共享同一檔案，又絕不污染正式 App Group 或其他並行測試。
        let dirPath: String
        if let existing = defaults.string(forKey: testDirectoryDefaultsKey), !existing.isEmpty {
            dirPath = existing
        } else {
            let fresh = FileManager.default.temporaryDirectory
                .appendingPathComponent("navi-memory-suite-\(UUID().uuidString)", isDirectory: true)
                .path
            defaults.set(fresh, forKey: testDirectoryDefaultsKey)
            dirPath = fresh
        }
        return URL(fileURLWithPath: dirPath, isDirectory: true)
            .appendingPathComponent(defaultStorageFilename, isDirectory: false)
    }

    public convenience init(
        defaults: UserDefaults? = NaviSettingsStore.defaults,
        storageDirectoryURL: URL? = nil
    ) {
        self.init(
            defaults: defaults,
            storageDirectoryURL: storageDirectoryURL,
            iCloudBackend: SystemICloudStorageBackend()
        )
    }

    public init(
        defaults: UserDefaults?,
        storageDirectoryURL: URL? = nil,
        iCloudBackend: any ICloudStorageBackend
    ) {
        self.defaults = defaults
        self.iCloudBackend = iCloudBackend
        let fileURL = Self.resolveStorageFileURL(defaults: defaults, explicitDirectory: storageDirectoryURL)
        self.storageFileURL = fileURL

        if let fileURL, FileManager.default.fileExists(atPath: fileURL.path),
           let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode(Payload.self, from: data) {
            self.payload = decoded
            if defaults?.object(forKey: Self.storageKey) != nil {
                defaults?.removeObject(forKey: Self.storageKey)
            }
        } else if let defaults,
                  let legacyData = defaults.data(forKey: Self.storageKey),
                  let migrated = try? JSONDecoder().decode(Payload.self, from: legacyData) {
            // 自動升級遷移：將舊版 UserDefaults 內的記憶清洗（剔除舊非自組詞）後轉存為獨立 JSON 檔，並刪除 plist 大鍵
            self.payload = migrated
            if let fileURL, let encoded = try? JSONEncoder().encode(migrated) {
                try? FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? encoded.write(to: fileURL, options: .atomic)
                defaults.removeObject(forKey: Self.storageKey)
            }
        }

        if let defaults {
            self.lastSyncedCounter = defaults.integer(forKey: NaviSettingsKey.userMemoryCounter)
        }
        pruneUnigramsIfNeededLocked()
        pruneBigramsIfNeededLocked()
        pruneSelectionPrefsIfNeededLocked()
        rebuildCoinedCacheLocked()
    }

    /// 本地持久化檔案是否已建立於磁碟。
    public var hasPersistedFile: Bool {
        guard let storageFileURL else { return false }
        return FileManager.default.fileExists(atPath: storageFileURL.path)
    }

    public static func normalizeKey(_ input: String) -> String {
        let lower = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.hasPrefix("t9:") || lower.hasPrefix("mdt9:") {
            return ""
        }
        if lower.hasPrefix("md:") {
            let suffix = String(lower.dropFirst(3).filter { $0 >= "a" && $0 <= "z" })
            return suffix.isEmpty ? "" : "md:\(suffix)"
        }
        return String(lower.filter { $0 >= "a" && $0 <= "z" })
    }

    public static func normalizeSelectionKey(_ input: String) -> String {
        let lower = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lower.hasPrefix("lx:[") {
            let suffix = lower.dropFirst(3).filter {
                ($0 >= "a" && $0 <= "z") || ($0 >= "0" && $0 <= "9") || $0 == "_" || $0 == "[" || $0 == "]"
            }
            return "lx:" + String(suffix.prefix(24))
        }
        if lower.hasPrefix("mdt9:") {
            let suffix = String(lower.dropFirst(5).filter {
                ($0 >= "a" && $0 <= "z") || ($0 >= "2" && $0 <= "9")
            }.prefix(20))
            return suffix.isEmpty ? "" : "mdt9:" + suffix
        }
        if lower.hasPrefix("md:") {
            let suffix = String(lower.dropFirst(3).filter {
                $0 >= "a" && $0 <= "z"
            }.prefix(20))
            return suffix.isEmpty ? "" : "md:" + suffix
        }
        if lower.hasPrefix("t9:") {
            let suffix = String(lower.dropFirst(3).filter {
                ($0 >= "a" && $0 <= "z") || ($0 >= "2" && $0 <= "9")
            }.prefix(20))
            return suffix.isEmpty ? "" : "t9:" + suffix
        }
        return String(normalizeKey(input).prefix(16))
    }

    private static func isCleanBigramContext(_ text: String, maxLen: Int) -> Bool {
        let body = text.hasPrefix("md:") ? String(text.dropFirst(3)) : text
        return isCleanTokenText(body, maxLen: maxLen)
    }

    /// LFU-Aging 保留分數：`log2(count + 1) * 1000 - (currentRevision - lastUsed)`。
    /// 兼顧長期高頻核心搭配（對數頻次抗突發刷屏）與近期新鮮記憶（線性時間衰減淘汰一次性陳舊雜訊）。
    @inline(__always)
    public static func retentionScore(count: Int, lastUsed: Int, currentRevision: Int) -> Double {
        let freq = log2(Double(max(1, count) + 1)) * 1000.0
        let age = Double(max(0, currentRevision - lastUsed))
        return freq - age
    }

    private static func isCleanTokenText(_ text: String, maxLen: Int) -> Bool {
        guard !text.isEmpty, text.count <= maxLen else { return false }
        for scalar in text.unicodeScalars {
            if scalar.properties.isWhitespace || scalar.properties.isEmojiPresentation || (scalar.properties.isEmoji && scalar.value > 0x00FF) {
                return false
            }
            if CharacterSet.punctuationCharacters.contains(scalar) || CharacterSet.symbols.contains(scalar) {
                return false
            }
        }
        return true
    }

    private static func sanitizeUnigrams(_ raw: [String: [LearnedItem]]) -> [String: [LearnedItem]] {
        var out: [String: [LearnedItem]] = [:]
        for (rawKey, list) in raw {
            let key = normalizeKey(rawKey)
            guard !key.isEmpty else { continue }
            var dedup: [LearnedItem] = []
            for var item in list where item.isUserCoined
                && item.count > 0
                && (2...5).contains(item.text.count)
                && isCleanTokenText(item.text, maxLen: 5)
                && !item.reading.isEmpty
                && item.reading.split(separator: " ").count == item.text.count {
                item.isUserCoined = true
                if let idx = dedup.firstIndex(where: { $0.text == item.text }) {
                    dedup[idx].count = max(dedup[idx].count, item.count)
                    dedup[idx].lastUsed = max(dedup[idx].lastUsed, item.lastUsed)
                    if dedup[idx].reading.isEmpty && !item.reading.isEmpty {
                        dedup[idx].reading = item.reading
                    }
                } else {
                    dedup.append(item)
                }
            }
            if !dedup.isEmpty {
                out[key] = dedup
            }
        }
        return out
    }

    private static func sanitizeBigramStats(_ raw: [String: [String: BigramStat]]) -> [String: [String: BigramStat]] {
        var out: [String: [String: BigramStat]] = [:]
        for (prev, nextMap) in raw where isCleanBigramContext(prev, maxLen: 8) {
            var cleanNext: [String: BigramStat] = [:]
            for (nextWord, stat) in nextMap where isCleanTokenText(nextWord, maxLen: 6) && stat.count > 0 {
                cleanNext[nextWord] = stat
            }
            if !cleanNext.isEmpty {
                out[prev] = cleanNext
            }
        }
        return out
    }

    private static func sanitizeSelectionPrefs(_ raw: [String: [String: BigramStat]]) -> [String: [String: BigramStat]] {
        var out: [String: [String: BigramStat]] = [:]
        for (rawKey, targetMap) in raw {
            let key = normalizeSelectionKey(rawKey)
            guard !key.isEmpty, key.count <= 28 else { continue }
            var cleanMap: [String: BigramStat] = [:]
            for (target, stat) in targetMap where !target.isEmpty && target.count <= 24 && stat.count > 0 {
                cleanMap[target] = BigramStat(count: min(4, stat.count), lastUsed: stat.lastUsed)
            }
            if !cleanMap.isEmpty {
                out[key] = cleanMap
            }
        }
        return out
    }

    /// 舊版升級或導入舊備份後，是否尚待 `NaviLexiconEngine` 執行一次性詞庫與虛詞簇深度清洗。
    public var needsLexiconMigration: Bool {
        lock.withLock {
            payload.migrationVersion < Self.currentMigrationVersion
                && (!payload.unigrams.isEmpty || !payload.bigramStats.isEmpty)
        }
    }

    /// 由 `NaviLexiconEngine` 提供詞庫與虛詞簇判定，一次性清洗升級上來或舊備份導入的記憶，並標記 `migrationVersion` 完成（只持記憶體鎖，落盤由呼叫端在鎖外觸發）。
    @discardableResult
    public func applyLexiconMigration(
        _ transform: (
            _ unigrams: [String: [LearnedItem]],
            _ bigramStats: [String: [String: BigramStat]]
        ) -> (unigrams: [String: [LearnedItem]], bigramStats: [String: [String: BigramStat]])
    ) -> (changed: Bool, stats: Stats) {
        lock.withLock {
            guard payload.migrationVersion < Self.currentMigrationVersion else {
                return (false, Self.computeStats(for: payload))
            }
            let cleaned = transform(payload.unigrams, payload.bigramStats)
            let didModify = cleaned.unigrams != payload.unigrams || cleaned.bigramStats != payload.bigramStats
            payload.unigrams = cleaned.unigrams
            payload.bigramStats = cleaned.bigramStats
            payload.migrationVersion = Self.currentMigrationVersion
            if didModify {
                payload.revision += 1
            }
            pruneUnigramsIfNeededLocked()
            pruneBigramsIfNeededLocked()
            rebuildCoinedCacheLocked()
            lastUndoSnapshot = nil
            mutationGeneration &+= 1
            isDirty = true
            return (true, Self.computeStats(for: payload))
        }
    }

    private func rebuildCoinedCacheLocked() {
        var flat: [(inputKey: String, item: LearnedItem)] = []
        for (key, list) in payload.unigrams {
            for item in list where item.isUserCoined {
                flat.append((key, item))
            }
        }
        let rev = payload.revision
        flat.sort { lhs, rhs in
            let sA = Self.retentionScore(count: lhs.item.count, lastUsed: lhs.item.lastUsed, currentRevision: rev)
            let sB = Self.retentionScore(count: rhs.item.count, lastUsed: rhs.item.lastUsed, currentRevision: rev)
            if sA != sB { return sA > sB }
            if lhs.item.lastUsed != rhs.item.lastUsed { return lhs.item.lastUsed > rhs.item.lastUsed }
            return lhs.item.text < rhs.item.text
        }
        cachedCoinedItems = flat
        _unigramRevision &+= 1
    }

    /// 跨進程同步檢查：僅在 `viewWillAppear` 或管理介面打開時調用，若其他進程（如主 App）更新過 `userMemoryCounter`，
    /// 在 `self.lock` 之外從磁碟讀取最新 `typing_memory.json`，絕不在每次按鍵時觸發 I/O。
    public func reloadIfNeeded() {
        guard let defaults else { return }
        persistenceLock.withLock {
            let shouldLoad: Int? = lock.withLock {
                guard !isDirty else { return nil }
                let currentCounter = defaults.integer(forKey: NaviSettingsKey.userMemoryCounter)
                return currentCounter != lastSyncedCounter ? currentCounter : nil
            }
            guard let targetCounter = shouldLoad else { return }

            let loadedPayload: Payload
            if let fileURL = storageFileURL,
               FileManager.default.fileExists(atPath: fileURL.path),
               let data = try? Data(contentsOf: fileURL),
               let decoded = try? JSONDecoder().decode(Payload.self, from: data) {
                loadedPayload = decoded
            } else if let legacyData = defaults.data(forKey: Self.storageKey),
                      let decoded = try? JSONDecoder().decode(Payload.self, from: legacyData) {
                loadedPayload = decoded
            } else {
                loadedPayload = Payload()
            }

            lock.withLock {
                guard !isDirty else { return }
                payload = loadedPayload
                pruneUnigramsIfNeededLocked()
                pruneBigramsIfNeededLocked()
                pruneSelectionPrefsIfNeededLocked()
                rebuildCoinedCacheLocked()
                lastUndoSnapshot = nil
                lastSyncedCounter = targetCounter
            }
        }
    }

    private static func computeStats(for payload: Payload) -> Stats {
        let wordCount = payload.unigrams.values.reduce(0) { $0 + $1.filter(\.isUserCoined).count }
        let bigramCount = payload.bigramStats.values.reduce(0) { $0 + $1.count }
        return Stats(wordCount: wordCount, bigramCount: bigramCount, revision: payload.revision)
    }

    /// 取得目前打字記憶的統計資訊（自組詞彙數、上下文搭配數、修訂版本）。
    public func stats() -> Stats {
        reloadIfNeeded()
        return lock.withLock {
            Self.computeStats(for: payload)
        }
    }

    /// 用戶自組詞版本號與完整快照（供引擎按需建立跨方案音節索引，無變更時 O(1) 免重建）。
    public func coinedSnapshot() -> (revision: Int, items: [(inputKey: String, item: LearnedItem)]) {
        lock.withLock {
            (revision: _unigramRevision, items: cachedCoinedItems)
        }
    }

    /// 列出已記住的用戶自組詞條摘要（按使用次數與最近使用排序）。
    public func allLearnedEntries(limit: Int = 1500) -> [LearnedEntrySummary] {
        reloadIfNeeded()
        return lock.withLock {
            var entries: [LearnedEntrySummary] = []
            entries.reserveCapacity(cachedCoinedItems.count)
            for (key, item) in cachedCoinedItems {
                entries.append(
                    LearnedEntrySummary(
                        inputKey: key,
                        text: item.text,
                        reading: item.reading,
                        count: item.count,
                        lastUsed: item.lastUsed
                    )
                )
            }
            entries.sort {
                if $0.count != $1.count { return $0.count > $1.count }
                if $0.lastUsed != $1.lastUsed { return $0.lastUsed > $1.lastUsed }
                return $0.text < $1.text
            }
            return Array(entries.prefix(max(0, limit)))
        }
    }

    /// 刪除單條已記憶的詞彙。
    public func removeLearnedEntry(inputKey: String, text: String) {
        let key = Self.normalizeKey(inputKey)
        guard !key.isEmpty, !text.isEmpty else { return }
        reloadIfNeeded()
        var changed = false
        lock.withLock {
            guard var list = payload.unigrams[key] else { return }
            list.removeAll { $0.text == text }
            if list.isEmpty {
                payload.unigrams.removeValue(forKey: key)
            } else {
                payload.unigrams[key] = list
            }
            payload.revision += 1
            mutationGeneration &+= 1
            lastUndoSnapshot = nil
            rebuildCoinedCacheLocked()
            isDirty = true
            pendingSave?.cancel()
            pendingSave = nil
            changed = true
        }
        if changed {
            persistIfNeeded()
        }
    }

    /// 按繁體詞條文字（及可選規範讀音）刪除已記憶的自組詞（跨拼音方案與九鍵通用，無需知曉原錄入鍵）。
    @discardableResult
    public func removeLearnedEntries(
        text: String,
        canonicalReading: String? = nil,
        persistAsync: Bool = true
    ) -> Bool {
        guard !text.isEmpty else { return false }
        let normalizedReading = canonicalReading?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var changed = false
        lock.withLock {
            let hasExactReadingMatch: Bool = {
                guard !normalizedReading.isEmpty else { return false }
                for list in payload.unigrams.values {
                    if list.contains(where: { $0.text == text && $0.reading == normalizedReading }) {
                        return true
                    }
                }
                return false
            }()

            var updatedUnigrams = payload.unigrams
            for (key, var list) in payload.unigrams {
                let beforeCount = list.count
                if hasExactReadingMatch {
                    list.removeAll { $0.text == text && $0.reading == normalizedReading }
                } else {
                    list.removeAll { $0.text == text }
                }
                if list.count != beforeCount {
                    changed = true
                    if list.isEmpty {
                        updatedUnigrams.removeValue(forKey: key)
                    } else {
                        updatedUnigrams[key] = list
                    }
                }
            }
            if changed {
                payload.unigrams = updatedUnigrams
                // 一併清除該自組詞在選詞偏好表中的目標項
                let prefTarget = "text:\(text)"
                var updatedPrefs = payload.selectionPrefs
                for (selKey, var targets) in payload.selectionPrefs {
                    if targets.removeValue(forKey: prefTarget) != nil {
                        if targets.isEmpty {
                            updatedPrefs.removeValue(forKey: selKey)
                        } else {
                            updatedPrefs[selKey] = targets
                        }
                    }
                }
                payload.selectionPrefs = updatedPrefs
                payload.revision += 1
                mutationGeneration &+= 1
                lastUndoSnapshot = nil
                rebuildCoinedCacheLocked()
                isDirty = true
                pendingSave?.cancel()
                pendingSave = nil
            }
        }
        if changed {
            if persistAsync {
                flushAsync()
            } else {
                persistIfNeeded()
            }
        }
        return changed
    }

    /// 原子記錄單輪上屏產生的自組詞、上下文搭配與選詞動態偏好（供 `NaviLexiconEngine` 調用，並自動建立單步反悔快照）。
    public func recordTurn(
        coinedWord: (input: String, traditionalText: String, canonicalReading: String)?,
        bigrams: [(previous: String, current: String)],
        selectionPrefs: [(inputKey: String, target: String)] = []
    ) {
        let validCoined: (key: String, text: String, reading: String)? = {
            guard let coinedWord else { return nil }
            let k = Self.normalizeKey(coinedWord.input)
            guard !k.isEmpty, (2...5).contains(coinedWord.traditionalText.count) else { return nil }
            return (k, coinedWord.traditionalText, coinedWord.canonicalReading)
        }()
        let validBigrams = bigrams.filter { !$0.previous.isEmpty && !$0.current.isEmpty }
        let validSelections: [(key: String, target: String)] = selectionPrefs.compactMap { item in
            let k = Self.normalizeSelectionKey(item.inputKey)
            guard !k.isEmpty, k.count <= 28, !item.target.isEmpty, item.target.count <= 24 else { return nil }
            return (k, item.target)
        }
        guard validCoined != nil || !validBigrams.isEmpty || !validSelections.isEmpty else { return }

        lock.withLock {
            var snapshot = UndoSnapshot(previousRevision: payload.revision, previousDirty: isDirty)
            payload.revision += 1
            let rev = payload.revision
            var unigramsMutated = false

            if let coined = validCoined {
                snapshot.unigramEntries[coined.key] = payload.unigrams[coined.key]
                var list = payload.unigrams[coined.key] ?? []
                if let idx = list.firstIndex(where: { $0.text == coined.text }) {
                    list[idx].count += 1
                    list[idx].lastUsed = rev
                    list[idx].isUserCoined = true
                    if !coined.reading.isEmpty {
                        list[idx].reading = coined.reading
                    }
                } else {
                    list.append(
                        LearnedItem(
                            text: coined.text,
                            reading: coined.reading,
                            count: 1,
                            lastUsed: rev,
                            isUserCoined: true
                        )
                    )
                }
                list.sort {
                    let sA = Self.retentionScore(count: $0.count, lastUsed: $0.lastUsed, currentRevision: rev)
                    let sB = Self.retentionScore(count: $1.count, lastUsed: $1.lastUsed, currentRevision: rev)
                    if sA != sB { return sA > sB }
                    return $0.lastUsed > $1.lastUsed
                }
                if list.count > maxUnigramsPerKey {
                    list = Array(list.prefix(maxUnigramsPerKey))
                }
                payload.unigrams[coined.key] = list
                unigramsMutated = true
            }

            for pair in validBigrams {
                if !snapshot.bigramEntries.keys.contains(pair.previous) {
                    snapshot.bigramEntries[pair.previous] = payload.bigramStats[pair.previous]
                }
                var nextMap = payload.bigramStats[pair.previous] ?? [:]
                if var existing = nextMap[pair.current] {
                    existing.count += 1
                    existing.lastUsed = rev
                    nextMap[pair.current] = existing
                } else {
                    nextMap[pair.current] = BigramStat(count: 1, lastUsed: rev)
                }
                if nextMap.count > maxBigramsPerContext {
                    let keepCount = max(1, min(bigramPerContextTarget, maxBigramsPerContext))
                    let topPairs = nextMap.sorted { lhs, rhs in
                        let sA = Self.retentionScore(count: lhs.value.count, lastUsed: lhs.value.lastUsed, currentRevision: rev)
                        let sB = Self.retentionScore(count: rhs.value.count, lastUsed: rhs.value.lastUsed, currentRevision: rev)
                        if sA != sB { return sA > sB }
                        if lhs.value.lastUsed != rhs.value.lastUsed { return lhs.value.lastUsed > rhs.value.lastUsed }
                        return lhs.key < rhs.key
                    }.prefix(keepCount)
                    nextMap = Dictionary(uniqueKeysWithValues: topPairs.map { ($0.key, $0.value) })
                }
                payload.bigramStats[pair.previous] = nextMap
            }

            let capCount = max(1, maxSelectionCount)
            for sel in validSelections {
                if !snapshot.selectionPrefEntries.keys.contains(sel.key) {
                    snapshot.selectionPrefEntries[sel.key] = payload.selectionPrefs[sel.key]
                }
                var targetMap = payload.selectionPrefs[sel.key] ?? [:]
                // 競爭式衰減：當用戶在同一輸入鍵下改選其他候選時，對既往競爭項遞減 1，避免高頻預設詞永久釘死首位
                for (otherKey, var otherStat) in targetMap where otherKey != sel.target {
                    if otherStat.count > 1 {
                        otherStat.count -= 1
                        targetMap[otherKey] = otherStat
                    } else {
                        targetMap.removeValue(forKey: otherKey)
                    }
                }
                if var existing = targetMap[sel.target] {
                    existing.count = min(capCount, existing.count + 1)
                    existing.lastUsed = rev
                    targetMap[sel.target] = existing
                } else {
                    targetMap[sel.target] = BigramStat(count: 1, lastUsed: rev)
                }
                if targetMap.count > maxSelectionTargetsPerKey {
                    let topTargets = targetMap.sorted { lhs, rhs in
                        if lhs.value.count != rhs.value.count { return lhs.value.count > rhs.value.count }
                        if lhs.value.lastUsed != rhs.value.lastUsed { return lhs.value.lastUsed > rhs.value.lastUsed }
                        return lhs.key < rhs.key
                    }.prefix(maxSelectionTargetsPerKey)
                    targetMap = Dictionary(uniqueKeysWithValues: topTargets.map { ($0.key, $0.value) })
                }
                payload.selectionPrefs[sel.key] = targetMap
            }

            lastUndoSnapshot = snapshot
            if unigramsMutated {
                pruneUnigramsIfNeededLocked()
                rebuildCoinedCacheLocked()
            }
            if !validBigrams.isEmpty {
                pruneBigramsIfNeededLocked()
            }
            if !validSelections.isEmpty {
                pruneSelectionPrefsIfNeededLocked()
            }
            markDirtyLocked()
        }
    }

    /// 記錄單次自組詞或上下文搭配（兼容直接單元測試呼叫）。
    /// `isUserCoined == false` 或字數不在 `2...5` 範圍內時不寫入 `unigrams`（杜絕詞庫既有詞彙頻次污染）。
    public func record(
        input: String,
        traditionalText: String,
        reading: String,
        previousContext: String? = nil,
        isUserCoined: Bool = true
    ) {
        let coinedTuple: (input: String, traditionalText: String, canonicalReading: String)? =
            (isUserCoined && !input.isEmpty && (2...5).contains(traditionalText.count))
            ? (input, traditionalText, reading)
            : nil
        let bigramList: [(previous: String, current: String)] =
            if let prev = previousContext, !prev.isEmpty, !traditionalText.isEmpty {
                [(prev, traditionalText)]
            } else {
                []
            }
        recordTurn(coinedWord: coinedTuple, bigrams: bigramList)
    }

    /// 撤銷最近一輪 `recordTurn`／`record` 寫入的記憶（供選錯後立即按 Backspace 反悔回滾）。
    @discardableResult
    public func undoLastTurn() -> Bool {
        lock.withLock {
            guard let snap = lastUndoSnapshot else { return false }
            lastUndoSnapshot = nil
            var unigramsChanged = false
            for (key, previousList) in snap.unigramEntries {
                if let previousList, !previousList.isEmpty {
                    payload.unigrams[key] = previousList
                } else {
                    payload.unigrams.removeValue(forKey: key)
                }
                unigramsChanged = true
            }
            for (prev, previousMap) in snap.bigramEntries {
                if let previousMap, !previousMap.isEmpty {
                    payload.bigramStats[prev] = previousMap
                } else {
                    payload.bigramStats.removeValue(forKey: prev)
                }
            }
            for (selKey, previousTargets) in snap.selectionPrefEntries {
                if let previousTargets, !previousTargets.isEmpty {
                    payload.selectionPrefs[selKey] = previousTargets
                } else {
                    payload.selectionPrefs.removeValue(forKey: selKey)
                }
            }
            payload.revision = snap.previousRevision
            if unigramsChanged {
                rebuildCoinedCacheLocked()
            }
            if snap.previousDirty {
                markDirtyLocked()
            } else {
                mutationGeneration &+= 1
                isDirty = false
                pendingSave?.cancel()
                pendingSave = nil
            }
            return true
        }
    }

    // MARK: - 生命週期存檔與 20 秒靜止保底

    /// 連續無打字活動這麼久後才在背景落盤（主路徑由鍵盤收起 `viewWillDisappear` 與宿主退背景即時 `flushAsync()` 觸發）。
    public var saveDelay: TimeInterval = 20.0
    private static let saveQueue = DispatchQueue(label: "navi.userMemory.save", qos: .utility)
    private var isDirty = false
    private var pendingSave: DispatchWorkItem?

    private func schedulePendingSaveLocked() {
        pendingSave?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.flush() }
        pendingSave = work
        Self.saveQueue.asyncAfter(deadline: .now() + saveDelay, execute: work)
    }

    private func markDirtyLocked() {
        mutationGeneration &+= 1
        isDirty = true
        schedulePendingSaveLocked()
    }

    /// 用戶正在敲擊字母組字時調用：以非阻塞 `lock.try()` 順延尚未觸發的保底存檔計時器，確保打字中途絕不執行 JSON 編碼與磁碟寫入。
    public func notifyTypingActivity() {
        guard lock.try() else { return }
        defer { lock.unlock() }
        if isDirty, pendingSave != nil {
            schedulePendingSaveLocked()
        }
    }

    /// 立即寫入尚未存檔的記憶（App 進入背景、備份前或測試同步落盤時調用）。
    /// 在 `lock` 外執行 JSON 編碼、原子檔案寫入與 `UserDefaults` 計數更新，杜絕跨鎖阻塞。
    public func flush() {
        persistIfNeeded()
    }

    /// 非阻塞排入背景存檔佇列立即寫入（鍵盤收起 `viewWillDisappear` 或宿主退背景時調用，不阻塞主線程）。
    public func flushAsync() {
        lock.withLock {
            pendingSave?.cancel()
            pendingSave = nil
        }
        Self.saveQueue.async { [weak self] in
            self?.persistIfNeeded()
        }
    }

    /// 取得某個輸入鍵已記憶的自組候選詞（按 LFU-Aging 分數與最近使用排序）。
    public func learnedItems(for input: String) -> [LearnedItem] {
        let key = Self.normalizeKey(input)
        guard !key.isEmpty else { return [] }
        reloadIfNeeded()
        return lock.withLock {
            guard let list = payload.unigrams[key] else { return [] }
            let rev = payload.revision
            return list.sorted {
                let sA = Self.retentionScore(count: $0.count, lastUsed: $0.lastUsed, currentRevision: rev)
                let sB = Self.retentionScore(count: $1.count, lastUsed: $1.lastUsed, currentRevision: rev)
                if sA != sB { return sA > sB }
                return $0.lastUsed > $1.lastUsed
            }
        }
    }

    /// 查詢指定輸入鍵下各選詞目標的動態個人加分（僅用於整串候選排序，不污染底層 Viterbi 對數機率）。
    public func selectionPreferenceBoosts(for input: String) -> [String: Int] {
        let key = Self.normalizeSelectionKey(input)
        guard !key.isEmpty else { return [:] }
        return lock.withLock {
            guard let targetMap = payload.selectionPrefs[key], !targetMap.isEmpty else { return [:] }
            var maxLastUsed = Int.min
            for stat in targetMap.values where stat.lastUsed > maxLastUsed {
                maxLastUsed = stat.lastUsed
            }
            var boosts: [String: Int] = [:]
            boosts.reserveCapacity(targetMap.count)
            for (target, stat) in targetMap where stat.count > 0 {
                let clamped = min(maxSelectionCount, stat.count)
                let recencyBonus = (stat.lastUsed == maxLastUsed) ? 800 : 0
                boosts[target] = clamped * 1_450 + recencyBonus
            }
            return boosts
        }
    }

    /// 取得某個前文之後用戶最常接續的下文實詞（按 LFU-Aging 分數與最近使用降序，供上屏後聯想列使用）。
    public func topBigrams(after previous: String, limit: Int = 8) -> [String] {
        guard !previous.isEmpty, limit > 0 else { return [] }
        return lock.withLock {
            guard let nextMap = payload.bigramStats[previous], !nextMap.isEmpty else { return [] }
            let rev = payload.revision
            return nextMap
                .sorted { lhs, rhs in
                    let sA = Self.retentionScore(count: lhs.value.count, lastUsed: lhs.value.lastUsed, currentRevision: rev)
                    let sB = Self.retentionScore(count: rhs.value.count, lastUsed: rhs.value.lastUsed, currentRevision: rev)
                    if sA != sB { return sA > sB }
                    if lhs.value.lastUsed != rhs.value.lastUsed { return lhs.value.lastUsed > rhs.value.lastUsed }
                    return lhs.key < rhs.key
                }
                .prefix(limit)
                .map(\.key)
        }
    }

    // MARK: - JSON 備份導出與導入（支援智慧合併與完整覆蓋）

    public func exportBackupArchive(exportedAt: Date = Date()) -> BackupArchive {
        reloadIfNeeded()
        return lock.withLock {
            BackupArchive(
                schemaVersion: 2,
                exportedAt: exportedAt,
                revision: payload.revision,
                unigrams: payload.unigrams,
                bigrams: payload.legacyBigramCounts,
                bigramStats: payload.bigramStats,
                selectionPrefs: payload.selectionPrefs.isEmpty ? nil : payload.selectionPrefs
            )
        }
    }

    public func exportJSONData(exportedAt: Date = Date()) throws -> Data {
        let archive = exportBackupArchive(exportedAt: exportedAt)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(archive)
    }

    private static func decodeArchive(from data: Data) throws -> BackupArchive {
        let isoDecoder = JSONDecoder()
        isoDecoder.dateDecodingStrategy = .iso8601
        if let archive = try? isoDecoder.decode(BackupArchive.self, from: data) {
            return archive
        }
        let stdDecoder = JSONDecoder()
        if let archive = try? stdDecoder.decode(BackupArchive.self, from: data) {
            return archive
        }
        if let rawPayload = try? stdDecoder.decode(Payload.self, from: data) {
            return BackupArchive(
                schemaVersion: 2,
                exportedAt: Date(),
                revision: rawPayload.revision,
                unigrams: rawPayload.unigrams,
                bigrams: rawPayload.legacyBigramCounts,
                bigramStats: rawPayload.bigramStats,
                selectionPrefs: rawPayload.selectionPrefs.isEmpty ? nil : rawPayload.selectionPrefs
            )
        }
        throw BackupError.invalidJSONData
    }

    private static func resolvedBigramStats(from archive: BackupArchive) -> [String: [String: BigramStat]] {
        if let rich = archive.bigramStats, !rich.isEmpty {
            return sanitizeBigramStats(rich)
        }
        var converted: [String: [String: BigramStat]] = [:]
        for (prev, nextMap) in archive.bigrams where isCleanBigramContext(prev, maxLen: 8) {
            var sub: [String: BigramStat] = [:]
            for (nextWord, count) in nextMap where isCleanTokenText(nextWord, maxLen: 6) && count > 0 {
                sub[nextWord] = BigramStat(count: count, lastUsed: archive.revision)
            }
            if !sub.isEmpty {
                converted[prev] = sub
            }
        }
        return converted
    }

    @discardableResult
    public func importBackupArchive(_ archive: BackupArchive, merge: Bool = true) -> Stats {
        reloadIfNeeded()
        let incomingUnigrams = Self.sanitizeUnigrams(archive.unigrams)
        let incomingBigrams = Self.resolvedBigramStats(from: archive)
        let incomingSelections = Self.sanitizeSelectionPrefs(archive.selectionPrefs ?? [:])

        let stats: Stats = lock.withLock {
            lastUndoSnapshot = nil
            if !merge {
                var cappedUnigrams: [String: [LearnedItem]] = [:]
                for (key, items) in incomingUnigrams {
                    cappedUnigrams[key] = Array(items.prefix(maxUnigramsPerKey))
                }
                payload = Payload(
                    schemaVersion: 2,
                    migrationVersion: 0,
                    revision: max(1, archive.revision),
                    unigrams: cappedUnigrams,
                    bigramStats: incomingBigrams,
                    selectionPrefs: incomingSelections
                )
            } else {
                var mergedRev = max(payload.revision, archive.revision)
                for (key, incomingItems) in incomingUnigrams {
                    var list = payload.unigrams[key] ?? []
                    for item in incomingItems {
                        if let idx = list.firstIndex(where: { $0.text == item.text }) {
                            list[idx].count = max(list[idx].count, item.count)
                            list[idx].lastUsed = max(list[idx].lastUsed, item.lastUsed)
                            list[idx].isUserCoined = true
                            if list[idx].reading.isEmpty && !item.reading.isEmpty {
                                list[idx].reading = item.reading
                            }
                        } else {
                            list.append(item)
                        }
                        mergedRev = max(mergedRev, item.lastUsed)
                    }
                    list.sort {
                        if $0.count != $1.count { return $0.count > $1.count }
                        return $0.lastUsed > $1.lastUsed
                    }
                    if list.count > maxUnigramsPerKey {
                        list = Array(list.prefix(maxUnigramsPerKey))
                    }
                    if !list.isEmpty {
                        payload.unigrams[key] = list
                    }
                }
                for (prev, incomingNextMap) in incomingBigrams {
                    var localMap = payload.bigramStats[prev] ?? [:]
                    for (nextWord, stat) in incomingNextMap {
                        if let existing = localMap[nextWord] {
                            localMap[nextWord] = BigramStat(
                                count: max(existing.count, stat.count),
                                lastUsed: max(existing.lastUsed, stat.lastUsed)
                            )
                        } else {
                            localMap[nextWord] = stat
                        }
                        mergedRev = max(mergedRev, stat.lastUsed)
                    }
                    if localMap.count > maxBigramsPerContext {
                        let keepCount = max(1, min(bigramPerContextTarget, maxBigramsPerContext))
                        let top = localMap.sorted { lhs, rhs in
                            let sA = Self.retentionScore(count: lhs.value.count, lastUsed: lhs.value.lastUsed, currentRevision: mergedRev)
                            let sB = Self.retentionScore(count: rhs.value.count, lastUsed: rhs.value.lastUsed, currentRevision: mergedRev)
                            if sA != sB { return sA > sB }
                            return lhs.key < rhs.key
                        }.prefix(keepCount)
                        localMap = Dictionary(uniqueKeysWithValues: top.map { ($0.key, $0.value) })
                    }
                    if !localMap.isEmpty {
                        payload.bigramStats[prev] = localMap
                    }
                }
                for (selKey, incomingTargets) in incomingSelections {
                    var localTargets = payload.selectionPrefs[selKey] ?? [:]
                    for (target, stat) in incomingTargets {
                        if let existing = localTargets[target] {
                            localTargets[target] = BigramStat(
                                count: min(maxSelectionCount, max(existing.count, stat.count)),
                                lastUsed: max(existing.lastUsed, stat.lastUsed)
                            )
                        } else {
                            localTargets[target] = BigramStat(
                                count: min(maxSelectionCount, stat.count),
                                lastUsed: stat.lastUsed
                            )
                        }
                        mergedRev = max(mergedRev, stat.lastUsed)
                    }
                    if !localTargets.isEmpty {
                        payload.selectionPrefs[selKey] = localTargets
                    }
                }
                payload.revision = mergedRev + 1
                payload.migrationVersion = 0
            }
            pruneUnigramsIfNeededLocked()
            pruneBigramsIfNeededLocked()
            pruneSelectionPrefsIfNeededLocked()
            rebuildCoinedCacheLocked()
            mutationGeneration &+= 1
            isDirty = true
            pendingSave?.cancel()
            pendingSave = nil
            return Self.computeStats(for: payload)
        }
        persistIfNeeded()
        return stats
    }

    @discardableResult
    public func importJSONData(_ data: Data, merge: Bool = true) throws -> Stats {
        let archive = try Self.decodeArchive(from: data)
        return importBackupArchive(archive, merge: merge)
    }

    // MARK: - iCloud 雲端備份與恢復（主體存 iCloud Documents，KVS 存元數據與 ≤512KB 壓縮後備，僅由主 App 同步）

    private static let iCloudQueue = DispatchQueue(label: "navi.userMemory.icloud", qos: .utility)

    /// 當前進程是否為鍵盤擴展（`.appex`）。鍵盤擴展不掛載 iCloud，避免佔用 177MB Jetsam 記憶體上限。
    public static var isRunningInAppExtension: Bool {
        Bundle.main.bundlePath.hasSuffix(".appex")
    }

    /// 主線程安全的快速登入檢查。
    public func isICloudAccountAvailable() -> Bool {
        iCloudBackend.isAccountAvailable()
    }

    private static func compressLZFSE(_ data: Data) -> Data? {
        guard !data.isEmpty else { return nil }
        return try? (data as NSData).compressed(using: .lzfse) as Data
    }

    private static func decompressLZFSE(_ data: Data) -> Data? {
        guard !data.isEmpty else { return nil }
        return try? (data as NSData).decompressed(using: .lzfse) as Data
    }

    /// 透過 `NSFileCoordinator` 安全寫入 iCloud Ubiquity Container `Documents/NaviTypingMemory.json`。
    private static func writeCoordinatedDocument(data: Data, to docURL: URL) throws {
        let dir = docURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var coordError: NSError?
        var writeError: Error?
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(writingItemAt: docURL, options: .forReplacing, error: &coordError) { coordinatedURL in
            do {
                try data.write(to: coordinatedURL, options: .atomic)
            } catch {
                writeError = error
            }
        }
        if let coordError { throw coordError }
        if let writeError { throw writeError }
    }

    /// 若遠端檔案尚未下載至本機（僅有 `.NaviTypingMemory.json.icloud` 佔位檔），觸發下載並透過 `NSFileCoordinator` 協調讀取。
    private static func readCoordinatedDocument(at docURL: URL) -> Data? {
        let fm = FileManager.default
        let dir = docURL.deletingLastPathComponent()
        let placeholderURL = dir.appendingPathComponent(".\(docURL.lastPathComponent).icloud", isDirectory: false)
        let fileExists = fm.fileExists(atPath: docURL.path)
        let placeholderExists = fm.fileExists(atPath: placeholderURL.path)
        guard fileExists || placeholderExists else { return nil }

        if placeholderExists || !fileExists {
            try? fm.startDownloadingUbiquitousItem(at: docURL)
        } else if let values = try? docURL.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]),
                  values.ubiquitousItemDownloadingStatus != .current {
            try? fm.startDownloadingUbiquitousItem(at: docURL)
        }

        var coordError: NSError?
        var readData: Data?
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(readingItemAt: docURL, options: [], error: &coordError) { coordinatedURL in
            readData = try? Data(contentsOf: coordinatedURL)
        }
        if let readData, !readData.isEmpty {
            return readData
        }
        if let direct = try? Data(contentsOf: docURL), !direct.isEmpty {
            return direct
        }
        return nil
    }

    @discardableResult
    public func backupToICloud(now: Date = Date()) throws -> ICloudBackupInfo {
        flush()
        guard iCloudBackend.isAccountAvailable() else {
            throw BackupError.iCloudUnavailable
        }
        let archive = exportBackupArchive(exportedAt: now)
        let compactEncoder = JSONEncoder()
        compactEncoder.dateEncodingStrategy = .iso8601
        let compactData = try compactEncoder.encode(archive)
        let prettyData = (try? exportJSONData(exportedAt: now)) ?? compactData
        let currentStats = stats()

        var wroteDocument = false
        if let cloudURL = iCloudBackend.resolveUbiquityDocumentURL() {
            do {
                try Self.writeCoordinatedDocument(data: prettyData, to: cloudURL)
                wroteDocument = true
            } catch {
                wroteDocument = false
            }
        }

        let compressed = Self.compressLZFSE(compactData)
        let fitsInKVS = compressed != nil && compressed!.count <= Self.maxKVSPayloadBytes
        if !wroteDocument && !fitsInKVS {
            throw BackupError.iCloudUnavailable
        }

        iCloudBackend.writeKVSState(
            ICloudKVSState(
                timestamp: now.timeIntervalSince1970,
                wordCount: currentStats.wordCount,
                bigramCount: currentStats.bigramCount,
                revision: currentStats.revision,
                compressedPayload: fitsInKVS ? compressed : nil
            )
        )

        if let defaults {
            defaults.set(now.timeIntervalSince1970, forKey: NaviSettingsKey.lastICloudBackupTimestamp)
            defaults.set(currentStats.wordCount, forKey: NaviSettingsKey.lastICloudBackupWordCount)
            defaults.set(currentStats.bigramCount, forKey: NaviSettingsKey.lastICloudBackupBigramCount)
            defaults.set(currentStats.revision, forKey: NaviSettingsKey.lastICloudBackupRevision)
        }

        return ICloudBackupInfo(
            backedUpAt: now,
            wordCount: currentStats.wordCount,
            bigramCount: currentStats.bigramCount
        )
    }

    /// 非阻塞背景執行 iCloud 備份（供 SwiftUI 主線程按鈕呼叫，避免 `url(forUbiquityContainerIdentifier:)` 阻塞畫面）。
    public func backupToICloudAsync(now: Date = Date()) async throws -> ICloudBackupInfo {
        try await withCheckedThrowingContinuation { continuation in
            Self.iCloudQueue.async {
                do {
                    let info = try self.backupToICloud(now: now)
                    continuation.resume(returning: info)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    /// 主線程安全、零磁碟阻塞的備份摘要讀取（只讀 KVS 與 App Group 快取元數據，不呼叫 `resolveUbiquityDocumentURL`）。
    public func cachedICloudBackupInfo() -> ICloudBackupInfo? {
        guard iCloudBackend.isAccountAvailable() else { return nil }
        let kvs = iCloudBackend.readKVSState()
        let localTimestamp = defaults?.double(forKey: NaviSettingsKey.lastICloudBackupTimestamp) ?? 0
        let ts = max(kvs.timestamp, localTimestamp)
        guard ts > 0 else { return nil }
        let wordCount: Int
        let bigramCount: Int
        if kvs.timestamp >= localTimestamp && kvs.timestamp > 0 {
            wordCount = kvs.wordCount
            bigramCount = kvs.bigramCount
        } else {
            wordCount = defaults?.integer(forKey: NaviSettingsKey.lastICloudBackupWordCount) ?? 0
            bigramCount = defaults?.integer(forKey: NaviSettingsKey.lastICloudBackupBigramCount) ?? 0
        }
        return ICloudBackupInfo(
            backedUpAt: Date(timeIntervalSince1970: ts),
            wordCount: wordCount,
            bigramCount: bigramCount
        )
    }

    /// 查詢最近一次 iCloud 雲端備份資訊（背景執行緒或單元測試用；若無快取時間戳會檢查雲端檔案）。
    public func iCloudBackupInfo() -> ICloudBackupInfo? {
        guard iCloudBackend.isAccountAvailable() else { return nil }
        if let cached = cachedICloudBackupInfo() {
            return cached
        }
        if let archive = loadBestICloudArchive() {
            let wordCount = Self.sanitizeUnigrams(archive.unigrams).values.reduce(0) { $0 + $1.count }
            let bigramCount = Self.resolvedBigramStats(from: archive).values.reduce(0) { $0 + $1.count }
            let ts = archive.exportedAt.timeIntervalSince1970
            defaults?.set(ts, forKey: NaviSettingsKey.lastICloudBackupTimestamp)
            defaults?.set(wordCount, forKey: NaviSettingsKey.lastICloudBackupWordCount)
            defaults?.set(bigramCount, forKey: NaviSettingsKey.lastICloudBackupBigramCount)
            defaults?.set(archive.revision, forKey: NaviSettingsKey.lastICloudBackupRevision)
            return ICloudBackupInfo(
                backedUpAt: archive.exportedAt,
                wordCount: wordCount,
                bigramCount: bigramCount
            )
        }
        return nil
    }

    /// 於背景佇列預熱 Ubiquity Container、觸發雲端檔案下載並回傳最新狀態（供設定頁 `.task` 使用）。
    public func refreshICloudStatusAsync() async -> (isAvailable: Bool, info: ICloudBackupInfo?) {
        await withCheckedContinuation { continuation in
            Self.iCloudQueue.async {
                let available = self.iCloudBackend.isAccountAvailable()
                guard available else {
                    continuation.resume(returning: (false, nil))
                    return
                }
                if let docURL = self.iCloudBackend.resolveUbiquityDocumentURL() {
                    let placeholder = docURL
                        .deletingLastPathComponent()
                        .appendingPathComponent(".\(docURL.lastPathComponent).icloud", isDirectory: false)
                    if FileManager.default.fileExists(atPath: placeholder.path) {
                        try? FileManager.default.startDownloadingUbiquitousItem(at: docURL)
                    }
                }
                let info = self.iCloudBackupInfo()
                continuation.resume(returning: (true, info))
            }
        }
    }

    /// 同時檢查 iCloud Documents 主備份與 KVS 壓縮後備，若兩邊皆有則挑選修訂版本／時間較新的一份。
    private func loadBestICloudArchive() -> BackupArchive? {
        var candidates: [BackupArchive] = []

        if let cloudURL = iCloudBackend.resolveUbiquityDocumentURL(),
           let docData = Self.readCoordinatedDocument(at: cloudURL),
           let docArchive = try? Self.decodeArchive(from: docData) {
            candidates.append(docArchive)
        }

        let kvs = iCloudBackend.readKVSState()
        if let compressed = kvs.compressedPayload,
           let raw = Self.decompressLZFSE(compressed),
           let kvsArchive = try? Self.decodeArchive(from: raw) {
            candidates.append(kvsArchive)
        } else if let legacy = kvs.legacyRawPayload,
                  !legacy.isEmpty,
                  let legacyArchive = try? Self.decodeArchive(from: legacy) {
            candidates.append(legacyArchive)
        }

        return candidates.max { a, b in
            if a.revision != b.revision { return a.revision < b.revision }
            return a.exportedAt < b.exportedAt
        }
    }

    /// 從 iCloud 雲端備份恢復打字記憶（預設智慧合併 `merge = true`，亦可傳 `merge = false` 覆蓋）。
    @discardableResult
    public func restoreFromICloud(merge: Bool = true) throws -> Stats {
        guard iCloudBackend.isAccountAvailable() else {
            throw BackupError.iCloudUnavailable
        }
        guard let archive = loadBestICloudArchive() else {
            throw BackupError.noICloudBackupFound
        }
        let updated = importBackupArchive(archive, merge: merge)
        defaults?.set(updated.revision, forKey: NaviSettingsKey.lastICloudBackupRevision)
        return updated
    }

    /// 非阻塞背景執行 iCloud 恢復（供 SwiftUI 主線程按鈕呼叫）。
    public func restoreFromICloudAsync(merge: Bool = true) async throws -> Stats {
        try await withCheckedThrowingContinuation { continuation in
            Self.iCloudQueue.async {
                do {
                    let stats = try self.restoreFromICloud(merge: merge)
                    continuation.resume(returning: stats)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    /// 條件式自動備份：**只由主 App 執行**（鍵盤擴展跳過），且須開啟自動備份、本地記憶非空、修訂版本有新增並距上次備份滿 24 小時。
    @discardableResult
    public func performConditionalICloudSync(
        now: Date = Date(),
        isAppExtension: Bool = UserMemoryStore.isRunningInAppExtension
    ) -> ICloudBackupInfo? {
        guard !isAppExtension else { return nil }
        flush()
        reloadIfNeeded()
        guard iCloudBackend.isAccountAvailable() else { return nil }

        let autoBackupEnabled: Bool = {
            guard let defaults else { return true }
            return defaults.object(forKey: NaviSettingsKey.iCloudAutoBackup) == nil
                ? true
                : defaults.bool(forKey: NaviSettingsKey.iCloudAutoBackup)
        }()
        guard autoBackupEnabled else { return nil }

        let (isEmpty, currentRevision) = lock.withLock { () -> (Bool, Int) in
            (payload.unigrams.isEmpty && payload.bigramStats.isEmpty && payload.selectionPrefs.isEmpty, payload.revision)
        }
        guard !isEmpty, currentRevision > 0 else { return nil }

        let kvs = iCloudBackend.readKVSState()
        let lastBackup = max(defaults?.double(forKey: NaviSettingsKey.lastICloudBackupTimestamp) ?? 0, kvs.timestamp)
        let lastRevision = max(defaults?.integer(forKey: NaviSettingsKey.lastICloudBackupRevision) ?? 0, kvs.revision)

        // 本地記憶自上次雲端備份後無任何新修訂時不重複上傳
        if lastBackup > 0, currentRevision <= lastRevision {
            return nil
        }
        // 距上次備份未滿 24 小時暫緩自動上傳
        if lastBackup > 0, now.timeIntervalSince1970 - lastBackup < Self.autoBackupInterval {
            return nil
        }

        return try? backupToICloud(now: now)
    }

    /// 供主 App 啟動／前景／進入背景時呼叫：在背景佇列初始化 Ubiquity Container（讓「已儲存到 iCloud」顯示 Navi IME）、同步 KVS 元數據並按條件自動備份。
    public static func scheduleHostAppICloudSync() {
        guard !isRunningInAppExtension else { return }
        iCloudQueue.async {
            NSUbiquitousKeyValueStore.default.synchronize()
            let store = UserMemoryStore()
            if store.isICloudAccountAvailable() {
                // 在背景執行緒觸發容器掛載，確保 iOS「設定 → iCloud → 已儲存到 iCloud」登記本 App
                _ = store.iCloudBackend.resolveUbiquityDocumentURL()
                _ = store.performConditionalICloudSync()
            }
        }
    }

    public func clear() {
        persistenceLock.withLock {
            let clearGen: UInt64 = lock.withLock {
                mutationGeneration &+= 1
                isDirty = false
                pendingSave?.cancel()
                pendingSave = nil
                lastUndoSnapshot = nil
                payload = Payload()
                rebuildCoinedCacheLocked()
                return mutationGeneration
            }
            if let storageFileURL {
                try? FileManager.default.removeItem(at: storageFileURL)
            }
            if let defaults {
                defaults.removeObject(forKey: Self.storageKey)
                let nextCounter = defaults.integer(forKey: NaviSettingsKey.userMemoryCounter) &+ 1
                defaults.set(nextCounter, forKey: NaviSettingsKey.userMemoryCounter)
                lock.withLock {
                    if mutationGeneration == clearGen {
                        lastSyncedCounter = nextCounter
                    }
                }
            }
        }
    }

    /// 自動備份最短間隔：記憶每次存檔都備份代價太高，改為至多每 24 小時一次。
    public static let autoBackupInterval: TimeInterval = 24 * 60 * 60

    // MARK: - LFU-Aging 水位線淘汰實作

    private func pruneUnigramsIfNeededLocked() {
        let high = max(1, unigramHighWatermark)
        let low = max(0, min(unigramLowWatermark, high))
        let totalWords = payload.unigrams.values.reduce(0) { $0 + $1.count }
        guard totalWords > high else { return }

        let rev = payload.revision
        var flattened: [(key: String, item: LearnedItem, score: Double)] = []
        flattened.reserveCapacity(totalWords)
        for (key, list) in payload.unigrams {
            for item in list {
                let s = Self.retentionScore(count: item.count, lastUsed: item.lastUsed, currentRevision: rev)
                flattened.append((key, item, s))
            }
        }
        flattened.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            if lhs.item.lastUsed != rhs.item.lastUsed { return lhs.item.lastUsed > rhs.item.lastUsed }
            return lhs.item.text < rhs.item.text
        }
        var rebuilt: [String: [LearnedItem]] = [:]
        for entry in flattened.prefix(low) {
            rebuilt[entry.key, default: []].append(entry.item)
        }
        payload.unigrams = rebuilt
    }

    private func pruneBigramsIfNeededLocked() {
        let high = max(1, bigramHighWatermark)
        let low = max(0, min(bigramLowWatermark, high))
        let totalPairs = payload.bigramStats.values.reduce(0) { $0 + $1.count }
        guard totalPairs > high else { return }

        let rev = payload.revision
        var flattened: [(prev: String, next: String, stat: BigramStat, score: Double)] = []
        flattened.reserveCapacity(totalPairs)
        for (prev, nextMap) in payload.bigramStats {
            for (nextWord, stat) in nextMap {
                let s = Self.retentionScore(count: stat.count, lastUsed: stat.lastUsed, currentRevision: rev)
                flattened.append((prev, nextWord, stat, s))
            }
        }
        flattened.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            if lhs.stat.lastUsed != rhs.stat.lastUsed { return lhs.stat.lastUsed > rhs.stat.lastUsed }
            if lhs.prev != rhs.prev { return lhs.prev < rhs.prev }
            return lhs.next < rhs.next
        }
        var rebuilt: [String: [String: BigramStat]] = [:]
        for entry in flattened.prefix(low) {
            rebuilt[entry.prev, default: [:]][entry.next] = entry.stat
        }
        payload.bigramStats = rebuilt
    }

    private func pruneSelectionPrefsIfNeededLocked() {
        let high = max(1, selectionHighWatermark)
        let low = max(0, min(selectionLowWatermark, high))
        let totalItems = payload.selectionPrefs.values.reduce(0) { $0 + $1.count }
        guard totalItems > high else { return }

        let rev = payload.revision
        var flattened: [(key: String, target: String, stat: BigramStat, score: Double)] = []
        flattened.reserveCapacity(totalItems)
        for (key, targetMap) in payload.selectionPrefs {
            for (target, stat) in targetMap {
                let s = Self.retentionScore(count: stat.count, lastUsed: stat.lastUsed, currentRevision: rev)
                flattened.append((key, target, stat, s))
            }
        }
        flattened.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            if lhs.stat.lastUsed != rhs.stat.lastUsed { return lhs.stat.lastUsed > rhs.stat.lastUsed }
            if lhs.key != rhs.key { return lhs.key < rhs.key }
            return lhs.target < rhs.target
        }
        var rebuilt: [String: [String: BigramStat]] = [:]
        for entry in flattened.prefix(low) {
            rebuilt[entry.key, default: [:]][entry.target] = entry.stat
        }
        payload.selectionPrefs = rebuilt
    }

    private func persistIfNeeded() {
        persistenceLock.withLock {
            let snapshot: (payload: Payload, generation: UInt64)? = lock.withLock {
                pendingSave?.cancel()
                pendingSave = nil
                guard isDirty else { return nil }
                pruneUnigramsIfNeededLocked()
                pruneBigramsIfNeededLocked()
                pruneSelectionPrefsIfNeededLocked()
                return (payload, mutationGeneration)
            }
            guard let snapshot else { return }
            guard let storageFileURL else {
                lock.withLock {
                    if mutationGeneration == snapshot.generation {
                        isDirty = false
                    }
                }
                return
            }
            guard let data = try? JSONEncoder().encode(snapshot.payload) else { return }
            do {
                try FileManager.default.createDirectory(
                    at: storageFileURL.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try data.write(to: storageFileURL, options: .atomic)
            } catch {
                return
            }
            var updatedCounter: Int?
            if let defaults {
                if defaults.object(forKey: Self.storageKey) != nil {
                    defaults.removeObject(forKey: Self.storageKey)
                }
                let nextCounter = defaults.integer(forKey: NaviSettingsKey.userMemoryCounter) &+ 1
                defaults.set(nextCounter, forKey: NaviSettingsKey.userMemoryCounter)
                updatedCounter = nextCounter
            }
            lock.withLock {
                if let updatedCounter {
                    lastSyncedCounter = updatedCounter
                }
                if mutationGeneration == snapshot.generation {
                    isDirty = false
                }
            }
        }
    }
}
