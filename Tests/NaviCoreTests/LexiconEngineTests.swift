import Foundation
import Testing
@testable import NaviCore
import NaviLexiconData

/// Swift 與 Python（Tools/lexicon/wugniu_core.py）正規化結果必須逐條一致。
struct WugniuParityTests {
    struct Vector: Decodable {
        let `in`: String
        let index: String
        let fuzzy: String
    }

    @Test func matchesPythonVectors() throws {
        let url = try #require(Bundle.module.url(forResource: "wugniu_vectors", withExtension: "json"))
        let vectors = try JSONDecoder().decode([Vector].self, from: Data(contentsOf: url))
        #expect(vectors.count > 500)
        for v in vectors {
            let index = Wugniu.indexSyllable(v.in)
            #expect(index == v.index, "index(\(v.in))")
            #expect(Wugniu.fuzzySyllable(index) == v.fuzzy, "fuzzy(\(v.in))")
        }
    }

    @Test func toneMarksAreIgnored() {
        #expect(Wugniu.indexSyllable("ní") == "ni")
        #expect(Wugniu.indexSyllable("nhi") == "ni")
        #expect(Wugniu.indexSyllable("kniau") == "gniau")
        #expect(Wugniu.fuzzySyllable("siau") == "shiau")
    }

    @Test func syllabifierPrefersFewestSyllables() {
        let s = Syllabifier(syllables: ["non", "no", "n", "on", "hau", "ha", "u"])
        let seg = s.segment(Array("nonhau"))
        #expect(seg.syllables == ["non", "hau"])
        #expect(seg.trailingPartial.isEmpty)
        let partial = s.segment(Array("nonh"))
        #expect(partial.syllables == ["non"])
        #expect(partial.trailingPartial == "h")
    }
}

struct LexiconEngineTests {
    let engine: NaviLexiconEngine

    init() throws {
        let url = try #require(NaviLexiconData.databaseURL)
        engine = try NaviLexiconEngine(databaseURL: url)
    }

    @Test func sentenceComposition() {
        #expect(engine.candidates(for: "nonhau", limit: 5).first?.text == "儂好")
        #expect(engine.candidates(for: "ngulaqlaqchiqve", limit: 5).first?.text == "我垃拉喫飯")
        #expect(engine.candidates(for: "zyku", limit: 5).contains { $0.text == "如果" })
        // 左側優先分詞＋上下文感知預測：nongeqgheq 切為 non geq gheq，首選「儂箇個」而非「拿額个」
        #expect(engine.preeditDisplay(for: "nongeqgheq") == "non geq gheq")
        #expect(engine.preeditDisplay(for: "n'") == "n'")
        #expect(engine.preeditDisplay(for: "n'a") == "n'a")
        #expect(engine.preeditDisplay(for: "non'hau'") == "non'hau'")
        #expect(engine.candidates(for: "nongeqgheq", limit: 5).first?.text == "儂箇個")
        #expect(!engine.candidates(for: "nongeqgheq", limit: 5).contains { $0.text == "拿額个" })
    }

    @Test func mergedTsiedoeSplitsSharpSpellingIntoInitialAndSyllable() {
        var options = EngineOptions()
        options.allowsMandarinPinyin = false
        options.distinguishesTsiedoe = false
        engine.options = options

        let input = "iyiqtinnoveqtshin"
        #expect(engine.fastPreeditDisplay(for: input) == "i yiq tin no veq tsh in")
        #expect(engine.preeditDisplay(for: input) == "i yiq tin no veq tsh in")
        #expect(engine.preeditDisplay(for: "tshin") == "tsh in")
        #expect(engine.preeditDisplay(for: "tsh'in") == "tsh'in")
        #expect(engine.candidates(for: "tshin", limit: 120).contains { $0.matchedInput == "tshin" && $0.text.count == 2 })
        #expect(!engine.candidates(for: input, limit: 120).isEmpty)
        #expect(!engine.candidates(for: "zia", limit: 120).contains { $0.text == "謝" && $0.matchedInput == "zia" })

        options.distinguishesTsiedoe = true
        engine.options = options
        #expect(engine.fastPreeditDisplay(for: "tshin") == "tshin")
        #expect(engine.preeditDisplay(for: "tshin") == "tshin")
    }

    @Test func composedSentenceIsFollowedByExistingPrefixWords() throws {
        var options = EngineOptions()
        options.allowsMandarinPinyin = false
        engine.options = options
        let input = "iyiqtinnoveqtshin"
        let candidates = engine.candidates(for: input, limit: 120)
        let first = try #require(candidates.first)
        #expect(first.matchedInput == input)
        let prefix = try #require(candidates.first { $0.matchedInput == "iyiq" && (2...4).contains($0.text.count) })
        #expect(engine.candidates(for: prefix.matchedInput, limit: 120).contains { $0.text == prefix.text })
        let lengths = candidates.dropFirst().map { $0.text.count }
        #expect(zip(lengths, lengths.dropFirst()).allSatisfy { $0 >= $1 })
    }

    @Test func longSentencesSuppressNearDuplicateAlternatives() throws {
        var options = EngineOptions()
        options.allowsMandarinPinyin = false
        engine.options = options
        let input = "iyiqtinnoveqtshin"
        let full = engine.candidates(for: input, limit: 300).filter {
            $0.kind == .lexicon && $0.matchedInput == input && $0.text.count >= 5
        }
        #expect(!full.isEmpty)
        #expect(full.count <= 2)
        if full.count == 2 {
            let first = Array(full[0].text), second = Array(full[1].text)
            let difference = abs(first.count - second.count) + zip(first, second).filter { $0 != $1 }.count
            #expect(difference >= 2)
        }
    }

