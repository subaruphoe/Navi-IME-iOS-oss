import Foundation

// MARK: - Public ASR Confusion Rescoring Models

/// ASR 模型在單一字／詞位置給出的備選觀察項。
public struct ASRCandidateToken: Sendable, Codable, Equatable {
    public var text: String
    public var prob: Double

    public init(text: String, prob: Double) {
        self.text = text
        self.prob = prob
    }
}

/// ASR 模型輸出的原始分片（可為單字、雙字 BPE token 或標點）。
public struct ASRObservedUnit: Sendable, Codable, Equatable {
    public var text: String
    public var prob: Double
    public var alternatives: [ASRCandidateToken]

    public init(text: String, prob: Double = 1.0, alternatives: [ASRCandidateToken] = []) {
        self.text = text
        self.prob = prob
        self.alternatives = alternatives
    }

    enum CodingKeys: String, CodingKey {
        case text, prob, alternatives
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.text = try c.decode(String.self, forKey: .text)
        self.prob = try c.decodeIfPresent(Double.self, forKey: .prob) ?? 1.0
        self.alternatives = try c.decodeIfPresent([ASRCandidateToken].self, forKey: .alternatives) ?? []
    }
}

/// 重排序後單一詞段之備選替換項（供鍵盤頂欄點擊藍線彈出）。
public struct ASRSegmentAlternative: Sendable, Codable, Equatable {
    public var text: String
    /// 來源標籤：`"navi_context"`（上下文組詞）、`"asr_raw"`（模型原字退回）、`"wu_variant"`（同音異寫）、`"asr_top"`（聲學近音）。
    public var source: String
    /// 相對基準路徑的淨分數增益（`1000` ≈ 1.0 nat）。
    public var scoreDelta: Int
    public var reading: String?

    public init(text: String, source: String, scoreDelta: Int = 0, reading: String? = nil) {
        self.text = text
        self.source = source
        self.scoreDelta = scoreDelta
        self.reading = reading
    }
}

/// 重排序後的輸出片段（可直接渲染於鍵盤頂欄 Mirror 校對條）。
public struct ASRRescoredSegment: Sendable, Codable, Equatable {
    public var text: String
    public var rawText: String
    public var reading: String?
    public var isPunctuation: Bool
    /// 是否顯示藍色底線（包含自動糾錯保底與勢均力敵競爭詞）。
    public var uncertain: Bool
    /// 是否已由 Navi 引擎因「明顯更優解」自動替換原字。
    public var autoCorrected: Bool
    /// 最佳重排序解相對模型原字路徑的淨收益（`1000` ≈ 1.0 nat）。
    public var scoreGain: Int
    public var alternatives: [ASRSegmentAlternative]

    public init(
        text: String,
        rawText: String,
        reading: String? = nil,
        isPunctuation: Bool = false,
        uncertain: Bool = false,
        autoCorrected: Bool = false,
        scoreGain: Int = 0,
        alternatives: [ASRSegmentAlternative] = []
    ) {
        self.text = text
        self.rawText = rawText
        self.reading = reading
        self.isPunctuation = isPunctuation
        self.uncertain = uncertain
        self.autoCorrected = autoCorrected
        self.scoreGain = scoreGain
        self.alternatives = alternatives
    }
}

/// 整句 ASR 音韻混淆＋上下文重排序結果。
public struct ASRRescoreResult: Sendable, Codable, Equatable {
    public var text: String
    public var rawText: String
    public var segments: [ASRRescoredSegment]
    public var elapsedMs: Double

    public init(text: String, rawText: String, segments: [ASRRescoredSegment], elapsedMs: Double) {
        self.text = text
        self.rawText = rawText
        self.segments = segments
        self.elapsedMs = elapsedMs
    }
}

// MARK: - Internal Lazy Phonetic Skeleton & Confusion Index

final class ASRConfusionIndex: @unchecked Sendable {
    struct CharReading: Sendable {
        let traditional: Character
        let syllable: String
        let score: Int
        let source: String
        let fwTag: String?
    }

    struct IndexedPhrase: Sendable {
        let entry: NaviLexiconEngine.Entry
        let syllables: [String]
    }

    let simpToTradChars: [Character: [Character]]
    let charReadings: [Character: [CharReading]]
    /// 多字詞發音部位骨架（如 `"PS"` 代表雙音節「唇塞音 + 噝音」）→ 精選滬語混淆目標詞條列表
    let skeletonPhrases: [String: [IndexedPhrase]]
    /// 高頻單字發音部位骨架（如 `"P"`）→ 核心語法救援單字列表
    let skeletonSingleChars: [Character: [IndexedPhrase]]
    /// 詞彙異寫標籤 `[tag]`／雙字以上 `{tag}` → 繁體異寫列表（依優先序）
    let lexicalVariantsByTag: [String: [String]]

    private static let exactWordLookupSQL = """
        SELECT text, simp, reading, score, source, fw_tag, domain, yinping, syllable_count
        FROM entry
        WHERE text = ?
        ORDER BY score DESC
        LIMIT 3
        """

    /// 直接透過 `mmap` 唯讀詞庫之 `entry_text` B-Tree 索引零拷貝查詢精確詞條（零常駐 Swift 大字典，省去 ~70MB 髒記憶體）。
    func lookupExactWord(_ tradText: String, db: SQLiteDatabase) -> IndexedPhrase? {
        var best: IndexedPhrase?
        try? db.query(Self.exactWordLookupSQL, [.text(tradText)]) { row in
            guard best == nil else { return }
            let sylCount = row.int(8)
            let reading = row.string(2)
            let rawSyls = reading.split(separator: " ").map { ASRPhoneticConfusion.normalizeSyllable(String($0)) }
            guard rawSyls.count == sylCount else { return }
            let text = row.string(0)
            let entry = NaviLexiconEngine.Entry(
                text: text,
                simp: row.optionalString(1) ?? text,
                reading: reading,
                score: row.int(3),
                gloss: nil,
                fwTag: row.optionalString(5),
                source: row.string(4),
                domain: row.optionalString(6),
                yinping: row.int(7)
            )
            best = IndexedPhrase(entry: entry, syllables: rawSyls)
        }
        return best
    }

    init(db: SQLiteDatabase, converter: ChineseConverter) throws {
        // 1. 反轉簡繁映射（供 Qwen3-ASR 簡體輸出反查繁體詞庫）
        var s2t: [Character: Set<Character>] = [:]
        for (trad, simp) in converter.table where trad.count == 1 && simp.count == 1 {
            if let tc = trad.first, let sc = simp.first {
                s2t[sc, default: []].insert(tc)
            }
        }

        var cReadings: [Character: [CharReading]] = [:]
        var phrasesBySkel: [String: [IndexedPhrase]] = [:]
        var singlesBySkel: [Character: [IndexedPhrase]] = [:]
        var variantGroups: [String: [String]] = [:]

        let curatedSources: Set<String> = ["extra", "manual", "fw", "zaonhe", "suwu"]

        // 直接由 SQLite 索引篩選「單字音表 ＋ 精選滬語混淆目標詞」，徹底免除載入 15 萬條普通話與 10 萬條一般詞進 Swift Heap（記憶體佔用由 ~103MB 降至 ~3.2MB！）
        try db.query("""
            SELECT e.text, e.simp, e.reading, e.score, e.source, e.fw_tag, e.domain, e.yinping, e.syllable_count
            FROM entry e
            WHERE e.syllable_count = 1
               OR (e.syllable_count BETWEEN 2 AND 4
                   AND (e.fw_tag IS NOT NULL
                        OR ((e.source IN ('extra', 'manual') OR (e.gloss IS NOT NULL AND e.gloss != ''))
                            AND NOT EXISTS (
                                SELECT 1 FROM mandarin m
                                WHERE m.text = e.text AND m.score >= 10200
                            ))))
            ORDER BY e.score DESC
        """) { row in
            let text = row.string(0)
            let simpOpt = row.optionalString(1)
            let reading = row.string(2)
            let score = row.int(3)
            let source = row.string(4)
            let fwTag = row.optionalString(5)
            let domain = row.optionalString(6)
            let yinping = row.int(7)
            let sylCount = row.int(8)

            if let simp = simpOpt, simp.count == text.count {
                for (tc, sc) in zip(text, simp) where tc != sc {
                    s2t[sc, default: []].insert(tc)
                }
            }

            if let tag = fwTag,
               tag.hasPrefix("[") || (tag.hasPrefix("{") && text.count >= 2 && curatedSources.contains(source)) {
                var arr = variantGroups[tag] ?? []
                if arr.count < 5, !arr.contains(text) {
                    arr.append(text)
                    variantGroups[tag] = arr
                }
            }

            let rawSyls = reading.split(separator: " ").map { ASRPhoneticConfusion.normalizeSyllable(String($0)) }
            guard rawSyls.count == sylCount else { return }

            if sylCount == 1, text.count == 1, let ch = text.first {
                var list = cReadings[ch] ?? []
                if list.count < 4, !list.contains(where: { $0.syllable == rawSyls[0] }) {
                    list.append(CharReading(
                        traditional: ch,
                        syllable: rawSyls[0],
                        score: score,
                        source: source,
                        fwTag: fwTag
                    ))
                    cReadings[ch] = list
                }
                let isCoreGrammarSingle = fwTag == "{veq}" || fwTag == "{va}" || text == "勿" || text == "弗" || text == "伐"
                if isCoreGrammarSingle && curatedSources.contains(source) {
                    let entry = NaviLexiconEngine.Entry(
                        text: text,
                        simp: simpOpt ?? text,
                        reading: reading,
                        score: score,
                        gloss: nil,
                        fwTag: fwTag,
                        source: source,
                        domain: domain,
                        yinping: yinping
                    )
                    let skelChar = ASRPhoneticConfusion.placeCode(for: rawSyls[0])
                    singlesBySkel[skelChar, default: []].append(IndexedPhrase(entry: entry, syllables: rawSyls))
                }
            } else if sylCount >= 2, text.count == sylCount {
                let entry = NaviLexiconEngine.Entry(
                    text: text,
                    simp: simpOpt ?? text,
                    reading: reading,
                    score: score,
                    gloss: nil,
                    fwTag: fwTag,
                    source: source,
                    domain: domain,
                    yinping: yinping
                )
                let skel = String(rawSyls.map { ASRPhoneticConfusion.placeCode(for: $0) })
                phrasesBySkel[skel, default: []].append(IndexedPhrase(entry: entry, syllables: rawSyls))
            }
        }

        // 2. 對僅見於普通話表之常用單字僅補充簡繁映射（開源版不含滬普音節諧音橋接）
        try? db.query("""
            SELECT text, simp
            FROM mandarin
            WHERE length(text) = 1 AND score >= 7200
            ORDER BY score DESC
        """) { row in
            let text = row.string(0)
            guard let tc = text.first else { return }
            if let simp = row.optionalString(1), let sc = simp.first, sc != tc {
                s2t[sc, default: []].insert(tc)
            }
        }

        var finalizedS2T: [Character: [Character]] = [:]
        for (sc, set) in s2t {
            var arr = Array(set)
            if !arr.contains(sc) { arr.append(sc) }
            finalizedS2T[sc] = arr
        }

        self.simpToTradChars = finalizedS2T
        self.charReadings = cReadings
        self.skeletonPhrases = phrasesBySkel
        self.skeletonSingleChars = singlesBySkel
        self.lexicalVariantsByTag = variantGroups
    }

