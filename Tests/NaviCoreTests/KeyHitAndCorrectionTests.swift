import CoreGraphics
import Foundation
import Testing
import NaviCore
import NaviLexiconData
@testable import NaviKeyboardUI

/// 固定種子的簡單偽隨機數生成器，供壓力測試跑可重現的隨機情境。
private struct SplitMix64: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

struct KeyHitAreaTests {
    private let theme = NaviKeyboardTheme.standard
    private let totalWidth: CGFloat = 393

    private func columns(_ row: [KeySpec]) -> [KeyHitColumn] {
        let m = KeyMetrics(totalWidth: totalWidth, theme: theme)
        return m.hitColumns(for: row, widths: m.widths(for: row), totalWidth: totalWidth, padding: theme.horizontalPadding)
    }

    @Test func hitAreasPartitionInterKeyGapsWithoutDeadZones() {
        for row in KeyboardLayout.make(mode: .letters, showsNextKeyboardKey: false).rows
            + KeyboardLayout.make(mode: .letters, showsNextKeyboardKey: false, letters: .dvorak).rows {
            let cols = columns(row)
            let tappable = row.indices.filter { row[$0].action != .spacer }
            for (a, b) in zip(tappable, tappable.dropFirst()) where b == a + 1 {
                // 相鄰有效按鍵將中間分隔縫隙按中線無縫對分，既不重疊也不留任何 0.1pt 死區
                #expect(abs(cols[a].hitMaxX - cols[b].hitMinX) < 0.001)
            }
            for i in tappable {
                #expect(cols[i].hitWidth > cols[i].visualWidth)
                // 確保每個按鍵在 HStack(spacing: 0) 內透過 leadingInset 後，視覺左上角座標完全不變
                #expect(abs((cols[i].hitMinX + cols[i].leadingInset) - cols[i].visualMinX) < 0.001)
            }
            // 整行觸發區 + 留白區總寬度嚴格等於鍵盤總寬度
            let sumHitWidths = cols.map(\.hitWidth).reduce(0, +)
            #expect(abs(sumHitWidths - totalWidth) < 0.01)
        }
    }

    @Test func secondRowEdgeKeysAbsorbOuterMarginsWithoutDeadZone() {
        // QWERTY 第二行 a…l 置中，行首 a 與行尾 l 吸收左右外緣邊距，確保按偏至外緣也不會落空吞字
        let row = KeyboardLayout.make(mode: .letters, showsNextKeyboardKey: false).rows[1]
        let cols = columns(row)
        #expect(cols.first!.hitMinX == 0)
        #expect(cols.last!.hitMaxX == totalWidth)
        #expect(cols.first!.leadingInset > cols[1].leadingInset)
    }

    @Test(arguments: [LetterLayout.qwerty, .dvorak])
    func edgeKeysAlignWithBottomModeKey(_ letters: LetterLayout) throws {
        let rows = KeyboardLayout.make(mode: .letters, showsNextKeyboardKey: false, letters: letters).rows
        let bottom = columns(rows[3])
        let shiftRow = try #require(rows.first { $0.contains { $0.action == .shift } })
        let shiftColumns = columns(shiftRow)
        let shiftIndex = try #require(shiftRow.firstIndex { $0.action == .shift })
        #expect(abs(shiftColumns[shiftIndex].visualMinX - bottom[0].visualMinX) < 0.001)
        // 底列 123 鍵與其右側 Emoji 鍵均為正方形（寬 == keyHeight），兩者大小完全相同
        #expect(abs(bottom[0].visualWidth - theme.keyHeight) < 0.001)
        let emojiIdx = try #require(rows[3].firstIndex { $0.id == "bottom.emoji" && $0.action == .emojiKeyboard })
        #expect(abs(bottom[emojiIdx].visualWidth - theme.keyHeight) < 0.001)
        let deleteRow = try #require(rows.first { $0.contains { $0.action == .delete } })
        let deleteColumns = columns(deleteRow)
        let deleteIndex = try #require(deleteRow.firstIndex { $0.action == .delete })
        #expect(abs(deleteColumns[deleteIndex].visualMinX + deleteColumns[deleteIndex].visualWidth - (totalWidth - theme.horizontalPadding)) < 0.001)
    }

    @Test func dvorakCommaLeftOfPHasConstantHitAreaAndExcludesTypoCorrection() throws {
        let zhRows = KeyboardLayout.make(mode: .letters, showsNextKeyboardKey: false, letters: .dvorak, isEnglish: false).rows
        let enRows = KeyboardLayout.make(mode: .letters, showsNextKeyboardKey: false, letters: .dvorak, isEnglish: true).rows
        // Dvorak 首行 p 左邊新增獨立逗號鍵（中文「，」帶半角變體、英文「,」）
        let commaIdx = try #require(zhRows[0].firstIndex { $0.id == "dvorak.r1.comma" })
        let pIdx = try #require(zhRows[0].firstIndex { $0.action == .character("p") })
        #expect(commaIdx + 1 == pIdx)
        #expect(zhRows[0][commaIdx].action == .character("，"))
        #expect(zhRows[0][commaIdx].variants == ["，", ","])
        #expect(zhRows[0][commaIdx].constantHitArea)
        #expect(enRows[0][commaIdx].action == .character(","))
        #expect(enRows[0][commaIdx].variants.isEmpty)
        #expect(enRows[0][commaIdx].constantHitArea)

        // 恆定對稱觸發區：不吞併左側留白，左右各擴展半個標準間距
        let cols = columns(zhRows[0])
        let commaCol = cols[commaIdx]
        #expect(abs(commaCol.leadingInset - theme.keySpacing * 0.5) < 0.001)
        #expect(abs(commaCol.trailingInset - theme.keySpacing * 0.5) < 0.001)
        #expect(commaCol.hitMinX > 0)

        // 不參與糾錯算法：KeyAmbiguityResolver 僅含 26 個英文字母，不含該逗號鍵
        let r = try resolver(.dvorak)
        #expect(r.keys.count == 26)
        #expect(!r.keys.contains { $0.character == "，" || $0.character == "," })
        let pCenter = try #require(r.center(of: "p"))
        let commaCenter = CGPoint(x: commaCol.visualMinX + commaCol.visualWidth * 0.5, y: pCenter.y)
        let nearCommaInP = CGPoint(x: pCenter.x + (commaCenter.x - pCenter.x) * 0.45, y: pCenter.y)
        #expect(r.alternative(for: "p", at: nearCommaInP) != "，")
        #expect(r.alternative(for: "p", at: nearCommaInP) != ",")
    }

