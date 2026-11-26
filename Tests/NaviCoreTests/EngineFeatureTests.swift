import Foundation
import Testing
@testable import NaviCore

struct EngineFeatureTests {
    let engine = SampleLexiconEngine()

    @Test func mandarinPinyinMixedInput() {
        let results = engine.candidates(for: "xihuan", limit: 10)
        #expect(results.first?.text == "喜歡")
        #expect(results.first?.kind == .mandarin)
    }

    @Test func mandarinCanBeDisabled() {
        var e = engine
        e.allowsMandarinPinyin = false
        #expect(e.candidates(for: "xihuan", limit: 10).isEmpty)
    }

    @Test func shanghaineseOutranksMandarin() {
        // 普通話結果帶負權重，同等匹配度下上海話詞應排在前面。
        let results = engine.candidates(for: "la", limit: 10)
        #expect(results.first?.kind == .lexicon)
    }
}

struct RomanizationConverterTests {
    @Test func appliesRulesInOrderPerSyllable() throws {
        // 示例規則（非真實方案）：入聲 q → h，聲母 sh → x
        let converter = try RomanizationConverter(rules: [
            .init("q$", "h"),
            .init("^sh", "x"),
        ])
        #expect(converter.convert(reading: "shiau teq") == "xiau teh")
        #expect(converter.convert(syllable: "aq") == "ah")
    }

    @Test func identityKeepsReading() {
        #expect(RomanizationConverter.identity.convert(reading: "zaon he") == "zaon he")
    }
}

struct UserMemoryBackupTests {
    private final class MockICloudBackend: UserMemoryStore.ICloudStorageBackend, @unchecked Sendable {
        private let lock = NSLock()
        var available: Bool
        let containerRoot: URL?
        var kvs = UserMemoryStore.ICloudKVSState()

        init(available: Bool = true, containerRoot: URL?) {
            self.available = available
            self.containerRoot = containerRoot
        }

        func isAccountAvailable() -> Bool {
            lock.withLock { available }
        }

        func resolveUbiquityDocumentURL() -> URL? {
            lock.withLock {
                containerRoot?
                    .appendingPathComponent("Documents", isDirectory: true)
                    .appendingPathComponent(UserMemoryStore.defaultBackupFilename, isDirectory: false)
            }
        }

        func readKVSState() -> UserMemoryStore.ICloudKVSState {
            lock.withLock { kvs }
        }

        func writeKVSState(_ state: UserMemoryStore.ICloudKVSState) {
            lock.withLock { kvs = state }
        }
    }

    @Test func recordIsInMemoryFirstAndSavedLater() async throws {
        let suiteName = "com.navi.tests.memory.delay.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let storageDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("navi-mem-delay-\(UUID().uuidString)", isDirectory: true)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: storageDir)
        }

        let store = UserMemoryStore(defaults: defaults, storageDirectoryURL: storageDir)
        store.saveDelay = 0.05
        store.record(input: "baqsiandithiq", traditionalText: "白相地鐵", reading: "baq sian di thiq")
        // 記憶體內立即可用（下一次查詢即可用上）
        #expect(store.learnedItems(for: "baqsiandithiq").first?.text == "白相地鐵")
        // 尚未寫入磁碟檔案，且永不把大 JSON 塞進 UserDefaults plist
        #expect(!store.hasPersistedFile)
        #expect(defaults.data(forKey: UserMemoryStore.storageKey) == nil)
        // 停頓後自動原子寫入 typing_memory.json
        for _ in 0..<100 where !store.hasPersistedFile {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(store.hasPersistedFile)
        #expect(defaults.data(forKey: UserMemoryStore.storageKey) == nil)
        let reloaded = UserMemoryStore(defaults: defaults, storageDirectoryURL: storageDir)
        #expect(reloaded.learnedItems(for: "baqsiandithiq").first?.text == "白相地鐵")
    }

    @Test func migratesLegacyUserDefaultsBlobAndStripsNonCoinedEntries() throws {
        let suiteName = "com.navi.tests.memory.migrate.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let storageDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("navi-mem-migrate-\(UUID().uuidString)", isDirectory: true)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: storageDir)
        }