    func candidateTradChars(for ch: Character) -> [Character] {
        if let mapped = simpToTradChars[ch] {
            return mapped
        }
        return [ch]
    }
}

// MARK: - Wu Acoustic-Phonetic Confusion Model

enum ASRPhoneticConfusion {
    static func normalizeSyllable(_ raw: String) -> String {
        var s = raw.lowercased()
        var clean = ""
        clean.reserveCapacity(s.count)
        for ch in s {
            if let plain = Wugniu.deaccentMap[ch] {
                clean.append(plain)
            } else if ch != "'" && ch != "^" && ch != "´" {
                clean.append(ch)
            }
        }
        s = clean
        for (devoiced, voiced) in Wugniu.forcedInitials where s.hasPrefix(devoiced) && s != devoiced {
            s = voiced + s.dropFirst(devoiced.count)
            break
        }
        for (sharp,团) in Wugniu.tsiedoeRules where s.hasPrefix(sharp) {
            s = 团 + s.dropFirst(sharp.count)
            break
        }
        return s
    }

    /// 粗粒度聲母發音部位桶碼（確保清濁、送氣、促音脫落與元音微漂移落入同一或相鄰 O(1) 召回桶）。
    static func placeCode(for normalizedSyllable: String) -> Character {
        let (ini, _) = Wugniu.splitInitialFinal(normalizedSyllable, scheme: .wugniu)
        switch ini {
        case "p", "ph", "b": return "P"
        case "f", "v": return "F"
        case "m", "mh": return "M"
        case "t", "th", "d": return "T"
        case "n", "nh", "l", "lh", "gn", "kn": return "N"
        case "ts", "tsh", "s", "z", "c", "ch", "j", "sh", "zh": return "S"
        case "k", "kh", "g": return "K"
        case "ng", "nk": return "G"
        default: return "H" // h, gh, y, w, ""
        }
    }

    /// 跨部位邊界鄰桶（如 `w ↔ v` 對應 `H ↔ F`，零聲母 ↔ 疑母 `ng` 對應 `H ↔ G`）。
    static func neighborPlaceCodes(for normalizedSyllable: String) -> [Character] {
        let primary = placeCode(for: normalizedSyllable)
        let (ini, _) = Wugniu.splitInitialFinal(normalizedSyllable, scheme: .wugniu)
        switch ini {
        case "w": return [primary, "F"]
        case "v": return [primary, "H"]
        case "": return [primary, "G"]
        case "ng": return [primary, "H"]
        default: return [primary]
        }
    }

    /// 計算從 ASR 觀察音節 `src` 混淆至目標詞庫音節 `dst` 的聲學代價（`1000` ≈ 1.0 nat；`nil` 表示不可混淆）。
    ///
    /// 代價階層（依真實硬體與語流聲學特性校準）：
    /// 1. 口音／尖團合流：`0 ~ 350`
    /// 2. 同主元音促音脫落／弱化（`a↔aq`, `i↔iq`, `e↔eq`, `o↔oq`, `u↔uq` 等，針對藍牙窄頻與快讀連讀）：`850`
    /// 3. 相鄰低／前入聲內混（`aq↔aeq` `250`, `aeq↔eq` `1,350`）與同部位清濁混淆（`p↔b`, `f↔v`, `k↔g`, `s↔z` 等 `1,300`）
    /// 4. 送氣混淆（`1,800 ~ 2,100`）
    /// 5. 跨元音／跨圓唇入聲內混（`oq↔eq` `2,400`, `aq↔oq` / `iq↔eq` `3,100` —— 嚴格高於促音脫落！）
    static func syllablePenalty(from rawSrc: String, to rawDst: String) -> Int? {
        let src = normalizeSyllable(rawSrc)
        let dst = normalizeSyllable(rawDst)
        if src == dst { return 0 }

        // 成音節鼻音特例
        if (src == "m" && dst == "n") || (src == "n" && dst == "ng") { return 1_200 }

        let (sIni, sFin) = Wugniu.splitInitialFinal(src, scheme: .wugniu)
        let (dIni, dFin) = Wugniu.splitInitialFinal(dst, scheme: .wugniu)

        guard let iniPen = initialPenalty(sIni, dIni, srcFinal: sFin, dstFinal: dFin),
              let finPen = finalPenalty(sFin, dFin) else {
            return nil
        }

        // 聲母與韻母同時發生變異時：若韻母僅為口音／近鄰入聲微漂移則減半協同懲罰，否則施加完整協同懲罰防「會 we → 個 gheq」誤跳
        let synergyPen: Int
        if iniPen > 0 && finPen > 0 {
            let bothChecked = sFin.hasSuffix("q") && dFin.hasSuffix("q")
            synergyPen = (finPen <= 550 || (bothChecked && finPen <= 1_450)) ? 350 : 1_250
        } else {
            synergyPen = 0
        }
        let total = iniPen + finPen + synergyPen
        return total <= 3_600 ? total : nil
    }

    private static func initialPenalty(_ a: String, _ b: String, srcFinal: String, dstFinal: String) -> Int? {
        if a == b { return 0 }

        // 零聲母滑音書寫正規化（如 yie vs ghie、wu vs ghu、wa vs gho）
        let glideSet: Set<String> = ["", "gh", "h", "y", "w"]
        if glideSet.contains(a) && glideSet.contains(b) {
            if (a == "gh" && (b == "" || b == "y" || b == "w")) || (b == "gh" && (a == "" || a == "y" || a == "w")) {
                return 1_050
            }
            if (a == "h" && b == "gh") || (b == "h" && a == "gh") {
                return 1_250
            }
            return 1_350
        }

        if (a == "w" && b == "v") || (a == "v" && b == "w") { return 1_050 }
        if (a == "" && b == "ng") || (a == "ng" && b == "") { return 1_350 }

        // 同部位不送氣清 ↔ 全濁
        let voicingPairs: Set<String> = [
            "p|b", "b|p",
            "t|d", "d|t",
            "k|g", "g|k",
            "f|v", "v|f",
            "s|z", "z|s",
            "ts|z", "z|ts",
            "c|j", "j|c",
            "sh|zh", "zh|sh",
        ]
        let key = "\(a)|\(b)"
        if voicingPairs.contains(key) { return 1_300 }

        // 平翹／齒齦與齦齶噝音微漂移
        let sibilantDrift: Set<String> = [
            "s|sh", "sh|s", "z|zh", "zh|z",
            "ts|c", "c|ts", "tsh|ch", "ch|tsh",
            "s|c", "c|s", "z|j", "j|z",
            "c|sh", "sh|c", "ch|sh", "sh|ch", "j|zh", "zh|j",
        ]
        if sibilantDrift.contains(key) { return 950 }

        // 清不送氣 ↔ 清送氣
        let aspirationPairs: Set<String> = [
            "p|ph", "ph|p",
            "t|th", "th|t",
            "k|kh", "kh|k",
            "ts|tsh", "tsh|ts",
            "c|ch", "ch|c",
        ]
        if aspirationPairs.contains(key) { return 1_800 }

        // 清送氣 ↔ 全濁
        let aspVoicedPairs: Set<String> = [
            "ph|b", "b|ph",
            "th|d", "d|th",
            "kh|g", "g|kh",
            "tsh|z", "z|tsh",
            "ch|j", "j|ch",
            "tsh|j", "j|tsh",
        ]
        if aspVoicedPairs.contains(key) { return 2_100 }

        // 泥來／日疑鼻邊音（提高門檻，僅多音節強詞可跨越）
        let nasalLateralPairs: Set<String> = [
            "n|l", "l|n", "n|gn", "gn|n", "l|gn", "gn|l",
        ]
        if nasalLateralPairs.contains(key) { return 2_150 }

        return nil
    }

