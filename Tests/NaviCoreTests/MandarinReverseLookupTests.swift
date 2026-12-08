import Foundation
@testable import NaviCore
@testable import NaviKeyboardUI
import NaviLexiconData
import Testing

@Suite("Mandarin Reverse Lookup Mode")
@MainActor
struct MandarinReverseLookupTests {
    @Test func wuReadingAnnotationUsesLexiconFirstFiltersLowWeightsAndComputesFallback() throws {
        let engine = try #require(NaviLexiconData.makeEngine(options: EngineOptions()) as? NaviLexiconEngine)

        // 1. 詞庫已有詞條（含新派司書弗分 zyu -> zy）
        #expect(engine.wuReadingAnnotation(for: "如果") == "zy ku")

        // 2. 單字多音以 " / " 分隔，過濾極低權重音，且恢復構詞實證文白讀音（如「染 zoe / gni（或 nyie）」、「問 ven / men」、「大 du / da」不含 de）
        let personReading = engine.wuReadingAnnotation(for: "人")
        #expect(personReading == "gnin / zen")
        #expect(engine.wuReadingAnnotation(for: "講") == "kaon")
        #expect(engine.wuReadingAnnotation(for: "伊") == "yi")
        #expect(engine.wuReadingAnnotation(for: "大") == "du / da")
        #expect(engine.wuReadingAnnotation(for: "問") == "ven / men")
        #expect(engine.wuReadingAnnotation(for: "染") == "zoe / gni")

        var yahweUnmerged = EngineOptions()
        yahweUnmerged.scheme = .yahwe
        yahweUnmerged.accent.mergesIeI = false
        engine.options = yahweUnmerged
        #expect(engine.wuReadingAnnotation(for: "染") == "zoe / nyie")
        engine.options = EngineOptions()

        // 3. 多字精校詞條過濾機械合成雜訊，且 Viterbi＋上下文文白異讀正確推導「大問題」「問問題」「問問問題」
        #expect(engine.wuReadingAnnotation(for: "銀行") == "gnin ghaon")
        #expect(engine.wuReadingAnnotation(for: "大問題") == "du ven di")
        #expect(engine.wuReadingAnnotation(for: "問問題") == "men ven di")
        #expect(engine.wuReadingAnnotation(for: "問問問題") == "men men ven di")

        // 4. 詞庫無整詞時，按最長已知子詞＋單字首選音計算合成，並跟隨當前拼音方案與入聲韻尾
        let composed = engine.wuReadingAnnotation(for: "如果明天")
        #expect(composed == "zy ku min thi")

        var qianOpts = EngineOptions()
        qianOpts.scheme = .qianNairong
        engine.options = qianOpts
        let qianReading = engine.wuReadingAnnotation(for: "上海")
        #expect(qianReading == "shang he")
    }