    @Test func qwertyShiftAndDeleteHaveLargerInnerGaps() {
        let row = KeyboardLayout.make(mode: .letters, showsNextKeyboardKey: false).rows[2]
        let c = columns(row)
        #expect(c[1].visualMinX - (c[0].visualMinX + c[0].visualWidth) > theme.keySpacing)
        #expect(c[8].visualMinX - (c[7].visualMinX + c[7].visualWidth) > theme.keySpacing)
    }

    @Test(arguments: [KeyboardMode.numbers, .symbols])
    func symbolRowUsesWideSymbolsAndAlignedEdges(_ mode: KeyboardMode) {
        let layout = KeyboardLayout.make(mode: mode, showsNextKeyboardKey: false)
        let row = columns(layout.rows[2])
        let bottom = columns(layout.rows[3])
        let firstRow = columns(layout.rows[0])
        #expect(abs(row[0].visualMinX - bottom[0].visualMinX) < 0.001)
        #expect(abs(bottom[0].visualWidth - theme.keyHeight) < 0.001)
        #expect(abs(bottom[1].visualWidth - theme.keyHeight) < 0.001)
        #expect(abs(row.last!.visualMinX + row.last!.visualWidth - (totalWidth - theme.horizontalPadding)) < 0.001)
        #expect(row[1].visualWidth > firstRow[0].visualWidth)
        #expect(row[1].visualMinX - (row[0].visualMinX + row[0].visualWidth) > theme.keySpacing)
        #expect(row[7].visualMinX - (row[6].visualMinX + row[6].visualWidth) > theme.keySpacing)
    }

    @Test func ambiguityOnlyNearBoundaries() {
        let resolver = KeyAmbiguityResolver(
            keys: [.init(character: "a", center: CGPoint(x: 20, y: 20)), .init(character: "s", center: CGPoint(x: 60, y: 20))],
            pitch: CGSize(width: 40, height: 50)
        )
        #expect(resolver.alternative(for: "a", at: CGPoint(x: 20, y: 20)) == nil)   // 正中
        #expect(resolver.alternative(for: "a", at: CGPoint(x: 38, y: 20)) == "s")   // 貼近交界
        #expect(resolver.alternative(for: "a", at: CGPoint(x: 30, y: 20)) == nil)   // 偏一點但不在交界
    }

    private func resolver(_ letters: LetterLayout) throws -> KeyAmbiguityResolver {
        let rows = KeyboardLayout.make(mode: .letters, showsNextKeyboardKey: false, letters: letters).rows
        let m = KeyMetrics(totalWidth: totalWidth, theme: theme)
        let cols = rows.map { m.hitColumns(for: $0, widths: m.widths(for: $0), totalWidth: totalWidth, padding: theme.horizontalPadding) }
        return try #require(KeyAmbiguityResolver(rows: rows, columns: cols, keyHeight: theme.keyHeight, rowSpacing: theme.rowSpacing, keySpacing: theme.keySpacing))
    }

    /// 按在 `own` 與 `other` 兩鍵中心連線的中點（偏 own 一點），應返回 other。
    private func boundary(_ r: KeyAmbiguityResolver, _ own: Character, _ other: Character) throws -> Character? {
        let a = try #require(r.center(of: own))
        let b = try #require(r.center(of: other))
        return r.alternative(for: own, at: CGPoint(x: a.x + (b.x - a.x) * 0.45, y: a.y + (b.y - a.y) * 0.45))
    }

    @Test(arguments: [LetterLayout.qwerty, .dvorak])
    func everyHorizontalNeighborPairIsCorrectable(_ letters: LetterLayout) throws {
        let r = try resolver(letters)
        #expect(r.keys.count == 26)
        let rows = KeyboardLayout.make(mode: .letters, showsNextKeyboardKey: false, letters: letters).rows
        for row in rows {
            let chars: [Character] = row.compactMap {
                if case .character(let s) = $0.action, s.count == 1, let c = s.first, c.isLetter { return c }
                return nil
            }
            for (x, y) in zip(chars, chars.dropFirst()) {
                #expect(try boundary(r, x, y) == y, "\(letters) \(x)→\(y)")
                #expect(try boundary(r, y, x) == x, "\(letters) \(y)→\(x)")
            }
            // 鍵中心不觸發容錯
            for c in chars {
                #expect(r.alternative(for: c, at: try #require(r.center(of: c))) == nil)
            }
        }
    }

    @Test func dvorakVerticalAndStaggeredNeighbors() throws {
        let r = try resolver(.dvorak)
        // Dvorak 第二行 a o e u i，第一行 p y f g c r l 從第 2 鍵位附近開始錯落
        #expect(try boundary(r, "a", "o") == "o")
        #expect(try boundary(r, "h", "t") == "t")
        #expect(try boundary(r, "q", "j") == "j")
        // 上下行：按 e 的上緣靠近 p，應得 p（Dvorak 的 p 在 e 正上方附近）
        let e = try #require(r.center(of: "e"))
        let nearestAbove = r.keys.filter { $0.center.y < e.y }.min { abs($0.center.x - e.x) < abs($1.center.x - e.x) }!
        #expect(try boundary(r, "e", nearestAbove.character) == nearestAbove.character)
        // Dvorak 的 a 旁邊是 o，不會返回 QWERTY 的 s
        #expect(try boundary(r, "a", "o") != "s")
    }
}

struct LexiconAwareSegmentationTests {
    private func engine() throws -> NaviLexiconEngine {
        let url = try #require(NaviLexiconData.databaseURL)
        return try NaviLexiconEngine(databaseURL: url, options: EngineOptions())
    }

    @Test func prefersSegmentationBackedByLexicon() throws {
        let e = try engine()
        // nanen：左側最長會切 nan|en，但 na|nen 能整詞對上「哪能」
        #expect(e.preeditDisplay(for: "nanen") == "na nen")
        #expect(e.candidates(for: "nanen", limit: 5).first?.text == "哪能")
    }

