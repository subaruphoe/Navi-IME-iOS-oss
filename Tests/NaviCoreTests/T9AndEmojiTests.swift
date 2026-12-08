import CoreGraphics
import Foundation
import Testing
@testable import NaviCore
import NaviLexiconData
@testable import NaviKeyboardUI

struct MicroPosContextTests {
    let engine: NaviLexiconEngine

    init() throws {
        let url = try #require(NaviLexiconData.databaseURL)
        engine = try NaviLexiconEngine(databaseURL: url, t9DatabaseURL: NaviLexiconData.t9DatabaseURL)
    }

    @Test func microPosSlotsFavorAdjectivesAndComplementMarkers() {
        var opts = EngineOptions()
        opts.allowsMandarinPinyin = false
        engine.options = opts

        // 純程度副詞「老」+ 性質形容詞「冷」加分，而「老」+ 純副詞「更」扣分
        let lauEntry = NaviLexiconEngine.Entry(text: "老", simp: "老", reading: "lau", score: 12_000)
        let coldEntry = NaviLexiconEngine.Entry(text: "冷", simp: "冷", reading: "lan", score: 11_000)
        let gengEntry = NaviLexiconEngine.Entry(text: "更", simp: "更", reading: "ken", score: 11_000)
        let adjBonus = engine.contextBonus(prev: lauEntry, curr: coldEntry, spanLength: 1, isStart: false, isEnd: true)
        let advBonus = engine.contextBonus(prev: lauEntry, curr: gengEntry, spanLength: 1, isStart: false, isEnd: true)
        #expect(adjBonus > 2_000)
        #expect(advBonus < 0)

        // 動詞「講」+ 補語標記「得」（非句末）獲得動補槽位加分
        let speakEntry = NaviLexiconEngine.Entry(text: "講", simp: "讲", reading: "kaon", score: 12_000)
        let teqEntry = NaviLexiconEngine.Entry(text: "得", simp: "得", reading: "teq", score: 11_000)
        let compBonus = engine.contextBonus(prev: speakEntry, curr: teqEntry, spanLength: 1, isStart: false, isEnd: false)
        #expect(compBonus >= 2_500)
    }
}

struct T9EngineTests {
    let engine: NaviLexiconEngine

    init() throws {
        let url = try #require(NaviLexiconData.databaseURL)
        var opts = EngineOptions()
        opts.letterLayout = .t9
        engine = try NaviLexiconEngine(databaseURL: url, t9DatabaseURL: NaviLexiconData.t9DatabaseURL, options: opts)
    }

    @Test func basicWugniuT9WordsAndSentences() throws {
        let nonHau = engine.lookup("666428", limit: 15)
        #expect(nonHau.candidates.first?.traditionalText == "儂好")
        #expect(nonHau.preedit == "non hau")

        // 末尾未完前綴補全：6664 (non + h-/g-) 即提前浮現「儂好」
        let partialNonHau = engine.lookup("6664", limit: 15)
        #expect(partialNonHau.candidates.prefix(5).contains { $0.traditionalText == "儂好" })

        // 跨音節長句 Viterbi + 光桿量詞槽位：244786364 (chiq uoe mi → 喫碗…)
        let eatBowl = engine.lookup("244786364", limit: 10)
        #expect(eatBowl.candidates.contains { $0.traditionalText.hasPrefix("喫碗") })

        // 單字口語度校準：98 (yu)「雨」排在純文言「與／於」之前
        let yuCands = engine.lookup("98", limit: 20).candidates
        let rainIdx = try #require(yuCands.firstIndex { $0.traditionalText == "雨" })
        if let literaryIdx = yuCands.firstIndex(where: { $0.traditionalText == "與" }) {
            #expect(rainIdx < literaryIdx)
        }
    }

