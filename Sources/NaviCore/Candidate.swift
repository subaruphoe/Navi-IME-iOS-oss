import Foundation

/// 候選詞來源，決定排序權重與 UI 呈現。
public enum CandidateKind: Hashable, Sendable {
    /// 上海話詞庫直接命中。
    case lexicon
    /// 由漢語拼音混打／反查得到（輸入的是普通話拼音）。
    case mandarin
    /// 高置信英語輸入識別。
    case english
}

/// 候選詞。
public struct Candidate: Hashable, Sendable, Identifiable {
    /// 上屏文字（已按用戶設定轉成繁或簡），例如「儂好」。
    public var text: String
    /// 繁體原文（詞庫鍵）。用於查用戶詞頻等；繁體模式下與 `text` 相同。
    public var traditionalText: String
    /// 讀音（以空格分隔音節），例如 "non hau"。
    public var reading: String
    /// 底層詞庫權威吳語學堂讀音（無損跨方案記憶用；未提供時由引擎按當前設定推導）。
    public var canonicalReading: String?
    /// 普通話模式下可選附帶的上海話讀音標註。
    public var wuReading: String?
    /// 是否為語法虛詞簇或包含虛詞詞素片段（用於過濾自組詞與靜態詞頻記憶，確保正字法切換即時生效）。
    public var containsFunctionWord: Bool
    /// 選中此候選時，從原始輸入中消耗掉的部分。
    /// 例如輸入 "nonhau" 選「儂」時為 "non"，剩下 "hau" 繼續組字。
    public var matchedInput: String
    /// 可選的註解（例如普通話釋義），顯示於候選面板。
    public var comment: String?
    public var kind: CandidateKind
    /// 是否來自用戶打字記憶（自組詞）。長按此類候選可彈出「刪脫」以從記憶中移除。
    public var isUserMemory: Bool
    public let id: String

    /// 此候選是否為 Emoji 符號。
    public var isEmoji: Bool {
        guard !text.isEmpty else { return false }
        return text.unicodeScalars.contains { scalar in
            scalar.properties.isEmojiPresentation || (scalar.properties.isEmoji && scalar.value > 0x00FF)
        }
    }

    public init(
        text: String,
        traditionalText: String? = nil,
        reading: String,
        canonicalReading: String? = nil,
        wuReading: String? = nil,
        containsFunctionWord: Bool = false,
        matchedInput: String,
        comment: String? = nil,
        kind: CandidateKind = .lexicon,
        isUserMemory: Bool = false
    ) {
        self.text = text
        self.traditionalText = traditionalText ?? text
        self.reading = reading
        self.canonicalReading = canonicalReading
        self.wuReading = wuReading
        self.containsFunctionWord = containsFunctionWord
        self.matchedInput = matchedInput
        self.comment = comment
        self.kind = kind
        self.isUserMemory = isUserMemory
        self.id = "\(text)|\(reading)|\(matchedInput)"
    }

    public static func == (lhs: Candidate, rhs: Candidate) -> Bool {
        lhs.text == rhs.text
            && lhs.traditionalText == rhs.traditionalText
            && lhs.reading == rhs.reading
            && lhs.wuReading == rhs.wuReading
            && lhs.matchedInput == rhs.matchedInput
            && lhs.comment == rhs.comment
            && lhs.kind == rhs.kind
            && lhs.isUserMemory == rhs.isUserMemory
            && lhs.id == rhs.id
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(text)
        hasher.combine(traditionalText)
        hasher.combine(reading)
        hasher.combine(wuReading)
        hasher.combine(matchedInput)
        hasher.combine(comment)
        hasher.combine(kind)
        hasher.combine(isUserMemory)
        hasher.combine(id)
    }
}

