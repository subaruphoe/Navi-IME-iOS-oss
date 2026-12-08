import Foundation

/// 九鍵（T9）專用 SQLite 唯讀連線與字典索引（延遲於首次進入九鍵模式時載入，收起鍵盤時自動釋放頁快取）。
final class T9DatabaseState: @unchecked Sendable {
    let db: SQLiteDatabase
    let syllableVocab: [String]
    let pinyinVocab: [String]
    let fwTagById: [Int: String]
    let domainById: [Int: String]

    init(url: URL) throws {
        let database = try SQLiteDatabase(readOnly: url)
        var maxSylId = -1
        var rawSyls: [(Int, String)] = []
        rawSyls.reserveCapacity(520)
        try database.query("SELECT id, text FROM t9_syllable") { row in
            let id = row.int(0)
            if id > maxSylId { maxSylId = id }
            rawSyls.append((id, row.string(1)))
        }
        var vocab = Array(repeating: "", count: max(0, maxSylId + 1))
        for (id, text) in rawSyls where id >= 0 && id < vocab.count {
            vocab[id] = text
        }

        var maxPyId = -1
        var rawPys: [(Int, String)] = []
        try? database.query("SELECT id, text FROM t9_py_syllable") { row in
            let id = row.int(0)
            if id > maxPyId { maxPyId = id }
            rawPys.append((id, row.string(1)))
        }
        var pyVocab = Array(repeating: "", count: max(0, maxPyId + 1))
        for (id, text) in rawPys where id >= 0 && id < pyVocab.count {
            pyVocab[id] = text
        }

        var fwMap: [Int: String] = [:]
        try database.query("SELECT id, tag FROM t9_fw_tag") { row in
            fwMap[row.int(0)] = row.string(1)
        }

        var domMap: [Int: String] = [:]
        try database.query("SELECT id, name FROM t9_domain") { row in
            domMap[row.int(0)] = row.string(1)
        }

        self.db = database
        self.syllableVocab = vocab
        self.pinyinVocab = pyVocab
        self.fwTagById = fwMap
        self.domainById = domMap
    }
}

/// 依當前引擎音系設定（學堂／協會／錢拼、分尖團、口音、入聲韻尾、簡打）預計算的九鍵映射索引。
struct T9PhonologyIndex: Sendable {
    var scheme: RomanizationScheme = .wugniu
    var toneKeyEnabled: Bool = false
    /// 九鍵數字串 → 合法輸入音節列表（依單字最高詞頻降序）。
    var digitsToInputSyllables: [String: [String]] = [:]
    /// 九鍵數字串 → 對應底層規範音節集合。
    var digitsToDbSyllables: [String: Set<String>] = [:]
    /// 單音節九鍵數字串 → 對應 `t9_entry.k_wugniu` 使用的粗折疊九鍵數字串列表。
    var digitsToCoarseT9: [String: [String]] = [:]
    /// 九鍵數字串（1..3 位） → 合法單打聲母列表（依最高詞頻降序）。
    var initialDigitsToInitials: [String: [String]] = [:]
    /// 九鍵數字前綴（1..5 位） → 所有具合法匹配前綴的底層規範音節集合（1 位時已排除脣音擴展別名）。
    var prefixDigitsToDbSyllables: [String: Set<String>] = [:]
    /// 九鍵數字前綴 → 最具代表性的輸入前綴字串（供主線程無鎖 `fastPreeditDisplay` 即時渲染）。
    var prefixDigitsToBestDisplay: [String: String] = [:]
    /// 單音節九鍵數字串對應的單字最高詞頻（用於判斷如 `"66"` 是否僅命中生僻音節而需補充前綴擴展）。
    var digitsTopSingleScore: [String: Int] = [:]

    static let empty = T9PhonologyIndex()
}

extension NaviLexiconEngine {
    private static let yinpingNasalAliasSet: Set<String> = Set(Wugniu.yinpingNasalAliases.map(\.yinping))

    static func buildT9PhonologyIndex(
        options: EngineOptions,
        acceptableInputsCache: [String: Set<String>],
        initialToDbSyllables: [String: Set<String>],
        initials: Set<String>,
        dbSyllableTopScore: [String: Int]
    ) -> T9PhonologyIndex {
        let scheme = options.scheme
        let shorthand = options.usesAffricateShorthand

        var labialAliasPairs = Set<String>()
        if options.accent.labialVW {
            var plainAccent = options.accent
            plainAccent.labialVW = false
            for (dbSyl, accepted) in acceptableInputsCache {
                var base = Wugniu.acceptableInputs(
                    for: dbSyl,
                    distinguishesTsiedoe: options.distinguishesTsiedoe,
                    accent: plainAccent,
                    scheme: scheme,
                    checkedToneCoda: options.checkedToneCoda,
                    nasalMedialShorthand: options.usesNasalMedialShorthand,
                    palatalNasalShorthand: options.usesPalatalNasalShorthand,
                    allowsSonorantDevoiced: false
                )
                if shorthand { base = Wugniu.applyAffricateShorthand(base) }
                for alias in accepted.subtracting(base) where !Wugniu.isNonStandaloneSonorantDevoiced(alias, scheme: scheme) {
                    labialAliasPairs.insert("\(dbSyl)|\(alias)")
                }
            }
        }

        var inputSylScore: [String: Int] = [:]
        var dToInSet: [String: Set<String>] = [:]
        var dToDb: [String: Set<String>] = [:]
        var pfxToDb: [String: Set<String>] = [:]
        var pfxBest: [String: (text: String, score: Int)] = [:]

        for (dbSyl, accepted) in acceptableInputsCache {
            let dbScore = dbSyllableTopScore[dbSyl] ?? 1000
            for acc in accepted {
                if Wugniu.isNonStandaloneSonorantDevoiced(acc, scheme: scheme) {
                    continue
                }
                if Wugniu.isDisallowedSyllable(
                    acc,
                    distinguishesTsiedoe: options.distinguishesTsiedoe,
                    accent: options.accent,
                    affricateShorthand: shorthand,
                    scheme: scheme,
                    toneKeyEnabled: options.toneKeyEnabled
                ) {
                    continue
                }
                let digits = Wugniu.toT9Digits(acc)
                guard !digits.isEmpty else { continue }
                let adjScore = yinpingNasalAliasSet.contains(acc) ? max(200, dbScore - 8_000) : dbScore
                if adjScore > (inputSylScore[acc] ?? Int.min) {
                    inputSylScore[acc] = adjScore
                }
                dToInSet[digits, default: []].insert(acc)
                dToDb[digits, default: []].insert(dbSyl)

                let isLabialAlias = labialAliasPairs.contains("\(dbSyl)|\(acc)")
                let dChars = Array(digits)
                let accChars = Array(acc)
                let maxPfx = min(dChars.count, 5)
                for len in 1...maxPfx {
                    if len == 1 && isLabialAlias { continue }
                    let pfx = String(dChars[0..<len])
                    pfxToDb[pfx, default: []].insert(dbSyl)
                    if len <= accChars.count {
                        let subAcc = String(accChars[0..<len])
                        if let cur = pfxBest[pfx] {
                            if adjScore > cur.score || (adjScore == cur.score && subAcc < cur.text) {
                                pfxBest[pfx] = (subAcc, adjScore)
                            }
                        } else {
                            pfxBest[pfx] = (subAcc, adjScore)
                        }
                    }
                }
            }
        }

        var dToInSorted: [String: [String]] = [:]
        dToInSorted.reserveCapacity(dToInSet.count)
        var dTopScore: [String: Int] = [:]
        for (digits, sylSet) in dToInSet {
            let sorted = sylSet.sorted { lhs, rhs in
                let sl = inputSylScore[lhs] ?? 0
                let sr = inputSylScore[rhs] ?? 0
                if sl != sr { return sl > sr }
                return lhs < rhs
            }
            dToInSorted[digits] = sorted
            dTopScore[digits] = sorted.first.flatMap { inputSylScore[$0] } ?? 0
        }

        var dToCoarse: [String: [String]] = [:]
        dToCoarse.reserveCapacity(dToDb.count)
        for (digits, dbSet) in dToDb {
            let coarse = Set(dbSet.map { Wugniu.toT9Digits(Wugniu.fuzzySyllable($0)) }).filter { !$0.isEmpty }.sorted()
            dToCoarse[digits] = coarse
        }

        var initDigitsMap: [String: [(String, Int)]] = [:]
        for ini in initials {
            let d = Wugniu.toT9Digits(ini)
            guard !d.isEmpty else { continue }
            let dbSet = initialToDbSyllables[ini] ?? []
            let bestSc = dbSet.compactMap { dbSyllableTopScore[$0] }.max() ?? 500
            initDigitsMap[d, default: []].append((ini, bestSc))
            pfxToDb[d, default: []].formUnion(dbSet)
            if pfxBest[d] == nil {
                pfxBest[d] = (ini, bestSc)
            }
        }
        var initSorted: [String: [String]] = [:]
        for (d, pairs) in initDigitsMap {
            initSorted[d] = pairs.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }.map(\.0)
        }

        var bestDisplay: [String: String] = [:]
        for (pfx, pair) in pfxBest {
            bestDisplay[pfx] = pair.text
        }
        for (digits, list) in dToInSorted {
            if let first = list.first(where: { !yinpingNasalAliasSet.contains($0) }) ?? list.first {
                bestDisplay[digits] = first
            }
        }