        // 模擬舊版（v1）存於 UserDefaults 內的 JSON：同時含非自組詞（isUserCoined = false，如舊版誤記的「勿」）與真自組詞
        let legacyJSON = """
        {
          "revision": 12,
          "unigrams": {
            "veq": [
              { "text": "勿", "reading": "veq", "count": 9, "lastUsed": 11, "isUserCoined": false }
            ],
            "baqsiandithiq": [
              { "text": "白相地鐵", "reading": "baq sian di thiq", "count": 2, "lastUsed": 12, "isUserCoined": true }
            ]
          },
          "bigrams": {
            "生煎": { "饅頭": 4 }
          }
        }
        """
        defaults.set(Data(legacyJSON.utf8), forKey: UserMemoryStore.storageKey)
        defaults.set(3, forKey: NaviSettingsKey.userMemoryCounter)

        let store = UserMemoryStore(defaults: defaults, storageDirectoryURL: storageDir)
        // 自動遷移至獨立檔案並清除 UserDefaults 舊大鍵，且剔除 isUserCoined == false 的詞庫詞污染
        #expect(store.hasPersistedFile)
        #expect(defaults.data(forKey: UserMemoryStore.storageKey) == nil)
        #expect(store.learnedItems(for: "veq").isEmpty)
        #expect(store.learnedItems(for: "baqsiandithiq").first?.text == "白相地鐵")
        #expect(store.stats().wordCount == 1)
        #expect(store.topBigrams(after: "生煎") == ["饅頭"])
    }

    @Test func lfuAgingWatermarkEvictionAndUndoTurn() throws {
        let store = UserMemoryStore(defaults: nil)
        store.unigramHighWatermark = 10
        store.unigramLowWatermark = 8
        store.maxBigramsPerContext = 4
        store.bigramPerContextTarget = 3
        store.bigramHighWatermark = 10
        store.bigramLowWatermark = 8

        // 1. 高頻核心自組詞（早期建立但反覆使用 12 次）：即使後續新增大量一次性詞條亦絕不被淘汰
        for _ in 0..<12 {
            store.record(input: "baqsiandithiq", traditionalText: "白相地鐵", reading: "baq sian di thiq")
        }
        // 寫入 10 個一次性陳舊自組詞，觸發 > 10 水位線壓回 8 條
        let fillers: [(String, String, String)] = [
            ("kafei", "咖一", "ka i"),
            ("kaer", "咖二", "ka er"),
            ("kase", "咖三", "ka se"),
            ("kasy", "咖四", "ka sy"),
            ("kang", "咖五", "ka ng"),
            ("kaloq", "咖六", "ka loq"),
            ("katshiq", "咖七", "ka tshiq"),
            ("kapaq", "咖八", "ka paq"),
            ("kaciu", "咖九", "ka ciu"),
            ("kazeq", "咖十", "ka zeq"),
        ]
        for (k, t, r) in fillers {
            store.record(input: k, traditionalText: t, reading: r)
        }
        #expect(store.stats().wordCount == 8)
        // 高頻老詞「白相地鐵」與最新打入的「咖十」皆保留，最早且僅 1 次的「咖一」「咖二」「咖三」被淘汰
        #expect(store.learnedItems(for: "baqsiandithiq").first?.count == 12)
        #expect(!store.learnedItems(for: "kazeq").isEmpty)
        #expect(store.learnedItems(for: "kafei").isEmpty)
        #expect(store.learnedItems(for: "kaer").isEmpty)
        #expect(store.learnedItems(for: "kase").isEmpty)

        // 2. 單一前文 Bigram 超出 maxBigramsPerContext (4) 時壓回 top 3，保留高頻搭配
        for _ in 0..<5 {
            store.record(input: "", traditionalText: "饅頭", reading: "", previousContext: "生煎", isUserCoined: false)
        }
        for nextWord in ["湯", "小籠", "鍋貼", "餛飩"] {
            store.record(input: "", traditionalText: nextWord, reading: "", previousContext: "生煎", isUserCoined: false)
        }
        let topAfterSanTsi = store.topBigrams(after: "生煎", limit: 10)
        #expect(topAfterSanTsi.count == 3)
        #expect(topAfterSanTsi.first == "饅頭")
        #expect(topAfterSanTsi.contains("餛飩"))
        #expect(!topAfterSanTsi.contains("湯"))

        // 3. 單步退格反悔（undoLastTurn）：精準回滾最新一輪寫入的自組詞與 Bigram
        store.recordTurn(
            coinedWord: (input: "santsimoedeu", traditionalText: "生煎饅頭", canonicalReading: "san tsi moe deu"),
            bigrams: [(previous: "去喫", current: "生煎饅頭")]
        )
        #expect(!store.learnedItems(for: "santsimoedeu").isEmpty)
        #expect(store.topBigrams(after: "去喫").contains("生煎饅頭"))
        #expect(store.undoLastTurn() == true)
        #expect(store.learnedItems(for: "santsimoedeu").isEmpty)
        #expect(!store.topBigrams(after: "去喫").contains("生煎饅頭"))
        #expect(store.undoLastTurn() == false)
    }

    @Test func flushWritesImmediately() throws {
        let suiteName = "com.navi.tests.memory.flush.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = UserMemoryStore(defaults: defaults)
        store.saveDelay = 60
        store.record(input: "lauloe", traditionalText: "老卵", reading: "lau loe")
        store.flush()
        #expect(UserMemoryStore(defaults: defaults).learnedItems(for: "lauloe").first?.text == "老卵")
    }

    @Test func exportImportMergeReplaceAndICloudBackup() throws {
        let suiteName = "com.navi.tests.memory.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let cloudRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("navi-icloud-test-\(UUID().uuidString)", isDirectory: true)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: cloudRoot)
        }
        let backend = MockICloudBackend(available: true, containerRoot: cloudRoot)

        let storeA = UserMemoryStore(defaults: defaults, iCloudBackend: backend)
        storeA.record(input: "nonho", traditionalText: "儂好", reading: "non ho")
        storeA.record(input: "nonho", traditionalText: "儂好", reading: "non ho")
        storeA.record(input: "tshiqve", traditionalText: "喫飯", reading: "tshiq ve", previousContext: "儂好")

        #expect(storeA.stats().wordCount == 2)
        #expect(storeA.stats().bigramCount == 1)
        #expect(storeA.allLearnedEntries().first?.text == "儂好")
        #expect(storeA.allLearnedEntries().first?.count == 2)

        // 1. 導出 JSON 備份
        let exportedData = try storeA.exportJSONData()
        #expect(!exportedData.isEmpty)

        // 2. 在另一個記憶庫記錄新詞並測試智慧合併導入 (merge: true)
        let storeB = UserMemoryStore(defaults: nil)
        storeB.record(input: "lauloe", traditionalText: "老卵", reading: "lau loe")
        let mergedStats = try storeB.importJSONData(exportedData, merge: true)
        #expect(mergedStats.wordCount == 3)
        #expect(mergedStats.bigramCount == 1)
        #expect(storeB.learnedItems(for: "nonho").first?.count == 2)
        #expect(storeB.learnedItems(for: "lauloe").first?.text == "老卵")
        #expect(storeB.topBigrams(after: "儂好").contains("喫飯"))

        // 3. 測試覆蓋導入 (merge: false)
        let replacedStats = try storeB.importJSONData(exportedData, merge: false)
        #expect(replacedStats.wordCount == 2)
        #expect(storeB.learnedItems(for: "lauloe").isEmpty)
        #expect(storeB.learnedItems(for: "nonho").first?.text == "儂好")

        // 4. 測試單條記憶刪除與跨實例自動同步（打字記錄延遲存檔，跨實例可見前須先 flush）
        storeA.flush()
        let observerStore = UserMemoryStore(defaults: defaults)
        #expect(observerStore.stats().wordCount == 2)
        storeA.removeLearnedEntry(inputKey: "tshiqve", text: "喫飯")
        #expect(observerStore.stats().wordCount == 1)
        #expect(observerStore.learnedItems(for: "tshiqve").isEmpty)

        // 5. 測試 iCloud Documents 主體備份（NSFileCoordinator）與恢復（即使清空 KVS 壓縮後備，仍從雲端文件恢復）
        let backupInfo = try storeA.backupToICloud()
        #expect(backupInfo.wordCount == 1)
        #expect(storeA.iCloudBackupInfo() != nil)
        let docURL = try #require(backend.resolveUbiquityDocumentURL())
        #expect(FileManager.default.fileExists(atPath: docURL.path))

        backend.kvs.compressedPayload = nil
        storeA.clear()
        #expect(observerStore.stats().wordCount == 0)

        let restoredStats = try storeA.restoreFromICloud(merge: true)
        #expect(restoredStats.wordCount == 1)
        #expect(observerStore.learnedItems(for: "nonho").first?.text == "儂好")
    }

    @Test func iCloudUnavailableAndConditionalHostAppSyncRules() throws {
        let suiteName = "com.navi.tests.memory.cond.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let cloudRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("navi-icloud-cond-\(UUID().uuidString)", isDirectory: true)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: cloudRoot)
        }

        let backend = MockICloudBackend(available: false, containerRoot: cloudRoot)
        let store = UserMemoryStore(defaults: defaults, iCloudBackend: backend)
        store.record(input: "nonho", traditionalText: "儂好", reading: "non ho")
        store.flush()

        // 未登入 iCloud 時明確拋出 iCloudUnavailable，絕不以本地檔案冒充成功
        #expect(throws: UserMemoryStore.BackupError.iCloudUnavailable) {
            try store.backupToICloud()
        }
        #expect(store.cachedICloudBackupInfo() == nil)

        // 登入後：鍵盤擴展（isAppExtension = true）永不執行雲端同步
        backend.available = true
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        #expect(store.performConditionalICloudSync(now: t0, isAppExtension: true) == nil)

        // 主 App（isAppExtension = false）：首次滿足條件，寫入雲端備份
        let firstSync = try #require(store.performConditionalICloudSync(now: t0, isAppExtension: false))
        #expect(firstSync.wordCount == 1)

        // 即使過了 25 小時，若 revision 未增加則不重複上傳
        let t25h = t0.addingTimeInterval(25 * 3600)
        #expect(store.performConditionalICloudSync(now: t25h, isAppExtension: false) == nil)

        // 新增記錄後：未滿 24 小時暫緩，滿 24 小時自動備份
        store.record(input: "lauloe", traditionalText: "老卵", reading: "lau loe")
        let t1h = t0.addingTimeInterval(3600)
        #expect(store.performConditionalICloudSync(now: t1h, isAppExtension: false) == nil)
        let secondSync = try #require(store.performConditionalICloudSync(now: t25h, isAppExtension: false))
        #expect(secondSync.wordCount == 2)
    }
}