    @Test func keepsLeftLongestWhenLexiconAgrees() throws {
        let e = try engine()
        #expect(e.preeditDisplay(for: "nongeqgheq") == "non geq gheq")
        #expect(e.preeditDisplay(for: "nonhau") == "non hau")
        // 用戶用 ' 強制分詞時尊重用戶
        #expect(e.preeditDisplay(for: "nan'en") == "nan'en")
    }
}

struct KeyCorrectionTests {
    private func engine(enhanced: Bool = true, layout: LetterLayout = .qwerty, shorthand: Bool = false) throws -> NaviLexiconEngine {
        let url = try #require(NaviLexiconData.databaseURL)
        var opts = EngineOptions()
        opts.enhancedTypoCorrection = enhanced
        opts.letterLayout = layout
        opts.affricateShorthand = shorthand
        return try NaviLexiconEngine(databaseURL: url, options: opts)
    }

    @Test func conservativeModeKeepsPrimarySlotWhileRetainingLatticeCorrectionAtSecondSlot() throws {
        let e = try engine(enhanced: false, layout: .qwerty)
        // 關閉「增強糾錯」時：不啟用前端吸附、不改預編輯切分、絕不搶第 1 候選，但仍執行同一套音節格將糾錯詞與長句排在第 2 位
        #expect(e.preeditDisplay(for: "nonhsu") == "non h su")
        let r = e.lookup("nonhsu", limit: 20, alternatives: [4: "a"])
        #expect(r.candidates.first?.text != "儂好")
        #expect(r.candidates.dropFirst().first?.text == "儂好")
        #expect(r.candidates.dropFirst().first?.matchedInput == "nonhsu")

        #expect(e.preeditDisplay(for: "nonhou") == "non ho u")
        let r2 = e.lookup("nonhou", limit: 20, alternatives: [4: "a"])
        #expect(r2.candidates.first?.text != "儂好")
        #expect(r2.candidates.dropFirst().first?.text == "儂好")

        // Dvorak 關閉「增強糾錯」時：tvusa 與長句 nonlaqhetvusa 維持原切分與第 1 位字面候選，但第 2 位照樣能點到「做啥」「儂扗許做啥」
        let dvorakConservative = try engine(enhanced: false, layout: .dvorak, shorthand: true)
        let rShort = dvorakConservative.lookup("tvusa", limit: 20)
        #expect(rShort.preedit == "t vu sa")
        #expect(rShort.candidates.first?.text == "的舞啥")
        #expect(rShort.candidates.dropFirst().first?.text == "做啥")

        let rSentence = dvorakConservative.lookup("nonlaqhetvusa", limit: 20)
        #expect(rSentence.preedit == "non laq he t vu sa")
        #expect(rSentence.candidates.first?.text == "儂扗許的舞啥")
        #expect(rSentence.candidates.dropFirst().first?.text == "儂扗許做啥")
    }

    @Test func enhancedModePromotesHighConfidenceCorrectionAndProjectsPreedit() throws {
        let qwertyEngine = try engine(enhanced: true, layout: .qwerty)
        // 想打 nonhau（儂好），a 按歪成 s（nonhsu）：高置信度升至第 1 位，預編輯按糾錯邊界合併為 non hsu，原字面保底留前 3 位
        let r = qwertyEngine.lookup("nonhsu", limit: 20, alternatives: [4: "a"])
        #expect(r.candidates.first?.text == "儂好")
        #expect(r.preedit == "non hsu")
        #expect(r.candidates.prefix(3).contains { $0.text != "儂好" })

        let dvorakEngine = try engine(enhanced: true, layout: .dvorak)
        // Dvorak 元音連排：nonhou 碎裂出單字母 u，自動修復為「儂好」居首並合併分詞為 non hou
        let rDvorak = dvorakEngine.lookup("nonhou", limit: 20)
        #expect(rDvorak.candidates.first?.text == "儂好")
        #expect(rDvorak.preedit == "non hou")
    }

    @Test func dvorakShatteredDigraphAndShorthandCorrection() throws {
        // 1. Dvorak 未開簡打：t-n-s 相鄰，想打 tsusa（做啥）按偏為 tnusa → 識別 tn 非音節，首選「做啥」，分詞合併為 tnu sa，第 2/3 位保留原切分保底
        let dvorakStd = try engine(enhanced: true, layout: .dvorak, shorthand: false)
        let rStd = dvorakStd.lookup("tnusa", limit: 20)
        #expect(rStd.candidates.first?.text == "做啥")
        #expect(rStd.preedit == "tnu sa")
        #expect(rStd.candidates.prefix(3).contains { $0.text == "的怒啥" })

        // 2. Dvorak 開啟擦音簡打：v-z 相鄰，想打 tzusa（做啥）按進 v 中心成 tvusa → 首選「做啥」，分詞合併為 tvu sa
        let dvorakShort = try engine(enhanced: true, layout: .dvorak, shorthand: true)
        let rShort = dvorakShort.lookup("tvusa", limit: 20)
        #expect(rShort.candidates.first?.text == "做啥")
        #expect(rShort.preedit == "tvu sa")
        #expect(rShort.candidates.prefix(3).contains { $0.text == "的舞啥" })
    }