    private static func finalPenalty(_ a: String, _ b: String) -> Int? {
        if a == b { return 0 }

        let key = "\(a)|\(b)"

        // 1. 新中派口音合流（極低代價）
        let accentMerges: Set<String> = [
            "an|aon", "aon|an",
            "ian|iaon", "iaon|ian",
            "uan|uaon", "uaon|uan",
            "in|en", "en|in",
            "un|uen", "uen|un", "on|un", "un|on",
            "iun|ion", "ion|iun",
            "ie|i", "i|ie",
            "ae|e", "e|ae", "iae|ie", "ie|iae", "uae|ue", "ue|uae",
            "aq|aeq", "aeq|aq",
            "iaq|iaeq", "iaeq|iaq",
            "uaq|uaeq", "uaeq|uaq",
        ]
        if accentMerges.contains(key) { return 250 }

        let secondaryMerges: Set<String> = [
            "oe|e", "e|oe", "uoe|oe", "oe|uoe", "uoe|ue", "ue|uoe",
            "ioe|ie", "ie|ioe",
            "y|yu", "yu|y", "iu|yu", "yu|iu", "i|y", "y|i",
            "o|u", "u|o",
        ]
        if secondaryMerges.contains(key) { return 550 }

        // 2. 同主元音促音脫落／弱化（舒 ↔ 入：低懲罰 850，優先於跨元音入聲內混！）
        let aChecked = a.hasSuffix("q")
        let bChecked = b.hasSuffix("q")
        if aChecked != bChecked {
            let openFin = aChecked ? b : a
            let checkedStem = String((aChecked ? a : b).dropLast()) // 去掉末尾 'q'
            if openFin == checkedStem {
                return 850
            }
            // 僅允許新派完全合流的低／前元音（a/ae、i/ie、ia/iae、ua/uae）發生促音脫落，絕不經由 oe|e 等次要合流跳板（防止「算 soe → 適 seq」）
            let strictStemMerges: Set<String> = [
                "a|ae", "ae|a", "i|ie", "ie|i", "ia|iae", "iae|ia", "ua|uae", "uae|ua",
            ]
            if strictStemMerges.contains("\(openFin)|\(checkedStem)") {
                return 950
            }
            return nil
        }

        // 3. 入聲內混（分級：近鄰元音 < 跨開口度／跨圓唇元音！）
        if aChecked && bChecked {
            let closeCheckedPairs: Set<String> = [
                "aeq|eq", "eq|aeq",
                "aq|eq", "eq|aq",
                "iaeq|iq", "iq|iaeq",
                "iaq|iq", "iq|iaq",
                "uaeq|ueq", "ueq|uaeq",
                "uaq|ueq", "ueq|uaq",
                "uq|oq", "oq|uq",
                "iuq|ioq", "ioq|iuq",
                "yuq|iuq", "iuq|yuq",
            ]
            if closeCheckedPairs.contains(key) { return 1_450 }

            let mediumCheckedPairs: Set<String> = [
                "oq|eq", "eq|oq",
                "uq|eq", "eq|uq",
                "iq|yuq", "yuq|iq",
            ]
            if mediumCheckedPairs.contains(key) { return 2_400 }

            let distantCheckedPairs: Set<String> = [
                "aq|oq", "oq|aq",
                "aeq|oq", "oq|aeq",
                "iq|eq", "eq|iq",
                "iq|oq", "oq|iq",
            ]
            if distantCheckedPairs.contains(key) { return 3_100 }

            return nil
        }

        // 4. 舒聲相近元音與弱鼻化漂移
        let closeOpenVowels: Set<String> = [
            "a|o", "o|a", "a|ae", "ae|a",
            "ie|ae", "ae|ie",
            "au|o", "o|au", "eu|u", "u|eu",
            "ia|ie", "ie|ia", "ua|uo", "uo|ua",
        ]
        if closeOpenVowels.contains(key) { return 1_250 }

        let weakNasalDrift: Set<String> = [
            "a|an", "an|a", "a|aon", "aon|a", "ae|an", "an|ae",
            "e|en", "en|e", "i|in", "in|i", "o|on", "on|o",
        ]
        if weakNasalDrift.contains(key) { return 1_900 }

        return nil
    }
}

// MARK: - NaviLexiconEngine Lattice Rescorer Extension

extension NaviLexiconEngine {
    /// 對 ASR 模型輸出的觀察序列執行吳語音韻混淆網格（Confusion Lattice）與上下文 Viterbi 重排序。
    public func rescoreASR(
        units: [ASRObservedUnit],
        previousContext: String? = nil,
        autoCorrectThreshold: Int = 5_200,
        blueUnderlineThreshold: Int = 1_500
    ) -> ASRRescoreResult {
        let t0 = CFAbsoluteTimeGetCurrent()
        return lock.withLock {
            syncPendingStagedOptionsLocked()
            let index: ASRConfusionIndex
            if let existing = asrConfusionIndex {
                index = existing
            } else {
                guard let built = try? ASRConfusionIndex(db: db, converter: converter) else {
                    let fallbackText = units.map(\.text).joined()
                    return ASRRescoreResult(
                        text: fallbackText,
                        rawText: fallbackText,
                        segments: units.map { ASRRescoredSegment(text: $0.text, rawText: $0.text) },
                        elapsedMs: (CFAbsoluteTimeGetCurrent() - t0) * 1000.0
                    )
                }
                asrConfusionIndex = built
                index = built
            }

            let opts = _options
            let rawFullText = units.map(\.text).joined()
            guard !units.isEmpty else {
                return ASRRescoreResult(text: "", rawText: "", segments: [], elapsedMs: 0)
            }

            // 普通話模式下：Qwen3-ASR 本身已具強普通話語言模型，不做滬語詞彙強替換，僅轉換輸出繁簡並對低置信競爭項標記藍線備選
            if opts.isMandarinMode {
                let mdSegs = rescoreMandarinPassLocked(units: units, opts: opts)
                let finalText = mdSegs.map(\.text).joined()
                let elapsed = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0
                return ASRRescoreResult(
                    text: finalText,
                    rawText: rawFullText,
                    segments: mdSegs,
                    elapsedMs: (elapsed * 100).rounded() / 100
                )
            }

            // 1. 將觀察單元展開為逐字槽位 + 標點切分句段
            let expanded = expandObservedUnits(units)
            var outSegments: [ASRRescoredSegment] = []
            var runningContext = previousContext

            var idx = 0
            while idx < expanded.count {
                if expanded[idx].isPunctuation {
                    let p = expanded[idx].rawChar
                    outSegments.append(ASRRescoredSegment(
                        text: String(p),
                        rawText: String(p),
                        isPunctuation: true
                    ))
                    idx += 1
                    continue
                }

                var end = idx + 1
                while end < expanded.count && !expanded[end].isPunctuation {
                    end += 1
                }
                let clausePositions = Array(expanded[idx..<end])
                let clauseSegs = rescoreClauseLocked(
                    positions: clausePositions,
                    index: index,
                    opts: opts,
                    previousContext: runningContext,
                    autoCorrectThreshold: autoCorrectThreshold,
                    blueUnderlineThreshold: blueUnderlineThreshold
                )
                outSegments.append(contentsOf: clauseSegs)
                if let lastWord = clauseSegs.last(where: { !$0.isPunctuation })?.text, !lastWord.isEmpty {
                    runningContext = lastWord
                }
                idx = end
            }

            let finalText = outSegments.map(\.text).joined()
            let elapsed = (CFAbsoluteTimeGetCurrent() - t0) * 1000.0
            return ASRRescoreResult(
                text: finalText,
                rawText: rawFullText,
                segments: outSegments,
                elapsedMs: (elapsed * 100).rounded() / 100
            )
        }
    }

    private struct CharSlot {
        let rawChar: Character
        let prob: Double
        /// 單字級別的 ASR 備選 `(字, 負對數先驗懲罰)`
        let altChars: [(char: Character, priorPenalty: Int)]
        let isPunctuation: Bool
        /// 若原 token 為多字 BPE 詞且模型自身帶有同長度多字備選，保留供後續附加
        let multiCharSpanAlts: [(len: Int, text: String, prob: Double)]
    }

