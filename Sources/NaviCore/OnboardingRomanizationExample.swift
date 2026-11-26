import Foundation

/// 引導頁例句：以用戶提供的分尖團吳語學堂讀音為基準，顯示時套用現有口音及拼音方案轉寫。
public enum OnboardingRomanizationExample {
    public struct Token: Sendable, Equatable {
        public let traditional: String
        public let simplified: String
        public let reading: String?

        public init(_ traditional: String, simplified: String? = nil, reading: String? = nil) {
            self.traditional = traditional
            self.simplified = simplified ?? traditional
            self.reading = reading
        }

        public func text(script: ScriptOutput) -> String {
            script == .traditional ? traditional : simplified
        }

        public func displayReading(
            scheme: RomanizationScheme,
            distinguishesTsiedoe: Bool,
            accent: AccentOptions,
            affricateShorthand: Bool = false,
            checkedToneCoda: CheckedToneCoda = .followScheme
        ) -> String {
            guard let reading else { return "" }
            let original = reading.split(separator: " ").map(String.init)
            let displayed = Wugniu.displayReading(
                reading, distinguishesTsiedoe: distinguishesTsiedoe,
                accent: accent, scheme: .wugniu, text: traditional
            ).split(separator: " ").map(String.init)
            return zip(original, displayed).map { raw, base in
                let accepted = Wugniu.acceptableInputs(
                    for: raw, distinguishesTsiedoe: distinguishesTsiedoe, accent: accent, scheme: .wugniu
                )
                var selected = base
                // 查詢引擎對合流允許多種拼法；介紹頁優先展示 ji- 和 -oe 合流後的寫法，
                // 且僅在同一引擎的可接受輸入集合確實包含該形式時採用。
                if accent.mergesZhiJi {
                    let merged: String?
                    if selected.hasPrefix("zhi") {
                        merged = "ji" + selected.dropFirst(3)
                    } else if selected.hasPrefix("zi") {
                        merged = "ji" + selected.dropFirst(2)
                    } else {
                        merged = nil
                    }
                    if let merged, accepted.contains(merged) { selected = merged }
                }
                if accent.mergesUoeOe, selected.hasSuffix("uoe") {
                    let merged = String(selected.dropLast(3)) + "oe"
                    if accepted.contains(merged) { selected = merged }
                }
                let converted: String
                switch scheme {
                case .wugniu: converted = selected
                case .yahwe: converted = Wugniu.toYahwe(selected)
                case .qianNairong: converted = Wugniu.toQian(selected)
                }
                let withCoda = Wugniu.applyCheckedToneCoda(converted, coda: checkedToneCoda, scheme: scheme)
                if affricateShorthand && scheme != .qianNairong {
                    return Wugniu.applyAffricateShorthand([withCoda]).first ?? withCoda
                }
                return withCoda
            }.joined(separator: " ")
        }
    }

    /// 使用詞庫中保留區別的讀音作基準，顯示時按口音、方案與尖團設定轉寫。
    public static let paragraphs: [[Token]] = [
        [
            Token("箇𡍲", simplified: "箇𡍲", reading: "geq taeq"),
            Token("請", simplified: "请", reading: "tshin"),
            Token("先", reading: "sie"),
            Token("揀", simplified: "拣", reading: "ke"),
            Token("儂", simplified: "侬", reading: "non"),
            Token("歡喜", simplified: "欢喜", reading: "huoe shi"),
            Token("个", reading: "gheq"),
            Token("拼音", reading: "phin in"),
            Token("方案", reading: "faon oe"),
            Token("。"),
        ],
        [
            Token("心", reading: "sin"),
            Token("裏向", simplified: "里向", reading: "li shian"),
            Token("弗", reading: "veq"),
            Token("大", reading: "da"),
            Token("篤定", simplified: "笃定", reading: "toq din"),
            Token("？"),
            Token("儘管", simplified: "尽管", reading: "zin kuoe"),
            Token("試試", simplified: "试试", reading: "sy sy"),
            Token("看", reading: "khoe"),
            Token("，"),
            Token("阿拉", reading: "aq la"),
            Token("挨下來", simplified: "挨下来", reading: "a gho le"),
            Token("會得", simplified: "会得", reading: "we teq"),
            Token("教", reading: "kau"),
            Token("清爽", reading: "tshin saon"),
            Token("。"),
        ],
    ]
}