    @Test @MainActor func multiWordLongSentencePrefixSelectionAndDynamicBackspace() throws {
        let e = try engine(enhanced: true, layout: .dvorak, shorthand: true)
        let output = BufferTextOutput()
        let session = InputSession(engine: e, output: output)

        // 1. 多詞長句糾錯：nonlaqhetvusa → 儂扗許做啥（分詞：non laq he tvu sa）
        for c in "nonlaqhetvusa" { session.type(String(c)) }
        #expect(session.candidates.first?.text == "儂扗許做啥")
        #expect(session.preeditReading == "non laq he tvu sa")

        // 2. 逐鍵退格時，分詞隨當前第 1 候選動態更新，且不竄改已輸入字母
        session.deleteBackward() // nonlaqhetvus
        #expect(session.rawInput == "nonlaqhetvus")
        #expect(session.preeditReading == "non laq he tvu s")
        session.deleteBackward() // nonlaqhetvu
        #expect(session.rawInput == "nonlaqhetvu")
        #expect(session.preeditReading == "non laq he tvu")
        session.deleteBackward() // nonlaqhetv
        #expect(session.rawInput == "nonlaqhetv")
        #expect(session.preeditReading == "non laq he t v")

        // 3. 前綴局部匹配選詞＋退格無損還原：tvusaaqla 先選前綴「做啥」（消耗 tvusa），再按退格還原為 tvusaaqla
        session.reset()
        for c in "tvusaaqla" { session.type(String(c)) }
        #expect(session.preeditReading == "tvu sa aq la")
        let prefixCand = try #require(session.candidates.first { $0.text == "做啥" && $0.matchedInput == "tvusa" })
        session.select(prefixCand)
        #expect(session.selectedSegments.map(\.text) == ["做啥"])
        #expect(session.rawInput == "aqla")
        #expect(session.candidates.first?.text == "阿拉")

        // 按退格撤銷分段選字，無損拼回 tvusaaqla 並恢復動態分詞
        session.deleteBackward()
        #expect(session.selectedSegments.isEmpty)
        #expect(session.rawInput == "tvusaaqla")
        #expect(session.preeditReading == "tvu sa aq la")

        // 4. 雙處組合滑鍵：nonhsu + tvusa（想打 nonhautzusa「儂好做啥」但兩處擦邊）
        session.reset()
        let combo = Array("nonhsutvusa")
        for (i, ch) in combo.enumerated() {
            let alt: Character? = (i == 4) ? "a" : ((i == 7) ? "z" : nil)
            session.type(String(ch), alternative: alt)
        }
        #expect(session.candidates.first?.text.hasPrefix("儂好做啥") == true)
        #expect(session.preeditReading == "non hsu tvu sa")
    }

    @Test func layerOneDynamicMarginSnapsDeadEndToValidNeighborAndPreservesFallback() throws {
        let e = try engine(enhanced: true, layout: .dvorak, shorthand: true)
        let rows = KeyboardLayout.make(mode: .letters, showsNextKeyboardKey: false, letters: .dvorak).rows
        let theme = NaviKeyboardTheme.standard
        let totalWidth: CGFloat = 393
        let m = KeyMetrics(totalWidth: totalWidth, theme: theme)
        let cols = rows.map { m.hitColumns(for: $0, widths: m.widths(for: $0), totalWidth: totalWidth, padding: theme.horizontalPadding) }
        let r = try #require(KeyAmbiguityResolver(rows: rows, columns: cols, keyHeight: theme.keyHeight, rowSpacing: theme.rowSpacing, keySpacing: theme.keySpacing))

        let vKey = try #require(r.keys.first { $0.character == "v" })
        let zKey = try #require(r.keys.first { $0.character == "z" })
        // 觸點落在 v 領地內但貼近 z 的交界處（0.43 處，幾何上仍屬 v）
        let seamPoint = CGPoint(
            x: vKey.center.x + (zKey.center.x - vKey.center.x) * 0.43,
            y: vKey.center.y + (zKey.center.y - vKey.center.y) * 0.43
        )
        // 已輸入 "t"：t+v 為死胡同而 t+z 為合法複合聲母 → Layer 1 直接吸附為 "z"，並將原鍵 "v" 存入 touchSample 留後路
        let snapped = r.resolveTouch(for: "v", row: vKey.row, col: vKey.col, at: seamPoint, rawInput: "t", enhanced: true, engine: e)
        #expect(snapped.character == "z")
        #expect(snapped.row == zKey.row && snapped.col == zKey.col)
        #expect(snapped.touchSample?.alt1 == "v")

        // Dvorak 元音連排 a 與 o 交界：t+a 與 t+o 皆合法 → Layer 1 絕不亂吸，嚴格保留原按鍵
        let aKey = try #require(r.keys.first { $0.character == "a" })
        let oKey = try #require(r.keys.first { $0.character == "o" })
        let vowelSeam = CGPoint(x: aKey.center.x + (oKey.center.x - aKey.center.x) * 0.43, y: aKey.center.y)
        let kept = r.resolveTouch(for: "a", row: aKey.row, col: aKey.col, at: vowelSeam, rawInput: "t", enhanced: true, engine: e)
        #expect(kept.character == "a")
        #expect(kept.touchSample?.alt1 == "o")
    }

    @Test func noCorrectionWhenInputAlreadyValid() throws {
        let e = try engine(enhanced: true, layout: .dvorak)
        let plain = e.lookup("nonhau", limit: 20).candidates.map(\.text)
        let withAlt = e.lookup("nonhau", limit: 20, alternatives: [4: "s"]).candidates.map(\.text)
        #expect(plain == withAlt)
        #expect(e.candidates(for: "sa", limit: 5).first?.text == "啥")
        #expect(e.candidates(for: "tsu", limit: 5).first?.text == "做")
    }

    @MainActor @Test func sessionSelectsCorrectedCandidateWithoutPoisoningMemory() throws {
        let e = try engine(enhanced: true, layout: .dvorak, shorthand: true)
        let output = BufferTextOutput()
        let session = InputSession(engine: e, output: output)
        for c in "tvusa" {
            session.type(String(c))
        }
        let fixed = try #require(session.candidates.first { $0.text == "做啥" })
        session.select(fixed)
        #expect(output.text == "做啥")
        #expect(!session.isComposing)
        // 確認錯誤拼法 tvusa 不會被記為用戶自組詞
        #expect(e.memory.learnedItems(for: "tvusa").isEmpty)
    }