    private static let punctuationSet: Set<Character> = Set(" ，。？！、；：「」『』（）《》〈〉…—,.?!;:'\"()[]-\n\t")

    /// Qwen3-ASR 具強普通話語言模型偏置，一旦在 Top-1 輸出以下典型吳語特徵字（即使因普通話競爭導致機率偏低如 0.35），代表聲學證據極強，嚴禁被混淆改寫為普通話近音詞（注意不含「搿／箇」，保留「頂搿算→頂合算」通道）。
    private static let protectedWuRawChars: Set<Character> = [
        "儕", "侪", "儂", "侬", "𡢿", "伊", "佢", "㑚", "倷",
        "勿", "弗", "覅", "嫑", "嘸", "呒", "啥", "𡍲", "囥", "睏",
        "囡", "囝", "爺", "爷", "娘", "伐", "𠲎", "朆", "咾", "哉",
    ]

    private static let pauseOrTopicParticles: Set<Character> = [
        "呢", "末", "咾", "啊", "呀", "啦", "个", "個", "吧", "哇",
    ]

    private static let asrScopeNounsForLaonShian: Set<String> = [
        "基本", "大體", "實際", "事實", "原則", "表面", "理論", "總體", "一般", "心理", "歷史", "生活", "工作",
    ]

    /// 將 ASR 觀察分片徹底攤平為純字位流（不信任 BPE 原生分詞邊界），並將跨長度 Top-K 備選拆解投影至對應單字槽位。
    private func expandObservedUnits(_ units: [ASRObservedUnit]) -> [CharSlot] {
        // 先收集完整原字陣列以便核對雙字備選的尾字錨點
        var rawCharsAll: [Character] = []
        var unitRanges: [(start: Int, len: Int, unit: ASRObservedUnit)] = []
        for u in units {
            let cs = Array(u.text)
            guard !cs.isEmpty else { continue }
            unitRanges.append((rawCharsAll.count, cs.count, u))
            rawCharsAll.append(contentsOf: cs)
        }

        var perPosAlts: [[Character: Int]] = Array(repeating: [:], count: rawCharsAll.count)
        var perPosProbs: [Double] = Array(repeating: 1.0, count: rawCharsAll.count)

        func recordAlt(at pos: Int, ch: Character, pen: Int) {
            guard pos >= 0, pos < rawCharsAll.count,
                  ch != rawCharsAll[pos],
                  !Self.protectedWuRawChars.contains(rawCharsAll[pos]),
                  !Self.punctuationSet.contains(ch) else { return }
            perPosAlts[pos][ch] = min(perPosAlts[pos][ch] ?? Int.max, pen)
        }

        for item in unitRanges {
            let p0 = max(0.01, min(1.0, item.unit.prob))
            for k in 0..<item.len {
                perPosProbs[item.start + k] = p0
            }
            for alt in item.unit.alternatives {
                let aChars = Array(alt.text)
                guard !aChars.isEmpty else { continue }
                let pa = max(0.005, min(1.0, alt.prob))
                // Qwen 遇到滬語詞時常給偏低絕對置信度並混入普通話次選字，墊高次選基礎門檻（>=1,200）防止普通話次選字免費鳩佔鵲巢
                let priorPen = min(2_600, max(1_200, 1_000 + Int((800.0 * log(max(1.0, p0 / pa))).rounded())))

                if aChars.count == item.len {
                    for k in 0..<item.len {
                        recordAlt(at: item.start + k, ch: aChars[k], pen: priorPen)
                    }
                } else if aChars.count == 1 {
                    // 多字 BPE token 的首字步備選（如 BPE 選了「顶格」，次選為單字「定」）→ 投影至該塊首字位
                    recordAlt(at: item.start, ch: aChars[0], pen: priorPen)
                } else if item.len == 1, aChars.count == 2, item.start + 1 < rawCharsAll.count {
                    // 單字 BPE token 上出現雙字備選，且第二字與下一原字吻合（如在「搿」處次選為「合算」，下一字恰為「算」）→ 提取首字「合」！
                    if aChars[1] == rawCharsAll[item.start + 1] {
                        recordAlt(at: item.start, ch: aChars[0], pen: priorPen)
                    }
                }
            }
        }

        var slots: [CharSlot] = []
        slots.reserveCapacity(rawCharsAll.count)
        for i in 0..<rawCharsAll.count {
            let ch = rawCharsAll[i]
            let alts = perPosAlts[i]
                .sorted { $0.value < $1.value }
                .prefix(3)
                .map { ($0.key, $0.value) }
            slots.append(CharSlot(
                rawChar: ch,
                prob: perPosProbs[i],
                altChars: alts,
                isPunctuation: Self.punctuationSet.contains(ch),
                multiCharSpanAlts: []
            ))
        }
        return slots
    }

    private struct SpanArc {
        let start: Int
        let length: Int
        let entry: Entry
        /// 聲學混淆懲罰 + ASR 次選字先驗懲罰（原字精確匹配時為 0）
        let observationPenalty: Int
        /// 是否完全對應 ASR 頂部原始字形（允許繁簡與正字法等價）
        let matchesRawChars: Bool
    }

    private struct LatticeBeamPath {
        let score: Int
        let arcs: [SpanArc]
    }