    @Test func sentenceWithoutLexiconPrefixOffersPathPrefix() throws {
        var options = EngineOptions()
        options.allowsMandarinPinyin = false
        options.accent.mergesIeI = false
        options.accent.mergesAonAn = false
        engine.options = options
        let input = "iyiqtinnoveqtshin"
        let candidates = engine.candidates(for: input, limit: 120)
        let first = try #require(candidates.first)
        let prefix = try #require(candidates.dropFirst().first {
            (2...4).contains($0.text.count) && $0.matchedInput != input && first.text.hasPrefix($0.text)
        })
        #expect(first.matchedInput == input)
        #expect(input.hasPrefix(prefix.matchedInput))
        let lengths = candidates.dropFirst().map { $0.text.count }
        #expect(zip(lengths, lengths.dropFirst()).allSatisfy { $0 >= $1 })
    }

    @Test func existingWholeWordAlsoPromotesItsShortPrefix() throws {
        var options = EngineOptions()
        options.allowsMandarinPinyin = false
        engine.options = options
        let candidates = engine.candidates(for: "zaonheghegho", limit: 120)
        #expect(candidates.first?.text == "上海閒話")
        let prefix = try #require(candidates.first { $0.text == "上海" })
        #expect(prefix.matchedInput == "zaonhe")
        let lengths = candidates.dropFirst().map { $0.text.count }
        #expect(zip(lengths, lengths.dropFirst()).allSatisfy { $0 >= $1 })
    }

    @Test func domainExpansionPacksToggle() {
        // 預設未開啟「宗教」領域詞庫時，純領域詞「三界唯心」（弗分尖團拼作 sekavishin）不出現
        var o = EngineOptions()
        engine.options = o
        #expect(!engine.candidates(for: "sekavishin", limit: 10).contains { $0.text == "三界唯心" })

        // 開啟「宗教」領域詞庫後，解鎖並優先呈現「三界唯心」
        o.enabledDomains = [.religion]
        engine.options = o
        #expect(engine.candidates(for: "sekavishin", limit: 10).first?.text == "三界唯心")

        // 開啟「電腦」領域詞庫後，解鎖「父類」（vule）
        o.enabledDomains = [.computing]
        engine.options = o
        #expect(engine.candidates(for: "vule", limit: 10).contains { $0.text == "父類" })

        // 開啟「藥品」領域詞庫後，解鎖藥品名稱如「布洛芬」（puloqfen）、「奧美拉唑」（aumeilatsou / aumelatsu）
        o.enabledDomains = [.medicine]
        engine.options = o
        #expect(engine.candidates(for: "puloqfen", limit: 10).contains { $0.text == "布洛芬" })
    }

    @Test func longWordIncludesAllFirstSyllableSingleChars() {
        // 打 4 音節長詞時，下拉展開候選菜單應能顯示第一個音節（zaon）對應的所有單字（遠超 8 個）
        let cands = engine.candidates(for: "zaonheghegho", limit: 250)
        let firstSyllableSingleChars = cands.filter { $0.matchedInput == "zaon" && $0.text.count == 1 }
        #expect(firstSyllableSingleChars.count > 20)
    }

    @Test func i18nAndFunctionWordScriptMapping() throws {
        #expect(NaviI18n.text("設定", script: .traditional) == "設定")
        #expect(NaviI18n.text("設定", script: .simplified) == "设定")
        #expect(NaviI18n.text("藥品", script: .simplified) == "药品")
        #expect(NaviI18n.text("記牢个詞彙", script: .simplified) == "记牢个词汇")
        #expect(NaviI18n.text("上一趟雲端備份", script: .simplified) == "上一趟云端备份")
        #expect(NaviI18n.text("豪燥備份到 iCloud", script: .simplified) == "豪燥备份到 iCloud")
        #expect(NaviI18n.text("嘸沒尋着搭界詞條", script: .simplified) == "呒没寻着搭界词条")

        let url = try #require(NaviLexiconData.databaseURL)
        let groups = FunctionWordGroup.load(databaseURL: url)
        let leqHe = try #require(groups.first { $0.id == "{leq he}" })
        let tradDisplay = NaviI18n.displayVariants(for: leqHe, script: .traditional).map(\.display)
        let simpDisplay = NaviI18n.displayVariants(for: leqHe, script: .simplified).map(\.display)
        // 「垃壗」為繁體，「垃𡋤」為簡體，互不混堆
        #expect(tradDisplay.contains("垃壗") && !tradDisplay.contains("垃𡋤"))
        #expect(simpDisplay.contains("垃𡋤") && !simpDisplay.contains("垃壗"))

        // 原子詞素偏好自動連動複合虛詞（如 {geq} + {taeq} -> 搿𡍲 / 箇搭）
        var o = EngineOptions()
        o.preferredVariants = ["{geq}": "搿", "{taeq}": "𡍲", "{gheq}（量詞）": "个", "{e}": "哀"]
        engine.options = o
        #expect(engine.candidates(for: "geqtaq", limit: 5).first?.text == "搿𡍲")
        #expect(engine.candidates(for: "geqgheq", limit: 5).first?.text == "搿个")
        #expect(engine.candidates(for: "etaq", limit: 5).first?.text == "哀𡍲")
    }

    @Test func partialMatchKeepsRemainder() {
        let c = engine.candidates(for: "nonhau", limit: 10).first { $0.text == "儂" }
        #expect(c?.matchedInput == "non")
    }

    @Test func apostropheIsBoundaryAndConsumed() {
        let c = engine.candidates(for: "non'hau", limit: 10).first { $0.text == "儂" }
        #expect(c?.matchedInput == "non'")
    }

    @Test func mandarinMixedInput() {
        let r = engine.lookup("zhidao", limit: 10)
        // 優先上海話輸入，普通話優先級靠後
        #expect(r.candidates.first?.kind == .lexicon)
        #expect(r.candidates.contains { $0.text == "知道" && $0.kind == .mandarin })
    }

    @Test func noAssociationsOnPartialInput() {
        // 單打聲母 "t" 可以出現上海話單字候選，但不是普通話全拼
        let r = engine.lookup("t", limit: 20)
        #expect(!r.candidates.isEmpty)
        #expect(!r.candidates.contains { $0.kind == .mandarin })
        #expect(!engine.isFullMandarinPinyin("t"))
        #expect(engine.isFullMandarinPinyin("ta"))
    }

    @Test func functionWordTagCoversAllReadings() {
        for input in ["leqhe", "laqhe", "lehe"] {
            #expect(engine.candidates(for: input, limit: 3).first?.text == "扗許", "\(input)")
        }
        #expect(engine.candidates(for: "aqla", limit: 3).first?.text == "阿拉")
    }

    @Test func readingsHaveNoToneMarks() {
        let readings = engine.candidates(for: "kuaonhu", limit: 5).map(\.reading)
        #expect(readings.allSatisfy { !$0.contains("á") && !$0.contains("ó") })
    }

    @Test func simplifiedOutput() {
        var o = EngineOptions()
        o.script = .simplified
        engine.options = o
        #expect(engine.candidates(for: "zaonheghegho", limit: 5).contains { $0.text.contains("话") })
        #expect(engine.candidates(for: "sanchi", limit: 5).first?.traditionalText == "生氣")
    }

    @Test func simplifiedPreservesGoAndGeSeparately() {
        var options = EngineOptions()
        options.script = .simplified
        engine.options = options
        #expect(engine.candidates(for: "geq", limit: 100).contains { $0.text == "箇" })
        #expect(engine.candidates(for: "gheq", limit: 100).contains { $0.text == "个" })
        #expect(engine.candidates(for: "geqgheq", limit: 100).contains { $0.text == "箇个" })
        #expect(engine.candidates(for: "nongeqgheq", limit: 100).contains { $0.text == "侬箇个" })
    }

    @Test func variantPreference() {
        var o = EngineOptions()
        o.preferredVariants = ["{veq}": "勿"]
        engine.options = o
        let c = engine.candidates(for: "veq", limit: 5)
        #expect(c.first?.text == "勿")
        o.preferredVariants = ["{leq he}": "勒海"]
        engine.options = o
        #expect(engine.candidates(for: "leqhe", limit: 3).first?.text == "勒海")

        // {leq/laq} 可選「在」「扗」「勒」「垃」
        for v in ["在", "扗", "勒", "垃"] {
            o.preferredVariants = ["{leq/laq}": v]
            engine.options = o
            #expect(engine.candidates(for: "leq", limit: 5).first?.text == v)
            #expect(engine.candidates(for: "laq", limit: 5).first?.text == v)
        }

        // {leq laq} 支援「在扗」
        o.preferredVariants = ["{leq laq}": "在扗"]
        engine.options = o
        #expect(engine.candidates(for: "leqlaq", limit: 5).first?.text == "在扗")
        #expect(engine.candidates(for: "laqlaq", limit: 5).first?.text == "在扗")

        // {laon}（上面）可選「丄」「浪」「上」
        o.preferredVariants = ["{laon}（上面）": "丄"]
        engine.options = o
        #expect(engine.candidates(for: "laon", limit: 5).first?.text == "丄")

        o.preferredVariants = ["{laon}（上面）": "浪"]
        engine.options = o
        #expect(engine.candidates(for: "laon", limit: 5).first?.text == "浪")

        // 「上」已從 {laon}（上面）移除；舊存檔選「上」回退「丄」，「上」本字照常可打
        o.preferredVariants = ["{laon}（上面）": "上"]
        engine.options = o
        #expect(engine.candidates(for: "laon", limit: 5).first?.text == "丄")
        #expect(engine.candidates(for: "zaon", limit: 5).first?.text == "上")
    }

    @Test func vaqCanPreferFouWithoutChangingOtherReadings() {
        var options = EngineOptions()
        options.allowsMandarinPinyin = false
        engine.options = options
        let variants = Set(["伐", "𠲎", "否"])
        #expect(engine.candidates(for: "va", limit: 20).first(where: { variants.contains($0.text) })?.text == "伐")

        options.preferredVariants = ["{va}": "否"]
        engine.options = options
        #expect(engine.candidates(for: "va", limit: 20).first(where: { variants.contains($0.text) })?.text == "否")
        #expect(engine.candidates(for: "feu", limit: 50).contains { $0.text == "否" })
        // 八百弗分（預設開）下 vaq 仍可打出「伐」（詞庫 vaeq）
        options.preferredVariants = [:]
        engine.options = options
        #expect(engine.candidates(for: "vaq", limit: 20).contains { $0.text == "伐" })
        options.preferredVariants = ["{va}": "否"]
        engine.options = options

        options.script = .simplified
        engine.options = options
        #expect(engine.candidates(for: "va", limit: 20).first(where: { variants.contains($0.text) })?.text == "否")
    }

    @Test func accentDescriptionsHaveRequestedSimplifiedText() {
        #expect(NaviI18n.text("-aeq 搭 -aq 合併，譬如「八」「百」。", script: .simplified) == "-aeq 搭 -aq 合并，譬如「八」「百」。")
        #expect(NaviI18n.text("-oq 搭 -ueq 合併，譬如「國」「骨」。", script: .simplified) == "-oq 搭 -ueq 合并，譬如「国」「骨」。")
        #expect(NaviI18n.text("擦音後 -oe 搭 -e 有條件合併，譬如「歲 se」「最 tse」「脆 tshe」。", script: .simplified) == "擦音后 -oe 搭 -e 有条件合并，譬如「岁 se」「最 tse」「脆 tshe」。")
    }

    @Test func newLeqLaonDefaultAndLegacyVaqPreference() throws {
        var options = EngineOptions()
        options.allowsMandarinPinyin = false
        engine.options = options
        for input in ["leqlaon", "laqlaon", "lelaon"] {
            #expect(engine.candidates(for: input, limit: 30).first?.text == "扗丄", "\(input)")
        }
        options.preferredVariants = ["{leq laon}": "勒浪"]
        engine.options = options
        #expect(engine.candidates(for: "leqlaon", limit: 30).first?.text == "勒浪")
        options.preferredVariants = ["{va}": "哇"]
        engine.options = options
        let variants = Set(["伐", "𠲎", "否"])
        #expect(engine.candidates(for: "vaq", limit: 30).first(where: { variants.contains($0.text) })?.text == "伐")
        #expect(engine.candidates(for: "vaq", limit: 100).contains { $0.text == "哇" })
        #expect(engine.candidates(for: "ua", limit: 100).contains { $0.text == "哇" })

        let suite = "navi.orthography.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        // 舊鍵 {vaq} 存「哇」：搬到 {va} 後仍回退默認
        defaults.set("哇", forKey: FunctionWordGroup.keyPrefix + "{vaq}")
        #expect(EngineOptions.load(from: defaults).preferredVariants["{va}"] == nil)
        // 舊鍵 {taq}／{vaq} 的正常選擇搬到新鍵
        defaults.removeObject(forKey: FunctionWordGroup.keyPrefix + "{va}")
        defaults.set("搭", forKey: FunctionWordGroup.keyPrefix + "{taq}")
        defaults.set("否", forKey: FunctionWordGroup.keyPrefix + "{vaq}")
        let migrated = EngineOptions.load(from: defaults).preferredVariants
        #expect(migrated["{taeq}"] == "搭" && migrated["{va}"] == "否")
        #expect(defaults.string(forKey: FunctionWordGroup.keyPrefix + "{taq}") == nil)
    }

    @Test func laeqVariantsJoinLocativeSeriesAndDaqJoinsTaq() throws {
        var options = EngineOptions()
        options.allowsMandarinPinyin = false
        let expected: [(tag: String, text: String, input: String)] = [
            ("{leq/laq}", "辣", "leq"), ("{leq he}", "辣海", "leqhe"), ("{leq ke}", "辣蓋", "leqke"),
            ("{leq laq}", "辣辣", "leqlaq"), ("{leq laon}", "辣浪", "leqlaon"), ("{taeq}", "墶", "taq"),
        ]
        let groups = FunctionWordGroup.load(databaseURL: try #require(NaviLexiconData.databaseURL))
        for item in expected {
            let group = try #require(groups.first { $0.id == item.tag }, "\(item.tag)")
            #expect(group.variants.contains(item.text), "\(item.tag) 缺 \(item.text)")
            #expect(group.variants.first != item.text, "新增寫法不應成爲預設")
            options.preferredVariants = [item.tag: item.text]
            engine.options = options
            #expect(engine.candidates(for: item.input, limit: 30).first?.text == item.text, "\(item.input)")
        }
        // 「墶」跟隨 {taeq} 連動複合詞
        options.preferredVariants = ["{taeq}": "墶"]
        engine.options = options
        #expect(engine.candidates(for: "geqtaq", limit: 30).first?.text == "箇墶")
        options.script = .simplified
        engine.options = options
        #expect(engine.candidates(for: "geqtaq", limit: 30).first?.text == "箇垯")
        // 「辣」本身的讀音 laeq 照舊
        options = EngineOptions()
        options.allowsMandarinPinyin = false
        engine.options = options
        #expect(engine.candidates(for: "laeq", limit: 30).contains { $0.text == "辣" })
    }

    @Test func functionWordPreferenceDoesNotOverrideLexiconWordsInSentences() {
        // 虛詞正字法偏好只應決定同虛詞組內部的異寫排序，不得虛增分數壓過多字詞或更高頻實字
        var o = EngineOptions()
        engine.options = o
        #expect(engine.candidates(for: "kheutshypeqchin", limit: 5).first?.text == "口齒不清")
        #expect(engine.candidates(for: "lau", limit: 5).first?.text == "老")

        // 切換 {peq} = 畀、分尖團、協會式 -h（復現 kheu tshy peh tshin → 口齒不清，而非 口齒畀清）
        o.scheme = .yahwe
        o.distinguishesTsiedoe = true
        o.preferredVariants = ["{peq}": "畀"]
        engine.options = o
        #expect(engine.candidates(for: "kheutshypehtshin", limit: 5).first?.text == "口齒不清")
        #expect(engine.candidates(for: "peh", limit: 5).first?.text == "畀")

        engine.options = EngineOptions()
    }

    @Test func tsiedoeMergedByDefaultAndCanBeDistinguished() {
        var o = EngineOptions()
        #expect(o.distinguishesTsiedoe == false)
        engine.options = o
        // 不分尖團時尖音不能作單音節匹配，但可拆成聲母＋後續音節，或出現前綴候選。
        #expect(engine.candidates(for: "shi", limit: 24).contains { $0.text == "西" })
        for (input, sharpCharacter) in [("si", "西"), ("siau", "小")] {
            #expect(!engine.candidates(for: input, limit: 120).contains {
                $0.kind == .lexicon && $0.matchedInput == input && $0.text == sharpCharacter
            })
        }

        // 開啟「分尖團」後，打 shi 不應出「西」，打 si 才出「西」
        o.distinguishesTsiedoe = true
        engine.options = o
        #expect(!engine.candidates(for: "shi", limit: 24).contains { $0.text == "西" })
        #expect(engine.candidates(for: "si", limit: 24).contains { $0.text == "西" })
    }

    @Test func stableTokenizerInitialsAndNoExcessivePredictions() {
        // 1. 聲母單打必有單字候選
        for initial in ["t", "d", "sh", "kh", "gn", "ts", "tsh", "c", "ch", "zh"] {
            let cands = engine.candidates(for: initial, limit: 10)
            #expect(!cands.isEmpty, "單打聲母 \(initial) 應有候選字")
            #expect(cands.first?.text.count == 1)
        }

        // 2. 全聲母簡拼必有候選
        for initialsInput in ["nh", "zh", "bd", "shgh"] {
            let cands = engine.candidates(for: initialsInput, limit: 10)
            #expect(!cands.isEmpty, "全聲母輸入 \(initialsInput) 應有候選詞")
        }

        // 2b. 成音節鼻音與次濁轉清：m／n 單打時前幾位就有嘸、姆／嗯；陰平寫法 mh／nh 只出陰平字（嗯、唔／姆）而不出純陽調（俉、爾／嘸），且 nh 仍保留聲母簡拼「儂好」
        #expect(engine.candidates(for: "m", limit: 8).contains { $0.text == "姆" })
        #expect(engine.candidates(for: "m", limit: 8).contains { $0.text == "嘸" })
        #expect(engine.candidates(for: "n", limit: 8).contains { $0.text == "嗯" })
        let mh = engine.candidates(for: "mh", limit: 10)
        #expect(mh.contains { $0.text == "姆" })
        #expect(!mh.contains { $0.text == "嘸" })
        let nh = engine.candidates(for: "nh", limit: 10)
        #expect(nh.first?.text == "嗯")
        #expect(nh.contains { $0.text == "唔" })
        #expect(!nh.contains { $0.text == "俉" || $0.text == "爾" })
        #expect(nh.contains { $0.text == "儂好" })
        #expect(engine.candidates(for: "mhma", limit: 3).first?.text == "姆媽")
        #expect(engine.syllabifier.segment(Array("nonhsu")).tokens.map(\.text) == ["non", "h", "su"])

        // 2c. 貴的白讀 ciu 是口語常用讀音，應排首位
        #expect(engine.candidates(for: "ciu", limit: 3).first?.text == "貴")

        // 3. chian khau d 應出三字預測，而非首選單字「強」
        #expect(engine.preeditDisplay(for: "chiankhaud") == "chian khau d")
        let chianCands = engine.candidates(for: "chiankhaud", limit: 10)
        #expect(chianCands.first?.text.count == 3)
        #expect(chianCands.first?.matchedInput == "chiankhaud")

        // 4. ya su c 僅打了三個音節（未打 toq），絕不應過度預測出四字「耶穌基督」
        #expect(engine.preeditDisplay(for: "yasuc") == "ya su c")
        let yasuCands = engine.candidates(for: "yasuc", limit: 15)
        #expect(!yasuCands.contains { $0.text == "耶穌基督" })
        #expect(yasuCands.first?.text.count == 3)
    }

    @MainActor
    @Test func userMemoryLearnsSelectedWords() throws {
        engine.clearMemory()
        var baseOpts = EngineOptions()
        baseOpts.scheme = .wugniu
        engine.options = baseOpts

        let before = engine.candidates(for: "veq", limit: 30)
        #expect(before.first?.text == "弗")

        // 1. 詞庫內已有的詞與虛詞簇（如「勿」「儂好」）：選中後不寫入 unigrams，亦絕不篡改詞庫固有詞頻或正字法預設
        let veqCandidate = try #require(before.first(where: { $0.text == "勿" }))
        engine.recordSelection(input: "veq", candidate: veqCandidate)
        let after = engine.candidates(for: "veq", limit: 30)
        #expect(after.first?.text == "弗")
        let store = engine.memory
        #expect(store.allLearnedEntries().isEmpty)
        #expect(store.stats().wordCount == 0)

        // 1b. 含語法虛詞簇片段的組合（如「勿+曉得」「儂+箇𡍲」「搿個+人」「早浪+好」）不記作靜態自組詞，切換正字法立即生效
        engine.recordSelection(
            input: "nongeqtaq",
            candidate: Candidate(text: "儂箇𡍲", traditionalText: "儂箇𡍲", reading: "non geq taq", matchedInput: "nongeqtaq")
        )
        engine.recordSelection(
            input: "veqshiauteq",
            candidate: Candidate(text: "勿曉得", traditionalText: "勿曉得", reading: "veq shiau teq", matchedInput: "veqshiauteq")
        )
        #expect(store.stats().wordCount == 0)
        #expect(engine.candidates(for: "veqshiauteq", limit: 5).first?.text == "弗曉得")

        // 2. 詞庫外 2–5 字純實詞組合（如分段選「白相」+「地鐵」→「白相地鐵」）：組 1 趟就記牢，且跨方案（學堂／協會／錢拼）與長句 Viterbi 皆可召回
        let output = BufferTextOutput()
        let session = InputSession(engine: engine, output: output)
        for ch in "baqshiandithiq" { session.type(String(ch)) }
        let seg1 = try #require(session.candidates.first(where: { $0.text == "白相" }))
        session.select(seg1)
        let seg2 = try #require(session.candidates.first(where: { $0.text == "地鐵" }))
        session.select(seg2)
        #expect(output.text == "白相地鐵")
        #expect(store.allLearnedEntries().map(\.text) == ["白相地鐵"])
        #expect(store.stats().wordCount == 1)
        // 底層存規範吳語學堂音節（baq sian di thiq），切換協會式與錢拼皆可精準召回並顯示對應方案讀音
        #expect(store.allLearnedEntries().first?.reading == "baq sian di thiq")
        #expect(engine.candidates(for: "baqshiandithiq", limit: 5).first?.text == "白相地鐵")
        #expect(engine.candidates(for: "aqlaachibaqshiandithiq", limit: 5).contains { $0.text.contains("白相地鐵") } || engine.candidates(for: "aqlachibaqshiandithiq", limit: 5).first?.text == "阿拉去白相地鐵")

        var yahweOpts = baseOpts
        yahweOpts.scheme = .yahwe
        engine.options = yahweOpts
        let yahweHit = try #require(engine.candidates(for: "bahshiandithih", limit: 5).first)
        #expect(yahweHit.text == "白相地鐵")
        #expect(yahweHit.reading == "bah shian di thih")

        var qianOpts = baseOpts
        qianOpts.scheme = .qianNairong
        engine.options = qianOpts
        let qianHit = try #require(engine.candidates(for: "bhakxiandhitik", limit: 5).first)
        #expect(qianHit.text == "白相地鐵")
        #expect(qianHit.reading == "bhak xian dhi tik")
        engine.options = baseOpts

        // 2b. 選錯立即按退格反悔（Backspace Undo）：剛組完「生煎」+「茶館」立即按退格，自動撤銷剛記牢的自組詞
        output.text = ""
        for ch in "sancizokuoe" { session.type(String(ch)) }
        let sj = try #require(session.candidates.first(where: { $0.text == "生煎" }))
        session.select(sj)
        let dk = try #require(session.candidates.first(where: { $0.text == "茶館" }))
        session.select(dk)
        #expect(store.allLearnedEntries().contains { $0.text == "生煎茶館" })
        session.deleteBackward() // 立即退格反悔
        #expect(!store.allLearnedEntries().contains { $0.text == "生煎茶館" })
        #expect(store.allLearnedEntries().map(\.text) == ["白相地鐵"])

        // 2c. 超過 5 字的長短語（>= 6 字）或字數與音節數不符的輸入不得寫入自組詞
        engine.recordSelection(
            input: "baqshianzaonhedithiq",
            candidate: Candidate(text: "白相上海地鐵", traditionalText: "白相上海地鐵", reading: "baq shian zaon he di thiq", matchedInput: "baqshianzaonhedithiq")
        )
        engine.recordSelection(input: "hal", candidate: Candidate(text: "哈扗許", traditionalText: "哈扗許", reading: "", matchedInput: "hal"))
        #expect(!store.allLearnedEntries().contains { $0.text == "白相上海地鐵" })
        #expect(!engine.candidates(for: "hal", limit: 10).contains { $0.text == "哈扗許" })

        // 2d. 方案 A（Bigram 僅供上屏後聯想預測列，且過濾虛詞簇目標）：實詞搭配進入 predictions(after:)，虛詞目標不進入記憶
        engine.recordSelection(
            input: "sanci",
            candidate: Candidate(text: "生煎", traditionalText: "生煎", reading: "san ci", matchedInput: "sanci")
        )
        engine.recordSelection(
            input: "shiaulon",
            candidate: Candidate(text: "小籠", traditionalText: "小籠", reading: "shiau lon", matchedInput: "shiaulon")
        )
        engine.recordSelection(
            input: "veq",
            candidate: Candidate(text: "勿", traditionalText: "勿", reading: "veq", matchedInput: "veq")
        )
        #expect(engine.predictions(after: "生煎", limit: 10).contains { $0.text == "小籠" })
        #expect(!store.topBigrams(after: "小籠").contains("勿"))

        // 2e. 驗證舊版（Build <= 22）升級上來的用戶記憶與舊版備份導入：
        //     自動剔除舊版誤標為 isUserCoined == true 的虛詞短語（勿曉得、儂箇𡍲、搿個人、早浪好）與詞庫既有詞（儂好）、
        //     剔除舊版 bigrams 裏的虛詞簇與 Emoji（儂、勒海、😂），並將真正自組詞（即使舊版存為協會式／合流團音如 bah shian di thih）
        //     無損還原為底層吳語學堂規範讀音（baq sian di thiq）且完整保留歷史使用次數 count！
        let upgradeSuite = "com.navi.tests.upgrade.mem.\(UUID().uuidString)"
        let upgradeDefaults = try #require(UserDefaults(suiteName: upgradeSuite))
        let upgradeDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("navi-upgrade-mem-\(UUID().uuidString)", isDirectory: true)
        defer {
            upgradeDefaults.removePersistentDomain(forName: upgradeSuite)
            try? FileManager.default.removeItem(at: upgradeDir)
        }
        let legacyBuild22JSON = """
        {
          "revision": 42,
          "unigrams": {
            "veq": [
              { "text": "勿", "reading": "veq", "count": 15, "lastUsed": 30, "isUserCoined": false }
            ],
            "nonhau": [
              { "text": "儂好", "reading": "non hau", "count": 6, "lastUsed": 35, "isUserCoined": true }
            ],
            "veqshiauteq": [
              { "text": "勿曉得", "reading": "veq shiau teq", "count": 8, "lastUsed": 38, "isUserCoined": true }
            ],
            "nongeqtaq": [
              { "text": "儂箇𡍲", "reading": "non geq taq", "count": 4, "lastUsed": 39, "isUserCoined": true }
            ],
            "geqgheqgnin": [
              { "text": "搿個人", "reading": "geq gheq gnin", "count": 3, "lastUsed": 40, "isUserCoined": true }
            ],
            "tsaulaonhau": [
              { "text": "早浪好", "reading": "tsau laon hau", "count": 2, "lastUsed": 41, "isUserCoined": true }
            ],
            "bahshiandithih": [
              { "text": "白相地鐵", "reading": "bah shian di thih", "count": 5, "lastUsed": 42, "isUserCoined": true }
            ]
          },
          "bigrams": {
            "謝謝": { "儂": 12 },
            "我": { "勒海": 7, "😂": 3 },
            "生煎": { "小籠": 4, "勿": 5 }
          }
        }
        """
        upgradeDefaults.set(Data(legacyBuild22JSON.utf8), forKey: UserMemoryStore.storageKey)
        let upgradedStore = UserMemoryStore(defaults: upgradeDefaults, storageDirectoryURL: upgradeDir)
        #expect(upgradedStore.needsLexiconMigration)
        #expect(upgradeDefaults.data(forKey: UserMemoryStore.storageKey) == nil)
        #expect(upgradedStore.hasPersistedFile)

        let dbURL = try #require(NaviLexiconData.databaseURL)
        let upgradedEngine = try NaviLexiconEngine(databaseURL: dbURL, options: baseOpts, memory: upgradedStore)
        let migratedStats = upgradedEngine.migrateUpgradedMemoryIfNeeded()
        #expect(!upgradedStore.needsLexiconMigration)
        #expect(migratedStats.wordCount == 1)
        #expect(migratedStats.bigramCount == 1)
        #expect(upgradedStore.allLearnedEntries().map(\.text) == ["白相地鐵"])
        #expect(upgradedStore.allLearnedEntries().first?.count == 5)
        // 協會式團音 bah shian di thih 已逐字還原為底層尖音 baq sian di thiq，開啟分尖團亦能打出！
        #expect(upgradedStore.allLearnedEntries().first?.reading == "baq sian di thiq")
        var sharpOpts = baseOpts
        sharpOpts.distinguishesTsiedoe = true
        upgradedEngine.options = sharpOpts
        #expect(upgradedEngine.candidates(for: "baqsiandithiq", limit: 5).first?.text == "白相地鐵")
        #expect(upgradedStore.topBigrams(after: "謝謝").isEmpty)
        #expect(upgradedStore.topBigrams(after: "我").isEmpty)
        #expect(upgradedStore.topBigrams(after: "生煎") == ["小籠"])

        let zeqheu = engine.candidates(for: "zeqheu", limit: 12)
        #expect(zeqheu.first?.text == "日鱟")

        engine.clearMemory()
    }

    @Test func accentMergersAndYahweInput() {
        var o = EngineOptions()
        o.accent = .newStyle
        engine.options = o

        // 新派／中派預設「衣煙弗分」開啟：打 thi 可出「天」（thie），打 thie 不應出「天」（-ie 已併入 -i）
        #expect(engine.candidates(for: "thi", limit: 24).contains { $0.text == "天" })
        #expect(!engine.candidates(for: "thie", limit: 24).contains { $0.text == "天" })
        // 基礎詞「今天」可直接完整打出（cinthi）
        let jintianLookup = engine.lookup("cinthi", limit: 10)
        #expect(jintianLookup.candidates.first?.text == "今天")

        // 新派預設「-iuh -ioh 弗分」、「zhi- ji- 弗分」與「弗分宛安」開啟：打 gniuq 可出「肉」（gnioq），打 ji 可出「齊」（zhi），打 oe 可出「碗」（uoe），打 koe 可出「官」（kuoe）
        #expect(engine.candidates(for: "gniuq", limit: 24).contains { $0.text == "肉" })
        #expect(engine.candidates(for: "ji", limit: 24).contains { $0.text == "齊" })
        #expect(engine.candidates(for: "oe", limit: 24).contains { $0.text == "碗" })
        #expect(engine.candidates(for: "koe", limit: 24).contains { $0.text == "官" })

        // 「國骨弗分」（-ueq 搭 -oq 合併）預設關閉：未開啟時 koq 不出「骨」（kueq），kueq 不出「谷」（koq）；開啟後互能打出
        #expect(o.accent.mergesUeqOq == false)
        #expect(!engine.candidates(for: "koq", limit: 24).contains { $0.text == "骨" })
        #expect(!engine.candidates(for: "kueq", limit: 24).contains { $0.text == "谷" })
        o.accent.mergesUeqOq = true
        #expect(o.accent.preset == .newStyle)
        engine.options = o
        #expect(engine.candidates(for: "koq", limit: 24).contains { $0.text == "骨" })
        #expect(engine.candidates(for: "kueq", limit: 24).contains { $0.text == "谷" })
        o.accent.mergesUeqOq = false
        engine.options = o

        // 切換為中派口音：關閉「-iuh -ioh 弗分」、「zhi- ji- 弗分」與「弗分宛安」，保留「衣煙弗分」「八百弗分」「打黨弗分」
        o.accent = .middleStyle
        engine.options = o
        #expect(!engine.candidates(for: "gniuq", limit: 24).contains { $0.text == "肉" })
        #expect(!engine.candidates(for: "ji", limit: 24).contains { $0.text == "齊" })
        #expect(!engine.candidates(for: "oe", limit: 24).contains { $0.text == "碗" })
        #expect(!engine.candidates(for: "koe", limit: 24).contains { $0.text == "官" })
        #expect(engine.candidates(for: "uoe", limit: 24).contains { $0.text == "碗" })
        #expect(engine.candidates(for: "kuoe", limit: 24).contains { $0.text == "官" })
        #expect(engine.candidates(for: "zhi", limit: 24).contains { $0.text == "齊" })
        #expect(engine.candidates(for: "thi", limit: 24).contains { $0.text == "天" })

        // 單獨關閉「衣煙弗分」：打 thi 不再出「天」（thie）
        o.accent.mergesIeI = false
        engine.options = o
        #expect(!engine.candidates(for: "thi", limit: 24).contains { $0.text == "天" })
        #expect(engine.candidates(for: "thie", limit: 24).contains { $0.text == "天" })

        // 嚴格區分拼音方案：在吳語學堂方案下，入聲必須用 -q（gnioq / paq），不可混用協會式 -h（nyoh / pah）或錢拼 -k
        #expect(engine.candidates(for: "gnin", limit: 10).contains { $0.text == "人" })
        #expect(engine.candidates(for: "gnioq", limit: 10).contains { $0.text == "肉" })
        #expect(!engine.candidates(for: "nyoh", limit: 10).contains { $0.text == "肉" })
        #expect(!engine.candidates(for: "pah", limit: 10).contains { $0.text == "百" })
    }

    @Test func strictSchemeSeparationWugniuYahweQian() {
        // 1. 吳語學堂（.wugniu）：嚴格 -q，不接受 -h / -k
        var o = EngineOptions()
        o.scheme = .wugniu
        engine.options = o
        #expect(engine.candidates(for: "paq", limit: 10).contains { $0.text == "百" })
        #expect(engine.candidates(for: "nongeqgheq", limit: 10).first?.text == "儂箇個")
        #expect(!engine.candidates(for: "pah", limit: 10).contains { $0.text == "百" })
        #expect(!engine.candidates(for: "bak", limit: 10).contains { $0.text == "百" })
        #expect(!engine.candidates(for: "nyoh", limit: 10).contains { $0.text == "肉" })
        #expect(!engine.candidates(for: "niok", limit: 10).contains { $0.text == "肉" })

        // 2. 吳語協會式（.yahwe）：嚴格 -h、ny-/nyi-、r，不接受 -q / -k
        o.scheme = .yahwe
        engine.options = o
        #expect(engine.candidates(for: "pah", limit: 10).contains { $0.text == "百" })
        #expect(engine.candidates(for: "nyin", limit: 10).contains { $0.text == "人" })
        #expect(engine.candidates(for: "nyoh", limit: 10).contains { $0.text == "肉" })
        #expect(engine.candidates(for: "nongehgheh", limit: 10).first?.text == "儂箇個")
        #expect(!engine.candidates(for: "paq", limit: 10).contains { $0.text == "百" })
        #expect(!engine.candidates(for: "gnioq", limit: 10).contains { $0.text == "肉" })
        #expect(!engine.candidates(for: "bak", limit: 10).contains { $0.text == "百" })
        #expect(!engine.candidates(for: "nongeqgheq", limit: 10).contains { $0.text == "儂箇個" })

        // 3. 錢乃榮方案／錢拼（.qianNairong）：嚴格 -k 及錢拼聲韻對應，不接受 -q / -h
        o.scheme = .qianNairong
        engine.options = o
        #expect(engine.candidates(for: "nonghao", limit: 10).first?.text == "儂好")
        #expect(engine.candidates(for: "shanghe", limit: 10).first?.text == "上海")
        #expect(engine.candidates(for: "bhakxian", limit: 10).first?.text == "白相")
        #expect(engine.candidates(for: "bak", limit: 10).contains { $0.text == "百" })
        #expect(engine.candidates(for: "niok", limit: 10).contains { $0.text == "肉" })
        #expect(engine.candidates(for: "nyuik", limit: 10).contains { $0.text == "肉" })
        #expect(engine.candidates(for: "nyuk", limit: 10).contains { $0.text == "肉" })
        #expect(engine.candidates(for: "nongghekhhek", limit: 10).first?.text == "儂箇個")
        #expect(!engine.candidates(for: "paq", limit: 10).contains { $0.text == "百" })
        #expect(!engine.candidates(for: "pah", limit: 10).contains { $0.text == "百" })
        #expect(!engine.candidates(for: "gnioq", limit: 10).contains { $0.text == "肉" })
        #expect(!engine.candidates(for: "nyoh", limit: 10).contains { $0.text == "肉" })
        // 錢拼未開分尖團時，shi-（尖音 zi-）不可打出候選，開啟分尖團後所有 zi- 可用 shi- 打出
        #expect(engine.candidates(for: "xhia", limit: 10).contains { $0.text == "謝" })
        #expect(!engine.candidates(for: "shia", limit: 10).contains { $0.text == "謝" })
        o.distinguishesTsiedoe = true
        engine.options = o
        #expect(engine.candidates(for: "shi", limit: 20).contains { $0.text == "字" || $0.text == "齊" })
        #expect(engine.candidates(for: "shia", limit: 10).contains { $0.text == "謝" })
        #expect(engine.candidates(for: "shin", limit: 10).contains { $0.text == "尋" })
        #expect(engine.candidates(for: "shik", limit: 10).contains { $0.text == "集" })
        #expect(engine.candidates(for: "shik", limit: 25).contains { $0.text == "席" })
    }

    @Test func lexiconSearchRespectsTsiedoeAndExpandedGlosses() {
        var o = EngineOptions()
        o.distinguishesTsiedoe = true
        o.scheme = .wugniu
        engine.options = o

        // 1. 開啟分尖團時，「白相」顯示底層尖音 baq sian，且帶有普通話釋義
        let sharpRes = engine.searchLexicon("白相", limit: 20)
        let baqSian = sharpRes.first { $0.text == "白相" }
        #expect(baqSian?.reading == "baq sian")
        #expect(baqSian?.comment?.contains("玩") == true)

        // 2. 關閉分尖團時，「白相」顯示合併團音 baq shian
        o.distinguishesTsiedoe = false
        engine.options = o
        let mergedRes = engine.searchLexicon("白相", limit: 20)
        #expect(mergedRes.first { $0.text == "白相" }?.reading == "baq shian")

        // 3. 支援按普通話釋義反查上海話詞條（如「聊天」-> 搿山河／軋山河／嘎山胡，「生氣」-> 光火）
        let chatRes = engine.searchLexicon("聊天", limit: 20)
        #expect(chatRes.contains { $0.text == "搿山河" || $0.text == "嘎山胡" })
        let angryRes = engine.searchLexicon("生氣", limit: 20)
        #expect(angryRes.contains { $0.text == "光火" })

        // 4. 「現在」與 kasan.noadiah.com 一致，僅有單一讀音（無 yie le 錯誤讀音），且嚴格依用戶偏好顯示
        var pref = EngineOptions()
        pref.scheme = .wugniu
        pref.accent.mergesIeI = true
        engine.options = pref
        let xianzaiMerged = engine.searchLexicon("現在", limit: 10).filter { $0.text == "現在" }
        #expect(xianzaiMerged.map(\.reading) == ["yi ze"])

        pref.accent.mergesIeI = false
        engine.options = pref
        let xianzaiUnmerged = engine.searchLexicon("現在", limit: 10).filter { $0.text == "現在" }
        #expect(xianzaiUnmerged.map(\.reading) == ["yie ze"])

        pref.scheme = .qianNairong
        engine.options = pref
        let xianzaiQian = engine.searchLexicon("現在", limit: 10).filter { $0.text == "現在" }
        #expect(xianzaiQian.map(\.reading) == ["yhi she"])

        // 5. 拼音搜尋（如 "non"）同時返回單字「儂」與詞語「儂好」；普通話拼音檢索（如 "xihuan"）返回「喜歡」
        pref.scheme = .wugniu
        engine.options = pref
        let nonResults = engine.searchLexicon("non", limit: 20)
        #expect(nonResults.contains { $0.text == "儂" })
        #expect(nonResults.contains { $0.text == "儂好" })
        let xihuanResults = engine.searchLexicon("xihuan", limit: 20)
        #expect(xihuanResults.contains { $0.text == "喜歡" })

        // 6. 錢拼（.qianNairong）分尖團詞典讀音與檢索：開啟分尖團時濁尖音顯示並可檢索為 shi- / shyu-，關閉時為 xhi- / xhu-
        pref.scheme = .qianNairong
        pref.distinguishesTsiedoe = true
        engine.options = pref
        #expect(engine.searchLexicon("謝", limit: 10).first { $0.text == "謝" }?.reading == "shia")
        #expect(engine.searchLexicon("謝謝", limit: 10).first { $0.text == "謝謝" }?.reading == "shia shia")
        #expect(engine.searchLexicon("聚", limit: 10).first { $0.text == "聚" }?.reading == "shyu")
        #expect(engine.searchLexicon("集", limit: 10).first { $0.text == "集" }?.reading == "shik")
        let shiaSearch = engine.searchLexicon("shia", limit: 20)
        #expect(shiaSearch.contains { $0.text == "謝" && $0.reading == "shia" })
        #expect(shiaSearch.contains { $0.text == "謝謝" && $0.reading == "shia shia" })

        pref.distinguishesTsiedoe = false
        engine.options = pref
        #expect(engine.searchLexicon("謝", limit: 10).first { $0.text == "謝" }?.reading == "xhia")
        #expect(engine.searchLexicon("謝謝", limit: 10).first { $0.text == "謝謝" }?.reading == "xhia xhia")
        #expect(engine.searchLexicon("聚", limit: 10).first { $0.text == "聚" }?.reading == "xhu")
        #expect(engine.searchLexicon("集", limit: 10).first { $0.text == "集" }?.reading == "xhik")
    }

    @Test func voicedZiDisplayAcrossSchemes() {
        // 詞庫存尖音寫法 zi-；照 si-／shi- 慣例，不分尖團時顯示團音寫法 zhi-，分尖團時顯示 zi-；錢拼對應 xhi-／shi-
        #expect(Wugniu.displayReading("zia zia", distinguishesTsiedoe: false, scheme: .wugniu) == "zhia zhia")
        #expect(Wugniu.displayReading("zia zia", distinguishesTsiedoe: true, scheme: .wugniu) == "zia zia")
        #expect(Wugniu.displayReading("ziaq", distinguishesTsiedoe: false, scheme: .yahwe) == "zhiah")
        #expect(Wugniu.displayReading("ziaq", distinguishesTsiedoe: true, scheme: .yahwe) == "ziah")
        #expect(Wugniu.displayReading("zia", distinguishesTsiedoe: true, scheme: .qianNairong) == "shia")
        #expect(Wugniu.displayReading("zia", distinguishesTsiedoe: false, scheme: .qianNairong) == "xhia")
        // 舊寫法 zhi- 仍正規化為 zi-（索引鍵）
        #expect(Wugniu.indexSyllable("zhia") == "zia")
    }

    @Test func voicedZiProducesXiexie() {
        var o = EngineOptions()
        o.scheme = .wugniu
        o.distinguishesTsiedoe = false
        engine.options = o

        // 1. 不分尖團、未開擦音簡打：聲母簡拼要打 zhzh（或 zh'zh）才出「謝謝 zhia zhia」，z 不代表 zh
        #expect(engine.candidates(for: "zhzh", limit: 10).first?.text == "謝謝")
        #expect(engine.candidates(for: "zh'zh", limit: 10).first?.text == "謝謝")
        #expect(!engine.candidates(for: "zz", limit: 10).contains { $0.text == "謝謝" })
        // 開了擦音簡打：zh 改打 z，zz 出「謝謝」
        o.affricateShorthand = true
        engine.options = o
        #expect(engine.candidates(for: "zz", limit: 10).first?.text == "謝謝")
        o.affricateShorthand = false
        engine.options = o

        // 2. 不分尖團：只接受團音寫法 zhia zhia，尖音寫法 ziazia 與 sia 一樣不接受
        #expect(engine.candidates(for: "zhiazhia", limit: 10).first?.text == "謝謝")
        #expect(engine.candidates(for: "zhiazhia", limit: 10).first?.reading == "zhia zhia")
        #expect(engine.candidates(for: "ziazia", limit: 10).first?.text != "謝謝")

        // 3. 分尖團：只接受 ziazia
        o.distinguishesTsiedoe = true
        engine.options = o
        #expect(engine.candidates(for: "zz", limit: 10).first?.text == "謝謝")
        #expect(engine.candidates(for: "ziazia", limit: 10).first?.text == "謝謝")
        #expect(engine.candidates(for: "ziazia", limit: 10).first?.reading == "zia zia")
        #expect(engine.candidates(for: "zhiazhia", limit: 10).first?.text != "謝謝")
        o.distinguishesTsiedoe = false
        engine.options = o

        // 3. 驗證「弗客氣」讀音已修正為 veq khaq chi（溪母團音 chi，非錯誤尖音 tshi）
        let vkc = engine.searchLexicon("弗客氣", limit: 5).first { $0.text == "弗客氣" }
        #expect(vkc?.reading == "veq khaq chi")
    }

    @MainActor
    @Test func postCommitNextWordPredictions() {
        engine.clearMemory()
        var o = EngineOptions()
        o.scheme = .wugniu
        engine.options = o

        let output = BufferTextOutput()
        let session = InputSession(engine: engine, output: output)
        for c in "zhzh" { session.type(String(c)) }
        session.space() // 上屏「謝謝」
        #expect(output.text == "謝謝")
        #expect(!session.isComposing)
        // 上屏後候選列透過詞庫前綴續寫推薦後續搭配詞（如「謝謝儂」→「儂」）
        #expect(session.candidates.contains { $0.text == "儂" })

        // 無後續輸入時點擊候選詞（如「儂」），直接上屏並自動推進下一輪聯想（如「儂好」→「好」）
        if let nonPred = session.candidates.first(where: { $0.text == "儂" }) {
            session.select(nonPred)
        }
        #expect(output.text == "謝謝儂")
        #expect(!session.isComposing)
        #expect(session.candidates.contains { $0.text == "好" })

        // 詞庫複合詞前綴續寫（如上屏「上海」後，自動推薦「閒話」「人」等）
        let shPreds = engine.predictions(after: "上海", limit: 15)
        #expect(shPreds.contains { $0.text == "閒話" || $0.text == "人" })
        engine.clearMemory()
    }

    @Test func nauProducesNaAndCiqProducesGei() {
        let nauCands = engine.candidates(for: "nau", limit: 10)
        #expect(nauCands.contains { $0.text == "拿" })

        let ciqRes = engine.lookup("ciq", limit: 10)
        #expect(ciqRes.candidates.contains { $0.text == "給" })
    }

    @Test func laonLocativeAndPostInputPredictionsFollowOrthographyPreferences() {
        var opts = EngineOptions()
        // 默認 {laon}（上面） = 丄
        opts.preferredVariants = [
            "{laon}（上面）": "丄",
            "{non}": "𡢿",
            "{leq he}": "勒海",
            "{veq}": "勿",
            "{gheq}（量詞）": "个",
            "{taeq}": "搭",
        ]
        engine.options = opts

        #expect(engine.candidates(for: "laonshian", limit: 5).first?.text == "丄向")
        #expect(engine.candidates(for: "tsaulaon", limit: 5).first?.text == "早丄")
        #expect(engine.candidates(for: "tsaulaonshian", limit: 5).first?.text == "早丄向")
        #expect(engine.candidates(for: "deulaon", limit: 5).first?.text == "頭丄")

        // 輸入結束後的詞庫續寫也根據用戶 prefer 的正字法連動
        let afterZz = engine.predictions(after: "謝謝", limit: 10).map(\.text)
        #expect(afterZz.contains("𡢿"))

        let afterTsau = engine.predictions(after: "早", limit: 10).map(\.text)
        #expect(afterTsau.contains("丄") || afterTsau.contains("丄向"))

        let afterLaon = engine.predictions(after: "丄", limit: 10).map(\.text)
        #expect(afterLaon.contains("向"))

        // 切換 {laon}（上面） = 浪
        opts.preferredVariants["{laon}（上面）"] = "浪"
        engine.options = opts
        #expect(engine.candidates(for: "laonshian", limit: 5).first?.text == "浪向")
        #expect(engine.candidates(for: "tsaulaon", limit: 5).first?.text == "早浪")
        #expect(engine.candidates(for: "tsaulaonshian", limit: 5).first?.text == "早浪向")
        let afterTsauLang = engine.predictions(after: "早", limit: 10).map(\.text)
        #expect(afterTsauLang.contains("浪") || afterTsauLang.contains("浪向"))

        // 切換 {laon}（上面） = 埌 與 {leq laon} = 垃埌
        opts.preferredVariants["{laon}（上面）"] = "埌"
        opts.preferredVariants["{leq laon}"] = "垃埌"
        engine.options = opts
        #expect(engine.candidates(for: "leqlaon", limit: 10).first?.text == "垃埌")
        #expect(engine.candidates(for: "laonshian", limit: 5).first?.text == "埌向")
        #expect(engine.candidates(for: "tsaulaon", limit: 5).first?.text == "早埌")
        #expect(engine.candidates(for: "tsaulaonshian", limit: 5).first?.text == "早埌向")
        #expect(engine.predictions(after: "埌", limit: 10).contains { $0.text == "向" })

        // 舊存檔 {laon}（上面） = 上：回退「丄」
        opts.preferredVariants["{laon}（上面）"] = "上"
        engine.options = opts
        #expect(engine.candidates(for: "laonshian", limit: 5).first?.text == "丄向")
        #expect(engine.candidates(for: "tsaulaon", limit: 5).first?.text == "早丄")
    }

    @Test func iaReadingProperNounsLiteraryAndDualWeightReadings() {
        var o = EngineOptions()
        o.scheme = .wugniu
        engine.options = o
        engine.clearMemory()

        // 1. 「亞」最高權重讀音為 ia，且相關詞條皆以 ia 為主讀音
        let yaEntries = engine.searchLexicon("亞")
        #expect(yaEntries.first?.text == "亞")
        #expect(yaEntries.first?.reading == "ia")
        #expect(engine.candidates(for: "ia", limit: 15).map(\.text).contains("亞"))
        #expect(engine.candidates(for: "iatseu", limit: 5).first?.text == "亞洲")
        #expect(engine.candidates(for: "tonnoeia", limit: 5).first?.text == "東南亞")

        // 2. 國名等專有名詞優先文讀（如「澳大利亞」首選 au da li ia，同時兼容白讀 au du li ia）
        let ausEntries = engine.searchLexicon("澳大利亞")
        #expect(ausEntries.first?.text == "澳大利亞")
        #expect(ausEntries.first?.reading == "au da li ia")
        #expect(engine.candidates(for: "audaliia", limit: 5).first?.text == "澳大利亞")
        #expect(engine.candidates(for: "auduliia", limit: 5).first?.text == "澳大利亞")
        #expect(engine.candidates(for: "vituliia", limit: 5).first?.text == "維多利亞")
        #expect(engine.candidates(for: "ialiqseda", limit: 5).first?.text == "亞歷山大")
        #expect(engine.candidates(for: "kanada", limit: 5).first?.text == "加拿大")

        // 3. 單字具有多個 100 權重讀音時（如「檻」khe / le），合成詞兩個讀音皆接受
        let menkhe = engine.candidates(for: "menkhe", limit: 5).map(\.text)
        let menle = engine.candidates(for: "menle", limit: 5).map(\.text)
        #expect(menkhe.contains("門檻"))
        #expect(menle.contains("門檻"))
        #expect(engine.candidates(for: "menkhecin", limit: 5).first?.text == "門檻精")
        #expect(engine.candidates(for: "menlecin", limit: 5).first?.text == "門檻精")
        o.distinguishesTsiedoe = true
        engine.options = o
        #expect(engine.candidates(for: "menkhetsin", limit: 5).first?.text == "門檻精")
        #expect(engine.candidates(for: "menletsin", limit: 5).first?.text == "門檻精")

        // 4. 單字源頭權重校準：補回被 dic.yaml 遺落的 1/7 調 100% 主讀音（如「湯」thaon -> 湯糰 thaon doe），並依據複合詞實證頻次校準主次讀音
        let thaonEntries = engine.searchLexicon("湯").filter { $0.text == "湯" }
        #expect(thaonEntries.first?.reading == "thaon")
        #expect(engine.candidates(for: "thaondoe", limit: 5).first?.text == "湯糰")
        let kaonEntries = engine.searchLexicon("講").filter { $0.text == "講" }
        #expect(kaonEntries.first?.reading == "kaon")
        let gninEntries = engine.searchLexicon("人").filter { $0.text == "人" }
        #expect(gninEntries.first?.reading == "gnin")
    }

    @Test func wuInputCoversMandarinSentencesAndColloquialWords() {
        var o = EngineOptions()
        o.scheme = .wugniu
        engine.options = o

        #expect(engine.lookup("niletsuzeqmeq", limit: 10).candidates.first?.text == "你在做什麼")
        #expect(engine.lookup("nizetsuzeqmeq", limit: 10).candidates.first?.text == "你在做什麼")
        #expect(engine.lookup("zeqmeq", limit: 10).candidates.first?.text == "什麼")
        #expect(engine.lookup("wezeqmeq", limit: 10).candidates.first?.text == "爲什麼")
        #expect(engine.lookup("ngumen", limit: 10).candidates.first?.text == "我們")
        #expect(engine.lookup("nimen", limit: 10).candidates.first?.text == "你們")
        #expect(engine.lookup("thamen", limit: 10).candidates.contains { $0.text == "他們" })
        #expect(engine.lookup("meqyeu", limit: 10).candidates.first?.text == "沒有")
        #expect(engine.lookup("mmeq", limit: 10).candidates.first?.text == "嘸沒")
        #expect(engine.lookup("leqhe", limit: 10).candidates.first?.text == "扗許")
        #expect(engine.lookup("peqhau", limit: 10).candidates.first?.text == "不好")
        #expect(engine.lookup("peqzy", limit: 10).candidates.first?.text == "不是")
        #expect(engine.lookup("peqku", limit: 10).candidates.first?.text == "不過")

        #expect(engine.candidates(for: "tshaqna", limit: 10).first?.text == "冊那")
        #expect(engine.candidates(for: "lauloe", limit: 10).first?.text == "老卵")
        #expect(engine.candidates(for: "laeqseu", limit: 10).first?.text == "辣手")
        #expect(engine.candidates(for: "tsaeqdeyin", limit: 10).first?.text == "紮臺型")
        #expect(engine.candidates(for: "thede", limit: 10).first?.text == "坍臺")
    }

    @Test func judaismDomainPackTermsSearchable() {
        var o = EngineOptions()
        o.scheme = .wugniu
        o.enabledDomains = Set(LexiconDomain.allCases)
        engine.options = o

        for term in [
            "猶太教", "希伯來聖經", "塔納赫", "妥拉", "摩西五經", "塔木德", "密西拿", "哈拉卡",
            "卡巴拉", "死海古卷", "大衛之星", "七枝燭台", "九枝燭台", "光明節", "修殿節",
            "逾越節", "贖罪日", "猶太新年", "吹角節", "住棚節", "普珥節", "安息日",
            "猶太會堂", "摩西會堂", "拉比", "大拉比", "哭牆", "西牆", "約櫃", "至聖所",
            "應許之地", "潔食", "科舍", "基帕", "羊角號", "示瑪", "哈西德派", "阿什肯納茲",
            "塞法迪", "一賜樂業教", "挑筋教",
        ] {
            let entries = engine.searchLexicon(term).filter { $0.text == term }
            #expect(!entries.isEmpty, "Missing Judaism term in lexicon: \(term)")
        }
    }
}