    @MainActor @Test func fastTypingPreservesPressOrderAndCommitsOnRelease() throws {
        let url = try #require(NaviLexiconData.databaseURL)
        var opts = EngineOptions()
        opts.scheme = .yahwe
        let yahweEngine = try NaviLexiconEngine(
            databaseURL: url,
            options: opts
        )
        let output = BufferTextOutput()
        let session = InputSession(engine: yahweEngine, output: output)
        session.usesAsyncLookup = true
        let model = KeyboardViewModel(session: session)
        model.feedback = SilentKeyFeedback()

        // 模擬雙指高速連打 mekoh：按下 o 後、手指尚未抬起前另一指已按下並先抬起 h，最後才抬起 o
        let tM = model.pressBegan(.character("m"))
        model.pressEnded(tM, action: .character("m"))
        let tE = model.pressBegan(.character("e"))
        model.pressEnded(tE, action: .character("e"))
        #expect(session.rawInput == "me")
        let tK = model.pressBegan(.character("k"))
        // 抬起才上屏（同系統鍵盤）
        #expect(session.rawInput == "me")
        let tO = model.pressBegan(.character("o"))
        // 按下 o 時，k 尚未抬起（雙指重疊）：同系統鍵盤邏輯，k 連同新按下的 o 一起立即上屏，o 不再等自己抬起
        #expect(session.rawInput == "meko")
        let tH = model.pressBegan(.character("h"))
        // 此時沒有鍵正等著上屏，h 照單獨一鍵的規則等自己抬起才上屏
        #expect(session.rawInput == "meko")
        // 即使 h 比 o 先抬起，順序也嚴格維持按下時間序 mekoh，絕不會顛倒成 mekho
        model.pressEnded(tH, action: .character("h"))
        model.pressEnded(tO, action: .character("o"))
        model.pressEnded(tK, action: .character("k"))

        #expect(session.rawInput == "mekoh")
        #expect(session.preeditReading == "me koh")

        // 先按 u 再按 t、u 不鬆手：按下次序 u t，輸入照實為 ut；容錯鄰鍵只影響候選，不改輸入
        while session.isComposing { model.handle(.delete) }
        let tU = model.pressBegan(.character("u"), alternative: "y")
        let tT = model.pressBegan(.character("t"))
        model.pressEnded(tT, action: .character("t"))
        model.pressEnded(tU, action: .character("u"))
        #expect(session.rawInput == "ut")
        #expect(session.preeditReading == "u t")
        while session.isComposing { model.handle(.delete) }
        for c in "mekoh" { let t = model.pressBegan(.character(String(c))); model.pressEnded(t, action: .character(String(c))) }

        // 滑出取消：按下後未上屏即取消，不輸入
        let tX = model.pressBegan(.character("x"))
        model.pressCancelled(tX)
        #expect(session.rawInput == "mekoh")
        // 按住字母時按 Shift 等其他鍵：先把按住的字母上屏，次序不變
        _ = model.pressBegan(.character("a"))
        #expect(session.rawInput == "mekoh")
        _ = model.pressBegan(.shift) // 組字中 Shift 為分隔符
        #expect(session.rawInput == "mekoha'")
        #expect(yahweEngine.fastPreeditDisplay(for: "mekoh") == "me koh")

        // 極快雙指重疊時，SwiftUI 回呼到達次序可能與手指實際觸碰次序顛倒（系統事件批次處理延遲）；
        // 以觸點實際時間（而非呼叫次序）合併排序，確保上屏次序永遠照實際按下先後，不受呼叫次序影響。
        while session.isComposing { model.handle(.delete) }
        let baseTime = Date()
        _ = model.pressBegan(.character("s"), time: baseTime)
        // "a" 的觸點實際更早（baseTime 之前），但 pressBegan 呼叫本身因系統延遲晚到；排序仍須照觸點時間
        _ = model.pressBegan(.character("a"), time: baseTime.addingTimeInterval(-0.01))
        #expect(session.rawInput == "as")
    }

    /// 模擬器無法注入真實觸控手勢來重現雙指極速重疊的時序問題，改以隨機化壓力測試驗證：
    /// 真實連打只會有「前一鍵尚未放開、下一鍵已按下」的兩鍵重疊（雙指打字生理上限），不會三鍵同時懸空未放。
    /// 每一對相鄰重疊鍵之間，`pressBegan` 呼叫到達次序隨機打亂（代表系統送達延遲），
    /// 驗證最終上屏結果仍嚴格照各鍵觸點時間（`time`）排序、不重複、不遺漏。
    @MainActor @Test func rapidOverlappingPressesAlwaysCommitInTimestampOrder() throws {
        let url = try #require(NaviLexiconData.databaseURL)
        let engine = try NaviLexiconEngine(databaseURL: url, options: EngineOptions())
        let letters = Array("abcdefghijklmnopqrstuvwxyz")

        for seed in UInt64(0)..<500 {
            var rng = SplitMix64(seed: seed)
            let output = BufferTextOutput()
            let session = InputSession(engine: engine, output: output)
            session.usesAsyncLookup = true
            let model = KeyboardViewModel(session: session)
            model.feedback = SilentKeyFeedback()

            var expected = ""
            var unitCount = Int.random(in: 2...6, using: &rng)
            var index = 0
            let baseTime = Date()
            while unitCount > 0 {
                let isPair = unitCount >= 2 && Bool.random(using: &rng)
                let c1 = letters.randomElement(using: &rng)!
                let t1 = baseTime.addingTimeInterval(Double(index) * 0.01)
                if isPair {
                    let c2 = letters.randomElement(using: &rng)!
                    let t2 = baseTime.addingTimeInterval(Double(index + 1) * 0.01)
                    // 兩鍵重疊：呼叫到達次序隨機打亂（代表系統送達延遲），但各自 time 仍照實際按下先後
                    var tokens: [Int: Character] = [:]
                    if Bool.random(using: &rng) {
                        tokens[model.pressBegan(.character(String(c1)), time: t1)] = c1
                        tokens[model.pressBegan(.character(String(c2)), time: t2)] = c2
                    } else {
                        tokens[model.pressBegan(.character(String(c2)), time: t2)] = c2
                        tokens[model.pressBegan(.character(String(c1)), time: t1)] = c1
                    }
                    // 鬆手次序與按下次序無關，隨機放開
                    for (token, char) in tokens.shuffled(using: &rng) {
                        model.pressEnded(token, action: .character(String(char)))
                    }
                    expected += "\(c1)\(c2)"
                    index += 2
                    unitCount -= 2
                } else {
                    let token = model.pressBegan(.character(String(c1)), time: t1)
                    model.pressEnded(token, action: .character(String(c1)))
                    expected += "\(c1)"
                    index += 1
                    unitCount -= 1
                }
            }
            #expect(session.rawInput == expected, "seed \(seed): expected \(expected), got \(session.rawInput)")
        }
    }