    private func rescoreClauseLocked(
        positions: [CharSlot],
        index: ASRConfusionIndex,
        opts: EngineOptions,
        previousContext: String?,
        autoCorrectThreshold: Int,
        blueUnderlineThreshold: Int
    ) -> [ASRRescoredSegment] {
        let L = positions.count
        guard L > 0 else { return [] }

        // 1. 建立每個字位的可觀測基準音節表 `observedSyls[i]: [syllable: (pen, isPrimaryTop1)]`
        var observedSyls: [[String: (pen: Int, isPrimaryTop1: Bool)]] = Array(repeating: [:], count: L)
        var rawTradCandidatesPerPos: [Set<Character>] = Array(repeating: [], count: L)

        for i in 0..<L {
            let slot = positions[i]
            let rawTrads = index.candidateTradChars(for: slot.rawChar)
            rawTradCandidatesPerPos[i] = Set(rawTrads)

            var sylMap: [String: (pen: Int, isPrimaryTop1: Bool)] = [:]
            for tc in rawTrads {
                if let readings = index.charReadings[tc] {
                    for (rIdx, cr) in readings.enumerated() {
                        let rareReadingPen = rIdx == 0 ? 0 : min(600, rIdx * 220)
                        let isPrim = (rIdx == 0)
                        if let prev = sylMap[cr.syllable] {
                            if rareReadingPen < prev.pen {
                                sylMap[cr.syllable] = (rareReadingPen, isPrim || prev.isPrimaryTop1)
                            }
                        } else {
                            sylMap[cr.syllable] = (rareReadingPen, isPrim)
                        }
                    }
                }
            }
            // 詞尾「上」→ 滬語白讀方位詞「浪 / 丄」（`laon`）語義轉寫橋接（如 ASR 將「基本浪向」轉寫為「基本上講」，排除「上海」）
            if slot.rawChar == "上", i >= 1, (i + 1 >= L || positions[i + 1].rawChar != "海") {
                if let prev = sylMap["laon"] {
                    if 650 < prev.pen {
                        sylMap["laon"] = (650, true)
                    }
                } else {
                    sylMap["laon"] = (650, true)
                }
            }
            for (altChar, priorPen) in slot.altChars {
                for tc in index.candidateTradChars(for: altChar) {
                    if let readings = index.charReadings[tc] {
                        for (rIdx, cr) in readings.prefix(2).enumerated() {
                            let pen = priorPen + (rIdx == 0 ? 0 : 250)
                            if let prev = sylMap[cr.syllable] {
                                if pen < prev.pen {
                                    sylMap[cr.syllable] = (pen, prev.isPrimaryTop1)
                                }
                            } else {
                                sylMap[cr.syllable] = (pen, false)
                            }
                        }
                    }
                }
            }
            observedSyls[i] = sylMap
        }

        // 2. 為所有跨度 [i, i+k) (k = 1..4) 召回候選詞弧（含原字弧與混淆詞弧）
        var arcsByStart: [[Int: [SpanArc]]] = Array(repeating: [:], count: L)

        for i in 0..<L {
            let maxK = min(4, L - i)
            for k in 1...maxK {
                var spanMap: [String: SpanArc] = [:] // key: entry.text

                // 2a. 精確原字路徑召回（組合成已知詞，如 ASR 本身已輸出「白相」「天气」）
                let rawStrings = enumerateTradCombinations(rawTradCandidatesPerPos[i..<(i + k)], limit: 6)
                for rawTrad in rawStrings {
                    if let bestExact = index.lookupExactWord(rawTrad, db: db) {
                        let wuBonus = Self.curatedAuthenticityBonus(for: bestExact.entry, length: k)
                        var adjusted = bestExact.entry
                        adjusted.score += wuBonus
                        spanMap[adjusted.text] = SpanArc(
                            start: i,
                            length: k,
                            entry: adjusted,
                            observationPenalty: 0,
                            matchesRawChars: true
                        )
                    } else if k == 1, let firstCh = rawTrad.first {
                        // 未知單字（如英數符號或罕見字）保底成弧
                        let fallbackEntry = Entry(
                            text: String(firstCh),
                            simp: String(positions[i].rawChar),
                            reading: "",
                            score: 7_500,
                            gloss: nil,
                            fwTag: nil,
                            source: "raw-fallback"
                        )
                        spanMap[fallbackEntry.text] = SpanArc(
                            start: i,
                            length: 1,
                            entry: fallbackEntry,
                            observationPenalty: 0,
                            matchesRawChars: true
                        )
                    }
                }

                // 2b. 音韻混淆召回
                let allPosHaveSyls = (i..<(i + k)).allSatisfy { !observedSyls[$0].isEmpty }
                if allPosHaveSyls {
                    if k >= 2 {
                        let skels = enumeratePlaceSkeletons(observedSyls[i..<(i + k)])
                        let spansClauseFinalParticle = (i + k == L) && Self.clauseFinalProtectedParticles.contains(positions[L - 1].rawChar)
                        for skel in skels {
                            guard let bucket = index.skeletonPhrases[skel] else { continue }
                            for cand in bucket {
                                if let existing = spanMap[cand.entry.text], existing.matchesRawChars {
                                    continue
                                }
                                let isRaw = Self.matchesRawSpan(entryText: cand.entry.text, rawTrads: rawTradCandidatesPerPos[i..<(i + k)])
                                if !isRaw {
                                    // 禁止靠混淆吞併句末語氣助詞（如「算個。→ 適合／生活。」）
                                    if spansClauseFinalParticle { continue }
                                    // 保護模型已識別出的地道吳語特徵字（如「儕」「爺」「儂」「囥」），禁止被改寫為其他字
                                    if !Self.preservesProtectedWuChars(
                                        entryText: cand.entry.text,
                                        positionsSlice: positions[i..<(i + k)],
                                        rawTradsSlice: rawTradCandidatesPerPos[i..<(i + k)]
                                    ) {
                                        continue
                                    }
                                    // 純指示／處所虛詞組（如 {diq gheq}「迭個」）禁止透過扭曲實字讀音硬湊，惟保留 `{fw_phrase}` 與 `{laon shian}`（浪向／丄向）
                                    if Self.isGrammaticalFunctionTag(cand.entry.fwTag),
                                       cand.entry.fwTag != "{fw_phrase}",
                                       cand.entry.fwTag != "{laon shian}" {
                                        continue
                                    }
                                }
                                guard let obsPen = totalSpanConfusionPenalty(
                                    observed: observedSyls[i..<(i + k)],
                                    probs: positions[i..<(i + k)],
                                    targetSyllables: cand.syllables,
                                    requireAnchorInvariance: !isRaw
                                ) else { continue }

                                var adjusted = cand.entry
                                adjusted.score += Self.curatedAuthenticityBonus(for: cand.entry, length: k)
                                let effPen = isRaw ? 0 : obsPen

                                if let prev = spanMap[adjusted.text] {
                                    if adjusted.score - effPen > prev.entry.score - prev.observationPenalty {
                                        spanMap[adjusted.text] = SpanArc(
                                            start: i,
                                            length: k,
                                            entry: adjusted,
                                            observationPenalty: effPen,
                                            matchesRawChars: isRaw
                                        )
                                    }
                                } else {
                                    spanMap[adjusted.text] = SpanArc(
                                        start: i,
                                        length: k,
                                        entry: adjusted,
                                        observationPenalty: effPen,
                                        matchesRawChars: isRaw
                                    )
                                }
                            }
                        }
                    } else if !Self.protectedWuRawChars.contains(positions[i].rawChar) {
                        // k == 1 單字混淆：僅召回高頻滬語核心字／語法字，並於 Viterbi 施加強單字保護鎖防誤改
                        var placeSet = Set<Character>()
                        for syl in observedSyls[i].keys {
                            for pc in ASRPhoneticConfusion.neighborPlaceCodes(for: syl) {
                                placeSet.insert(pc)
                            }
                        }
                        for pc in placeSet {
                            guard let singles = index.skeletonSingleChars[pc] else { continue }
                            for cand in singles {
                                if let existing = spanMap[cand.entry.text], existing.matchesRawChars {
                                    continue
                                }
                                // 單字語法救援嚴格限定本音域：否定詞 `{veq}` 僅救 `f/v + eq/aq/aeq`，句末疑問 `伐` 僅救 `f/v + a/aq/aeq`（絕不誤傷「飯 vae」！）
                                if cand.entry.text == "伐" || cand.entry.fwTag == "{va}" {
                                    let hasLabiodentalA = observedSyls[i].keys.contains {
                                        ["fa", "faq", "faeq", "va", "vaq", "vaeq"].contains($0)
                                    }
                                    if !hasLabiodentalA { continue }
                                }
                                let isGrammarRescue = cand.entry.fwTag == "{veq}" || cand.entry.fwTag == "{va}" || cand.entry.text == "伐" || cand.entry.text == "勿" || cand.entry.text == "弗"
                                let maxSingleObsPen = isGrammarRescue ? 3_250 : 2_200
                                guard let obsPen = totalSpanConfusionPenalty(
                                    observed: observedSyls[i..<(i + 1)],
                                    probs: positions[i..<(i + 1)],
                                    targetSyllables: cand.syllables,
                                    requireAnchorInvariance: false
                                ), obsPen <= maxSingleObsPen else { continue }

                                var adjusted = cand.entry
                                adjusted.score += Self.curatedAuthenticityBonus(for: cand.entry, length: 1)
                                let isRaw = rawTradCandidatesPerPos[i].contains(where: { String($0) == cand.entry.text })
                                // 單字保護門檻：語法否定詞（勿／弗）與句末語氣詞交由上下文決定，一般實字單字施加高保護鎖防誤改
                                let singleGuard = isRaw ? 0 : (isGrammarRescue ? 900 : 3_400)
                                let effPen = isRaw ? 0 : (obsPen + singleGuard)

                                if let prev = spanMap[adjusted.text] {
                                    if adjusted.score - effPen > prev.entry.score - prev.observationPenalty {
                                        spanMap[adjusted.text] = SpanArc(
                                            start: i,
                                            length: 1,
                                            entry: adjusted,
                                            observationPenalty: effPen,
                                            matchesRawChars: isRaw
                                        )
                                    }
                                } else {
                                    spanMap[adjusted.text] = SpanArc(
                                        start: i,
                                        length: 1,
                                        entry: adjusted,
                                        observationPenalty: effPen,
                                        matchesRawChars: isRaw
                                    )
                                }
                            }
                        }
                    }
                }

                // 每個跨度保留前 14 條最高淨潛力弧（必保留所有 matchesRawChars 原字弧）
                let rawArcs = spanMap.values.filter(\.matchesRawChars)
                let nonRawArcs = spanMap.values
                    .filter { !$0.matchesRawChars }
                    .sorted { ($0.entry.score - $0.observationPenalty) > ($1.entry.score - $1.observationPenalty) }
                    .prefix(12)
                arcsByStart[i][k] = rawArcs + nonRawArcs
            }
        }

        // 3. 跑兩趟 Viterbi：
        //    (a) 基準原字路徑 `rawPath`（僅允許 `matchesRawChars == true`，但仍享受最佳詞庫切分與上下文加分，公平對決！）
        //    (b) 完整音韻混淆網格束搜尋 `latticePaths`（保留 Top-10 條不同文字路徑以提取最佳解與藍線競爭備選）
        let rawPaths = runLatticeViterbiLocked(
            positions: positions,
            arcsByStart: arcsByStart,
            rawOnly: true,
            beamSize: 3,
            previousContext: previousContext
        )
        let latticePaths = runLatticeViterbiLocked(
            positions: positions,
            arcsByStart: arcsByStart,
            rawOnly: false,
            beamSize: 10,
            previousContext: previousContext
        )

        guard let baselinePath = rawPaths.first else {
            let txt = String(positions.map(\.rawChar))
            return [ASRRescoredSegment(text: txt, rawText: txt)]
        }
        // 4. 對齊 `baselinePath` 與 `latticePaths`，套用三檔決策門檻與正字法／繁簡格式化
        return buildAlignedSegmentsLocked(
            positions: positions,
            baselinePath: baselinePath,
            latticePaths: latticePaths,
            index: index,
            opts: opts,
            previousContext: previousContext,
            autoCorrectThreshold: autoCorrectThreshold,
            blueUnderlineThreshold: blueUnderlineThreshold
        )
    }