    @Test func reverseLookupTracksWholeWordVsCharByCharBlocksAndSyncsBackspace() throws {
        let output = BufferTextOutput()
        let engine = try #require(NaviLexiconData.makeEngine(options: EngineOptions()) as? NaviLexiconEngine)
        let session = InputSession(engine: engine, output: output)
        let model = KeyboardViewModel(session: session)
        model.feedback = SilentKeyFeedback()

        let theme = NaviKeyboardTheme.standard
        #expect(theme.dictionaryHeight(isReverseLookup: false) > theme.dictionaryPopupHeight)
        #expect(theme.dictionaryHeight(isReverseLookup: true) == theme.dictionaryPopupHeight)

        // 打開詞典預設為常規速查態，按下「反查」進入漢語拼音模式
        model.togglePanel(.dictionary)
        #expect(model.activePanel == .dictionary)
        #expect(!model.isMandarinMode)

        model.toggleMandarinMode()
        #expect(model.isMandarinMode)
        #expect(engine.options.isMandarinMode)

        // 1. 打 ruguo 直接選整詞「如果」 -> 單一完整 block（上方 zy ku）
        for ch in "ruguo" {
            model.handle(.character(String(ch)))
        }
        #expect(session.preeditReading == "ru guo")
        let wholeWord = session.candidates.first { $0.text == "如果" && $0.matchedInput == "ruguo" }
        #expect(wholeWord != nil)
        if let wholeWord {
            model.select(wholeWord)
        }
        #expect(output.text == "如果")
        #expect(model.displayedReverseLookupBlocks.count == 1)
        #expect(model.displayedReverseLookupBlocks.first?.text == "如果")
        #expect(model.displayedReverseLookupBlocks.first?.reading == "zy ku")

        // 2. 打 ruguo 逐字選「如」「果」 -> 兩個獨立 block
        for ch in "ruguo" {
            model.handle(.character(String(ch)))
        }
        let charRu = session.candidates.first { $0.text == "如" && $0.matchedInput == "ru" }
        #expect(charRu != nil)
        if let charRu {
            model.select(charRu)
        }
        // 分段選詞中途即時顯示「如」預覽 block
        #expect(session.isComposing)
        #expect(model.displayedReverseLookupBlocks.count == 2)
        #expect(model.displayedReverseLookupBlocks.last?.text == "如")
        #expect(model.displayedReverseLookupBlocks.last?.isComposingPreview == true)

        let charGuo = session.candidates.first { $0.text == "果" && $0.matchedInput == "guo" }
        #expect(charGuo != nil)
        if let charGuo {
            model.select(charGuo)
        }
        #expect(!session.isComposing)
        #expect(output.text == "如果如果")
        #expect(model.displayedReverseLookupBlocks.count == 3)
        #expect(model.displayedReverseLookupBlocks.map(\.text) == ["如果", "如", "果"])
        #expect(model.displayedReverseLookupBlocks[1].reading.hasPrefix("zy"))
        #expect(model.displayedReverseLookupBlocks[2].reading.hasPrefix("ku"))

        // 3. 按退格鍵同步刪除：先刪單字「果」與「如」，再刪整詞「如果」的末字「果」使其縮為「如 (zy)」
        model.handle(.delete)
        #expect(output.text == "如果如")
        #expect(model.displayedReverseLookupBlocks.map(\.text) == ["如果", "如"])

        model.handle(.delete)
        #expect(output.text == "如果")
        #expect(model.displayedReverseLookupBlocks.map(\.text) == ["如果"])

        model.handle(.delete)
        #expect(output.text == "如")
        #expect(model.displayedReverseLookupBlocks.count == 1)
        #expect(model.displayedReverseLookupBlocks[0].text == "如")
        #expect(model.displayedReverseLookupBlocks[0].reading.hasPrefix("zy"))

        // 4. 退出詞典面板時維持普通話模式；再透過模式切換鍵切回上海話，重開詞典恢復速查態
        model.togglePanel(.dictionary)
        #expect(model.activePanel == nil)
        #expect(model.isMandarinMode)
        #expect(engine.options.isMandarinMode)

        model.toggleMandarinMode()
        #expect(!model.isMandarinMode)
        #expect(!engine.options.isMandarinMode)

        model.togglePanel(.dictionary)
        #expect(model.activePanel == .dictionary)
        #expect(!model.isMandarinMode)
    }

    @Test func reverseLookupSelectionDoesNotPolluteWuMemory() throws {
        let output = BufferTextOutput()
        let engine = try #require(NaviLexiconData.makeEngine(options: EngineOptions()) as? NaviLexiconEngine)
        let session = InputSession(engine: engine, output: output)
        let model = KeyboardViewModel(session: session)
        model.feedback = SilentKeyFeedback()

        model.setMandarinMode(true)
        model.togglePanel(.dictionary)

        for ch in "xihuan" {
            model.handle(.character(String(ch)))
        }
        let cand = session.candidates.first { $0.traditionalText == "喜歡" }
        #expect(cand != nil)

        if let cand {
            model.select(cand)
        }
        #expect(output.text == "喜歡")
        #expect(model.displayedReverseLookupBlocks.last?.text == "喜歡")

        // 切回上海話：記憶中不應將漢語拼音鍵 "xihuan" 存為吳拼詞條
        model.togglePanel(.dictionary)
        model.toggleMandarinMode()
        #expect(engine.memory.learnedItems(for: "xihuan").isEmpty)
    }

    @Test func blockRowLayoutWrapsLongSequencesLikeCandidateGrid() {
        let blocks = (0..<12).map { idx in
            ReverseLookupBlock(id: "b\(idx)", text: "如果", reading: "zy ku")
        }
        let result = ReverseLookupBlockRows.layout(blocks, width: 220, rowHeight: 42)
        #expect(result.items.count == 12)
        #expect(result.totalHeight > 42)
        // 同行 x 遞增、跨行 y 遞增
        let distinctRowYs = Set(result.items.map { $0.frame.minY })
        #expect(distinctRowYs.count >= 2)
    }

