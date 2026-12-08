import Foundation

/// Wugniu 正規化與三種拼音方案（吳語學堂 Wugniu `-q`、吳語協會 Yahwe `-h`、錢乃榮方案錢拼 `-k`）嚴格轉換。
/// 與 Tools/lexicon/wugniu_core.py 的 `index_syllable` / `fuzzy_syllable` 等價，由 wugniu_vectors.json 交叉驗證。
public enum Wugniu {
    static let deaccentMap: [Character: Character] = [
        "á": "a", "é": "e", "í": "i", "ó": "o", "ú": "u", "ý": "y",
        "ḿ": "m", "ń": "n", "ŕ": "r",
    ]
    static let accentMap: [Character: Character] = [
        "a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý",
    ]
    static let sonorantAccentMap: [Character: Character] = [
        "m": "ḿ", "n": "ń", "r": "ŕ",
    ]

    /// 蘇州口音（`suzhouOeE`）字集：提取自 `wugniu_suwu.dict.yaml` 中所有擦音／塞擦音後具 `-oe`（上海）與 `-e`（蘇州）分歧的字（如 歲、最、脆、水、銳、追、隨、罪、睡、誰…），
    /// 開啟「蘇州口音」時僅允許此集合內的字將 `tsoe/tshoe/soe/zoe` 打作 `tse/tshe/se/ze`，不會誤混「酸」「算」「鑽」「船」「專」等蘇滬一致讀 `-oe` 的字。
    public static let suzhouOeECharacters: Set<Character> = Set(
        "䭉催叡吹啐垂墜崔悴惙惴捶揣摧摻最椎槌槜歲毳毿水淬漼濉瀡炊焠燧猜率瑞璀瘁眭睡睢睿祟稅穗篅粹糝綏綴縗罪翠脃脆腏舍芮荽萃蕊蕤說誰諂贅追遂邃醉銳鋭錐錘鎚陲隋隧隨雖餟髓𣿂"
        + "岁税睡谁虽随遂隧穗髓锐锤坠缀赘掺籸缞说"
    )

    /// 次濁清化入聲（陰入 7 調，如「了 lheq」「呢 nheq」「咧 lhiq」「喏 nhoq」）字集：
    /// 未開啟「聲調撳鈕」時允許以 `lh- / nh- / mh-` + 入聲韻尾精準打出，不混入一般陽入字。
    public static let devoicedCheckedCharacters: Set<Character> = Set(
        "了呢咧喏啦𧻙孽搚㩉翋菈㕇𣤊𠜖𤛊𦒆"
    )

    /// 陰化聲母 → 普通聲母。
    static let forcedInitials: [(String, String)] = [
        ("mh", "m"), ("nh", "n"), ("lh", "l"), ("nk", "ng"), ("kn", "gn"),
    ]

    /// 成音節鼻音的陰平寫法（輸入別名，無論是否開啟聲調撳鈕皆接受）：mh = 陰平 m（姆）、nh = 陰平 n（嗯）。
    public static let yinpingNasalAliases: [(plain: String, yinping: String)] = [("m", "mh"), ("n", "nh")]

    /// 尖音 → 團音寫法。濁音 zi-／zhi- 音位上不分尖團，但拼寫上照 si-／shi- 的慣例處理：分尖團寫 zi-，不分尖團寫 zhi-。
    /// 詞庫一律存 zi-，顯示與輸入經此規則轉成 zhi-。
    static let tsiedoeRules: [(String, String)] = [
        ("tshi", "chi"), ("tsi", "ci"), ("si", "shi"), ("zi", "zhi"),
    ]

    /// 吳語學堂完整聲母表（按長度降序）。
    public static let initialsLongestFirst: [String] = [
        "tsh", "ph", "mh", "th", "nh", "nk", "kn", "lh", "ts", "ch", "gn", "sh", "zh", "kh", "gh", "ng",
        "p", "b", "m", "f", "v", "t", "d", "n", "l", "s", "z", "c", "j", "k", "g", "h", "y", "w",
    ]

    /// 錢乃榮方案（錢拼 `shanghe_xhipin`）聲母表（按長度降序）。
    public static let qianInitialsLongestFirst: [String] = [
        "bh", "dh", "gh", "jh", "xh", "hh", "fh", "sh", "yh", "wh", "ng",
        "b", "p", "m", "f", "v", "d", "t", "n", "l", "z", "c", "s", "j", "q", "x", "g", "k", "h", "y", "w",
    ]

    /// 吳語學堂單打聲母表（不含協會式 ny；不含陰化記號 nh/mh/lh/nk/kn）。
    public static let standaloneInitials: [String] = [
        "tsh", "ts", "ch", "sh", "zh", "kh", "gh", "gn", "ng", "ph", "th",
        "p", "b", "m", "f", "v", "t", "d", "n", "l", "s", "z", "c", "j", "k", "g", "h", "y", "w",
    ]

    /// 各拼音方案對應的單打聲母表。未開啟「聲調撳鈕」時，學堂額外支援單打 `lh`／`kn`，協會額外支援單打 `lh`。
    public static func standaloneInitials(for scheme: RomanizationScheme, allowsSonorantDevoiced: Bool = false) -> [String] {
        switch scheme {
        case .wugniu:
            return allowsSonorantDevoiced ? (standaloneInitials + ["lh", "kn"]) : standaloneInitials
        case .yahwe:
            let base = [
                "tsh", "ts", "ch", "sh", "zh", "kh", "gh", "ny", "ng", "ph", "th",
                "p", "b", "m", "f", "v", "t", "d", "n", "l", "s", "z", "c", "j", "k", "g", "h", "y", "w",
            ]
            return allowsSonorantDevoiced ? (base + ["lh"]) : base
        case .qianNairong:
            return qianInitialsLongestFirst
        }
    }

    /// 吳語學堂標準韻母表（保留 -ie、-aeq 及老派 -ae、噝音 -yu，由口音選項決定是否合流）。
    public static let finals: Set<String> = [
        "a", "o", "e", "i", "u", "y", "yu", "er",
        "au", "eu", "oe", "ia", "io", "ie", "iu", "ua", "ue",
        "iau", "ieu", "ioe", "uoe",
        "an", "aon", "en", "on", "in", "ian", "iaon", "ion", "iun", "uan", "uaon", "uen", "un", "yun",
        "aq", "aeq", "oq", "eq", "iq", "iaq", "iaeq", "ioq", "iuq", "uaq", "uaeq", "ueq", "uq", "yuq",
        "ae", "iae", "uae",
        "m", "n", "ng",
    ]

    /// 老派噝音圓脣舌尖元音音節（司書有別：書 syu、主 tsyu、處 tshyu、樹 zyu；零聲母 yu 為撮口呼，不屬此列）。
    static let sibilantYuSyllables: Set<String> = ["tsyu", "tshyu", "syu", "zyu"]

    /// 拆分音節為（聲母, 韻母）。零聲母音節的聲母為 `""`。
    public static func splitInitialFinal(_ syllable: String, scheme: RomanizationScheme = .wugniu) -> (initial: String, final: String) {
        let s = syllable.lowercased()
        if ["m", "n", "ng", "mh", "nh", "nk", "er", "r"].contains(s) {
            return ("", s)
        }
        let table: [String]
        switch scheme {
        case .wugniu:
            table = initialsLongestFirst
        case .yahwe:
            table = ["tsh", "mh", "nh", "lh", "ts", "ch", "sh", "zh", "kh", "gh", "ny", "ng", "ph", "th",
                     "p", "b", "m", "f", "v", "t", "d", "n", "l", "s", "z", "c", "j", "k", "g", "h", "y", "w"]
        case .qianNairong:
            table = qianInitialsLongestFirst
        }
        // 擦音簡打的輸入聲母 tz（代表 ts）
        if scheme != .qianNairong, s.hasPrefix("tz"), s.count > 2 {
            return ("tz", String(s.dropFirst(2)))
        }
        for initStr in table where s.hasPrefix(initStr) {
            let rest = String(s.dropFirst(initStr.count))
            if !rest.isEmpty {
                return (initStr, rest)
            }
        }
        return ("", s)
    }

    /// 是否為自成音節鼻音陰平寫法（`mh`／`nh`；錢拼不適用）。
    public static func isStandaloneSonorantYinping(_ syllable: String, scheme: RomanizationScheme) -> Bool {
        guard scheme != .qianNairong else { return false }
        let s = syllable.lowercased()
        return s == "mh" || s == "nh"
    }

    /// 是否為非 `mh`／`nh` 自成音節以外的次濁清調拼法（如學堂 `mh- / nh- / lh- / kn- / nk-` 與 `nk`，協會 `mh- / nh- / lh-`）：
    /// 開啟「聲調撳鈕」（`toneKeyEnabled == true`）後一律不再接受此類清調打法，改由聲調撳鈕「´」指定。
    public static func isNonStandaloneSonorantDevoiced(_ syllable: String, scheme: RomanizationScheme) -> Bool {
        let s = syllable.lowercased()
        if s == "mh" || s == "nh" { return false }
        switch scheme {
        case .wugniu:
            return s == "nk"
                || s.hasPrefix("mh")
                || s.hasPrefix("nh")
                || s.hasPrefix("lh")
                || s.hasPrefix("kn")
                || s.hasPrefix("nk")
        case .yahwe:
            return s.hasPrefix("mh")
                || s.hasPrefix("nh")
                || s.hasPrefix("lh")
        case .qianNairong:
            return false
        }
    }

    /// 是否為帶入聲韻尾的次濁清化輸入（陰入 7 調，如 `lheq`／`lheh`、`nheq`、`mhaq`）。
    public static func isCheckedSonorantDevoicedInput(
        _ syllable: String,
        scheme: RomanizationScheme,
        checkedToneCoda: CheckedToneCoda = .followScheme
    ) -> Bool {
        guard isNonStandaloneSonorantDevoiced(syllable, scheme: scheme) else { return false }
        let s = syllable.lowercased()
        guard s != "nk", s.count >= 3,
              let codaChar = checkedToneCoda.effective(for: scheme).codaLetter,
              s.last == codaChar,
              let prev = s.dropLast().last,
              "aeiouy".contains(prev) else {
            return false
        }
        return true
    }