struct FunctionWordGroupTests {
    @Test func distinctExpressionsAreSeparateGroups() throws {
        let url = try #require(NaviLexiconData.databaseURL)
        let groups = FunctionWordGroup.load(databaseURL: url)
        let ids = groups.map(\.id)
        let loc = groups.filter { $0.category == "在（處所／進行）" }
        #expect(loc.map(\.id) == ["{leq/laq}", "{leq he}", "{leq ke}", "{leq laq}", "{leq laon}"])
        #expect(loc.first(where: { $0.id == "{leq/laq}" })?.variants == ["在", "扗", "勒", "垃", "辣"])
        #expect(loc.first(where: { $0.id == "{leq laq}" })?.variants == ["垃拉", "勒拉", "在扗", "辣辣"])
        #expect(loc.first(where: { $0.id == "{leq laon}" })?.variants == ["扗丄", "勒浪", "拉浪", "來浪", "辣浪", "垃埌"])
        #expect(loc.first(where: { $0.id == "{leq he}" })?.variants.prefix(3) == ["扗許", "勒海", "垃壗"])

        let pos = groups.filter { $0.category == "位置" }
        #expect(pos.map(\.id) == ["{taeq}", "{laon}（上面）"])
        #expect(pos.first(where: { $0.id == "{laon}（上面）" })?.variants == ["丄", "浪", "埌"])

        // 不重複列出複合虛詞，僅保留單一詞素：{geq}、{e}、{taeq}、{laon}（上面）、{gheq}（量詞）、{gheq}（所屬）
        #expect(ids.contains("{geq}"))
        #expect(ids.contains("{e}"))
        #expect(ids.contains("{gha li}"))
        #expect(groups.first(where: { $0.id == "{gha li}" })?.variants == ["何裏", "阿里", "嚡裏"])
        #expect(ids.contains("{taeq}"))
        #expect(ids.contains("{laon}（上面）"))
        #expect(ids.contains("{gheq}（量詞）"))
        #expect(ids.contains("{gheq}（所屬）"))
        #expect(groups.first(where: { $0.id == "{va}" })?.variants == ["伐", "𠲎", "否"])
        #expect(ids.contains("{peq}"))
        let peqGroup = groups.first { $0.id == "{peq}" }
        #expect(peqGroup?.variants == ["撥", "畀"])
        #expect(!ids.contains("{geq gheq}"))
        #expect(!ids.contains("{geq taeq}"))
        #expect(!ids.contains("{e gheq}"))
    }
}

