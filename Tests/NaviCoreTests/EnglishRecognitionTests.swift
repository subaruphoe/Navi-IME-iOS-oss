import Foundation
@testable import NaviCore
import NaviLexiconData
import SQLite3
import Testing

@Suite("F9 Conflict-Safe High-Confidence English Recognition")
struct EnglishRecognitionTests {
    private static let promotedEnglishProbes: [(input: String, expected: String)] = [
        ("apple", "apple"),
        ("hello", "hello"),
        ("world", "world"),
        ("iphone", "iPhone"),
        ("wifi", "WiFi"),
        ("api", "API"),
        ("coffee", "coffee"),
        ("thanks", "thanks"),
        ("sorry", "sorry"),
        ("ok", "OK"),
        ("python", "python"),
    ]

    private static let protectedChineseOverlapProbes: [String] = [
        "man", "fan", "me", "he", "she", "no", "we",
        "home", "name", "hao", "ai", "like", "make",
        "my", "is", "it", "id",
    ]

    private func makeEngine(mode: Bool, layout: LetterLayout = .qwerty, memory: UserMemoryStore = UserMemoryStore(defaults: nil)) throws -> NaviLexiconEngine {
        let url = try #require(NaviLexiconData.databaseURL)
        var opts = EngineOptions()
        opts.isMandarinMode = mode
        opts.letterLayout = layout
        return try NaviLexiconEngine(
            databaseURL: url,
            t9DatabaseURL: NaviLexiconData.t9DatabaseURL,
            options: opts,
            memory: memory
        )
    }

    @Test func unambiguousEnglishPromotesToPrimaryInBothWuAndMandarinModes() throws {
        for isMandarin in [false, true] {
            let engine = try makeEngine(mode: isMandarin)
            for (input, expected) in Self.promotedEnglishProbes {
                let cands = engine.candidates(for: input, limit: 6)
                let top = try #require(cands.first, "No candidate for \(input) (mandarin=\(isMandarin))")
                #expect(top.kind == .english, "\(input) (mandarin=\(isMandarin)) got \(top.kind) \(top.text)")
                #expect(top.text == expected)
                #expect(top.traditionalText == expected)
            }
        }
    }

    @Test func overlappingAndShortInputsNeverHijackChinesePrimary() throws {
        for isMandarin in [false, true] {
            let engine = try makeEngine(mode: isMandarin)
            for input in Self.protectedChineseOverlapProbes {
                let cands = engine.candidates(for: input, limit: 6)
                let top = try #require(cands.first, "No candidate for \(input) (mandarin=\(isMandarin))")
                #expect(top.kind != .english, "Overlap \(input) hijacked #1 in mandarin=\(isMandarin) with \(top.text)")
            }
        }
    }

