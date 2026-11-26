import Foundation

/// 正字法預設：一次套用整套虛詞寫法，類似口音預設。未列出的組用詞庫預設寫法（rank 0）。
public enum OrthographyPreset: String, CaseIterable, Identifiable, Sendable {
    case common
    case dictionary
    case missionary
    case custom

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .common: "通用吳語"
        case .dictionary: "上海話大詞典"
        case .missionary: "傳教士"
        case .custom: "自訂"
        }
    }

    public func title(for script: ScriptOutput) -> String {
        NaviI18n.text(title, script: script)
    }

    /// 與詞庫預設不同的寫法。
    public var overrides: [String: String] {
        switch self {
        case .common:
            return ["{geq}": "箇", "{leq laq}": "在扗", "{peq}": "畀", "{taeq}": "𡍲", "{yi}": "佢"]
        case .dictionary:
            return [
                "{leq/laq}": "辣", "{leq he}": "辣海", "{leq ke}": "辣蓋", "{leq laq}": "辣辣", "{leq laon}": "辣浪",
                "{laon}（上面）": "浪", "{geq}": "搿", "{e}": "哀", "{gha li}": "阿里", "{taeq}": "搭", "{veq}": "勿", "{yi}": "伊", "{peq}": "撥",
            ]
        case .missionary:
            return [
                "{leq/laq}": "垃", "{leq he}": "垃壗", "{leq ke}": "垃垓", "{leq laq}": "垃拉", "{leq laon}": "垃埌",
                "{laon}（上面）": "埌", "{geq}": "搿", "{e}": "哀", "{gha li}": "阿里", "{taeq}": "墶", "{va}": "否", "{veq}": "勿", "{yi}": "伊", "{peq}": "撥",
            ]
        case .custom:
            return [:]
        }
    }

    /// 該預設下每組的寫法；組內沒有的寫法略過（詞庫更新後可能移除）。
    public func selections(for groups: [FunctionWordGroup]) -> [String: String] {
        var out: [String: String] = [:]
        for g in groups {
            if let v = overrides[g.id], g.variants.contains(v) {
                out[g.id] = v
            } else if let first = g.variants.first {
                out[g.id] = first
            }
        }
        return out
    }

    /// 當前選擇符合哪個預設；都不符合即自訂。`current` 缺的組按預設寫法計。
    public static func matching(_ current: [String: String], groups: [FunctionWordGroup]) -> OrthographyPreset {
        let effective = Dictionary(uniqueKeysWithValues: groups.map { ($0.id, current[$0.id] ?? $0.variants.first ?? "") })
        for preset in [OrthographyPreset.common, .dictionary, .missionary] where preset.selections(for: groups) == effective {
            return preset
        }
        return .custom
    }
}
