import Foundation
import Observation

/// 文字輸出目標。鍵盤擴展中由 `textDocumentProxy` 實作，測試與預覽中由 `BufferTextOutput` 實作。
@MainActor
public protocol TextOutput: AnyObject {
    func insert(_ text: String)
    func deleteBackward()
    /// 是否支持內嵌暫定文字（marked text，帶下劃線的拼音）。
    var supportsMarkedText: Bool { get }
    /// 設定／替換暫定文字。
    func setMarkedText(_ text: String)
    /// 把暫定文字確定為正式文字。
    func unmarkText()
    /// 取得輸入框當前選中文字或游標前的最近詞字（供詞典速查使用）。
    var contextTextForLookup: String? { get }
    /// 游標前或選中區是否仍有可退格刪除的文字。
    var hasTextBeforeCursor: Bool { get }
    /// 當前輸入框在指定方向上是否有可移動游標的文字內容（`offset < 0` 向左、`offset > 0` 向右）。
    func canMoveCursor(by offset: Int) -> Bool
    /// 左右移動輸入框游標位置（`offset < 0` 向左、`offset > 0` 向右）。
    func adjustCursor(by offset: Int)
}

extension TextOutput {
    public var supportsMarkedText: Bool { false }
    public func setMarkedText(_ text: String) {}
    public func unmarkText() {}
    public var contextTextForLookup: String? { nil }
    public var hasTextBeforeCursor: Bool { true }
    public func canMoveCursor(by offset: Int) -> Bool { offset != 0 && hasTextBeforeCursor }
    public func adjustCursor(by offset: Int) {}
}

/// 記憶體內的輸出緩衝，供預覽、試打與測試使用。行為模擬 UITextInput 的 marked text。
@MainActor
@Observable
public final class BufferTextOutput: TextOutput {
    public var text: String
    /// 當前暫定文字（顯示在 `text` 之後，帶下劃線）。
    public private(set) var markedText = ""
    /// 模擬游標相對偏移量（供測試驗證空白鍵滑動移標）。
    public private(set) var cursorOffset = 0

    public init(text: String = "") {
        self.text = text
    }

    public func insert(_ text: String) {
        markedText = "" // 與 UITextInput 一致：insertText 會替換掉暫定文字
        self.text += text
    }

    public func deleteBackward() {
        if !markedText.isEmpty { markedText = ""; return }
        if !text.isEmpty { text.removeLast() }
    }

    public var supportsMarkedText: Bool { true }

    public func setMarkedText(_ text: String) {
        markedText = text
    }

    public func unmarkText() {
        text += markedText
        markedText = ""
    }

    public var contextTextForLookup: String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return String(trimmed.suffix(4))
    }

    public var hasTextBeforeCursor: Bool {
        !markedText.isEmpty || !text.isEmpty
    }

    public func canMoveCursor(by offset: Int) -> Bool {
        offset != 0 && (!markedText.isEmpty || !text.isEmpty)
    }

    public func adjustCursor(by offset: Int) {
        cursorOffset += offset
    }
}

/// 組字狀態機：管理原始輸入、已選片段與候選詞。與 UI 完全解耦。
@MainActor
@Observable
public final class InputSession {
    /// 尚未轉換的原始拼音。
    public private(set) var rawInput = "" {
        didSet {
            updateComposingFlag()
            if !touchSamples.isEmpty {
                let count = rawInput.count
                touchSamples = touchSamples.filter { $0.key < count }
            }
        }
    }
    private struct SelectedSegmentSnapshot {
        let remainingInputCountAtSelection: Int
        let removedTouchSamples: [Int: KeyTouchSample]
    }

    private struct LockedSyllableSnapshot {
        var prefixLength: Int
        let insertedLength: Int
        let originalDigits: String
        let remainingCountAfterLock: Int
    }

    /// 按鍵容錯：`rawInput` 下標 → 觸點附近的鄰鍵與距離罰分樣本。
    @ObservationIgnored private var touchSamples: [Int: KeyTouchSample] = [:]
    /// 對應 `selectedSegments` 每一次分段選詞當下的剩餘拼音長度與鄰鍵容錯快照，供退格撤銷選字時無損還原。
    @ObservationIgnored private var segmentSnapshots: [SelectedSegmentSnapshot] = []
    /// 九鍵點選頂部讀音鎖定後的退格還原快照棧。
    @ObservationIgnored private var syllableLockSnapshots: [LockedSyllableSnapshot] = []
    /// 已選定但尚未上屏的片段（逐段選詞）。
    public private(set) var selectedSegments: [Candidate] = [] {
        didSet { updateComposingFlag() }
    }
    /// 當前候選詞。
    public private(set) var candidates: [Candidate] = []
    /// 九鍵組字時頂部橫向「選讀音列」的可選拼音／單字母項（26 鍵模式下為空）。
    public private(set) var syllableOptions: [SyllableOption] = []
    /// 獨立布林觀察屬性：僅在可選讀音「有無」翻轉時寫入，避免每次敲擊九鍵更新讀音陣列時觸發整顆「選拼音」鍵帽重繪。
    public private(set) var hasSyllableOptions = false
    /// 九鍵模式下是否處於「選拼音」聚焦高亮態（由左下角「選拼音」鍵切換／循環選取）。
    public private(set) var isSelectingSyllable = false
    /// 「選拼音」聚焦態下當前高亮的讀音索引。
    public private(set) var highlightedSyllableIndex = 0
    /// 是否正在組字。存成獨立屬性且只在真正變化時寫入，
    /// 讓只關心「是否組字」的視圖（如整排按鍵）不會因每次敲擊 `rawInput` 改變而全部重繪。
    public private(set) var isComposing = false