    @Test func previewBlockPreservesStableIDThroughCommitAndBackspaceRemoval() throws {
        let output = BufferTextOutput()
        let engine = try #require(NaviLexiconData.makeEngine() as? NaviLexiconEngine)
        let session = InputSession(engine: engine, output: output)
        let model = KeyboardViewModel(session: session)
        model.feedback = SilentKeyFeedback()

        model.setMandarinMode(true)
        model.togglePanel(.dictionary)

        for ch in "ruguonihao" {
            model.handle(.character(String(ch)))
        }
        let prefixCand = try #require(session.candidates.first { $0.traditionalText == "如果" })
        model.select(prefixCand)

        let previewBlock = try #require(model.displayedReverseLookupBlocks.first)
        #expect(previewBlock.isComposingPreview)
        let previewID = previewBlock.id

        // 選完後半句正式上屏時，前半段預覽塊沿用同一 ID 無縫轉正，後半段新增獨立塊
        let suffixCand = try #require(session.candidates.first { $0.traditionalText == "你好" })
        model.select(suffixCand)
        #expect(model.displayedReverseLookupBlocks.count == 2)
        #expect(model.displayedReverseLookupBlocks[0].id == previewID)
        #expect(!model.displayedReverseLookupBlocks[0].isComposingPreview)

        // 逐字退格刪除「你好」：首下截斷為「你」（ID 不變），次下整塊移除（供 UI 執行淡出動畫）
        let secondID = model.displayedReverseLookupBlocks[1].id
        model.handle(.delete)
        #expect(model.displayedReverseLookupBlocks.count == 2)
        #expect(model.displayedReverseLookupBlocks[1].id == secondID)
        #expect(model.displayedReverseLookupBlocks[1].text == "你")

        model.handle(.delete)
        #expect(model.displayedReverseLookupBlocks.count == 1)
        #expect(model.displayedReverseLookupBlocks[0].id == previewID)
    }