        return T9PhonologyIndex(
            scheme: scheme,
            toneKeyEnabled: options.toneKeyEnabled,
            digitsToInputSyllables: dToInputFiltered(dToInSorted),
            digitsToDbSyllables: dToDb,
            digitsToCoarseT9: dToCoarse,
            initialDigitsToInitials: initSorted,
            prefixDigitsToDbSyllables: pfxToDb,
            prefixDigitsToBestDisplay: bestDisplay,
            digitsTopSingleScore: dTopScore
        )
    }

    static func buildMandarinT9PhonologyIndex(
        pinyinSyllables: Set<String>,
        initials: Set<String>,
        syllableTopScore: [String: Int]
    ) -> (index: T9PhonologyIndex, inputToSyls: [String: Set<String>], initialToSyls: [String: Set<String>]) {
        var dToInSet: [String: Set<String>] = [:]
        var dToDb: [String: Set<String>] = [:]
        var pfxToDb: [String: Set<String>] = [:]
        var pfxBest: [String: (text: String, score: Int)] = [:]
        var inToSyls: [String: Set<String>] = [:]
        var initToSyls: [String: Set<String>] = [:]

        for py in pinyinSyllables {
            let digits = Wugniu.toT9Digits(py)
            guard !digits.isEmpty else { continue }
            let sc = syllableTopScore[py] ?? 4_000
            inToSyls[py, default: []].insert(py)
            dToInSet[digits, default: []].insert(py)
            dToDb[digits, default: []].insert(py)

            for ini in initials where py.hasPrefix(ini) {
                initToSyls[ini, default: []].insert(py)
            }

            let dChars = Array(digits)
            let pyChars = Array(py)
            let maxPfx = min(dChars.count, 5)
            for len in 1...maxPfx {
                let pfx = String(dChars[0..<len])
                pfxToDb[pfx, default: []].insert(py)
                if len <= pyChars.count {
                    let subPy = String(pyChars[0..<len])
                    if let cur = pfxBest[pfx] {
                        if sc > cur.score || (sc == cur.score && subPy < cur.text) {
                            pfxBest[pfx] = (subPy, sc)
                        }
                    } else {
                        pfxBest[pfx] = (subPy, sc)
                    }
                }
            }
        }

        var dToInSorted: [String: [String]] = [:]
        var dTopScore: [String: Int] = [:]
        for (digits, sylSet) in dToInSet {
            let sorted = sylSet.sorted { lhs, rhs in
                let sl = syllableTopScore[lhs] ?? 0
                let sr = syllableTopScore[rhs] ?? 0
                if sl != sr { return sl > sr }
                return lhs < rhs
            }
            dToInSorted[digits] = sorted
            dTopScore[digits] = sorted.first.flatMap { syllableTopScore[$0] } ?? 0
        }

        var dToCoarse: [String: [String]] = [:]
        for (digits, _) in dToDb {
            dToCoarse[digits] = [digits]
        }

        var initDigitsMap: [String: [(String, Int)]] = [:]
        for ini in initials {
            let d = Wugniu.toT9Digits(ini)
            guard !d.isEmpty else { continue }
            let sylSet = initToSyls[ini] ?? []
            let bestSc = sylSet.compactMap { syllableTopScore[$0] }.max() ?? 1_000
            initDigitsMap[d, default: []].append((ini, bestSc))
            pfxToDb[d, default: []].formUnion(sylSet)
            if pfxBest[d] == nil {
                pfxBest[d] = (ini, bestSc)
            }
        }
        var initSorted: [String: [String]] = [:]
        for (d, pairs) in initDigitsMap {
            initSorted[d] = pairs.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }.map(\.0)
        }

        var bestDisplay: [String: String] = [:]
        for (pfx, pair) in pfxBest {
            bestDisplay[pfx] = pair.text
        }
        for (digits, list) in dToInSorted {
            if let first = list.first {
                bestDisplay[digits] = first
            }
        }

        let idx = T9PhonologyIndex(
            scheme: .wugniu,
            toneKeyEnabled: false,
            digitsToInputSyllables: dToInSorted,
            digitsToDbSyllables: dToDb,
            digitsToCoarseT9: dToCoarse,
            initialDigitsToInitials: initSorted,
            prefixDigitsToDbSyllables: pfxToDb,
            prefixDigitsToBestDisplay: bestDisplay,
            digitsTopSingleScore: dTopScore
        )
        return (idx, inToSyls, initToSyls)
    }

    private static func dToInputFiltered(_ map: [String: [String]]) -> [String: [String]] {
        map
    }

    // MARK: - T9 Database Lifecycle

    func ensureT9DatabaseLocked() -> T9DatabaseState? {
        if let existing = t9State {
            return existing
        }
        guard let url = t9DatabaseURL, FileManager.default.fileExists(atPath: url.path) else {
            return nil
        }
        let state = try? T9DatabaseState(url: url)
        t9State = state
        return state
    }

    func warmUpT9Locked() {
        guard let state = ensureT9DatabaseLocked() else { return }
        for probe in ["6", "66", "666", "666428"] {
            let key = Wugniu.packT9Key(probe)
            try? state.db.query("SELECT id FROM t9_entry WHERE k_wugniu = ? LIMIT 4", [.int64(key)]) { _ in }
        }
    }

    // MARK: - T9 Input Parsing

    struct T9InputUnit {
        enum Kind: Equatable {
            case alpha(String)
            case digit(Character)
        }
        let kind: Kind
        /// 該單元結束處（含緊隨其後的 `´` 與 `'` 分隔符）在原始 `raw` 陣列中的切分上界。
        let rawEnd: Int
        /// 此單元之後是否存在強制音節邊界（使用者輸入 `'`、`´`，或字母與數字交界）。
        let forcedAfter: Bool
        /// 此單元結尾是否標註了陰平 `´`。
        let tone1After: Bool
        /// 此單元結尾緊隨的 `'` 個數（對齊原生九鍵：連按「分隔」可累積多個 `'` 並原樣顯示於預編輯中）。
        let aposCountAfter: Int
    }

    struct T9ParsedInput {
        let raw: [Character]
        let units: [T9InputUnit]
        let firstDigitChunk: [Character]
        let hasAnyDigits: Bool
        let hasTrailingApostrophe: Bool
        let isPureDigitsWithoutTone: Bool

        init(_ input: String, syllabifier: Syllabifier) {
            let lower = Array(input.lowercased())
            self.raw = lower
            var rawChunks: [(isDigit: Bool, chars: [Character], rawEndPerChar: [Int], aposCount: Int, hasTone1: Bool)] = []

            var i = 0
            while i < lower.count {
                let c = lower[i]
                if ("2"..."9").contains(c) {
                    var digits: [Character] = []
                    var ends: [Int] = []
                    while i < lower.count, ("2"..."9").contains(lower[i]) {
                        digits.append(lower[i])
                        i += 1
                        ends.append(i)
                    }
                    var hasTone = false
                    var aposCount = 0
                    while i < lower.count, (lower[i] == "´" || lower[i] == "'") {
                        if lower[i] == "´" { hasTone = true }
                        if lower[i] == "'" { aposCount += 1 }
                        i += 1
                    }
                    if !ends.isEmpty {
                        ends[ends.count - 1] = i
                    }
                    rawChunks.append((true, digits, ends, aposCount, hasTone))
                } else if ("a"..."z").contains(c) {
                    var letters: [Character] = []
                    var ends: [Int] = []
                    while i < lower.count, ("a"..."z").contains(lower[i]) {
                        letters.append(lower[i])
                        i += 1
                        ends.append(i)
                    }
                    var hasTone = false
                    var aposCount = 0
                    while i < lower.count, (lower[i] == "´" || lower[i] == "'") {
                        if lower[i] == "´" { hasTone = true }
                        if lower[i] == "'" { aposCount += 1 }
                        i += 1
                    }
                    if !ends.isEmpty {
                        ends[ends.count - 1] = i
                    }
                    rawChunks.append((false, letters, ends, aposCount, hasTone))
                } else {
                    i += 1
                }
            }

            var builtUnits: [T9InputUnit] = []
            var firstDigits: [Character] = []
            var seenDigits = false
            var seenAlpha = false
            var seenTone = false
            var seenInternalApos = false

            for (chunkIdx, chunk) in rawChunks.enumerated() {
                let isLastChunk = (chunkIdx == rawChunks.count - 1)
                let hasApos = chunk.aposCount > 0
                if chunk.hasTone1 { seenTone = true }
                if hasApos { seenInternalApos = true }

                if chunk.isDigit {
                    seenDigits = true
                    if firstDigits.isEmpty {
                        firstDigits = chunk.chars
                    }
                    for dIdx in chunk.chars.indices {
                        let isChunkTail = (dIdx == chunk.chars.count - 1)
                        let forced = isChunkTail && (hasApos || chunk.hasTone1 || !isLastChunk)
                        let tone = isChunkTail && chunk.hasTone1
                        builtUnits.append(T9InputUnit(
                            kind: .digit(chunk.chars[dIdx]),
                            rawEnd: chunk.rawEndPerChar[dIdx],
                            forcedAfter: forced,
                            tone1After: tone,
                            aposCountAfter: isChunkTail ? chunk.aposCount : 0
                        ))
                    }
                } else {
                    seenAlpha = true
                    let seg = syllabifier.segment(chunk.chars)
                    if seg.tokens.count <= 1 {
                        let word = String(chunk.chars)
                        let forced = hasApos || chunk.hasTone1 || !isLastChunk
                        builtUnits.append(T9InputUnit(
                            kind: .alpha(word),
                            rawEnd: chunk.rawEndPerChar.last ?? lower.count,
                            forcedAfter: forced,
                            tone1After: chunk.hasTone1,
                            aposCountAfter: chunk.aposCount
                        ))
                    } else {
                        for (tIdx, tok) in seg.tokens.enumerated() {
                            let isTokTail = (tIdx == seg.tokens.count - 1)
                            let endCharIdx = min(chunk.rawEndPerChar.count - 1, max(0, tok.end - 1))
                            let rawEnd = isTokTail ? (chunk.rawEndPerChar.last ?? lower.count) : chunk.rawEndPerChar[endCharIdx]
                            builtUnits.append(T9InputUnit(
                                kind: .alpha(tok.text),
                                rawEnd: rawEnd,
                                forcedAfter: isTokTail && (hasApos || chunk.hasTone1 || !isLastChunk),
                                tone1After: isTokTail && chunk.hasTone1,
                                aposCountAfter: isTokTail ? chunk.aposCount : 0
                            ))
                        }
                    }
                }
            }

            self.units = builtUnits
            self.firstDigitChunk = firstDigits
            self.hasAnyDigits = seenDigits
            self.hasTrailingApostrophe = lower.last == "'"
            self.isPureDigitsWithoutTone = seenDigits && !seenAlpha && !seenTone && !seenInternalApos
        }

        func rawPrefix(upToUnit endUnit: Int) -> String {
            guard endUnit > 0 else { return "" }
            if endUnit >= units.count { return String(raw) }
            let cut = units[endUnit - 1].rawEnd
            return String(raw[0..<min(raw.count, cut)])
        }
    }

    // MARK: - Fast Lock-Free T9 Preedit

    static func fastT9PreeditDisplay(
        for input: String,
        syllabifier: Syllabifier,
        t9Index: T9PhonologyIndex
    ) -> String {
        let parsed = T9ParsedInput(input, syllabifier: syllabifier)
        let uCount = parsed.units.count
        guard uCount > 0 else { return "" }

        var pieces: [(text: String, manualAposCount: Int)] = []
        var idx = 0
        while idx < uCount {
            switch parsed.units[idx].kind {
            case .alpha(let word):
                var disp = word
                if parsed.units[idx].tone1After {
                    disp = Wugniu.applyAcuteAccent(disp, scheme: t9Index.scheme)
                }
                // .alpha 首個 ' 由「選拼音」自動插入，若使用者額外連按「分隔」鍵（aposCountAfter >= 2）則保留多出的 '
                let extraApos = max(0, parsed.units[idx].aposCountAfter - 1)
                pieces.append((disp, extraApos))
                idx += 1

            case .digit:
                var end = idx
                var digits: [Character] = []
                while end < uCount, case .digit(let d) = parsed.units[end].kind {
                    digits.append(d)
                    let stop = parsed.units[end].forcedAfter
                    end += 1
                    if stop { break }
                }
                let segPieces = segmentDigitsFast(digits, t9Index: t9Index)
                for (pIdx, sp) in segPieces.enumerated() {
                    let isLast = (pIdx == segPieces.count - 1)
                    var disp = sp
                    let lastUnit = parsed.units[end - 1]
                    if isLast && lastUnit.tone1After {
                        disp = Wugniu.applyAcuteAccent(disp, scheme: t9Index.scheme)
                    }
                    let aposCnt = isLast ? lastUnit.aposCountAfter : 0
                    pieces.append((disp, aposCnt))
                }
                idx = end
            }
        }

        var out = ""
        for (pIdx, item) in pieces.enumerated() {
            if pIdx > 0 {
                let prevCnt = pieces[pIdx - 1].manualAposCount
                out += prevCnt > 0 ? String(repeating: "'", count: prevCnt) : " "
            }
            out += item.text
        }
        if let lastPiece = pieces.last, lastPiece.manualAposCount > 0 {
            out += String(repeating: "'", count: lastPiece.manualAposCount)
        }
        return out
    }

    private static func segmentDigitsFast(_ digits: [Character], t9Index: T9PhonologyIndex) -> [String] {
        let n = digits.count
        guard n > 0 else { return [] }
        // 最少音節數 + 左側最長優先 DP
        var bestCost = Array(repeating: Int.max / 4, count: n + 1)
        var back: [(prev: Int, text: String)?] = Array(repeating: nil, count: n + 1)
        bestCost[0] = 0

        for i in 0..<n where bestCost[i] < Int.max / 8 {
            let maxLen = min(6, n - i)
            for len in stride(from: maxLen, through: 1, by: -1) {
                let sub = String(digits[i..<(i + len)])
                if let syls = t9Index.digitsToInputSyllables[sub],
                   let top = syls.first(where: { !yinpingNasalAliasSet.contains($0) }) ?? syls.first {
                    let step = (len == 1 && n > 1) ? 14 : 10
                    let cand = bestCost[i] + step
                    if cand < bestCost[i + len] {
                        bestCost[i + len] = cand
                        back[i + len] = (i, top)
                    }
                } else if i + len == n, let pfxDisp = t9Index.prefixDigitsToBestDisplay[sub] {
                    let cand = bestCost[i] + 16
                    if cand < bestCost[n] {
                        bestCost[n] = cand
                        back[n] = (i, pfxDisp)
                    }
                }
            }
            if bestCost[i + 1] >= Int.max / 8 {
                let dStr = String(digits[i])
                let fallback = t9Index.prefixDigitsToBestDisplay[dStr] ?? Wugniu.t9Letters(for: digits[i]).first ?? dStr
                bestCost[i + 1] = bestCost[i] + 22
                back[i + 1] = (i, fallback)
            }
        }

        var result: [String] = []
        var cur = n
        while cur > 0, let step = back[cur] {
            result.append(step.text)
            cur = step.prev
        }
        result.reverse()
        return result
    }

    // MARK: - Top Syllable Strip Options

    private func buildT9SyllableOptions(for digits: [Character], t9Index: T9PhonologyIndex) -> [SyllableOption] {
        guard !digits.isEmpty else { return [] }
        var options: [SyllableOption] = []
        var seen = Set<String>()

        let maxLen = min(digits.count, 6)
        if maxLen >= 2 {
            for len in stride(from: maxLen, through: 2, by: -1) {
                let sub = String(digits[0..<len])
                if let syls = t9Index.digitsToInputSyllables[sub] {
                    for syl in syls {
                        if seen.insert(syl).inserted {
                            options.append(SyllableOption(text: syl, consumedCount: len))
                        }
                    }
                }
                if let inits = t9Index.initialDigitsToInitials[sub] {
                    for ini in inits where seen.insert(ini).inserted {
                        options.append(SyllableOption(text: ini, consumedCount: len))
                    }
                }
            }
        }

        // 末尾固定附上首顆按鍵的鍵面單字母（如按 64 顯示 mi ni ng m n o），支援單聲母鎖定或直接輸入單個英文字母
        for letter in Wugniu.t9Letters(for: digits[0]) where seen.insert(letter).inserted {
            options.append(SyllableOption(text: letter, consumedCount: 1))
        }
        return options
    }

    // MARK: - T9 Core Lookup & Lattice Viterbi

    private enum T9SpanAtom: Equatable {
        case alpha(String)
        case t9Complete(String)
        case t9Prefix(String)

        var cacheToken: String {
            switch self {
            case .alpha(let s): "a:\(s)"
            case .t9Complete(let d): "d:\(d)"
            case .t9Prefix(let d): "p:\(d)"
            }
        }
    }

    private struct T9SyllableEdge {
        let startUnit: Int
        let endUnit: Int
        let atom: T9SpanAtom
        let toneReq: ToneRequirement
    }

    private struct T9LatticeSpan {
        let startUnit: Int
        let endUnit: Int
        let atoms: [T9SpanAtom]
        let toneReqs: [ToneRequirement]
        let penalty: Int
    }

    private struct T9EvaluatedPath {
        var score: Int
        var parts: [Entry]
        var unitEnds: [Int]
    }

    func computeT9(_ input: String, limit: Int) throws -> LookupResult {
        let parsed = T9ParsedInput(input, syllabifier: activeSyllabifier)
        let uCount = parsed.units.count
        guard uCount > 0 else { return LookupResult() }

        let opts = _options
        let t9Index = t9PhonologyIndex
        let fullRaw = String(parsed.raw)
        let syllableOptions = buildT9SyllableOptions(for: parsed.firstDigitChunk, t9Index: t9Index)

        // 若輸入已全部由頂欄鎖定為純拼音字母（不含未鎖定數字），但仍處於九鍵模式：直接走 T9 詞庫確保單字口語度排序一致
        let edgesByStart = buildT9SyllableEdges(parsed: parsed, t9Index: t9Index)
        let spansByStart = buildT9WordSpans(uCount: uCount, edgesByStart: edgesByStart, parsed: parsed, t9Index: t9Index)

        var out: [Candidate] = []
        var seen = Set<String>()
        var triggers: [String] = []
        var primaryLongSentence: [Character]?
        var longSentenceVariants = 0

        func add(_ c: Candidate, trigger: Bool = false) {
            if c.kind == .lexicon, !c.isEmoji, c.matchedInput == fullRaw, c.text.count >= 5 {
                let chars = Array(c.text)
                if let primary = primaryLongSentence {
                    let difference = abs(chars.count - primary.count) + zip(chars, primary).filter { $0 != $1 }.count
                    guard difference >= 2, longSentenceVariants < 1 else { return }
                }
                guard !seen.contains(c.text) else { return }
                if primaryLongSentence == nil { primaryLongSentence = chars } else { longSentenceVariants += 1 }
            }
            if seen.insert(c.text).inserted {
                out.append(c)
                if trigger { triggers.append(c.traditionalText) }
            }
        }

        func makeCandidate(_ e: Entry, matched: String) -> Candidate {
            Candidate(
                text: opts.script == .simplified ? e.simp : e.text,
                traditionalText: e.text,
                reading: Wugniu.displayReading(
                    e.reading,
                    distinguishesTsiedoe: opts.distinguishesTsiedoe,
                    accent: opts.accent,
                    scheme: opts.scheme,
                    checkedToneCoda: opts.checkedToneCoda,
                    text: e.text
                ),
                canonicalReading: e.reading,
                containsFunctionWord: NaviLexiconEngine.isGrammaticalFunctionTag(e.fwTag) || functionWordClusterTexts.contains(e.text),
                matchedInput: matched,
                comment: nil,
                kind: .lexicon,
                isUserMemory: e.source == "user"
            )
        }

        let normSelectionKey: String? = {
            let cleaned = String(parsed.raw.filter { ("a"..."z").contains($0) || ("2"..."9").contains($0) })
            guard !cleaned.isEmpty else { return nil }
            return parsed.hasAnyDigits ? "t9:\(cleaned)" : cleaned
        }()

        // 1. 收集覆蓋整串 0..<uCount 的單一整詞匹配（含自組詞、精確音節整詞、末尾未完前綴整詞）
        let fullSpans = spansByStart[0].filter { $0.endUnit == uCount }
        var exactFullEntries: [Entry] = []
        var exactSeen = Set<String>()
        for sp in fullSpans {
            let fetchCap = sp.atoms.count == 1 ? max(limit, 256) : 24
            let hits = try t9Words(
                forAtoms: sp.atoms,
                toneReqs: sp.toneReqs,
                isSingleUnitInput: uCount == 1,
                limit: fetchCap,
                selectionKey: sp.penalty == 0 ? normSelectionKey : nil
            )
            for var item in hits {
                item.score -= sp.penalty
                if exactSeen.insert(item.text).inserted {
                    exactFullEntries.append(item)
                }
            }
        }
        if exactFullEntries.count > 1 && fullSpans.count > 1 {
            exactFullEntries.sort { $0.score > $1.score }
        }

        // 2. 直接在單元格（Unit Lattice）上執行上下文感知整句 Viterbi（自動消解入聲韻尾 -q=7 等跨音節切分歧義）
        let latticePaths = try evaluateT9LatticeViterbi(
            uCount: uCount,
            spansByStart: spansByStart,
            isSingleUnitInput: uCount == 1
        )

        // 3. 2~5 鍵九鍵首字母簡拼（如 94「上海」、64「儂好」、99「謝謝」）
        let rawAcronymEntries: [Entry] = if parsed.isPureDigitsWithoutTone && (2...5).contains(uCount) {
            try t9AcronymWords(digits: parsed.firstDigitChunk, limit: 16)
        } else {
            []
        }
        let acronymEntries: [Entry] = if !rawAcronymEntries.isEmpty, let selKey = normSelectionKey {
            applyMemoryAndContext(rawAcronymEntries, inputKey: selKey, allowSelectionBoost: true)
        } else {
            rawAcronymEntries
        }

        // 4. 決定首選與組裝整串候選（僅長度 >= 2 的實質音節計入多音節成詞加成，防止單鍵碎裂詞膨脹）
        let t9SelectionBoosts = normSelectionKey.map { memory.selectionPreferenceBoosts(for: $0) } ?? [:]
        let headExactSelBoost: Int = if !t9SelectionBoosts.isEmpty,
                                        let topE = exactFullEntries.first,
                                        let target = selectionPreferenceTargetLocked(text: topE.text, reading: topE.reading, explicitTag: topE.fwTag) {
            t9SelectionBoosts[target] ?? 0
        } else {
            0
        }
        let bestExactScore: Int = {
            guard let topE = exactFullEntries.first else { return Int.min / 4 }
            let substantialSyls = topE.reading.split(separator: " ").filter { $0.count >= 2 }.count
            return topE.score - segmentPenalty + 5_500 * max(0, substantialSyls - 1)
        }()

        var sentenceCandidates: [(cand: Candidate, path: T9EvaluatedPath, totalScore: Int, selBoost: Int)] = []
        for path in latticePaths where path.parts.count >= 2 {
            let text = path.parts.map { opts.script == .simplified ? $0.simp : $0.text }.joined()
            let trad = path.parts.map(\.text).joined()
            let canonReading = path.parts.map(\.reading).joined(separator: " ")
            let dispReading = Wugniu.displayReading(
                canonReading,
                distinguishesTsiedoe: opts.distinguishesTsiedoe,
                accent: opts.accent,
                scheme: opts.scheme,
                checkedToneCoda: opts.checkedToneCoda,
                text: trad
            )
            let hasFW = path.parts.contains { NaviLexiconEngine.isGrammaticalFunctionTag($0.fwTag) || functionWordClusterTexts.contains($0.text) }
            let sb: Int = if !t9SelectionBoosts.isEmpty,
                             let target = selectionPreferenceTargetLocked(text: trad, reading: canonReading, explicitTag: nil) {
                t9SelectionBoosts[target] ?? 0
            } else {
                0
            }
            let cand = Candidate(
                text: text,
                traditionalText: trad,
                reading: dispReading,
                canonicalReading: canonReading,
                containsFunctionWord: hasFW,
                matchedInput: fullRaw,
                kind: .lexicon,
                isUserMemory: path.parts.count == 1 && path.parts[0].source == "user"
            )
            sentenceCandidates.append((cand, path, path.score + sb, sb))
        }
        if sentenceCandidates.contains(where: { $0.selBoost != 0 }) {
            sentenceCandidates.sort { $0.totalScore > $1.totalScore }
        }
        let bestPath = sentenceCandidates.first?.path ?? latticePaths.first
        let bestPathScore = sentenceCandidates.first?.totalScore ?? bestPath?.score ?? (Int.min / 4)
        let topSentSelBoost = sentenceCandidates.first?.selBoost ?? 0

        let keepsAllSingleSyllableMatches = uCount <= 5 || fullSpans.contains { $0.atoms.count == 1 }
        let pathBeatsExact = (bestPath != nil && bestPath!.parts.count >= 2 && bestPathScore > bestExactScore + 400)
            || (topSentSelBoost >= 3_700 && headExactSelBoost == 0)
        if pathBeatsExact {
            for (i, sc) in sentenceCandidates.enumerated() {
                add(sc.cand, trigger: i == 0 || (i < 3 && sc.cand.traditionalText.contains("不")))
            }
            let exactCap = keepsAllSingleSyllableMatches ? exactFullEntries.count : 16
            for (i, e) in exactFullEntries.prefix(exactCap).enumerated() {
                add(makeCandidate(e, matched: fullRaw), trigger: i < 2)
            }
        } else if !exactFullEntries.isEmpty {
            let exactCap = keepsAllSingleSyllableMatches ? exactFullEntries.count : 16
            for (i, e) in exactFullEntries.prefix(exactCap).enumerated() {
                add(makeCandidate(e, matched: fullRaw), trigger: i < 3)
            }
            for (i, sc) in sentenceCandidates.enumerated() {
                add(sc.cand, trigger: i < 2 && sc.cand.traditionalText.contains("不"))
            }
        } else {
            for (i, sc) in sentenceCandidates.enumerated() {
                add(sc.cand, trigger: i == 0 || (i < 3 && sc.cand.traditionalText.contains("不")))
            }
        }

        // 插入高頻首字母簡拼候選：若無任何全音節整詞／整句則置頂；否則前 4 條緊隨前 3 個全音節候選之後，其餘排在整串候選末尾
        if !acronymEntries.isEmpty {
            if out.isEmpty {
                for (i, ac) in acronymEntries.enumerated() {
                    add(makeCandidate(ac, matched: fullRaw), trigger: i == 0)
                }
            } else {
                var headAcronyms: [Candidate] = []
                var tailAcronyms: [Candidate] = []
                for ac in acronymEntries where !seen.contains(opts.script == .simplified ? ac.simp : ac.text) {
                    let c = makeCandidate(ac, matched: fullRaw)
                    if seen.insert(c.text).inserted {
                        if headAcronyms.count < 8 {
                            headAcronyms.append(c)
                        } else {
                            tailAcronyms.append(c)
                        }
                    }
                }
                if !headAcronyms.isEmpty {
                    let insertIdx = min(4, out.count)
                    out.insert(contentsOf: headAcronyms, at: insertIdx)
                }
                out.append(contentsOf: tailAcronyms)
            }
        }

        // 5. 分段選詞前綴候選（優先沿最佳整句切分邊界提供前綴詞，再補首段高頻多音節／單音節前綴供逐段揀選）
        if uCount >= 2 {
            if let winningPath = bestPath, winningPath.parts.count >= 2 {
                var accParts: [Entry] = []
                for (idx, part) in winningPath.parts.dropLast().enumerated() {
                    accParts.append(part)
                    let endU = winningPath.unitEnds[idx]
                    guard endU > 0, endU < uCount else { continue }
                    let matched = parsed.rawPrefix(upToUnit: endU)
                    if accParts.count == 1 {
                        add(makeCandidate(part, matched: matched))
                    } else if accParts.map(\.text).joined().count <= 4 {
                        let joinedTrad = accParts.map(\.text).joined()
                        let joinedDisp = accParts.map { opts.script == .simplified ? $0.simp : $0.text }.joined()
                        let canon = accParts.map(\.reading).joined(separator: " ")
                        let dispRdg = Wugniu.displayReading(
                            canon,
                            distinguishesTsiedoe: opts.distinguishesTsiedoe,
                            accent: opts.accent,
                            scheme: opts.scheme,
                            checkedToneCoda: opts.checkedToneCoda,
                            text: joinedTrad
                        )
                        let hasFW = accParts.contains { NaviLexiconEngine.isGrammaticalFunctionTag($0.fwTag) || functionWordClusterTexts.contains($0.text) }
                        add(Candidate(
                            text: joinedDisp,
                            traditionalText: joinedTrad,
                            reading: dispRdg,
                            canonicalReading: canon,
                            containsFunctionWord: hasFW,
                            matchedInput: matched,
                            kind: .lexicon
                        ))
                    }
                }
            }

            let prefixSpans = spansByStart[0]
                .filter { $0.endUnit < uCount && $0.penalty == 0 }
                .sorted { lhs, rhs in
                    if lhs.endUnit != rhs.endUnit { return lhs.endUnit > rhs.endUnit }
                    return lhs.atoms.count > rhs.atoms.count
                }
            for sp in prefixSpans {
                let matched = parsed.rawPrefix(upToUnit: sp.endUnit)
                let pLimit = sp.atoms.count == 1 ? 96 : 12
                for e in try t9Words(forAtoms: sp.atoms, toneReqs: sp.toneReqs, isSingleUnitInput: false, limit: pLimit) {
                    add(makeCandidate(e, matched: matched))
                }
            }
        }

        // 5b. R4 九鍵輕量英語高置信識別（嚴格受控於數字碰撞閘門）
        if parsed.isPureDigitsWithoutTone, uCount >= 4, exactFullEntries.isEmpty {
            let hasStrongMultiWu = bestPath?.parts.contains { $0.reading.contains(" ") && $0.score >= 6_500 } == true
            let hasStrongAcronym = (2...5).contains(uCount) && (acronymEntries.first?.score ?? 0) >= 8_000
            let digitsStr = String(parsed.firstDigitChunk)
            let engHits = lookupEnglishT9WordsLocked(digitsStr, limit: 2)
            if let topEng = engHits.first {
                let engCand = Candidate(
                    text: topEng.display,
                    traditionalText: topEng.display,
                    reading: topEng.display,
                    matchedInput: fullRaw,
                    kind: .english
                )
                if !hasStrongMultiWu, !hasStrongAcronym, (topEng.rank <= 4_500 || topEng.isCanonicalSpecial) {
                    out.removeAll { $0.text == engCand.text }
                    out.insert(engCand, at: 0)
                    seen.insert(engCand.text)
                } else {
                    add(engCand)
                }
            }
        }

        // 6. 投射與首選候選對齊的可讀拼音預編輯文字（如 666428 → "non hau"，保留用戶 ' 與 ´）
        let topOut = out.first(where: { $0.matchedInput == fullRaw && !$0.isEmoji })
        let resolvedPreedit: String = if topOut?.kind == .english {
            topOut!.text.lowercased()
        } else {
            formatT9Preedit(
                primaryCandidate: topOut,
                bestPath: bestPath,
                parsed: parsed,
                t9Index: t9Index
            )
        }

        return LookupResult(
            candidates: Array(out.prefix(limit)),
            preedit: resolvedPreedit,
            syllableOptions: syllableOptions
        )
    }

    // MARK: - T9 Lattice Construction & Viterbi

    private func buildT9SyllableEdges(parsed: T9ParsedInput, t9Index: T9PhonologyIndex) -> [[T9SyllableEdge]] {
        let uCount = parsed.units.count
        let strictTone = _options.usesStrictToneInput
        var edges = Array(repeating: [T9SyllableEdge](), count: uCount)

        for i in 0..<uCount {
            switch parsed.units[i].kind {
            case .alpha(let s):
                let u = parsed.units[i]
                let req: ToneRequirement
                if u.tone1After || Wugniu.isSonorantYinpingInput(s, scheme: _options.scheme, checkedToneCoda: _options.checkedToneCoda) {
                    req = .requireTone1
                } else if strictTone {
                    req = .requireNonTone1
                } else {
                    req = .any
                }
                edges[i].append(T9SyllableEdge(startUnit: i, endUnit: i + 1, atom: .alpha(s), toneReq: req))

            case .digit:
                var digits: [Character] = []
                var completeList: [T9SyllableEdge] = []
                var prefixList: [T9SyllableEdge] = []
                let maxJ = min(uCount, i + 6)
                for j in (i + 1)...maxJ {
                    guard case .digit(let d) = parsed.units[j - 1].kind else { break }
                    digits.append(d)
                    let sub = String(digits)
                    let lastU = parsed.units[j - 1]
                    let isComplete = t9Index.digitsToDbSyllables[sub] != nil
                    if isComplete {
                        let req: ToneRequirement = lastU.tone1After ? .requireTone1 : (strictTone ? .requireNonTone1 : .any)
                        completeList.append(T9SyllableEdge(startUnit: i, endUnit: j, atom: .t9Complete(sub), toneReq: req))
                    }
                    // 在輸入末尾或強制分隔符 ' 之前，允許未完成音節前綴／單打聲母邊
                    let isAtBoundaryOrEnd = (j == uCount) || lastU.forcedAfter
                    if isAtBoundaryOrEnd, !lastU.tone1After, t9Index.prefixDigitsToDbSyllables[sub] != nil {
                        let topCompleteScore = t9Index.digitsTopSingleScore[sub] ?? 0
                        if !isComplete || j == uCount || topCompleteScore < 6_500 {
                            let req: ToneRequirement = strictTone ? .requireNonTone1 : .any
                            prefixList.append(T9SyllableEdge(startUnit: i, endUnit: j, atom: .t9Prefix(sub), toneReq: req))
                        }
                    }
                    if lastU.forcedAfter {
                        break
                    }
                }
                // 左側最長完整音節優先展開，防止單數字短邊在多音節 DFS 中提前塞滿配額而漏掉正常雙字／多字詞
                edges[i] = completeList.reversed() + prefixList.reversed()
            }
        }
        return edges
    }

    private func buildT9WordSpans(
        uCount: Int,
        edgesByStart: [[T9SyllableEdge]],
        parsed: T9ParsedInput,
        t9Index: T9PhonologyIndex
    ) -> [[T9LatticeSpan]] {
        var spans = Array(repeating: [T9LatticeSpan](), count: uCount)
        let maxSyllablesInWord = 5

        for start in 0..<uCount {
            var collected: [T9LatticeSpan] = []
            var seenKey = Set<String>()

            func dfs(pos: Int, atoms: [T9SpanAtom], reqs: [ToneRequirement], penalty: Int) {
                guard atoms.count < maxSyllablesInWord, pos < uCount else { return }
                for edge in edgesByStart[pos] {
                    // 非末尾音節只允許完整音節或已鎖定字母（禁止在詞中展開未完成數字前綴，避免組合爆炸）
                    let isPrefixAtom: Bool
                    if case .t9Prefix = edge.atom { isPrefixAtom = true } else { isPrefixAtom = false }
                    if isPrefixAtom && edge.endUnit < uCount && !parsed.units[edge.endUnit - 1].forcedAfter {
                        continue
                    }
                    // 若同一區間已有完整音節且非詞尾多音節補全，跳過同長度的單音節前綴重疊（單鍵輸入 uCount == 1 除外）
                    if isPrefixAtom, atoms.isEmpty, edge.endUnit < uCount,
                       case .t9Prefix(let d) = edge.atom,
                       (t9Index.digitsTopSingleScore[d] ?? 0) >= 6_500 {
                        continue
                    }
                    var addPen = 0
                    if isPrefixAtom {
                        if atoms.isEmpty && uCount == 1 {
                            addPen = 0
                        } else if case .t9Prefix(let pd) = edge.atom, pd.count == 1, uCount >= 6, start > 0 {
                            addPen = 2_100
                        } else {
                            addPen = 1_350
                        }
                    } else if uCount >= 3, case .t9Complete(let d) = edge.atom, d.count == 1 {
                        // 長數字串中未經 ' 強制切開的 1 鍵裸單字母音節（如 a=2, i=4, r=7）施以碎裂結構罰分，防止 5 音節碎詞截胡正常雙字詞
                        let prevForced = pos == 0 ? false : parsed.units[pos - 1].forcedAfter
                        let nextForced = edge.endUnit < uCount ? parsed.units[edge.endUnit - 1].forcedAfter : false
                        if !(prevForced && nextForced) {
                            addPen = 2_800
                        }
                    }
                    let nextAtoms = atoms + [edge.atom]
                    let nextReqs = reqs + [edge.toneReq]
                    let nextPen = penalty + addPen
                    let key = "\(edge.endUnit)|" + nextAtoms.map(\.cacheToken).joined(separator: ",")
                    if seenKey.insert(key).inserted {
                        collected.append(T9LatticeSpan(
                            startUnit: start,
                            endUnit: edge.endUnit,
                            atoms: nextAtoms,
                            toneReqs: nextReqs,
                            penalty: nextPen
                        ))
                    }
                    if !isPrefixAtom && (nextAtoms.count <= 1 || collected.count < 120) {
                        dfs(pos: edge.endUnit, atoms: nextAtoms, reqs: nextReqs, penalty: nextPen)
                    }
                }
            }

            dfs(pos: start, atoms: [], reqs: [], penalty: 0)
            spans[start] = collected
        }
        return spans
    }

    private func evaluateT9LatticeViterbi(
        uCount: Int,
        spansByStart: [[T9LatticeSpan]],
        isSingleUnitInput: Bool
    ) throws -> [T9EvaluatedPath] {
        guard uCount >= 2 else { return [] }
        let beamSize = 4
        var best = Array(repeating: [T9EvaluatedPath](), count: uCount + 1)
        best[0] = [T9EvaluatedPath(score: 0, parts: [], unitEnds: [])]

        for i in 0..<uCount where !best[i].isEmpty {
            // 對同一終點 (i -> j) 限制最多評估前 4 種音節切分，確保長句毫秒級完成
            var countByEnd: [Int: Int] = [:]
            let orderedSpans = spansByStart[i].sorted { lhs, rhs in
                if lhs.penalty != rhs.penalty { return lhs.penalty < rhs.penalty }
                return lhs.atoms.count < rhs.atoms.count
            }
            for sp in orderedSpans {
                let used = countByEnd[sp.endUnit, default: 0]
                if used >= 4 { continue }
                let k = sp.atoms.count
                let hasPrefix = sp.atoms.contains { if case .t9Prefix = $0 { return true } else { return false } }
                let recallLimit = hasPrefix ? 3 : (k == 1 ? 20 : 5)
                let entries = try t9Words(
                    forAtoms: sp.atoms,
                    toneReqs: sp.toneReqs,
                    isSingleUnitInput: isSingleUnitInput,
                    limit: recallLimit
                )
                guard !entries.isEmpty else { continue }
                countByEnd[sp.endUnit] = used + 1

                let isStart = (i == 0)
                let isEnd = (sp.endUnit == uCount)
                let hasTrailingSingleDigitPrefix: Bool = {
                    guard !isStart, uCount >= 6, let lastAtom = sp.atoms.last, case .t9Prefix(let pd) = lastAtom else {
                        return false
                    }
                    return pd.count == 1
                }()
                let effectiveSpanLength = hasTrailingSingleDigitPrefix ? max(1, k - 1) : k
                for base in best[i] {
                    var best1: (score: Int, entry: Entry)?
                    var best2: (score: Int, entry: Entry)?
                    for entry in entries {
                        let s = base.score + entry.score - segmentPenalty - sp.penalty
                            + contextBonus(
                                prev: base.parts.last,
                                curr: entry,
                                spanLength: effectiveSpanLength,
                                isStart: isStart,
                                isEnd: isEnd
                            )
                        if best1 == nil || s > best1!.score {
                            best2 = best1
                            best1 = (s, entry)
                        } else if best2 == nil || s > best2!.score {
                            best2 = (s, entry)
                        }
                    }
                    for chosen in [best1, best2].compactMap({ $0 }) {
                        best[sp.endUnit].append(T9EvaluatedPath(
                            score: chosen.score,
                            parts: base.parts + [chosen.entry],
                            unitEnds: base.unitEnds + [sp.endUnit]
                        ))
                    }
                }
                if best[sp.endUnit].count > beamSize * 2 {
                    best[sp.endUnit] = Self.pruneT9Beam(best[sp.endUnit], limit: beamSize)
                }
            }
        }

        return Self.pruneT9Beam(best[uCount], limit: beamSize)
    }

    private static func pruneT9Beam(_ paths: [T9EvaluatedPath], limit: Int) -> [T9EvaluatedPath] {
        guard paths.count > 1 else { return paths }
        let sorted = paths.sorted { $0.score > $1.score }
        var dedup: [T9EvaluatedPath] = []
        var seenText = Set<String>()
        for p in sorted {
            let joined = p.parts.map(\.text).joined()
            if seenText.insert(joined).inserted {
                dedup.append(p)
                if dedup.count >= limit { break }
            }
        }
        return dedup
    }

    private func formatT9Preedit(
        primaryCandidate: Candidate?,
        bestPath: T9EvaluatedPath?,
        parsed: T9ParsedInput,
        t9Index: T9PhonologyIndex
    ) -> String {
        let uCount = parsed.units.count
        guard uCount > 0 else { return "" }

        // 對齊原生 iOS 九鍵預編輯規則：
        // 1. 凡用戶於「選拼音」明確鎖定之 .alpha(word) 單元，一律原樣顯示（絕不被候選詞讀音如 m → meh 覆蓋）；
        // 2. 數字單元嚴格按實際已敲擊位數投射對應字母前綴（如按 6 一次顯示 "n"、按兩次 66 顯示 "no"、按三次 666 顯示 "non"、6664 顯示 "non g"），絕不提前把未敲出的後續字母（如 ngu / non hau）塞進輸入框。
        if let cand = primaryCandidate, !cand.reading.isEmpty {
            let dispSyls = cand.reading.split(separator: " ").map(String.init)
            let canonSyls = (cand.canonicalReading ?? cand.reading).split(separator: " ").map(String.init)
            if dispSyls.count == canonSyls.count, !canonSyls.isEmpty,
               let aligned = alignT9UnitsToCandidateSyllables(
                   parsed: parsed,
                   canonSyls: canonSyls,
                   dispSyls: dispSyls,
                   tradText: cand.traditionalText
               ) {
                var out = ""
                for (idx, piece) in aligned.enumerated() {
                    if idx > 0 {
                        let prevCnt = aligned[idx - 1].manualAposCount
                        out += prevCnt > 0 ? String(repeating: "'", count: prevCnt) : " "
                    }
                    out += piece.text
                }
                if let lastPiece = aligned.last, lastPiece.manualAposCount > 0 {
                    out += String(repeating: "'", count: lastPiece.manualAposCount)
                }
                return out
            }
        }

        return Self.fastT9PreeditDisplay(for: String(parsed.raw), syllabifier: activeSyllabifier, t9Index: t9Index)
    }

    private func alignT9UnitsToCandidateSyllables(
        parsed: T9ParsedInput,
        canonSyls: [String],
        dispSyls: [String],
        tradText: String
    ) -> [(text: String, manualAposCount: Int)]? {
        let m = canonSyls.count
        let uCount = parsed.units.count
        guard m > 0, uCount >= m else { return nil }
        let chars = Array(tradText)
        let hasAlignedChars = chars.count == m
        let isAcronymLength = (m == uCount)

        struct Step {
            let prevUnit: Int
            let text: String
            let manualAposCount: Int
        }

        let inf = Int.max / 4
        var dp = Array(repeating: Array(repeating: inf, count: uCount + 1), count: m + 1)
        var back: [[Step?]] = Array(repeating: Array(repeating: nil, count: uCount + 1), count: m + 1)
        dp[0][0] = 0

        for sIdx in 0..<m {
            let entrySyl = canonSyls[sIdx]
            let dispSyl = dispSyls[sIdx]
            let entryChar: Character? = hasAlignedChars ? chars[sIdx] : nil

            for uStart in sIdx..<uCount where dp[sIdx][uStart] < inf {
                switch parsed.units[uStart].kind {
                case .alpha(let word):
                    guard atomMatchesEntrySyllable(.alpha(word), entrySyl: entrySyl, entryChar: entryChar) else { continue }
                    var piece = word
                    if parsed.units[uStart].tone1After {
                        piece = Wugniu.applyAcuteAccent(piece, scheme: _options.scheme)
                    }
                    let extraApos = max(0, parsed.units[uStart].aposCountAfter - 1)
                    let nextCost = dp[sIdx][uStart]
                    if nextCost < dp[sIdx + 1][uStart + 1] {
                        dp[sIdx + 1][uStart + 1] = nextCost
                        back[sIdx + 1][uStart + 1] = Step(prevUnit: uStart, text: piece, manualAposCount: extraApos)
                    }

                case .digit:
                    var digits: [Character] = []
                    let maxEnd = min(uCount, uStart + 6)
                    for uEnd in (uStart + 1)...maxEnd {
                        guard case .digit(let d) = parsed.units[uEnd - 1].kind else { break }
                        digits.append(d)
                        let sub = String(digits)
                        let lastU = parsed.units[uEnd - 1]
                        let allowsPrefixHere = (uEnd == uCount) || lastU.forcedAfter || (digits.count == 1 && isAcronymLength)

                        if let matched = matchDigitSpanDisplay(
                            digits: sub,
                            entrySyl: entrySyl,
                            dispSyl: dispSyl,
                            entryChar: entryChar,
                            allowPrefix: allowsPrefixHere
                        ) {
                            var piece = matched.text
                            if lastU.tone1After {
                                piece = Wugniu.applyAcuteAccent(piece, scheme: _options.scheme)
                            }
                            let stepCost = matched.isExact ? 0 : 10
                            let candCost = dp[sIdx][uStart] + stepCost
                            if candCost < dp[sIdx + 1][uEnd] {
                                dp[sIdx + 1][uEnd] = candCost
                                back[sIdx + 1][uEnd] = Step(prevUnit: uStart, text: piece, manualAposCount: lastU.aposCountAfter)
                            }
                        }
                        if lastU.forcedAfter {
                            break
                        }
                    }
                }
            }
        }

        guard dp[m][uCount] < inf else { return nil }
        var out: [(text: String, manualAposCount: Int)] = []
        out.reserveCapacity(m)
        var curU = uCount
        for sIdx in stride(from: m, through: 1, by: -1) {
            guard let step = back[sIdx][curU] else { return nil }
            out.append((step.text, step.manualAposCount))
            curU = step.prevUnit
        }
        out.reverse()
        return out
    }

    private func matchDigitSpanDisplay(
        digits: String,
        entrySyl: String,
        dispSyl: String,
        entryChar: Character?,
        allowPrefix: Bool
    ) -> (text: String, isExact: Bool)? {
        let len = digits.count
        guard len > 0 else { return nil }

        let dispDigits = Wugniu.toT9Digits(dispSyl)
        if dispDigits == digits {
            return (dispSyl, true)
        }

        let allowed = acceptableInputsCache[entrySyl] ?? uncachedAcceptableInputs(for: entrySyl)
        var exactMatches: [String] = []
        var prefixMatches: [String] = []
        for cand in allowed {
            if Wugniu.isNonStandaloneSonorantDevoiced(cand, scheme: _options.scheme)
                || isDisallowedInputSyllable(cand)
                || !passesSuzhouOeEGate(inputSyl: cand, entrySyl: entrySyl, entryChar: entryChar) {
                continue
            }
            let cDigits = Wugniu.toT9Digits(cand)
            if cDigits == digits {
                exactMatches.append(cand)
            } else if allowPrefix, cDigits.hasPrefix(digits), cand.count >= len {
                prefixMatches.append(String(cand.prefix(len)))
            }
        }
        if !exactMatches.isEmpty {
            let best = exactMatches.sorted { lhs, rhs in
                let lhsAlias = Self.yinpingNasalAliasSet.contains(lhs)
                let rhsAlias = Self.yinpingNasalAliasSet.contains(rhs)
                if lhsAlias != rhsAlias { return !lhsAlias }
                return lhs < rhs
            }.first!
            return (best, true)
        }

        if allowPrefix {
            if dispDigits.hasPrefix(digits), dispSyl.count >= len {
                return (String(dispSyl.prefix(len)), false)
            }
            if let bestPrefix = prefixMatches.sorted().first {
                return (bestPrefix, false)
            }
        }
        return nil
    }

    // MARK: - T9 SQLite Word Queries

    private func t9Words(
        forAtoms atoms: [T9SpanAtom],
        toneReqs: [ToneRequirement],
        isSingleUnitInput: Bool,
        limit: Int,
        selectionKey: String? = nil
    ) throws -> [Entry] {
        guard !atoms.isEmpty else { return [] }
        let k = atoms.count
        let standardCap = k == 1 ? 256 : 32
        let cacheKey = "t9|\(_options.scheme.rawValue)|\(isSingleUnitInput ? "1u" : "mu")|\(atoms.map(\.cacheToken).joined(separator: ","))"
            + Self.toneCacheSuffix(toneReqs)
        if limit <= standardCap, let cached = t9WordCache[cacheKey] {
            let sliced = cached.count > limit ? Array(cached.prefix(limit)) : cached
            return selectionKey != nil
                ? applyMemoryAndContext(sliced, inputKey: selectionKey, allowSelectionBoost: true)
                : sliced
        }

        // 若全為已鎖定拼音字母且無九鍵專用庫，直接複用 26 鍵詞庫查詢
        let t9State = ensureT9DatabaseLocked()
        let t9Index = t9PhonologyIndex

        var result: [Entry] = []
        if k == 1 {
            result = try t9SingleSyllableWords(
                atom: atoms[0],
                toneReq: toneReqs.first ?? .any,
                expandInitialForSingleDigit: isSingleUnitInput,
                t9State: t9State,
                t9Index: t9Index,
                limit: max(limit, standardCap)
            )
        } else {
            result = try t9MultiSyllableWords(
                atoms: atoms,
                toneReqs: toneReqs,
                t9State: t9State,
                t9Index: t9Index,
                limit: max(limit, standardCap)
            )
        }

        let stored = result.count > standardCap ? Array(result.prefix(standardCap)) : result
        if limit <= standardCap {
            t9WordCache.set(stored, forKey: cacheKey, cost: stored.count)
        }
        let sliced = result.count > limit ? Array(result.prefix(limit)) : result
        return selectionKey != nil
            ? applyMemoryAndContext(sliced, inputKey: selectionKey, allowSelectionBoost: true)
            : sliced
    }

    private func matchingDbSyllablesForAtom(_ atom: T9SpanAtom, t9Index: T9PhonologyIndex) -> Set<String> {
        switch atom {
        case .alpha(let s):
            var out = inputToDbSyllables[s] ?? []
            if out.isEmpty || s == "m" || s == "n" || s == "ng" {
                out.formUnion(initialToDbSyllables[s] ?? [])
            }
            if out.isEmpty {
                for (dbSyl, allowed) in acceptableInputsCache where allowed.contains(where: { $0.hasPrefix(s) }) {
                    out.insert(dbSyl)
                }
            }
            return out
        case .t9Complete(let d):
            return t9Index.digitsToDbSyllables[d] ?? []
        case .t9Prefix(let d):
            return t9Index.prefixDigitsToDbSyllables[d] ?? []
        }
    }

    private func atomMatchesEntrySyllable(
        _ atom: T9SpanAtom,
        entrySyl: String,
        entryChar: Character?
    ) -> Bool {
        let allowed = acceptableInputsCache[entrySyl] ?? uncachedAcceptableInputs(for: entrySyl)
        switch atom {
        case .alpha(let s):
            if allowed.contains(s) {
                return passesSuzhouOeEGate(inputSyl: s, entrySyl: entrySyl, entryChar: entryChar)
            }
            // 若用戶已於「選拼音」明確揀定 >=2 字母的完整音節（如 mi / ni / mo / non，非成音節鼻音 ng），不再擴展為更長前綴（如 min / mie）
            if s.count >= 2, s != "ng", let exact = inputToDbSyllables[s], !exact.isEmpty {
                return false
            }
            if initialToDbSyllables[s]?.contains(entrySyl) == true {
                return true
            }
            guard inputToDbSyllables[s] == nil else { return false }
            return allowed.contains { cand in
                cand.hasPrefix(s) && passesSuzhouOeEGate(inputSyl: cand, entrySyl: entrySyl, entryChar: entryChar)
            }
        case .t9Complete(let d):
            return allowed.contains { cand in
                !Wugniu.isNonStandaloneSonorantDevoiced(cand, scheme: _options.scheme)
                    && Wugniu.toT9Digits(cand) == d
                    && !isDisallowedInputSyllable(cand)
                    && passesSuzhouOeEGate(inputSyl: cand, entrySyl: entrySyl, entryChar: entryChar)
            }
        case .t9Prefix(let d):
            return allowed.contains { cand in
                !Wugniu.isNonStandaloneSonorantDevoiced(cand, scheme: _options.scheme)
                    && Wugniu.toT9Digits(cand).hasPrefix(d)
                    && !isDisallowedInputSyllable(cand)
                    && passesSuzhouOeEGate(inputSyl: cand, entrySyl: entrySyl, entryChar: entryChar)
            }
        }
    }

    private func matchesAtoms(_ atoms: [T9SpanAtom], entryReading: String, entryText: String) -> Bool {
        let syls = entryReading.split(separator: " ").map(String.init)
        guard syls.count == atoms.count else { return false }
        let chars = Array(entryText)
        let aligned = chars.count == syls.count
        for i in atoms.indices {
            let ch: Character? = aligned ? chars[i] : nil
            if !atomMatchesEntrySyllable(atoms[i], entrySyl: syls[i], entryChar: ch) {
                return false
            }
        }
        return true
    }

    private func decodeT9Row(_ row: SQLiteDatabase.Row, state: T9DatabaseState) -> (entry: Entry, sylCount: Int)? {
        let decoded = row.decodeSyllables(1, vocab: state.syllableVocab)
        guard decoded.count > 0, !decoded.reading.isEmpty else { return nil }
        let text = row.string(0)
        let fwTag = row.optionalInt(4).flatMap { state.fwTagById[$0] }
        let dom = row.optionalInt(5).flatMap { state.domainById[$0] }
        let isCurated = row.optionalInt(6) == 1
        let source = dom != nil && !isCurated ? "domain" : (isCurated ? "zaonhe" : "essay")
        let raw = Entry(
            text: text,
            simp: converter.toSimplified(text),
            reading: decoded.reading,
            score: row.int(2),
            gloss: nil,
            fwTag: fwTag,
            source: source,
            domain: dom,
            yinping: row.optionalInt(3) ?? 0
        )
        guard let filtered = filterAndScoreDomain(raw) else { return nil }
        return (filtered, decoded.count)
    }

    private func t9SingleSyllableWords(
        atom: T9SpanAtom,
        toneReq: ToneRequirement,
        expandInitialForSingleDigit: Bool,
        t9State: T9DatabaseState?,
        t9Index: T9PhonologyIndex,
        limit: Int
    ) throws -> [Entry] {
        var matchingSyls = matchingDbSyllablesForAtom(atom, t9Index: t9Index)
        var exactSyls = Set<String>()
        if case .t9Complete(let d) = atom {
            exactSyls = matchingSyls
            if expandInitialForSingleDigit && d.count == 1 {
                matchingSyls.formUnion(t9Index.prefixDigitsToDbSyllables[d] ?? [])
            }
        } else if case .alpha(let s) = atom, (s == "m" || s == "n" || s == "ng") {
            exactSyls = inputToDbSyllables[s] ?? []
        }
        guard !matchingSyls.isEmpty else { return [] }

        let reqs = toneReq == .any ? [] : [toneReq]
        var byText: [String: Entry] = [:]

        if let state = t9State {
            let coarseDigits = Set(matchingSyls.map { Wugniu.toT9Digits(Wugniu.fuzzySyllable($0)) }).filter { !$0.isEmpty }.sorted()
            for cd in coarseDigits {
                let packed = Wugniu.packT9Key(cd)
                try state.db.query(
                    "SELECT text, rdg, score, yinping, fw_id, dom_id, curated FROM t9_entry WHERE k_wugniu = ? ORDER BY score DESC LIMIT 384",
                    [.int64(packed)]
                ) { row in
                    guard let (e, sylCount) = decodeT9Row(row, state: state), sylCount == 1 else { return }
                    guard matchingSyls.contains(e.reading) else { return }
                    guard matchesToneRequirements(reqs, yinpingMask: e.yinping) else { return }
                    let effectiveAtom: T9SpanAtom = (expandInitialForSingleDigit && exactSyls.count < matchingSyls.count)
                        ? ( { if case .t9Complete(let d) = atom { return .t9Prefix(d) } else { return atom } }() )
                        : atom
                    guard atomMatchesEntrySyllable(effectiveAtom, entrySyl: e.reading, entryChar: e.text.first) else { return }
                    if byText[e.text].map({ e.score > $0.score }) ?? true {
                        byText[e.text] = e
                    }
                }
            }
        } else {
            let fuzzySyls = Set(matchingSyls.map(Wugniu.fuzzySyllable)).sorted()
            for fSyl in fuzzySyls {
                try db.query(
                    "SELECT text, COALESCE(simp, text), reading, score, gloss, fw_tag, source, domain, yinping FROM entry WHERE fuzzy_key = ? AND syllable_count = 1 ORDER BY score DESC LIMIT 384",
                    [.text(fSyl)]
                ) { row in
                    let rawRdg = row.string(2)
                    guard matchingSyls.contains(rawRdg),
                          let e = filterAndScoreDomain(Entry(row)),
                          matchesToneRequirements(reqs, yinpingMask: e.yinping) else { return }
                    if byText[e.text].map({ e.score > $0.score }) ?? true {
                        byText[e.text] = e
                    }
                }
            }
        }

        var sorted = byText.values.sorted { $0.score > $1.score }
        sorted = applyFunctionWordPreference(sorted)

        // 排序策略：
        // - 若用戶於「選拼音」明確揀選了成音節鼻音 m / n / ng（.alpha），將精確成音節字（口語「嘸／姆／嗯／五／魚」優先）直接置頂，其後緊跟同聲母字；
        // - 若僅裸按單顆數字鍵（如按 6 = .t9Complete("6")），保留前 3 高頻字（我／儂／你）後護航成音節字，避免沉底。
        if !exactSyls.isEmpty, exactSyls.count < matchingSyls.count {
            let colloquialHead: Set<String> = ["嘸", "姆", "嗯", "五", "魚"]
            let exactMatches = sorted.filter { exactSyls.contains($0.reading) }
            let prioritizedExact = exactMatches.filter { colloquialHead.contains($0.text) }
                + exactMatches.filter { !colloquialHead.contains($0.text) }
            let exactTop = prioritizedExact.prefix(4)
            if !exactTop.isEmpty {
                let exactTexts = Set(exactTop.map(\.text))
                let rest = sorted.filter { !exactTexts.contains($0.text) }
                if case .alpha = atom {
                    let topRestScore = rest.first?.score ?? 0
                    let boostedExact = exactTop.enumerated().map { idx, item -> Entry in
                        var copy = item
                        let minTarget = topRestScore + (exactTop.count - idx) * 350
                        if copy.score < minTarget {
                            copy.score = minTarget
                        }
                        return copy
                    }
                    sorted = boostedExact + rest
                } else {
                    sorted = Array(rest.prefix(3)) + exactTop + Array(rest.dropFirst(3))
                }
            }
        }

        return sorted.count > limit ? Array(sorted.prefix(limit)) : sorted
    }

    private func t9MultiSyllableWords(
        atoms: [T9SpanAtom],
        toneReqs: [ToneRequirement],
        t9State: T9DatabaseState?,
        t9Index: T9PhonologyIndex,
        limit: Int
    ) throws -> [Entry] {
        let k = atoms.count
        guard (2...6).contains(k) else { return [] }

        var coarsePerPos: [[String]] = []
        coarsePerPos.reserveCapacity(k)
        for atom in atoms {
            let dbSyls = matchingDbSyllablesForAtom(atom, t9Index: t9Index)
            guard !dbSyls.isEmpty else { return [] }
            let coarse = Set(dbSyls.map { Wugniu.toT9Digits(Wugniu.fuzzySyllable($0)) }).filter { !$0.isEmpty }.sorted()
            guard !coarse.isEmpty else { return [] }
            coarsePerPos.append(coarse)
        }

        var byText: [String: Entry] = [:]
        let isLastPrefix: Bool = if case .t9Prefix = atoms[k - 1] { true } else { false }

        if let state = t9State {
            var leadingJoined: [String] = [""]
            for pos in 0..<(isLastPrefix ? k - 1 : k) {
                var next: [String] = []
                for pfx in leadingJoined {
                    for c in coarsePerPos[pos] {
                        next.append(pfx + c)
                    }
                }
                leadingJoined = Array(next.prefix(isLastPrefix ? 8 : 24))
            }

            if !isLastPrefix {
                let queryCap = max(limit * 4, 64)
                for fullDigits in leadingJoined where !fullDigits.isEmpty {
                    let packed = Wugniu.packT9Key(fullDigits)
                    try state.db.query(
                        "SELECT text, rdg, score, yinping, fw_id, dom_id, curated FROM t9_entry WHERE k_wugniu = ? ORDER BY score DESC LIMIT ?",
                        [.int64(packed), .int(queryCap)]
                    ) { row in
                        guard let (e, sylCount) = decodeT9Row(row, state: state), sylCount == k else { return }
                        guard matchesToneRequirements(toneReqs, yinpingMask: e.yinping),
                              matchesAtoms(atoms, entryReading: e.reading, entryText: e.text) else { return }
                        if byText[e.text].map({ e.score > $0.score }) ?? true {
                            byText[e.text] = e
                        }
                    }
                }
            } else {
                // 詞尾為未完成九鍵前綴（如 6664 → 666 + 4*「儂好」）：若精確組合數小則直接查點，否則按 (前綴4+位, 總長) 合併為極窄閉區間掃描
                let tailCoarse = coarsePerPos[k - 1]
                var exactCandidates: [String] = []
                for pfx in leadingJoined {
                    for tc in tailCoarse {
                        exactCandidates.append(pfx + tc)
                    }
                }
                if exactCandidates.count <= 28 {
                    for fullDigits in exactCandidates {
                        let packed = Wugniu.packT9Key(fullDigits)
                        try state.db.query(
                            "SELECT text, rdg, score, yinping, fw_id, dom_id, curated FROM t9_entry WHERE k_wugniu = ? ORDER BY score DESC LIMIT 32",
                            [.int64(packed)]
                        ) { row in
                            guard let (e, sylCount) = decodeT9Row(row, state: state), sylCount == k else { return }
                            guard matchesToneRequirements(toneReqs, yinpingMask: e.yinping),
                                  matchesAtoms(atoms, entryReading: e.reading, entryText: e.text) else { return }
                            if byText[e.text].map({ e.score > $0.score }) ?? true {
                                byText[e.text] = e
                            }
                        }
                    }
                } else {
                    var ranges: [(lo: Int64, hi: Int64)] = []
                    var seenRange = Set<String>()
                    for full in exactCandidates where full.count <= 19 {
                        let anchorLen = min(full.count - 1, max(3, leadingJoined.first?.count ?? 3) + 1)
                        guard anchorLen > 0, anchorLen < full.count else { continue }
                        let anchor = String(full.prefix(anchorLen))
                        let rKey = "\(anchor)|\(full.count)"
                        if seenRange.insert(rKey).inserted,
                           let r = Wugniu.packT9PrefixRange(prefix: anchor, totalLength: full.count) {
                            ranges.append(r)
                            if ranges.count >= 14 { break }
                        }
                    }
                    for r in ranges {
                        try state.db.query(
                            "SELECT text, rdg, score, yinping, fw_id, dom_id, curated FROM t9_entry WHERE k_wugniu BETWEEN ? AND ? ORDER BY score DESC LIMIT 64",
                            [.int64(r.lo), .int64(r.hi)]
                        ) { row in
                            guard let (e, sylCount) = decodeT9Row(row, state: state), sylCount == k else { return }
                            guard matchesToneRequirements(toneReqs, yinpingMask: e.yinping),
                                  matchesAtoms(atoms, entryReading: e.reading, entryText: e.text) else { return }
                            if byText[e.text].map({ e.score > $0.score }) ?? true {
                                byText[e.text] = e
                            }
                        }
                    }
                }
            }
        } else {
            // 無獨立 navi_t9.sqlite 時（如純記憶體臨時測試庫）退回主庫 fuzzy_key 查詢
            var fuzzySets: [Set<String>] = []
            for atom in atoms {
                let dbSyls = matchingDbSyllablesForAtom(atom, t9Index: t9Index)
                fuzzySets.append(Set(dbSyls.map(Wugniu.fuzzySyllable)))
            }
            var joined: [String] = [""]
            for fs in fuzzySets {
                var next: [String] = []
                for p in joined {
                    for f in fs { next.append(p + f) }
                }
                joined = Array(next.prefix(24))
            }
            for fk in joined {
                try db.query(
                    "SELECT text, COALESCE(simp, text), reading, score, gloss, fw_tag, source, domain, yinping FROM entry WHERE fuzzy_key = ? AND syllable_count = ? ORDER BY score DESC LIMIT 64",
                    [.text(fk), .int(k)]
                ) { row in
                    guard let e = filterAndScoreDomain(Entry(row)),
                          matchesToneRequirements(toneReqs, yinpingMask: e.yinping),
                          matchesAtoms(atoms, entryReading: e.reading, entryText: e.text) else { return }
                    if byText[e.text].map({ e.score > $0.score }) ?? true {
                        byText[e.text] = e
                    }
                }
            }
        }

        var result = byText.values.sorted { $0.score > $1.score }
        result = applyFunctionWordPreference(result)

        // 合併用戶自組詞記憶（跨方案與九鍵共用規範讀音）
        let coinedHits = matchingT9CoinedEntriesLocked(atoms: atoms, toneReqs: toneReqs)
        if !coinedHits.isEmpty {
            var seenTexts = Set(coinedHits.map(\.text))
            result = coinedHits + result.filter { seenTexts.insert($0.text).inserted }
        }
        return result.count > limit ? Array(result.prefix(limit)) : result
    }

    private func t9AcronymWords(digits: [Character], limit: Int) throws -> [Entry] {
        let k = digits.count
        guard (2...5).contains(k), let state = ensureT9DatabaseLocked() else { return [] }
        let t9Index = t9PhonologyIndex
        let strictReqs = _options.usesStrictToneInput ? Array(repeating: ToneRequirement.requireNonTone1, count: k) : []

        let digitSylSets = digits.map { d in t9Index.prefixDigitsToDbSyllables[String(d)] ?? [] }
        guard !digitSylSets.contains(where: \.isEmpty) else { return [] }

        let rawDigitStr = String(digits)
        let primaryKey = Wugniu.packT9Key(rawDigitStr)
        var byText: [String: Entry] = [:]

        func verifyAndStore(_ row: SQLiteDatabase.Row) {
            guard let (e, sylCount) = decodeT9Row(row, state: state), sylCount == k else { return }
            guard matchesToneRequirements(strictReqs, yinpingMask: e.yinping) else { return }
            let syls = e.reading.split(separator: " ").map(String.init)
            guard syls.count == k else { return }
            for idx in 0..<k where !digitSylSets[idx].contains(syls[idx]) {
                return
            }
            if byText[e.text].map({ e.score > $0.score }) ?? true {
                byText[e.text] = e
            }
        }

        if _options.scheme == .qianNairong {
            try state.db.query(
                "SELECT text, rdg, score, yinping, fw_id, dom_id, curated FROM t9_entry WHERE k_init_qian = ? ORDER BY score DESC LIMIT 48",
                [.int64(primaryKey)],
                verifyAndStore
            )
            try state.db.query(
                "SELECT text, rdg, score, yinping, fw_id, dom_id, curated FROM t9_entry WHERE k_init = ? ORDER BY score DESC LIMIT 48",
                [.int64(primaryKey)],
                verifyAndStore
            )
        } else {
            var candidateKeys: [Int64] = [primaryKey]
            // 協會式 ny- (6) 對應底層 gn- (4)、r (7) 對應 er (3)
            if _options.scheme == .yahwe || _options.usesPalatalNasalShorthand {
                var variants: [String] = [""]
                for d in digits {
                    let alts: [Character] = switch d {
                    case "6": ["6", "4"]
                    case "7" where _options.scheme == .yahwe: ["7", "3"]
                    default: [d]
                    }
                    var next: [String] = []
                    for p in variants {
                        for a in alts { next.append(p + String(a)) }
                    }
                    variants = Array(next.prefix(8))
                }
                candidateKeys = Array(Set(variants.map(Wugniu.packT9Key)))
            }
            for ck in candidateKeys {
                try state.db.query(
                    "SELECT text, rdg, score, yinping, fw_id, dom_id, curated FROM t9_entry WHERE k_init = ? ORDER BY score DESC LIMIT 48",
                    [.int64(ck)],
                    verifyAndStore
                )
            }
        }

        var result = byText.values.sorted { $0.score > $1.score }
        result = applyFunctionWordPreference(result)
        return result.count > limit ? Array(result.prefix(limit)) : result
    }

    private func matchingT9CoinedEntriesLocked(
        atoms: [T9SpanAtom],
        toneReqs: [ToneRequirement]
    ) -> [Entry] {
        let k = atoms.count
        guard (2...5).contains(k) else { return [] }
        refreshCoinedIndexIfNeededLocked()
        guard let bucket = cachedCoinedByCount[k], !bucket.isEmpty else { return [] }
        return bucket.filter { e in
            matchesToneRequirements(toneReqs, yinpingMask: e.yinping)
                && matchesAtoms(atoms, entryReading: e.reading, entryText: e.text)
        }
    }

    // MARK: - T9 UserMemory Validation

    func matchesT9MemoryInput(_ input: String, entryReading: String, entryText: String) -> Bool {
        let syls = entryReading.split(separator: " ").map(String.init)
        guard !syls.isEmpty else { return false }
        let parsed = T9ParsedInput(input, syllabifier: activeSyllabifier)
        let uCount = parsed.units.count
        guard uCount > 0 else { return false }

        let chars = Array(entryText)
        let aligned = chars.count == syls.count
        let m = syls.count

        // DP 檢驗 parsed.units[0..<uCount] 是否可切分為對應 syls[0..<m] 的合法全音節或聲母／前綴
        var dp = Array(repeating: Array(repeating: false, count: uCount + 1), count: m + 1)
        dp[0][0] = true

        for sIdx in 0..<m {
            let entrySyl = syls[sIdx]
            let ch: Character? = aligned ? chars[sIdx] : nil
            for uIdx in 0..<uCount where dp[sIdx][uIdx] {
                switch parsed.units[uIdx].kind {
                case .alpha(let s):
                    if atomMatchesEntrySyllable(.alpha(s), entrySyl: entrySyl, entryChar: ch) {
                        dp[sIdx + 1][uIdx + 1] = true
                    }
                case .digit:
                    var digits: [Character] = []
                    let maxEnd = min(uCount, uIdx + 6)
                    for endU in (uIdx + 1)...maxEnd {
                        guard case .digit(let d) = parsed.units[endU - 1].kind else { break }
                        digits.append(d)
                        let sub = String(digits)
                        if atomMatchesEntrySyllable(.t9Complete(sub), entrySyl: entrySyl, entryChar: ch)
                            || ((endU == uCount || digits.count == 1) && atomMatchesEntrySyllable(.t9Prefix(sub), entrySyl: entrySyl, entryChar: ch)) {
                            dp[sIdx + 1][endU] = true
                        }
                        if parsed.units[endU - 1].forcedAfter {
                            break
                        }
                    }
                }
            }
        }
        return dp[m][uCount]
    }

    // MARK: - Mandarin T9 Reverse Lookup

    func matchesMandarinT9MemoryInput(_ input: String, pinyin: String) -> Bool {
        let syls = pinyin.lowercased().split(separator: " ").map(String.init)
        guard !syls.isEmpty else { return false }
        let parsed = T9ParsedInput(input, syllabifier: pinyinInputSyllabifier)
        let uCount = parsed.units.count
        guard uCount > 0 else { return false }

        let m = syls.count
        var dp = Array(repeating: Array(repeating: false, count: uCount + 1), count: m + 1)
        dp[0][0] = true

        for sIdx in 0..<m {
            let pySyl = syls[sIdx]
            for uIdx in 0..<uCount where dp[sIdx][uIdx] {
                switch parsed.units[uIdx].kind {
                case .alpha(let s):
                    if mandarinAtomMatches(.alpha(s), pySyl: pySyl) {
                        dp[sIdx + 1][uIdx + 1] = true
                    }
                case .digit:
                    var digits: [Character] = []
                    let maxEnd = min(uCount, uIdx + 6)
                    for endU in (uIdx + 1)...maxEnd {
                        guard case .digit(let d) = parsed.units[endU - 1].kind else { break }
                        digits.append(d)
                        let sub = String(digits)
                        if mandarinAtomMatches(.t9Complete(sub), pySyl: pySyl)
                            || ((endU == uCount || digits.count == 1) && mandarinAtomMatches(.t9Prefix(sub), pySyl: pySyl)) {
                            dp[sIdx + 1][endU] = true
                        }
                        if parsed.units[endU - 1].forcedAfter {
                            break
                        }
                    }
                }
            }
        }
        return dp[m][uCount]
    }

    private func matchingMandarinT9CoinedEntriesLocked(atoms: [T9SpanAtom]) -> [MandarinPart] {
        let k = atoms.count
        guard (2...5).contains(k) else { return [] }
        refreshCoinedIndexIfNeededLocked()
        guard let bucket = cachedMandarinCoinedByCount[k], !bucket.isEmpty else { return [] }
        return bucket.filter { part in
            let syls = part.pinyin.split(separator: " ").map(String.init)
            guard syls.count == k else { return false }
            for idx in 0..<k where !mandarinAtomMatches(atoms[idx], pySyl: syls[idx]) {
                return false
            }
            return true
        }
    }


    func computeMandarinT9ReverseLookup(_ input: String, limit: Int) throws -> LookupResult {
        let parsed = T9ParsedInput(input, syllabifier: pinyinInputSyllabifier)
        let uCount = parsed.units.count
        guard uCount > 0 else { return LookupResult() }

        let opts = _options
        let mdIndex = mandarinT9Index
        let fullRaw = String(parsed.raw)
        let syllableOptions = buildT9SyllableOptions(for: parsed.firstDigitChunk, t9Index: mdIndex)

        let edgesByStart = buildMandarinT9Edges(parsed: parsed, mdIndex: mdIndex)
        let spansByStart = buildT9WordSpans(uCount: uCount, edgesByStart: edgesByStart, parsed: parsed, t9Index: mdIndex)

        var out: [Candidate] = []
        var seen = Set<String>()
        var mandarinTriggers: [String] = []

        func add(_ c: Candidate, trigger: Bool = false) {
            if seen.insert(c.text).inserted {
                out.append(c)
                if trigger, mandarinTriggers.count < 4 {
                    mandarinTriggers.append(c.traditionalText)
                }
            }
        }

        func makeCandidate(_ part: MandarinPart, matched: String) -> Candidate {
            Candidate(
                text: opts.script == .simplified ? part.simp : part.text,
                traditionalText: part.text,
                reading: part.pinyin,
                matchedInput: matched,
                kind: .mandarin,
                isUserMemory: part.isUserMemory
            )
        }

        let normMdSelectionKey: String? = {
            let cleaned = String(parsed.raw.filter { ("a"..."z").contains($0) || ("2"..."9").contains($0) })
            guard !cleaned.isEmpty else { return nil }
            return parsed.hasAnyDigits ? "mdt9:\(cleaned)" : "md:\(cleaned)"
        }()
        let mdT9Boosts = normMdSelectionKey.map { memory.selectionPreferenceBoosts(for: $0) } ?? [:]

        // 1. 覆蓋整串 0..<uCount 的單一整詞匹配（含自組詞與末尾未完前綴補全）
        let fullSpans = spansByStart[0].filter { $0.endUnit == uCount }
        var exactFullParts: [MandarinPart] = []
        var exactSeen = Set<String>()
        for sp in fullSpans {
            for var coined in matchingMandarinT9CoinedEntriesLocked(atoms: sp.atoms) {
                coined.score -= sp.penalty
                if let sb = mdT9Boosts["text:\(coined.text)"] { coined.score += sb }
                if exactSeen.insert(coined.text).inserted {
                    exactFullParts.append(coined)
                }
            }
            let fetchCap = sp.atoms.count == 1 ? max(limit, 256) : 24
            let hits = try t9MandarinWords(
                forAtoms: sp.atoms,
                isSingleUnitInput: uCount == 1,
                limit: fetchCap
            )
            for var item in hits {
                item.score -= sp.penalty
                if let sb = mdT9Boosts["text:\(item.text)"] { item.score += sb }
                if exactSeen.insert(item.text).inserted {
                    exactFullParts.append(item)
                }
            }
        }
        if exactFullParts.count > 1 && (fullSpans.count > 1 || !mdT9Boosts.isEmpty) {
            exactFullParts.sort { $0.score > $1.score }
        }

        // 2. 多詞整句 Viterbi（如 9694482664 → 我喜歡你 → 推薦「我歡喜儂」）
        var sentencePaths = try evaluateMandarinT9Viterbi(uCount: uCount, spansByStart: spansByStart)
        if !mdT9Boosts.isEmpty {
            for i in sentencePaths.indices {
                let trad = sentencePaths[i].parts.map(\.text).joined()
                if let sb = mdT9Boosts["text:\(trad)"] {
                    sentencePaths[i].score += sb
                }
            }
            sentencePaths.sort { $0.score > $1.score }
        }

        // 3. 2~5 鍵漢語拼音首字母簡拼（如 39 → 東西 → 物事，94 → 喜歡 → 歡喜，96 → 怎麼 → 哪能）
        var acronymParts: [MandarinPart] = if parsed.isPureDigitsWithoutTone && (2...5).contains(uCount) {
            try t9MandarinAcronymWords(digits: parsed.firstDigitChunk, limit: 16)
        } else {
            []
        }
        if !mdT9Boosts.isEmpty && !acronymParts.isEmpty {
            for i in acronymParts.indices {
                if let sb = mdT9Boosts["text:\(acronymParts[i].text)"] {
                    acronymParts[i].score += sb
                }
            }
            acronymParts.sort { $0.score > $1.score }
        }

        let bestExactScore: Int = {
            guard let top = exactFullParts.first else { return Int.min / 4 }
            let substantialSyls = top.pinyin.split(separator: " ").filter { $0.count >= 2 }.count
            return top.score - segmentPenalty + 5_500 * max(0, substantialSyls - 1)
        }()
        let bestPath = sentencePaths.first
        let bestPathScore = bestPath?.score ?? (Int.min / 4)

        if bestPath != nil && bestPath!.parts.count >= 2 && bestPathScore > bestExactScore + 400 {
            for path in sentencePaths where path.parts.count >= 2 {
                let text = path.parts.map { opts.script == .simplified ? $0.simp : $0.text }.joined()
                let trad = path.parts.map(\.text).joined()
                let py = path.parts.map(\.pinyin).joined(separator: " ")
                add(Candidate(text: text, traditionalText: trad, reading: py, matchedInput: fullRaw, kind: .mandarin), trigger: true)
            }
            for part in exactFullParts.prefix(uCount <= 4 ? exactFullParts.count : 16) {
                add(makeCandidate(part, matched: fullRaw), trigger: true)
            }
        } else if !exactFullParts.isEmpty {
            for part in exactFullParts.prefix(fullSpans.allSatisfy({ $0.atoms.count == 1 }) ? exactFullParts.count : 16) {
                add(makeCandidate(part, matched: fullRaw), trigger: true)
            }
            for path in sentencePaths where path.parts.count >= 2 {
                let text = path.parts.map { opts.script == .simplified ? $0.simp : $0.text }.joined()
                let trad = path.parts.map(\.text).joined()
                let py = path.parts.map(\.pinyin).joined(separator: " ")
                add(Candidate(text: text, traditionalText: trad, reading: py, matchedInput: fullRaw, kind: .mandarin), trigger: true)
            }
        } else {
            for path in sentencePaths where path.parts.count >= 2 {
                let text = path.parts.map { opts.script == .simplified ? $0.simp : $0.text }.joined()
                let trad = path.parts.map(\.text).joined()
                let py = path.parts.map(\.pinyin).joined(separator: " ")
                add(Candidate(text: text, traditionalText: trad, reading: py, matchedInput: fullRaw, kind: .mandarin), trigger: true)
            }
        }

        // 3c. R4 九鍵普通話模式英語高置信識別（嚴格受控於數字碰撞閘門）
        if parsed.isPureDigitsWithoutTone, uCount >= 4, exactFullParts.isEmpty {
            let hasStrongMultiMd = bestPath?.parts.contains { $0.pinyin.contains(" ") && $0.score >= 6_500 } == true
            let hasStrongAcronym = (2...5).contains(uCount) && (acronymParts.first?.score ?? 0) >= 8_000
            let digitsStr = String(parsed.firstDigitChunk)
            let engHits = lookupEnglishT9WordsLocked(digitsStr, limit: 2)
            if let topEng = engHits.first {
                let engCand = Candidate(
                    text: topEng.display,
                    traditionalText: topEng.display,
                    reading: topEng.display,
                    matchedInput: fullRaw,
                    kind: .english
                )
                if !hasStrongMultiMd, !hasStrongAcronym, (topEng.rank <= 4_500 || topEng.isCanonicalSpecial) {
                    out.removeAll { $0.text == engCand.text }
                    out.insert(engCand, at: 0)
                    seen.insert(engCand.text)
                } else {
                    add(engCand)
                }
            }
        }

        if !acronymParts.isEmpty {
            if out.isEmpty {
                for (i, ac) in acronymParts.enumerated() {
                    add(makeCandidate(ac, matched: fullRaw), trigger: i < 2)
                }
            } else {
                var headAcronyms: [Candidate] = []
                var tailAcronyms: [Candidate] = []
                for ac in acronymParts where !seen.contains(opts.script == .simplified ? ac.simp : ac.text) {
                    let c = makeCandidate(ac, matched: fullRaw)
                    if seen.insert(c.text).inserted {
                        if headAcronyms.count < 8 {
                            headAcronyms.append(c)
                            if mandarinTriggers.count < 4 { mandarinTriggers.append(c.traditionalText) }
                        } else {
                            tailAcronyms.append(c)
                        }
                    }
                }
                if !headAcronyms.isEmpty {
                    out.insert(contentsOf: headAcronyms, at: min(4, out.count))
                }
                out.append(contentsOf: tailAcronyms)
            }
        }

        // 4. 分段選詞前綴候選（支援逐詞揀選並即時刷新上方反查注音積木塊）
        if uCount >= 2 {
            if let winningPath = bestPath, winningPath.parts.count >= 2 {
                for (idx, part) in winningPath.parts.dropLast().enumerated() {
                    let endU = winningPath.unitEnds[idx]
                    guard endU > 0, endU < uCount else { continue }
                    let matched = parsed.rawPrefix(upToUnit: endU)
                    if idx == 0 {
                        add(makeCandidate(part, matched: matched))
                    }
                }
            }
            let prefixSpans = spansByStart[0]
                .filter { $0.endUnit < uCount && $0.penalty == 0 }
                .sorted { lhs, rhs in
                    if lhs.endUnit != rhs.endUnit { return lhs.endUnit > rhs.endUnit }
                    return lhs.atoms.count > rhs.atoms.count
                }
            for sp in prefixSpans {
                let matched = parsed.rawPrefix(upToUnit: sp.endUnit)
                let pLimit = sp.atoms.count == 1 ? 96 : 12
                for part in try t9MandarinWords(forAtoms: sp.atoms, isSingleUnitInput: false, limit: pLimit) {
                    add(makeCandidate(part, matched: matched))
                }
            }
        }

        let topPrimary = out.first(where: { $0.matchedInput == fullRaw && !$0.isEmoji })
        let resolvedPreedit: String = if topPrimary?.kind == .english {
            topPrimary!.text.lowercased()
        } else {
            formatMandarinT9Preedit(
                primaryCandidate: topPrimary,
                parsed: parsed,
                mdIndex: mdIndex
            )
        }

        var finalCandidates = Array(out.prefix(limit))
        annotateMandarinCandidateWuReadingsLocked(&finalCandidates)
        return LookupResult(
            candidates: finalCandidates,
            preedit: resolvedPreedit,
            syllableOptions: syllableOptions
        )
    }

    private func buildMandarinT9Edges(parsed: T9ParsedInput, mdIndex: T9PhonologyIndex) -> [[T9SyllableEdge]] {
        let uCount = parsed.units.count
        var edges = Array(repeating: [T9SyllableEdge](), count: uCount)
        for i in 0..<uCount {
            switch parsed.units[i].kind {
            case .alpha(let s):
                edges[i].append(T9SyllableEdge(startUnit: i, endUnit: i + 1, atom: .alpha(s), toneReq: .any))
            case .digit:
                var digits: [Character] = []
                var completeList: [T9SyllableEdge] = []
                var prefixList: [T9SyllableEdge] = []
                let maxJ = min(uCount, i + 6)
                for j in (i + 1)...maxJ {
                    guard case .digit(let d) = parsed.units[j - 1].kind else { break }
                    digits.append(d)
                    let sub = String(digits)
                    let lastU = parsed.units[j - 1]
                    let isComplete = mdIndex.digitsToDbSyllables[sub] != nil
                    if isComplete {
                        completeList.append(T9SyllableEdge(startUnit: i, endUnit: j, atom: .t9Complete(sub), toneReq: .any))
                    }
                    let isAtBoundaryOrEnd = (j == uCount) || lastU.forcedAfter
                    if isAtBoundaryOrEnd, mdIndex.prefixDigitsToDbSyllables[sub] != nil {
                        let topCompleteScore = mdIndex.digitsTopSingleScore[sub] ?? 0
                        if !isComplete || j == uCount || topCompleteScore < 8_000 {
                            prefixList.append(T9SyllableEdge(startUnit: i, endUnit: j, atom: .t9Prefix(sub), toneReq: .any))
                        }
                    }
                    if lastU.forcedAfter { break }
                }
                edges[i] = completeList.reversed() + prefixList.reversed()
            }
        }
        return edges
    }

    private struct MandarinT9EvaluatedPath {
        var score: Int
        var parts: [MandarinPart]
        var unitEnds: [Int]
    }

    private func evaluateMandarinT9Viterbi(
        uCount: Int,
        spansByStart: [[T9LatticeSpan]]
    ) throws -> [MandarinT9EvaluatedPath] {
        guard uCount >= 2 else { return [] }
        let beamSize = 3
        var best = Array(repeating: [MandarinT9EvaluatedPath](), count: uCount + 1)
        best[0] = [MandarinT9EvaluatedPath(score: 0, parts: [], unitEnds: [])]

        for i in 0..<uCount where !best[i].isEmpty {
            var countByEnd: [Int: Int] = [:]
            let orderedSpans = spansByStart[i].sorted { lhs, rhs in
                if lhs.penalty != rhs.penalty { return lhs.penalty < rhs.penalty }
                return lhs.atoms.count < rhs.atoms.count
            }
            for sp in orderedSpans {
                let used = countByEnd[sp.endUnit, default: 0]
                if used >= 3 { continue }
                let k = sp.atoms.count
                let hasPrefix = sp.atoms.contains { if case .t9Prefix = $0 { return true } else { return false } }
                let recallLimit = hasPrefix ? 2 : (k == 1 ? 8 : 4)
                let items = try t9MandarinWords(forAtoms: sp.atoms, isSingleUnitInput: false, limit: recallLimit)
                guard !items.isEmpty else { continue }
                countByEnd[sp.endUnit] = used + 1

                for base in best[i] {
                    var bestItem: (score: Int, part: MandarinPart)?
                    for item in items {
                        var bonus = k >= 2 ? 5_500 * (k - 1) : 0
                        if i == 0, Self.pronouns.contains(item.text) { bonus += 1_500 }
                        if let prev = base.parts.last {
                            if Self.pronouns.contains(prev.text),
                               Self.transitivePredicates.contains(item.text) || Self.commonPredicates.contains(item.text) {
                                bonus += 2_800
                            }
                            if Self.transitivePredicates.contains(prev.text), Self.pronouns.contains(item.text) {
                                bonus += 3_200
                            }
                        }
                        let s = base.score + item.score - segmentPenalty - sp.penalty + bonus
                        if bestItem == nil || s > bestItem!.score {
                            bestItem = (s, item)
                        }
                    }
                    if let chosen = bestItem {
                        best[sp.endUnit].append(MandarinT9EvaluatedPath(
                            score: chosen.score,
                            parts: base.parts + [chosen.part],
                            unitEnds: base.unitEnds + [sp.endUnit]
                        ))
                    }
                }
                if best[sp.endUnit].count > beamSize * 2 {
                    best[sp.endUnit].sort { $0.score > $1.score }
                    var dedup: [MandarinT9EvaluatedPath] = []
                    var seenTxt = Set<String>()
                    for p in best[sp.endUnit] where seenTxt.insert(p.parts.map(\.text).joined()).inserted {
                        dedup.append(p)
                        if dedup.count >= beamSize { break }
                    }
                    best[sp.endUnit] = dedup
                }
            }
        }
        best[uCount].sort { $0.score > $1.score }
        var finals: [MandarinT9EvaluatedPath] = []
        var seenTxt = Set<String>()
        for p in best[uCount] where seenTxt.insert(p.parts.map(\.text).joined()).inserted {
            finals.append(p)
            if finals.count >= beamSize { break }
        }
        return finals
    }

    private func matchingMandarinSyls(for atom: T9SpanAtom, mdIndex: T9PhonologyIndex) -> Set<String> {
        switch atom {
        case .alpha(let s):
            if s.count >= 2, let exact = mandarinInputToSyls[s], !exact.isEmpty {
                return exact
            }
            var out = mandarinInputToSyls[s] ?? []
            if out.isEmpty || s.count == 1 {
                out.formUnion(mandarinInitialToSyls[s] ?? [])
            }
            if out.isEmpty {
                for py in mandarinInputToSyls.keys where py.hasPrefix(s) {
                    out.insert(py)
                }
            }
            return out
        case .t9Complete(let d):
            return mdIndex.digitsToDbSyllables[d] ?? []
        case .t9Prefix(let d):
            return mdIndex.prefixDigitsToDbSyllables[d] ?? []
        }
    }

    private func mandarinAtomMatches(_ atom: T9SpanAtom, pySyl: String) -> Bool {
        switch atom {
        case .alpha(let s):
            if pySyl == s { return true }
            if s.count >= 2, mandarinInputToSyls[s] != nil { return false }
            return pySyl.hasPrefix(s)
        case .t9Complete(let d):
            return Wugniu.toT9Digits(pySyl) == d
        case .t9Prefix(let d):
            return Wugniu.toT9Digits(pySyl).hasPrefix(d)
        }
    }

    private func decodeMandarinT9Row(_ row: SQLiteDatabase.Row, state: T9DatabaseState) -> (part: MandarinPart, sylCount: Int)? {
        let decoded = row.decodeSyllables(1, vocab: state.pinyinVocab)
        guard decoded.count > 0, !decoded.reading.isEmpty else { return nil }
        let dom = row.optionalInt(3).flatMap { state.domainById[$0] }
        guard let adjScore = filterAndScoreMandarinDomain(score: row.int(2), domain: dom) else { return nil }
        let text = row.string(0)
        return (
            MandarinPart(text: text, simp: converter.toSimplified(text), pinyin: decoded.reading, score: adjScore),
            decoded.count
        )
    }

    private func t9MandarinWords(
        forAtoms atoms: [T9SpanAtom],
        isSingleUnitInput: Bool,
        limit: Int
    ) throws -> [MandarinPart] {
        guard !atoms.isEmpty else { return [] }
        let k = atoms.count
        let standardCap = k == 1 ? 192 : 28
        let cacheKey = "mdt9|\(_options.enabledDomains.map(\.rawValue).sorted().joined(separator: ","))|\(isSingleUnitInput ? "1u" : "mu")|\(atoms.map(\.cacheToken).joined(separator: ","))"
        if limit <= standardCap, let cached = t9MandarinCache[cacheKey] {
            return cached.count > limit ? Array(cached.prefix(limit)) : cached
        }

        let t9State = ensureT9DatabaseLocked()
        let hasT9Md = (t9State?.pinyinVocab.isEmpty == false)
        let mdIndex = mandarinT9Index
        var byText: [String: MandarinPart] = [:]

        if k == 1 {
            var matchingSyls = matchingMandarinSyls(for: atoms[0], mdIndex: mdIndex)
            let exactSyls = matchingSyls
            if case .t9Complete(let d) = atoms[0], isSingleUnitInput, d.count == 1 {
                matchingSyls.formUnion(mdIndex.prefixDigitsToDbSyllables[d] ?? [])
            }
            guard !matchingSyls.isEmpty else { return [] }

            if hasT9Md, let state = t9State {
                let digitBuckets = Set(matchingSyls.map(Wugniu.toT9Digits)).filter { !$0.isEmpty }.sorted()
                for dbk in digitBuckets {
                    let packed = Wugniu.packT9Key(dbk)
                    try state.db.query(
                        "SELECT text, py, score, dom_id FROM t9_mandarin WHERE k_py = ? AND dom_id IS NULL ORDER BY score DESC LIMIT 192",
                        [.int64(packed)]
                    ) { row in
                        guard let (part, scnt) = decodeMandarinT9Row(row, state: state), scnt == 1 else { return }
                        guard matchingSyls.contains(part.pinyin) else { return }
                        if byText[part.text].map({ part.score > $0.score }) ?? true {
                            byText[part.text] = part
                        }
                    }
                }
            } else {
                for py in matchingSyls.sorted() {
                    try db.query(
                        "SELECT text, COALESCE(simp, text), pinyin, score FROM mandarin WHERE pinyin = ? AND domain IS NULL ORDER BY score DESC LIMIT 64",
                        [.text(py)]
                    ) { row in
                        let p = MandarinPart(text: row.string(0), simp: row.string(1), pinyin: row.string(2), score: row.int(3))
                        if byText[p.text].map({ p.score > $0.score }) ?? true {
                            byText[p.text] = p
                        }
                    }
                }
            }
            var sorted = byText.values.sorted { $0.score > $1.score }
            if !exactSyls.isEmpty, exactSyls.count < matchingSyls.count, case .alpha = atoms[0] {
                let exactTop = sorted.filter { exactSyls.contains($0.pinyin) }.prefix(4)
                if !exactTop.isEmpty {
                    let exactSet = Set(exactTop.map(\.text))
                    sorted = Array(exactTop) + sorted.filter { !exactSet.contains($0.text) }
                }
            }
            let stored = sorted.count > standardCap ? Array(sorted.prefix(standardCap)) : sorted
            if limit <= standardCap { t9MandarinCache.set(stored, forKey: cacheKey, cost: stored.count) }
            return sorted.count > limit ? Array(sorted.prefix(limit)) : sorted
        }

        // 多音節漢語拼音九鍵查詢
        guard (2...6).contains(k) else { return [] }
        var digitsPerPos: [[String]] = []
        for atom in atoms {
            let syls = matchingMandarinSyls(for: atom, mdIndex: mdIndex)
            guard !syls.isEmpty else { return [] }
            let dSet = Set(syls.map(Wugniu.toT9Digits)).filter { !$0.isEmpty }.sorted()
            guard !dSet.isEmpty else { return [] }
            digitsPerPos.append(dSet)
        }
        let isLastPrefix: Bool = if case .t9Prefix = atoms[k - 1] { true } else { false }

        if hasT9Md, let state = t9State {
            var leading: [String] = [""]
            for pos in 0..<(isLastPrefix ? k - 1 : k) {
                var next: [String] = []
                for pfx in leading {
                    for d in digitsPerPos[pos] { next.append(pfx + d) }
                }
                leading = Array(next.prefix(isLastPrefix ? 8 : 24))
            }

            func checkAndInsert(_ row: SQLiteDatabase.Row) {
                guard let (part, scnt) = decodeMandarinT9Row(row, state: state), scnt == k else { return }
                let syls = part.pinyin.split(separator: " ").map(String.init)
                guard syls.count == k else { return }
                for idx in 0..<k where !mandarinAtomMatches(atoms[idx], pySyl: syls[idx]) { return }
                if byText[part.text].map({ part.score > $0.score }) ?? true {
                    byText[part.text] = part
                }
            }

            if !isLastPrefix {
                let queryCap = max(limit * 4, 48)
                for fullDigits in leading where !fullDigits.isEmpty {
                    let packed = Wugniu.packT9Key(fullDigits)
                    try state.db.query(
                        "SELECT text, py, score, dom_id FROM t9_mandarin WHERE k_py = ? ORDER BY score DESC LIMIT ?",
                        [.int64(packed), .int(queryCap)],
                        checkAndInsert
                    )
                }
            } else {
                var exactCandidates: [String] = []
                for pfx in leading {
                    for td in digitsPerPos[k - 1] { exactCandidates.append(pfx + td) }
                }
                if exactCandidates.count <= 24 {
                    for fullDigits in exactCandidates {
                        let packed = Wugniu.packT9Key(fullDigits)
                        try state.db.query(
                            "SELECT text, py, score, dom_id FROM t9_mandarin WHERE k_py = ? ORDER BY score DESC LIMIT 32",
                            [.int64(packed)],
                            checkAndInsert
                        )
                    }
                } else {
                    var ranges: [(lo: Int64, hi: Int64)] = []
                    var seenR = Set<String>()
                    for full in exactCandidates where full.count <= 19 {
                        let anchorLen = min(full.count - 1, max(3, leading.first?.count ?? 3) + 1)
                        guard anchorLen > 0, anchorLen < full.count else { continue }
                        let anchor = String(full.prefix(anchorLen))
                        if seenR.insert("\(anchor)|\(full.count)").inserted,
                           let r = Wugniu.packT9PrefixRange(prefix: anchor, totalLength: full.count) {
                            ranges.append(r)
                            if ranges.count >= 14 { break }
                        }
                    }
                    for r in ranges {
                        try state.db.query(
                            "SELECT text, py, score, dom_id FROM t9_mandarin WHERE k_py BETWEEN ? AND ? ORDER BY score DESC LIMIT 64",
                            [.int64(r.lo), .int64(r.hi)],
                            checkAndInsert
                        )
                    }
                }
            }
        }

        let sorted = byText.values.sorted { $0.score > $1.score }
        let stored = sorted.count > standardCap ? Array(sorted.prefix(standardCap)) : sorted
        if limit <= standardCap { t9MandarinCache.set(stored, forKey: cacheKey, cost: stored.count) }
        return sorted.count > limit ? Array(sorted.prefix(limit)) : sorted
    }

    private func t9MandarinAcronymWords(digits: [Character], limit: Int) throws -> [MandarinPart] {
        let k = digits.count
        guard (2...5).contains(k), let state = ensureT9DatabaseLocked(), !state.pinyinVocab.isEmpty else { return [] }
        let packed = Wugniu.packT9Key(String(digits))
        var byText: [String: MandarinPart] = [:]
        try state.db.query(
            "SELECT text, py, score, dom_id FROM t9_mandarin WHERE k_init = ? ORDER BY score DESC LIMIT 48",
            [.int64(packed)]
        ) { row in
            guard let (part, scnt) = decodeMandarinT9Row(row, state: state), scnt == k else { return }
            if byText[part.text].map({ part.score > $0.score }) ?? true {
                byText[part.text] = part
            }
        }
        let sorted = byText.values.sorted { $0.score > $1.score }
        return sorted.count > limit ? Array(sorted.prefix(limit)) : sorted
    }

    private func formatMandarinT9Preedit(
        primaryCandidate: Candidate?,
        parsed: T9ParsedInput,
        mdIndex: T9PhonologyIndex
    ) -> String {
        let uCount = parsed.units.count
        guard uCount > 0 else { return "" }

        if let cand = primaryCandidate, !cand.reading.isEmpty {
            let pySyls = cand.reading.split(separator: " ").map(String.init)
            let m = pySyls.count
            if m > 0, uCount >= m {
                let isAcronymLength = (m == uCount)
                struct Step {
                    let prevUnit: Int
                    let text: String
                    let manualAposCount: Int
                }
                let inf = Int.max / 4
                var dp = Array(repeating: Array(repeating: inf, count: uCount + 1), count: m + 1)
                var back: [[Step?]] = Array(repeating: Array(repeating: nil, count: uCount + 1), count: m + 1)
                dp[0][0] = 0

                for sIdx in 0..<m {
                    let py = pySyls[sIdx]
                    let pyDigits = Wugniu.toT9Digits(py)
                    for uStart in sIdx..<uCount where dp[sIdx][uStart] < inf {
                        switch parsed.units[uStart].kind {
                        case .alpha(let word):
                            guard mandarinAtomMatches(.alpha(word), pySyl: py) else { continue }
                            let extraApos = max(0, parsed.units[uStart].aposCountAfter - 1)
                            if dp[sIdx][uStart] < dp[sIdx + 1][uStart + 1] {
                                dp[sIdx + 1][uStart + 1] = dp[sIdx][uStart]
                                back[sIdx + 1][uStart + 1] = Step(prevUnit: uStart, text: word, manualAposCount: extraApos)
                            }
                        case .digit:
                            var digits: [Character] = []
                            let maxEnd = min(uCount, uStart + 6)
                            for uEnd in (uStart + 1)...maxEnd {
                                guard case .digit(let d) = parsed.units[uEnd - 1].kind else { break }
                                digits.append(d)
                                let sub = String(digits)
                                let lastU = parsed.units[uEnd - 1]
                                let allowsPrefix = (uEnd == uCount) || lastU.forcedAfter || (digits.count == 1 && isAcronymLength)
                                if pyDigits == sub {
                                    if dp[sIdx][uStart] < dp[sIdx + 1][uEnd] {
                                        dp[sIdx + 1][uEnd] = dp[sIdx][uStart]
                                        back[sIdx + 1][uEnd] = Step(prevUnit: uStart, text: py, manualAposCount: lastU.aposCountAfter)
                                    }
                                } else if allowsPrefix, pyDigits.hasPrefix(sub), py.count >= sub.count {
                                    let candCost = dp[sIdx][uStart] + 10
                                    if candCost < dp[sIdx + 1][uEnd] {
                                        dp[sIdx + 1][uEnd] = candCost
                                        back[sIdx + 1][uEnd] = Step(prevUnit: uStart, text: String(py.prefix(sub.count)), manualAposCount: lastU.aposCountAfter)
                                    }
                                }
                                if lastU.forcedAfter { break }
                            }
                        }
                    }
                }
                if dp[m][uCount] < inf {
                    var aligned: [(text: String, manualAposCount: Int)] = []
                    var curU = uCount
                    var valid = true
                    for sIdx in stride(from: m, through: 1, by: -1) {
                        guard let step = back[sIdx][curU] else { valid = false; break }
                        aligned.append((step.text, step.manualAposCount))
                        curU = step.prevUnit
                    }
                    if valid {
                        aligned.reverse()
                        var out = ""
                        for (idx, piece) in aligned.enumerated() {
                            if idx > 0 {
                                let prevCnt = aligned[idx - 1].manualAposCount
                                out += prevCnt > 0 ? String(repeating: "'", count: prevCnt) : " "
                            }
                            out += piece.text
                        }
                        if let lastPiece = aligned.last, lastPiece.manualAposCount > 0 {
                            out += String(repeating: "'", count: lastPiece.manualAposCount)
                        }
                        return out
                    }
                }
            }
        }
        return Self.fastT9PreeditDisplay(for: String(parsed.raw), syllabifier: pinyinInputSyllabifier, t9Index: mdIndex)
    }
}