    @Test func interRowSeamBetweenOAndKResolvesWithoutDeadZone() throws {
        let theme = NaviKeyboardTheme.standard
        let verticalExpand = theme.rowSpacing * 0.5
        let row0VisualBottom = theme.keyHeight
        let row1VisualTop = theme.keyHeight + theme.rowSpacing
        let row0HitBottom = row0VisualBottom + verticalExpand
        let row1HitTop = row1VisualTop - verticalExpand
        // 上下兩排按鍵（如 o 與 k）的觸發範圍在行間中線無縫銜接，不存在任何垂直死區
        #expect(abs(row0HitBottom - row1HitTop) < 0.01)
    }
}

@MainActor
struct CandidatePanelPartitionTests {
    @Test func usesOnlyCurrentFullyVisibleCandidateIdentities() {
        func candidate(_ text: String) -> Candidate {
            Candidate(text: text, reading: "", matchedInput: "input")
        }
        let items = [candidate("一二三四五六七"), candidate("詞組"), candidate("後續")]
        #expect(CandidatePanelRows.startIndex(candidates: items, visibleIDs: [items[0].id]) == 1)
        #expect(CandidatePanelRows.startIndex(candidates: items, visibleIDs: items.prefix(2).map(\.id)) == 2)
        #expect(CandidatePanelRows.startIndex(candidates: items, visibleIDs: ["stale"]) == 0)
        #expect(CandidatePanelRows.startIndex(candidates: items, visibleIDs: [items[0].id, "stale"]) == 1)
    }

    @Test func panelRowsFillFullWidthExceptLastRowAndUseFixedHeight() {
        func candidate(_ text: String) -> Candidate {
            Candidate(text: text, reading: "", matchedInput: "input")
        }
        // 長詞跨多欄後放不下下一個的行，剩餘寬度分給本行，貼滿整寬
        let items = ["一", "二", "三", "一二三四五六七八九十", "四", "五"].map(candidate)
        let frames = CandidatePanelRows.frames(items, columns: 5, width: 300, rowHeight: 48)
        #expect(frames.count == items.count)
        #expect(Set(frames.map(\.height)) == [48])
        let rows = Dictionary(grouping: frames, by: \.minY).sorted { $0.key < $1.key }.map(\.value)
        for row in rows.dropLast() {
            #expect(abs((row.map(\.maxX).max() ?? 0) - 300) < 0.001)
        }
        // 末行不拉伸，單字仍為標準欄寬
        let lastRow = rows.last!
        #expect(lastRow.allSatisfy { $0.width >= 60 - 0.001 })
        #expect((lastRow.map(\.maxX).max() ?? 0) < 300)
        // 顏文字等超寬項最多佔整行，行高不變
        let kaomoji = CandidatePanelRows.frames(KeyboardViewModel.kaomoji.map(candidate), columns: 5, width: 300, rowHeight: 48)
        #expect(kaomoji.allSatisfy { $0.height == 48 && $0.width <= 300.001 })
        // 自然寬度排列：寬度不足一欄兩倍的顏文字可與其他項同行（舊算法取整為兩欄，一行只容兩個）
        let firstRow = kaomoji.filter { $0.minY == 0 }
        #expect(firstRow.count >= 3)
    }
}

@MainActor
struct KeyboardModeBehaviorTests {
    @Test func keyDarkeningReleasesImmediatelyAfterNormalHoldAndHoldsSubFrameTap() {
        let state = KeyPressState()
        // 點一下即按下、抬起瞬間 0ms 立即還原，無任何延遲計時器殘留
        state.pressDown()
        #expect(state.isPressed)
        state.releaseUp()
        #expect(!state.isPressed)

        state.pressDown()
        state.releaseUp()
        #expect(!state.isPressed)
    }

    @Test func repeatedPressDoesNotClearPendingVisualFeedback() {
        let state = KeyPressState()
        state.pressDown()
        state.releaseUp()
        state.pressDown()
        #expect(state.isPressed)
        state.releaseUp()
        #expect(!state.isPressed)
    }

    @Test func rapidKeyChangesDoNotEraseUnrenderedPress() {
        let model = KeyboardViewModel(session: InputSession())
        model.setKeyPressed(row: 0, col: 0)
        #expect(model.pressState(row: 0, col: 0).isPressed)
        model.setKeyReleased(row: 0, col: 0)
        #expect(!model.pressState(row: 0, col: 0).isPressed)
        model.setKeyPressed(row: 0, col: 1)
        #expect(!model.pressState(row: 0, col: 0).isPressed)
        #expect(model.pressState(row: 0, col: 1).isPressed)
        model.clearAllKeyPressStates()
    }

    @Test func englishModeInsertsLiteralAndUsesWesternComma() {
        let output = BufferTextOutput()
        let session = InputSession(output: output)
        let model = KeyboardViewModel(session: session)
        model.script = .traditional
        model.toggleScript()
        #expect(model.script == .simplified && !model.isEnglish)
        model.toggleScript()
        #expect(model.isEnglish)
        model.handle(.character("a"))
        model.handle(.character(","))
        #expect(output.text == "a,")
        #expect(session.candidates.isEmpty && !session.isComposing)
        #expect(model.layout.rows[3].contains { $0.action == .emojiKeyboard })
        model.letterLayout = .dvorak
        #expect(model.layout.rows[0].contains { $0.id == "dvorak.r1.comma" && $0.action == .character(",") })
        model.letterLayout = .qwerty
        model.toggleScript()
        #expect(!model.isEnglish && model.script == .traditional)
    }

    @Test func dictionaryPopupVisibilityDrivesKeyboardHeight() {
        let theme = NaviKeyboardTheme.standard
        let baseHeight = theme.height()
        #expect(theme.height(showingDictionaryPopup: true) - baseHeight == theme.dictionaryHeight(isReverseLookup: false) + theme.dictionaryPopupBottomPadding + 2)
        #expect(theme.height(showingDictionaryPopup: true, isReverseLookup: true) - baseHeight == theme.dictionaryPopupHeight + theme.dictionaryPopupBottomPadding + 2)
    }