    @ObservationIgnored public weak var output: (any TextOutput)?
    @ObservationIgnored public var engine: any InputEngine {
        didSet { refresh() }
    }
    /// 打字時候選列取前 120 條（引擎會算出全部候選，limit 只做截斷，條數幾乎不影響查詢耗時；
    /// 候選列靠逐頁排版與 chip 重用控制顯示成本）。展開完整候選面板時擴充至 300。
    @ObservationIgnored public var candidateLimit = 120
    /// 非同步查詢候選（鍵盤擴展開啟）：敲擊後立即更新拼音與暫定文字，候選在背景計算，
    /// 連續快速敲擊時自動合併為只查最新輸入，主線程不被詞庫查詢阻塞。
    @ObservationIgnored public var usesAsyncLookup = false
    @ObservationIgnored private var lookupGeneration = 0
    @ObservationIgnored private var appliedGeneration = 0
    @ObservationIgnored private var lookupInFlight = false
    /// 引擎背景工作串行佇列（非同步模式）：候選查詢、選詞記憶、上屏聯想依提交順序執行。
    /// 主線程從不直接爭用引擎鎖，上屏瞬間只做「送出文字」；順序保證記憶寫入先於下一次查詢。
    @ObservationIgnored private let engineQueue = DispatchQueue(label: "navi.engine", qos: .userInitiated)
    /// 最近一次背景查詢結果：空格／標點需要最新候選時，等佇列跑完直接取用，不再重算一遍。
    @ObservationIgnored private let lookupBox = LookupResultBox()
    /// 組字時在輸入框內顯示拼音（marked text）。輸出端不支持時自動退回只在鍵盤頂欄顯示。
    @ObservationIgnored public var usesInlinePreedit = true {
        didSet { if !usesInlinePreedit { clearMarkedText() } }
    }
    @ObservationIgnored private var isMarking = false
    @ObservationIgnored private var lastMarkedText = ""
    /// 組字中直接輸入標點／字面量時，暫存 `commitBest()` 產生的文字，與標點合併為單次 `setMarkedText + unmarkText` 上屏。
    @ObservationIgnored private var deferredCommitBuffer: String?
    /// 上一次已上屏的繁體詞，用於上下文（Bigram）預測與記憶。
    @ObservationIgnored public private(set) var lastCommittedTraditional = ""
    /// 是否允許緊接的一次非組字 Backspace 回滾剛上屏一輪寫入的自組詞／上下文記憶（選錯反悔機制）。
    @ObservationIgnored private var canUndoLastCommitMemory = false
    /// 選詞上屏通知：回傳本次實際選取並提交的各段候選（例如整詞選「如果」為 1 段，逐字選「如」「果」為 2 段）。
    @ObservationIgnored public var onDidCommitSegments: (([Candidate]) -> Void)?
    /// 直接輸出字面量（標點、空白、換行、英文等）通知。
    @ObservationIgnored public var onDidInsertLiteral: ((String) -> Void)?
    /// 非組字狀態下向宿主輸入框執行退格刪除 1 個字元的通知。
    @ObservationIgnored public var onDidDeleteCommittedCharacter: (() -> Void)?

    public init(engine: any InputEngine = SampleLexiconEngine(), output: (any TextOutput)? = nil) {
        self.engine = engine
        self.output = output
    }

    private func updateComposingFlag() {
        let composing = !rawInput.isEmpty || !selectedSegments.isEmpty
        if composing != isComposing { isComposing = composing }
    }

    /// 已選文字 + 原始拼音，用於鍵盤頂部預編輯顯示。
    public var preeditSelectedText: String { selectedSegments.map(\.text).joined() }

    /// 剩餘拼音的顯示形式（由引擎切分，例如 "non hau"）。
    public private(set) var preeditReading = ""

    /// 當前組字查詢應參考的前文上下文：若正在分段選詞，優先採用剛揀定的前綴片段；否則採用上一輪已上屏詞。
    private var activeComposingContext: String? {
        if let lastSeg = selectedSegments.last(where: { !$0.traditionalText.isEmpty }) {
            return lastSeg.traditionalText
        }
        return lastCommittedTraditional.isEmpty ? nil : lastCommittedTraditional
    }

    // MARK: - Actions

    /// 九鍵模式輸入單個數字編碼鍵（`"2"..."9"`）。
    public func typeT9Digit(_ digit: String) {
        guard digit.count == 1, let ch = digit.first, ("2"..."9").contains(ch) else {
            insertLiteral(digit)
            return
        }
        ClipboardHistoryStore.shared.notifyTypingActivity()
        canUndoLastCommitMemory = false
        isSelectingSyllable = false
        highlightedSyllableIndex = 0
        (engine as? NaviLexiconEngine)?.memory.notifyTypingActivity()
        rawInput += digit
        refresh()
    }

    /// 九鍵模式雙指重疊快打時一次性提交多個數字鍵（`"2"..."9"`）。
    public func typeT9DigitBatch(_ digits: [String]) {
        guard digits.count > 1 else {
            if let single = digits.first { typeT9Digit(single) }
            return
        }
        guard digits.allSatisfy({ $0.count == 1 && $0.first.map { ("2"..."9").contains($0) } == true }) else {
            for d in digits { typeT9Digit(d) }
            return
        }
        ClipboardHistoryStore.shared.notifyTypingActivity()
        canUndoLastCommitMemory = false
        isSelectingSyllable = false
        highlightedSyllableIndex = 0
        (engine as? NaviLexiconEngine)?.memory.notifyTypingActivity()
        rawInput += digits.joined()
        refresh()
    }

    /// 九鍵組字中點選頂部橫向「選讀音列」的某個拼音／單字母項：將首段未鎖定數字替換為明確讀音並插入 `'` 邊界。
    public func selectSyllableOption(_ option: SyllableOption) {
        guard isComposing else { return }
        ClipboardHistoryStore.shared.notifyTypingActivity()
        canUndoLastCommitMemory = false
        guard materializeSyllableLock(option) else { return }
        refresh()
    }

    @discardableResult
    private func materializeSyllableLock(_ option: SyllableOption) -> Bool {
        guard option.consumedCount > 0, !option.text.isEmpty else { return false }
        let chars = Array(rawInput)
        guard let firstDigitIdx = chars.firstIndex(where: { ("2"..."9").contains($0) }) else { return false }
        let endIdx = min(chars.count, firstDigitIdx + option.consumedCount)
        guard endIdx > firstDigitIdx else { return false }

        let originalDigits = String(chars[firstDigitIdx..<endIdx])
        let prefix = String(chars[0..<firstDigitIdx])
        var suffix = String(chars[endIdx..<chars.count])
        if suffix.hasPrefix("'") {
            suffix.removeFirst()
        }
        let inserted = option.text + "'"
        syllableLockSnapshots.append(
            LockedSyllableSnapshot(
                prefixLength: prefix.count,
                insertedLength: inserted.count,
                originalDigits: originalDigits,
                remainingCountAfterLock: suffix.count
            )
        )
        isSelectingSyllable = false
        highlightedSyllableIndex = 0
        rawInput = prefix + inserted + suffix
        return true
    }

