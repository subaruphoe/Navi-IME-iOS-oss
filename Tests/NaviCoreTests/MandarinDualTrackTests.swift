import Foundation
@testable import NaviCore
import NaviLexiconData
import Testing

@Suite("F7/F8 Dual-Track Mandarin Mode & Memory Isolation")
struct MandarinDualTrackTests {
    private func makeIsolatedMemory(tag: String) throws -> (store: UserMemoryStore, cleanup: () -> Void) {
        let suiteName = "com.navi.tests.md.\(tag).\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("navi-md-mem-\(tag)-\(UUID().uuidString)", isDirectory: true)
        let store = UserMemoryStore(defaults: defaults, storageDirectoryURL: dir)
        store.saveDelay = 10.0
        return (store, {
            defaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: dir)
        })
    }

    private func makeEngine(
        mode: Bool = true,
        layout: LetterLayout = .qwerty,
        showWuReading: Bool = false,
        memory: UserMemoryStore = UserMemoryStore(defaults: nil)
    ) throws -> NaviLexiconEngine {
        let url = try #require(NaviLexiconData.databaseURL)
        var opts = EngineOptions()
        opts.isMandarinMode = mode
        opts.letterLayout = layout
        opts.showWuReadingInMandarin = showWuReading
        return try NaviLexiconEngine(
            databaseURL: url,
            t9DatabaseURL: NaviLexiconData.t9DatabaseURL,
            options: opts,
            memory: memory
        )
    }

    @Test func engineOptionsCompatibilityAndSettingsKey() throws {
        var opts = EngineOptions()
        #expect(!opts.isMandarinMode)
        #expect(!opts.isMandarinReverseLookup)
        #expect(!opts.showWuReadingInMandarin)

        opts.isMandarinReverseLookup = true
        #expect(opts.isMandarinMode)
        opts.isMandarinMode = false
        #expect(!opts.isMandarinReverseLookup)

        let suiteName = "com.navi.tests.settings.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set(true, forKey: NaviSettingsKey.mandarinShowWuReading)
        let loaded = EngineOptions.load(from: defaults)
        #expect(loaded.showWuReadingInMandarin)
    }

    @Test func wuReadingAnnotationPopulatesAcrossQwertyDvorakT9WithoutOverwritingPinyin() throws {
        let offEngine = try makeEngine(mode: true, layout: .qwerty, showWuReading: false)
        let offRes = offEngine.candidates(for: "shuijiao", limit: 6)
        let offSleep = try #require(offRes.first { $0.text == "睡覺" })
        #expect(offSleep.reading == "shui jiao")
        #expect(offSleep.wuReading == nil)

        for layout in [LetterLayout.qwerty, LetterLayout.dvorak] {
            let engine = try makeEngine(mode: true, layout: layout, showWuReading: true)
            let res = engine.lookupCandidates("shuijiao", limit: 6, alternatives: [:])
            let sleepCand = try #require(res.candidates.first { $0.text == "睡覺" })
            #expect(sleepCand.kind == .mandarin)
            #expect(sleepCand.reading == "shui jiao")
            #expect(!(sleepCand.wuReading ?? "").isEmpty)

        }

        let t9Engine = try makeEngine(mode: true, layout: .t9, showWuReading: true)
        let t9Res = t9Engine.lookupCandidates("74845426", limit: 8, alternatives: [:])
        let t9Sleep = try #require(t9Res.candidates.first { $0.text == "睡覺" })
        #expect(t9Sleep.reading == "shui jiao")
        #expect(!(t9Sleep.wuReading ?? "").isEmpty)
    }

    @Test func f7HaipaiSpecialtyAndCoreMandarinQualityWithoutHomophonePollution() throws {
        let engine26 = try makeEngine(mode: true, layout: .qwerty, showWuReading: true)
        let specialtyProbes26: [(String, String, String)] = [
            ("wose", "殟塞", "wo se"),
            ("ganaomeng", "軋鬧猛", "ga nao meng"),
            ("baixiang", "白相", "bai xiang"),
            ("xiaonan", "小囝", "xiao nan"),
            ("nongtang", "弄堂", "nong tang"),
            ("chaitou", "差頭", "chai tou"),
        ]
        for (input, expectedText, expectedPy) in specialtyProbes26 {
            let top = try #require(engine26.candidates(for: input, limit: 5).first { !$0.isEmoji }, "No match for \(input)")
            #expect(top.text == expectedText, "\(input) expected \(expectedText), got \(top.text)")
            #expect(top.reading == expectedPy)
            #expect(!(top.wuReading ?? "").isEmpty)
        }

        // 現代日常普通話高頻詞組居首，且絕不被上海話諧音詞（如 戲臺/無視/二者）侵佔
        let coreMandarinProbes: [(String, String)] = [
            ("shide", "是的"),
            ("haode", "好的"),
            ("chifan", "吃飯"),
            ("ganma", "幹嘛"),
            ("meishi", "沒事"),
            ("weixin", "微信"),
            ("woxihuanni", "我喜歡你"),
        ]
        for (input, expectedTop) in coreMandarinProbes {
            let cands = engine26.candidates(for: input, limit: 8).filter { !$0.isEmoji }
            let top = try #require(cands.first, "No match for \(input)")
            #expect(top.traditionalText == expectedTop, "\(input) expected #1 \(expectedTop), got \(top.traditionalText)")
        }

        let shideTexts = Set(engine26.candidates(for: "shide", limit: 10).map(\.traditionalText))
        #expect(!shideTexts.contains("戲臺"))
        #expect(!shideTexts.contains("時代"))
        let woziTexts = Set(engine26.candidates(for: "wozi", limit: 10).map(\.traditionalText))
        #expect(!woziTexts.contains("無視"))
        #expect(!woziTexts.contains("無知"))

        // 26 鍵普通話 preedit 與首位候選讀音對齊（ganaomeng → "ga nao meng"）
        let ganaLookup = engine26.lookupCandidates("ganaomeng", limit: 6, alternatives: [:])
        #expect(ganaLookup.candidates.first?.traditionalText == "軋鬧猛")
        #expect(ganaLookup.preedit == "ga nao meng")

        // 九鍵 T9 同步支持海派特色詞與日常高頻普通話
        let engineT9 = try makeEngine(mode: true, layout: .t9, showWuReading: true)
        #expect(engineT9.candidates(for: "74433", limit: 5).first?.traditionalText == "是的")
        #expect(engineT9.candidates(for: "9673", limit: 5).first?.traditionalText == "殟塞")
        #expect(engineT9.candidates(for: "426266364", limit: 5).first?.traditionalText == "軋鬧猛")
        #expect(engineT9.candidates(for: "9694482664", limit: 5).first?.traditionalText == "我喜歡你")
    }

    @Test @MainActor func mandarinSessionSupportsPredictionsSegmentedCoinedWordsUndoAndIsolatesFromWu() async throws {
        let (mem, cleanup) = try makeIsolatedMemory(tag: "isolation")
        defer { cleanup() }

        let engine = try makeEngine(mode: true, layout: .qwerty, showWuReading: true, memory: mem)
        let output = BufferTextOutput()
        let session = InputSession(engine: engine, output: output)

        func waitUntil(_ condition: () -> Bool) async {
            for _ in 0..<100 where !condition() {
                try? await Task.sleep(for: .milliseconds(10))
            }
        }

        // 1. 分段自組詞（詞庫外實詞組合）：打 "lanmian" 選「藍」+「棉」
        for ch in "lanmian" { session.type(String(ch)) }
        let lan = try #require(session.candidates.first { $0.traditionalText == "藍" && $0.matchedInput == "lan" })
        session.select(lan)
        let mianFirst = try #require(session.candidates.first { $0.traditionalText == "棉" && $0.matchedInput == "mian" })
        session.select(mianFirst)
        #expect(output.text == "藍棉")
        await waitUntil { mem.allLearnedEntries().contains { $0.inputKey == "md:lanmian" && $0.text == "藍棉" } }
        #expect(mem.allLearnedEntries().contains { $0.inputKey == "md:lanmian" && $0.text == "藍棉" })
        #expect(session.candidates.allSatisfy { $0.matchedInput.isEmpty && $0.kind == .mandarin })
        // 上屏後聯想在普通話模式透過 InputSession.select 正常更新 session.candidates
        for ch in "jintian" { session.type(String(ch)) }
        let jintian = try #require(session.candidates.first { $0.traditionalText == "今天" })
        session.select(jintian)
        #expect(!session.candidates.isEmpty)
        #expect(session.candidates.allSatisfy { $0.matchedInput.isEmpty && $0.kind == .mandarin })

        // 自組詞立即於普通話模式召回，且絕不污染滬語模式
        #expect(engine.candidates(for: "lanmian", limit: 6).contains { $0.traditionalText == "藍棉" && $0.isUserMemory })

        var wuOpts = EngineOptions()
        wuOpts.isMandarinMode = false
        engine.options = wuOpts
        engine.applyStagedOptions()
        #expect(!engine.candidates(for: "lanmian", limit: 8).contains { $0.traditionalText == "藍棉" && $0.isUserMemory })

        // 切回普通話模式，測試退格反悔回滾自組詞
        var mdOpts = EngineOptions()
        mdOpts.isMandarinMode = true
        mdOpts.showWuReadingInMandarin = true
        engine.options = mdOpts
        engine.applyStagedOptions()

        output.text = ""
        for ch in "zhuomian" { session.type(String(ch)) }
        let zhuo = try #require(session.candidates.first { $0.traditionalText == "桌" && $0.matchedInput == "zhuo" })
        session.select(zhuo)
        let mian = try #require(session.candidates.first { $0.traditionalText == "棉" && $0.matchedInput == "mian" })
        session.select(mian)
        #expect(output.text == "桌棉")
        await waitUntil { mem.allLearnedEntries().contains { $0.inputKey == "md:zhuomian" && $0.text == "桌棉" } }
        #expect(mem.allLearnedEntries().contains { $0.inputKey == "md:zhuomian" && $0.text == "桌棉" })

        session.deleteBackward() // 反悔退格應撤銷「桌棉」
        await waitUntil { !mem.allLearnedEntries().contains { $0.inputKey == "md:zhuomian" && $0.text == "桌棉" } }
        #expect(!mem.allLearnedEntries().contains { $0.inputKey == "md:zhuomian" && $0.text == "桌棉" })

        // 2. 動態選詞偏好（"md:" 與 "mdt9:" 隔離，且 Bigram 以 "md:" 隔離）
        let sheCands = engine.candidates(for: "she", limit: 8)
        if sheCands.count >= 2 {
            let second = sheCands[1]
            engine.recordSelection(input: "she", candidate: second, previousContext: "今天")
            engine.recordSelection(input: "she", candidate: second, previousContext: "今天")
            #expect((mem.selectionPreferenceBoosts(for: "md:she")["text:\(second.traditionalText)"] ?? 0) > 0)
            #expect(mem.selectionPreferenceBoosts(for: "she").isEmpty)
            #expect(mem.topBigrams(after: "md:今天").contains(second.traditionalText))
            #expect(!mem.topBigrams(after: "今天").contains(second.traditionalText))
            let reordered = engine.candidates(for: "she", limit: 8)
            #expect(reordered.first?.traditionalText == second.traditionalText)
        }

        // 3. T9 普通話選詞隔離鍵 "mdt9:"
        var t9MdOpts = mdOpts
        t9MdOpts.letterLayout = .t9
        engine.options = t9MdOpts
        engine.applyStagedOptions()
        let t9Cands = engine.candidates(for: "743", limit: 8)
        if let pick = t9Cands.first(where: { $0.kind == .mandarin && !$0.isEmoji }) {
            engine.recordSelection(input: "743", candidate: pick, previousContext: nil)
            #expect((mem.selectionPreferenceBoosts(for: "mdt9:743")["text:\(pick.traditionalText)"] ?? 0) > 0)
        }

        // 4. JSON 匯出／重新匯入保留 md: 前綴記憶且與滬語隔離
        let exported = try mem.exportJSONData()
        let (mem2, cleanup2) = try makeIsolatedMemory(tag: "reimport")
        defer { cleanup2() }
        _ = try mem2.importJSONData(exported, merge: false)
        #expect(mem2.allLearnedEntries().contains { $0.inputKey == "md:lanmian" && $0.text == "藍棉" })
        #expect(!mem2.selectionPreferenceBoosts(for: "md:she").isEmpty)
        #expect(mem2.selectionPreferenceBoosts(for: "she").isEmpty)
    }

    @Test("上海話模式混打普通話候選依設定標註滬音，關閉時不標註")
    func wuModeMixedMandarinCandidatesFollowWuReadingSetting() throws {
        let on = try makeEngine(mode: false, showWuReading: true)
        let resOn = on.lookup("zhidao", limit: 10)
        let mdOn = try #require(resOn.candidates.first { $0.text == "知道" && $0.kind == .mandarin })
        #expect(!(mdOn.wuReading ?? "").isEmpty)
        let off = try makeEngine(mode: false, showWuReading: false)
        let resOff = off.lookup("zhidao", limit: 10)
        #expect(resOff.candidates.filter { $0.kind == .mandarin }.allSatisfy { $0.wuReading == nil })
    }

    @Test("普通話模式上屏後聯想絕不洩漏原始正字法標記或純吳語助詞")
    func mandarinPostCommitPredictionsNeverLeakRawOrthographyTags() throws {
        let (mem, cleanup) = try makeIsolatedMemory(tag: "md_preds")
        defer { cleanup() }
        var opts = EngineOptions()
        opts.isMandarinMode = true
        opts.showWuReadingInMandarin = true
        let engine = try NaviLexiconEngine(
            databaseURL: try #require(NaviLexiconData.databaseURL),
            t9DatabaseURL: NaviLexiconData.t9DatabaseURL,
            options: opts,
            memory: mem
        )

        for ctx in ["我們", "你好", "今天", "上海"] {
            let preds = engine.predictions(after: ctx, limit: 20)
            #expect(!preds.isEmpty)
            for cand in preds {
                #expect(!cand.text.contains("{"))
                #expect(!cand.text.contains("}"))
                #expect(!cand.traditionalText.contains("{"))
                #expect(!cand.traditionalText.contains("}"))
                #expect(!["哉", "伐", "咾", "末", "扗許"].contains(cand.traditionalText))
            }
        }
        // 開源版無語義向量兜底時，無前綴續寫詞條返回空或僅返回純淨無標記候選
        for ctx in ["是的", "隨便測試詞"] {
            for cand in engine.predictions(after: ctx, limit: 12) {
                #expect(!cand.text.contains("{") && !cand.text.contains("}"))
            }
        }
    }

    @Test("基礎滬語詞雙拼、滬普無捲舌清濁音、最多雙讀音標註與後綴 -哉 → -了")
    func foundationalWuWordsMaxTwoReadingsAndNoZaiPredictions() throws {
        let mdEngine = try makeEngine(mode: true, layout: .qwerty, showWuReading: true)

        // 1. 普通話模式下 mesi 與 wushi 皆可打出基礎詞「物事」，且滬普讀音無捲舌音、全濁字歸不送氣塞音／塞擦音（如 dongdi→銅鈿、nanweijing→難爲情）
        let mesiCands = mdEngine.candidates(for: "mesi", limit: 8)
        #expect(mesiCands.first?.traditionalText == "物事")
        let wushiCands = mdEngine.candidates(for: "wushi", limit: 10)
        #expect(wushiCands.contains { $0.traditionalText == "物事" })
        #expect(!mdEngine.candidates(for: "meshi", limit: 10).contains { $0.traditionalText == "物事" })
        for (hupuInput, expectedWord) in [
            ("dongdi", "銅鈿"),
            ("nanweijing", "難爲情"),
            ("zenguang", "辰光"),
            ("ziti", "事體"),
            ("siti", "事體"),
            ("longdang", "弄堂"),
            ("cadou", "差頭"),
            ("zesandi", "十三點"),
            ("kami", "揩面"),
        ] {
            let hits = mdEngine.candidates(for: hupuInput, limit: 8).map(\.traditionalText)
            #expect(hits.contains(expectedWord), "Hupu \(hupuInput) expected \(expectedWord), got \(hits)")
        }
        #expect(mdEngine.candidates(for: "shide", limit: 6).first?.traditionalText == "是的")

        // 2. 普通話模式下上海話讀音最多顯示 2 個最常用讀音（不超過 1 個 " / "）
        for py in ["ge", "na", "da", "ren", "zang", "wushi", "shuijiao"] {
            for cand in mdEngine.candidates(for: py, limit: 12) {
                if let wu = cand.wuReading, !wu.isEmpty {
                    #expect(wu.components(separatedBy: " / ").count <= 2, "Expected <=2 readings for \(cand.traditionalText), got \(wu)")
                }
            }
        }

        // 3. 吳語上屏後詞庫前綴續寫已將陳舊「-哉」規範替換為「-了」
        let wuEngine = try makeEngine(mode: false, layout: .qwerty, showWuReading: false)
        for wuCtx in ["喫飯", "睏覺", "辰光", "股票", "外灘", "結棍"] {
            let preds = wuEngine.predictions(after: wuCtx, limit: 20).map(\.traditionalText)
            #expect(!preds.contains { $0.hasSuffix("哉") }, "Predictions after \(wuCtx) should replace -哉 with -了: \(preds)")
        }
    }
}