    @Test func curatedApiPromotionSecondaryOverlapAndCrossModeHttpRespectAcronymScoping() throws {
        let wuEngine = try makeEngine(mode: false)
        let mdEngine = try makeEngine(mode: true)

        // 精選技術縮寫 api 於雙模均升為首位（不受無註釋 zaonhe 詞條阿扁或純雙音節切分阻塞）
        let wuApi = try #require(wuEngine.candidates(for: "api", limit: 12).first)
        #expect(wuApi.kind == .english && wuApi.text == "API")
        let mdApi = try #require(mdEngine.candidates(for: "api", limit: 12).first)
        #expect(mdApi.kind == .english && mdApi.text == "API")

        // 普通話重疊詞 name/home/like/make 保留中文首位，但英文仍出現於前 12 個候選（不得埋沒在 256 單字之後）
        for overlap in ["name", "home", "like", "make"] {
            let mdCands = mdEngine.candidates(for: overlap, limit: 12)
            #expect(mdCands.first?.kind != .english, "Overlap \(overlap) hijacked #1 in Mandarin")
            #expect(mdCands.contains { $0.kind == .english && $0.text == overlap }, "Secondary \(overlap) missing from top 12 in Mandarin")
        }

        // 專有名詞／非精選大寫縮寫（China/CIA/GUI/Shanghai/Beijing）絕不劫持中文首位
        for properNoun in ["china", "cia", "gui", "shanghai", "beijing"] {
            let wuTop = try #require(wuEngine.candidates(for: properNoun, limit: 6).first)
            #expect(wuTop.kind != .english, "Proper noun \(properNoun) hijacked Wu #1 with \(wuTop.text)")
            let mdTop = try #require(mdEngine.candidates(for: properNoun, limit: 6).first)
            #expect(mdTop.kind != .english, "Proper noun \(properNoun) hijacked Mandarin #1 with \(mdTop.text)")
        }

        // 滬語 http 受「瞎七搭八 (8050)」縮寫保護維持中文首位；普通話模式不受跨模態吳語縮寫干擾，HTTP 升為首位
        let wuHttp = try #require(wuEngine.candidates(for: "http", limit: 12).first)
        #expect(wuHttp.kind != .english)
        let mdHttp = try #require(mdEngine.candidates(for: "http", limit: 12).first)
        #expect(mdHttp.kind == .english && mdHttp.text == "HTTP")
    }

    @Test func t9EnglishPromotionRespectsDigitCollisionGate() throws {
        let wuT9 = try makeEngine(mode: false, layout: .t9)
        let mdT9 = try makeEngine(mode: true, layout: .t9)

        // 27753 = apple, 43556 = hello（無強雙音節中文詞碰撞，雙模均升為第 1 候選）
        for (digits, expected) in [("27753", "apple"), ("43556", "hello")] {
            let wuTop = try #require(wuT9.candidates(for: digits, limit: 6).first)
            #expect(wuTop.kind == .english && wuTop.text == expected, "Wu T9 \(digits) got \(wuTop.text)")
            let mdTop = try #require(mdT9.candidates(for: digits, limit: 6).first)
            #expect(mdTop.kind == .english && mdTop.text == expected, "Md T9 \(digits) got \(mdTop.text)")
        }

        // 474663 在普通話九鍵無衝突升為 iPhone；在滬語九鍵因與「一元 (iq gnioe)」碰撞而嚴守不劫持
        let mdIphone = try #require(mdT9.candidates(for: "474663", limit: 6).first)
        #expect(mdIphone.kind == .english && mdIphone.text == "iPhone")
        let wuIphone = try #require(wuT9.candidates(for: "474663", limit: 6).first)
        #expect(wuIphone.kind != .english)

        // 與中文詞衝突的數字串（如 9434 = 佢埃個／這個, 6263 = 哪能／馬克, 5453 = 立刻）不應劫持中文 #1
        for digits in ["9434", "6263", "5453"] {
            let wuTop = try #require(wuT9.candidates(for: digits, limit: 6).first)
            #expect(wuTop.kind != .english, "Wu T9 \(digits) hijacked by \(wuTop.text)")
            let mdTop = try #require(mdT9.candidates(for: digits, limit: 6).first)
            #expect(mdTop.kind != .english, "Md T9 \(digits) hijacked by \(mdTop.text)")
        }
    }

    @Test @MainActor func englishCommitNeverPollutesUserMemoryStore() throws {
        let suiteName = "com.navi.tests.en.mem.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("navi-en-mem-\(UUID().uuidString)", isDirectory: true)
        defer {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: dir)
        }

        let memory = UserMemoryStore(defaults: defaults, storageDirectoryURL: dir)
        memory.saveDelay = 10.0

        for isMandarin in [false, true] {
            let engine = try makeEngine(mode: isMandarin, memory: memory)
            let output = BufferTextOutput()
            let session = InputSession(engine: engine, output: output)

            for ch in "iphone" { session.type(String(ch)) }
            let top = try #require(session.candidates.first)
            #expect(top.kind == .english && top.text == "iPhone")
            session.select(top)
            #expect(output.text == "iPhone")
            #expect(session.candidates.isEmpty)
            #expect(session.lastCommittedTraditional.isEmpty)
        }