    private var activeHighlightedSyllableOption: SyllableOption? {
        guard isSelectingSyllable,
              !syllableOptions.isEmpty,
              highlightedSyllableIndex >= 0,
              highlightedSyllableIndex < syllableOptions.count else {
            return nil
        }
        return syllableOptions[highlightedSyllableIndex]
    }

    private func previewInputForSyllableOption(_ option: SyllableOption) -> String? {
        guard option.consumedCount > 0, !option.text.isEmpty else { return nil }
        let chars = Array(rawInput)
        guard let firstDigitIdx = chars.firstIndex(where: { ("2"..."9").contains($0) }) else { return nil }
        let endIdx = min(chars.count, firstDigitIdx + option.consumedCount)
        guard endIdx > firstDigitIdx else { return nil }
        let prefix = String(chars[0..<firstDigitIdx])
        var suffix = String(chars[endIdx..<chars.count])
        if suffix.hasPrefix("'") {
            suffix.removeFirst()
        }
        return prefix + option.text + "'" + suffix
    }

    private var effectiveLookupInput: String {
        if let option = activeHighlightedSyllableOption,
           let preview = previewInputForSyllableOption(option) {
            return preview
        }
        return rawInput
    }

    /// 九鍵左下角「選拼音」鍵：首次按下聚焦高亮頂部首個讀音，再次按下循環切換至下一個讀音，並即時同步更新候選詞與內嵌預編輯。
    public func toggleOrAdvanceSyllableSelection() {
        guard isComposing, !syllableOptions.isEmpty else { return }
        ClipboardHistoryStore.shared.notifyTypingActivity()
        if !isSelectingSyllable {
            isSelectingSyllable = true
            highlightedSyllableIndex = 0
        } else {
            highlightedSyllableIndex = (highlightedSyllableIndex + 1) % syllableOptions.count
        }
        refresh()
    }

    /// 輸入一個字符。小寫字母進入組字，其餘字符直接上屏（必要時先提交當前組字）。
    public func type(_ character: String, alternative: Character? = nil) {
        let sample: KeyTouchSample? = if let alternative, alternative.isLetter, alternative.isLowercase {
            KeyTouchSample(alt1: alternative, penalty1: 1200)
        } else {
            nil
        }
        type(character, touchSample: sample)
    }

    /// 輸入一個字符並附帶連續觸點鄰鍵樣本。
    public func type(_ character: String, touchSample: KeyTouchSample?) {
        ClipboardHistoryStore.shared.notifyTypingActivity()
        if character == "´" {
            // 聲調撳鈕：在已輸入拼音字母或九鍵數字之後標註當前音節為陰平 1 調（兼作音節邊界）；空輸入或已帶分隔符時忽略
            if let last = rawInput.last, last.isASCII, (last.isLetter && last.isLowercase) || ("2"..."9").contains(last) {
                canUndoLastCommitMemory = false
                isSelectingSyllable = false
                highlightedSyllableIndex = 0
                (engine as? NaviLexiconEngine)?.memory.notifyTypingActivity()
                rawInput += "´"
                refresh()
            }
            return
        }
        if character.count == 1, let scalar = character.unicodeScalars.first,
           ("a"..."z").contains(Character(scalar)) || (character == "'" && !rawInput.isEmpty) {
            canUndoLastCommitMemory = false
            isSelectingSyllable = false
            highlightedSyllableIndex = 0
            (engine as? NaviLexiconEngine)?.memory.notifyTypingActivity()
            let index = rawInput.count
            if let touchSample, character != "'", (touchSample.alt1 != nil || touchSample.alt2 != nil) {
                touchSamples[index] = touchSample
            }
            rawInput += character
            refresh()
        } else {
            insertLiteral(character)
        }
    }

    /// 雙指重疊快打時一次性提交多個按鍵字元：若全為合法組字小寫字母，合併為單次 `rawInput` 更新與單次 `refresh()`，
    /// 避免同一幀內對中間過渡字母連續發送兩次跨進程 `setMarkedText` 及觸發廢棄的中間態查詞。
    public func typeBatch(_ items: [(character: String, touchSample: KeyTouchSample?)]) {
        guard items.count > 1 else {
            if let single = items.first {
                type(single.character, touchSample: single.touchSample)
            }
            return
        }
        let allPureLowercaseLetters = items.allSatisfy { item in
            item.character.count == 1 && item.character.unicodeScalars.first.map { ("a"..."z").contains(Character($0)) } == true
        }
        guard allPureLowercaseLetters else {
            for item in items {
                type(item.character, touchSample: item.touchSample)
            }
            return
        }
        ClipboardHistoryStore.shared.notifyTypingActivity()
        canUndoLastCommitMemory = false
        (engine as? NaviLexiconEngine)?.memory.notifyTypingActivity()
        var pendingSamples = touchSamples
        var nextIndex = rawInput.count
        var appended = ""
        appended.reserveCapacity(items.count)
        for item in items {
            if let sample = item.touchSample, (sample.alt1 != nil || sample.alt2 != nil) {
                pendingSamples[nextIndex] = sample
            }
            appended += item.character
            nextIndex += 1
        }
        rawInput += appended
        touchSamples = pendingSamples
        refresh()
    }

    /// 直接上屏一段文字（標點、數字、大寫字母）。組字中會先提交首選，並與該文字合併為單次原子輸出
    /// （避免 iOS UITextDocumentProxy 同一事件循環內對 setMarkedText+unmarkText 後緊接 insertText 將標點排到候選字之前）。
    public func insertLiteral(_ text: String) {
        ClipboardHistoryStore.shared.notifyTypingActivity()
        if isComposing {
            deferredCommitBuffer = ""
            commitBest()
            canUndoLastCommitMemory = false
            let combined = (deferredCommitBuffer ?? "") + text
            deferredCommitBuffer = nil
            clearPredictions()
            flushOutput(combined)
            onDidInsertLiteral?(text)
        } else {
            canUndoLastCommitMemory = false
            clearPredictions()
            output?.insert(text)
            onDidInsertLiteral?(text)
        }
    }