    /// 判斷輸入音節是否本身即指定陰平 1 調（含自成音節 `mh`／`nh` 及舒聲次濁轉清 `mh- / nh- / lh- / kn- / nk-` 與 `nk`，排除入聲）。
    public static func isSonorantYinpingInput(
        _ syllable: String,
        scheme: RomanizationScheme,
        checkedToneCoda: CheckedToneCoda = .followScheme
    ) -> Bool {
        if isStandaloneSonorantYinping(syllable, scheme: scheme) {
            return true
        }
        guard isNonStandaloneSonorantDevoiced(syllable, scheme: scheme) else {
            return false
        }
        return !isCheckedSonorantDevoicedInput(syllable, scheme: scheme, checkedToneCoda: checkedToneCoda)
    }

    /// 由當前方案下已套用口音合流、簡打與入聲韻尾的普通音節集合 `schemeForms`，推導對應的次濁清調輸入形式。
    public static func sonorantDevoicedForms(
        for schemeForms: Set<String>,
        canonicalDbSyl: String,
        scheme: RomanizationScheme,
        includeNonStandalone: Bool
    ) -> Set<String> {
        guard scheme != .qianNairong else { return [] }
        var out = Set<String>()
        if canonicalDbSyl == "m" {
            out.insert("mh")
            return out
        }
        if canonicalDbSyl == "n" {
            out.insert("nh")
            return out
        }
        guard includeNonStandalone else { return out }
        if canonicalDbSyl == "ng" {
            if scheme == .wugniu {
                out.insert("nk")
            }
            return out
        }
        switch scheme {
        case .wugniu:
            if canonicalDbSyl.hasPrefix("m") {
                for f in schemeForms where f.hasPrefix("m") && !f.hasPrefix("mh") && f.count > 1 {
                    out.insert("mh" + f.dropFirst())
                }
            } else if canonicalDbSyl.hasPrefix("n"), !canonicalDbSyl.hasPrefix("ng") {
                for f in schemeForms where f.hasPrefix("n") && !f.hasPrefix("ng") && !f.hasPrefix("nh") && !f.hasPrefix("nk") && f.count > 1 {
                    out.insert("nh" + f.dropFirst())
                }
            } else if canonicalDbSyl.hasPrefix("l") {
                for f in schemeForms where f.hasPrefix("l") && !f.hasPrefix("lh") && f.count > 1 {
                    out.insert("lh" + f.dropFirst())
                }
            } else if canonicalDbSyl.hasPrefix("gn") {
                for f in schemeForms where f.hasPrefix("gn") && f.count > 2 {
                    out.insert("kn" + f.dropFirst(2))
                }
            } else if canonicalDbSyl.hasPrefix("ng") {
                for f in schemeForms where f.hasPrefix("ng") && f.count > 2 {
                    out.insert("nk" + f.dropFirst(2))
                }
            }
        case .yahwe:
            // 吳語協會式：mh-、nh-（洪音 n- 與細音 ny- 轉清皆寫 nh-）、lh-；ng- 轉清未規定，不派生
            if canonicalDbSyl.hasPrefix("m") {
                for f in schemeForms where f.hasPrefix("m") && !f.hasPrefix("mh") && f.count > 1 {
                    out.insert("mh" + f.dropFirst())
                }
            } else if canonicalDbSyl.hasPrefix("n"), !canonicalDbSyl.hasPrefix("ng") {
                for f in schemeForms where f.hasPrefix("n") && !f.hasPrefix("ng") && !f.hasPrefix("ny") && !f.hasPrefix("nh") && f.count > 1 {
                    out.insert("nh" + f.dropFirst())
                }
            } else if canonicalDbSyl.hasPrefix("l") {
                for f in schemeForms where f.hasPrefix("l") && !f.hasPrefix("lh") && f.count > 1 {
                    out.insert("lh" + f.dropFirst())
                }
            } else if canonicalDbSyl.hasPrefix("gn") {
                for f in schemeForms where f.hasPrefix("nyi") {
                    let rest = String(f.dropFirst(3))
                    out.insert("nhi" + rest)
                    if rest.isEmpty || rest == "e" {
                        out.insert("nhii" + rest)
                    }
                }
            }
        case .qianNairong:
            break
        }
        return out
    }

    /// 是否為尖音音節：
    /// - 學堂／協會：`tsi-`、`tshi-`、`si-`、`zi-`（`zi-` 為 `zhi-` 的尖音寫法）
    /// - 錢拼：`zi-`、`ci-`、`si-`、`zyu-`、`cyu-`、`syu-`
    public static func isSharpSyllable(_ syllable: String, scheme: RomanizationScheme = .wugniu) -> Bool {
        let s = syllable.lowercased()
        switch scheme {
        case .wugniu, .yahwe:
            // tzi- 為擦音簡打下的 tsi-
            return s.hasPrefix("tsi") || s.hasPrefix("tshi") || s.hasPrefix("si") || s.hasPrefix("tzi") || s.hasPrefix("zi")
        case .qianNairong:
            return s.hasPrefix("zi") || s.hasPrefix("ci") || s.hasPrefix("si")
                || s.hasPrefix("zyu") || s.hasPrefix("cyu") || s.hasPrefix("syu")
                || s.hasPrefix("shi") || s.hasPrefix("shyu")
        }
    }

    /// 是否為在當前「分尖團」、「衣煙弗分」或「聲調撳鈕」設定下被禁止輸入的音節：
    /// - 未開啟「分尖團」時，禁止清尖音（`tsi-`、`tshi-`、`si-`；錢拼 `zi-`、`ci-`、`si-`、`zyu-`、`cyu-`、`syu-`）
    /// - 開啟「衣煙弗分」（`accent.mergesIeI == true`）時，`-ie` 已併入 `-i`，禁止任何 `-ie`（及 `ye`）音節輸入
    /// - 開啟「聲調撳鈕」（`toneKeyEnabled == true`）時，禁止除自成音節 `mh`／`nh` 以外的所有次濁清調打法（如 `mhiau`、`knie`、`nhie`、`lha`）
    public static func isDisallowedSyllable(
        _ syllable: String,
        distinguishesTsiedoe: Bool,
        accent: AccentOptions = .newStyle,
        affricateShorthand: Bool = false,
        scheme: RomanizationScheme = .wugniu,
        toneKeyEnabled: Bool = false
    ) -> Bool {
        if toneKeyEnabled, isNonStandaloneSonorantDevoiced(syllable, scheme: scheme) {
            return true
        }
        if !distinguishesTsiedoe, isSharpSyllable(syllable, scheme: scheme) {
            // 擦音簡打（學堂／協會）：不分尖團時仍接受 zi- 作為 zhi- 的等價輸入
            let shorthandZi = affricateShorthand && scheme != .qianNairong && syllable.lowercased().hasPrefix("zi")
            if !shorthandZi { return true }
        }
        if accent.mergesIeI {
            let s = syllable.lowercased()
            switch scheme {
            case .wugniu, .yahwe:
                if s.hasSuffix("ie") || s == "ye" {
                    return true
                }
            case .qianNairong:
                break
            }
        }
        return false
    }

    /// 將尖音音節轉為對應團音音節（si→shi、zi→zhi、tsi→ci、tshi→chi）。
    public static func toRoundedSyllable(_ syllable: String) -> String {
        for (jian, tuan) in tsiedoeRules where syllable.hasPrefix(jian) {
            return tuan + syllable.dropFirst(jian.count)
        }
        return syllable
    }

    /// 將指定方案下的音節入聲韻尾（學堂 `-q`、協會 `-h`、錢拼 `-k`）替換為用戶自選的入聲韻尾。
    public static func applyCheckedToneCoda(
        _ syllable: String,
        coda: CheckedToneCoda,
        scheme: RomanizationScheme
    ) -> String {
        let target = coda.effective(for: scheme)
        let native = scheme.defaultCheckedToneCoda
        guard target != native,
              let nativeChar = native.codaLetter,
              let targetChar = target.codaLetter,
              syllable.count >= 2,
              syllable.last == nativeChar,
              let prev = syllable.dropLast().last,
              "aeiouy".contains(prev) else {
            return syllable
        }
        return String(syllable.dropLast()) + String(targetChar)
    }

    /// 將讀音字串依當前「分尖團」、「口音」、「拼音方案」、「入聲韻尾」與（可選）陰平位元遮罩正規化用於顯示。
    public static func displayReading(
        _ reading: String,
        distinguishesTsiedoe: Bool,
        accent: AccentOptions = .newStyle,
        scheme: RomanizationScheme = .wugniu,
        checkedToneCoda: CheckedToneCoda = .followScheme,
        text: String? = nil,
        yinpingMask: Int = 0
    ) -> String {
        let syls = reading.split(separator: " ").map(String.init)
        let chars: [Character]? = {
            guard let text else { return nil }
            let arr = Array(text)
            return arr.count == syls.count ? arr : nil
        }()
        return syls.enumerated().map { idx, raw in
            var s = raw
            let ch = chars?[idx]
            // 1. 口音合併（與「設定 -> 口音」及 kasan.noadiah.com 嚴格一致）
            if accent.mergesIeI, ch != "廿" {
                if s == "yie" {
                    s = "yi"
                } else if s.hasSuffix("ie"), s != "ie" {
                    s = String(s.dropLast(2)) + "i"
                }
            }
            if accent.mergesAehAh, s.hasSuffix("aeq") {
                s = String(s.dropLast(3)) + "aq"
            }
            if accent.mergesAeE, s.hasSuffix("ae") {
                s = String(s.dropLast(2)) + "e"
                if accent.mergesIeI, s.hasSuffix("ie"), s != "ie" {
                    s = String(s.dropLast(2)) + "i"
                }
            }
            if accent.mergesYuY, sibilantYuSyllables.contains(s) {
                s = String(s.dropLast())
            }
            // 2. 分尖團設定
            if !distinguishesTsiedoe {
                s = toRoundedSyllable(s)
            }
            // 3. 拼音方案與自選入聲韻尾轉換
            let converted: String = switch scheme {
            case .wugniu: s
            case .yahwe: toYahwe(s)
            case .qianNairong: toQian(s)
            }
            let withCoda = applyCheckedToneCoda(converted, coda: checkedToneCoda, scheme: scheme)
            if yinpingMask != 0, idx < 15, ((yinpingMask >> idx) & 1) != 0 {
                return applyAcuteAccent(withCoda, scheme: scheme)
            }
            return withCoda
        }
        .joined(separator: " ")
    }