/// 九鍵（T9）模式下顯示於候選列上方橫向「選讀音列」的可選首段音節／字母（對齊 iOS 原生九鍵，如按 `64` 列出 `mi`、`ni`、`m`、`n`、`o`）。
public struct SyllableOption: Sendable, Equatable, Hashable, Identifiable {
    /// 顯示並用於鎖定首段讀音的當前方案拼音字串（如 `"mi"`、`"ni"`、`"m"`）。
    public var text: String
    /// 點選後消耗自首個未鎖定數字起的九鍵數字個數（如 `"mi"` 消耗 2 碼、單鍵字母 `"m"` 消耗 1 碼）。
    public var consumedCount: Int

    public var id: String { "\(text)|\(consumedCount)" }

    public init(text: String, consumedCount: Int) {
        self.text = text
        self.consumedCount = consumedCount
    }
}

/// 一次查詢的結果：候選列 + 依詞庫消歧後的預編輯拼音 + 九鍵可選讀音列。
public struct LookupResult: Sendable, Equatable {
    public var candidates: [Candidate]
    public var preedit: String?
    /// 九鍵組字時供頂部橫向「選讀音列」展示的首段可選音節／單字母列表（26 鍵模式下為空）。
    public var syllableOptions: [SyllableOption]

    public init(
        candidates: [Candidate] = [],
        preedit: String? = nil,
        syllableOptions: [SyllableOption] = []
    ) {
        self.candidates = candidates
        self.preedit = preedit
        self.syllableOptions = syllableOptions
    }
}

/// 單次按鍵的連續觸點鄰鍵樣本（值類型、零堆分配）：記錄觸點附近的至多 2 個鄰鍵及其對數似然空間罰分。
public struct KeyTouchSample: Sendable, Equatable {
    public var alt1: Character?
    public var penalty1: Int16
    public var alt2: Character?
    public var penalty2: Int16

    public init(
        alt1: Character? = nil,
        penalty1: Int16 = 1200,
        alt2: Character? = nil,
        penalty2: Int16 = 2200
    ) {
        self.alt1 = alt1
        self.penalty1 = penalty1
        self.alt2 = alt2
        self.penalty2 = penalty2
    }
}

/// 輸入引擎：把原始拼音字串轉為候選詞。
public protocol InputEngine: Sendable {
    func candidates(for input: String, limit: Int) -> [Candidate]
    func lookup(_ input: String, limit: Int) -> LookupResult
    /// 帶按鍵容錯的查詢：`alternatives` 為「輸入下標 → 觸點附近的另一個鍵」（按在兩鍵交界時記錄）。
    func lookup(_ input: String, limit: Int, alternatives: [Int: Character]) -> LookupResult
    /// 帶連續觸點鄰鍵樣本的查詢。
    func lookup(_ input: String, limit: Int, touchSamples: [Int: KeyTouchSample]) -> LookupResult
    /// 預編輯欄顯示的拼音（例如切分後的 "non hau"）。
    func preeditDisplay(for input: String) -> String
    /// 無鎖、純記憶體的即時預編輯拼音切分（主線程每次按鍵時調用，不爭用背景 SQLite 查詢鎖）。
    func fastPreeditDisplay(for input: String) -> String
    /// 無鎖、純記憶體判定在當前 `rawInput` 之後輸入 `next` 是否能構成合法音節續接或新音節起首（供鍵盤前端交界動態寬容區 O(1) 判定）。
    func isPlausibleContinuation(after rawInput: String, next: Character) -> Bool
    /// 記錄用戶選詞或組句上屏，供記憶功能與上下文預測學習。
    func recordSelection(input: String, candidate: Candidate, previousContext: String?)
    /// 原子記錄單次上屏的所有選詞片段與合成自組詞（支援隨後的退格反悔回滾）。
    func recordCommittedTurn(segments: [Candidate], composed: Candidate?, previousContext: String?)
    /// 撤銷剛上屏一輪所記錄的自組詞或上下文搭配（用戶上屏後立即按退格反悔時調用）。
    func undoLastSelection()
    /// 從用戶打字記憶中移除指定的自組詞（打字時長按記憶候選詞彈出「刪脫」時調用）。
    @discardableResult
    func removeUserMemoryCandidate(_ candidate: Candidate) -> Bool
    /// 在無後續輸入時，根據剛上屏的上下文推薦下一個候選字詞（本地實詞 Bigram 與複合詞續寫）。
    func predictions(after context: String, limit: Int) -> [Candidate]
    func lookupCandidates(_ input: String, limit: Int, alternatives: [Int: Character]) -> LookupResult
    func lookupCandidates(_ input: String, limit: Int, touchSamples: [Int: KeyTouchSample]) -> LookupResult
    /// 帶當前分段選詞即時前文上下文（如長句已選首段「喫」，對剩餘「麵」提供連貫度參考）的候選查詢。
    func lookupCandidates(
        _ input: String,
        limit: Int,
        touchSamples: [Int: KeyTouchSample],
        composingContext: String?
    ) -> LookupResult
    /// 查詢或計算指定文字對應的上海話讀音標註（詞庫優先，多音以 ` / ` 分隔；未知整詞按子詞／單字計算合成）。
    func wuReadingAnnotation(for text: String) -> String
    /// 將繁體底本轉為引擎當前設定的輸出字形（繁體或簡體）。
    func convertToActiveScript(_ traditionalText: String) -> String
    /// 預熱快取與索引（於背景調用），避免首次按鍵、上屏時的冷啟動卡頓。
    func warmUp()
    /// 釋放可重建的快取（鍵盤收起、收到記憶體警告時調用）。
    func trimMemory()
}