struct OnboardingRomanizationExampleTests {
    @Test func examplePreservesWordSegmentationAndScript() {
        let paragraphs = OnboardingRomanizationExample.paragraphs
        #expect(paragraphs.count == 2)
        #expect(paragraphs[0].map(\.traditional) == ["箇𡍲", "請", "先", "揀", "儂", "歡喜", "个", "拼音", "方案", "。"])
        #expect(paragraphs[1].map(\.traditional) == ["心", "裏向", "弗", "大", "篤定", "？", "儘管", "試試", "看", "，", "阿拉", "挨下來", "會得", "教", "清爽", "。"])
        #expect(paragraphs[0][1].text(script: .simplified) == "请")
        #expect(paragraphs[1][1].text(script: .simplified) == "里向")
        #expect(paragraphs[1][11].text(script: .simplified) == "挨下来")
        #expect(paragraphs[1][5].reading == nil)
        #expect(paragraphs[0].compactMap(\.reading).joined(separator: " ") == "geq taeq tshin sie ke non huoe shi gheq phin in faon oe")
        #expect(paragraphs[1].compactMap(\.reading).joined(separator: " ") == "sin li shian veq da toq din zin kuoe sy sy khoe aq la a gho le we teq kau tshin saon")

    }

    @Test func exampleReadingsAreAcceptedByKeyboardEngine() throws {
        let url = try #require(NaviLexiconData.databaseURL)
        var options = EngineOptions()
        options.allowsMandarinPinyin = false
        let engine = try NaviLexiconEngine(databaseURL: url, options: options)
        let tokens = OnboardingRomanizationExample.paragraphs.flatMap { $0 }.filter { $0.reading != nil }
        for scheme in RomanizationScheme.allCases {
            for distinguishes in [false, true] {
                for accent in [AccentOptions.newStyle, .middleStyle] {
                    for shorthand in [false, true] {
                        options.scheme = scheme
                        options.distinguishesTsiedoe = distinguishes
                        options.accent = accent
                        options.affricateShorthand = shorthand
                        engine.options = options
                        for token in tokens {
                            let reading = token.displayReading(
                                scheme: scheme, distinguishesTsiedoe: distinguishes,
                                accent: accent, affricateShorthand: shorthand
                            )
                            let input = reading.replacingOccurrences(of: " ", with: "")
                            let candidates = engine.candidates(for: input, limit: 300)
                            #expect(candidates.contains { $0.text == token.traditional && $0.matchedInput == input }, "\(scheme) 尖團=\(distinguishes) 口音=\(accent.preset) 簡打=\(shorthand) \(token.traditional): \(reading)")
                        }
                    }
                }
            }
        }
    }

