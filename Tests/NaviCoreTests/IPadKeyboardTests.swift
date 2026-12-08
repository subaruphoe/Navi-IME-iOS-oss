import CoreGraphics
import Foundation
import Testing
import NaviCore
import NaviLexiconData
@testable import NaviKeyboardUI

struct IPadKeyboardTests {
    @Test func layoutClassResolutionProtectsPhoneLandscapeAndFloatingPad() {
        // iPhone 直屏與橫屏（即使寬度超過 850pt）一律維持 .compact，避免橫屏鍵盤佔滿整個螢幕高度
        #expect(NaviKeyboardTheme.resolveLayoutClass(isPadIdiom: false, containerWidth: 393) == .compact)
        #expect(NaviKeyboardTheme.resolveLayoutClass(isPadIdiom: false, containerWidth: 852) == .compact)
        #expect(NaviKeyboardTheme.resolveLayoutClass(isPadIdiom: false, containerWidth: 956) == .compact)

        // iPad 雙指捏合浮動小鍵盤（~320pt）與窄視窗（<600pt）自動退回 10 鍵 .compact
        #expect(NaviKeyboardTheme.resolveLayoutClass(isPadIdiom: true, containerWidth: 320) == .compact)
        #expect(NaviKeyboardTheme.resolveLayoutClass(isPadIdiom: true, containerWidth: 599) == .compact)

        // iPad 豎屏全寬（iPad mini 744pt、Air/Pro 11" 820–834pt）走 .padPortrait
        #expect(NaviKeyboardTheme.resolveLayoutClass(isPadIdiom: true, containerWidth: 744) == .padPortrait)
        #expect(NaviKeyboardTheme.resolveLayoutClass(isPadIdiom: true, containerWidth: 834) == .padPortrait)

        // iPad Pro 13" 豎屏（1024pt）與所有 iPad 橫屏（1133–1366pt）走 .padLandscape
        #expect(NaviKeyboardTheme.resolveLayoutClass(isPadIdiom: true, containerWidth: 1024) == .padLandscape)
        #expect(NaviKeyboardTheme.resolveLayoutClass(isPadIdiom: true, containerWidth: 1194) == .padLandscape)
        #expect(NaviKeyboardTheme.resolveLayoutClass(isPadIdiom: true, containerWidth: 1366) == .padLandscape)
    }

    @Test(arguments: [
        (KeyboardLayoutClass.padPortrait, CGFloat(834)),
        (KeyboardLayoutClass.padLandscape, CGFloat(1194)),
    ])
    func padFullLayoutsAlignEdgeToEdgeWithZeroDeadZones(layoutClass: KeyboardLayoutClass, totalWidth: CGFloat) throws {
        let theme = NaviKeyboardTheme.theme(for: .system, layoutClass: layoutClass)
        let metrics = KeyMetrics(totalWidth: totalWidth, theme: theme)

        let configs: [KeyboardLayout] = [
            .make(mode: .letters, showsNextKeyboardKey: false, letters: .qwerty, isEnglish: false, layoutClass: layoutClass),
            .make(mode: .letters, showsNextKeyboardKey: true, letters: .qwerty, isEnglish: true, layoutClass: layoutClass),
            .make(mode: .letters, showsNextKeyboardKey: false, letters: .dvorak, isEnglish: false, layoutClass: layoutClass),
            .make(mode: .numbers, showsNextKeyboardKey: true, currency: "¥", layoutClass: layoutClass),
            .make(mode: .symbols, showsNextKeyboardKey: false, layoutClass: layoutClass),
        ]

        for layout in configs {
            #expect(layout.rows.count == 4)
            // 前三行均為精確 11.50 單位固定行
            for r in 0..<3 {
                let unitSum = layout.rows[r].reduce(CGFloat(0)) { acc, spec in
                    if case .units(let u) = spec.width { return acc + u }
                    return acc
                }
                #expect(abs(unitSum - 11.50) < 0.001)
            }

            // 每一行（含底列彈性空白鍵）右緣皆精確貼齊右側內距，且水平觸控領地 100% 覆蓋 0...totalWidth 無死區
            for row in layout.rows {
                let widths = metrics.widths(for: row)
                let cols = metrics.hitColumns(for: row, widths: widths, totalWidth: totalWidth, padding: theme.horizontalPadding)
                let tappable = row.indices.filter { row[$0].action != .spacer }
                let firstIdx = try #require(tappable.first)
                let lastIdx = try #require(tappable.last)

                #expect(cols[firstIdx].hitMinX == 0)
                #expect(abs(cols[lastIdx].hitMaxX - totalWidth) < 0.001)
                #expect(abs(cols[lastIdx].visualMinX + cols[lastIdx].visualWidth - (totalWidth - theme.horizontalPadding)) < 0.001)

                for (a, b) in zip(tappable, tappable.dropFirst()) where b == a + 1 {
                    #expect(abs(cols[a].hitMaxX - cols[b].hitMinX) < 0.001)
                }
                let sumHits = cols.map(\.hitWidth).reduce(0, +)
                #expect(abs(sumHits - totalWidth) < 0.01)
            }
        }
    }