    /// IME 索引形式：小寫、去陰平重音／尾標 1、陰化聲母還原、舊寫法 zhi-→zi-、零聲母用簡寫（ghi→yi、ghu→wu）、韻母正規化（iaen→ian，保留老派 -ae 與噝音 -yu）。
    public static func indexSyllable(_ syllable: String) -> String {
        var raw = syllable.lowercased()
        if raw.count >= 2, raw.hasSuffix("1") {
            raw.removeLast()
        }
        var s = String(raw.map { deaccentMap[$0] ?? $0 })
        for (forced, normal) in forcedInitials where s.hasPrefix(forced) {
            s = normal + s.dropFirst(forced.count)
            break
        }
        if s.hasPrefix("zhi") {
            s = "zi" + s.dropFirst(3)
        }
        s = simplifyGlides(s)
        return normalizeFinalIME(s)
    }

    /// 將音節標上陰平重音符號（與上游規則一致：若韻母以介音 `i`／`u` 開頭且後接其他元音，重音標在主要元音上，如 `thaon` → `tháon`、`ciau` → `ciáu`、`kuoe` → `kuóe`）。
    public static func applyAcuteAccent(_ syllable: String, scheme: RomanizationScheme = .wugniu) -> String {
        guard !syllable.isEmpty else { return syllable }
        let (initStr, rest) = splitInitialFinal(syllable, scheme: scheme)
        let restChars = Array(rest)
        if !restChars.isEmpty {
            let isLeadingGlide: Bool = if restChars.count >= 2, accentMap[restChars[1]] != nil {
                restChars[0] == "i" || restChars[0] == "u" || (scheme == .qianNairong && restChars[0] == "y" && restChars[1] == "u")
            } else {
                false
            }
            let start = isLeadingGlide ? 1 : 0
            for i in start..<restChars.count {
                if let accented = accentMap[restChars[i]] {
                    var updated = restChars
                    updated[i] = accented
                    return initStr + String(updated)
                }
            }
            for i in 0..<restChars.count {
                if let accented = accentMap[restChars[i]] {
                    var updated = restChars
                    updated[i] = accented
                    return initStr + String(updated)
                }
            }
        }
        var allChars = Array(syllable)
        for i in 0..<allChars.count {
            if let accented = sonorantAccentMap[allChars[i]] {
                allChars[i] = accented
                return String(allChars)
            }
        }
        return syllable + "´"
    }

    /// 將含後置「´」聲調鍵標記的原始輸入轉換為重音就位的拼寫（如 `"thaon´"` → `"tháon"`、`"lau´sy´"` → `"láusý"`），供組字直接回車上屏使用。
    public static func formatRawInputWithTone(_ raw: String, scheme: RomanizationScheme = .wugniu) -> String {
        guard raw.contains("´") else { return raw }
        var out = ""
        var current = ""
        for ch in raw {
            if ch == "´" {
                if !current.isEmpty {
                    out += applyAcuteAccent(current, scheme: scheme)
                    current.removeAll(keepingCapacity: true)
                } else {
                    out.append(ch)
                }
            } else if ch == "'" {
                out += current
                current.removeAll(keepingCapacity: true)
                out.append(ch)
            } else {
                current.append(ch)
            }
        }
        out += current
        return out
    }

    /// 解析詞庫搜尋欄中的拼音查詢（支援空白分詞、`'`、後置 `´`／`ˊ` 以及直接帶重音符號的元音／鼻音如 `tháon`、`láu sý`、`ciáu`）。
    /// 若輸入含漢字或其他非拼音字符則回傳 `nil`。
    public static func parseRomanizationSearchQuery(_ query: String) -> (normalizedRaw: String, acuteLetterIndices: Set<Int>)? {
        let lower = query.precomposedStringWithCanonicalMapping.lowercased()
        guard !lower.isEmpty else { return nil }
        var normalized = ""
        var letterCount = 0
        var acuteIndices = Set<Int>()
        for scalar in lower.unicodeScalars {
            if scalar.value >= 0x61 && scalar.value <= 0x7A {
                normalized.unicodeScalars.append(scalar)
                letterCount += 1
            } else if scalar == " " || scalar == "'" {
                if !normalized.isEmpty, !normalized.hasSuffix("'"), !normalized.hasSuffix("´") {
                    normalized.append("'")
                }
            } else if scalar == "\u{00B4}" || scalar == "\u{02CA}" {
                if !normalized.isEmpty, !normalized.hasSuffix("'"), !normalized.hasSuffix("´") {
                    normalized.append("´")
                } else if normalized.hasSuffix("'") {
                    normalized.removeLast()
                    if !normalized.isEmpty, !normalized.hasSuffix("´") {
                        normalized.append("´")
                    }
                } else {
                    return nil
                }
            } else if scalar == "\u{0301}" {
                guard letterCount > 0 else { return nil }
                acuteIndices.insert(letterCount - 1)
            } else {
                let ch = Character(scalar)
                guard let plain = deaccentMap[ch] else { return nil }
                normalized.append(plain)
                acuteIndices.insert(letterCount)
                letterCount += 1
            }
        }
        guard letterCount > 0 else { return nil }
        return (normalized, acuteIndices)
    }

    static func simplifyGlides(_ s: String) -> String {
        if s == "ghie" { return "yie" }
        if s.hasPrefix("ghi") {
            let suf = s.dropFirst(3)
            return suf.isEmpty || suf.hasPrefix("n") || suf.hasPrefix("q") ? "yi" + suf : "y" + suf
        }
        if s.hasPrefix("ghu") {
            let suf = s.dropFirst(3)
            return suf.isEmpty ? "wu" : "w" + suf
        }
        return s
    }

    static func normalizeFinalIME(_ s: String) -> String {
        for initStr in initialsLongestFirst where s.hasPrefix(initStr) {
            var rest = String(s.dropFirst(initStr.count))
            if rest.hasSuffix("iaen") {
                rest = String(rest.dropLast(4)) + "ian"
            }
            return initStr + rest
        }
        return s
    }

    /// 吳語協會式音節 → 吳語學堂式音節（r→er、nyi/ny→gni、ui(n/h)→u(n/q)、-h→-q、-ae→-e）。
    public static func fromYahwe(_ syllable: String) -> String {
        var s = syllable
        if s == "r" { return "er" }
        if s.hasPrefix("nyi") {
            s = "gni" + s.dropFirst(3)
        } else if s.hasPrefix("ny"), s.count > 2, let third = s.dropFirst(2).first, "aeou".contains(third) {
            s = "gni" + s.dropFirst(2)
        }
        for coda in ["n", "h", "q"] {
            if s.hasSuffix("iui" + coda) {
                s = String(s.dropLast(3 + coda.count)) + "iu" + coda
                break
            } else if s.hasSuffix("yui" + coda) {
                s = String(s.dropLast(3 + coda.count)) + "yu" + coda
                break
            }
        }
        if s.count >= 2, s.hasSuffix("h"), let prev = s.dropLast().last, "aeiouy".contains(prev) {
            s = String(s.dropLast()) + "q"
        }
        return normalizeFinalIME(s)
    }

    /// 吳語學堂式音節 → 吳語協會式音節（er→r、gni→nyi/ny、u(n/q)→ui(n/h)、-q→-h）。
    public static func toYahwe(_ syllable: String) -> String {
        var s = syllable
        if s == "er" { return "r" }
        if s.hasPrefix("gni") {
            let rest = String(s.dropFirst(3))
            if rest.isEmpty || rest.hasPrefix("n") || rest.hasPrefix("q") || rest == "e" {
                s = "nyi" + rest
            } else {
                s = "ny" + rest
            }
        }
        for coda in ["n", "q"] {
            if s.hasSuffix("iu" + coda) {
                s = String(s.dropLast(2 + coda.count)) + "iui" + coda
                break
            } else if s.hasSuffix("yu" + coda) {
                s = String(s.dropLast(2 + coda.count)) + "yui" + coda
                break
            }
        }
        if s.hasSuffix("q") {
            s = String(s.dropLast()) + "h"
        }
        return s
    }