    @Test func multiSchemeAndCodaSupportInT9() {
        // 1. 吳語協會式 (.yahwe)：nyin (6946) → 人；bah shian (22474426) → 白相
        var yahweOpts = EngineOptions()
        yahweOpts.letterLayout = .t9
        yahweOpts.scheme = .yahwe
        engine.options = yahweOpts
        #expect(engine.candidates(for: "6946", limit: 10).contains { $0.traditionalText == "人" })
        #expect(engine.candidates(for: "22474426", limit: 10).first?.traditionalText == "白相")

        // 2. 錢乃榮方案 (.qianNairong)：shang he (7426443) → 上海；74 首字母簡拼亦含「上海」
        var qianOpts = EngineOptions()
        qianOpts.letterLayout = .t9
        qianOpts.scheme = .qianNairong
        engine.options = qianOpts
        #expect(engine.candidates(for: "7426443", limit: 10).first?.traditionalText == "上海")
        #expect(engine.candidates(for: "74", limit: 30).contains { $0.traditionalText == "上海" })

        // 3. 自訂入聲韻尾 -k 與擦音簡打 tzau (8928 → 早)
        var customOpts = EngineOptions()
        customOpts.letterLayout = .t9
        customOpts.scheme = .wugniu
        customOpts.checkedToneCoda = .k
        customOpts.affricateShorthand = true
        engine.options = customOpts
        #expect(engine.candidates(for: "225", limit: 15).contains { $0.traditionalText == "白" })
        #expect(engine.candidates(for: "8928", limit: 10).contains { $0.traditionalText == "早" })
    }

    @Test func acronymsToneMarkAndSyllableOptions() throws {
        // 2 鍵首字母簡拼：94 (z+h → 上海)、99 (z+z → 謝謝)
        #expect(engine.candidates(for: "94", limit: 30).contains { $0.traditionalText == "上海" })
        #expect(engine.candidates(for: "99", limit: 30).contains { $0.traditionalText == "謝謝" })

        // 陰平聲調鍵 ´：84266´ (tháon → 湯)
        var toneOpts = EngineOptions()
        toneOpts.letterLayout = .t9
        toneOpts.toneKeyEnabled = true
        toneOpts.strictToneInput = true
        engine.options = toneOpts
        let soup = engine.lookup("84266´", limit: 10)
        #expect(soup.candidates.contains { $0.traditionalText == "湯" })
        #expect(soup.preedit?.contains("á") == true)

        // 選讀音列順序：按 64 頂部先列完整 2 鍵音節 (mi, ni, ng)，末尾固定列首鍵單字母 (m, n, o)
        engine.options = {
            var o = EngineOptions()
            o.letterLayout = .t9
            return o
        }()
        let res64 = engine.lookup("64", limit: 10)
        let texts = res64.syllableOptions.map(\.text)
        let miIdx = try #require(texts.firstIndex(of: "mi"))
        let niIdx = try #require(texts.firstIndex(of: "ni"))
        let mIdx = try #require(texts.firstIndex(of: "m"))
        let nIdx = try #require(texts.firstIndex(of: "n"))
        let oIdx = try #require(texts.firstIndex(of: "o"))
        #expect(miIdx < mIdx && niIdx < mIdx)
        #expect(mIdx < nIdx && nIdx < oIdx)
    }

    @Test @MainActor func syllableLockingSelectPinyinCycleAndBackspaceUndo() throws {
        let out = BufferTextOutput()
        let session = InputSession(engine: engine, output: out)
        for d in ["6", "4", "4", "2", "8"] {
            session.typeT9Digit(d)
        }
        #expect(session.rawInput == "64428")
        #expect(!session.syllableOptions.isEmpty)

        // 按「選拼音」循環聚焦並以空白鍵鎖定讀音
        session.toggleOrAdvanceSyllableSelection()
        #expect(session.isSelectingSyllable)
        #expect(session.highlightedSyllableIndex == 0)
        let firstOpt = session.syllableOptions[0]
        session.space()
        #expect(!session.isSelectingSyllable)
        #expect(session.rawInput.hasPrefix("\(firstOpt.text)'"))

        // 緊接按退格鍵：一鍵撤銷讀音鎖定，無損還原為 "64428"
        session.deleteBackward()
        #expect(session.rawInput == "64428")

        // 組字中按確認（Return）：輸出對應拼音字母而非數字 "64428"
        session.returnKey()
        #expect(!out.text.isEmpty)
        #expect(!out.text.contains { ("2"..."9").contains($0) })
    }

