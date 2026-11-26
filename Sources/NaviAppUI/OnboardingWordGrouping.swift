import NaviCore

/// 合併例句中的標點與前一個詞，保留詞本身以維持漢字與拼音對齊。
enum OnboardingWordGrouping {
    struct Unit {
        let token: OnboardingRomanizationExample.Token
        var punctuation: String
    }

    static func make(_ tokens: [OnboardingRomanizationExample.Token]) -> [Unit] {
        var result: [Unit] = []
        for token in tokens {
            if token.reading == nil, !result.isEmpty {
                result[result.count - 1].punctuation += token.traditional
            } else {
                result.append(Unit(token: token, punctuation: ""))
            }
        }
        return result
    }
}