    /// 吳語學堂式音節 → 錢乃榮方案（錢拼 `shanghe_xhipin.schema.yaml`）音節。
    ///
    /// 基於 `shanghe_xhipin.schema.yaml` 的 `algebra` / `comment_format`，並按錢拼規範處理零聲母與介音縮寫：
    /// - 聲母：`gn→n`、`gh→hh`、`b/d/g/j→bh/dh/gh/jh`、`ch→q`、`c→j`、`sh→x`、`zh→xh`、`z→sh`、`tsh→c`、`ts→z`、`p/t/k→b/d/g`、`ph/th/kh→p/t/k`、`v→fh`、`y/w→yh/wh`
    /// - 韻母：`au→ao`、`eu→ou`、`ieu→iu`、`aon→ang`、`on→ong`、`iu→yu`、`ioe→uoe/yuoe`
    /// - 入聲：`-q → -k`（且 `-uk → -uik`）
    public static func toQian(_ syllable: String) -> String {
        var s = String(syllable.lowercased().map { deaccentMap[$0] ?? $0 })
        for (forced, normal) in forcedInitials where s.hasPrefix(forced) {
            s = normal + s.dropFirst(forced.count)
            break
        }
        s = simplifyGlides(s)
        s = normalizeFinalIME(s)
        // 詞庫少量舊式 wue-/wuen- 為濁音的 ue-/uen-，錢拼寫 whe-/when-。
        if s.hasPrefix("wue") { s = "we" + s.dropFirst(3) }
        if sibilantYuSyllables.contains(s) {
            s = String(s.dropLast())
        }
        if s.hasSuffix("aeq") {
            s = String(s.dropLast(3)) + "aq"
        }
        if s == "yie" {
            s = "yi"
        } else if s.hasSuffix("ie"), s != "gnie", s != "ie" {
            s = String(s.dropLast(2)) + "i"
        }
        // 1. xform/^(g|k)n/n/
        if s.hasPrefix("gn") || s.hasPrefix("kn") {
            s = "n" + s.dropFirst(2)
        }
        // 2. xform/^gh/hh/
        if s.hasPrefix("gh") {
            s = "hh" + s.dropFirst(2)
        }
        // 3. xform/^(c|j|[csz]h)i(?=u)/$1/
        for pre in ["ch", "sh", "zh", "c", "j"] where s.hasPrefix(pre + "iu") {
            s = pre + s.dropFirst(pre.count + 1)
            break
        }
        // 4. xform/^([bdgj])/$1h/
        if let first = s.first, "bdgj".contains(first) {
            s = String(first) + "h" + s.dropFirst(1)
        }
        // 5. xform/q/k/
        s = s.replacingOccurrences(of: "q", with: "k")
        // 6. 塞擦音與擦音改寫（順序嚴格依 shanghe_xhipin）
        s = s.replacingOccurrences(of: "ch", with: "q")
        s = s.replacingOccurrences(of: "c", with: "j")
        if s.hasPrefix("sh") {
            s = "x" + s.dropFirst(2)
        }
        s = s.replacingOccurrences(of: "zh", with: "xh")
        s = s.replacingOccurrences(of: "z", with: "sh")
        s = s.replacingOccurrences(of: "tsh", with: "c")
        s = s.replacingOccurrences(of: "ts", with: "z")
        // 7. 清塞音送氣與不送氣：p/t/k → b/d/g，ph/th/kh → p/t/k
        if s.hasPrefix("ph") || s.hasPrefix("th") || s.hasPrefix("kh") {
            s = String(s.prefix(1)) + s.dropFirst(2)
        } else if s.hasPrefix("p") {
            s = "b" + s.dropFirst(1)
        } else if s.hasPrefix("t") {
            s = "d" + s.dropFirst(1)
        } else if s.hasPrefix("k") {
            s = "g" + s.dropFirst(1)
        }
        // 8. xform/v/fh/
        s = s.replacingOccurrences(of: "v", with: "fh")
        // 9. 零聲母 y/w/i/u
        if s.hasPrefix("y") || s.hasPrefix("w") {
            s = String(s.prefix(1)) + "h" + s.dropFirst(1)
        } else if s.hasPrefix("i"), let sec = s.dropFirst().first, "aeou".contains(sec) {
            s = "y" + s.dropFirst(1)
        } else if s.hasPrefix("u"), let sec = s.dropFirst().first, "aeo".contains(sec) {
            s = "w" + s.dropFirst(1)
        } else if s == "i" || s.hasPrefix("in") || s.hasPrefix("ik") {
            s = "yi" + s.dropFirst(1)
        } else if s == "u" {
            s = "wu"
        }
        // 10. 韻母轉換
        s = s.replacingOccurrences(of: "iu", with: "yu")
        if s.hasPrefix("yhoe") {
            s = "yhuoe" + s.dropFirst(4)
        } else if s.hasPrefix("yoe") {
            s = "yuoe" + s.dropFirst(3)
        }
        for pre in ["jh", "j", "q", "xh", "x"] where s.hasPrefix(pre + "ioe") {
            s = pre + "uoe" + s.dropFirst(pre.count + 3)
            break
        }
        for pre in ["nh", "n"] where s.hasPrefix(pre + "ioe") {
            s = pre + "yuoe" + s.dropFirst(pre.count + 3)
            break
        }
        s = s.replacingOccurrences(of: "au", with: "ao")
        s = s.replacingOccurrences(of: "eu", with: "ou")
        s = s.replacingOccurrences(of: "iou", with: "iu")
        s = s.replacingOccurrences(of: "aon", with: "ang")
        s = s.replacingOccurrences(of: "on", with: "ong")
        s = s.replacingOccurrences(of: "uk", with: "uik")
        // uen 跟聲母相拼寫 un；零聲母 wen / when 保持完整。
        let initial = qianInitialsLongestFirst.first(where: { s.hasPrefix($0) }) ?? ""
        if !initial.isEmpty, !["y", "yh", "w", "wh"].contains(initial),
           String(s.dropFirst(initial.count)) == "uen" {
            s = initial + "un"
        }
        return s
    }

    /// 錢乃榮方案（`shanghe_xhipin.schema.yaml`）的 `derive` 派生與容錯拼法。
    public static func qianVariants(
        for qianSyllable: String,
        ouAu: Bool = false,
        shZ: Bool = false,
        vFh: Bool = true,
        nasalMedialShorthand: Bool = true
    ) -> Set<String> {
        var out: Set<String> = [qianSyllable]
        // derive/^fh/v/（由 fh 搭 v 容錯開關控制，預設開啟）
        if vFh {
            for f in Array(out) where f.hasPrefix("fh") {
                out.insert("v" + f.dropFirst(2))
            }
        }
        // iou / uen 與聲母結合時按錢拼縮寫；零聲母 you / wen 及 yhou / when 不縮寫。
        let initial = qianInitialsLongestFirst.first(where: { qianSyllable.hasPrefix($0) }) ?? ""
        if !initial.isEmpty, !["y", "yh", "w", "wh"].contains(initial) {
            let final = String(qianSyllable.dropFirst(initial.count))
            if final == "iou" { out.insert(initial + "iu") }
            if final == "uen" { out.insert(initial + "un") }
            // yu / yun / yuik 與 n、l 以外的聲母結合時，可省寫 y。
            if !["n", "nh", "l", "lh"].contains(initial),
               ["yu", "yun", "yuik", "yuk"].contains(final) {
                out.insert(initial + final.dropFirst())
            }
        }
        // derive/uik/uk/
        for f in Array(out) where f.contains("uik") {
            out.insert(f.replacingOccurrences(of: "uik", with: "uk"))
        }
        // 余圓不分: derive/^(yh?|jh?|q|xh?)uoe$/$1u/, derive/^(nh?)yuoe$/$1yu/
        // 鼻介音簡打（預設開啟）：錢拼 nyuoe / nhyuoe 亦允許省略介音 -u- 直接打 nyoe / nhyoe（如「元」）
        for f in Array(out) {
            for pre in ["yh", "y", "jh", "j", "q", "xh", "x"] where f == pre + "uoe" {
                out.insert(pre + "u")
            }
            for pre in ["nh", "n"] where f == pre + "yuoe" {
                out.insert(pre + "yu")
                if nasalMedialShorthand {
                    out.insert(pre + "yoe")
                }
            }
        }
        // 容錯: ao=>oa, oe=>eo, ong=>on
        for f in Array(out) {
            if f.contains("ao") { out.insert(f.replacingOccurrences(of: "ao", with: "oa")) }
            if f.contains("oe") { out.insert(f.replacingOccurrences(of: "oe", with: "eo")) }
            if f.hasSuffix("ong") { out.insert(String(f.dropLast(3)) + "on") }
        }
        // 錢拼 ou 搭 au 容錯：錢拼 -ou 可用 -au 輸入，且 -ao / -iao（學堂 -au / -iau）也可用 -au / -iau 輸入
        if ouAu {
            for f in Array(out) {
                if f.hasSuffix("ou") {
                    out.insert(String(f.dropLast(2)) + "au")
                }
                if f.contains("ao") {
                    out.insert(f.replacingOccurrences(of: "ao", with: "au"))
                }
            }
        }
        // 錢拼 sh 搭 z 容錯：濁擦音 sh- 可用 z- 輸入
        if shZ {
            for f in Array(out) where f.hasPrefix("sh") {
                out.insert("z" + f.dropFirst(2))
            }
        }
        return out
    }

    /// 粗粒度口音折疊鍵（與 Tools/lexicon/wugniu_core.py 的 `fuzzy_syllable` 等價，對應 SQLite `fuzzy_key`）。
    public static func fuzzySyllable(_ syllable: String) -> String {
        var s = fromYahwe(indexSyllable(syllable))
        for (a, b) in [("tshi", "chi"), ("tsi", "ci"), ("si", "shi"), ("zi", "ji")] where s.hasPrefix(a) {
            s = b + s.dropFirst(a.count)
            break
        }
        if s.hasSuffix("ae") { s = String(s.dropLast(2)) + "e" }
        if sibilantYuSyllables.contains(s) { s = String(s.dropLast()) }
        for pre in ["tsh", "ts", "ch", "sh", "c", "j", "s", "z", "l"] where s == pre + "ieu" {
            s = pre + "eu"
            break
        }
        if ["yie", "ye", "yi"].contains(s) { return "yi" }
        if ["ie", "i"].contains(s) { return "i" }
        if s.hasSuffix("ie") { s = String(s.dropLast(2)) + "i" }
        if s.hasSuffix("aeq") { s = String(s.dropLast(3)) + "aq" }
        if s.hasSuffix("eq") { s = String(s.dropLast(2)) + "aq" }
        if s.hasSuffix("ioq") { s = String(s.dropLast(3)) + "iuq" }
        if s == "yoq" { s = "yuq" }
        if s.hasSuffix("aon") { s = String(s.dropLast(3)) + "an" }
        return s
    }

    /// 根據當前「拼音方案（學堂 `-q` ／協會 `-h` ／錢拼 `-k`）」、「分尖團」與「口音」設定，
    /// 推導詞庫音節 `entrySyllable` 在該方案下可接受的所有輸入音節。
    ///
    /// - 學堂（`.wugniu`）：嚴格使用 `-q` 入聲、`gn-`、`er`（不接受 `-h` 或 `-k`）。
    /// - 協會（`.yahwe`）：嚴格使用 `-h` 入聲、`nyi-/ny-`、`r`（不接受 `-q` 或 `-k`）。
    /// - 錢拼（`.qianNairong`）：嚴格使用 `-k` 入聲與錢拼聲韻母（不接受 `-q` 或 `-h`）。
    /// 判定 `gni-` / `nyi-` 之後的韻母部分 `rest` 中的 `i` 是否屬於可省略的鼻介音（而非主元音韻腹）。
    /// `gni/nyi`（空）、`gnin/nyin`（`n`）、`gniq/nyih`（`q/h/k`）及單韻母 `gnie/nyie`（`e`）的 `i` 不可省。
    static func canDropPalatalMedialI(rest: String) -> Bool {
        guard let first = rest.first else { return false }
        if first == "a" || first == "o" || first == "u" { return true }
        return rest == "eu"
    }

    /// 學堂音節轉協會式「保留完整 `-i-` 介音」寫法（如 `gnian → nyian`、`gnioe → nyioe`、`gniu → nyiu`）。
    static func toFullYahwe(_ syllable: String) -> String {
        var s = syllable
        if s == "er" { return "r" }
        if s.hasPrefix("gni") {
            s = "nyi" + s.dropFirst(3)
        }
        for coda in ["n", "q"] {
            if s.hasSuffix("iu" + coda) {
                s = String(s.dropLast(2 + coda.count)) + "iui" + coda
                break
            } else if s.hasSuffix("yu" + coda) {
                s = String(s.dropLast(2 + coda.count)) + "yui" + coda
                break
            }
        }
        if s.hasSuffix("q") {
            s = String(s.dropLast()) + "h"
        }
        return s
    }

