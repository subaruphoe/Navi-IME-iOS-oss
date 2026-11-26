import CoreGraphics
import Foundation
import Testing
@testable import NaviCore
@testable import NaviKeyboardUI
import NaviLexiconData

@MainActor
struct ToneInputTests {
    @Test func layoutAddsToneKeyRightOfSpaceAndShrinksSpacebar() throws {
        for layoutClass in [KeyboardLayoutClass.compact, .padPortrait, .padLandscape] {
            let withoutTone = KeyboardLayout.make(
                mode: .letters,
                showsNextKeyboardKey: true,
                letters: .qwerty,
                isEnglish: false,
                showsToneKey: false,
                layoutClass: layoutClass
            )
            let withTone = KeyboardLayout.make(
                mode: .letters,
                showsNextKeyboardKey: true,
                letters: .qwerty,
                isEnglish: false,
                showsToneKey: true,
                layoutClass: layoutClass
            )
            let bottomWithout = try #require(withoutTone.rows.last)
            let bottomWith = try #require(withTone.rows.last)
            #expect(!bottomWithout.contains { $0.action == .character("´") })

            let spaceIndex = try #require(bottomWith.firstIndex { $0.action == .space })
            #expect(spaceIndex + 1 < bottomWith.count)
            let toneSpec = bottomWith[spaceIndex + 1]
            #expect(toneSpec.action == .character("´"))
            #expect(toneSpec.width == .units(1.0))

            let theme = NaviKeyboardTheme.theme(for: .system, layoutClass: layoutClass)
            let totalWidth: CGFloat = layoutClass == .compact ? 393 : (layoutClass == .padPortrait ? 834 : 1194)
            let metrics = KeyMetrics(totalWidth: totalWidth, theme: theme)
            let widthsWithout = metrics.widths(for: bottomWithout)
            let widthsWith = metrics.widths(for: bottomWith)
            let spaceIndexWithout = try #require(bottomWithout.firstIndex { $0.action == .space })
            let toneWidth = widthsWith[spaceIndex + 1]
            #expect(abs(toneWidth - metrics.unit) < 0.01)
            #expect(widthsWith[spaceIndex] < widthsWithout[spaceIndexWithout])

            // 英文與數字頁不顯示聲調撳鈕
            let englishBottom = try #require(KeyboardLayout.make(
                mode: .letters,
                showsNextKeyboardKey: true,
                isEnglish: true,
                showsToneKey: true,
                layoutClass: layoutClass
            ).rows.last)
            #expect(!englishBottom.contains { $0.action == .character("´") })