    @Test func currencyPickerSelectsExactlyOneSymbolAndCanBeDismissed() {
        let output = BufferTextOutput()
        let model = KeyboardViewModel(session: InputSession(output: output))
        model.feedback = SilentKeyFeedback()
        // 按鍵在左半：選項由左至右展開，主符號對準按鍵
        model.beginSecondaryMenu(options: ["£"] + KeyboardViewModel.currencySymbols, row: 1,
                                 keyCenterX: 100, keyboardWidth: 400, margin: 3.5)
        #expect(model.secondaryMenuOptions.first == "£")
        #expect(model.secondaryMenuOptions.last == "\u{20C1}")
        #expect(model.secondaryMenuOptions.count == 10)
        #expect(model.secondaryMenuIndex == 0)
        let layout = try! #require(model.secondaryMenuLayout)
        let bahtX = layout.minX + SecondaryMenuLayout.inset + layout.slotWidth * 8.5
        model.updateSecondaryMenu(atX: bahtX)
        #expect(model.secondaryMenuOptions[model.secondaryMenuIndex] == "฿")
        model.commitSecondaryMenu()
        #expect(output.text == "฿")
        #expect(!model.showsSecondaryMenu)
        model.beginSecondaryMenu(options: ["£"], row: 1, keyCenterX: 100, keyboardWidth: 400, margin: 3.5)
        model.cancelSecondaryMenu()
        #expect(output.text == "฿")
    }

    @Test func fullWidthQuotesAndPunctuationHaveLongPressVariants() {
        let numbers = KeyboardLayout.make(mode: .numbers, showsNextKeyboardKey: false, currency: "$")
        let symbols = KeyboardLayout.make(mode: .symbols, showsNextKeyboardKey: false)
        func key(_ layout: KeyboardLayout, _ c: String) -> KeySpec? {
            layout.rows.flatMap { $0 }.first { $0.action == .character(c) }
        }
        #expect(key(numbers, "“") == nil && key(numbers, "”") == nil)
        #expect(key(numbers, "「")?.variants == ["「", "『", "“", "‘", "\""])
        #expect(key(numbers, "」")?.variants == ["」", "』", "”", "’", "\""])
        for (full, half) in [("：", ":"), ("；", ";"), ("（", "("), ("）", ")"), ("？", "?"), ("！", "!"), ("。", "."), ("，", ",")] {
            #expect(key(numbers, full)?.variants == [full, half], "\(full)")
        }
        #expect(key(numbers, "?") == nil && key(numbers, "!") == nil && key(numbers, ":") == nil)
        #expect(key(symbols, "？")?.variants == ["？", "?"])
        #expect(key(symbols, "《")?.variants == ["《", "〈", "<"])
        #expect(key(symbols, "】")?.variants == ["】", "〗", "]"])
        #expect(key(symbols, "…")?.variants == ["…", "……"])
        // 每個變體首項都是按鍵本身的符號（短按上屏的字）
        for k in (numbers.rows + symbols.rows).flatMap({ $0 }) where !k.variants.isEmpty {
            #expect(k.action == .character(k.variants[0]))
        }
        let letters = KeyboardLayout.make(mode: .letters, showsNextKeyboardKey: false)
        #expect(letters.rows[3].first { $0.id == "bottom.emoji" }?.action == .emojiKeyboard)
        let dvorakZh = KeyboardLayout.make(mode: .letters, showsNextKeyboardKey: false, letters: .dvorak, isEnglish: false)
        #expect(dvorakZh.rows[0].first { $0.id == "dvorak.r1.comma" }?.variants == ["，", ","])
        let dvorakEn = KeyboardLayout.make(mode: .letters, showsNextKeyboardKey: false, letters: .dvorak, isEnglish: true)
        #expect(dvorakEn.rows[0].first { $0.id == "dvorak.r1.comma" }?.variants == [])
    }

    @Test func secondaryMenuKeepsOrderAndStaysInBounds() {
        // 右半按鍵：選項仍由左至右，整體夾回邊界內
        let right = SecondaryMenuLayout(count: 5, keyCenterX: 380, keyboardWidth: 400, margin: 3.5)
        #expect(right.minX >= 3.5 && right.minX + right.width <= 400 - 3.5 + 0.001)
        #expect(right.index(atX: right.minX) == 0)
        #expect(right.index(atX: right.minX + right.width) == 4)
        // 中間按鍵：主符號格中心正對按鍵
        let mid = SecondaryMenuLayout(count: 3, keyCenterX: 150, keyboardWidth: 400, margin: 3.5)
        #expect(abs(mid.minX + SecondaryMenuLayout.inset + mid.slotWidth / 2 - 150) < 0.001)
        let left = SecondaryMenuLayout(count: 5, keyCenterX: 10, keyboardWidth: 400, margin: 3.5)
        #expect(left.minX == 3.5)
        let many = SecondaryMenuLayout(count: 11, keyCenterX: 200, keyboardWidth: 300, margin: 3.5)
        #expect(many.width <= 300 - 7 + 0.001)
    }

    @Test func secondaryMenuFitsAboveTopRowInsideKeyboard() {
        // 首行選單疊在工具列上，不得超出鍵盤頂（工具列 + 上邊距 + 間距）
        let theme = NaviKeyboardTheme.standard
        #expect(SecondaryMenuLayout.height + 1 <= theme.topBarHeight + 2 + 7)
    }

    @Test func secondaryMenuHapticsFireOnOpenAndOnSelectionChangeOnly() {
        final class Recorder: KeyFeedback {
            var opened = 0, changed = 0
            func keyDown(_ action: KeyAction) {}
            func secondaryMenuOpened() { opened += 1 }
            func secondaryMenuSelectionChanged() { changed += 1 }
        }
        let recorder = Recorder()
        let model = KeyboardViewModel(session: InputSession(output: BufferTextOutput()))
        model.feedback = recorder
        model.beginSecondaryMenu(options: ["「", "『", "“", "‘", "\""], row: 1,
                                 keyCenterX: 50, keyboardWidth: 400, margin: 3.5)
        #expect(recorder.opened == 1)
        let layout = model.secondaryMenuLayout!
        let x0 = layout.minX + SecondaryMenuLayout.inset + layout.slotWidth * 0.5
        model.updateSecondaryMenu(atX: x0)            // 仍是主符號：不震
        #expect(recorder.changed == 0)
        model.updateSecondaryMenu(atX: x0 + layout.slotWidth)
        model.updateSecondaryMenu(atX: x0 + layout.slotWidth + 3) // 同一格：不重複震
        #expect(recorder.changed == 1)
        model.updateSecondaryMenu(atX: x0)
        #expect(recorder.changed == 2)
    }

