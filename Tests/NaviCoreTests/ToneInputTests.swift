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
        #expect(session.rawInput == "thaon´")
        #expect(model.dictionaryMarkedText == "tháon")
        #expect(model.dictionaryResults.contains { $0.text == "湯" && $0.reading == "tháon" })
        #expect(!model.dictionaryResults.contains { $0.text == "燙" })
        model.handle(.returnKey)
        #expect(model.dictionaryQuery == "tháon")
        #expect(model.formattedDictionaryQuery == "tháon")
        #expect(model.dictionaryResults.contains { $0.text == "湯" && $0.reading == "tháon" })
    }

    @Test func sonorantDevoicingAndRestoredGnieWordsWorkAcrossSchemesAndT9() throws {
        let url = try #require(NaviLexiconData.databaseURL)
        let t9URL = try #require(NaviLexiconData.t9DatabaseURL)

        var unmerged = AccentOptions.middleStyle
        unmerged.mergesIeI = false

        // 1. 吳語學堂方案（區分 -ie/-i 與新派合流 -i，未開聲調撳鈕）
        var options = EngineOptions()
        options.allowsMandarinPinyin = false
        options.enhancedTypoCorrection = false
        options.toneKeyEnabled = false
        options.scheme = .wugniu
        options.accent = unmerged
        let engine = try NaviLexiconEngine(databaseURL: url, options: options)

        let gnie = engine.candidates(for: "gnie", limit: 80).map(\.text)
        for target in ["捻", "粘", "拈", "研", "年"] {
            #expect(gnie.contains(target), "gnie 應出 \(target)")
        }
        let knie = engine.candidates(for: "knie", limit: 80).map(\.text)
        for target in ["捻", "粘", "拈", "研"] {
            #expect(knie.contains(target), "knie 應出陰平 \(target)")
        }
        for yangOnly in ["年", "嚴", "念", "驗"] {
            #expect(!knie.contains(yangOnly), "knie 不應出純陽調 \(yangOnly)")
        }
        #expect(engine.candidates(for: "gniecieu", limit: 20).contains { $0.text == "研究" })
        #expect(engine.candidates(for: "kniecieu", limit: 20).contains { $0.text == "研究" })
        #expect(engine.candidates(for: "tsoe", limit: 40).contains { $0.text == "粘" })
        #expect(engine.candidates(for: "tsoethiq", limit: 20).contains { $0.text == "粘貼" })

        options.accent = .newStyle
        engine.options = options
        #expect(engine.candidates(for: "gni", limit: 80).contains { $0.text == "捻" })
        #expect(engine.candidates(for: "gni", limit: 80).contains { $0.text == "粘" })
        let kni = engine.candidates(for: "kni", limit: 80).map(\.text)
        #expect(kni.contains("捻") && kni.contains("粘") && kni.contains("研"))
        #expect(!kni.contains("泥") && !kni.contains("年") && !kni.contains("二"))
        #expect(engine.candidates(for: "gnicieu", limit: 20).contains { $0.text == "研究" })
        #expect(engine.candidates(for: "knicieu", limit: 20).contains { $0.text == "研究" })

        // 2. 吳語協會式方案（nyie / nhie、nyiecieu / nhiecieu，且 ngh / nk 未規定不派生）
        options.scheme = .yahwe
        options.accent = unmerged
        engine.options = options

        let nyie = engine.candidates(for: "nyie", limit: 80).map(\.text)
        for target in ["捻", "粘", "拈", "研", "年"] {
            #expect(nyie.contains(target), "協會 nyie 應出 \(target)")
        }
        let nhie = engine.candidates(for: "nhie", limit: 80).map(\.text)
        for target in ["捻", "粘", "拈", "研"] {
            #expect(nhie.contains(target), "協會 nhie 應出陰平 \(target)")
        }
        for yangOnly in ["年", "嚴", "念", "驗"] {
            #expect(!nhie.contains(yangOnly), "協會 nhie 不應出純陽調 \(yangOnly)")
        }
        #expect(engine.candidates(for: "nyiecieu", limit: 20).contains { $0.text == "研究" })
        #expect(engine.candidates(for: "nhiecieu", limit: 20).contains { $0.text == "研究" })
        for unprescribed in ["nk", "nku", "ngh", "nhg", "nhgu"] {
            #expect(engine.preeditDisplay(for: unprescribed).contains(" "), "協會未規定 \(unprescribed) 應拆開分詞")
            #expect(!engine.candidates(for: unprescribed, limit: 20).contains {
                $0.matchedInput == unprescribed && $0.text.count == 1
            }, "協會未規定 \(unprescribed)")
        }

        // 3. 錢乃榮方案（nie / niejiu）
        options.scheme = .qianNairong
        options.accent = unmerged
        engine.options = options
        let qianNie = engine.candidates(for: "nie", limit: 80).map(\.text)
        for target in ["捻", "粘", "拈", "研"] {
            #expect(qianNie.contains(target), "錢拼 nie 應出 \(target)")
        }
        #expect(engine.candidates(for: "niejiu", limit: 20).contains { $0.text == "研究" })

        // 4. 九鍵（T9）下 捻、粘、研究 與自成音節 mh / nh
        var t9Opts = EngineOptions()
        t9Opts.letterLayout = .t9
        t9Opts.allowsMandarinPinyin = false
        t9Opts.accent = unmerged
        let t9Engine = try NaviLexiconEngine(databaseURL: url, t9DatabaseURL: t9URL, options: t9Opts)

        let t9Gnie = t9Engine.candidates(for: "4643", limit: 80).map(\.text)
        #expect(t9Gnie.contains("捻") && t9Gnie.contains("粘") && t9Gnie.contains("研"))
        #expect(t9Engine.candidates(for: "46432438", limit: 20).contains { $0.text == "研究" })

        t9Opts.accent = .newStyle
        t9Opts.toneKeyEnabled = true
        t9Engine.options = t9Opts
        #expect(t9Engine.candidates(for: "464", limit: 250).contains { $0.text == "捻" })
        #expect(t9Engine.candidates(for: "gni'", limit: 80).contains { $0.text == "捻" })
        #expect(t9Engine.candidates(for: "4642438", limit: 20).contains { $0.text == "研究" })

        let t9Session = InputSession(engine: t9Engine, output: BufferTextOutput())
        t9Session.typeT9Digit("6")
        t9Session.typeT9Digit("4")
        let t9Syllables64 = t9Session.syllableOptions.map(\.text)
        #expect(t9Syllables64.contains("mh") && t9Syllables64.contains("nh"))
        let t9LockedNh = t9Engine.candidates(for: "nh'", limit: 20).map(\.text)
        #expect(t9LockedNh.contains("嗯") && t9LockedNh.contains("唔"))
        #expect(!t9LockedNh.contains("俉") && !t9LockedNh.contains("爾"))
    }

    @Test func sonorantDevoicingHonorsToneKeySwitchAndMatchesAcuteToneInput() throws {
        #expect(
            NaviI18n.text("開啓聲調撳鈕之後，弗好再用 mh- / nh- / lh- 打次濁轉清个字，假使要指定，儂需要撳聲調撳鈕。", script: .simplified)
                == "开启声调揿钮之后，弗好再用 mh- / nh- / lh- 打次浊转清个字，假使要指定，侬需要揿声调揿钮。"
        )

        let url = try #require(NaviLexiconData.databaseURL)
        var unmerged = AccentOptions.middleStyle
        unmerged.mergesIeI = false

        var options = EngineOptions()
        options.allowsMandarinPinyin = false
        options.enhancedTypoCorrection = false
        options.scheme = .wugniu
        options.accent = unmerged
        options.toneKeyEnabled = false
        let engine = try NaviLexiconEngine(databaseURL: url, options: options)

        // 1. 未開啟「聲調撳鈕」：miau 正常候選不變，mhiau 只出陰平字；nh / mh / nk / lheq / lh 指定清調
        let miauAll = engine.candidates(for: "miau", limit: 60).map(\.text)
        #expect(miauAll.contains("瞄") && miauAll.contains("苗") && miauAll.contains("秒") && miauAll.contains("妙"))

        let mhiauDevoiced = engine.candidates(for: "mhiau", limit: 60).map(\.text)
        #expect(mhiauDevoiced.contains("瞄") && mhiauDevoiced.contains("喵"))
        #expect(!mhiauDevoiced.contains("苗") && !mhiauDevoiced.contains("秒") && !mhiauDevoiced.contains("妙"))

        let knieDevoiced = engine.candidates(for: "knie", limit: 60).map(\.text)
        #expect(knieDevoiced.contains("捻") && knieDevoiced.contains("粘"))

        let nhOff = engine.candidates(for: "nh", limit: 20).map(\.text)
        #expect(nhOff.contains("嗯") && nhOff.contains("唔") && nhOff.contains("儂好"))
        #expect(!nhOff.contains("俉") && !nhOff.contains("爾"))

        let nkOff = engine.candidates(for: "nk", limit: 20).map(\.text)
        #expect(nkOff.contains("嗯"))
        #expect(!nkOff.contains("唔") && !nkOff.contains("五") && !nkOff.contains("魚"))

        let lheqOff = engine.candidates(for: "lheq", limit: 20).map(\.text)
        #expect(lheqOff.contains("了"))
        #expect(!lheqOff.contains("勒"))

        let lhSingle = engine.candidates(for: "lh", limit: 20).map(\.text)
        #expect(lhSingle.contains("了") && lhSingle.contains("拉"))

        // 2. 開啟「聲調撳鈕」：不再接受所有非自成音節次濁轉清打法，預編輯按普通不合法輸入自然拆開（如 mha → m ha、mhiau → mh iau、lha → l ha），保留 miau 與 miáu（miau´），且自成音節 mh / nh 依然接受
        options.toneKeyEnabled = true
        options.strictToneInput = false
        engine.options = options

        #expect(engine.preeditDisplay(for: "mha") == "m ha")
        #expect(engine.preeditDisplay(for: "mhiau") == "mh iau")
        #expect(engine.preeditDisplay(for: "nhau") == "n hau")
        #expect(engine.preeditDisplay(for: "lha") == "l ha")
        #expect(engine.preeditDisplay(for: "lheq") == "l heq")
        #expect(engine.preeditDisplay(for: "lh") == "l h")
        #expect(engine.preeditDisplay(for: "nk") == "n k")
        #expect(engine.preeditDisplay(for: "nku") == "n ku")
        #expect(engine.preeditDisplay(for: "knie").contains(" "))
        #expect(engine.preeditDisplay(for: "nhie").contains(" "))

        for rejected in ["mha", "mhiau", "knie", "nhie", "lha", "lheq", "nk", "nku", "nhau", "lh"] {
            let cands = engine.candidates(for: rejected, limit: 30)
            #expect(
                !cands.contains { $0.matchedInput == rejected && $0.text.count == 1 },
                "開啟聲調撳鈕後 \(rejected) 不應作為單音節出字，實際得到 \(cands.map { "\($0.text)(\($0.matchedInput))" })"
            )
        }
        let mhiauBroken = engine.candidates(for: "mhiau", limit: 30)
        let mhiauBrokenTexts = mhiauBroken.map(\.text)
        #expect(!mhiauBrokenTexts.contains("瞄") && !mhiauBrokenTexts.contains("喵") && !mhiauBrokenTexts.contains("苗"))
        #expect(!mhiauBroken.contains { $0.matchedInput == "mh" && $0.text == "嘸" })

        // miau 正常候選不變
        let miauWithToneKey = engine.candidates(for: "miau", limit: 60).map(\.text)
        #expect(Set(miauWithToneKey) == Set(miauAll))
        #expect(miauWithToneKey.prefix(20) == miauAll.prefix(20))

        // miau´（miáu）與未開聲調撳鈕時的 mhiau 候選字集一致
        let miauAcute = engine.candidates(for: "miau´", limit: 60).map(\.text)
        #expect(miauAcute == mhiauDevoiced)

        let gnieAcute = engine.candidates(for: "gnie´", limit: 60).map(\.text)
        #expect(gnieAcute == knieDevoiced)
        #expect(engine.candidates(for: "gnie´cieu", limit: 20).contains { $0.text == "研究" })

        // 自成音節 mh / nh 在開啟聲調撳鈕（含強制打聲調）後依然接受，且與 nh´ 一致只出陰平
        for strict in [false, true] {
            options.strictToneInput = strict
            engine.options = options

            let mhOn = engine.candidates(for: "mh", limit: 15).map(\.text)
            #expect(mhOn.contains("姆") && !mhOn.contains("嘸"))

            let nhOn = engine.candidates(for: "nh", limit: 15).map(\.text)
            let nhAcute = engine.candidates(for: "nh´", limit: 15).map(\.text)
            #expect(nhOn.contains("嗯") && nhOn.contains("唔"))
            #expect(!nhOn.contains("俉") && !nhOn.contains("爾"))
            #expect(nhOn.filter { $0.count == 1 } == nhAcute.filter { $0.count == 1 })
        }

        // 協會式開啟聲調撳鈕同樣拆開 mha / mhiau / nhie / lheh，不作單音節出字，保留自成音節 mh / nh
        options.scheme = .yahwe
        options.strictToneInput = false
        engine.options = options
        for rejected in ["mha", "mhiau", "nhie", "lheh", "lha"] {
            #expect(engine.preeditDisplay(for: rejected).contains(" "), "協會開啟聲調撳鈕後 \(rejected) 應拆開分詞")
            let cands = engine.candidates(for: rejected, limit: 30)
            #expect(!cands.contains { $0.matchedInput == rejected && $0.text.count == 1 }, "協會開啟聲調撳鈕後應拒絕單音節 \(rejected)")
        }
        #expect(engine.candidates(for: "mh", limit: 15).contains { $0.text == "姆" })
        #expect(engine.candidates(for: "nh", limit: 15).contains { $0.text == "嗯" })
    }
}