    public static func acceptableInputs(
        for entrySyllable: String,
        distinguishesTsiedoe: Bool,
        accent: AccentOptions,
        scheme: RomanizationScheme = .wugniu,
        checkedToneCoda: CheckedToneCoda = .followScheme,
        nasalMedialShorthand: Bool = true,
        palatalNasalShorthand: Bool = false,
        allowsSonorantDevoiced: Bool = false
    ) -> Set<String> {
        let rawBase = fromYahwe(indexSyllable(entrySyllable))
        let baseSyl = distinguishesTsiedoe ? rawBase : toRoundedSyllable(rawBase)
        var forms: Set<String> = [baseSyl]
        if baseSyl == "yie" { forms.insert("ye") }
        // 學堂／協會式有歷史 y/ia 容錯；錢拼的 y 與 yh 分別代表清／濁，不能跨越這條界線。
        if scheme != .qianNairong {
            if baseSyl.hasPrefix("ia") { forms.insert("y" + baseSyl.dropFirst(1)) }
            if baseSyl.hasPrefix("ya") { forms.insert("i" + baseSyl.dropFirst(1)) }
            if baseSyl == "ie" { forms.insert("ye"); forms.insert("yie"); forms.insert("ya") }
        }

        // 0. 中派：來蘭弗分（老派 -ae 也可用 -e 輸入；-e 詞條不反向接受 -ae）
        if accent.mergesAeE {
            for f in Array(forms) where f.hasSuffix("ae") {
                forms.insert(String(f.dropLast(2)) + "e")
            }
        }

        // 0b. 中派：司書弗分（老派噝音 -yu 也可用 -y 輸入；-y 詞條不反向接受 -yu）
        if accent.mergesYuY {
            for f in Array(forms) where sibilantYuSyllables.contains(f) {
                forms.insert(String(f.dropLast()))
            }
        }

        // 1. 中派：衣煙弗分 (開啟時 -ie 已併入 -i，不再接受 -ie / ye 輸入)
        if accent.mergesIeI {
            forms = Set(forms.map { f in
                if f == "yie" || f == "ye" {
                    return "yi"
                } else if f == "ie" {
                    return "i"
                } else if f.hasSuffix("ie") {
                    return String(f.dropLast(2)) + "i"
                }
                return f
            })
        }

        // 2. 中派：八百弗分 (derive/aeq$/aq/)
        if accent.mergesAehAh {
            for f in Array(forms) where f.hasSuffix("aeq") {
                forms.insert(String(f.dropLast(3)) + "aq")
            }
        }

        // 3. 新派：打黨弗分 (derive/aon$/an/ & derive/an$/aon/)
        if accent.mergesAonAn {
            for f in Array(forms) {
                if f.hasSuffix("aon") {
                    forms.insert(String(f.dropLast(3)) + "an")
                } else if f.hasSuffix("an") {
                    forms.insert(String(f.dropLast(2)) + "aon")
                }
            }
        }

        let preAhEhForms = forms

        // 5. 新派：-ah -eh 弗分 (derive/ah$/eh/ & derive/eh$/ah/)
        if accent.mergesAhEh {
            for f in Array(forms) {
                if f.hasSuffix("aq") {
                    forms.insert(String(f.dropLast(2)) + "eq")
                } else if f.hasSuffix("eq") {
                    forms.insert(String(f.dropLast(2)) + "aq")
                }
            }
        }

        // 5b. 連讀搭方言擴展：國骨弗分 (-ueq 搭 -oq 混淆合併，如 kueq ⇄ koq、khueq ⇄ khoq、hueq ⇄ hoq、ueq ⇄ oq)
        if accent.mergesUeqOq {
            for f in preAhEhForms {
                if f.hasSuffix("ueq") {
                    forms.insert(String(f.dropLast(3)) + "oq")
                    if scheme != .qianNairong, f == "wueq" || f == "ueq" {
                        forms.insert("oq")
                        forms.insert("woq")
                        forms.insert("ghoq")
                    }
                } else if f.hasSuffix("oq"), !f.hasSuffix("ioq"), f != "yoq" {
                    forms.insert(String(f.dropLast(2)) + "ueq")
                    if scheme != .qianNairong, f == "ghoq" || f == "woq" || f == "oq" {
                        forms.insert("ueq")
                        forms.insert("wueq")
                    }
                }
            }
        }

        // 約一弗分：詞庫 -iaq 增加 -iq 輸入，不反向擴大 -iq 詞條。
        if accent.mergesIaqIq {
            for f in Array(forms) where f.hasSuffix("iaq") {
                forms.insert(String(f.dropLast(3)) + "iq")
            }
        }

        // 6. 新派：月肉弗分 (-iuq -ioq 合併)
        if accent.mergesIuhIoh {
            for f in Array(forms) {
                if f.hasSuffix("ioq") {
                    forms.insert(String(f.dropLast(3)) + "iuq")
                } else if f.hasSuffix("iuq") {
                    forms.insert(String(f.dropLast(3)) + "ioq")
                } else if f == "yoq" {
                    forms.insert("yuq")
                } else if f == "yuq" {
                    forms.insert("yoq")
                }
                if f == "gnioq" || f == "gniuq" {
                    forms.insert("yuq")
                    forms.insert("yoq")
                }
            }
        }

        // 7. 新派：zhi- ji- 弗分 (derive/^zhi/ji/；分尖團時為 zi-)
        if accent.mergesZhiJi {
            let voiced = distinguishesTsiedoe ? "zi" : "zhi"
            for f in Array(forms) {
                if f.hasPrefix("zhi") {
                    forms.insert("ji" + f.dropFirst(3))
                } else if f.hasPrefix("zi") {
                    forms.insert("ji" + f.dropFirst(2))
                } else if f.hasPrefix("ji") {
                    forms.insert(voiced + f.dropFirst(2))
                }
            }
        }

        // 8. 新派：弗分宛安 (-uoe -oe 合併：uoe⇄oe、kuoe⇄koe、khuoe⇄khoe、huoe⇄hoe、woe⇄ghoe)
        if accent.mergesUoeOe {
            for f in Array(forms) {
                if f.hasSuffix("uoe") {
                    forms.insert(String(f.dropLast(3)) + "oe")
                } else if f == "woe" {
                    forms.insert("ghoe")
                    if scheme != .qianNairong { forms.insert("oe") }
                } else if f == "oe" {
                    forms.insert("uoe")
                } else if f == "ghoe" {
                    forms.insert("woe")
                } else if f == "koe" || f == "khoe" || f == "hoe" || f == "goe" {
                    forms.insert(String(f.dropLast(2)) + "uoe")
                }
            }
        }

        // 蘇州口音：僅限 tsh/ts/s/z + oe（並由引擎層嚴格限定於 suzhouOeECharacters 分歧字集），可額外用 e 輸入；原拼法與反向詞條不變。
        if accent.suzhouOeE {
            for initial in ["tsh", "ts", "s", "z"] where forms.contains(initial + "oe") {
                forms.insert(initial + "e")
            }
        }

        // 脣音容錯：詞庫 vu／wu 互通，vi 額外接受 we；wi 不是合法音節，其他 v-／w- 音節不變。
        if accent.labialVW {
            if forms.contains("vu") { forms.insert("wu") }
            if forms.contains("wu") { forms.insert("vu") }
            if forms.contains("vi") { forms.insert("we") }
        }

        // 9. 連讀弱化：zaon->laon、zhia／zia->ya
        if accent.mergesZaonLaon {
            for f in Array(forms) where f == "zaon" || f == "zan" {
                forms.insert(f == "zaon" ? "laon" : "lan")
            }
        }
        if accent.mergesZiaYa {
            for f in Array(forms) {
                if f.hasPrefix("zhia") {
                    forms.insert("y" + f.dropFirst(3))
                } else if f.hasPrefix("zia") {
                    forms.insert("y" + f.dropFirst(2))
                }
            }
        }

        // 未打開「分尖團」時，嚴格禁止清音尖音拼法（si-、tsi-、tshi-）
        if !distinguishesTsiedoe {
            forms = Set(forms.map(toRoundedSyllable).filter { !isSharpSyllable($0, scheme: .wugniu) })
        }

        forms = forms.filter { !isDisallowedSyllable($0, distinguishesTsiedoe: distinguishesTsiedoe, accent: accent, scheme: .wugniu) }

        // 9. 按當前選擇的拼音方案（學堂 -q ／ 協會 -h ／ 錢拼 -k）與自選入聲韻尾輸出該方案的拼法
        // 「鼻介音簡打」與「鼻音省略」互斥（錢拼無鼻音省略）：開啟鼻音省略時不套用鼻介音簡打。
        let usePalatalNasal = scheme != .qianNairong && palatalNasalShorthand
        let useNasalMedial = nasalMedialShorthand && !usePalatalNasal
        let schemeForms: Set<String>
        switch scheme {
        case .wugniu:
            var wugniuForms = forms
            if useNasalMedial {
                for f in forms where f.hasPrefix("gni") {
                    let rest = String(f.dropFirst(3))
                    if canDropPalatalMedialI(rest: rest) {
                        wugniuForms.insert("gn" + rest)
                    }
                }
            }
            if usePalatalNasal {
                // 鼻音省略：gni- 允許簡打為 ni-（保留完整 -i-，不與 na/nan/no/nu 混淆）
                for f in forms where f.hasPrefix("gni") {
                    wugniuForms.insert("ni" + f.dropFirst(3))
                }
            }
            schemeForms = wugniuForms

        case .yahwe:
            var yahweForms = Set<String>()
            func addYahweUiAliases(_ y: String, into set: inout Set<String>) {
                set.insert(y)
                if y.hasSuffix("iuih") {
                    set.insert(String(y.dropLast(4)) + "iuh")
                } else if y.hasSuffix("iuin") {
                    set.insert(String(y.dropLast(4)) + "iun")
                } else if y.hasSuffix("yuih") {
                    set.insert(String(y.dropLast(4)) + "yuh")
                } else if y.hasSuffix("yuin") {
                    set.insert(String(y.dropLast(4)) + "yun")
                }
            }
            for f in forms {
                // 始終接受保留 -i- 的全拼寫法（如 nyian、nyioe、nyiu，及核元音 nyi、nyin、nyih）
                let fullY = toFullYahwe(f)
                addYahweUiAliases(fullY, into: &yahweForms)
                // 開啟「鼻介音簡打」（預設開啟）時，同時接受省略 -i- 的寫法（如 nyan、nyoe、nyu）
                if useNasalMedial || !f.hasPrefix("gni") {
                    let shortY = toYahwe(f)
                    addYahweUiAliases(shortY, into: &yahweForms)
                }
            }
            if usePalatalNasal {
                // 鼻音省略：nyi- 允許簡打為 ni-（如 nyi→ni、nyin→nin、nyian→nian、nyioe→nioe）
                for y in Array(yahweForms) where y.hasPrefix("nyi") {
                    yahweForms.insert("ni" + y.dropFirst(3))
                }
            }
            schemeForms = yahweForms.filter { !isDisallowedSyllable($0, distinguishesTsiedoe: distinguishesTsiedoe, accent: accent, scheme: .yahwe) }

        case .qianNairong:
            var qianForms = Set<String>()
            for f in forms {
                let q = toQian(f)
                qianForms.formUnion(
                    qianVariants(
                        for: q,
                        ouAu: accent.qianOuAu,
                        shZ: accent.qianShZ,
                        vFh: accent.qianVFh,
                        nasalMedialShorthand: useNasalMedial
                    )
                )
                if !accent.mergesIeI, f.hasSuffix("ie"), f != "gnie", f != "ie", f != "yie", q.hasSuffix("i") {
                    let ieForm = String(q.dropLast()) + "ie"
                    qianForms.formUnion(
                        qianVariants(
                            for: ieForm,
                            ouAu: accent.qianOuAu,
                            shZ: accent.qianShZ,
                            vFh: accent.qianVFh,
                            nasalMedialShorthand: useNasalMedial
                        )
                    )
                }
            }
            schemeForms = qianForms.filter { !isDisallowedSyllable($0, distinguishesTsiedoe: distinguishesTsiedoe, accent: accent, scheme: .qianNairong) }
        }

        let codaAdjusted: Set<String> = if checkedToneCoda.effective(for: scheme) == scheme.defaultCheckedToneCoda {
            schemeForms
        } else {
            Set(schemeForms.map { applyCheckedToneCoda($0, coda: checkedToneCoda, scheme: scheme) })
        }

        let devoiced = sonorantDevoicedForms(
            for: codaAdjusted,
            canonicalDbSyl: rawBase,
            scheme: scheme,
            includeNonStandalone: allowsSonorantDevoiced
        )
        return codaAdjusted.union(devoiced)
    }