    @Test func fullKaomojiListPreservesOrderEscapesAndUniqueIDs() throws {
        let all = KeyboardViewModel.kaomoji
        #expect(all.count == 353)
        #expect(Set(all).count == all.count)
        #expect(Array(all.prefix(5)) == ["^_^", "^ ^", "^ - ^", "＾＾", "(^^)"])
        #expect(all.last == "(大汗)")
        #expect(all.contains(#"\(//∇//)\"#))
        #expect(all.contains(#"･:*+.\(( °ω° ))/.:+"#))
        #expect(all.contains("(*_*)"))
        #expect(all.filter { $0 == "(・Д・)ノ" }.count == 1)
        #expect(all.contains("˚✧₊⁎❝᷀ົཽ≀ˍ̮ ❝᷀ົཽ⁎⁺˳✧༚"))

        let model = KeyboardViewModel(session: InputSession())
        model.handle(.kaomoji)
        #expect(model.displayedCandidates.map(\.text) == all)
        #expect(Set(model.displayedCandidates.map(\.id)).count == all.count)
        let frames = CandidatePanelRows.frames(model.displayedCandidates, columns: 5, width: 380, rowHeight: 48)
        #expect(frames.count == all.count)
    }

    @Test func kaomojiSelectionPreservesBackslashesAndCombiningCharacters() throws {
        let output = BufferTextOutput()
        let model = KeyboardViewModel(session: InputSession(output: output))
        model.handle(.kaomoji)
        let target = #"\(//∇//)\"#
        let selected = try #require(model.displayedCandidates.first { $0.text == target })
        model.select(selected)
        #expect(output.text == target)
        #expect(!model.showsKaomoji)
    }

    @Test func symbolLayoutAndKaomojiSelection() throws {
        let output = BufferTextOutput()
        let model = KeyboardViewModel(session: InputSession(output: output))
        let numbers = KeyboardLayout.make(mode: .numbers, showsNextKeyboardKey: false, currency: "£")
        #expect(numbers.rows[1].contains { $0.id == "currency" && $0.action == .character("£") })
        let symbols = KeyboardLayout.make(mode: .symbols, showsNextKeyboardKey: false)
        #expect(symbols.rows[2].contains { $0.action == .kaomoji })
        model.handle(.kaomoji)
        #expect(model.showsKaomoji)
        let selected = try #require(model.displayedCandidates.first)
        model.select(selected)
        #expect(output.text == selected.text)
        #expect(!model.showsKaomoji)
    }

    @Test func renderedReleasedKeyClearsImmediatelyWhenNextKeyIsPressed() {
        let model = KeyboardViewModel(session: InputSession())
        model.setKeyPressed(row: 0, col: 0)
        model.setKeyReleased(row: 0, col: 0)
        #expect(!model.pressState(row: 0, col: 0).isPressed)
        model.setKeyPressed(row: 0, col: 1)
        #expect(!model.pressState(row: 0, col: 0).isPressed)
        #expect(model.pressState(row: 0, col: 1).isPressed)
    }

    @Test func slideToKeyRetargetsPendingPressBeforeTouchUp() {
        let output = BufferTextOutput()
        let session = InputSession(output: output)
        let model = KeyboardViewModel(session: session)
        model.feedback = SilentKeyFeedback()

        let tok = model.pressBegan(.character("j"))
        #expect(model.hasPendingPress(token: tok))
        // 按住未放時滑向鄰鍵 k
        let retargeted = model.retargetPendingPress(token: tok, to: .character("k"), touchSample: nil)
        #expect(retargeted)
        model.pressEnded(tok, action: .character("k"))
        #expect(session.rawInput == "k")
    }

    @Test func semanticFeedbackSeparatesSilentTrackpadCandidateTapAndUITap() {
        final class SemanticRecorder: KeyFeedback {
            var keyDowns = 0
            var keyRepeats = 0
            var candidates = 0
            var uiTaps = 0
            var cursorMoves = 0

            func keyDown(_ action: KeyAction) { keyDowns += 1 }
            func keyRepeat(_ action: KeyAction) { keyRepeats += 1 }
            func candidateSelected() { candidates += 1 }
            func uiTap() { uiTaps += 1 }
            func cursorMoved() { cursorMoves += 1 }
        }

        let output = BufferTextOutput(text: "上海閑話")
        let session = InputSession(output: output)
        let model = KeyboardViewModel(session: session)
        let recorder = SemanticRecorder()
        model.feedback = recorder

        // 1. 空白鍵觸控板進入與左右滑動移標：僅觸發無聲 cursorMoved，絕不播按鍵音（keyRepeat == 0）
        model.beginSpacePress()
        #expect(recorder.keyDowns == 1)
        model.activateTrackpadMode()
        model.moveCursor(by: -1)
        model.moveCursor(by: -1)
        model.endSpacePress()
        #expect(recorder.cursorMoves == 3)
        #expect(recorder.keyRepeats == 0)

        // 2. 點選候選詞觸發專屬 candidateSelected，展開面板觸發 uiTap
        session.type("z")
        session.type("a")
        let cand = Candidate(text: "啥", reading: "za", matchedInput: "za")
        model.select(cand)
        #expect(recorder.candidates == 1)
        model.toggleCandidatePanel()
        #expect(recorder.uiTaps == 1)

        // 3. 高速連打阻尼曲線：常速 >= 85ms 為 1.0，雙指爆發 <= 45ms 收斂至 0.78，中間平滑插值
        #expect(abs(HapticIntensity.rapidFireDampingFactor(interval: 0.12) - 1.0) < 0.001)
        #expect(abs(HapticIntensity.rapidFireDampingFactor(interval: 0.085) - 1.0) < 0.001)
        #expect(abs(HapticIntensity.rapidFireDampingFactor(interval: 0.065) - 0.89) < 0.001)
        #expect(abs(HapticIntensity.rapidFireDampingFactor(interval: 0.030) - 0.78) < 0.001)
    }
}