    @Test(arguments: [LetterLayout.qwerty, .dvorak])
    func padAmbiguityResolverCoversAll26Letters(_ letters: LetterLayout) throws {
        let totalWidth: CGFloat = 1194
        let theme = NaviKeyboardTheme.theme(for: .system, layoutClass: .padLandscape)
        let rows = KeyboardLayout.make(mode: .letters, showsNextKeyboardKey: false, letters: letters, layoutClass: .padLandscape).rows
        let m = KeyMetrics(totalWidth: totalWidth, theme: theme)
        let cols = rows.map { m.hitColumns(for: $0, widths: m.widths(for: $0), totalWidth: totalWidth, padding: theme.horizontalPadding) }
        let r = try #require(KeyAmbiguityResolver(rows: rows, columns: cols, keyHeight: theme.keyHeight, rowSpacing: theme.rowSpacing, keySpacing: theme.keySpacing))
        #expect(r.keys.count == 26)

        for row in rows {
            let chars: [Character] = row.compactMap {
                if case .character(let s) = $0.action, s.count == 1, let c = s.first, c.isLetter { return c }
                return nil
            }
            for (x, y) in zip(chars, chars.dropFirst()) {
                let ax = try #require(r.center(of: x))
                let by = try #require(r.center(of: y))
                let mid = CGPoint(x: ax.x + (by.x - ax.x) * 0.45, y: ax.y + (by.y - ax.y) * 0.45)
                #expect(r.alternative(for: x, at: mid) == y)
            }
        }
    }

    @Test func padNative11KeyStructureAndFlickMappings() {
        let zh = KeyboardLayout.make(mode: .letters, showsNextKeyboardKey: true, letters: .qwerty, isEnglish: false, layoutClass: .padPortrait)
        // 首行 q-p (下滑 1-0) + 右側 Delete
        #expect(zh.rows[0].last?.action == .delete)
        let topFlicks = zh.rows[0].dropLast().compactMap(\.flickDown)
        #expect(topFlicks == ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"])

        // 第二行 左留白 + a-l + 右側 Return
        #expect(zh.rows[1].first?.action == .spacer)
        #expect(zh.rows[1].last?.action == .returnKey)

        // 第三行 左右雙 Shift + 逗號（下滑「！」）+ 句號（下滑「？」）
        #expect(zh.rows[2].first?.action == .shift)
        #expect(zh.rows[2].last?.action == .shift)
        let comma = zh.rows[2].first { $0.id == "pad.comma" }
        let period = zh.rows[2].first { $0.id == "pad.period" }
        #expect(comma?.action == .character("，"))
        #expect(comma?.flickDown == "！")
        #expect(period?.action == .character("。"))
        #expect(period?.flickDown == "？")

        // 底列 123 + globe + space + 123 + 收起鍵盤
        #expect(zh.rows[3].first?.action == .mode(.numbers))
        #expect(zh.rows[3].contains { $0.action == .nextKeyboard })
        #expect(zh.rows[3].contains { $0.action == .space })
        #expect(zh.rows[3].last?.action == .dismissKeyboard)

        // 英文模式逗句號與下滑半角驚嘆號／問號
        let en = KeyboardLayout.make(mode: .letters, showsNextKeyboardKey: false, letters: .qwerty, isEnglish: true, layoutClass: .padLandscape)
        #expect(en.rows[2].first { $0.id == "pad.comma" }?.flickDown == "!")
        #expect(en.rows[2].first { $0.id == "pad.period" }?.flickDown == "?")
        #expect(en.rows[1].first { $0.action == .character("l") }?.flickDown == "'")
    }