    @Test @MainActor func t9UserMemoryCoiningAndCrossModeRecall() throws {
        let mem = UserMemoryStore(defaults: nil)
        var opts = EngineOptions()
        opts.letterLayout = .t9
        let url = try #require(NaviLexiconData.databaseURL)
        let localEngine = try NaviLexiconEngine(databaseURL: url, t9DatabaseURL: NaviLexiconData.t9DatabaseURL, options: opts, memory: mem)
        let out = BufferTextOutput()
        let session = InputSession(engine: localEngine, output: out)

        // 分段選詞自組詞庫外雙字實詞：「燒 + 麵」(728 + 64)
        for d in ["7", "2", "8", "6", "4"] {
            session.typeT9Digit(d)
        }
        let firstSeg = try #require(session.candidates.first { $0.traditionalText == "燒" && $0.matchedInput == "728" })
        session.select(firstSeg)
        let secondSeg = try #require(session.candidates.first { $0.traditionalText == "麵" && $0.matchedInput == "64" })
        session.select(secondSeg)
        #expect(out.text == "燒麵")

        // 再次以九鍵輸入 72864 即置頂召回「燒麵」，且切回 26 鍵輸入 saumi 同樣召回！
        #expect(localEngine.candidates(for: "72864", limit: 5).first?.traditionalText == "燒麵")
        opts.letterLayout = .qwerty
        localEngine.options = opts
        #expect(localEngine.candidates(for: "saumi", limit: 5).first?.traditionalText == "燒麵")
    }
}

