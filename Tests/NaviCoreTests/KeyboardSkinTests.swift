import Foundation
import CoreGraphics
import Testing
import NaviCore
@testable import NaviKeyboardUI

struct KeyboardSkinTests {
    @Test func allSkinsPreserveExactHitAndHeightGeometry() {
        let base = NaviKeyboardTheme.standard
        for skin in KeyboardSkinID.allCases {
            let theme = NaviKeyboardTheme.theme(for: skin)
            #expect(theme.skinID == skin)
            #expect(theme.keyHeight == base.keyHeight)
            #expect(theme.keySpacing == base.keySpacing)
            #expect(theme.rowSpacing == base.rowSpacing)
            #expect(theme.horizontalPadding == base.horizontalPadding)
            #expect(theme.keysAreaHeight == base.keysAreaHeight)
            let expectedLift: CGFloat = (skin == .system) ? 0 : 5
            #expect(theme.bottomPadding == base.bottomPadding + expectedLift)
            #expect(theme.totalHeight == base.totalHeight + expectedLift)
            #expect(theme.height(showingDictionaryPopup: true) == base.height(showingDictionaryPopup: true) + expectedLift)
        }
    }

    @Test func capStylesAndPreferencesBehaveCorrectly() throws {
        #expect(NaviKeyboardTheme.theme(for: .system).capStyle == .flat)
        #expect(NaviKeyboardTheme.theme(for: .tanakh).capStyle == .manuscriptSeal)

        let suite = "navi.skin.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        #expect(KeyboardSkinPreferences.activeSkin(from: defaults) == .system)

        defaults.set(KeyboardSkinID.tanakh.rawValue, forKey: NaviSettingsKey.keyboardSkin)
        #expect(KeyboardSkinPreferences.activeSkin(from: defaults) == .tanakh)

        defaults.set("unknown_skin", forKey: NaviSettingsKey.keyboardSkin)
        #expect(KeyboardSkinPreferences.activeSkin(from: defaults) == .system)
    }

    @Test func allSkinStringsHaveSimplifiedTranslations() {
        for skin in KeyboardSkinID.allCases {
            #expect(NaviI18n.uiTable[skin.title] != nil)
            #expect(NaviI18n.uiTable[skin.subtitle] != nil)
        }
        #expect(NaviI18n.uiTable["樣式"] == "样式")
        #expect(NaviI18n.uiTable["調皮膚需要扗系統設定裏向開啟「允許完全取用」，鍵盤擴展再好讀到儂揀个外觀。"] != nil)
    }

    @MainActor
    @Test func everyButtonInteractionTriggersFeedbackAndModeSwitchClearsPressState() {
        final class CountingFeedback: KeyFeedback {
            var count = 0
            func keyDown(_ action: KeyAction) { count += 1 }
        }
        let session = InputSession(output: BufferTextOutput())
        let model = KeyboardViewModel(session: session)
        let fb = CountingFeedback()
        model.feedback = fb

        // 展開／收起候選面板必須觸發回饋
        model.toggleCandidatePanel()
        #expect(fb.count == 1)
        model.toggleCandidatePanel()
        #expect(fb.count == 2)

        // 顏文字候選點選必須觸發回饋
        model.handle(.kaomoji)
        let kaomoji = model.displayedCandidates[0]
        model.select(kaomoji)
        #expect(fb.count == 3)

        // 切換 123 / #+= / ABC 時必須清除上一頁座標殘留的按下狀態
        model.setKeyPressed(row: 2, col: 6)
        #expect(model.pressState(row: 2, col: 6).isPressed)
        model.handle(.mode(.symbols))
        #expect(!model.pressState(row: 2, col: 6).isPressed)
    }

    @MainActor
    @Test func candidatePanelIncrementalPaginationMatchesFullLayout() {
        let kaomojiCandidates = KeyboardViewModel.kaomoji.map { text in
            Candidate(text: text, reading: "", matchedInput: "", kind: .lexicon)
        }
        let mixedSamples = [
            "儂", "儂好", "上海閑話", "𡢿", "齈", "😊", "🎉",
            "詞庫老好喫", "一二三四五六七八九十", "扗許", "謝謝儂", "早安"
        ]
        let mixedCandidates = (0..<185).map { (idx: Int) in
            let text = mixedSamples[idx % mixedSamples.count]
            return Candidate(
                text: text,
                reading: "a",
                matchedInput: "a",
                kind: idx % 5 == 0 ? .mandarin : .lexicon
            )
        }

        for dataset in [kaomojiCandidates, mixedCandidates] {
            let width: CGFloat = 378
            let xOffset: CGFloat = 6
            let expected = CandidatePanelRows.frames(
                dataset,
                columns: CandidatePanel.columnsCount,
                width: width,
                rowHeight: CandidatePanel.rowHeight
            ).map { $0.offsetBy(dx: xOffset, dy: 0) }

            for pageSize in [60, 7, 1] {
                var state = CandidatePanelRows.IncrementalState()
                while state.laidOutCount < dataset.count {
                    CandidatePanelRows.appendNextPage(
                        into: &state,
                        candidates: dataset,
                        pageSize: pageSize,
                        columns: CandidatePanel.columnsCount,
                        width: width,
                        rowHeight: CandidatePanel.rowHeight,
                        xOffset: xOffset
                    )
                }
                #expect(state.laidOutCount == dataset.count)
                #expect(state.frames.count == expected.count)
                for (actual, target) in zip(state.frames, expected) {
                    #expect(abs(actual.origin.x - target.origin.x) < 0.001)
                    #expect(abs(actual.origin.y - target.origin.y) < 0.001)
                    #expect(abs(actual.size.width - target.size.width) < 0.001)
                    #expect(abs(actual.size.height - target.size.height) < 0.001)
                }
            }
        }
    }
}