    public func deleteBackward() {
        ClipboardHistoryStore.shared.notifyTypingActivity()
        isSelectingSyllable = false
        highlightedSyllableIndex = 0
        if let last = selectedSegments.last,
           let snap = segmentSnapshots.last,
           rawInput.count <= snap.remainingInputCountAtSelection {
            // 對齊 iOS 官方拼音：長拼音選字後按退格，優先撤銷上一次選字並將其拼音拼回剩餘輸入之前（若選字後又補打了新字母，則先刪新打的字母再撤銷選字）
            _ = selectedSegments.popLast()
            _ = segmentSnapshots.popLast()
            let restored = last.matchedInput
            let shift = restored.count
            for i in syllableLockSnapshots.indices {
                syllableLockSnapshots[i].prefixLength += shift
            }
            let existingSamples = touchSamples
            rawInput = restored + rawInput
            if !existingSamples.isEmpty || !snap.removedTouchSamples.isEmpty {
                var merged = snap.removedTouchSamples
                for (k, v) in existingSamples {
                    merged[k + shift] = v
                }
                touchSamples = merged
            }
            refresh()
        } else if let lockSnap = syllableLockSnapshots.last,
                  rawInput.count >= lockSnap.prefixLength + lockSnap.insertedLength,
                  rawInput.count - (lockSnap.prefixLength + lockSnap.insertedLength) <= lockSnap.remainingCountAfterLock {
            // 九鍵點選讀音鎖定後緊接按退格（或已刪完後續新敲數字）：一鍵撤銷該次讀音鎖定並還原原始數字串
            _ = syllableLockSnapshots.popLast()
            let chars = Array(rawInput)
            let prefix = String(chars[0..<lockSnap.prefixLength])
            let suffix = String(chars[(lockSnap.prefixLength + lockSnap.insertedLength)..<chars.count])
            rawInput = prefix + lockSnap.originalDigits + suffix
            refresh()
        } else if !rawInput.isEmpty {
            rawInput.removeLast()
            syllableLockSnapshots.removeAll { $0.prefixLength + $0.insertedLength > rawInput.count }
            refresh()
        } else if let last = selectedSegments.popLast() {
            // 兜底：若無對應快照，仍撤銷上一次選詞並恢復其拼音
            _ = segmentSnapshots.popLast()
            rawInput = last.matchedInput
            refresh()
        } else {
            if canUndoLastCommitMemory {
                canUndoLastCommitMemory = false
                undoLastCommittedMemory()
            }
            clearPredictions()
            lastCommittedTraditional = ""
            output?.deleteBackward()
            onDidDeleteCommittedCharacter?()
        }
    }

    /// 按住空白鍵左右滑動時移動輸入框游標。
    public func moveCursor(by offset: Int) {
        guard offset != 0 else { return }
        if isComposing {
            commitBest()
        }
        canUndoLastCommitMemory = false
        clearPredictions()
        output?.adjustCursor(by: offset)
    }

    public func select(_ candidate: Candidate) {
        ClipboardHistoryStore.shared.notifyTypingActivity()
        let signpost = NaviSignpost.signposter.beginInterval("commit")
        defer { NaviSignpost.signposter.endInterval("commit", signpost) }
        let isMandarinLookupMode = (engine as? NaviLexiconEngine)?.options.isMandarinReverseLookup ?? false
        if !isComposing {
            output?.insert(candidate.text)
            onDidCommitSegments?([candidate])
            recordCommittedTurn(
                segments: [candidate],
                composed: nil,
                previousContext: lastCommittedTraditional.isEmpty ? nil : lastCommittedTraditional
            )
            canUndoLastCommitMemory = true
            lastCommittedTraditional = candidate.traditionalText
            invalidatePendingLookup()
            if !isMandarinLookupMode {
                schedulePredictions(after: lastCommittedTraditional, removing: nil)
            }
            return
        }

        // 若正處於九鍵「選拼音」輪換預覽態，點選候選詞時先將該高亮拼音寫入鎖定狀態，使其與 candidate.matchedInput 精準對齊且支援退格撤銷
        if let highlightedOpt = activeHighlightedSyllableOption {
            _ = materializeSyllableLock(highlightedOpt)
        }

        // 背景查詢尚未追上時，畫面上的候選可能對應舊輸入（如剛刪過字）：先取得最新候選，
        // 再按文字對應到新列表裏的同一個詞上屏；新列表已無此詞才放棄這次點選。
        var candidate = candidate
        if !candidate.matchedInput.isEmpty, !rawInput.hasPrefix(candidate.matchedInput) {
            ensureFreshCandidates()
            guard let fresh = candidates.first(where: { $0.text == candidate.text && rawInput.hasPrefix($0.matchedInput) }) else {
                return
            }
            candidate = fresh
        }
        let prevScheduledCommit = lastCommittedTraditional.isEmpty ? nil : lastCommittedTraditional
        let consumed = min(candidate.matchedInput.count, rawInput.count)

        if consumed >= rawInput.count {
            let allSegments = selectedSegments + [candidate]
            let finalText = allSegments.map(\.text).joined()
            let fullTraditional = allSegments.map(\.traditionalText).joined()
            touchSamples.removeAll(keepingCapacity: true)
            lastCommittedTraditional = fullTraditional
            // 第一時間將文字提交至宿主輸入框並重置組字狀態，消除點選候選詞時因等待詞庫鎖與記憶寫入造成的上屏延遲，且避免 selectedSegments 二次觸發 @Observable 重繪
            commit(finalText)
            onDidCommitSegments?(allSegments)

            let validSegments = allSegments.filter { !$0.matchedInput.isEmpty }
            let lexEngine = engine as? NaviLexiconEngine
            var composedCandidate: Candidate?
            if !isMandarinLookupMode,
               allSegments.count >= 2,
               (2...5).contains(fullTraditional.count),
               !allSegments.contains(where: { $0.kind != .lexicon || $0.reading.isEmpty || $0.containsFunctionWord }),
               allSegments.allSatisfy({ lexEngine?.isFunctionWordCluster($0.traditionalText) != true }),
               lexEngine?.isFunctionWordCluster(fullTraditional) != true {
                let fullInput = allSegments.map(\.matchedInput).joined()
                let fullDisplayReading = allSegments.map(\.reading).joined(separator: " ")
                let fullCanonicalReading = allSegments.map { $0.canonicalReading ?? $0.reading }.joined(separator: " ")
                if fullCanonicalReading.split(separator: " ").count == fullTraditional.count {
                    composedCandidate = Candidate(
                        text: finalText,
                        traditionalText: fullTraditional,
                        reading: fullDisplayReading,
                        canonicalReading: fullCanonicalReading,
                        containsFunctionWord: false,
                        matchedInput: fullInput
                    )
                }
            }
            if !validSegments.isEmpty || composedCandidate != nil {
                recordCommittedTurn(
                    segments: validSegments,
                    composed: composedCandidate,
                    previousContext: prevScheduledCommit
                )
                canUndoLastCommitMemory = true
            } else {
                canUndoLastCommitMemory = false
            }
            if !isMandarinLookupMode, deferredCommitBuffer == nil, !lastCommittedTraditional.isEmpty {
                schedulePredictions(after: lastCommittedTraditional, removing: nil)
            }
        } else {
            var removedSamples: [Int: KeyTouchSample] = [:]
            if !touchSamples.isEmpty {
                var shifted: [Int: KeyTouchSample] = [:]
                for (k, v) in touchSamples {
                    if k < consumed {
                        removedSamples[k] = v
                    } else {
                        shifted[k - consumed] = v
                    }
                }
                touchSamples = shifted
            }
            rawInput.removeFirst(consumed)
            syllableLockSnapshots = syllableLockSnapshots.compactMap { snap in
                guard snap.prefixLength >= consumed else { return nil }
                var shifted = snap
                shifted.prefixLength -= consumed
                return shifted
            }
            isSelectingSyllable = false
            highlightedSyllableIndex = 0
            segmentSnapshots.append(
                SelectedSegmentSnapshot(
                    remainingInputCountAtSelection: rawInput.count,
                    removedTouchSamples: removedSamples
                )
            )
            selectedSegments.append(candidate)
            refresh()
        }
    }