struct T9KeyboardLayoutTests {
    @Test @MainActor func compactT9GridHasFiveEqualColumnsDisablesTypoAndReleasesRapidTripleTap() async throws {
        let session = InputSession()
        let model = KeyboardViewModel(session: session, showsNextKeyboardKey: false)
        model.enhancedTypoCorrection = true
        model.letterLayout = .t9
        #expect(model.usesT9Grid)
        // 九鍵模式下停用增強糾錯，但不覆寫原有的 26 鍵偏好
        #expect(!model.effectiveEnhancedTypoCorrection)
        #expect(model.enhancedTypoCorrection)

        var opts = EngineOptions()
        opts.enhancedTypoCorrection = true
        opts.letterLayout = .t9
        #expect(!opts.usesEnhancedTypoCorrection)

        let totalWidth: CGFloat = 402
        let baseTheme = NaviKeyboardTheme.standard
        let theme = baseTheme.applyingT9CompactMetrics()
        #expect(abs(theme.keysAreaHeight - baseTheme.keysAreaHeight) < 0.001)

        let geo = KeyGridGeometry(totalWidth: totalWidth, model: model, theme: theme)
        #expect(geo.rows.count == 4)
        #expect(geo.rows[0].count == 5)
        #expect(geo.rows[1].count == 5)
        #expect(geo.rows[2].count == 5)
        #expect(geo.rows[3].count == 4) // [顏文字, 選拼音, 選定(雙欄), tallReturnBottom]
        #expect(geo.resolver == nil)

        // 原生九鍵比例：全部 5 欄視覺寬度完全相等，且「選定」空白鍵精確等於 2 欄寬 + 1 欄間距
        let col0Width = geo.columns[0][0].visualWidth
        for r in 0..<3 {
            for c in 0..<5 {
                #expect(abs(geo.columns[r][c].visualWidth - col0Width) < 0.01)
            }
        }
        #expect(abs(geo.columns[3][0].visualWidth - col0Width) < 0.01)
        #expect(abs(geo.columns[3][1].visualWidth - col0Width) < 0.01)
        #expect(abs(geo.columns[3][2].visualWidth - (col0Width * 2 + theme.keySpacing)) < 0.01)

        for r in 0..<4 {
            let sumHit = geo.columns[r].map(\.hitWidth).reduce(0, +)
            #expect(abs(sumHit - totalWidth) < 0.01)
        }

        // 點擊第 3 行或第 4 行最右側區域，一律命中 (row: 2, col: 4) 的雙行高「確認」鍵
        let topHalfY = 2.0 * (theme.keyHeight + theme.rowSpacing) + theme.keyHeight * 0.5
        let bottomHalfY = 3.0 * (theme.keyHeight + theme.rowSpacing) + theme.keyHeight * 0.5
        let hitTop = try #require(geo.hitTarget(at: CGPoint(x: totalWidth - 15, y: topHalfY)))
        let hitBottom = try #require(geo.hitTarget(at: CGPoint(x: totalWidth - 15, y: bottomHalfY)))
        #expect(hitTop.row == 2 && hitTop.col == 4 && hitTop.spec.action == .returnKey && hitTop.spec.spansTwoRows)
        #expect(hitBottom.row == 2 && hitBottom.col == 4 && hitBottom.spec.action == .returnKey && hitBottom.spec.spansTwoRows)

        // 連點同一顆按鍵三次（含同幀 <18ms 極速點擊與模擬系統手勢吞掉最後一次 release）：絕不卡在變暗狀態
        let t0 = ProcessInfo.processInfo.systemUptime
        for i in 0..<3 {
            let down = t0 + Double(i) * 0.010
            model.setKeyPressed(row: 1, col: 3, at: down)
            model.setKeyReleased(row: 1, col: 3, at: down + 0.003)
        }
        for _ in 0..<60 where model.pressState(row: 1, col: 3).isPressed {
            try await Task.sleep(for: .milliseconds(15))
            await Task.yield()
        }
        #expect(!model.pressState(row: 1, col: 3).isPressed)

        model.setKeyPressed(row: 1, col: 3, at: ProcessInfo.processInfo.systemUptime - 0.05)
        model.releaseAllNonPendingKeyPressStates()
        #expect(!model.pressState(row: 1, col: 3).isPressed)

        // 點按 ABC 切換至 26 鍵英文並提供「滬」一鍵返回九鍵；iPad 全寬維持 11 鍵佈局
        model.handle(.t9EnglishMode)
        #expect(model.isEnglish)
        #expect(!model.usesT9Grid)
        #expect(model.layout.rows[3].contains { $0.action == .exitEnglishMode })
        model.handle(.exitEnglishMode)
        #expect(!model.isEnglish)
        #expect(model.usesT9Grid)

        model.layoutClass = .padPortrait
        #expect(!model.usesT9Grid)
    }