    /// 擦音簡打（學堂／協會）：整套重新映射，原寫法不再接受——
    /// `tsh` → `ts`、`ts` → `tz`、團音 `zhi-` → `zi-`。
    /// 例如「早 tsau」打 `tzau`、「草 tshau」打 `tsau`、「尋 zhin」打 `zin`（`tshau`、`zhin` 不再出字）。
    /// 分尖團時詞庫讀音本來就是 `zi-`，不受影響。
    public static func applyAffricateShorthand(_ forms: Set<String>) -> Set<String> {
        Set(forms.map { f in
            if f.hasPrefix("tsh") { return "ts" + f.dropFirst(3) }
            if f.hasPrefix("ts") { return "tz" + f.dropFirst(2) }
            if f.hasPrefix("zhi") { return "zi" + f.dropFirst(3) }
            return f
        })
    }

    // MARK: - T9 九鍵編碼與打包

    /// 將單個英文字母映射為九鍵數字字符（`a-c → 2 ... w-z → 9`）。
    @inline(__always)
    public static func toT9Digit(_ ch: Character) -> Character? {
        guard let ascii = ch.asciiValue else { return nil }
        let lower = (ascii >= 65 && ascii <= 90) ? (ascii + 32) : ascii
        switch lower {
        case 97...99: return "2"   // a b c
        case 100...102: return "3" // d e f
        case 103...105: return "4" // g h i
        case 106...108: return "5" // j k l
        case 109...111: return "6" // m n o
        case 112...115: return "7" // p q r s
        case 116...118: return "8" // t u v
        case 119...122: return "9" // w x y z
        default: return nil
        }
    }

    /// 將拼音字串轉換為對應九鍵數字串（忽略空白與非字母符號）。
    public static func toT9Digits(_ s: String) -> String {
        var out = ""
        out.reserveCapacity(s.utf8.count)
        for ch in s {
            if let d = toT9Digit(ch) {
                out.append(d)
            }
        }
        return out
    }

    /// 返回九鍵數字鍵（`"2"..."9"`）對應的小寫字母陣列（按鍵面順序）。
    public static func t9Letters(for digit: Character) -> [String] {
        switch digit {
        case "2": ["a", "b", "c"]
        case "3": ["d", "e", "f"]
        case "4": ["g", "h", "i"]
        case "5": ["j", "k", "l"]
        case "6": ["m", "n", "o"]
        case "7": ["p", "q", "r", "s"]
        case "8": ["t", "u", "v"]
        case "9": ["w", "x", "y", "z"]
        default: []
        }
    }

    /// 將 `'2'...'9'` 組成的九鍵數字串無損編碼為正 64-bit 整數（與 `Tools/lexicon/build_navi_t9.py` 的 `pack_t9_int64` 嚴格位級對齊）：
    /// - 長度 `1...19`：`(length << (3 * length)) | oct_digits`（最高佔 61 bits，固定長度下保持字典序連續區間）；
    /// - 長度 `>= 20`：置 bit 61 並使用 61-bit FNV-1a 雜湊。
    public static func packT9Key(_ digits: String) -> Int64 {
        let utf8 = Array(digits.utf8)
        let n = utf8.count
        guard n > 0 else { return 0 }
        if n <= 19 {
            var val = Int64(n)
            for b in utf8 {
                guard b >= 50 && b <= 57 else { return 0 }
                val = (val << 3) | Int64(b - 50)
            }
            return val
        }
        var h: UInt64 = 14_695_981_039_346_656_037
        for b in utf8 {
            h ^= UInt64(b)
            h = (h &* 1_099_511_628_211) & 0x1FFF_FFFF_FFFF_FFFF
        }
        return Int64(bitPattern: (UInt64(1) << 61) | h)
    }

    /// 計算指定九鍵數字前綴在固定總長度 `totalLength`（`prefix.count < totalLength <= 19`）下的閉區間 `[lo, hi]`。
    public static func packT9PrefixRange(prefix: String, totalLength: Int) -> (lo: Int64, hi: Int64)? {
        let pLen = prefix.utf8.count
        guard pLen > 0, totalLength > pLen, totalLength <= 19 else { return nil }
        var base = Int64(totalLength)
        for b in prefix.utf8 {
            guard b >= 50 && b <= 57 else { return nil }
            base = (base << 3) | Int64(b - 50)
        }
        let shift = (totalLength - pLen) * 3
        let lo = base << shift
        let hi = lo | ((Int64(1) << shift) - 1)
        return (lo, hi)
    }
}

/// 預計算的靜態鍵盤幾何鄰鍵表（對應 `KeyboardLayout` 的 QWERTY 與 Dvorak 真實鍵位中心座標）。
/// 每個字母僅保留距離 `<= 1.25` 單位的至多 4 個緊鄰鍵，確保音節格搜索分支嚴格受控。
public enum KeyboardNeighborMap {
    public struct Neighbor: Sendable {
        public let character: Character
        public let charIndex: Int
        public let penalty: Int
    }

    public static let qwerty: [[Neighbor]] = buildTable(for: .qwerty)
    public static let dvorak: [[Neighbor]] = buildTable(for: .dvorak)
    public static let empty: [[Neighbor]] = Array(repeating: [], count: 26)

    @inline(__always)
    public static func table(for layout: LetterLayout) -> [[Neighbor]] {
        switch layout {
        case .qwerty: qwerty
        case .dvorak: dvorak
        case .t9: empty
        }
    }

    private static func buildTable(for layout: LetterLayout) -> [[Neighbor]] {
        var coords = Array(repeating: (x: 0.0, y: 0.0), count: 26)
        func put(_ rowStr: String, xOffset: Double, y: Double) {
            for (i, ch) in rowStr.enumerated() {
                let idx = Int(ch.asciiValue! - 97)
                coords[idx] = (xOffset + Double(i), y)
            }
        }
        switch layout {
        case .qwerty, .t9:
            put("qwertyuiop", xOffset: 0.5, y: 0.5)
            put("asdfghjkl", xOffset: 1.0, y: 1.5)
            put("zxcvbnm", xOffset: 2.0, y: 2.5)
        case .dvorak:
            put("pyfgcrl", xOffset: 2.30, y: 0.5)
            put("aoeuidhtns", xOffset: 0.50, y: 1.5)
            put("qjkxbmwvz", xOffset: 1.80, y: 2.5)
        }

        var out = Array(repeating: [Neighbor](), count: 26)
        for a in 0..<26 {
            var list: [(Neighbor, Double)] = []
            for b in 0..<26 where a != b {
                let dx = coords[a].x - coords[b].x
                let dy = coords[a].y - coords[b].y
                let dist = (dx * dx + dy * dy).squareRoot()
                guard dist <= 1.25 else { continue }
                let pen = dist <= 1.06 ? 2350 : 2950
                let ch = Character(UnicodeScalar(UInt8(97 + b)))
                list.append((Neighbor(character: ch, charIndex: b, penalty: pen), dist))
            }
            list.sort { $0.1 < $1.1 }
            out[a] = list.prefix(4).map(\.0)
        }
        return out
    }
}

/// 吳語音節與聲母切分器。同時認識完整音節（聲母＋韻母）與單獨聲母，並採用「左側優先（left-longest）」消歧。
/// 內建連續扁平陣列音節 Trie（`childTable`），以零堆分配、微秒級耗時支援前端動態寬容區判定與後端音節格模糊邊展開。
public struct Syllabifier: Sendable {
    public let syllables: Set<String>
    public let initials: Set<String>
    let prefixes: Set<String>
    let disallowedStandalonePartials: Set<String>
    let maxLength: Int
    private let childTable: [Int16]
    private let nodeSyllable: [String?]
    private let nodeInitial: [String?]