    @MainActor
    @Test func flickDownCommitsLiterallyAndAtomicallyDuringComposing() throws {
        let url = try #require(NaviLexiconData.databaseURL)
        let engine = try NaviLexiconEngine(databaseURL: url, options: EngineOptions())
        let output = BufferTextOutput()
        let session = InputSession(engine: engine, output: output)
        let model = KeyboardViewModel(session: session)
        model.feedback = SilentKeyFeedback()
        model.layoutClass = .padLandscape

        // 1. 單鍵下滑 q → "1"（不進組字、不輸出 q）
        let tQ = model.pressBegan(.character("q"))
        #expect(model.commitFlickDown(token: tQ, flick: "1"))
        #expect(output.text == "1")
        #expect(!session.isComposing)

        // 2. 組字中在句號鍵下滑 → 首選「儂好」與「？」原子合併依序上屏為「儂好？」，絕不倒置
        output.text = ""
        for ch in "nonhau" {
            let tok = model.pressBegan(.character(String(ch)))
            model.pressEnded(tok, action: .character(String(ch)))
        }
        #expect(session.isComposing)
        model.beginVariantKeyPress(.character("。"))
        #expect(model.commitVariantFlickDown("？"))
        #expect(output.text == "儂好？")
        #expect(!session.isComposing)

        // 3. 組字中即使下滑輸出單引號 "'"，也必須視為字面量標點而非分詞符
        output.text = ""
        for ch in "nonhau" {
            let tok = model.pressBegan(.character(String(ch)))
            model.pressEnded(tok, action: .character(String(ch)))
        }
        let tL = model.pressBegan(.character("l"))
        #expect(model.commitFlickDown(token: tL, flick: "'"))
        #expect(output.text == "儂好'")
        #expect(!session.isComposing)

        // 4. 雙指重疊已提前作為字母送出時，延後到達的 commitFlickDown 安全忽略、不重複輸出符號
        output.text = ""
        let tN = model.pressBegan(.character("n"))
        let tO = model.pressBegan(.character("o")) // 觸發雙指重疊立即送出 "no"
        #expect(session.rawInput == "no")
        #expect(!model.commitFlickDown(token: tN, flick: "；"))
        model.pressEnded(tO, action: .character("o"))
        #expect(session.rawInput == "no")

        // 5. 底列右下角收起鍵盤動作回調
        var dismissed = 0
        model.onDismissKeyboard = { dismissed += 1 }
        model.handle(.dismissKeyboard)
        #expect(dismissed == 1)
    }

    @Test(arguments: [KeyboardLayoutClass.padPortrait, .padLandscape])
    func allSkinsPreserveGeometryAndSecondaryMenuBoundsOnPad(_ layoutClass: KeyboardLayoutClass) {
        let base = NaviKeyboardTheme.theme(for: .system, layoutClass: layoutClass)
        let menu = SecondaryMenuLayout(
            count: 5,
            keyCenterX: 300,
            keyboardWidth: layoutClass == .padPortrait ? 834 : 1194,
            margin: base.horizontalPadding,
            preferredSlotWidth: layoutClass.secondaryMenuPreferredSlotWidth,
            slotHeight: layoutClass.secondaryMenuSlotHeight
        )
        // 首行符號鍵彈出二級選單時，不得超出工具列 + 頂部內距範圍
        #expect(menu.height + 1 <= base.topBarHeight + 2 + 7)

        for skin in KeyboardSkinID.allCases {
            let t = NaviKeyboardTheme.theme(for: skin, layoutClass: layoutClass)
            #expect(t.layoutClass == layoutClass)
            #expect(t.keyHeight == base.keyHeight)
            #expect(t.keySpacing == base.keySpacing)
            #expect(t.rowSpacing == base.rowSpacing)
            #expect(t.horizontalPadding == base.horizontalPadding)
            #expect(t.keysAreaHeight == base.keysAreaHeight)
            let expectedLift: CGFloat = (skin == .system) ? 0 : 5
            #expect(t.bottomPadding == base.bottomPadding + expectedLift)
        }
    }