    @Test func examplePlaceNameKeepsLexiconVowelUntilAccentMergesIt() throws {
        let token = try #require(OnboardingRomanizationExample.paragraphs.flatMap { $0 }.first { $0.traditional == "箇𡍲" })
        var distinct = AccentOptions.middleStyle
        distinct.mergesAehAh = false
        for distinguishes in [false, true] {
            #expect(token.displayReading(scheme: .wugniu, distinguishesTsiedoe: distinguishes, accent: distinct) == "geq taeq")
            #expect(token.displayReading(scheme: .wugniu, distinguishesTsiedoe: distinguishes, accent: .middleStyle) == "geq taq")
            #expect(token.displayReading(scheme: .yahwe, distinguishesTsiedoe: distinguishes, accent: distinct) == "geh taeh")
            #expect(token.displayReading(scheme: .yahwe, distinguishesTsiedoe: distinguishes, accent: .middleStyle) == "geh tah")
        }
        let url = try #require(NaviLexiconData.databaseURL)
        var options = EngineOptions()
        options.allowsMandarinPinyin = false
        options.accent = distinct
        let engine = try NaviLexiconEngine(databaseURL: url, options: options)
        for scheme in RomanizationScheme.allCases {
            for distinguishes in [false, true] {
                options.scheme = scheme
                options.distinguishesTsiedoe = distinguishes
                engine.options = options
                let input = token.displayReading(scheme: scheme, distinguishesTsiedoe: distinguishes, accent: distinct).replacingOccurrences(of: " ", with: "")
                #expect(engine.candidates(for: input, limit: 300).contains { $0.text == token.traditional && $0.matchedInput == input }, "\(scheme) \(input)")
            }
        }
    }

