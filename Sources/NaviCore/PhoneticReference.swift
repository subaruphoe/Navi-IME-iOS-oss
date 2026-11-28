import Foundation

/// 三套拼音參考表，支援依用戶當前方案、尖團、擦音簡打與口音設定動態過濾及轉寫。
public struct PhoneticReferenceEntry: Sendable, Equatable, Hashable {
    public let yahwe: String
    public let wugniu: String
    public let qian: String
    public let traditional: String
    public let simplified: String

    public init(_ yahwe: String, _ wugniu: String, _ qian: String, _ simplified: String, traditional: String? = nil) {
        self.yahwe = yahwe
        self.wugniu = wugniu
        self.qian = qian
        self.simplified = simplified
        self.traditional = traditional ?? simplified
    }

    public func spelling(for scheme: RomanizationScheme) -> String {
        switch scheme {
        case .wugniu: wugniu
        case .yahwe: yahwe
        case .qianNairong: qian
        }
    }

    public func examples(for script: ScriptOutput) -> String {
        script == .traditional ? traditional : simplified
    }
}

public enum PhoneticReference {
    /// 未合流基準輔音表（28 條，錢拼隱藏 `lh`）。
    public static let consonants: [PhoneticReferenceEntry] = [
        .init("p", "p", "b", "巴百"),
        .init("ph", "ph", "p", "怕捧"),
        .init("b", "b", "bh", "旁别", traditional: "旁別"),
        .init("m", "m", "mh", "没母", traditional: "沒母"),
        .init("f", "f", "f", "夫反"),
        .init("v", "v", "fh", "佛犯"),
        .init("t", "t", "d", "多德"),
        .init("th", "th", "t", "体通", traditional: "體通"),
        .init("d", "d", "dh", "地同"),
        .init("n", "n", "n", "纳努", traditional: "納努"),
        .init("ny", "gn", "nh", "尼女"),
        .init("l", "l", "lh", "勒路"),
        .init("lh", "lh", "", "了拉"),
        .init("ts", "ts", "z", "煮增质", traditional: "煮增質"),
        .init("tsh", "tsh", "c", "处仓出", traditional: "處倉出"),
        .init("s", "s", "s", "书三", traditional: "書三"),
        .init("z", "z", "sh", "传食", traditional: "傳食"),
        .init("c", "c", "j", "居尖"),
        .init("ch", "ch", "q", "曲青"),
        .init("j", "j", "jh", "求极", traditional: "求極"),
        .init("sh", "sh", "x", "戏血", traditional: "戲血"),
        .init("zh", "zh", "xh", "谢墙", traditional: "謝牆"),
        .init("k", "k", "g", "工各"),
        .init("kh", "kh", "k", "苦客"),
        .init("g", "g", "gh", "共搞"),
        .init("ng", "ng", "ng", "鹅牙", traditional: "鵝牙"),
        .init("h", "h", "h", "好黑"),
        .init("gh / w / y", "gh / w / y", "hh / wh / yh", "红胡夜", traditional: "紅胡夜"),
    ]

    /// 未合流基準元音表（53 條，含老派 -ae 與噝音 -yu 韻系，錢拼隱藏 `mh`/`nh`，已移除詞庫不使用的 ou）。
    public static let vowels: [PhoneticReferenceEntry] = [
        .init("a", "a", "a", "蟹"),
        .init("ua", "ua", "ua", "怪"),
        .init("ia", "ia", "ia", "写", traditional: "寫"),
        .init("o", "o", "o", "沙"),
        .init("io", "io", "io", "靴"),
        .init("y", "y", "y", "斯"),
        .init("yu", "yu", "y", "书", traditional: "書"),
        .init("i", "i", "i", "移"),
        .init("u", "u", "u", "副"),
        .init("iu", "iu", "(y)u", "喂", traditional: "餵"),
        .init("e", "e", "e", "雷"),
        .init("ue", "ue", "ue", "会", traditional: "會"),
        .init("ae", "ae", "ae", "兰", traditional: "蘭"),
        .init("uae", "uae", "uae", "关", traditional: "關"),
        .init("iae", "iae", "iae", "也"),
        .init("au", "au", "ao", "包"),
        .init("iau", "iau", "iao", "萧", traditional: "蕭"),
        .init("eu", "eu", "ou", "勾"),
        .init("ieu", "ieu", "iou", "旧", traditional: "舊"),
        .init("ie", "ie", "ie", "先"),
        .init("oe", "oe", "oe", "干"),
        .init("uoe", "uoe", "uoe", "碗"),
        .init("ioe", "ioe", "ioe", "捐"),
        .init("an", "an", "an", "梗"),
        .init("uan", "uan", "uan", "横", traditional: "橫"),
        .init("ian", "ian", "ian", "阳", traditional: "陽"),
        .init("aon", "aon", "ang", "刚", traditional: "剛"),
        .init("uaon", "uaon", "uang", "黄", traditional: "黃"),
        .init("iaon", "iaon", "iang", "旺"),
        .init("on", "on", "ong", "东", traditional: "東"),
        .init("ion", "ion", "iong", "兄"),
        .init("en", "en", "en", "真"),
        .init("uen", "uen", "uen", "昆"),
        .init("in", "in", "in", "清"),
        .init("iu(i)n", "iun", "(y)un", "君"),
        .init("aeh", "aeq", "ak", "鸭", traditional: "鴨"),
        .init("uaeh", "uaeq", "uak", "刮"),
        .init("iaeh", "iaeq", "iak", "甲"),
        .init("ah", "aq", "ak", "格"),
        .init("uah", "uaq", "uak", "呱"),
        .init("iah", "iaq", "iak", "脚", traditional: "腳"),
        .init("eh", "eq", "ek", "黑"),
        .init("ueh", "ueq", "uek", "阔", traditional: "闊"),
        .init("ih", "iq", "ik", "立"),
        .init("iuih", "iuq", "yuik", "决", traditional: "決"),
        .init("oh", "oq", "ok", "读", traditional: "讀"),
        .init("ioh", "ioq", "iok", "局"),
        .init("r", "er", "er", "而"),
        .init("m", "m", "m", "无", traditional: "無"),
        .init("mh", "mh", "", "姆"),
        .init("n", "n", "n", "尔", traditional: "爾"),
        .init("nh", "nh", "", "嗯"),
        .init("ng", "ng", "ng", "五"),
    ]