    @MainActor
    @Test(arguments: [KeyboardLayoutClass.padPortrait, .padLandscape])
    func padCandidatePanelPaginationMatchesFullMultiColumnLayout(_ layoutClass: KeyboardLayoutClass) {
        let samples = ["儂", "儂好", "上海閑話", "詞庫老好喫", "😊", "扗許", "謝謝儂", "一二三四五六七八"]
        let dataset = (0..<160).map { idx in
            Candidate(
                text: samples[idx % samples.count],
                reading: "a",
                matchedInput: "a",
                kind: idx % 4 == 0 ? .mandarin : .lexicon
            )
        }
        let width: CGFloat = layoutClass == .padPortrait ? 822 : 1178
        let cols = layoutClass.candidatePanelColumns
        let rowHeight = layoutClass.candidatePanelRowHeight

        let expected = CandidatePanelRows.frames(dataset, columns: cols, width: width, rowHeight: rowHeight)
        var state = CandidatePanelRows.IncrementalState()
        while state.laidOutCount < dataset.count {
            CandidatePanelRows.appendNextPage(
                into: &state,
                candidates: dataset,
                pageSize: 60,
                columns: cols,
                width: width,
                rowHeight: rowHeight
            )
        }
        #expect(state.frames.count == expected.count)
        for (a, b) in zip(state.frames, expected) {
            #expect(abs(a.origin.x - b.origin.x) < 0.001)
            #expect(abs(a.origin.y - b.origin.y) < 0.001)
            #expect(abs(a.size.width - b.size.width) < 0.001)
            #expect(abs(a.size.height - b.size.height) < 0.001)
        }
    }

    @MainActor
    @Test(arguments: [
        (KeyboardLayoutClass.compact, CGFloat(393)),
        (KeyboardLayoutClass.padPortrait, CGFloat(834)),
        (KeyboardLayoutClass.padLandscape, CGFloat(1194)),
    ])
    func nextKeyboardPlacementAndPressLifecycle(layoutClass: KeyboardLayoutClass, totalWidth: CGFloat) throws {
        let session = InputSession(output: BufferTextOutput())
        let model = KeyboardViewModel(session: session, showsNextKeyboardKey: false)
        model.feedback = SilentKeyFeedback()
        model.layoutClass = layoutClass
        let theme = NaviKeyboardTheme.theme(for: .system, layoutClass: layoutClass)

        // 未啟用地球鍵時，不掛載地球鍵觸控區域
        let hiddenGeo = KeyGridGeometry(totalWidth: totalWidth, model: model, theme: theme)
        #expect(hiddenGeo.nextKeyboardPlacement == nil)

        // 啟用地球鍵時，字母／數字／符號各頁均精確定位於底列第 2 鍵（row 3, col 1），視覺錨點與無死區領地完全吻合
        model.showsNextKeyboardKey = true
        for mode in [KeyboardMode.letters, .numbers, .symbols] {
            model.mode = mode
            let geo = KeyGridGeometry(totalWidth: totalWidth, model: model, theme: theme)
            let placement = try #require(geo.nextKeyboardPlacement)
            #expect(placement.row == 3)
            #expect(placement.col == 1)

            let col = geo.columns[3][1]
            let expectedVisualY = 3 * (theme.keyHeight + theme.rowSpacing)
            #expect(abs(placement.visualFrame.minX - col.visualMinX) < 0.001)
            #expect(abs(placement.visualFrame.minY - expectedVisualY) < 0.001)
            #expect(abs(placement.visualFrame.width - col.visualWidth) < 0.001)
            #expect(abs(placement.visualFrame.height - theme.keyHeight) < 0.001)

            let surfaceHitRect = placement.hitBounds.offsetBy(dx: placement.visualFrame.minX, dy: placement.visualFrame.minY)
            #expect(abs(surfaceHitRect.minX - col.hitMinX) < 0.001)
            #expect(abs(surfaceHitRect.maxX - col.hitMaxX) < 0.001)
            #expect(abs(surfaceHitRect.minY - geo.rowMaxYs[2]) < 0.001)
            #expect(abs(surfaceHitRect.maxY - (theme.keysAreaHeight + 16)) < 0.001)
        }

        // 按下地球鍵時：先提交尚未放開的雙指快打字母並收起符號選單，但不在按下瞬間直接跳轉下隻鍵盤（留給 handleInputModeList 判定短按或長按列表）
        model.mode = .letters
        var nextKeyboardCount = 0
        model.onNextKeyboard = { nextKeyboardCount += 1 }
        _ = model.pressBegan(.character("n"))
        model.beginSecondaryMenu(options: ["，", ","], row: 3, keyCenterX: 120, keyboardWidth: totalWidth, margin: theme.horizontalPadding)
        #expect(model.showsSecondaryMenu)

        model.beginNextKeyboardPress()
        #expect(session.rawInput == "n")
        #expect(!model.showsSecondaryMenu)
        #expect(nextKeyboardCount == 0)

        model.handle(.nextKeyboard)
        #expect(nextKeyboardCount == 1)
    }