extension InputEngine {
    public func preeditDisplay(for input: String) -> String { input }
    public func fastPreeditDisplay(for input: String) -> String { preeditDisplay(for: input) }
    public func isPlausibleContinuation(after rawInput: String, next: Character) -> Bool { true }
    public func recordSelection(input: String, candidate: Candidate, previousContext: String?) {}
    public func recordCommittedTurn(segments: [Candidate], composed: Candidate?, previousContext: String?) {
        var rolling = previousContext
        for seg in segments {
            recordSelection(input: seg.matchedInput, candidate: seg, previousContext: rolling)
            rolling = seg.traditionalText
        }
        if let composed {
            recordSelection(input: composed.matchedInput, candidate: composed, previousContext: previousContext)
        }
    }
    public func undoLastSelection() {}
    @discardableResult
    public func removeUserMemoryCandidate(_ candidate: Candidate) -> Bool { false }
    public func predictions(after context: String, limit: Int) -> [Candidate] { [] }

    public func lookupCandidates(_ input: String, limit: Int, alternatives: [Int: Character]) -> LookupResult {
        lookup(input, limit: limit, alternatives: alternatives)
    }

    public func lookupCandidates(_ input: String, limit: Int, touchSamples: [Int: KeyTouchSample]) -> LookupResult {
        var alts: [Int: Character] = [:]
        for (k, v) in touchSamples {
            if let a1 = v.alt1 { alts[k] = a1 }
        }
        return lookupCandidates(input, limit: limit, alternatives: alts)
    }

    public func lookupCandidates(
        _ input: String,
        limit: Int,
        touchSamples: [Int: KeyTouchSample],
        composingContext _: String?
    ) -> LookupResult {
        lookupCandidates(input, limit: limit, touchSamples: touchSamples)
    }

    public func wuReadingAnnotation(for text: String) -> String { "" }

    public func convertToActiveScript(_ traditionalText: String) -> String { traditionalText }

    public func warmUp() {}

    public func trimMemory() {}

    public func lookup(_ input: String, limit: Int, alternatives: [Int: Character]) -> LookupResult {
        lookup(input, limit: limit)
    }

    public func lookup(_ input: String, limit: Int, touchSamples: [Int: KeyTouchSample]) -> LookupResult {
        var alts: [Int: Character] = [:]
        for (k, v) in touchSamples {
            if let a1 = v.alt1 { alts[k] = a1 }
        }
        return lookup(input, limit: limit, alternatives: alts)
    }

    public func lookup(_ input: String, limit: Int) -> LookupResult {
        LookupResult(candidates: candidates(for: input, limit: limit))
    }
}