    /// 依用戶當前設定過濾並轉寫輔音表：
    /// - 錢拼隱藏 `lh`。
    /// - 開啟分尖團、開啟齊其弗分、或（非錢拼下）開啟擦音簡打時，隱藏 `zh`（錢拼 `xh`）。
    /// - 非錢拼下開啟擦音簡打時，`ts` → `tz`、`tsh` → `ts`。
    /// - 開啟分尖團時，`c`／`ch` 例字換為純團音字（「居雞」「曲氣」）。
    public static func consonants(
        scheme: RomanizationScheme,
        distinguishesTsiedoe: Bool = false,
        affricateShorthand: Bool = false,
        accent: AccentOptions = .newStyle
    ) -> [PhoneticReferenceEntry] {
        let usesShorthand = affricateShorthand && scheme != .qianNairong
        let hidesZh = distinguishesTsiedoe || accent.mergesZhiJi || usesShorthand

        return consonants.compactMap { entry in
            switch entry.wugniu {
            case "lh" where scheme == .qianNairong:
                return nil
            case "zh" where hidesZh:
                return nil
            case "ts" where usesShorthand:
                return PhoneticReferenceEntry("tz", "tz", entry.qian, entry.simplified, traditional: entry.traditional)
            case "tsh" where usesShorthand:
                return PhoneticReferenceEntry("ts", "ts", entry.qian, entry.simplified, traditional: entry.traditional)
            case "c" where distinguishesTsiedoe:
                return PhoneticReferenceEntry(entry.yahwe, entry.wugniu, entry.qian, "居鸡", traditional: "居雞")
            case "ch" where distinguishesTsiedoe:
                return PhoneticReferenceEntry(entry.yahwe, entry.wugniu, entry.qian, "曲气", traditional: "曲氣")
            default:
                return entry
            }
        }
    }

    /// 依用戶當前方案與口音設定過濾元音表：
    /// - 衣煙弗分：隱藏 `ie`
    /// - 來蘭弗分：隱藏 `ae`、`uae`、`iae`
    /// - 司書弗分（或錢拼）：隱藏 `yu`（留 `y`）
    /// - 乾官弗分：隱藏 `uoe`（留 `oe`）
    /// - 打黨弗分：隱藏 `an`、`uan`、`ian`（留 `aon`、`uaon`、`iaon`）
    /// - 八百弗分（或錢拼）：隱藏 `aeq`、`uaeq`、`iaeq`（留 `aq`、`uaq`、`iaq`）
    /// - 約一弗分：隱藏 `iaq`（留 `iq`）
    /// - 格割弗分：隱藏 `eq`、`ueq`（留 `aq`、`uaq`）
    /// - 國骨弗分：隱藏 `ueq`（留 `oq`）
    /// - 月肉弗分：隱藏 `iuq`（留 `ioq`）
    public static func vowels(
        scheme: RomanizationScheme,
        accent: AccentOptions = .newStyle,
        checkedToneCoda: CheckedToneCoda = .followScheme
    ) -> [PhoneticReferenceEntry] {
        let filtered = vowels.filter { entry in
            switch entry.wugniu {
            case "ie":
                return !accent.mergesIeI
            case "ae", "uae", "iae":
                return !accent.mergesAeE
            case "yu":
                return scheme != .qianNairong && !accent.mergesYuY
            case "uoe":
                return !accent.mergesUoeOe
            case "an", "uan", "ian":
                return !accent.mergesAonAn
            case "aeq", "uaeq", "iaeq":
                return scheme != .qianNairong && !accent.mergesAehAh
            case "iaq":
                return !accent.mergesIaqIq
            case "eq":
                return !accent.mergesAhEh
            case "ueq":
                return !accent.mergesAhEh && !accent.mergesUeqOq
            case "iuq":
                return !accent.mergesIuhIoh
            case "mh", "nh":
                return scheme != .qianNairong
            default:
                return true
            }
        }
        guard checkedToneCoda.effective(for: scheme) != scheme.defaultCheckedToneCoda else {
            return filtered
        }
        return filtered.map { entry in
            PhoneticReferenceEntry(
                Wugniu.applyCheckedToneCoda(entry.yahwe, coda: checkedToneCoda, scheme: .yahwe),
                Wugniu.applyCheckedToneCoda(entry.wugniu, coda: checkedToneCoda, scheme: .wugniu),
                Wugniu.applyCheckedToneCoda(entry.qian, coda: checkedToneCoda, scheme: .qianNairong),
                entry.simplified,
                traditional: entry.traditional
            )
        }
    }
}
