import Foundation
import Testing
@testable import NaviCore
@testable import NaviKeyboardUI
import NaviLexiconData

/// 鍵盤擴展使用的非同步候選查詢：敲擊不阻塞、空格／標點仍提交正確首選。
@MainActor
struct AsyncLookupTests {
    private func makeSession() throws -> (InputSession, BufferTextOutput) {
        let url = try #require(NaviLexiconData.databaseURL)
        let engine = try NaviLexiconEngine(databaseURL: url, options: EngineOptions())
        let output = BufferTextOutput()
        let session = InputSession(engine: engine, output: output)
        session.usesAsyncLookup = true
        return (session, output)
    }

    @Test func spaceImmediatelyAfterFastTypingCommitsCorrectBest() throws {
        let (session, output) = try makeSession()
        for c in "nonhau" { session.type(String(c)) }
        // 拼音與暫定文字已即時更新，候選可能尚未算好
        #expect(session.isComposing)
        #expect(output.markedText == "non hau")
        session.space()
        #expect(output.text == "儂好")
        #expect(!session.isComposing)
    }

    @Test func candidatesArriveInBackgroundForLatestInput() async throws {
        let (session, _) = try makeSession()
        for c in "sanchi" { session.type(String(c)) }
        for _ in 0..<100 where session.candidates.first?.text != "生氣" {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(session.candidates.first?.text == "生氣")
        #expect(session.candidates.allSatisfy { "sanchi".hasPrefix($0.matchedInput) })
    }

    @Test func candidateLookupReturnsMatches() throws {
        let url = try #require(NaviLexiconData.databaseURL)
        let engine = try NaviLexiconEngine(databaseURL: url, options: EngineOptions())
        let r = engine.lookupCandidates("sanchi", limit: 5, alternatives: [:])
        #expect(r.candidates.first?.text == "生氣")
    }

    @Test func commitIsImmediateAndPredictionsArriveInBackground() async throws {
        let (session, output) = try makeSession()
        for c in "zaonhe" { session.type(String(c)) }
        session.space()
        // 上屏即時完成，不等記憶寫入與聯想計算
        #expect(output.text == "上海")
        #expect(!session.isComposing)
        for _ in 0..<200 where session.candidates.isEmpty {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(!session.candidates.isEmpty)
    }

    @Test func typingBeforePredictionsArriveDiscardsThem() async throws {
        let (session, _) = try makeSession()
        for c in "zaonhe" { session.type(String(c)) }
        session.space()
        // 聯想尚在背景計算時就開始打下一個詞：聯想結果必須作廢，不得蓋掉新輸入的候選
        for c in "sanchi" { session.type(String(c)) }
        for _ in 0..<200 where session.candidates.first?.text != "生氣" {
            try await Task.sleep(for: .milliseconds(10))
        }
        try await Task.sleep(for: .milliseconds(100))
        #expect(session.isComposing)
        #expect(session.candidates.first?.text == "生氣")
        // 聯想候選的 matchedInput 為空；組字中的候選列不得混入
        #expect(session.candidates.allSatisfy { !$0.matchedInput.isEmpty })
    }

    @Test func punctuationFlushesPendingLookup() throws {
        let (session, output) = try makeSession()
        for c in "zhzh" { session.type(String(c)) }
        session.type("，")
        #expect(output.text == "謝謝，")
    }

    /// 回歸測試（Build 22 真機卡死根因）：
    /// 當背景 `UserMemoryStore` 執行 `flush()` 寫入 App Group `UserDefaults`（觸發 `UserDefaults.didChangeNotification`）時，
    /// 同時在主線程高頻模擬按鍵按下（`pressBegan` → `prefetchLookup`）、抬起（`pressEnded` → `scheduleLookup`）與空白鍵上屏（`ensureFreshCandidates`），
    /// 驗證主線程、`engineQueue` 與 `saveQueue` 絕不發生三方死鎖。
    @Test func concurrentMemoryFlushAndDefaultsNotificationsNeverDeadlockDuringTyping() async throws {
        let suiteName = "org.noadiah.navi.open.deadlocktest.\(UUID().uuidString)"
        let sharedDefaults = try #require(UserDefaults(suiteName: suiteName))
        defer { sharedDefaults.removePersistentDomain(forName: suiteName) }

        let url = try #require(NaviLexiconData.databaseURL)
        let memory = UserMemoryStore(defaults: sharedDefaults)
        memory.saveDelay = 0.005
        let engine = try NaviLexiconEngine(databaseURL: url, options: EngineOptions.load(from: sharedDefaults), memory: memory)
        let output = BufferTextOutput()
        let session = InputSession(engine: engine, output: output)
        session.usesAsyncLookup = true
        let model = KeyboardViewModel(session: session)
        model.feedback = SilentKeyFeedback()

        final class StopSignal: @unchecked Sendable {
            private let lock = NSLock()
            private var value = false
            var isStopped: Bool { lock.withLock { value } }
            func stop() { lock.withLock { value = true } }
        }
        let signal = StopSignal()
        let bgGroup = DispatchGroup()
        bgGroup.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            let bgDefaults = UserDefaults(suiteName: suiteName)
            var counter = 0
            while !signal.isStopped {
                counter += 1
                memory.record(input: "nonhau", traditionalText: "儂好", reading: "non hau", previousContext: "阿拉", isUserCoined: false)
                memory.flush()
                bgDefaults?.set(counter, forKey: "test.externalPing")
            }
            bgGroup.leave()
        }

        let phrases = ["nonhau", "aqlaveqshiauteq", "zhanheghegho", "tshiautshi", "sanchi"]
        for round in 0..<12 {
            let phrase = phrases[round % phrases.count]
            for ch in phrase {
                let tok = model.pressBegan(.character(String(ch)))
                await Task.yield()
                model.pressEnded(tok, action: .character(String(ch)))
            }
            model.beginSpacePress()
            model.endSpacePress()
        }

        signal.stop()
        await withCheckedContinuation { continuation in
            bgGroup.notify(queue: .main) {
                continuation.resume()
            }
        }
        #expect(!output.text.isEmpty)
        #expect(!session.isComposing)
    }

    /// 按下時 `prefetchLookup` 已算完的情況下，手指抬起呼叫 `pressEnded` 當場同步套用候選與精確分詞，無需再跨執行緒等待下一幀。
    @Test func prefetchedKeyAppliesSynchronouslyOnTouchUp() async throws {
        let (session, output) = try makeSession()
        let model = KeyboardViewModel(session: session)
        model.feedback = SilentKeyFeedback()

        for ch in "nonha" {
            let tok = model.pressBegan(.character(String(ch)))
            model.pressEnded(tok, action: .character(String(ch)))
        }
        for _ in 0..<200 where session.candidates.isEmpty {
            try await Task.sleep(for: .milliseconds(5))
        }

        // 按下最後一個字母 "u"，給引擎佇列預熱完成的時間（模擬手指按住 45ms）
        let tokU = model.pressBegan(.character("u"))
        try await Task.sleep(for: .milliseconds(60))

        // 抬手瞬間（同一同步調用棧內，無任何 await）候選詞已立即到位為「儂好」
        model.pressEnded(tokU, action: .character("u"))
        #expect(output.markedText == "non hau")
        #expect(session.candidates.first?.text == "儂好")
    }

    /// 雙指重疊快打同時提交兩顆字母時，合併為單次 `setMarkedText` 輸出，避免同幀重複跨進程 IPC。
    @Test func overlappingRolloverCoalescesMarkedTextUpdates() throws {
        final class CountingOutput: TextOutput {
            var markedCalls = 0
            var lastMarked = ""
            var supportsMarkedText: Bool { true }
            func insert(_ text: String) {}
            func deleteBackward() {}
            func setMarkedText(_ text: String) {
                markedCalls += 1
                lastMarked = text
            }
            func unmarkText() {}
        }

        let url = try #require(NaviLexiconData.databaseURL)
        let engine = try NaviLexiconEngine(databaseURL: url, options: EngineOptions())
        let counting = CountingOutput()
        let session = InputSession(engine: engine, output: counting)
        session.usesAsyncLookup = true
        let model = KeyboardViewModel(session: session)
        model.feedback = SilentKeyFeedback()

        let tN = model.pressBegan(.character("n"))
        let tO = model.pressBegan(.character("o"))
        model.pressEnded(tN, action: .character("n"))
        model.pressEnded(tO, action: .character("o"))

        #expect(session.rawInput == "no")
        #expect(counting.lastMarked == "no")
        #expect(counting.markedCalls == 1)
    }
}
