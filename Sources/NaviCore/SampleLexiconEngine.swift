import Foundation

public struct LexiconEntry: Hashable, Sendable {
    public var text: String
    /// 以空格分隔的音節（吳語學堂拼音 / Wugniu 風格）。
    public var reading: String
    public var frequency: Int
    public var comment: String?

    public init(_ text: String, _ reading: String, _ frequency: Int, comment: String? = nil) {
        self.text = text
        self.reading = reading
        self.frequency = frequency
        self.comment = comment
    }

    var syllables: [Substring] { reading.split(separator: " ") }
    var compactReading: String { syllables.joined() }
    var initials: String { String(syllables.compactMap(\.first)) }
}

/// 基於記憶體小詞表的示例引擎，只用於開發 UI 與詞庫尚未建置時的保底驗證。
public struct SampleLexiconEngine: InputEngine {
    public let entries: [LexiconEntry]
    /// 普通話拼音詞表（混打／反查用），reading 為漢語拼音。
    public let mandarinEntries: [LexiconEntry]
    public var allowsMandarinPinyin: Bool

    public init(
        entries: [LexiconEntry] = SampleLexicon.entries,
        mandarinEntries: [LexiconEntry] = SampleLexicon.mandarinEntries,
        allowsMandarinPinyin: Bool = true
    ) {
        self.entries = entries
        self.mandarinEntries = mandarinEntries
        self.allowsMandarinPinyin = allowsMandarinPinyin
    }

    public func candidates(for input: String, limit: Int = 64) -> [Candidate] {
        let query = input.lowercased()
        guard !query.isEmpty else { return [] }

        var scored = Self.match(query, in: entries, kind: .lexicon, bias: 0)
        if allowsMandarinPinyin {
            scored += Self.match(query, in: mandarinEntries, kind: .mandarin, bias: -600_000)
        }

        var seen = Set<String>()
        let ranked = scored
            .sorted { $0.score > $1.score }
            .map(\.candidate)
            .filter { seen.insert($0.text).inserted }

        return Array(ranked.prefix(limit))
    }

    public func predictions(after context: String, limit: Int = 24) -> [Candidate] {
        let trimmed = context.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, limit > 0 else { return [] }
        var out: [Candidate] = []
        var seen = Set<String>()

        for entry in entries where entry.text.hasPrefix(trimmed) && entry.text.count > trimmed.count {
            let suffix = String(entry.text.dropFirst(trimmed.count))
            if seen.insert(suffix).inserted {
                out.append(Candidate(text: suffix, traditionalText: suffix, reading: "", matchedInput: ""))
            }
        }
        return Array(out.prefix(limit))
    }

    private static func match(
        _ query: String,
        in entries: [LexiconEntry],
        kind: CandidateKind,
        bias: Int
    ) -> [(candidate: Candidate, score: Int)] {
        var scored: [(candidate: Candidate, score: Int)] = []
        for entry in entries {
            let compact = entry.compactReading
            let score: Int
            let matched: String

            if compact == query {
                score = 4_000_000 + entry.frequency
                matched = query
            } else if entry.syllables.count > 1, entry.initials == query {
                score = 3_000_000 + entry.frequency
                matched = query
            } else if compact.hasPrefix(query) {
                score = 2_000_000 + entry.frequency
                matched = query
            } else if query.hasPrefix(compact) {
                score = 1_000_000 + compact.count * 10_000 + entry.frequency
                matched = compact
            } else {
                continue
            }

            let candidate = Candidate(
                text: entry.text,
                reading: entry.reading,
                matchedInput: matched,
                comment: entry.comment,
                kind: kind
            )
            scored.append((candidate, score + bias))
        }
        return scored
    }
}

/// 示例詞表（正式詞庫由 `Tools/lexicon/build_navi.py` 從上游詞典編譯生成）。
public enum SampleLexicon {
    public static let entries: [LexiconEntry] = [
        .init("儂好", "non hau", 1000, comment: "你好"),
        .init("儂", "non", 900, comment: "你"),
        .init("好", "hau", 800),
        .init("阿拉", "aq la", 950, comment: "我們／我"),
        .init("伊", "yi", 850, comment: "他／她"),
        .init("伊拉", "yi la", 800, comment: "他們"),
        .init("㑚", "na", 700, comment: "你們"),
        .init("啥", "sa", 800, comment: "什麼"),
        .init("啥人", "sa nin", 700, comment: "誰"),
        .init("物事", "meq zy", 650, comment: "東西"),
        .init("上海", "zaon he", 1000),
        .init("上海閒話", "zaon he ghe gho", 900, comment: "上海話"),
        .init("閒話", "ghe gho", 700, comment: "話"),
        .init("講閒話", "kaon ghe gho", 600, comment: "說話"),
        .init("講", "kaon", 700, comment: "說"),
        .init("謝謝儂", "zhia zhia non", 900, comment: "謝謝你"),
        .init("謝謝", "zhia zhia", 800),
        .init("勿", "veq", 850, comment: "不"),
        .init("覅", "viau", 700, comment: "不要"),
        .init("嘸沒", "m meq", 700, comment: "沒有"),
        .init("搿", "geq", 800, comment: "這"),
        .init("個", "gheq", 850, comment: "的"),
        .init("交關", "cio kue", 700, comment: "非常"),
        .init("老", "lau", 800, comment: "很"),
        .init("嗲", "tia", 650, comment: "好、棒"),
        .init("結棍", "ciq kuen", 600, comment: "厲害"),
        .init("適意", "seq i", 600, comment: "舒服"),
        .init("今朝", "cin tsau", 750, comment: "今天"),
        .init("明朝", "min tsau", 700, comment: "明天"),
        .init("昨日", "zoq nyiq", 650, comment: "昨天"),
        .init("辰光", "zen kuaon", 650, comment: "時候"),
        .init("曉得", "shiau teq", 700, comment: "知道"),
        .init("歡喜", "huoe shi", 650, comment: "喜歡"),
        .init("生氣", "san chi", 600),
        .init("光火", "kuaon hu", 500, comment: "生氣"),
        .init("吃飯", "chiq ve", 700),
        .init("吃", "chiq", 800),
        .init("一道", "iq dau", 600, comment: "一起"),
        .init("白相", "baq sian", 600, comment: "玩"),
        .init("屋裏", "oq li", 600, comment: "家裏"),
        .init("囡囡", "noe noe", 550, comment: "小女孩／寶貝"),
        .init("再會", "tse we", 600, comment: "再見"),
        .init("伐", "vaq", 750, comment: "嗎"),
        .init("是", "zy", 800),
        .init("有", "yeu", 800),
        .init("拉", "la", 700, comment: "在"),
    ]

    /// 普通話拼音（無調）→ 漢字。混打時直接出普通話詞。
    public static let mandarinEntries: [LexiconEntry] = [
        .init("你好", "ni hao", 900),
        .init("喜歡", "xi huan", 800),
        .init("知道", "zhi dao", 800),
        .init("生氣", "sheng qi", 700),
        .init("今天", "jin tian", 800),
        .init("什麼", "shen me", 800),
        .init("厲害", "li hai", 700),
    ]
}
