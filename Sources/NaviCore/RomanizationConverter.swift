import Foundation

/// 一條音節改寫規則（正則）。規則按順序套用於**單個音節**，需要時請自行用 `^` / `$` 錨定聲母或韻母。
public struct RomanizationRule: Sendable, Hashable {
    public var pattern: String
    public var template: String

    public init(_ pattern: String, _ template: String) {
        self.pattern = pattern
        self.template = template
    }
}

/// 基於正則的拼音方案轉換器。
///
/// 詞庫以吳語學堂拼音（Wugniu）為唯一權威存儲；協會式、錢乃榮等方案由規則推導。
/// 用途：
/// - 建庫時為每個方案生成索引列（輸入走索引，避免在前綴輸入時做不完整的轉換）；
/// - 顯示時把讀音轉成用戶所選方案。
public struct RomanizationConverter: @unchecked Sendable {
    // NSRegularExpression 是不可變且線程安全的，因此標記為 @unchecked Sendable。
    private let compiled: [(regex: NSRegularExpression, template: String)]
    public let rules: [RomanizationRule]

    public init(rules: [RomanizationRule]) throws {
        self.rules = rules
        self.compiled = try rules.map { rule in
            (try NSRegularExpression(pattern: rule.pattern), rule.template)
        }
    }

    public static let identity = try! RomanizationConverter(rules: [])

    public func convert(syllable: String) -> String {
        var result = syllable
        for (regex, template) in compiled {
            let range = NSRange(result.startIndex..., in: result)
            result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: template)
        }
        return result
    }

    /// 轉換以空格分隔的讀音。
    public func convert(reading: String) -> String {
        reading.split(separator: " ").map { convert(syllable: String($0)) }.joined(separator: " ")
    }
}

extension RomanizationScheme {
    /// 從 Wugniu 轉到本方案的規則。
    public var rulesFromWugniu: [RomanizationRule] {
        switch self {
        case .wugniu:
            []
        case .yahwe:
            [
                RomanizationRule("^er$", "r"),
                RomanizationRule("^gn(?!i)", "nyi"),
                RomanizationRule("^gn", "ny"),
                RomanizationRule("iuq$", "iuih"),
                RomanizationRule("iun$", "iuin"),
                RomanizationRule("q$", "h"),
            ]
        case .qianNairong:
            [
                RomanizationRule("^([mnl])h", "$1"),
                RomanizationRule("^(g|k)n", "n"),
                RomanizationRule("^nk", "ng"),
                RomanizationRule("^(tsh|ts|s|z)yu$", "$1y"),
                RomanizationRule("^gh", "hh"),
                RomanizationRule("^(c|j|[csz]h)i(?=u)", "$1"),
                RomanizationRule("^([bdgj])", "$1h"),
                RomanizationRule("q", "k"),
                RomanizationRule("ch", "q"),
                RomanizationRule("c", "j"),
                RomanizationRule("^sh", "x"),
                RomanizationRule("zh", "xh"),
                RomanizationRule("z", "sh"),
                RomanizationRule("tsh", "c"),
                RomanizationRule("ts", "z"),
                RomanizationRule("^p(?!h)", "b"),
                RomanizationRule("^t(?!h)", "d"),
                RomanizationRule("^k(?!h)", "g"),
                RomanizationRule("^([ptk])h", "$1"),
                RomanizationRule("v", "fh"),
                RomanizationRule("^wue", "we"),
                RomanizationRule("^([yw])", "$1h"),
                RomanizationRule("^i(?=[aeou])", "y"),
                RomanizationRule("^u(?=[aeo])", "w"),
                RomanizationRule("^i(?=n|k|$)", "yi"),
                RomanizationRule("^u$", "wu"),
                RomanizationRule("iu", "yu"),
                RomanizationRule("(yh?)oe", "$1uoe"),
                RomanizationRule("(jh?|q|xh?)ioe", "$1uoe"),
                RomanizationRule("(nh?)ioe", "$1yuoe"),
                RomanizationRule("au", "ao"),
                RomanizationRule("eu", "ou"),
                RomanizationRule("iou", "iu"),
                RomanizationRule("aon", "ang"),
                RomanizationRule("on", "ong"),
                RomanizationRule("uk", "uik"),
                RomanizationRule("^(?![yw])(.+)uen$", "$1un"),
            ]
        }
    }

    public func converterFromWugniu() throws -> RomanizationConverter {
        try RomanizationConverter(rules: rulesFromWugniu)
    }
}