    private func runLatticeViterbiLocked(
        positions: [CharSlot],
        arcsByStart: [[Int: [SpanArc]]],
        rawOnly: Bool,
        beamSize: Int,
        previousContext: String?
    ) -> [LatticeBeamPath] {
        let L = positions.count
        let savedTransient = transientComposingContext
        transientComposingContext = previousContext
        defer { transientComposingContext = savedTransient }

        var dp: [[LatticeBeamPath]] = Array(repeating: [], count: L + 1)
        dp[0] = [LatticeBeamPath(score: 0, arcs: [])]

        for i in 0..<L where !dp[i].isEmpty {
            for (k, arcs) in arcsByStart[i] where i + k <= L {
                let candidates = rawOnly ? arcs.filter(\.matchesRawChars) : arcs
                guard !candidates.isEmpty else { continue }
                let isStart = (i == 0)
                let isEnd = (i + k == L)
                let followsPauseOrEnd = isEnd || Self.pauseOrTopicParticles.contains(positions[i + k].rawChar)

                for base in dp[i] {
                    let prevEntry = base.arcs.last?.entry
                    let prevPrevEntry = base.arcs.count >= 2 ? base.arcs[base.arcs.count - 2].entry : nil

                    for arc in candidates {
                        let rawCtxBoost = contextBonus(
                            prev: prevEntry,
                            curr: arc.entry,
                            spanLength: k,
                            isStart: isStart,
                            isEnd: isEnd
                        )
                        let stepScore = base.score + Self.asrArcContribution(
                            arc: arc,
                            rawContextBonus: rawCtxBoost,
                            prev: prevEntry,
                            isEnd: isEnd,
                            followsPauseOrEnd: followsPauseOrEnd,
                            segmentPenalty: segmentPenalty
                        )

                        dp[i + k].append(LatticeBeamPath(
                            score: stepScore,
                            arcs: base.arcs + [arc]
                        ))
                    }
                }

                if dp[i + k].count > beamSize * 2 {
                    dp[i + k] = Self.pruneBeam(dp[i + k], limit: beamSize)
                }
            }
        }

        return Self.pruneBeam(dp[L], limit: beamSize)
    }

    private static func pruneBeam(_ paths: [LatticeBeamPath], limit: Int) -> [LatticeBeamPath] {
        let sorted = paths.sorted { $0.score > $1.score }
        var out: [LatticeBeamPath] = []
        out.reserveCapacity(limit)
        var seen = Set<String>()
        for p in sorted {
            let key = p.arcs.map(\.entry.text).joined(separator: "|")
            if seen.insert(key).inserted {
                out.append(p)
                if out.count >= limit { break }
            }
        }
        return out
    }

    private static let clauseFinalProtectedParticles: Set<Character> = [
        "个", "個", "伐", "𠲎", "否", "哉", "朆", "了", "啦", "啊", "呀", "哇", "呢", "吧",
    ]
    private static let asrDegreeAdverbs: Set<String> = [
        "老", "蠻", "忒", "頂", "頂頂", "太", "挺", "邪氣", "交關", "真", "實在", "非常", "最",
    ]
    private static let evaluativeWuPredicates: Set<String> = [
        "合算", "佮算", "格算", "白相", "鬧猛", "推板", "結棍", "靈光", "適意", "寫意", "便當", "喫力", "要緊",
    ]

    /// 計算單條弧在 ASR 字流網格中的淨貢獻：
    /// 剝離 `NaviLexiconEngine.contextBonus` 為拼音連打設計的 `+5,500*(k-1)` 壓縮段數紅利，
    /// 並對多音節詞補上字長基準折算，杜絕「靠硬湊兩個假雙音節詞白賺段數差而吞併語法邊界」的現象！
    private static func asrArcContribution(
        arc: SpanArc,
        rawContextBonus: Int,
        prev: Entry?,
        isEnd: Bool,
        followsPauseOrEnd: Bool,
        segmentPenalty: Int
    ) -> Int {
        let k = arc.length
        // 1. 移除 contextBonus 內部為拼音連打寫死的 +5,500 * (k - 1) 強壓縮段數紅利；
        // 2. 由於 `entry.score - segmentPenalty` (ln P(w)) 本身已在機率空間按詞歸一化，僅給予溫和的成詞凝聚加成 +2,400 * (k - 1)
        let pureSemanticSyntaxBonus = rawContextBonus - (k >= 2 ? 5_500 * (k - 1) : 0)
        let cohesionBonus = k >= 2 ? 2_400 * (k - 1) : 0
        let slotAdj = asrSyntacticSlotAdjustment(
            prev: prev,
            curr: arc.entry,
            isEnd: isEnd,
            followsPauseOrEnd: followsPauseOrEnd
        )
        return arc.entry.score
            - segmentPenalty
            + cohesionBonus
            - arc.observationPenalty
            + pureSemanticSyntaxBonus
            + slotAdj
    }

    /// 針對語音混淆特有的句法槽位約束（防止句末助詞「伐」竄入句中，強化否定詞「勿／弗」、程度副詞「頂／頂頂 + 合算」與「基本 + 浪向呢」方位構式）。
    private static func asrSyntacticSlotAdjustment(
        prev: Entry?,
        curr: Entry,
        isEnd: Bool,
        followsPauseOrEnd: Bool
    ) -> Int {
        var adj = 0
        let clauseFinalOnly: Set<String> = ["伐", "𠲎", "朆", "哉"]
        if !isEnd, clauseFinalOnly.contains(curr.text) {
            adj -= 6_500
        }
        if let prev, (prev.fwTag == "{veq}" || prev.text == "勿" || prev.text == "弗") {
            if commonPredicates.contains(curr.text) || transitivePredicates.contains(curr.text) {
                adj += 4_800
            }
        }
        if let prev, asrDegreeAdverbs.contains(prev.text) {
            if evaluativeWuPredicates.contains(curr.text) || isLexicalVariantTag(curr.fwTag) {
                adj += 4_200
            }
        }
        // 滬語雙音節範圍／處所名詞 + 方位詞 `{laon shian}`（如「基本浪向呢，」被 ASR 轉寫為「基本上講呢，」；若後接賓語如「基本上講上海閒話」則不觸發）
        if curr.fwTag == "{laon shian}", followsPauseOrEnd, let prev,
           prev.text.count >= 2, !isGrammaticalFunctionTag(prev.fwTag) {
            adj += asrScopeNounsForLaonShian.contains(prev.text) ? 5_600 : 3_600
        }
        if isEnd, (curr.text == "个" || curr.text == "個"), curr.reading == "gheq" {
            adj += 1_400
        }
        return adj
    }

    private func evaluateArcSequenceScoreLocked(arcs: [SpanArc], positions: [CharSlot], previousContext: String?) -> Int {
        let L = positions.count
        let savedTransient = transientComposingContext
        transientComposingContext = previousContext
        defer { transientComposingContext = savedTransient }

        var score = 0
        for (idx, arc) in arcs.enumerated() {
            let prev = idx >= 1 ? arcs[idx - 1].entry : nil
            let prevPrev = idx >= 2 ? arcs[idx - 2].entry : nil
            let isStart = (arc.start == 0)
            let isEnd = (arc.start + arc.length == L)
            let followsPauseOrEnd = isEnd || Self.pauseOrTopicParticles.contains(positions[arc.start + arc.length].rawChar)
            let rawCtx = contextBonus(
                prev: prev,
                curr: arc.entry,
                spanLength: arc.length,
                isStart: isStart,
                isEnd: isEnd
            )

            score += Self.asrArcContribution(
                arc: arc,
                rawContextBonus: rawCtx,
                prev: prev,
                isEnd: isEnd,
                followsPauseOrEnd: followsPauseOrEnd,
                segmentPenalty: segmentPenalty
            )
        }
        return score
    }