    public struct Token: Sendable, Equatable {
        public var text: String
        public var start: Int
        public var end: Int
        public var kind: Kind

        public enum Kind: Sendable, Equatable {
            case syllable   // 完整音節
            case initial    // 單獨聲母（如 d、c、sh、kh、ts、tsh、gn）
            case partial    // 末尾已含部分韻母但未完成的音節前綴
        }

        public init(text: String, start: Int, end: Int, kind: Kind) {
            self.text = text
            self.start = start
            self.end = end
            self.kind = kind
        }
    }

    public struct AltSpec: Sendable {
        public var charIdx: Int
        public var penalty: Int
        public var fromTouch: Bool

        public init(charIdx: Int, penalty: Int, fromTouch: Bool) {
            self.charIdx = charIdx
            self.penalty = penalty
            self.fromTouch = fromTouch
        }
    }

    public struct FuzzyEdge: Sendable {
        public var start: Int
        public var end: Int
        public var text: String
        public var kind: Token.Kind
        public var editCount: Int
        public var penalty: Int
        public var usedTouchSample: Bool
    }

    @inline(__always)
    static func charIndex(_ c: Character) -> Int {
        guard let v = c.asciiValue, v >= 97, v <= 122 else { return -1 }
        return Int(v - 97)
    }

    public init(
        syllables: Set<String>,
        initials: Set<String> = Set(Wugniu.standaloneInitials),
        disallowedStandalonePartials: Set<String> = []
    ) {
        self.syllables = syllables
        self.initials = initials
        self.disallowedStandalonePartials = disallowedStandalonePartials
        var prefixes = Set<String>()
        var childTable = Array(repeating: Int16(-1), count: 26)
        var nodeSyllable: [String?] = [nil]
        var nodeInitial: [String?] = [nil]

        func insertWord(_ word: String, isSyllable: Bool) {
            var cur = 0
            var p = ""
            for c in word {
                p.append(c)
                prefixes.insert(p)
                let idx = Self.charIndex(c)
                guard idx >= 0 else { return }
                let next = Int(childTable[cur * 26 + idx])
                if next >= 0 {
                    cur = next
                } else {
                    let newNode = nodeSyllable.count
                    childTable[cur * 26 + idx] = Int16(newNode)
                    childTable.append(contentsOf: repeatElement(Int16(-1), count: 26))
                    nodeSyllable.append(nil)
                    nodeInitial.append(nil)
                    cur = newNode
                }
            }
            if isSyllable {
                nodeSyllable[cur] = word
            } else {
                nodeInitial[cur] = word
            }
        }

        for s in syllables { insertWord(s, isSyllable: true) }
        for initStr in initials { insertWord(initStr, isSyllable: false) }

        self.prefixes = prefixes
        self.maxLength = max(syllables.map(\.count).max() ?? 6, initials.map(\.count).max() ?? 3)
        self.childTable = childTable
        self.nodeSyllable = nodeSyllable
        self.nodeInitial = nodeInitial
    }

    /// O(1)／微秒級判定在 `rawInput` 之後輸入 `next` 是否能合法延續正在拼寫的音節或開啟新音節。
    public func isPlausibleContinuation(after rawInput: String, next: Character) -> Bool {
        let nextIdx = Self.charIndex(next)
        guard nextIdx >= 0 else { return true }
        if rawInput.isEmpty || rawInput.hasSuffix("'") || rawInput.hasSuffix("´") {
            return childTable[nextIdx] >= 0
        }
        var letters: [Character] = []
        var forced = Set<Int>()
        for c in rawInput.suffix(24) {
            if c == "'" || c == "´" {
                if !letters.isEmpty { forced.insert(letters.count) }
            } else if Self.charIndex(c) >= 0 {
                letters.append(c)
            }
        }
        guard !letters.isEmpty else { return childTable[nextIdx] >= 0 }
        let seg = segment(letters, forced: forced)
        guard let lastTok = seg.tokens.last else { return childTable[nextIdx] >= 0 }
        var cur = 0
        for c in lastTok.text {
            let ci = Self.charIndex(c)
            guard ci >= 0 else { cur = -1; break }
            cur = Int(childTable[cur * 26 + ci])
            if cur < 0 { break }
        }
        switch lastTok.kind {
        case .initial, .partial:
            // 正在拼寫半截聲母或未完音節（如 t、non h）：只有能繼續構成合法音節前綴才算順暢續接
            return cur >= 0 && childTable[cur * 26 + nextIdx] >= 0
        case .syllable:
            // 前一音節已完整：可延續該音節（如 ta + q = taq）或開啟新音節
            if cur >= 0, childTable[cur * 26 + nextIdx] >= 0 { return true }
            return childTable[nextIdx] >= 0
        }
    }

    /// 零遞迴、零字串分配展開每個起點的精確與 1-edit 模糊音節邊（每音節至多 1 處鄰鍵替換或相鄰雙鍵換位）。
    public func fuzzyEdges(
        letters: [Character],
        forced: Set<Int>,
        allowedAltsAt: [[AltSpec]],
        allowTransposition: Bool = true
    ) -> [[FuzzyEdge]] {
        let n = letters.count
        guard n > 0 else { return [] }
        let letterIdx = letters.map(Self.charIndex)
        var allEdges = Array(repeating: [FuzzyEdge](), count: n)

        for i in 0..<n {
            var byTarget: [FuzzyEdge] = []
            func record(_ edge: FuzzyEdge) {
                if let existingIdx = byTarget.firstIndex(where: {
                    $0.end == edge.end && $0.text == edge.text && $0.kind == edge.kind
                }) {
                    if edge.penalty < byTarget[existingIdx].penalty {
                        byTarget[existingIdx] = edge
                    }
                } else {
                    byTarget.append(edge)
                }
            }

            func finishExactWalk(from startNode: Int, nextPos startQ: Int, editCount: Int, penalty: Int, usedTouch: Bool) {
                var bNode = startNode
                var q = startQ
                if let syl = nodeSyllable[bNode] {
                    record(FuzzyEdge(start: i, end: q, text: syl, kind: .syllable, editCount: editCount, penalty: penalty, usedTouchSample: usedTouch))
                } else if editCount == 0, q == n, q - i <= 3, let initStr = nodeInitial[bNode] {
                    record(FuzzyEdge(start: i, end: q, text: initStr, kind: .initial, editCount: 0, penalty: penalty, usedTouchSample: usedTouch))
                }
                while q < n, q - i < maxLength {
                    if forced.contains(q) { break }
                    let cNext = letterIdx[q]
                    guard cNext >= 0 else { break }
                    let nxt = Int(childTable[bNode * 26 + cNext])
                    if nxt < 0 { break }
                    bNode = nxt
                    q += 1
                    if let syl = nodeSyllable[bNode] {
                        record(FuzzyEdge(start: i, end: q, text: syl, kind: .syllable, editCount: editCount, penalty: penalty, usedTouchSample: usedTouch))
                    } else if editCount == 0, q == n, q - i <= 3, let initStr = nodeInitial[bNode] {
                        record(FuzzyEdge(start: i, end: q, text: initStr, kind: .initial, editCount: 0, penalty: penalty, usedTouchSample: usedTouch))
                    }
                }
            }

            var curNode = 0
            let limitStep = min(maxLength, n - i)
            for step in 0..<limitStep {
                let pos = i + step
                if step > 0, forced.contains(pos) { break }
                let origIdx = letterIdx[pos]

                // (a) 單鍵鄰鍵替換分支
                if pos < allowedAltsAt.count {
                    for alt in allowedAltsAt[pos] where alt.charIdx != origIdx && alt.charIdx >= 0 && alt.charIdx < 26 {
                        let branch = Int(childTable[curNode * 26 + alt.charIdx])
                        if branch >= 0 {
                            finishExactWalk(from: branch, nextPos: pos + 1, editCount: 1, penalty: alt.penalty, usedTouch: alt.fromTouch)
                        }
                    }
                }

                // (b) 相鄰雙鍵換位分支（如 gn↔ng、au↔ua、ts↔st）
                if allowTransposition, pos + 1 < n, step + 1 < maxLength, !forced.contains(pos + 1) {
                    let nextIdx = letterIdx[pos + 1]
                    if origIdx >= 0, nextIdx >= 0, origIdx != nextIdx {
                        let n1 = Int(childTable[curNode * 26 + nextIdx])
                        if n1 >= 0 {
                            let n2 = Int(childTable[n1 * 26 + origIdx])
                            if n2 >= 0 {
                                finishExactWalk(from: n2, nextPos: pos + 2, editCount: 1, penalty: 2150, usedTouch: false)
                            }
                        }
                    }
                }

                // (c) 精確推進
                guard origIdx >= 0 else { break }
                let exactNext = Int(childTable[curNode * 26 + origIdx])
                if exactNext < 0 { break }
                curNode = exactNext
                let exactEnd = pos + 1
                if let syl = nodeSyllable[curNode] {
                    record(FuzzyEdge(start: i, end: exactEnd, text: syl, kind: .syllable, editCount: 0, penalty: 0, usedTouchSample: false))
                } else if exactEnd == n, exactEnd - i <= 3, let initStr = nodeInitial[curNode] {
                    record(FuzzyEdge(start: i, end: exactEnd, text: initStr, kind: .initial, editCount: 0, penalty: 0, usedTouchSample: false))
                }
            }
            allEdges[i] = byTarget
        }
        return allEdges
    }

    public struct Segmentation: Sendable, Equatable {
        /// 完整音節的結束位置（字母下標，不含 0）。
        public var boundaries: [Int]
        /// 末尾未打完的音節（可能為空）。
        public var trailingPartial: String
        public var syllables: [String]
        /// 完整切分出的 Token 序列（含完整音節、單打聲母與末尾前綴）。
        public var tokens: [Token]

        public init(boundaries: [Int], trailingPartial: String, syllables: [String], tokens: [Token] = []) {
            self.boundaries = boundaries
            self.trailingPartial = trailingPartial
            self.syllables = syllables
            self.tokens = tokens
        }
    }