    @Test @MainActor func t9MaintainsConstantKeyboardHeightPreventsMultiKeyStuckHighlightAndHandlesHostClear() throws {
        let url = try #require(NaviLexiconData.databaseURL)
        var opts = EngineOptions()
        opts.letterLayout = .t9
        let engine = try NaviLexiconEngine(databaseURL: url, t9DatabaseURL: NaviLexiconData.t9DatabaseURL, options: opts)
        let out = BufferTextOutput()
        let session = InputSession(engine: engine, output: out)
        let model = KeyboardViewModel(session: session, showsNextKeyboardKey: false)
        model.feedback = SilentKeyFeedback()
        model.letterLayout = .t9

        let baseTheme = NaviKeyboardTheme.standard
        let theme = baseTheme.applyingT9CompactMetrics()
        let idleHeight = model.preferredHeight(for: baseTheme)
        #expect(idleHeight == theme.height(showingT9Syllables: false))

        // 1. 進入組字後高度精確增加 `t9SyllableBarHeight + 2`，組字期間（含鎖定音節如 8 -> u' -> u'2）全程保持同高不閃跳
        model.handle(.t9Key(digit: "8", letters: "TUV"))
        #expect(model.showsT9SyllableBar)
        let composingHeight = model.preferredHeight(for: baseTheme)
        #expect(abs(composingHeight - (idleHeight + theme.t9SyllableBarHeight + 2)) < 0.001)
        if let firstOpt = session.syllableOptions.first {
            model.selectSyllableOption(firstOpt)
            #expect(session.isComposing)
            #expect(model.showsT9SyllableBar)
            #expect(abs(model.preferredHeight(for: baseTheme) - composingHeight) < 0.001)
            model.handle(.t9Key(digit: "2", letters: "ABC"))
            #expect(abs(model.preferredHeight(for: baseTheme) - composingHeight) < 0.001)
        }

        // 2. 按下第二鍵時，前一顆未收到 release 的按鍵必須立即熄滅（絕不出現 TUV 與 ABC 兩鍵同時卡在 darken 態）
        let t0 = ProcessInfo.processInfo.systemUptime
        model.setKeyPressed(row: 2, col: 2, at: t0) // TUV
        #expect(model.pressState(row: 2, col: 2).isPressed)
        model.setKeyPressed(row: 0, col: 2, at: t0 + 0.035) // ABC
        #expect(!model.pressState(row: 2, col: 2).isPressed)
        #expect(model.pressState(row: 0, col: 2).isPressed)
        model.setKeyReleased(row: 0, col: 2, at: t0 + 0.060)
        #expect(!model.pressState(row: 0, col: 2).isPressed)

        // 3. 組字中按「選定」空白鍵：按下時回傳 false（支援長按滑動移標），抬起時確認上屏，上屏後收起選讀音欄回到閒置高度
        let didCommitOnDown = model.beginSpacePress()
        #expect(!didCommitOnDown)
        #expect(session.isComposing)
        model.endSpacePress()
        #expect(!session.isComposing)
        #expect(!model.showsT9SyllableBar)
        #expect(!model.isTrackpadMode)
        let postCommitHeight = model.preferredHeight(for: baseTheme)
        #expect(abs(postCommitHeight - idleHeight) < 0.001)

        // 4. 臨時切 ABC 英文往返高度保持一致
        model.handle(.t9EnglishMode)
        #expect(abs(model.preferredHeight(for: baseTheme) - theme.totalHeight) < 0.001)
        model.handle(.exitEnglishMode)
        #expect(abs(model.preferredHeight(for: baseTheme) - idleHeight) < 0.001)
        model.handle(.t9Key(digit: "6", letters: "MNO"))
        #expect(abs(model.preferredHeight(for: baseTheme) - (theme.totalHeight + theme.t9SyllableBarHeight + 2)) < 0.001)
        session.reset()

        // 5. 宿主搜尋框點擊「×」外部清空時，組字狀態機立即乾淨退出組字
        model.handle(.t9Key(digit: "8", letters: "TUV"))
        model.handle(.t9Key(digit: "2", letters: "ABC"))
        #expect(session.isComposing)
        session.handleExternalHostClear()
        #expect(!session.isComposing)
        #expect(session.rawInput.isEmpty)
        #expect(session.syllableOptions.isEmpty)
        #expect(session.candidates.isEmpty)
    }