    @MainActor
    @Test func padFullWidthOverridesT9PreferenceInEngineAndRecognizesEnglish() throws {
        let engine = try NaviLexiconEngine(
            databaseURL: try #require(NaviLexiconData.databaseURL),
            t9DatabaseURL: NaviLexiconData.t9DatabaseURL,
            memory: UserMemoryStore(defaults: nil)
        )
        let out = BufferTextOutput()
        let session = InputSession(engine: engine, output: out)
        let model = KeyboardViewModel(session: session)
        model.feedback = SilentKeyFeedback()
        model.enhancedTypoCorrection = true
        model.letterLayout = .t9

        // 1. 緊湊狀態下維持九鍵
        #expect(model.usesT9Grid)
        #expect(model.effectiveLetterLayout == .t9)
        #expect(engine.options.letterLayout == .t9)
        #expect(!model.effectiveEnhancedTypoCorrection)

        // 2. 切換至 iPad 豎屏全寬：UI 與引擎必須同步降級為 26 鍵 QWERTY 並恢復增強糾錯與 R4 英語識別
        model.layoutClass = .padPortrait
        #expect(!model.usesT9Grid)
        #expect(model.letterLayout == .t9)
        #expect(model.effectiveLetterLayout == .qwerty)
        #expect(engine.options.letterLayout == .qwerty)
        #expect(model.effectiveEnhancedTypoCorrection == model.enhancedTypoCorrection)

        for ch in "apple" { session.type(String(ch)) }
        #expect(session.candidates.first?.kind == .english)
        #expect(session.candidates.first?.text == "apple")
        session.clearComposing()

        // 3. 橫屏全寬下切換至普通話模式同樣正確識別 R4 英語（"wifi" -> "WiFi"）
        model.layoutClass = .padLandscape
        #expect(model.effectiveLetterLayout == .qwerty)
        #expect(engine.options.letterLayout == .qwerty)
        model.setMandarinMode(true)
        for ch in "wifi" { session.type(String(ch)) }
        #expect(session.candidates.first?.kind == .english)
        #expect(session.candidates.first?.text == "WiFi")
        session.clearComposing()
        model.setMandarinMode(false)

        // 4. 捏合退回浮動小鍵盤 (.compact) 時無縫恢復九鍵與停用 26 鍵增強糾錯
        model.layoutClass = .compact
        #expect(model.usesT9Grid)
        #expect(model.effectiveLetterLayout == .t9)
        #expect(engine.options.letterLayout == .t9)
        #expect(!model.effectiveEnhancedTypoCorrection)
    }
}