    private static let singleCharBareSyllables: Set<String> = ["a", "e", "i", "o", "u", "y", "m", "n", "r"]
    /// 陰平成音節鼻音別名 mh／nh／nk 的代價高於「單打聲母 h（36）＋單字母音節」：只在別無他解時才當成音節，
    /// 以免 non h su 被切成 no nh su。帶韻母的次濁清調音節（mhiau、knie、nhie、lha 等）代價略高於普通音節（12 > 10），
    /// 確保 nonhau 始終切為 non|hau（20 < 22）、nanhau 切為 nan|hau。
    private static let yinpingNasalAliasSyllables: Set<String> = ["mh", "nh", "nk"]

    private static func stepCost(_ syl: String, totalLength n: Int) -> Int {
        if yinpingNasalAliasSyllables.contains(syl) { return 40 }
        if syl.count >= 3,
           syl.hasPrefix("mh") || syl.hasPrefix("nh") || syl.hasPrefix("lh") || syl.hasPrefix("kn") || syl.hasPrefix("nk") {
            return 12
        }
        return (n > 1 && singleCharBareSyllables.contains(syl)) ? 11 : 10
    }

    /// `edges[i]` = 從 i 開始的所有合法完整音節的結束位置。`forced` 為用戶用 ' 指定的邊界（不可跨越）。
    public func edges(_ letters: [Character], forced: Set<Int>) -> [[Int]] {
        let n = letters.count
        var result = Array(repeating: [Int](), count: n + 1)
        for i in 0..<n {
            var s = ""
            var j = i
            while j < n, j - i < maxLength {
                if j > i, forced.contains(j) { break }
                s.append(letters[j])
                j += 1
                if syllables.contains(s) { result[i].append(j) }
                if !prefixes.contains(s) { break }
            }
        }
        return result
    }

    /// 比較兩條切分路徑：先比總代價（越小越好），同代價時偏好先打的字更長（左側邊界下標更大，例如 non|geq [3,6] 優於 no|ngeq [2,6]）。
    private static func isBetterPath(
        costA: Int, boundsA: [Int],
        thanCostB costB: Int, boundsB: [Int]
    ) -> Bool {
        if costA != costB { return costA < costB }
        for (a, b) in zip(boundsA, boundsB) where a != b {
            return a > b
        }
        return boundsA.count < boundsB.count
    }

    /// 最少音節數＋左側最長優先的切分；並將未完成部分切分為聲母（`.initial`）或音節前綴（`.partial`）。
    public func segment(_ letters: [Character], forced: Set<Int> = []) -> Segmentation {
        let n = letters.count
        guard n > 0 else { return Segmentation(boundaries: [], trailingPartial: "", syllables: [], tokens: []) }
        let sylEdges = edges(letters, forced: forced)

        // 1. 完整音節 DP（左側優先：同音節數時，先打的音節越長越好）
        var bestCost = Array(repeating: Int.max, count: n + 1)
        var bestBounds = Array(repeating: [Int](), count: n + 1)
        bestCost[0] = 0
        for i in 0..<n where bestCost[i] != .max {
            for j in sylEdges[i] {
                let syl = String(letters[i..<j])
                let candCost = bestCost[i] + Self.stepCost(syl, totalLength: n)
                let candBounds = bestBounds[i] + [j]
                if Self.isBetterPath(costA: candCost, boundsA: candBounds, thanCostB: bestCost[j], boundsB: bestBounds[j]) {
                    bestCost[j] = candCost
                    bestBounds[j] = candBounds
                }
            }
        }

        var end = n
        while end > 0, bestCost[end] == .max { end -= 1 }
        let boundaries = bestBounds[end]
        var syllables: [String] = []
        var start = 0
        for b in boundaries {
            syllables.append(String(letters[start..<b]))
            start = b
        }
        let tail = String(letters[end..<n])

        // 2. 構造 Token 序列：支援完整音節＋單獨聲母（如 chian khau d、ya su c、nh、shgh、單打聲母 sh/kh/t）
        let tokens = tokenize(letters, forced: forced, sylEdges: sylEdges)
        return Segmentation(boundaries: boundaries, trailingPartial: tail, syllables: syllables, tokens: tokens)
    }

    private func tokenize(_ letters: [Character], forced: Set<Int>, sylEdges: [[Int]]) -> [Token] {
        let n = letters.count
        var bestCost = Array(repeating: Int.max, count: n + 1)
        var bestBounds = Array(repeating: [Int](), count: n + 1)
        var bestTokens = Array(repeating: [Token](), count: n + 1)
        bestCost[0] = 0

        for i in 0..<n where bestCost[i] != .max {
            // (a) 完整音節轉移
            for j in sylEdges[i] {
                let syl = String(letters[i..<j])
                let candCost = bestCost[i] + Self.stepCost(syl, totalLength: n)
                let candBounds = bestBounds[i] + [j]
                if Self.isBetterPath(costA: candCost, boundsA: candBounds, thanCostB: bestCost[j], boundsB: bestBounds[j]) {
                    bestCost[j] = candCost
                    bestBounds[j] = candBounds
                    bestTokens[j] = bestTokens[i] + [Token(text: syl, start: i, end: j, kind: .syllable)]
                }
            }

            // (b) 聲母轉移（用於單打聲母、句尾聲母如 chian khau d、或全聲母簡拼如 nh / shgh / bd）
            var sub = ""
            var j = i
            while j < n, j - i < 3 {
                if j > i, forced.contains(j) { break }
                sub.append(letters[j])
                j += 1
                if initials.contains(sub) {
                    let candCost = bestCost[i] + 36
                    let candBounds = bestBounds[i] + [j]
                    if Self.isBetterPath(costA: candCost, boundsA: candBounds, thanCostB: bestCost[j], boundsB: bestBounds[j]) {
                        bestCost[j] = candCost
                        bestBounds[j] = candBounds
                        bestTokens[j] = bestTokens[i] + [Token(text: sub, start: i, end: j, kind: .initial)]
                    }
                }
            }

            // (c) 未完成音節前綴（位於句尾或強制分詞符 ' 之前，例如 kha、shia 等已含部分韻母但非完整音節的前綴）
            var prefixTargets: [Int] = [n]
            for f in forced where f > i && f < n {
                prefixTargets.append(f)
            }
            for target in prefixTargets {
                let rem = String(letters[i..<target])
                if rem.count <= maxLength, !forced.contains(where: { $0 > i && $0 < target }),
                   prefixes.contains(rem), !syllables.contains(rem), !initials.contains(rem),
                   !disallowedStandalonePartials.contains(rem) {
                    let candCost = bestCost[i] + 34
                    let candBounds = bestBounds[i] + [target]
                    if Self.isBetterPath(costA: candCost, boundsA: candBounds, thanCostB: bestCost[target], boundsB: bestBounds[target]) {
                        bestCost[target] = candCost
                        bestBounds[target] = candBounds
                        bestTokens[target] = bestTokens[i] + [Token(text: rem, start: i, end: target, kind: .partial)]
                    }
                }
            }
        }

        if bestCost[n] != .max {
            return bestTokens[n]
        }
        var end = n
        while end > 0, bestCost[end] == .max { end -= 1 }
        var out = bestTokens[end]
        if end < n {
            var segStart = end
            for idx in (end + 1)...n {
                if idx == n || forced.contains(idx) {
                    if segStart < idx {
                        out.append(Token(text: String(letters[segStart..<idx]), start: segStart, end: idx, kind: .partial))
                    }
                    segStart = idx
                }
            }
        }
        return out
    }

    /// 列出所有「整串切成完整音節」的合法切分，按音節數由少到多（`minSyl ... minSyl + maxExtraSyllables`）、
    /// 同音節數內按左側最長優先排序，最多 `limit` 個。
    /// - `maxExtraSyllables == 0`：僅回傳最少音節數切分（如 `nanen`：`na|nen` vs `nan|en`、協會 `inyi`：`in|yi` vs `i|nyi`）；
    /// - `maxExtraSyllables >= 1`：一併回傳跨音節黏連拆解路徑（如 `khue`：`khue` 與 `khu|e`「可愛」、`haukhue`：`hau|khu|e`「好可愛」）。
    public func exactSyllableSegmentations(
        _ letters: [Character],
        forced: Set<Int> = [],
        maxExtraSyllables: Int = 2,
        limit: Int = 12
    ) -> [[Token]] {
        let n = letters.count
        guard n > 0, limit > 0 else { return [] }
        let sylEdges = edges(letters, forced: forced)
        var remaining = Array(repeating: Int.max, count: n + 1)
        remaining[n] = 0
        for i in stride(from: n - 1, through: 0, by: -1) {
            for j in sylEdges[i] where remaining[j] != .max {
                remaining[i] = min(remaining[i], remaining[j] + 1)
            }
        }
        guard remaining[0] != .max else { return [] }
        let minSyl = remaining[0]
        let maxSyl = minSyl + max(0, maxExtraSyllables)

        var canReach = Array(repeating: Array(repeating: false, count: n + 1), count: maxSyl + 1)
        canReach[0][n] = true
        if maxSyl >= 1 {
            for rem in 1...maxSyl {
                for i in 0..<n {
                    if sylEdges[i].contains(where: { canReach[rem - 1][$0] }) {
                        canReach[rem][i] = true
                    }
                }
            }
        }

        let sortedEdges = sylEdges.map { $0.sorted(by: >) }
        var results: [[Token]] = []
        var path: [Token] = []

        func walk(_ i: Int, rem: Int) {
            if results.count >= limit { return }
            if rem == 0 {
                if i == n {
                    results.append(path)
                }
                return
            }
            for j in sortedEdges[i] where canReach[rem - 1][j] {
                path.append(Token(text: String(letters[i..<j]), start: i, end: j, kind: .syllable))
                walk(j, rem: rem - 1)
                path.removeLast()
                if results.count >= limit { return }
            }
        }

        for targetSyl in minSyl...maxSyl where canReach[targetSyl][0] {
            walk(0, rem: targetSyl)
            if results.count >= limit { break }
        }
        return results
    }

    /// 列出所有「整串切成完整音節、且音節數最少」的切分（按左側最長優先排序，最多 `limit` 個）。
    /// 供引擎按詞庫證據在同樣音節數的切分之間消歧（如 nanen：na|nen「哪能」vs nan|en）。
    public func minimalSyllableSegmentations(_ letters: [Character], forced: Set<Int> = [], limit: Int = 8) -> [[Token]] {
        exactSyllableSegmentations(letters, forced: forced, maxExtraSyllables: 0, limit: limit)
    }
}