    /// 空格：九鍵選拼音聚焦態下鎖定當前高亮讀音；一般組字中選首選；否則輸出空格。
    public func space() {
        if isComposing {
            if isSelectingSyllable, highlightedSyllableIndex < syllableOptions.count {
                selectSyllableOption(syllableOptions[highlightedSyllableIndex])
            } else {
                commitBest()
            }
        } else {
            canUndoLastCommitMemory = false
            clearPredictions()
            output?.insert(" ")
            onDidInsertLiteral?(" ")
        }
    }

    /// 回車：組字中按原文上屏拼音（若含「´」聲調標記則將重音移至正確主元音位置，如 `thaon´` → `tháon`；九鍵組字時輸出對應拼音字母），否則換行。
    public func returnKey() {
        canUndoLastCommitMemory = false
        if isComposing {
            let committedSegments = selectedSegments
            let literalTail = resolvedComposingRomanizationTail()
            lastCommittedTraditional = ""
            commit(preeditSelectedText + literalTail)
            if !committedSegments.isEmpty {
                onDidCommitSegments?(committedSegments)
            }
            if !literalTail.isEmpty {
                onDidInsertLiteral?(literalTail)
            }
        } else {
            clearPredictions()
            output?.insert("\n")
            onDidInsertLiteral?("\n")
        }
    }

    /// 強制換行（當 Enter 鍵處於組字確認或發送／搜尋等非預設狀態時，長按 Enter 強制插入換行）。
    public func forceNewline() {
        canUndoLastCommitMemory = false
        if isComposing {
            let committedSegments = selectedSegments
            let formattedRaw = resolvedComposingRomanizationTail()
            let literalTail = formattedRaw + "\n"
            let text = preeditSelectedText + formattedRaw + "\n"
            lastCommittedTraditional = ""
            reset()
            if isMarking || (output?.supportsMarkedText ?? false) {
                output?.setMarkedText(text)
                output?.unmarkText()
                isMarking = false
                lastMarkedText = ""
            } else {
                output?.insert(text)
            }
            if !committedSegments.isEmpty {
                onDidCommitSegments?(committedSegments)
            }
            onDidInsertLiteral?(literalTail)
        } else {
            clearPredictions()
            if output?.supportsMarkedText == true {
                output?.setMarkedText("\n")
                output?.unmarkText()
            } else {
                output?.insert("\n")
            }
            onDidInsertLiteral?("\n")
        }
    }

    /// 收起上屏後的聯想候選（切回工具列）。
    public func clearPredictions() {
        guard !isComposing else { return }
        // 作廢尚未送達的上屏聯想，避免收起後又被背景結果重新填上
        invalidatePendingLookup()
        candidates = []
    }

