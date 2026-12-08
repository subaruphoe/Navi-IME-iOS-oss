import Foundation
import Testing
@testable import NaviCore
@testable import NaviKeyboardUI

@MainActor
struct InputSessionTests {
    func makeSession() -> (InputSession, BufferTextOutput) {
        let output = BufferTextOutput()
        let session = InputSession(output: output)
        return (session, output)
    }

    func type(_ s: String, into session: InputSession) {
        for c in s { session.type(String(c)) }
    }

    @Test func exactMatchIsFirstCandidate() {
        let (session, _) = makeSession()
        type("nonhau", into: session)
        #expect(session.candidates.first?.text == "儂好")
    }

    @Test func spaceCommitsBestCandidate() {
        let (session, output) = makeSession()
        type("zaonhe", into: session)
        session.space()
        #expect(output.text == "上海")
        #expect(!session.isComposing)
    }

    @Test func partialSelectionKeepsRemainder() {
        let (session, output) = makeSession()
        type("nonhau", into: session)
        let non = try! #require(session.candidates.first { $0.text == "儂" })
        session.select(non)
        #expect(session.rawInput == "hau")
        #expect(session.preeditSelectedText == "儂")
        #expect(output.text.isEmpty)
        session.select(session.candidates.first!)
        #expect(output.text == "儂好")
    }