            let numbersBottom = try #require(KeyboardLayout.make(
                mode: .numbers,
                showsNextKeyboardKey: true,
                isEnglish: false,
                showsToneKey: true,
                layoutClass: layoutClass
            ).rows.last)
            #expect(!numbersBottom.contains { $0.action == .character("´") })
        }
    }

    @Test func preeditAndRawReturnCommitPlaceAcuteAccentOnMainVowel() throws {
        #expect(Wugniu.applyAcuteAccent("thaon") == "tháon")
        #expect(Wugniu.applyAcuteAccent("ciau") == "ciáu")
        #expect(Wugniu.applyAcuteAccent("kuoe") == "kuóe")
        #expect(Wugniu.applyAcuteAccent("sy") == "sý")
        #expect(Wugniu.applyAcuteAccent("ve") == "vé")
        #expect(Wugniu.formatRawInputWithTone("thaon´") == "tháon")
        #expect(Wugniu.formatRawInputWithTone("lau´sy´") == "láusý")

        let url = try #require(NaviLexiconData.databaseURL)
        var options = EngineOptions()
        options.toneKeyEnabled = true
        let engine = try NaviLexiconEngine(databaseURL: url, options: options)
        let output = BufferTextOutput()
        let session = InputSession(engine: engine, output: output)

        for ch in "thaon" { session.type(String(ch)) }
        session.type("´")
        #expect(session.rawInput == "thaon´")
        #expect(session.preeditReading == "tháon")
        #expect(output.markedText == "tháon")

        session.returnKey()
        #expect(output.text == "tháon")
        #expect(output.markedText.isEmpty)

        // 多音節帶重音預編輯顯示
        for ch in "lau" { session.type(String(ch)) }
        session.type("´")
        for ch in "sy" { session.type(String(ch)) }
        session.type("´")
        #expect(session.preeditReading == "láu sý")
    }

    @Test func optionalAndStrictToneInputFilterSingleAndMultiCharWordsAccurately() throws {
        let url = try #require(NaviLexiconData.databaseURL)
        var options = EngineOptions()
        options.allowsMandarinPinyin = false
        options.enhancedTypoCorrection = false
        options.accent = .newStyle
        options.toneKeyEnabled = true
        options.strictToneInput = false
        let engine = try NaviLexiconEngine(databaseURL: url, options: options)

        // 1. 非強制模式：不打 ´ 時陰平與非陰平皆出；打 ´ 時只出陰平
        let thaonAll = engine.candidates(for: "thaon", limit: 100).map(\.text)
        #expect(thaonAll.contains("湯") && thaonAll.contains("燙"))
        let thaonTone1 = engine.candidates(for: "thaon´", limit: 100).map(\.text)
        #expect(thaonTone1.contains("湯"))
        #expect(!thaonTone1.contains("燙") && !thaonTone1.contains("躺"))

        // 2. 「老師 lhau sý」詞組標陰平，但「老」單字不擴散 lhau 陰平
        let lausyTone1 = engine.candidates(for: "lau´sy´", limit: 50).map(\.text)
        #expect(lausyTone1.contains("老師"))
        let lauSingleTone1 = engine.candidates(for: "lau´", limit: 100).map(\.text)
        #expect(!lauSingleTone1.contains("老"))

        // 3. 濁音陰平與雙讀字（「囡 nhoe/noe」「旛 ve1/ve/fé」「看 khoe/khóe」）
        #expect(engine.candidates(for: "noe´", limit: 80).contains { $0.text == "囡" })
        #expect(engine.candidates(for: "ve´", limit: 80).contains { $0.text == "旛" })
        #expect(engine.candidates(for: "fe´", limit: 80).contains { $0.text == "旛" })

        // 4. 開啟「強制打聲調」：純陰平字詞必須按 ´，非陰平字不按 ´，雙調字兩邊皆通
        options.strictToneInput = true
        engine.options = options

        let strictThaonUnmarked = engine.candidates(for: "thaon", limit: 100).map(\.text)
        #expect(!strictThaonUnmarked.contains("湯"))
        #expect(strictThaonUnmarked.contains("燙"))

        let strictThaonMarked = engine.candidates(for: "thaon´", limit: 100).map(\.text)
        #expect(strictThaonMarked.contains("湯"))
        #expect(!strictThaonMarked.contains("燙"))

        // 雙調字「看」「囡」「旛」在強制模式下打與不打 ´ 都能出對應調類讀音
        #expect(engine.candidates(for: "khoe", limit: 100).contains { $0.text == "看" })
        #expect(engine.candidates(for: "khoe´", limit: 100).contains { $0.text == "看" })
        #expect(engine.candidates(for: "noe", limit: 100).contains { $0.text == "囡" })
        #expect(engine.candidates(for: "noe´", limit: 100).contains { $0.text == "囡" })
        #expect(engine.candidates(for: "ve", limit: 100).contains { $0.text == "旛" })
        #expect(engine.candidates(for: "ve´", limit: 100).contains { $0.text == "旛" })

        // 入聲字（如「摸 moq」「捏 gniq」）即使 yahwe 上游記 mh-/nh- 亦屬陰入而非陰平，強制模式下無需打 ´
        #expect(engine.candidates(for: "moq", limit: 80).contains { $0.text == "摸" })

        // 多字詞陰平標記（「生氣 sán chi」）
        #expect(!engine.candidates(for: "saonchi", limit: 80).contains { $0.text == "生氣" })
        let lookup = engine.lookupCandidates("saon´chi", limit: 80, alternatives: [:])
        #expect(lookup.candidates.contains { $0.text == "生氣" })
    }

    @Test func dictionaryDisplaysAccentedReadingsAndSupportsPreciseToneSearch() throws {
        #expect(NaviI18n.text("儂好撳「´」來指定陰平調个字。", script: .simplified) == "侬好揿「´」来指定阴平调个字。")

        let url = try #require(NaviLexiconData.databaseURL)
        var options = EngineOptions()
        options.accent = .newStyle
        options.toneKeyEnabled = false
        let engine = try NaviLexiconEngine(databaseURL: url, options: options)

        // 未開啟「聲調撳鈕」時，詞典預設顯示不帶重音的拼音
        let soupPlain = engine.searchLexicon("湯", limit: 20)
        #expect(soupPlain.contains { $0.text == "湯" && $0.reading == "thaon" })

        // 開啟「聲調撳鈕」後，詞典（含漢字查音、普通拼音查詞、雙調字與反查注音）顯示帶重音的陰平拼音
        options.toneKeyEnabled = true
        engine.options = options

        let soupAccented = engine.searchLexicon("湯", limit: 20)
        #expect(soupAccented.contains { $0.text == "湯" && $0.reading == "tháon" })

        let teacherAccented = engine.searchLexicon("老師", limit: 20)
        #expect(teacherAccented.contains { $0.text == "老師" && $0.reading == "láu sý" })

        // 同音雙調字「看」在未限定聲調時同時展示非陰平與陰平兩讀
        let lookBoth = engine.searchLexicon("看", limit: 20).filter { $0.text == "看" }.map(\.reading)
        #expect(lookBoth.contains("khoe") && lookBoth.contains("khóe"))

        // 精準聲調搜尋（同時支援 `thaon´` 與預組重音 `tháon`、多音節 `láu sý` / `lausý` / `sáonchi`）
        for q in ["thaon´", "tháon"] {
            let hits = engine.searchLexicon(q, limit: 80)
            #expect(hits.contains { $0.text == "湯" && $0.reading == "tháon" }, "\(q)")
            #expect(!hits.contains { $0.text == "燙" || $0.text == "躺" }, "\(q)")
            #expect(hits.contains { $0.text.count >= 2 && $0.reading.hasPrefix("tháon ") }, "\(q)")
            #expect(!hits.contains { $0.text == "燙傷" }, "\(q)")
        }

        let lookTone1Only = engine.searchLexicon("khóe", limit: 40).filter { $0.text == "看" }.map(\.reading)
        #expect(lookTone1Only == ["khóe"])

        for q in ["lau´sy´", "láu sý", "lausý"] {
            let hits = engine.searchLexicon(q, limit: 40)
            #expect(hits.contains { $0.text == "老師" && $0.reading == "láu sý" }, "\(q)")
        }

        for q in ["saon´chi", "sáonchi", "sáon chi"] {
            let hits = engine.searchLexicon(q, limit: 40)
            #expect(hits.contains { $0.text == "生氣" && $0.reading == "sán chi" }, "\(q)")
        }

        // 鍵盤內建詞典速查面板按「´」即時顯示重音並精準過濾
        let session = InputSession(engine: engine, output: BufferTextOutput())
        let model = KeyboardViewModel(session: session)
        model.feedback = SilentKeyFeedback()
        model.toneKeyEnabled = true
        model.togglePanel(.dictionary)
        model.setDictionaryQuery("")
        for ch in "thaon" { model.handle(.character(String(ch))) }
        model.handle(.character("´"))
        #expect(model.dictionaryQuery == "thaon´")
        #expect(model.formattedDictionaryQuery == "tháon")
        #expect(model.dictionaryResults.contains { $0.text == "湯" && $0.reading == "tháon" })
        #expect(!model.dictionaryResults.contains { $0.text == "燙" })
    }
}