    @Test func reverseLookupHonorsEnhancedTypoCorrectionAcrossLayerOneAndLayerTwo() throws {
        let output = BufferTextOutput()
        var opts = EngineOptions()
        opts.enhancedTypoCorrection = true
        let engine = try #require(NaviLexiconData.makeEngine(options: opts) as? NaviLexiconEngine)
        let session = InputSession(engine: engine, output: output)
        let model = KeyboardViewModel(session: session)
        model.feedback = SilentKeyFeedback()

        model.setMandarinMode(true)
        model.togglePanel(.dictionary)

        // 1. 開啟「增強糾錯」（預設）：
        //    (a) 鄰鍵碎裂（xihusn -> 喜歡，a 滑到 s）：升任第 1 候選、預編輯投射為 "xi husn"
        for ch in "xihusn" { model.handle(.character(String(ch))) }
        #expect(session.candidates.first?.traditionalText == "喜歡")
        #expect(session.preeditReading == "xi husn")
        session.reset()

        //    (b) 相鄰雙鍵換位（shneme -> 什麼，en 誤按為 ne）與詞首換位（ixhuan -> 喜歡）
        for ch in "shneme" { model.handle(.character(String(ch))) }
        #expect(session.candidates.first?.traditionalText == "什麼")
        #expect(session.preeditReading == "shne me")
        session.reset()

        for ch in "ixhuan" { model.handle(.character(String(ch))) }
        #expect(session.candidates.first?.traditionalText == "喜歡")
        #expect(session.preeditReading == "ix huan")
        session.reset()

        //    (c) 合法音節鄰鍵誤觸但原串無詞庫整詞（tuguo -> 如果）及長句前綴選詞（tuguonihao、woxihusnni）
        for ch in "woxihusnni" { model.handle(.character(String(ch))) }
        #expect(session.candidates.first?.traditionalText == "我喜歡你")
        #expect(session.preeditReading == "wo xi husn ni")
        session.reset()

        for ch in "tuguonihao" { model.handle(.character(String(ch))) }
        #expect(session.candidates.first?.traditionalText == "如果你好")
        #expect(session.preeditReading == "tu guo ni hao")
        let prefixRuGuo = try #require(session.candidates.first { $0.traditionalText == "如果" && $0.matchedInput == "tuguo" })
        model.select(prefixRuGuo)
        #expect(session.rawInput == "nihao")
        #expect(model.displayedReverseLookupBlocks.first?.text == "如果")
        #expect(model.displayedReverseLookupBlocks.first?.reading == "zy ku")
        session.reset()

        //    (d) 保護既有高頻整詞與混合聲母簡拼：xiguan 維持「習慣」、wsme 維持「爲什麼」不誤糾
        #expect(engine.lookup("xiguan", limit: 10).candidates.first?.traditionalText == "習慣")
        #expect(engine.lookup("wsme", limit: 10).candidates.first?.traditionalText == "爲什麼")

        // 2. Layer 1 交界動態吸附：反查普通話時打 "z" 後在 "v|h" 交界偏到死胡同 "v"，自動吸附為合法複合聲母 "h"（zh）
        let rows = KeyboardLayout.make(mode: .letters, showsNextKeyboardKey: false, letters: .qwerty).rows
        let theme = NaviKeyboardTheme.standard
        let totalWidth: CGFloat = 393
        let metrics = KeyMetrics(totalWidth: totalWidth, theme: theme)
        let cols = rows.map { metrics.hitColumns(for: $0, widths: metrics.widths(for: $0), totalWidth: totalWidth, padding: theme.horizontalPadding) }
        let resolver = try #require(KeyAmbiguityResolver(rows: rows, columns: cols, keyHeight: theme.keyHeight, rowSpacing: theme.rowSpacing, keySpacing: theme.keySpacing))
        let vKey = try #require(resolver.keys.first { $0.character == "v" })
        let bKey = try #require(resolver.keys.first { $0.character == "b" })
        let gKey = try #require(resolver.keys.first { $0.character == "g" })
        // 已輸入 "n"，在 v|g 交界偏到死胡同 "g"（ng 非音節前綴，nv「女」為合法拼音）：Layer 1 吸附為 "v"
        let vgSeam = CGPoint(
            x: gKey.center.x + (vKey.center.x - gKey.center.x) * 0.43,
            y: gKey.center.y + (vKey.center.y - gKey.center.y) * 0.43
        )
        let snapped = resolver.resolveTouch(for: "g", row: gKey.row, col: gKey.col, at: vgSeam, rawInput: "n", enhanced: true, engine: engine)
        #expect(snapped.character == "v")
        #expect(snapped.touchSample?.alt1 == "g")
        _ = bKey

        // 3. 關閉「增強糾錯」：關閉 Layer 1 交界吸附，且 Layer 2 保留原字面第 1 候選與原分詞，糾錯候選置於第 2 位
        let unSnapped = resolver.resolveTouch(for: "g", row: gKey.row, col: gKey.col, at: vgSeam, rawInput: "n", enhanced: false, engine: engine)
        #expect(unSnapped.character == "g")

        model.enhancedTypoCorrection = false
        for ch in "xihusn" { model.handle(.character(String(ch))) }
        #expect(session.preeditReading == "xi hu s n")
        #expect(session.candidates.first?.traditionalText != "喜歡")
        #expect(session.candidates.dropFirst().first?.traditionalText == "喜歡")
        session.reset()

        for ch in "shebme" { model.handle(.character(String(ch))) }
        #expect(session.preeditReading == "she b me")
        #expect(session.candidates.first?.traditionalText != "什麼")
        #expect(session.candidates.dropFirst().first?.traditionalText == "什麼")
        session.reset()

        // 4. Dvorak 佈局切換同步：Dvorak 下 a-o 相鄰（nihoo -> 你好）、c-r 相鄰（cuguo -> 如果，QWERTY 下不相鄰）
        model.enhancedTypoCorrection = true
        #expect(engine.lookup("cuguo", limit: 10).candidates.first?.traditionalText != "如果")
        model.letterLayout = .dvorak
        for ch in "nihoo" { model.handle(.character(String(ch))) }
        #expect(session.candidates.first?.traditionalText == "你好")
        #expect(session.preeditReading == "ni hoo")
        session.reset()

        for ch in "cuguo" { model.handle(.character(String(ch))) }
        #expect(session.candidates.first?.traditionalText == "如果")
        #expect(session.preeditReading == "cu guo")
    }