    @Test @MainActor func t9PreeditMatchesKeyCountSyllableLockPreservesMAndRepeatedSeparatorsAppendQuotes() throws {
        let url = try #require(NaviLexiconData.databaseURL)
        var opts = EngineOptions()
        opts.letterLayout = .t9
        let engine = try NaviLexiconEngine(databaseURL: url, t9DatabaseURL: NaviLexiconData.t9DatabaseURL, options: opts)
        let out = BufferTextOutput()
        let session = InputSession(engine: engine, output: out)
        let model = KeyboardViewModel(session: session, showsNextKeyboardKey: false)
        model.feedback = SilentKeyFeedback()
        model.letterLayout = .t9

        // 1. 按一次 MNO（"6"）預編輯只顯示 1 個字母（如 "n"，絕不可根據聯想投射出未敲擊的 "ngu"）；
        //    按兩次（"66"）顯示 2 個字母（"no"），按三次（"666"）顯示 3 個字母（"non"）且首選「儂」
        model.handle(.t9Key(digit: "6", letters: "MNO"))
        #expect(session.preeditReading.count == 1)
        #expect(session.preeditReading != "ngu")
        #expect(out.markedText == session.preeditReading)

        model.handle(.t9Key(digit: "6", letters: "MNO"))
        #expect(session.preeditReading == "no")
        #expect(out.markedText == "no")

        model.handle(.t9Key(digit: "6", letters: "MNO"))
        #expect(session.preeditReading == "non")
        #expect(out.markedText == "non")
        #expect(session.candidates.first?.traditionalText == "儂")

        // 2. 重置後按一次 MNO（"6"），點按「選拼音」輪換時，候選詞與預編輯必須即時跟隨當前高亮拼音刷新（且選讀音列保持不丟失）
        session.reset()
        out.text = ""
        model.handle(.t9Key(digit: "6", letters: "MNO"))
        let fullOptionsCount = session.syllableOptions.count
        #expect(fullOptionsCount >= 3)

        var seenM = false
        for _ in 0..<fullOptionsCount {
            model.handle(.t9SelectSyllable)
            #expect(session.isSelectingSyllable)
            #expect(session.syllableOptions.count == fullOptionsCount)
            let activeOpt = session.syllableOptions[session.highlightedSyllableIndex]
            #expect(session.preeditReading == activeOpt.text)
            #expect(out.markedText == activeOpt.text)
            if activeOpt.text == "m" {
                seenM = true
                let topM = session.candidates.prefix(3).map(\.traditionalText)
                #expect(topM.contains("嘸") || topM.contains("姆"))
                #expect(!topM.contains("儂"))
                break
            } else if activeOpt.text == "n" {
                #expect(session.candidates.prefix(3).contains { $0.traditionalText == "儂" })
            }
        }
        #expect(seenM)

        // 在「選拼音」高亮 "m" 狀態下直接點選候選詞「嘸」，立即完成上屏
        let wuCand = try #require(session.candidates.first { $0.traditionalText == "嘸" || $0.traditionalText == "姆" })
        model.select(wuCand)
        #expect(!session.isComposing)
        #expect(out.text == wuCand.text)

        // 亦可直接點擊頂欄 "m" 鎖定：預編輯保持 "m"（絕不展開為 "meh"）
        session.reset()
        out.text = ""
        model.handle(.t9Key(digit: "6", letters: "MNO"))
        let mOpt = try #require(session.syllableOptions.first { $0.text == "m" })
        model.selectSyllableOption(mOpt)
        #expect(session.rawInput == "m'")
        #expect(session.preeditReading == "m")
        #expect(out.markedText == "m")
        #expect(!session.preeditReading.contains("meh"))
        let topM = session.candidates.prefix(3).map(\.traditionalText)
        #expect(topM.contains("嘸") || topM.contains("姆"))
        #expect(session.candidates.first?.traditionalText != "末")

        // 3. 連點「分隔」鍵（t9SeparatorOrKaomoji / '）：原生行為是連續追加多個 "'"（"66'" -> "66''" -> "66'''"），絕不可直接把第一候選上屏！
        session.reset()
        out.text = ""
        model.handle(.t9Key(digit: "6", letters: "MNO"))
        model.handle(.t9Key(digit: "6", letters: "MNO"))
        #expect(session.isComposing)
        model.handle(.t9SeparatorOrKaomoji)
        #expect(session.isComposing)
        #expect(session.rawInput == "66'")
        #expect(out.text.isEmpty)

        model.handle(.t9SeparatorOrKaomoji)
        #expect(session.isComposing)
        #expect(session.rawInput == "66''")
        #expect(session.preeditReading == "no''")
        #expect(out.text.isEmpty)

        model.handle(.t9SeparatorOrKaomoji)
        #expect(session.isComposing)
        #expect(session.rawInput == "66'''")
        #expect(session.preeditReading == "no'''")
        #expect(out.text.isEmpty)
    }