    @Test func jinguanShowsPreferredMergeOnlyWhenAccepted() throws {
        let token = try #require(OnboardingRomanizationExample.paragraphs.flatMap { $0 }.first { $0.traditional == "儘管" })
        for distinguishes in [false, true] {
            #expect(token.displayReading(scheme: .wugniu, distinguishesTsiedoe: distinguishes, accent: .newStyle) == "jin koe")
        }
        #expect(token.displayReading(scheme: .wugniu, distinguishesTsiedoe: false, accent: .middleStyle) == "zhin kuoe")
        #expect(token.displayReading(scheme: .wugniu, distinguishesTsiedoe: true, accent: .middleStyle) == "zin kuoe")
        var onlyZhiJi = AccentOptions.middleStyle
        onlyZhiJi.mergesZhiJi = true
        #expect(token.displayReading(scheme: .wugniu, distinguishesTsiedoe: true, accent: onlyZhiJi) == "jin kuoe")
        var onlyUoeOe = AccentOptions.middleStyle
        onlyUoeOe.mergesUoeOe = true
        #expect(token.displayReading(scheme: .wugniu, distinguishesTsiedoe: true, accent: onlyUoeOe) == "zin koe")
    }

    @Test func exampleReadingsFollowSchemeAndTsiedoe() throws {
        let tokens = OnboardingRomanizationExample.paragraphs.flatMap { $0 }
        let choose = try #require(tokens.first { $0.traditional == "揀" })
        let teach = try #require(tokens.first { $0.traditional == "教" })
        let please = try #require(tokens.first { $0.traditional == "請" })
        let first = try #require(tokens.first { $0.traditional == "先" })
        let clear = try #require(tokens.first { $0.traditional == "清爽" })
        #expect(please.displayReading(scheme: .wugniu, distinguishesTsiedoe: false, accent: .newStyle) == "chin")
        #expect(please.displayReading(scheme: .wugniu, distinguishesTsiedoe: true, accent: .newStyle) == "tshin")
        #expect(first.displayReading(scheme: .wugniu, distinguishesTsiedoe: false, accent: .newStyle) == "shi")
        #expect(first.displayReading(scheme: .wugniu, distinguishesTsiedoe: true, accent: .newStyle) == "si")
        #expect(clear.displayReading(scheme: .wugniu, distinguishesTsiedoe: false, accent: .newStyle) == "chin saon")
        #expect(clear.displayReading(scheme: .wugniu, distinguishesTsiedoe: true, accent: .newStyle) == "tshin saon")
        #expect(choose.displayReading(scheme: .wugniu, distinguishesTsiedoe: false, accent: .newStyle) == "ke")
        #expect(choose.displayReading(scheme: .wugniu, distinguishesTsiedoe: true, accent: .newStyle) == "ke")
        #expect(teach.displayReading(scheme: .wugniu, distinguishesTsiedoe: false, accent: .newStyle) == "kau")
        #expect(teach.displayReading(scheme: .wugniu, distinguishesTsiedoe: true, accent: .newStyle) == "kau")
        for scheme in RomanizationScheme.allCases {
            for token in tokens {
                let reading = token.displayReading(scheme: scheme, distinguishesTsiedoe: false, accent: .newStyle)
                #expect(token.reading == nil ? reading.isEmpty : !reading.isEmpty)
            }
        }
    }

    @Test @MainActor func domainPackManagerMigratesV1InstalledPacksPreservingToggleState() async throws {
        let suiteName = "org.noadiah.navi.open.test.domainMigrate.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("NaviDomainsTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)

        // 模擬舊版 v1 用戶：
        // 1) science_tech 已下載且「開啟」，存有舊版未清理的詞數 5490 與含「拋出異常」的 v1 JSON
        let stalePayload = DomainPackManager.PackPayload(
            domain: LexiconDomain.scienceTech.rawValue,
            version: 1,
            count: 5_490,
            entries: [
                .init(
                    text: "拋出異常",
                    simp: "抛出异常",
                    reading: "phau tsheq yi zaon",
                    score: 9_000,
                    key: "phautsheqyizaon",
                    initials: "ptsy",
                    fuzzy_key: "phautsheqyizaon",
                    syllable_count: 4
                )
            ]
        )
        let staleURL = DomainPackManager.packFileURL(for: .scienceTech, in: tempDir)
        try JSONEncoder().encode(stalePayload).write(to: staleURL, options: .atomic)
        defaults.set(true, forKey: LexiconDomain.scienceTech.downloadedKey)
        defaults.set(true, forKey: LexiconDomain.scienceTech.settingsKey)
        defaults.set(5_490, forKey: LexiconDomain.scienceTech.countKey)

        // 2) computing 已下載但用戶手動「關閉」，且無 versionKey（舊版預設 0）
        defaults.set(true, forKey: LexiconDomain.computing.downloadedKey)
        defaults.set(false, forKey: LexiconDomain.computing.settingsKey)
        defaults.set(6_810, forKey: LexiconDomain.computing.countKey)

        // 3) law 從未下載
        let manager = DomainPackManager(defaults: defaults, packsDirectory: tempDir)
        await manager.migrateInstalledPacksIfNeeded(databaseURL: NaviLexiconData.databaseURL)

        // 驗證 1：science_tech 保留開啟狀態，詞數與檔案皆更新為 v2 乾淨版，舊詞條已被清掉
        #expect(defaults.bool(forKey: LexiconDomain.scienceTech.settingsKey) == true)
        #expect(defaults.integer(forKey: LexiconDomain.scienceTech.versionKey) == DomainPackManager.currentPackVersion)
        let migratedData = try Data(contentsOf: staleURL)
        let migratedSci = try JSONDecoder().decode(DomainPackManager.PackPayload.self, from: migratedData)
        #expect(migratedSci.version == DomainPackManager.currentPackVersion)
        #expect(migratedSci.count == LexiconDomain.scienceTech.estimatedEntryCount)
        #expect(!migratedSci.entries.contains { $0.text == "拋出異常" })
        #expect(manager.states[.scienceTech] == .downloaded(count: migratedSci.count, bytes: migratedData.count))