    @Test func reverseLookupIncludesEnabledDomainPacksAndHidesDisabled() throws {
        let output = BufferTextOutput()
        var opts = EngineOptions()
        opts.enabledDomains = []
        let engine = try #require(NaviLexiconData.makeEngine(options: opts) as? NaviLexiconEngine)
        let session = InputSession(engine: engine, output: output)
        let model = KeyboardViewModel(session: session)
        model.feedback = SilentKeyFeedback()

        model.setMandarinMode(true)
        model.togglePanel(.dictionary)

        // 1. 未開啟領域詞庫時，純領域詞（如「右美沙芬」「三界唯心」「父類」「區塊鏈」）不出現在普通話反查與詞典反查
        #expect(!engine.lookup("youmeishafen", limit: 12).candidates.contains { $0.traditionalText == "右美沙芬" })
        #expect(!engine.lookup("sanjieweixin", limit: 12).candidates.contains { $0.traditionalText == "三界唯心" })
        #expect(!engine.lookup("fulei", limit: 12).candidates.contains { $0.traditionalText == "父類" })
        #expect(!engine.lookup("qukuailian", limit: 12).candidates.contains { $0.traditionalText == "區塊鏈" })
        #expect(!engine.searchLexicon("youmeishafen", limit: 12).contains { $0.text == "右美沙芬" })

        // 2. 開啟「藥品」領域詞庫後，普通話反查支援全拼、前綴、簡拼、6 字藥名、長句組詞與上標上海話讀音，未開啟的其他領域仍隱藏
        var medOpts = engine.options
        medOpts.enabledDomains = [.medicine]
        engine.options = medOpts

        for ch in "youmeishafen" { model.handle(.character(String(ch))) }
        let dxm = try #require(session.candidates.first)
        #expect(dxm.traditionalText == "右美沙芬")
        model.select(dxm)
        #expect(output.text == "右美沙芬")
        let dxmBlock = try #require(model.displayedReverseLookupBlocks.last)
        #expect(dxmBlock.text == "右美沙芬")
        #expect(dxmBlock.reading == "yeu me so fen" || dxmBlock.reading == "yeu me sa fen")

        #expect(engine.lookup("youmeishaf", limit: 12).candidates.contains { $0.traditionalText == "右美沙芬" })
        #expect(engine.lookup("ymsf", limit: 12).candidates.contains { $0.traditionalText == "右美沙芬" })
        #expect(engine.lookup("erjiashuanggua", limit: 12).candidates.first?.traditionalText == "二甲雙胍")
        #expect(engine.lookup("duiyixiananjifen", limit: 12).candidates.first?.traditionalText == "對乙酰氨基酚")
        #expect(!engine.wuReadingAnnotation(for: "對乙酰氨基酚").isEmpty)
        #expect(engine.lookup("youmeishafenzenmechi", limit: 12).candidates.first?.traditionalText.hasPrefix("右美沙芬") == true)
        #expect(engine.searchLexicon("youmeishafen", limit: 12).contains { $0.text == "右美沙芬" })

        // 未開啟的宗教／電腦領域仍不可見
        #expect(!engine.lookup("sanjieweixin", limit: 12).candidates.contains { $0.traditionalText == "三界唯心" })
        #expect(!engine.lookup("fulei", limit: 12).candidates.contains { $0.traditionalText == "父類" })

        // 3. 同時開啟多個領域詞庫時全部生效；關閉「藥品」後立即撤銷
        var multiOpts = engine.options
        multiOpts.enabledDomains = [.religion, .computing, .scienceTech]
        engine.options = multiOpts

        #expect(!engine.lookup("youmeishafen", limit: 12).candidates.contains { $0.traditionalText == "右美沙芬" })
        #expect(engine.lookup("sanjieweixin", limit: 12).candidates.first?.traditionalText == "三界唯心")
        #expect(engine.lookup("fulei", limit: 12).candidates.contains { $0.traditionalText == "父類" })
        #expect(engine.lookup("qukuailian", limit: 12).candidates.first?.traditionalText == "區塊鏈")
        #expect(engine.lookup("liangzijisuan", limit: 12).candidates.first?.traditionalText == "量子計算")
    }

    @Test func r2WuReadingAnnotationPrefersColloquialPrimaryAndMaxTwoReadings() throws {
        let engine = try #require(NaviLexiconData.makeEngine(options: EngineOptions()) as? NaviLexiconEngine)
        #expect(engine.wuReadingAnnotation(for: "自家") == "zy ka")
        #expect(engine.wuReadingAnnotation(for: "我自家") == "ngu zy ka")
        #expect(engine.wuReadingAnnotation(for: "大家") == "da ka")
        #expect(engine.wuReadingAnnotation(for: "大人") == "du gnin")
    }
}