    /// 長按候選詞彈出「刪脫」並確認：從用戶打字記憶移除該自組詞，並立即刷新當前候選列表。
    public func deleteUserMemoryCandidate(_ candidate: Candidate) {
        guard candidate.isUserMemory else { return }
        lookupBox.clearPrefetch()
        candidates.removeAll { $0.id == candidate.id }
        if usesAsyncLookup {
            let capturedInput = rawInput
            let engine = self.engine
            let box = lookupBox
            engineQueue.async { [weak self] in
                box.clearPrefetch()
                _ = engine.removeUserMemoryCandidate(candidate)
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.isComposing, self.rawInput == capturedInput else { return }
                    self.refresh()
                }
            }
        } else {
            _ = engine.removeUserMemoryCandidate(candidate)
            if isComposing {
                refresh()
            }
        }
    }

    /// 字元鍵按下瞬間（尚未抬起）預熱背景查詞快取：利用手指按下到抬起的 40–80ms 空檔提前在引擎佇列算好 `LookupResult` 並存入 `lookupBox`，
    /// 令隨後緊接的「抬起」或「抬起＋秒按空白鍵」直接 O(1) 命中完整結果，避免同一按鍵重複跑兩遍計算。
    public func prefetchLookup(appending suffix: String, touchSample: KeyTouchSample? = nil) {
        guard usesAsyncLookup, !suffix.isEmpty else { return }
        let prospectiveInput = rawInput + suffix
        let limit = candidateLimit
        let context = activeComposingContext
        var samples = touchSamples
        if let touchSample, suffix.count == 1 {
            samples[rawInput.count] = touchSample
        }
        let capturedSamples = samples
        let engine = self.engine
        let box = lookupBox
        let expectedGen = lookupGeneration
        engineQueue.async {
            guard box.latestGeneration == expectedGen, !box.hasPendingQuery else { return }
            if box.matchingPrefetch(input: prospectiveInput, limit: limit, samples: capturedSamples, context: context) != nil {
                return
            }
            let result = NaviSignpost.measure("prefetch") {
                engine.lookupCandidates(prospectiveInput, limit: limit, touchSamples: capturedSamples, composingContext: context)
            }
            box.storePrefetch(result, input: prospectiveInput, limit: limit, samples: capturedSamples, context: context)
        }
    }

    /// 更新引擎設定：非同步模式下主線程只做奈秒級 `stageOptions`（不爭用 SQLite 引擎鎖），快取失效與音節表重建排入 `engineQueue` 依序執行。
    public func updateEngineOptions(_ transform: (inout EngineOptions) -> Void) {
        guard let lexEngine = engine as? NaviLexiconEngine else { return }
        var opts = lexEngine.options
        transform(&opts)
        if usesAsyncLookup {
            guard lexEngine.stageOptions(opts) else { return }
            lookupBox.clearPrefetch()
            engineQueue.async {
                lexEngine.applyStagedOptions()
            }
        } else {
            guard lexEngine.options != opts else { return }
            lookupBox.clearPrefetch()
            lexEngine.options = opts
        }
    }

    /// 展開完整候選面板時按新上限補齊候選。
    public func expandCandidatesIfNeeded() {
        guard !rawInput.isEmpty else { return }
        lookupBox.clearPrefetch()
        lookupGeneration &+= 1
        lookupBox.setLatestGeneration(lookupGeneration)
        if usesAsyncLookup {
            scheduleLookup()
        } else {
            applyLookupNow()
        }
    }

    public func reset() {
        invalidatePendingLookup()
        lookupBox.clearPrefetch()
        rawInput = ""
        segmentSnapshots.removeAll(keepingCapacity: true)
        syllableLockSnapshots.removeAll(keepingCapacity: true)
        selectedSegments = []
        candidates = []
        syllableOptions = []
        if hasSyllableOptions { hasSyllableOptions = false }
        isSelectingSyllable = false
        highlightedSyllableIndex = 0
        preeditReading = ""
    }

    /// 當宿主輸入框在外部被清空（例如用戶點擊搜尋框右側 `×` 清除鈕或切換至空白欄位）時，同步重置組字與標記狀態，不再向宿主回寫多餘的空 `markedText`。
    public func handleExternalHostClear() {
        isMarking = false
        lastMarkedText = ""
        deferredCommitBuffer = nil
        canUndoLastCommitMemory = false
        lastCommittedTraditional = ""
        touchSamples.removeAll(keepingCapacity: true)
        reset()
    }

    // MARK: - Private

    private func resolvedComposingRomanizationTail() -> String {
        let activeScheme = (engine as? NaviLexiconEngine)?.options.scheme ?? .wugniu
        let hasT9Digits = rawInput.contains { ("2"..."9").contains($0) }
        if hasT9Digits {
            ensureFreshCandidates()
            let resolved = preeditReading
                .replacingOccurrences(of: " ", with: "")
                .replacingOccurrences(of: "'", with: "")
            if !resolved.isEmpty {
                return resolved
            }
        }
        if !syllableLockSnapshots.isEmpty {
            return Wugniu.formatRawInputWithTone(rawInput, scheme: activeScheme)
                .replacingOccurrences(of: "'", with: "")
        }
        return Wugniu.formatRawInputWithTone(rawInput, scheme: activeScheme)
    }

    private func commitBest() {
        ensureFreshCandidates()
        if let first = candidates.first {
            select(first)
            // 若仍有剩餘拼音，繼續用首選直到用盡（附加進度防護，確保異常候選絕不導致主線程死循環）
            while isComposing {
                let prevRawCount = rawInput.count
                let prevSegCount = selectedSegments.count
                ensureFreshCandidates()
                guard let next = candidates.first else { break }
                select(next)
                if isComposing, rawInput.count >= prevRawCount, selectedSegments.count == prevSegCount {
                    break
                }
            }
            let activeScheme = (engine as? NaviLexiconEngine)?.options.scheme ?? .wugniu
            if isComposing { commit(preeditSelectedText + Wugniu.formatRawInputWithTone(rawInput, scheme: activeScheme)) }
        } else {
            let activeScheme = (engine as? NaviLexiconEngine)?.options.scheme ?? .wugniu
            commit(preeditSelectedText + Wugniu.formatRawInputWithTone(rawInput, scheme: activeScheme))
        }
    }

    private func commit(_ text: String) {
        reset()
        if deferredCommitBuffer != nil {
            deferredCommitBuffer? += text
            return
        }
        flushOutput(text)
    }

    private func flushOutput(_ text: String) {
        if isMarking {
            // 用「替換暫定文字再確定」的方式一次性上屏，避免部分 App 對 insertText 替換 marked text 的不一致行為，
            // 亦避免同批次同時觸發 setMarkedText+unmarkText 與 insertText 導致標點跑到候選字前面。
            output?.setMarkedText(text)
            output?.unmarkText()
            isMarking = false
            lastMarkedText = ""
        } else if !text.isEmpty {
            output?.insert(text)
        }
    }

    private func applySyllableOptions(_ options: [SyllableOption]) {
        if syllableOptions != options {
            syllableOptions = options
        }
        let nonEmpty = !options.isEmpty
        if hasSyllableOptions != nonEmpty {
            hasSyllableOptions = nonEmpty
        }
        if options.isEmpty {
            isSelectingSyllable = false
            highlightedSyllableIndex = 0
        } else if highlightedSyllableIndex >= options.count {
            highlightedSyllableIndex = 0
        }
    }

    private func refresh() {
        lookupGeneration &+= 1
        lookupBox.setLatestGeneration(lookupGeneration)
        if rawInput.isEmpty {
            preeditReading = ""
            syncMarkedText()
            candidates = []
            applySyllableOptions([])
            appliedGeneration = lookupGeneration
            return
        }
        let queryInput = effectiveLookupInput
        let preservesSyllableBar = (activeHighlightedSyllableOption != nil)
        let querySamples = preservesSyllableBar ? [:] : touchSamples
        let context = activeComposingContext
        // 按下瞬間已預熱完成時，主線程直接 O(1) 無鎖命中完整結果：同一幀內一次性同步更新精確分詞與候選列，消除「先變拼音、慢一幀才跳候選」的兩段式延遲
        if let hit = lookupBox.matchingPrefetch(input: queryInput, limit: candidateLimit, samples: querySamples, context: context) {
            preeditReading = hit.preedit ?? (usesAsyncLookup ? engine.fastPreeditDisplay(for: queryInput) : engine.preeditDisplay(for: queryInput))
            syncMarkedText()
            candidates = hit.candidates
            if !preservesSyllableBar {
                applySyllableOptions(hit.syllableOptions)
            }
            appliedGeneration = lookupGeneration
            return
        }
        // 預熱尚未完成或極速連打時，拼音與暫定文字立即以純記憶體分詞更新（不搶詞庫鎖、不查 SQLite），確保主線程零阻塞
        if usesAsyncLookup {
            preeditReading = engine.fastPreeditDisplay(for: queryInput)
        } else {
            preeditReading = engine.preeditDisplay(for: queryInput)
        }
        syncMarkedText()

        if usesAsyncLookup {
            scheduleLookup()
        } else {
            applyLookupNow()
        }
    }

    /// 同步查詢當前輸入並套用。
    private func applyLookupNow() {
        let queryInput = effectiveLookupInput
        let preservesSyllableBar = (activeHighlightedSyllableOption != nil)
        let querySamples = preservesSyllableBar ? [:] : touchSamples
        let context = activeComposingContext
        let result = lookupBox.matchingPrefetch(input: queryInput, limit: candidateLimit, samples: querySamples, context: context)
            ?? engine.lookupCandidates(queryInput, limit: candidateLimit, touchSamples: querySamples, composingContext: context)
        if let preedit = result.preedit, !rawInput.isEmpty, preedit != preeditReading {
            preeditReading = preedit
            syncMarkedText()
        }
        candidates = result.candidates
        if !preservesSyllableBar {
            applySyllableOptions(result.syllableOptions)
        }
        appliedGeneration = lookupGeneration
    }

    /// 需要依賴最新候選的操作（空格上屏首選、標點先提交等）前調用。
    private func ensureFreshCandidates() {
        guard !rawInput.isEmpty, appliedGeneration != lookupGeneration else { return }
        if usesAsyncLookup {
            let generation = lookupGeneration
            engineQueue.sync {}
            if let result = lookupBox.take(generation: generation) {
                applyLookupResult(result, generation: generation)
                return
            }
        }
        applyLookupNow()
    }

    private func applyLookupResult(_ result: LookupResult, generation: Int) {
        if let preedit = result.preedit, !rawInput.isEmpty, preedit != preeditReading {
            preeditReading = preedit
            syncMarkedText()
        }
        candidates = result.candidates
        if activeHighlightedSyllableOption == nil {
            applySyllableOptions(result.syllableOptions)
        }
        appliedGeneration = generation
    }

    // MARK: - 選詞記憶與上屏聯想（背景）

    /// 原子記錄單輪上屏片段與自組詞。非同步模式下排入單一 `engineQueue` 任務（先於之後的任何查詢執行），上屏瞬間主線程不等鎖、不寫檔。
    private func recordCommittedTurn(segments: [Candidate], composed: Candidate?, previousContext: String?) {
        let engine = self.engine
        lookupBox.clearPrefetch()
        guard usesAsyncLookup else {
            engine.recordCommittedTurn(segments: segments, composed: composed, previousContext: previousContext)
            return
        }
        engineQueue.async { [box = lookupBox] in
            box.clearPrefetch()
            NaviSignpost.measure("record") {
                engine.recordCommittedTurn(segments: segments, composed: composed, previousContext: previousContext)
            }
        }
    }

    /// 選錯後立即按退格：回滾剛才上屏一輪寫入的自組詞或上下文記憶。
    private func undoLastCommittedMemory() {
        let engine = self.engine
        lookupBox.clearPrefetch()
        guard usesAsyncLookup else {
            engine.undoLastSelection()
            return
        }
        engineQueue.async { [box = lookupBox] in
            box.clearPrefetch()
            engine.undoLastSelection()
        }
    }

    /// 鍵盤出現時於背景檢查主 App 是否改動過打字記憶（如刪除詞條、導入或恢復備份），避免每次敲擊重複檢查。
    public func reloadEngineMemoryIfNeeded() {
        guard let lexEngine = engine as? NaviLexiconEngine else { return }
        if usesAsyncLookup {
            engineQueue.async {
                lexEngine.reloadMemoryIfNeeded()
            }
        } else {
            lexEngine.reloadMemoryIfNeeded()
        }
    }

    /// 上屏後的聯想候選。非同步模式下於引擎佇列計算，送達時若用戶已開始新輸入或已收起則丟棄。
    private func schedulePredictions(after context: String, removing removedText: String?) {
        invalidatePendingLookup()
        let generation = lookupGeneration
        let engine = self.engine
        guard usesAsyncLookup else {
            var preds = engine.predictions(after: context, limit: 24)
            if let removedText { preds.removeAll { $0.text == removedText } }
            candidates = preds
            return
        }
        let box = lookupBox
        engineQueue.async { [weak self] in
            // 若排隊期間用戶已按下新字母，直接跳過過時的聯想查詢，讓新按鍵查詞零等待執行
            guard box.latestGeneration == generation else { return }
            var preds = NaviSignpost.measure("predict") { engine.predictions(after: context, limit: 24) }
            guard box.latestGeneration == generation else { return }
            if let removedText { preds.removeAll { $0.text == removedText } }
            let result = preds
            DispatchQueue.main.async { [weak self] in
                guard let self, generation == self.lookupGeneration, !self.isComposing else { return }
                self.candidates = result
            }
        }
    }

    /// 鍵盤出現時於背景預熱引擎（排入同一佇列，不與之後的查詢爭鎖）。
    public func warmUpEngine() {
        let engine = self.engine
        if usesAsyncLookup {
            engineQueue.async { engine.warmUp() }
        } else {
            engine.warmUp()
        }
    }

    /// 釋放引擎快取：排在查詢佇列後執行，不與進行中的查詢爭用。
    public func trimEngineMemory() {
        let engine = self.engine
        lookupBox.clearPrefetch()
        if usesAsyncLookup {
            engineQueue.async { engine.trimMemory() }
        } else {
            engine.trimMemory()
        }
    }

    /// 讓進行中的背景查詢結果作廢（上屏、重置或改為顯示聯想時）。
    private func invalidatePendingLookup() {
        lookupGeneration &+= 1
        appliedGeneration = lookupGeneration
        lookupBox.setLatestGeneration(lookupGeneration)
    }

    /// 背景查詢：透過 `lookupBox.pendingQuery` 自動將排隊期間的多鍵輸入折疊為最新一鍵，跑完立即經主線程 RunLoop 套用。
    private func scheduleLookup() {
        let queryInput = effectiveLookupInput
        let querySamples = (activeHighlightedSyllableOption != nil) ? [:] : touchSamples
        lookupBox.setPendingQuery(
            generation: lookupGeneration,
            input: queryInput,
            limit: candidateLimit,
            samples: querySamples,
            context: activeComposingContext
        )
        guard !lookupInFlight else { return }
        lookupInFlight = true
        let engine = self.engine
        let box = lookupBox
        engineQueue.async { [weak self] in
            var latestResult: (result: LookupResult, generation: Int)?
            while let query = box.takePendingQuery() {
                let result: LookupResult
                if let hit = box.matchingPrefetch(input: query.input, limit: query.limit, samples: query.samples, context: query.context) {
                    result = hit
                } else {
                    result = NaviSignpost.measure("lookup") {
                        engine.lookupCandidates(query.input, limit: query.limit, touchSamples: query.samples, composingContext: query.context)
                    }
                }
                box.store(result, generation: query.generation)
                latestResult = (result, query.generation)
            }
            DispatchQueue.main.async { [weak self] in
                self?.finishLookup(latestResult)
            }
        }
    }

    private func finishLookup(_ latest: (result: LookupResult, generation: Int)?) {
        lookupInFlight = false
        if let latest, latest.generation == lookupGeneration {
            if appliedGeneration != latest.generation {
                applyLookupResult(latest.result, generation: latest.generation)
            }
        } else if !rawInput.isEmpty, appliedGeneration != lookupGeneration {
            if let hit = lookupBox.take(generation: lookupGeneration) {
                applyLookupResult(hit, generation: lookupGeneration)
            } else {
                scheduleLookup()
            }
        }
    }

    /// 內嵌預編輯文字：已選詞 + 切分後的剩餘拼音，例如「儂hau」。
    public var inlinePreeditText: String { preeditSelectedText + preeditReading }

    private func syncMarkedText() {
        guard let output else { return }
        if !isComposing {
            clearMarkedText()
        } else if usesInlinePreedit, output.supportsMarkedText {
            let text = inlinePreeditText
            if !isMarking || text != lastMarkedText {
                output.setMarkedText(text)
                isMarking = true
                lastMarkedText = text
            }
        }
    }

    private func clearMarkedText() {
        guard isMarking else { return }
        output?.setMarkedText("")
        output?.unmarkText()
        isMarking = false
        lastMarkedText = ""
    }
}