struct ClipboardHistoryStoreTests {
    @MainActor
    @Test func recordDeduplicateAndRemovedSubstringDiff() throws {
        let suiteName = "com.navi.tests.clipboard.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let storeA = ClipboardHistoryStore(defaults: defaults)
        storeA.record("上海閑話", changeCount: 1)
        storeA.record("老好喫", changeCount: 2)
        storeA.record("上海閑話", changeCount: 3)

        #expect(storeA.items.count == 2)
        #expect(storeA.items.first?.text == "上海閑話")
        #expect(storeA.latestString == "上海閑話")

        // 另一進程透過相同 UserDefaults reload 同步
        let storeB = ClipboardHistoryStore(defaults: defaults)
        #expect(storeB.items.count == 2)
        #expect(storeB.latestString == "上海閑話")

        // 測試剪下差分計算
        #expect(ClipboardHistoryStore.removedSubstring(from: "今朝上海天氣老好", to: "今朝天氣老好") == "上海")
        #expect(ClipboardHistoryStore.removedSubstring(from: "上海閑話", to: "") == "上海閑話")
        #expect(ClipboardHistoryStore.removedSubstring(from: "ABC", to: "ABCD") == nil)
    }

    @MainActor
    @Test func pinnedItemsPersistForever() throws {
        let suiteName = "com.navi.tests.clipboard.pin.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = ClipboardHistoryStore(defaults: defaults)

        #expect(store.pin("上海市黃浦區南京東路") == .pinned)
        #expect(store.pin("上海市黃浦區南京東路") == .alreadyPinned)
        #expect(store.pinnedItems.map(\.text) == ["上海市黃浦區南京東路"])

        // 寫入超過 maxItems (30) 條歷史記錄與清空歷史，鉚牢內容永遠保留
        for idx in 1...40 {
            store.record("臨時複製 \(idx)", changeCount: idx)
        }
        #expect(store.items.count == ClipboardHistoryStore.maxItems)
        #expect(store.pinnedItems.map(\.text) == ["上海市黃浦區南京東路"])

        store.clear()
        #expect(store.items.isEmpty)
        #expect(store.pinnedItems.map(\.text) == ["上海市黃浦區南京東路"])
        #expect(store.latestString == "上海市黃浦區南京東路")

        // 可無限制鉚牢、編輯、排序、取消鉚牢與刪除
        #expect(store.pin("navi.ime@noadiah.com") == .pinned)
        #expect(store.pin("https://kasan.noadiah.com") == .pinned)
        #expect(store.pinnedItems.count == 3)

        store.movePinned(fromOffsets: IndexSet(integer: 0), toOffset: 3)
        #expect(store.pinnedItems.last?.text == "https://kasan.noadiah.com")

        if let firstID = store.pinnedItems.first?.id {
            store.updatePinned(id: firstID, newText: "聯絡電郵：navi.ime@noadiah.com")
            #expect(store.pinnedItems.first?.text == "聯絡電郵：navi.ime@noadiah.com")
            store.unpin(id: firstID)
            #expect(store.items.first?.text == "聯絡電郵：navi.ime@noadiah.com")
        }

        let syncedStore = ClipboardHistoryStore(defaults: defaults)
        #expect(syncedStore.pinnedItems.count == 2)
        if let removeID = syncedStore.pinnedItems.first?.id {
            syncedStore.removePinned(id: removeID)
        }
        #expect(syncedStore.pinnedItems.count == 1)
    }