    private func buildAlignedSegmentsLocked(
        positions: [CharSlot],
        baselinePath: LatticeBeamPath,
        latticePaths: [LatticeBeamPath],
        index: ASRConfusionIndex,
        opts: EngineOptions,
        previousContext: String?,
        autoCorrectThreshold: Int,
        blueUnderlineThreshold: Int
    ) -> [ASRRescoredSegment] {
        let L = positions.count
        let topPath = latticePaths.first ?? baselinePath

        var baseBounds = Set<Int>([0, L])
        for a in baselinePath.arcs { baseBounds.insert(a.start); baseBounds.insert(a.start + a.length) }
        var topBounds = Set<Int>([0, L])
        for a in topPath.arcs { topBounds.insert(a.start); topBounds.insert(a.start + a.length) }

        let commonBounds = baseBounds.intersection(topBounds).sorted()
        var resultSegments: [ASRRescoredSegment] = []

        for bIdx in 0..<(commonBounds.count - 1) {
            let segStart = commonBounds[bIdx]
            let segEnd = commonBounds[bIdx + 1]
            let rawCharsStr = String(positions[segStart..<segEnd].map(\.rawChar))

            let baseSubArcs = baselinePath.arcs.filter { $0.start >= segStart && ($0.start + $0.length) <= segEnd }
            let topSubArcs = topPath.arcs.filter { $0.start >= segStart && ($0.start + $0.length) <= segEnd }
            let prefixArcs = topPath.arcs.filter { ($0.start + $0.length) <= segStart }
            let suffixArcs = topPath.arcs.filter { $0.start >= segEnd }

            let baseTrad = baseSubArcs.map(\.entry.text).joined()
            let topTrad = topSubArcs.map(\.entry.text).joined()

            // 反事實局部邊際收益（固定前後最佳上下文 `prefixArcs` + `suffixArcs`，單獨對比該區間各候選解的真實貢獻！）
            let splicedBaselineScore = evaluateArcSequenceScoreLocked(
                arcs: prefixArcs + baseSubArcs + suffixArcs,
                positions: positions,
                previousContext: previousContext
            )

            var spanBestScoreByTrad: [String: (score: Int, reading: String, fwTag: String?, arcs: [SpanArc])] = [:]
            spanBestScoreByTrad[baseTrad] = (
                score: splicedBaselineScore,
                reading: baseSubArcs.map(\.entry.reading).joined(separator: " "),
                fwTag: baseSubArcs.count == 1 ? baseSubArcs[0].entry.fwTag : nil,
                arcs: baseSubArcs
            )

            for path in latticePaths {
                let sub = path.arcs.filter { $0.start >= segStart && ($0.start + $0.length) <= segEnd }
                let covered = sub.reduce(0) { $0 + $1.length }
                guard covered == (segEnd - segStart),
                      sub.first?.start == segStart else { continue }
                let tText = sub.map(\.entry.text).joined()
                let tRead = sub.map(\.entry.reading).joined(separator: " ")
                let tTag = sub.count == 1 ? sub[0].entry.fwTag : nil
                let splicedScore = (tText == topTrad)
                    ? topPath.score
                    : evaluateArcSequenceScoreLocked(arcs: prefixArcs + sub + suffixArcs, positions: positions, previousContext: previousContext)

                if let prev = spanBestScoreByTrad[tText] {
                    if splicedScore > prev.score {
                        spanBestScoreByTrad[tText] = (splicedScore, tRead, tTag, sub)
                    }
                } else {
                    spanBestScoreByTrad[tText] = (splicedScore, tRead, tTag, sub)
                }
            }

            let baseScoreForSpan = splicedBaselineScore
            let topScoreForSpan = spanBestScoreByTrad[topTrad]?.score ?? topPath.score
            let localGain = topTrad != baseTrad ? (topScoreForSpan - baseScoreForSpan) : 0

            let formattedRaw = formatRescoredOutputLocked(
                tradText: baseTrad,
                rawFallback: rawCharsStr,
                preserveRawChoice: true,
                opts: opts
            )
            let formattedTop = formatArcSequenceLocked(
                arcs: spanBestScoreByTrad[topTrad]?.arcs ?? topSubArcs,
                fallbackTrad: topTrad,
                opts: opts
            )

            // 收集該區間的替代項（依優先序：Navi 上下文更優詞 > 同音異寫組 `[tag]` > ASR Top-3 詞庫詞）
            let chosenText: String
            let chosenReading: String?
            let chosenTag: String?
            var autoCorrected = false
            var alternatives: [ASRSegmentAlternative] = []
            var seenDisplay = Set<String>()

            if formattedTop != formattedRaw && localGain >= autoCorrectThreshold {
                // 檔位 1：明顯更優解 → 自動替換上屏，同時畫藍線並把模型原字放入備選供一鍵退回！
                chosenText = formattedTop
                chosenReading = spanBestScoreByTrad[topTrad]?.reading
                chosenTag = spanBestScoreByTrad[topTrad]?.fwTag
                autoCorrected = true
                seenDisplay.insert(chosenText)

                alternatives.append(ASRSegmentAlternative(
                    text: formattedRaw,
                    source: "asr_raw",
                    scoreDelta: -localGain,
                    reading: spanBestScoreByTrad[baseTrad]?.reading
                ))
                seenDisplay.insert(formattedRaw)
            } else {
                // 檔位 2 / 3：保留原字（套用用戶繁簡）
                chosenText = formattedRaw
                chosenReading = spanBestScoreByTrad[baseTrad]?.reading
                chosenTag = spanBestScoreByTrad[baseTrad]?.fwTag
                seenDisplay.insert(chosenText)

                // 若 Navi 引擎找到合理競爭解（localGain >= blueUnderlineThreshold），排在藍線備選第 1 位！
                let sortedContenders = spanBestScoreByTrad
                    .filter { $0.key != baseTrad && ($0.value.score - baseScoreForSpan) >= blueUnderlineThreshold }
                    .sorted { $0.value.score > $1.value.score }

                for (candTrad, info) in sortedContenders.prefix(3) {
                    let disp = formatArcSequenceLocked(arcs: info.arcs, fallbackTrad: candTrad, opts: opts)
                    if seenDisplay.insert(disp).inserted {
                        alternatives.append(ASRSegmentAlternative(
                            text: disp,
                            source: "navi_context",
                            scoreDelta: info.score - baseScoreForSpan,
                            reading: info.reading
                        ))
                    }
                }
            }

            // 附加 `[tag]` 詞彙異寫與雙字以上 `{tag}` 滬語正字法異寫備選（如 合算／佮算／格算、白相／薄相／孛相、閒話／言話、辣海／勒海、搿個／箇個）
            if let tag = chosenTag,
               (tag.hasPrefix("[") || tag.hasPrefix("{")),
               let variants = index.lexicalVariantsByTag[tag],
               variants.count >= 2 {
                for vTrad in variants {
                    let disp = opts.script == .simplified ? converter.toSimplified(vTrad) : vTrad
                    if seenDisplay.insert(disp).inserted {
                        alternatives.append(ASRSegmentAlternative(
                            text: disp,
                            source: "wu_variant",
                            scoreDelta: 0,
                            reading: chosenReading
                        ))
                    }
                }
            }

            // 附加低置信度／雲端即時串流 stash 猶豫改字之詞庫合法備選（`asr_top`）
            let activeBaseTrad = autoCorrected ? topTrad : baseTrad
            appendHesitatedSlotAlternativesLocked(
                baseTrad: activeBaseTrad,
                segStart: segStart,
                segEnd: segEnd,
                positions: positions,
                index: index,
                opts: opts,
                seenDisplay: &seenDisplay,
                into: &alternatives
            )

            let isUncertain = autoCorrected || !alternatives.isEmpty
            if !isUncertain && baseSubArcs.count > 1 {
                // 若被拒絕的跨詞假設未通過門檻，還原為基準路徑的乾淨詞界（絕不殘留「頂搿」「算個」等假黏連塊），同時保留各子詞自身的滬語異寫與猶豫備選
                for subArc in baseSubArcs {
                    let subStart = subArc.start
                    let subEnd = subArc.start + subArc.length
                    let subRaw = String(positions[subStart..<subEnd].map(\.rawChar))
                    let subDisp = formatRescoredOutputLocked(
                        tradText: subArc.entry.text,
                        rawFallback: subRaw,
                        preserveRawChoice: true,
                        opts: opts
                    )
                    var subAlts: [ASRSegmentAlternative] = []
                    var subSeen: Set<String> = [subDisp]
                    if let subTag = subArc.entry.fwTag,
                       (subTag.hasPrefix("[") || subTag.hasPrefix("{")),
                       let subVariants = index.lexicalVariantsByTag[subTag],
                       subVariants.count >= 2 {
                        for vTrad in subVariants {
                            let vDisp = opts.script == .simplified ? converter.toSimplified(vTrad) : vTrad
                            if subSeen.insert(vDisp).inserted {
                                subAlts.append(ASRSegmentAlternative(
                                    text: vDisp,
                                    source: "wu_variant",
                                    scoreDelta: 0,
                                    reading: subArc.entry.reading
                                ))
                            }
                        }
                    }
                    appendHesitatedSlotAlternativesLocked(
                        baseTrad: subArc.entry.text,
                        segStart: subStart,
                        segEnd: subEnd,
                        positions: positions,
                        index: index,
                        opts: opts,
                        seenDisplay: &subSeen,
                        into: &subAlts
                    )
                    resultSegments.append(ASRRescoredSegment(
                        text: subDisp,
                        rawText: subRaw,
                        reading: subArc.entry.reading,
                        isPunctuation: false,
                        uncertain: !subAlts.isEmpty,
                        autoCorrected: false,
                        scoreGain: 0,
                        alternatives: Array(subAlts.prefix(4))
                    ))
                }
            } else {
                resultSegments.append(ASRRescoredSegment(
                    text: chosenText,
                    rawText: rawCharsStr,
                    reading: chosenReading,
                    isPunctuation: false,
                    uncertain: isUncertain,
                    autoCorrected: autoCorrected,
                    scoreGain: localGain,
                    alternatives: Array(alternatives.prefix(4))
                ))
            }
        }

        return resultSegments
    }