        #expect(memory.allLearnedEntries().isEmpty)
        #expect(memory.selectionPreferenceBoosts(for: "iphone").isEmpty)
        #expect(memory.selectionPreferenceBoosts(for: "md:iphone").isEmpty)
        #expect(memory.topBigrams(after: "iPhone").isEmpty)
        #expect(memory.topBigrams(after: "md:iPhone").isEmpty)
    }

    @Test func engineWithoutEnglishTableStaysSafe() throws {
        let tmpDB = FileManager.default.temporaryDirectory
            .appendingPathComponent("navi-no-en-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: tmpDB) }

        var handle: OpaquePointer?
        #expect(sqlite3_open(tmpDB.path, &handle) == SQLITE_OK)

        let ddl = """
        CREATE TABLE meta (k TEXT PRIMARY KEY, v TEXT NOT NULL);
        INSERT INTO meta VALUES ('schema_version', '4');
        CREATE TABLE syllable (text TEXT PRIMARY KEY, count INTEGER NOT NULL DEFAULT 1) WITHOUT ROWID;
        INSERT INTO syllable VALUES ('non', 1), ('hau', 1);
        CREATE TABLE entry (
          id INTEGER PRIMARY KEY,
          text TEXT NOT NULL, simp TEXT, reading TEXT NOT NULL, reading_weight INTEGER NOT NULL DEFAULT 100,
          score INTEGER NOT NULL, source TEXT NOT NULL, gloss TEXT, initials TEXT NOT NULL,
          fuzzy_key TEXT NOT NULL, syllable_count INTEGER NOT NULL, yinping INTEGER NOT NULL DEFAULT 0,
          fw_tag TEXT, domain TEXT
        );
        INSERT INTO entry VALUES (1, '儂好', '侬好', 'non hau', 100, 14000, 'zaonhe', NULL, 'nh', 'nonhau', 2, 0, NULL, NULL);
        INSERT INTO entry VALUES (2, '儂', '侬', 'non', 100, 15000, 'zaonhe', NULL, 'n', 'non', 1, 0, NULL, NULL);
        INSERT INTO entry VALUES (3, '好', '好', 'hau', 100, 14500, 'zaonhe', NULL, 'h', 'hau', 1, 0, NULL, NULL);
        CREATE TABLE mandarin (
          id INTEGER PRIMARY KEY,
          text TEXT NOT NULL, simp TEXT, pinyin TEXT NOT NULL, initials TEXT NOT NULL,
          score INTEGER NOT NULL, domain TEXT
        );
        INSERT INTO mandarin VALUES (1, '蘋果', '苹果', 'ping guo', 'p g', 12000, NULL);
        CREATE TABLE function_word (
          tag TEXT NOT NULL, category TEXT NOT NULL, text TEXT NOT NULL,
          rank INTEGER NOT NULL, ord INTEGER NOT NULL, source TEXT NOT NULL,
          PRIMARY KEY (tag, text)
        ) WITHOUT ROWID;
        CREATE TABLE pinyin_syllable (text TEXT PRIMARY KEY) WITHOUT ROWID;
        INSERT INTO pinyin_syllable VALUES ('ping'), ('guo');
        CREATE TABLE t2s (k TEXT PRIMARY KEY, v TEXT NOT NULL) WITHOUT ROWID;
        """
        #expect(sqlite3_exec(handle, ddl, nil, nil, nil) == SQLITE_OK)
        sqlite3_close(handle)
        handle = nil

        let engine = try NaviLexiconEngine(databaseURL: tmpDB)
        #expect(engine.candidates(for: "nonhau", limit: 4).first?.text == "儂好")
        let apple = engine.candidates(for: "apple", limit: 4)
        #expect(!apple.contains { $0.kind == .english })
    }
}