/// 背景查詢結果暫存（引擎佇列寫入、主線程讀取），同時記錄最新排程代數與單槽位按下預熱結果，避免同一按鍵按下與抬起重複查詞。
private final class LookupResultBox: @unchecked Sendable {
    struct PendingQuery {
        let generation: Int
        let input: String
        let limit: Int
        let samples: [Int: KeyTouchSample]
        let context: String?
    }

    private let lock = NSLock()
    private var generation = -1
    private var latestScheduled = 0
    private var result: LookupResult?
    private var pendingQuery: PendingQuery?
    private var prefetched: (input: String, limit: Int, samples: [Int: KeyTouchSample], context: String?, result: LookupResult)?

    var latestGeneration: Int {
        lock.withLock { latestScheduled }
    }

    var hasPendingQuery: Bool {
        lock.withLock { pendingQuery != nil }
    }

    func setLatestGeneration(_ gen: Int) {
        lock.withLock {
            latestScheduled = gen
            if let q = pendingQuery, q.generation != gen {
                pendingQuery = nil
            }
        }
    }

    func setPendingQuery(generation: Int, input: String, limit: Int, samples: [Int: KeyTouchSample], context: String?) {
        lock.withLock {
            latestScheduled = generation
            pendingQuery = PendingQuery(generation: generation, input: input, limit: limit, samples: samples, context: context)
        }
    }