        // 驗證 2：computing 補齊 v2 檔案並更新詞數，但嚴格保留用戶原有的「關閉」狀態
        #expect(defaults.bool(forKey: LexiconDomain.computing.settingsKey) == false)
        #expect(defaults.integer(forKey: LexiconDomain.computing.versionKey) == DomainPackManager.currentPackVersion)
        #expect(defaults.integer(forKey: LexiconDomain.computing.countKey) == LexiconDomain.computing.estimatedEntryCount)

        // 驗證 3：未下載過的領域維持未下載
        #expect(manager.states[.law] == .notDownloaded)
        #expect(defaults.bool(forKey: LexiconDomain.law.settingsKey) == false)
    }

    @MainActor
    @Test func dynamicSelectionPreferencePromotesRepeatedChoicesWhilePreservingOrthography() throws {
        let mem = UserMemoryStore(defaults: nil)
        let dbURL = try #require(NaviLexiconData.databaseURL)
        var opts = EngineOptions()
        opts.scheme = .wugniu
        let localEngine = try NaviLexiconEngine(databaseURL: dbURL, options: opts, memory: mem)

        // 初始打 "l"：「老」排第 1，「了」排第 2
        let initialL = localEngine.candidates(for: "l", limit: 15)
        #expect(initialL.first?.text == "老")
        let liauCand = try #require(initialL.first { $0.text == "了" })

        // 即使先前按過多次「老」，連續改選「了」數次後，「了」能順利升至第 1 位，且不污染自組詞列表 wordCount
        let lauCand = try #require(initialL.first { $0.text == "老" })
        for _ in 0..<10 {
            localEngine.recordSelection(input: "l", candidate: lauCand)
        }
        for _ in 0..<3 {
            localEngine.recordSelection(input: "l", candidate: liauCand)
        }
        #expect(localEngine.candidates(for: "l", limit: 10).first?.text == "了")
        #expect(mem.stats().wordCount == 0)

        // 單步退格反悔可回滾最近一次選詞偏好更新
        localEngine.undoLastSelection()
        #expect(localEngine.candidates(for: "l", limit: 10).first?.text == "老")
        localEngine.recordSelection(input: "l", candidate: liauCand)
        #expect(localEngine.candidates(for: "l", limit: 10).first?.text == "了")

        // 對帶正字法標籤的虛詞（如 {leq/laq}）：選中當前偏好字形時按 tag 記住，切換正字法預設時自動連動到新字形
        opts.preferredVariants = ["{leq/laq}": "扗"]
        localEngine.options = opts
        let daCand = try #require(localEngine.candidates(for: "l", limit: 15).first { $0.text == "扗" })
        for _ in 0..<3 {
            localEngine.recordSelection(input: "l", candidate: daCand)
        }
        #expect(localEngine.candidates(for: "l", limit: 10).first?.text == "扗")

        opts.preferredVariants = ["{leq/laq}": "辣"]
        localEngine.options = opts
        #expect(localEngine.candidates(for: "l", limit: 10).first?.text == "辣")
    }

    @Test func brokenWuPromotesHighLikelihoodMandarinWithoutConflictingWithQianOrTypoLayer() throws {
        let dbURL = try #require(NaviLexiconData.databaseURL)

        // 1. 吳語協會式與學堂下打 "wocao"：吳拼碎裂不可用且糾錯層不捏造「還哈丫」，自動將漢語拼音「我草／我操」升至首位並投射分詞 "wo cao"
        for scheme in [RomanizationScheme.yahwe, .wugniu] {
            var opts = EngineOptions()
            opts.scheme = scheme
            opts.allowsMandarinPinyin = true
            let localEngine = try NaviLexiconEngine(databaseURL: dbURL, options: opts)
            let res = localEngine.lookup("wocao", limit: 10)
            #expect(res.candidates.first?.kind == .mandarin, "\(scheme)")
            #expect(["我草", "我操", "臥槽"].contains(res.candidates.first?.text ?? ""), "\(scheme)")
            #expect(!res.candidates.contains { $0.text == "還哈丫" }, "\(scheme)")
            #expect(res.preedit == "wo cao", "\(scheme)")

            let zg = localEngine.lookup("zaogao", limit: 10)
            #expect(zg.candidates.first?.text == "糟糕", "\(scheme)")
            #expect(zg.candidates.first?.kind == .mandarin, "\(scheme)")
        }

        // 2. 錢拼（與普通話共享 -ao 等拼法）嚴格保守：合法錢拼音節序列如 "zaohao"、"laohao" 維持吳語候選居首，不被普通話搶位
        var qianOpts = EngineOptions()
        qianOpts.scheme = .qianNairong
        qianOpts.allowsMandarinPinyin = true
        let qianEngine = try NaviLexiconEngine(databaseURL: dbURL, options: qianOpts)
        #expect(qianEngine.lookup("zaohao", limit: 10).candidates.first?.kind == .lexicon)
        #expect(qianEngine.lookup("laohao", limit: 10).candidates.first?.kind == .lexicon)

        // 3. 糾錯層先行不衝突：真實吳語滑鍵（如 Dvorak tvusa → 做啥、nonhou → 儂好）優先由糾錯層勝出
        var dvorakOpts = EngineOptions()
        dvorakOpts.letterLayout = .dvorak
        dvorakOpts.affricateShorthand = true
        dvorakOpts.enhancedTypoCorrection = true
        let dvorakEngine = try NaviLexiconEngine(databaseURL: dbURL, options: dvorakOpts)
        #expect(dvorakEngine.lookup("tvusa", limit: 10).candidates.first?.text == "做啥")
        #expect(dvorakEngine.lookup("nonhou", limit: 10).candidates.first?.text == "儂好")
    }

    @Test func upstreamWuFunctionWordPhrasesNormalizeAndFollowOrthographyPresets() throws {
        let dbURL = try #require(NaviLexiconData.databaseURL)
        let groups = FunctionWordGroup.load(databaseURL: dbURL)

        var opts = EngineOptions()
        opts.preferredVariants = OrthographyPreset.common.selections(for: groups)
        let localEngine = try NaviLexiconEngine(databaseURL: dbURL, options: opts)

        // 1. 通用吳語預設：上游口語異寫已正規化為基準正字（弗、丄、箇、埃、𡍲、伐、咾、扗許／扗居／扗丄）
        #expect(localEngine.candidates(for: "veqshiauteq", limit: 5).first?.text == "弗曉得")
        #expect(localEngine.candidates(for: "teveqchi", limit: 5).first?.text == "對弗起")
        #expect(localEngine.candidates(for: "zyveqzy", limit: 5).first?.text == "是弗是")
        #expect(localEngine.candidates(for: "tshaveqtu", limit: 5).first?.text == "差弗多")
        #expect(localEngine.candidates(for: "kuaveqteq", limit: 5).first?.text == "怪弗得")
        #expect(localEngine.candidates(for: "linveqchin", limit: 5).first?.text == "拎弗清")
        #expect(localEngine.candidates(for: "veqzen", limit: 5).first?.text == "弗曾")
        #expect(localEngine.candidates(for: "pilaonshian", limit: 5).first?.text == "邊丄向")
        #expect(localEngine.candidates(for: "detsylaonshian", limit: 5).first?.text == "檯子丄向")
        #expect(localEngine.candidates(for: "zankoqlaon", limit: 5).first?.text == "場角丄")
        #expect(localEngine.candidates(for: "geqzenkuaon", limit: 5).first?.text == "箇辰光")
        #expect(localEngine.candidates(for: "geqnenka", limit: 5).first?.text == "箇能介")
        #expect(localEngine.candidates(for: "geqnengheq", limit: 5).first?.text == "箇能个")
        #expect(localEngine.candidates(for: "geqmeqciau", limit: 5).first?.text == "箇末叫")
        #expect(localEngine.candidates(for: "geqgheqzy", limit: 5).first?.text == "箇個是")
        #expect(localEngine.candidates(for: "egheqzenkuaon", limit: 5).first?.text == "埃個辰光")
        #expect(localEngine.candidates(for: "eshiqzenkuaon", limit: 5).first?.text == "埃歇辰光")
        #expect(localEngine.candidates(for: "eyan", limit: 5).first?.text == "埃樣")
        // {gha li} 通用吳語預設為「何裏」，打 ghali / ali 皆優先連動「何裏／何裏𡍲」
        #expect(localEngine.candidates(for: "ghali", limit: 5).first?.text == "何裏")
        #expect(localEngine.candidates(for: "ali", limit: 5).first?.text == "何裏")
        #expect(localEngine.candidates(for: "ghalitaq", limit: 5).first?.text == "何裏𡍲")
        #expect(localEngine.candidates(for: "alitaq", limit: 5).first?.text == "何裏𡍲")
        #expect(localEngine.candidates(for: "ghaligheq", limit: 5).first?.text == "何裏個")
        #expect(localEngine.candidates(for: "biqtaq", limit: 5).first?.text == "別𡍲")
        #expect(localEngine.candidates(for: "yitaqli", limit: 5).first?.text == "佢𡍲裏")
        #expect(localEngine.candidates(for: "hauva", limit: 5).first?.text == "好伐")
        #expect(localEngine.candidates(for: "zyva", limit: 5).first?.text == "是伐")
        #expect(localEngine.candidates(for: "wesalau", limit: 5).first?.text == "爲啥咾")
        #expect(!localEngine.candidates(for: "wesalau", limit: 10).contains { $0.text == "爲啥嘮" || $0.text == "爲啥佬" })
        #expect(localEngine.candidates(for: "pasaqlaqhe", limit: 5).first?.text == "擺煞扗許")
        #expect(localEngine.candidates(for: "tenleqlaon", limit: 5).first?.text == "登扗丄")
        #expect(localEngine.candidates(for: "khaonleqke", limit: 5).first?.text == "囥扗居")
        // 句尾「勒／垃」轉「了」，處所介詞轉「在」，句尾結構助詞轉「个」，給予 {peq} 收斂（通用吳語為「畀」）
        #expect(localEngine.candidates(for: "mmeqleq", limit: 5).first?.text == "嘸沒了")
        #expect(localEngine.candidates(for: "naemeqhauleq", limit: 5).first?.text == "乃末好了")
        #expect(localEngine.candidates(for: "waoncitheqleq", limit: 5).first?.text == "忘記脫了")
        #expect(localEngine.candidates(for: "cilashinli", limit: 5).first?.text == "記在心裏")
        #expect(localEngine.candidates(for: "tsonkuezyveqtshugheq", limit: 5).first?.text == "終歸是弗錯个")
        #expect(localEngine.candidates(for: "veqiqyangheq", limit: 5).first?.text == "弗一樣个")
        #expect(localEngine.candidates(for: "zoepeqnon", limit: 5).first?.text == "傳畀儂")
        #expect(localEngine.candidates(for: "peqgninka", limit: 5).first?.text == "畀人家")
        #expect(localEngine.candidates(for: "peqveqtau", limit: 5).first?.text == "撥弗倒")
        #expect(localEngine.candidates(for: "diaupeq", limit: 5).first?.text == "調撥")

        // 2. 書面祈使「勿」（含維持並存的「勿動／勿論」）、非方位「浪」（大衝浪）、時間詞尾「昨日搭」、「𡢿指」與專名零誤傷
        #expect(localEngine.candidates(for: "veqzau", limit: 10).contains { $0.text == "勿擾" })
        #expect(!localEngine.candidates(for: "veqzau", limit: 10).contains { $0.text == "弗擾" })
        #expect(localEngine.candidates(for: "chinveq", limit: 10).contains { $0.text == "請勿" })
        #expect(localEngine.candidates(for: "chiqveq", limit: 10).contains { $0.text == "切勿" })
        #expect(localEngine.candidates(for: "veqwaon", limit: 10).contains { $0.text == "勿忘" })
        #expect(localEngine.candidates(for: "veqdon", limit: 10).contains { $0.text == "勿動" })
        #expect(localEngine.candidates(for: "sauoeveqtsau", limit: 5).first?.text == "少安勿躁")
        #expect(localEngine.candidates(for: "dutshonlaon", limit: 5).first?.text == "大衝浪")
        #expect(localEngine.candidates(for: "zoqgniqtaq", limit: 5).first?.text == "昨日搭")
        #expect(localEngine.candidates(for: "nontsy", limit: 15).contains { $0.text == "𡢿指" })
        #expect(localEngine.candidates(for: "pee", limit: 5).contains { $0.text == "悲哀" })
        #expect(localEngine.candidates(for: "taqtsho", limit: 5).first?.text == "搭車")
        #expect(localEngine.candidates(for: "haqchiqtaqpaq", limit: 5).first?.text == "瞎七搭八")
        #expect(localEngine.candidates(for: "lautau", limit: 5).first?.text == "嘮叨")

        // 詞典檢索輸入舊異寫漢字（「勿曉得」「邊浪向」「搿辰光」「阿里搭」「嚡裏」「傳畀儂」）仍能反查到詞條
        #expect(!localEngine.searchLexicon("勿曉得", limit: 5).isEmpty)
        #expect(!localEngine.searchLexicon("邊浪向", limit: 5).isEmpty)
        #expect(!localEngine.searchLexicon("搿辰光", limit: 5).isEmpty)
        #expect(!localEngine.searchLexicon("阿里搭", limit: 5).isEmpty)
        #expect(!localEngine.searchLexicon("嚡裏", limit: 5).isEmpty)
        #expect(!localEngine.searchLexicon("傳畀儂", limit: 5).isEmpty)

        // 3. 切換「上海話大詞典」正字法預設：{gha li}=阿里、{veq}=勿、{laon}=浪、{geq}=搿、{e}=哀、{taeq}=搭、{leq/laq}=辣、{peq}=撥
        opts.preferredVariants = OrthographyPreset.dictionary.selections(for: groups)
        localEngine.options = opts
        #expect(localEngine.candidates(for: "veqshiauteq", limit: 5).first?.text == "勿曉得")
        #expect(localEngine.candidates(for: "teveqchi", limit: 5).first?.text == "對勿起")
        #expect(localEngine.candidates(for: "zyveqzy", limit: 5).first?.text == "是勿是")
        #expect(localEngine.candidates(for: "tshaveqtu", limit: 5).first?.text == "差勿多")
        #expect(localEngine.candidates(for: "linveqchin", limit: 5).first?.text == "拎勿清")
        #expect(localEngine.candidates(for: "pilaonshian", limit: 5).first?.text == "邊浪向")
        #expect(localEngine.candidates(for: "detsylaonshian", limit: 5).first?.text == "檯子浪向")
        #expect(localEngine.candidates(for: "geqzenkuaon", limit: 5).first?.text == "搿辰光")
        #expect(localEngine.candidates(for: "geqnenka", limit: 5).first?.text == "搿能介")
        #expect(localEngine.candidates(for: "egheqzenkuaon", limit: 5).first?.text == "哀個辰光")
        #expect(localEngine.candidates(for: "eyan", limit: 5).first?.text == "哀樣")
        #expect(localEngine.candidates(for: "ghali", limit: 5).first?.text == "阿里")
        #expect(localEngine.candidates(for: "ali", limit: 5).first?.text == "阿里")
        #expect(localEngine.candidates(for: "alitaq", limit: 5).first?.text == "阿里搭")
        #expect(localEngine.candidates(for: "ghalitaq", limit: 5).first?.text == "阿里搭")
        #expect(localEngine.candidates(for: "yitaqli", limit: 5).first?.text == "伊搭裏")
        #expect(localEngine.candidates(for: "cilashinli", limit: 5).first?.text == "記辣心裏")
        #expect(localEngine.candidates(for: "zoepeqnon", limit: 5).first?.text == "傳撥儂")
        #expect(localEngine.candidates(for: "peqgninka", limit: 5).first?.text == "撥人家")
        #expect(localEngine.candidates(for: "peqveqtau", limit: 5).first?.text == "撥勿倒")
        #expect(localEngine.candidates(for: "pasaqlaqhe", limit: 5).first?.text == "擺煞辣海")
        #expect(localEngine.candidates(for: "tenleqlaon", limit: 5).first?.text == "登辣浪")
        #expect(localEngine.candidates(for: "iveqsu", limit: 5).contains { $0.text == "以弗所" })
        #expect(!localEngine.candidates(for: "iveqsu", limit: 10).contains { $0.text == "以勿所" })
        #expect(localEngine.candidates(for: "geqtson", limit: 10).contains { $0.text == "箇中" })

        // 4. 切換「傳教士」正字法預設：{gha li}=阿里、{taeq}=墶、{leq/laq}=垃、{va}=否
        opts.preferredVariants = OrthographyPreset.missionary.selections(for: groups)
        localEngine.options = opts
        #expect(localEngine.candidates(for: "pilaonshian", limit: 5).first?.text == "邊埌向")
        #expect(localEngine.candidates(for: "ghali", limit: 5).first?.text == "阿里")
        #expect(localEngine.candidates(for: "alitaq", limit: 5).first?.text == "阿里墶")
        #expect(localEngine.candidates(for: "ghalitaq", limit: 5).first?.text == "阿里墶")
        #expect(localEngine.candidates(for: "cilashinli", limit: 5).first?.text == "記垃心裏")
        #expect(localEngine.candidates(for: "hauva", limit: 5).first?.text == "好否")
        #expect(localEngine.candidates(for: "pasaqlaqhe", limit: 5).first?.text == "擺煞垃壗")

        // 5. 自訂 {gha li} = 嚡裏：保留「嚡裏」選項並連動複合詞
        opts.preferredVariants = OrthographyPreset.common.selections(for: groups)
        opts.preferredVariants["{gha li}"] = "嚡裏"
        localEngine.options = opts
        #expect(localEngine.candidates(for: "ghali", limit: 5).first?.text == "嚡裏")
        #expect(localEngine.candidates(for: "ghalitaq", limit: 5).first?.text == "嚡裏𡍲")
    }

    @Test func ranLiteraryAndColloquialReadingsMatchAuditAcross26KeyT9AndReverseLookup() throws {
        let dbURL = try #require(NaviLexiconData.databaseURL)
        let t9URL = try #require(NaviLexiconData.t9DatabaseURL)

        var opts = EngineOptions()
        opts.scheme = .yahwe
        opts.distinguishesTsiedoe = true
        var accent = AccentOptions.middleStyle
        accent.mergesIeI = false
        opts.accent = accent
        opts.enabledDomains = [.medicine]
        let engine = try NaviLexiconEngine(databaseURL: dbURL, t9DatabaseURL: t9URL, options: opts)

        // 1. 純文讀 zoe：感染、傳染、渲染、染色體，不再接受誤標的 nyie
        #expect(engine.candidates(for: "koezoe", limit: 5).first?.text == "感染")
        #expect(!engine.candidates(for: "koenyie", limit: 20).contains { $0.text == "感染" })
        #expect(engine.candidates(for: "zoezoe", limit: 5).first?.text == "傳染")
        #expect(!engine.candidates(for: "zoenyie", limit: 20).contains { $0.text == "傳染" })
        #expect(engine.candidates(for: "siezoe", limit: 5).contains { $0.text == "渲染" })
        #expect(engine.candidates(for: "zoesehthi", limit: 5).first?.text == "染色體")
        #expect(engine.wuReadingAnnotation(for: "感染") == "koe zoe")
        #expect(engine.wuReadingAnnotation(for: "傳染") == "zoe zoe")
        #expect(engine.wuReadingAnnotation(for: "染色體") == "zoe seh thi")

        // 2. 補收常用詞與俗諺白讀修正
        #expect(engine.candidates(for: "nyiepu", limit: 5).first?.text == "染布")
        #expect(engine.candidates(for: "ihzenpehzoe", limit: 5).first?.text == "一塵不染")
        #expect(engine.candidates(for: "rzymohzoe", limit: 5).first?.text == "耳濡目染")
        #expect(engine.candidates(for: "nyieghon", limit: 5).first?.text == "染紅")
        #expect(engine.candidates(for: "nyieso", limit: 5).first?.text == "染紗")
        #expect(engine.candidates(for: "thiaunyie", limit: 5).first?.text == "挑染")
        #expect(engine.wuReadingAnnotation(for: "染坊") == "nyie faon")

        // 3. 雙讀保留（1A 文讀優先如「沾染」、1B/1C 白讀優先如「染色／印染／軋染機」）
        #expect(engine.candidates(for: "tsoezoe", limit: 5).contains { $0.text == "沾染" })
        #expect(engine.candidates(for: "tsoenyie", limit: 5).contains { $0.text == "沾染" })
        #expect(engine.wuReadingAnnotation(for: "沾染") == "tsoe zoe / tsoe nyie")
        #expect(engine.candidates(for: "nyieseh", limit: 5).first?.text == "染色")
        #expect(engine.candidates(for: "zoeseh", limit: 5).contains { $0.text == "染色" })
        #expect(engine.wuReadingAnnotation(for: "染色") == "nyie seh / zoe seh")
        #expect(engine.candidates(for: "innyie", limit: 5).first?.text == "印染")
        #expect(engine.candidates(for: "inzoe", limit: 5).contains { $0.text == "印染" })

        // 4. 錯字與雜訊已整詞刪除
        #expect(engine.searchLexicon("染發", limit: 5).isEmpty)
        #expect(engine.searchLexicon("染不着顏色", limit: 5).isEmpty)
        #expect(engine.searchLexicon("染干", limit: 5).isEmpty)

        // 5. 九鍵詞庫同步更新（koe zoe = 563963、zoe zoe = 963963、nyie pu = 694378）
        opts.letterLayout = .t9
        engine.options = opts
        #expect(engine.lookup("563963", limit: 10).candidates.contains { $0.text == "感染" })
        #expect(engine.lookup("963963", limit: 10).candidates.contains { $0.text == "傳染" })
        #expect(engine.lookup("694378", limit: 10).candidates.contains { $0.text == "染布" })
    }

    @Test("歧義拼音反黏連、常駐成語、語言學／網絡熱詞領域包與實詞異寫記憶")
    func ambiguousAntiGluingIdiomsDomainsAndLexicalVariants() throws {
        let dbURL = try #require(NaviLexiconData.databaseURL)
        let mem = UserMemoryStore(defaults: UserDefaults(suiteName: "test.oss.b34.\(UUID().uuidString)")!)
        let engine = try NaviLexiconEngine(databaseURL: dbURL, memory: mem)
        var opts = EngineOptions()
        opts.distinguishesTsiedoe = false
        opts.accent = .newStyle
        opts.scheme = .wugniu
        engine.options = opts

        // 1. 跨音節黏連反拆：khue 同時出「塊」與「可愛」、haukhue 出「好可愛」、lie 出「戀愛」
        let khue = engine.candidates(for: "khue", limit: 8).map(\.text)
        #expect(khue.contains("塊"))
        #expect(khue.contains("可愛"))
        #expect(engine.candidates(for: "haukhue", limit: 5).first?.text == "好可愛")
        #expect(engine.candidates(for: "lie", limit: 5).contains { $0.text == "戀愛" })

        // 2. 常駐成語（無需開啟領域包即可直接打出）
        #expect(engine.candidates(for: "khukheubushin", limit: 5).first?.text == "苦口婆心")
        #expect(engine.candidates(for: "peqyeuzytsy", limit: 5).first?.text == "不由自主")
        #expect(engine.candidates(for: "yiqkonhaulon", limit: 5).first?.text == "葉公好龍")

        // 3. 協會式 inyi 雙切分召回「意念 (i nyi)」與開啟語言學包後的「音系 (in yi)」
        var yahweOpts = opts
        yahweOpts.scheme = .yahwe
        yahweOpts.enabledDomains = [.linguistics, .slang]
        engine.options = yahweOpts
        let inyi = engine.candidates(for: "inyi", limit: 10).map(\.text)
        #expect(inyi.contains("意念"))
        #expect(inyi.contains("音系"))
        #expect(engine.candidates(for: "zhizohsenmu", limit: 5).first?.text == "全濁聲母")
        #expect(engine.candidates(for: "necioe", limit: 5).contains { $0.text == "內卷" })

        // 4. 實詞異寫組 [keq_soe] 跨讀音聯動記憶（揀「佮算」後打 kaqsoe 亦升首選，且不寫入自組詞 unigram）
        engine.options = opts
        let keqCand = try #require(engine.candidates(for: "keqsoe", limit: 10).first { $0.text == "佮算" })
        #expect(!keqCand.containsFunctionWord)
        engine.recordCommittedTurn(segments: [keqCand], composed: keqCand, previousContext: nil)
        #expect(mem.stats().wordCount == 0)
        #expect(engine.candidates(for: "keqsoe", limit: 5).first?.text == "佮算")
        #expect(engine.candidates(for: "kaqsoe", limit: 5).first?.text == "佮算")
    }
}