    @MainActor
    @Test func singleAttemptGuardAndUniversalClipboardExtraction() throws {
        let suiteName = "com.navi.tests.clipboard.guard.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = ClipboardHistoryStore(defaults: defaults)

        // 1. 空字串／純附件佔位符 U+FFFC 寫入時仍推進 changeCount，杜絕 0.9s 無限循環彈出系統貼上橫幅
        #expect(store.shouldAttemptSystemPasteboardRead(forChangeCount: 10))
        store.record("\u{FFFC}   \n", changeCount: 10)
        #expect(store.items.isEmpty)
        #expect(!store.hasPendingSystemPasteboard)
        #expect(!store.shouldAttemptSystemPasteboardRead(forChangeCount: 10))

        // 2. 當系統權限攔截自動讀取（.blocked）時，持久化 lastAttemptedChangeCount，跨實例亦絕不對同一 changeCount 重試第二次
        #expect(store.shouldAttemptSystemPasteboardRead(forChangeCount: 11))
        store.applySystemPasteboardReadOutcome(.blocked, changeCount: 11)
        #expect(store.hasPendingSystemPasteboard)
        #expect(!store.shouldAttemptSystemPasteboardRead(forChangeCount: 11))

        let reloadedStore = ClipboardHistoryStore(defaults: defaults)
        #expect(!reloadedStore.shouldAttemptSystemPasteboardRead(forChangeCount: 11))

        // 用戶透過原生 UIPasteControl 載入該條內容後，寫入記錄並清除 pending 標記
        reloadedStore.record("從 Mac 貼過來个文字", changeCount: 11)
        #expect(!reloadedStore.hasPendingSystemPasteboard)
        #expect(reloadedStore.items.first?.text == "從 Mac 貼過來个文字")

        // 3. Mac 通用剪貼簿多項目富文本（首項為 U+FFFC 附件佔位符、次項為正文）與純 URL 提取
        let richExtracted = ClipboardHistoryStore.extractCleanedText(
            strings: ["\u{FFFC}", "Mac 備忘錄複製文字"],
            urls: nil
        )
        #expect(richExtracted == "Mac 備忘錄複製文字")

        let urlExtracted = ClipboardHistoryStore.extractCleanedText(
            strings: [],
            urls: [try #require(URL(string: "https://navi.noadiah.com/privacy"))]
        )
        #expect(urlExtracted == "https://navi.noadiah.com/privacy")
    }
}