    func takePendingQuery() -> PendingQuery? {
        lock.withLock {
            guard let q = pendingQuery else { return nil }
            pendingQuery = nil
            guard q.generation == latestScheduled else { return nil }
            return q
        }
    }

    func store(_ result: LookupResult, generation: Int) {
        lock.withLock {
            self.result = result
            self.generation = generation
        }
    }

    func storePrefetch(_ result: LookupResult, input: String, limit: Int, samples: [Int: KeyTouchSample], context: String?) {
        lock.withLock {
            self.prefetched = (input, limit, samples, context, result)
        }
    }

    func matchingPrefetch(input: String, limit: Int, samples: [Int: KeyTouchSample], context: String?) -> LookupResult? {
        lock.withLock {
            guard let prefetched,
                  prefetched.input == input,
                  prefetched.limit == limit,
                  prefetched.samples == samples,
                  prefetched.context == context else {
                return nil
            }
            return prefetched.result
        }
    }

    func clearPrefetch() {
        lock.withLock {
            self.prefetched = nil
        }
    }

    /// 只在暫存的正是指定那次查詢時返回（之後即清空）。
    func take(generation: Int) -> LookupResult? {
        lock.withLock {
            guard self.generation == generation, let result else { return nil }
            self.result = nil
            return result
        }
    }
}