    @Test @MainActor func t9MandarinReverseLookupFlickCrossAndEmojiCatalogWorkEndToEnd() throws {
        let url = try #require(NaviLexiconData.databaseURL)
        var opts = EngineOptions()
        opts.letterLayout = .t9
        let engine = try NaviLexiconEngine(databaseURL: url, t9DatabaseURL: NaviLexiconData.t9DatabaseURL, options: opts)
        let out = BufferTextOutput()
        let session = InputSession(engine: engine, output: out)
        let model = KeyboardViewModel(session: session, showsNextKeyboardKey: false)
        model.feedback = SilentKeyFeedback()
        model.letterLayout = .t9

        // 1. 普通話反查模式下，九鍵佈局依然保持九鍵（usesT9Grid == true），並支援九鍵漢語拼音查詞與簡拼
        model.toggleMandarinMode()
        model.togglePanel(.dictionary)
        #expect(model.isMandarinMode)
        #expect(model.usesT9Grid)

        // 打 "366494"（dong xi → 東西）
        for digit in ["3", "6", "6", "4", "9", "4"] {
            model.handle(.t9Key(digit: digit, letters: ""))
        }
        #expect(session.candidates.prefix(5).contains { $0.traditionalText == "東西" })
        var reverseOpts = engine.options
        reverseOpts.isMandarinReverseLookup = true
        engine.options = reverseOpts

        // 簡拼 "39"（d x）亦能召回「東西」
        let acronymRes = engine.lookupCandidates("39", limit: 30, alternatives: [:])
        #expect(acronymRes.candidates.contains { $0.traditionalText == "東西" })

        // 退出詞典並切回上海話
        model.togglePanel(.dictionary)
        model.toggleMandarinMode()
        #expect(!model.isMandarinMode)

        // 2. 九鍵標點鍵（t9.1.punct）四向十字滑動（左 `，`、上 `。`、右 `？`、下 `！`）與字母鍵（ABC–WXYZ）三向／四向滑動
        let punctKey = try #require(model.layout.rows[0].first { $0.id == "t9.1.punct" })
        let cross = try #require(punctKey.flickCross)
        #expect(cross.symbol(for: .center) == "，")
        #expect(cross.symbol(for: .left) == "，")
        #expect(cross.symbol(for: .up) == "。")
        #expect(cross.symbol(for: .right) == "？")
        #expect(cross.symbol(for: .down) == "！")

        let defKey = try #require(model.layout.rows[0].first { $0.id == "t9.3" })
        let defCross = try #require(defKey.flickCross)
        #expect(defCross.symbol(for: .center) == nil)
        #expect(defCross.symbol(for: .left) == "d" && defCross.displaySymbol(for: .left) == "D")
        #expect(defCross.symbol(for: .up) == "e" && defCross.displaySymbol(for: .up) == "E")
        #expect(defCross.symbol(for: .right) == "f" && defCross.displaySymbol(for: .right) == "F")
        #expect(defCross.symbol(for: .down) == nil)

        let wxyzKey = try #require(model.layout.rows[2].first { $0.id == "t9.9" })
        let wxyzCross = try #require(wxyzKey.flickCross)
        #expect(wxyzCross.symbol(for: .left) == "w" && wxyzCross.displaySymbol(for: .left) == "W")
        #expect(wxyzCross.symbol(for: .up) == "x" && wxyzCross.displaySymbol(for: .up) == "X")
        #expect(wxyzCross.symbol(for: .right) == "y" && wxyzCross.displaySymbol(for: .right) == "Y")
        #expect(wxyzCross.symbol(for: .down) == "z" && wxyzCross.displaySymbol(for: .down) == "Z")

        // DEF 鍵短按（.center）照常輸入九鍵數字 "3" 進入組字；上滑（.up）則直接輸出英文字母 "e"
        out.text = ""
        session.reset()
        model.beginFlickCrossKeyPress(spec: defCross, primaryAction: defKey.action, row: 0, col: 3, visualMinX: 243, visualWidth: 72)
        model.endFlickCrossKeyPress()
        #expect(session.rawInput == "3")
        session.reset()

        model.beginFlickCrossKeyPress(spec: defCross, primaryAction: defKey.action, row: 0, col: 3, visualMinX: 243, visualWidth: 72)
        model.updateFlickCrossDirection(.down, isLongPressed: false) // 3 字母鍵無下方向，保持 .center
        #expect(model.t9FlickPopup == nil)
        model.updateFlickCrossDirection(.up, isLongPressed: false)
        #expect(model.t9FlickPopup?.mode == .directional(.up))
        model.endFlickCrossKeyPress()
        #expect(!session.isComposing)
        #expect(out.text == "e")

        out.text = ""
        for digit in ["6", "6", "6", "4", "2", "8"] { // non hau -> 儂好
            model.handle(.t9Key(digit: digit, letters: ""))
        }
        #expect(session.candidates.first?.traditionalText == "儂好")
        model.beginFlickCrossKeyPress(spec: cross, primaryAction: punctKey.action, row: 0, col: 1, visualMinX: 80, visualWidth: 70)
        model.updateFlickCrossDirection(.down, isLongPressed: false)
        #expect(model.t9FlickPopup?.mode == .directional(.down))
        model.endFlickCrossKeyPress()
        #expect(model.t9FlickPopup == nil)
        #expect(!session.isComposing)
        #expect(out.text == "儂好！")

        // 3. 靜態 Emoji 目錄、上方跟隨式膚色變體氣泡座標、以及 Emoji 面板連續刪除不退回主鍵盤
        #expect(EmojiCategoryID.people.titleKey == "笑面孔搭人")
        #expect(NaviI18n.text("笑面孔搭人", script: .traditional) == "笑面孔搭人")
        #expect(NaviI18n.text("笑面孔搭人", script: .simplified) == "笑面孔搭人")
        let catalog = EmojiCatalog.shared
        #expect(!catalog.emojis(for: .recents).isEmpty)
        for cat in EmojiCategoryID.allCases where cat != .recents {
            #expect(!catalog.emojis(for: cat).isEmpty)
        }
        let waveChoices = catalog.skinToneChoices(for: "👋")
        #expect(waveChoices.count == 6)

        // 驗證第 0 列至第 4 列、左／中／右邊緣的 Emoji 膚色氣泡永遠出現在被按壓格正上方且完整落於容器內
        for row in 0..<5 {
            let cellY = CGFloat(48 + row * 39)
            for colX in [CGFloat(10), CGFloat(175), CGFloat(345)] {
                let cellRect = CGRect(x: colX, y: cellY, width: 41, height: 37)
                let geom = EmojiSkinTonePopoverGeometry.compute(
                    cellRectInContainer: cellRect,
                    containerWidth: 393,
                    choiceCount: 6,
                    initialIndex: 0
                )
                #expect(geom.frame.minY >= 0)
                #expect(geom.frame.maxY <= cellRect.minY)
                #expect(geom.frame.minX >= 6 && geom.frame.maxX <= 387)
                #expect(geom.slotFrames.count == 6)
                #expect(!geom.dividerFrame.isEmpty)
                for slotIdx in 0..<6 {
                    let pt = CGPoint(x: geom.frame.minX + geom.slotFrames[slotIdx].midX, y: geom.frame.midY)
                    #expect(geom.slotIndex(forContainerPoint: pt, pressedCellMaxY: cellRect.maxY) == slotIdx)
                }
            }
        }

        let baseTheme = NaviKeyboardTheme.standard
        let beforeEmojiH = model.preferredHeight(for: baseTheme)
        model.handle(.emojiKeyboard)
        #expect(model.activePanel == .emoji)
        #expect(abs(model.preferredHeight(for: baseTheme) - beforeEmojiH) < 0.001)

        // Emoji 面板內單擊與按住連續刪除：必須保持在 .emoji 面板內，絕不退回主鍵盤
        out.text = "😀👍🎉"
        model.handle(.delete)
        #expect(model.activePanel == .emoji)
        #expect(out.text == "😀👍")
        #expect(model.performRepeatDelete())
        #expect(model.activePanel == .emoji)
        #expect(out.text == "😀")
        #expect(model.performRepeatDelete())
        #expect(model.activePanel == .emoji)
        #expect(out.text.isEmpty)

        model.closeEmojiKeyboard()
        #expect(model.activePanel == nil)
    }
}