    @Test func backspaceRestoresSelectedSegment() throws {
        nonisolated final class RecordingEngine: InputEngine, @unchecked Sendable {
            let base = SampleLexiconEngine()
            var recorded: [(String, String)] = []
            func candidates(for input: String, limit: Int) -> [Candidate] {
                base.candidates(for: input, limit: limit)
            }
            func preeditDisplay(for input: String) -> String {
                base.preeditDisplay(for: input)
            }
            func recordSelection(input: String, candidate: Candidate, previousContext: String?) {
                recorded.append((input, candidate.traditionalText))
            }
        }

        let engine = RecordingEngine()
        let output = BufferTextOutput()
        let session = InputSession(engine: engine, output: output)

        // 1. 對齊官方拼音：長拼音選一個前綴字後直接按 Backspace，立即撤銷該次選字並完整保留後續未轉拼音
        type("nonhau", into: session)
        let non = try #require(session.candidates.first { $0.text == "儂" })
        session.select(non)
        #expect(session.preeditSelectedText == "儂")
        #expect(session.rawInput == "hau")
        // 尚未正式上屏前不寫入選詞記憶，防止誤選撤銷污染記憶
        #expect(engine.recorded.isEmpty)

        session.deleteBackward() // 撤銷「儂」，無損拼回 "nonhau"
        #expect(session.selectedSegments.isEmpty)
        #expect(session.rawInput == "nonhau")
        #expect(session.candidates.first?.text == "儂好")

        // 再按一次 Backspace 才刪除末尾拼音字母
        session.deleteBackward()
        #expect(session.rawInput == "nonha")
        session.type("u")
        #expect(session.rawInput == "nonhau")

        // 2. 多段連續選字後按 Backspace：依後進先出逐段撤銷選字，後續拼音全部保留
        session.reset()
        type("nonhauaqla", into: session)
        session.select(try #require(session.candidates.first { $0.text == "儂" }))
        #expect(session.rawInput == "hauaqla")
        session.select(try #require(session.candidates.first { $0.text == "好" }))
        #expect(session.preeditSelectedText == "儂好")
        #expect(session.rawInput == "aqla")

        session.deleteBackward() // 先撤銷「好」
        #expect(session.preeditSelectedText == "儂")
        #expect(session.rawInput == "hauaqla")

        session.deleteBackward() // 再撤銷「儂」
        #expect(session.selectedSegments.isEmpty)
        #expect(session.rawInput == "nonhauaqla")

        // 3. 若選字後又繼續補打新字母，先按順序刪掉新補打的字母，回到選字當下後再撤銷選字
        session.select(try #require(session.candidates.first { $0.text == "儂" }))
        #expect(session.rawInput == "hauaqla")
        session.type("x")
        #expect(session.rawInput == "hauaqlax")

        session.deleteBackward() // 先刪剛補打的 'x'
        #expect(session.preeditSelectedText == "儂")
        #expect(session.rawInput == "hauaqla")

        session.deleteBackward() // 再撤銷「儂」
        #expect(session.selectedSegments.isEmpty)
        #expect(session.rawInput == "nonhauaqla")

        // 4. 正式完成分段選詞上屏時，各段記憶與自組詞正常記錄
        session.reset()
        type("nonhau", into: session)
        session.select(try #require(session.candidates.first { $0.text == "儂" }))
        session.select(try #require(session.candidates.first { $0.text == "好" }))
        #expect(output.text == "儂好")
        #expect(engine.recorded.contains { $0.0 == "non" && $0.1 == "儂" })
        #expect(engine.recorded.contains { $0.0 == "hau" && $0.1 == "好" })
    }

    @Test func returnCommitsRawLetters() {
        let (session, output) = makeSession()
        type("abc", into: session)
        session.returnKey()
        #expect(output.text == "abc")
    }

    @Test func punctuationCommitsThenInserts() {
        let (session, output) = makeSession()
        type("aqla", into: session)
        session.type("，")
        #expect(output.text == "阿拉，")
    }

    @Test func initialsAbbreviation() {
        let engine = SampleLexiconEngine()
        #expect(engine.candidates(for: "zh", limit: 5).contains { $0.text == "上海" })
    }
}


@MainActor
struct InlinePreeditTests {
    @Test func markedTextFollowsComposition() {
        let output = BufferTextOutput(text: "前")
        let session = InputSession(output: output)
        for c in "nonhau" { session.type(String(c)) }
        #expect(output.markedText == session.inlinePreeditText)
        #expect(output.text == "前")
        session.select(session.candidates.first { $0.text == "儂" }!)
        #expect(output.markedText.hasPrefix("儂"))
        session.space()
        #expect(output.markedText.isEmpty)
        #expect(output.text == "前儂好")
    }

    @Test func deletingAllClearsMarkedText() {
        let output = BufferTextOutput()
        let session = InputSession(output: output)
        session.type("a"); session.type("q")
        session.deleteBackward(); session.deleteBackward()
        #expect(output.markedText.isEmpty)
        #expect(output.text.isEmpty)
    }

    @Test func disabledFallsBackToInsert() {
        let output = BufferTextOutput()
        let session = InputSession(output: output)
        session.usesInlinePreedit = false
        for c in "zaonhe" { session.type(String(c)) }
        #expect(output.markedText.isEmpty)
        session.space()
        #expect(output.text == "上海")
    }

    @Test func repeatDeleteTriggersFeedbackForEveryCharacterUntilEmpty() {
        @MainActor
        final class RecordingFeedback: KeyFeedback {
            var actions: [KeyAction] = []
            func keyDown(_ action: KeyAction) {
                actions.append(action)
            }
        }

        let output = BufferTextOutput(text: "上海")
        let session = InputSession(output: output)
        let model = KeyboardViewModel(session: session)
        let spy = RecordingFeedback()
        model.feedback = spy

        session.type("n")
        session.type("o")
        #expect(session.rawInput == "no")

        // 長按連刪：依序刪掉組字 'o', 'n'，再刪掉已上屏的 '海', '上'，每步都應觸發 .delete 震動回饋
        #expect(model.performRepeatDelete() == true)
        #expect(session.rawInput == "n")
        #expect(spy.actions.count == 1)

        #expect(model.performRepeatDelete() == true)
        #expect(session.rawInput.isEmpty)
        #expect(spy.actions.count == 2)

        #expect(model.performRepeatDelete() == true)
        #expect(output.text == "上")
        #expect(spy.actions.count == 3)

        #expect(model.performRepeatDelete() == true)
        #expect(output.text.isEmpty)
        #expect(spy.actions.count == 4)

        // 已無任何內容可刪時，連刪不再觸發震動
        #expect(model.performRepeatDelete() == false)
        #expect(spy.actions.count == 4)
    }

    @Test func spaceTrackpadMovesCursorWithoutInsertingSpace() {
        let output = BufferTextOutput(text: "上海閑話")
        let session = InputSession(output: output)
        let model = KeyboardViewModel(session: session)
        model.feedback = SilentKeyFeedback()

        // 1. 一般點按空白鍵（未進入觸控板模式）：放開時插入空白
        model.beginSpacePress()
        model.endSpacePress()
        #expect(output.text == "上海閑話 ")
        #expect(!model.isTrackpadMode)

        // 2. 按住空白鍵進入觸控板模式並左右滑動：移動游標且放開時不額外插入空白
        model.beginSpacePress()
        model.activateTrackpadMode()
        #expect(model.isTrackpadMode)
        model.moveCursor(by: -2)
        model.moveCursor(by: 1)
        model.endSpacePress()
        #expect(!model.isTrackpadMode)
        #expect(output.cursorOffset == -1)
        #expect(output.text == "上海閑話 ")
    }

    @Test func longPressReturnForcesNewlineWhenEnabled() {
        let output = BufferTextOutput(text: "儂好")
        let session = InputSession(output: output)
        let model = KeyboardViewModel(session: session)
        model.feedback = SilentKeyFeedback()

        // 默認關閉「撳牢 Enter 強制換行」
        #expect(!model.longPressReturnForNewline)
        model.returnKeyKind = .send
        #expect(!model.usesLongPressReturnForNewline)

        // 開啟選項後，在 .send 場景下長按 Enter 可強制換行且放開時不再觸發二次 Enter
        model.longPressReturnForNewline = true
        #expect(model.usesLongPressReturnForNewline)
        #expect(model.returnSymbolName == "arrow.up")

        model.beginReturnPress()
        model.triggerLongPressReturnNewline()
        #expect(model.isForcingNewlineReturn)
        #expect(model.returnSymbolName == "return.left")
        #expect(output.text == "儂好\n")

        model.endReturnPress()
        #expect(!model.isForcingNewlineReturn)
        #expect(output.text == "儂好\n")

        // 組字中長按 Enter：將當前原碼連同換行符一併上屏（短按則是僅確認原碼不換行）
        session.type("z")
        session.type("a")
        #expect(session.isComposing)
        model.beginReturnPress()
        model.triggerLongPressReturnNewline()
        model.endReturnPress()
        #expect(!session.isComposing)
        #expect(output.text == "儂好\nza\n")
    }

    @Test func commaKeyDuringComposingPlacesPunctuationAfterCandidateEvenUnderTIBatching() {
        /// 模擬 iOS `UITextDocumentProxy` (`TIKeyboardOutput`) 同批次執行順序：
        /// 同一同步批次中若同時有 `insertText` 與 `setMarkedText + unmarkText`，宿主會先執行 `insertionText` 再套用組字結果。
        @MainActor
        final class TIBatchSimulatingOutput: TextOutput {
            var committed = ""
            var markedText = ""
            private var batchInsertion = ""
            private var batchMarked: String?
            private var batchUnmark = false
            var supportsMarkedText: Bool { true }

            func beginTurn() {
                batchInsertion = ""
                batchMarked = nil
                batchUnmark = false
            }

            func flushTurn() {
                // TIKeyboardOutput 先套用 insertionText，再套用 markedText / unmarkIfNecessary
                if !batchInsertion.isEmpty {
                    markedText = ""
                    committed += batchInsertion
                }
                if let m = batchMarked {
                    markedText = m
                }
                if batchUnmark {
                    committed += markedText
                    markedText = ""
                }
                beginTurn()
            }

            func insert(_ text: String) { batchInsertion += text }
            func deleteBackward() {}
            func setMarkedText(_ text: String) { batchMarked = text }
            func unmarkText() { batchUnmark = true }
        }

        let output = TIBatchSimulatingOutput()
        let session = InputSession(output: output)
        let model = KeyboardViewModel(session: session)
        model.feedback = SilentKeyFeedback()

        // 1. 正常打字後直接按底列中文逗號鍵（帶 variants）：必須以單次 setMarkedText+unmarkText 原子上屏「儂好，」，絕不能變成「，儂好」
        for c in "nonhau" {
            output.beginTurn()
            let tok = model.pressBegan(.character(String(c)))
            model.pressEnded(tok, action: .character(String(c)))
            output.flushTurn()
        }
        #expect(output.markedText == session.inlinePreeditText)

        output.beginTurn()
        model.beginVariantKeyPress(.character("，"))
        model.endVariantKeyPress()
        output.flushTurn()
        #expect(output.committed == "儂好，")
        #expect(output.markedText.isEmpty)

        // 2. 雙指快打：末字母 a 尚未抬起、甚至 pressBegan 呼叫晚於逗號鍵到達時，仍按真實觸點時間先後上屏「阿拉，」而非「，阿拉」
        let t0 = Date()
        for (i, c) in "aql".enumerated() {
            output.beginTurn()
            let t = t0.addingTimeInterval(Double(i) * 0.02)
            let tok = model.pressBegan(.character(String(c)), time: t)
            model.pressEnded(tok, action: .character(String(c)))
            output.flushTurn()
        }
        output.beginTurn()
        // 逗號鍵觸點在 t0 + 0.08，但因批次延遲比 'a' (t0 + 0.06) 先送達
        model.beginVariantKeyPress(.character("，"), time: t0.addingTimeInterval(0.08))
        let tokA = model.pressBegan(.character("a"), time: t0.addingTimeInterval(0.06))
        model.endVariantKeyPress()
        model.pressEnded(tokA, action: .character("a"))
        output.flushTurn()
        #expect(output.committed == "儂好，阿拉，")

        // 3. 按下逗號鍵尚未抬起時另一指已按下後續字母：按下後續字母該幀立即提交前詞＋逗號，抬起後續字母時進入新組字
        output.beginTurn()
        let tokZ = model.pressBegan(.character("z"), time: t0.addingTimeInterval(0.10))
        model.pressEnded(tokZ, action: .character("z"))
        output.flushTurn()
        output.beginTurn()
        let tokH = model.pressBegan(.character("h"), time: t0.addingTimeInterval(0.12))
        model.pressEnded(tokH, action: .character("h"))
        output.flushTurn()

        output.beginTurn()
        model.beginVariantKeyPress(.character("，"), time: t0.addingTimeInterval(0.14))
        output.flushTurn()

        output.beginTurn()
        let tokN = model.pressBegan(.character("n"), time: t0.addingTimeInterval(0.16))
        output.flushTurn()
        #expect(output.committed == "儂好，阿拉，上海，")

        output.beginTurn()
        model.pressEnded(tokN, action: .character("n"))
        model.endVariantKeyPress()
        output.flushTurn()
        #expect(output.committed == "儂好，阿拉，上海，")
        #expect(session.rawInput == "n")
        #expect(output.markedText == "n")
    }

    @Test func rapidLetterThenSpaceNeverProducesSpaceBeforeLetterEvenWhenBatchedOutOfOrder() {
        let output = BufferTextOutput()
        let session = InputSession(output: output)
        let model = KeyboardViewModel(session: session)
        model.feedback = SilentKeyFeedback()

        let t0 = Date()
        // 1. 中文組字模式：用戶先按 'n' (t0) 再快速按 Space (t0 + 12ms)，但同幀手勢批次中 Space 先送達：
        //    應按真實觸點時間先輸入 'n' 再執行 Space 選定候選（絕不可輸出 " n" 空格＋字母）。
        model.beginSpacePress(time: t0.addingTimeInterval(0.012))
        let tokN = model.pressBegan(.character("n"), time: t0)
        model.endSpacePress()
        model.pressEnded(tokN, action: .character("n"))
        #expect(!output.text.hasPrefix(" "))
        #expect(!output.text.isEmpty)
        #expect(!session.isComposing)

        // 2. 英文模式：先按 'k' (t0 + 0.10) 再快速按 Space (t0 + 0.11)，Space 先送達時亦應輸出 "k " 而非 " k"
        output.text = ""
        model.isEnglish = true
        model.beginSpacePress(time: t0.addingTimeInterval(0.11))
        let tokK = model.pressBegan(.character("k"), time: t0.addingTimeInterval(0.10))
        model.endSpacePress()
        model.pressEnded(tokK, action: .character("k"))
        #expect(output.text == "k ")

        // 3. 真實先按 Space (t0 + 0.20) 後按 'a' (t0 + 0.22)：維持 " a" 正常順序
        output.text = ""
        model.beginSpacePress(time: t0.addingTimeInterval(0.20))
        let tokA = model.pressBegan(.character("a"), time: t0.addingTimeInterval(0.22))
        model.endSpacePress()
        model.pressEnded(tokA, action: .character("a"))
        #expect(output.text == " a")
    }

    @Test func inlineComposingCursorMovesQueriesPrefixEditsAtCursorAndJumpsToEndOnSelect() throws {
        let output = BufferTextOutput(text: "前")
        let session = InputSession(output: output)
        let model = KeyboardViewModel(session: session)
        model.feedback = SilentKeyFeedback()

        for c in "nonhau" { session.type(String(c)) }
        #expect(session.rawInput == "nonhau")
        #expect(session.composingCursorIndex == nil)
        #expect(output.markedText == "nonhau")
        #expect(output.markedCursorOffset == 6)

        // 1. 按住空白鍵移動游標到 "non|hau" (index 3)：候選切為前綴 "non"，放開不提前上屏
        #expect(model.beginSpacePress() == false)
        model.moveCursor(by: -3)
        #expect(model.isTrackpadMode)
        #expect(session.composingCursorIndex == 3)
        #expect(session.candidates.first?.text == "儂")
        #expect(session.candidates.first?.matchedInput == "non")
        #expect(output.markedText == "non hau")
        #expect(output.markedCursorOffset == 3)
        model.endSpacePress()
        #expect(!model.isTrackpadMode)
        #expect(session.isComposing)
        #expect(output.text == "前")

        // 2. 向左滑過開頭 0（且無已選分段）：鉗制在 0，不觸動已上屏文字「前」
        #expect(session.canMoveComposingCursor(by: -1))
        session.moveCursor(by: -4)
        #expect(session.composingCursorIndex == 0)
        #expect(!session.canMoveComposingCursor(by: -1))
        #expect(session.candidates.isEmpty)
        #expect(output.markedCursorOffset == 0)
        session.deleteBackward()
        #expect(output.text == "前")
        #expect(session.rawInput == "nonhau")

        // 3. 向右移到 "no|nhau" (index 2)，插入字元再退格，驗證游標與原碼即時跟隨
        session.moveCursor(by: 2)
        #expect(session.composingCursorIndex == 2)
        session.type("n")
        #expect(session.rawInput == "nonnhau")
        #expect(session.composingCursorIndex == 3)
        session.deleteBackward()
        #expect(session.rawInput == "nonhau")
        #expect(session.composingCursorIndex == 2)

        // 4. 移至 index 3 選取前綴詞「儂」：游標自動跳回剩餘拼音 "hau" 末尾 (nil)
        session.moveCursor(by: 1)
        #expect(session.composingCursorIndex == 3)
        let non = try #require(session.candidates.first { $0.text == "儂" && $0.matchedInput == "non" })
        session.select(non)
        #expect(session.selectedSegments.map(\.text) == ["儂"])
        #expect(session.rawInput == "hau")
        #expect(session.composingCursorIndex == nil)
        #expect(output.markedText == "儂hau")
        #expect(output.markedCursorOffset == 4)

        // 5. 從 "儂hau" 末尾左移跨越邊界還原「儂」回 "nonhau"（游標落於 index 3）
        session.moveCursor(by: -1)
        #expect(session.composingCursorIndex == 2)
        session.moveCursor(by: -2)
        #expect(session.composingCursorIndex == 0)
        #expect(session.canMoveComposingCursor(by: -1))
        session.moveCursor(by: -1)
        #expect(session.selectedSegments.isEmpty)
        #expect(session.rawInput == "nonhau")
        #expect(session.composingCursorIndex == 3)

        // 6. 移回末尾並抬起空白鍵上屏 "儂好"
        session.moveCursor(by: 3)
        #expect(session.composingCursorIndex == nil)
        #expect(model.beginSpacePress() == false)
        model.endSpacePress()
        #expect(!session.isComposing)
        #expect(output.markedText.isEmpty)
        #expect(output.markedCursorOffset == nil)
        #expect(output.text == "前儂好")
    }
}