    private func appendHesitatedSlotAlternativesLocked(
        baseTrad: String,
        segStart: Int,
        segEnd: Int,
        positions: [CharSlot],
        index: ASRConfusionIndex,
        opts: EngineOptions,
        seenDisplay: inout Set<String>,
        into alternatives: inout [ASRSegmentAlternative]
    ) {
        let baseChars = Array(baseTrad)
        let spanLen = segEnd - segStart
        guard baseChars.count == spanLen, spanLen >= 1 else { return }

        for offset in 0..<spanLen {
            let slot = positions[segStart + offset]
            guard slot.prob < 0.72, !slot.altChars.isEmpty else { continue }
            for (altCh, priorPen) in slot.altChars {
                for candTradCh in index.candidateTradChars(for: altCh) {
                    var mutated = baseChars
                    mutated[offset] = candTradCh
                    let mutatedTrad = String(mutated)
                    if spanLen >= 2 {
                        guard let exact = index.lookupExactWord(mutatedTrad, db: db) else { continue }
                        let disp = opts.script == .simplified ? converter.toSimplified(exact.entry.text) : exact.entry.text
                        if seenDisplay.insert(disp).inserted {
                            alternatives.append(ASRSegmentAlternative(
                                text: disp,
                                source: "asr_top",
                                scoreDelta: -priorPen,
                                reading: exact.entry.reading
                            ))
                        }
                    } else if let topReading = index.charReadings[candTradCh]?.first,
                              topReading.score >= 7_600 {
                        let disp = opts.script == .simplified ? converter.toSimplified(mutatedTrad) : mutatedTrad
                        if seenDisplay.insert(disp).inserted {
                            alternatives.append(ASRSegmentAlternative(
                                text: disp,
                                source: "asr_top",
                                scoreDelta: -priorPen,
                                reading: topReading.syllable
                            ))
                        }
                    }
                }
            }
        }
    }

    private func formatRescoredOutputLocked(
        tradText: String,
        rawFallback: String,
        preserveRawChoice: Bool,
        opts: EngineOptions
    ) -> String {
        let base: String
        if preserveRawChoice {
            // 原字未觸發自動改寫時，尊重原字用詞，僅對齊當前繁簡輸出設定
            base = opts.script == .simplified ? converter.toSimplified(rawFallback) : tradText
            return base
        }
        // 自動糾正或推薦詞：自動套用用戶設定的 `{...}` 正字法偏好與繁簡字形！
        let ortho = resolvePreferredFunctionWords(in: tradText, opts: opts)
        return opts.script == .simplified ? converter.toSimplified(ortho) : ortho
    }

    private func rescoreMandarinPassLocked(units: [ASRObservedUnit], opts: EngineOptions) -> [ASRRescoredSegment] {
        func formatScript(_ s: String) -> String {
            if opts.script == .simplified {
                return converter.toSimplified(s)
            }
            return s.applyingTransform(StringTransform("Hans-Hant"), reverse: false) ?? s
        }
        return units.compactMap { u in
            guard !u.text.isEmpty else { return nil }
            let isPunct = u.text.allSatisfy { Self.punctuationSet.contains($0) }
            let disp = isPunct ? u.text : formatScript(u.text)
            if isPunct {
                return ASRRescoredSegment(text: disp, rawText: u.text, isPunctuation: true)
            }
            var alts: [ASRSegmentAlternative] = []
            var seen: Set<String> = [disp]
            let p0 = max(0.01, u.prob)
            for a in u.alternatives where !a.text.isEmpty {
                // 普通話模式下僅在模型自身猶豫（p0 < 0.72 且次選比值 >= 0.28）時畫藍線提供近音備選
                guard p0 < 0.72, a.prob / p0 >= 0.28 else { continue }
                let aDisp = formatScript(a.text)
                guard !aDisp.allSatisfy({ Self.punctuationSet.contains($0) }),
                      seen.insert(aDisp).inserted else { continue }
                alts.append(ASRSegmentAlternative(
                    text: aDisp,
                    source: "asr_top",
                    scoreDelta: Int((1000.0 * log(max(0.01, a.prob / p0))).rounded())
                ))
                if alts.count >= 3 { break }
            }
            return ASRRescoredSegment(
                text: disp,
                rawText: u.text,
                isPunctuation: false,
                uncertain: !alts.isEmpty,
                autoCorrected: false,
                scoreGain: 0,
                alternatives: alts
            )
        }
    }

    private func formatArcSequenceLocked(arcs: [SpanArc], fallbackTrad: String, opts: EngineOptions) -> String {
        guard !arcs.isEmpty else {
            return formatRescoredOutputLocked(tradText: fallbackTrad, rawFallback: fallbackTrad, preserveRawChoice: false, opts: opts)
        }
        return arcs.map { arc in
            formatRescoredOutputLocked(tradText: arc.entry.text, rawFallback: arc.entry.text, preserveRawChoice: false, opts: opts)
        }.joined()
    }

    private static func preservesProtectedWuChars(
        entryText: String,
        positionsSlice: ArraySlice<CharSlot>,
        rawTradsSlice: ArraySlice<Set<Character>>
    ) -> Bool {
        let targetChars = Array(entryText)
        guard targetChars.count == positionsSlice.count else { return false }
        for (offset, targetCh) in targetChars.enumerated() {
            let rawCh = positionsSlice[positionsSlice.startIndex + offset].rawChar
            if protectedWuRawChars.contains(rawCh) {
                let allowedTrads = rawTradsSlice[rawTradsSlice.startIndex + offset]
                if !allowedTrads.contains(targetCh) {
                    return false
                }
            }
        }
        return true
    }

    private static func curatedAuthenticityBonus(for entry: Entry, length: Int) -> Int {
        // 對所有滬語核心來源（extra / manual / fw / zaonhe / suwu）給予一致加成，嚴格保留 lexical_variants.tsv 的預設主次序（如 合算 8462 > 佮算 8162 > 格算 7862）
        switch entry.source {
        case "extra", "manual", "fw", "zaonhe", "suwu":
            return 1_000 * length
        default:
            return 0
        }
    }

    private static func matchesRawSpan(entryText: String, rawTrads: ArraySlice<Set<Character>>) -> Bool {
        let chars = Array(entryText)
        guard chars.count == rawTrads.count else { return false }
        for (offset, ch) in chars.enumerated() {
            if !rawTrads[rawTrads.startIndex + offset].contains(ch) {
                return false
            }
        }
        return true
    }

    private func enumerateTradCombinations(_ sets: ArraySlice<Set<Character>>, limit: Int) -> [String] {
        var results = [""]
        for s in sets {
            var next: [String] = []
            for prefix in results {
                for ch in s.prefix(3) {
                    next.append(prefix + String(ch))
                    if next.count >= limit { break }
                }
                if next.count >= limit { break }
            }
            results = next
        }
        return results
    }

    private func enumeratePlaceSkeletons(_ slice: ArraySlice<[String: (pen: Int, isPrimaryTop1: Bool)]>) -> Set<String> {
        var prefixes: [String] = [""]
        for posMap in slice {
            var chars = Set<Character>()
            let topSyls = posMap.sorted { $0.value.pen < $1.value.pen }.prefix(4)
            for (syl, _) in topSyls {
                for pc in ASRPhoneticConfusion.neighborPlaceCodes(for: syl) {
                    chars.insert(pc)
                }
            }
            var next: [String] = []
            for p in prefixes {
                for c in chars {
                    next.append(p + String(c))
                    if next.count >= 24 { break }
                }
                if next.count >= 24 { break }
            }
            prefixes = next
        }
        return Set(prefixes)
    }

    private func totalSpanConfusionPenalty(
        observed: ArraySlice<[String: (pen: Int, isPrimaryTop1: Bool)]>,
        probs: ArraySlice<CharSlot>,
        targetSyllables: [String],
        requireAnchorInvariance: Bool
    ) -> Int? {
        let k = targetSyllables.count
        guard observed.count == k else { return nil }
        var total = 0
        var anchorCount = 0
        var mutatedPositions = 0

        for (offset, dstSyl) in targetSyllables.enumerated() {
            let posMap = observed[observed.startIndex + offset]
            let slotProb = probs[probs.startIndex + offset].prob
            var bestPosPen: Int?
            var bestIsAnchor = false

            for (srcSyl, info) in posMap {
                if let phonPen = ASRPhoneticConfusion.syllablePenalty(from: srcSyl, to: dstSyl) {
                    let confAnchor = (phonPen > 0 && info.pen == 0 && slotProb >= 0.88) ? 450 : 0
                    let combined = info.pen + phonPen + confAnchor
                    let isAnchor = info.isPrimaryTop1 && phonPen <= 250
                    if bestPosPen == nil || combined < bestPosPen! || (combined == bestPosPen! && isAnchor && !bestIsAnchor) {
                        bestPosPen = combined
                        bestIsAnchor = isAnchor
                    }
                }
            }
            guard let matchedPen = bestPosPen else { return nil }
            total += matchedPen
            if bestIsAnchor {
                anchorCount += 1
            } else {
                mutatedPositions += 1
            }
        }

        // 錨點守恆鐵律：多字混淆詞最多只允許 1 個音節發生顯著變異（其餘 k-1 個音節必須是 ASR Top-1 原字錨點）！
        if requireAnchorInvariance && k >= 2 {
            if mutatedPositions > 1 || anchorCount < (k - 1) {
                return nil
            }
        }

        return total
    }
}
