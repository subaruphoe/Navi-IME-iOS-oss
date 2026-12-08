import Foundation

/// 引擎選項，對應 App 設定頁。
public struct EngineOptions: Sendable, Equatable {
    public var allowsMandarinPinyin = true
    /// 分尖團（預設為 false，即默認不分尖團：si/shi、tsi/ci、tshi/chi 合併為團音；濁音一律寫 zi-，且不允許輸入尖音）。
    public var distinguishesTsiedoe = false
    /// 向後兼容別名：弗分尖團 = !distinguishesTsiedoe。
    public var mergesTsiedoe: Bool {
        get { !distinguishesTsiedoe }
        set { distinguishesTsiedoe = !newValue }
    }
    public var accent: AccentOptions = .newStyle
    public var scheme: RomanizationScheme = .wugniu
    /// 擦音簡打（僅學堂／協會）：`ts` 打成 `tz`、`tsh` 可省打為 `ts`。
    public var affricateShorthand = false
    /// 當前方案下擦音簡打是否生效（錢拼不適用）。
    public var usesAffricateShorthand: Bool { affricateShorthand && scheme != .qianNairong }
    /// 鼻介音簡打（預設開啟，與「鼻音省略」互斥）：學堂／協會允許省略 `gni-`／`nyi-` 的介音 `-i-`（如 `gnan`、`nyan`，同時保留 `gnian`、`nyian` 全拼）；錢拼允許 `nyuoe` 省略 `-u-` 打 `nyoe`（如「元」）。
    public var nasalMedialShorthand = true {
        didSet {
            if nasalMedialShorthand { palatalNasalShorthand = false }
        }
    }
    /// 鼻音省略（預設關閉，學堂／協會有效，與「鼻介音簡打」互斥）：允許 `gni-`／`nyi-` 簡打為 `ni-`，開啟後不再將 `gn`／`ny` 視為獨立單打輔音。
    public var palatalNasalShorthand = false {
        didSet {
            if palatalNasalShorthand { nasalMedialShorthand = false }
        }
    }
    public var usesPalatalNasalShorthand: Bool {
        NasalShorthandPolicy.effectiveState(
            scheme: scheme,
            storedNasalMedial: nasalMedialShorthand,
            storedPalatalNasal: palatalNasalShorthand
        ).palatalNasal
    }
    public var usesNasalMedialShorthand: Bool {
        NasalShorthandPolicy.effectiveState(
            scheme: scheme,
            storedNasalMedial: nasalMedialShorthand,
            storedPalatalNasal: palatalNasalShorthand
        ).nasalMedial
    }
    /// 入聲韻尾自選（跟牢方案 ／ `-q` ／ `-h` ／ `-k`）。
    public var checkedToneCoda: CheckedToneCoda = .followScheme
    /// 當前字母鍵盤佈局（QWERTY ／ Dvorak ／ 九鍵），供音節格鄰鍵容錯按實際鍵位幾何計權。
    public var letterLayout: LetterLayout = .qwerty
    /// 增強糾錯（開啟後啟用多詞長句／前綴／組合音節格糾錯與動態分詞投射，預設開啟；九鍵模式下停用）。
    public var enhancedTypoCorrection = true
    /// 當前佈局下增強糾錯是否實際生效（九鍵模式固定停用，不改寫用戶為 26 鍵保存的偏好）。
    public var usesEnhancedTypoCorrection: Bool {
        enhancedTypoCorrection && letterLayout != .t9
    }
    /// 聲調撳鈕（開啟後鍵盤空白鍵右側顯示「´」陰平標記鍵，預設關閉）。
    public var toneKeyEnabled = false
    /// 強制打聲調（僅在 `toneKeyEnabled` 開啟時生效：陰平 1 調音節必須按「´」標註，否則只出非陰平字詞）。
    public var strictToneInput = false
    public var usesStrictToneInput: Bool { toneKeyEnabled && strictToneInput }
    /// 普通話「海派雙軌」輸入模式（執行期狀態，開啟時以漢語拼音全拼／簡拼／前綴／諧音組字，支援選詞記憶與聯想，並可選附帶上海話讀音）。
    public var isMandarinMode = false
    /// 向後兼容別名：普通話反查模式 = isMandarinMode。
    public var isMandarinReverseLookup: Bool {
        get { isMandarinMode }
        set { isMandarinMode = newValue }
    }
    /// 普通話模式下候選列是否同步顯示上海話讀音標註（預設關閉，經 `NaviSettingsKey.mandarinShowWuReading` 讀取）。
    public var showWuReadingInMandarin = false
    public var script: ScriptOutput = .traditional
    /// 已啟用的專業領域拓展詞庫包（宗教、人名、電腦、科技、商業、法律）。
    public var enabledDomains: Set<LexiconDomain> = []
    /// 虛詞寫法偏好：虛詞標記（如 "{leq he}"）→ 首選寫法（繁體）。未設定的用詞庫 rank 0。
    public var preferredVariants: [String: String] = [:]

    public init() {}

    /// 已移除的舊選項不應影響候選排序或語句模板，回退新默認；其他用戶選擇保持不變。
    /// - `{va}` 的「哇」
    /// - `{laon}（上面）` 的「上」（用者少；想打「上 zaon」讀 laon 可開口音「地上衣裳弱化」）
    static let removedVariants: [String: String] = ["{va}": "哇", "{vaq}": "哇", "{laon}（上面）": "上", "{laon}": "上"]

    var effectivePreferredVariants: [String: String] {
        guard preferredVariants.contains(where: { Self.removedVariants[$0.key] == $0.value }) else { return preferredVariants }
        return preferredVariants.filter { Self.removedVariants[$0.key] != $0.value }
    }

    /// 從 App Group 讀取。
    public static func load(from defaults: UserDefaults = NaviSettingsStore.defaults) -> EngineOptions {
        var o = EngineOptions()
        if defaults.object(forKey: NaviSettingsKey.mandarinPinyin) != nil {
            o.allowsMandarinPinyin = defaults.bool(forKey: NaviSettingsKey.mandarinPinyin)
        }
        if defaults.object(forKey: NaviSettingsKey.mandarinShowWuReading) != nil {
            o.showWuReadingInMandarin = defaults.bool(forKey: NaviSettingsKey.mandarinShowWuReading)
        }
        if defaults.object(forKey: NaviSettingsKey.distinguishesTsiedoe) != nil {
            o.distinguishesTsiedoe = defaults.bool(forKey: NaviSettingsKey.distinguishesTsiedoe)
        } else if defaults.object(forKey: NaviSettingsKey.fuzzyMatching) != nil {
            o.distinguishesTsiedoe = !defaults.bool(forKey: NaviSettingsKey.fuzzyMatching)
        }
        if let raw = defaults.string(forKey: NaviSettingsKey.scheme), let s = RomanizationScheme(rawValue: raw) {
            o.scheme = s
        }
        o.accent = AccentOptions.load(from: defaults)
        o.affricateShorthand = defaults.bool(forKey: NaviSettingsKey.affricateShorthand)
        let storedNasalMedial = defaults.object(forKey: NaviSettingsKey.nasalMedialShorthand) as? Bool ?? true
        let storedPalatalNasal = defaults.bool(forKey: NaviSettingsKey.palatalNasalShorthand)
        let resolvedNasal = NasalShorthandPolicy.effectiveState(
            scheme: o.scheme,
            storedNasalMedial: storedNasalMedial,
            storedPalatalNasal: storedPalatalNasal
        )
        o.nasalMedialShorthand = resolvedNasal.nasalMedial
        o.palatalNasalShorthand = resolvedNasal.palatalNasal
        o.checkedToneCoda = CheckedToneCoda.load(from: defaults)
        if let layoutRaw = defaults.string(forKey: NaviSettingsKey.letterLayout),
           let layout = LetterLayout(rawValue: layoutRaw) {
            o.letterLayout = layout
        }
        if defaults.object(forKey: NaviSettingsKey.enhancedTypoCorrection) != nil {
            o.enhancedTypoCorrection = defaults.bool(forKey: NaviSettingsKey.enhancedTypoCorrection)
        }
        o.toneKeyEnabled = defaults.bool(forKey: NaviSettingsKey.toneKeyEnabled)
        o.strictToneInput = defaults.bool(forKey: NaviSettingsKey.strictToneInput)
        o.enabledDomains = LexiconDomain.loadEnabled(from: defaults)
        if let raw = defaults.string(forKey: NaviSettingsKey.script), let s = ScriptOutput(rawValue: raw) {
            o.script = s
        }
        FunctionWordGroup.migrateRenamedTags(in: defaults)
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(FunctionWordGroup.keyPrefix) {
            if let v = defaults.string(forKey: key) {
                let tag = String(key.dropFirst(FunctionWordGroup.keyPrefix.count))
                // 已移除的舊選項（{va} 哇、{laon} 上）回退新默認，不影響該字其他讀音。
                if Self.removedVariants[tag] == v { continue }
                o.preferredVariants[tag] = v
            }
        }
        return o
    }
}

/// 基於 navi.sqlite 的正式輸入引擎。
///
/// 候選排序（每次按鍵，優先上海話、普通話靠後）：
/// 1. 切分音節與聲母 Token（最少音節數＋左側優先 left-longest，' 為強制邊界）；
/// 2. 用戶記憶詞與自組詞（UserMemoryStore）；
/// 3. 整串詞庫匹配（嚴格對應 Token 數量，杜絕未打出的音節過度預測）；
/// 4. 上下文感知整句組詞（Contextual Viterbi，支援完整音節、句尾聲母如 `chian khau d` 及全聲母簡拼）；
/// 5. 聲母簡拼與前綴部分匹配（單打聲母亦能出字）；
/// 6. 普通話全拼（優先級置於上海話候選之後）。
public final class NaviLexiconEngine: InputEngine, @unchecked Sendable {
    let db: SQLiteDatabase
    let t9DatabaseURL: URL?
    var t9State: T9DatabaseState?
    var asrConfusionIndex: ASRConfusionIndex?
    let lock = NSLock()
    /// 專用於保護 `_stagedOptions` 的奈秒級輕量鎖（鎖序：`lock` → `optionsLock` → `syllabifierLock`，絕不反向持有），
    /// 令主線程與背景推薦管線讀取 `options` 時永不等待 SQLite／Viterbi／音節格計算鎖 `lock`。
    private let optionsLock = NSLock()
    let syllabifierLock = NSLock()
    var activeSyllabifier: Syllabifier
    var activeT9Index: T9PhonologyIndex = .empty
    var activeMandarinT9Index: T9PhonologyIndex = .empty
    var isMandarinLookupActive = false
    var isT9LayoutActive = false
    public var syllabifier: Syllabifier { syllabifierLock.withLock { activeSyllabifier } }
    let pinyinSyllabifier: Syllabifier
    let pinyinInputSyllabifier: Syllabifier
    static let mandarinStandaloneInitials: Set<String> = [
        "zh", "ch", "sh",
        "b", "p", "m", "f", "d", "t", "n", "l",
        "g", "k", "h", "j", "q", "x",
        "r", "z", "c", "s", "y", "w",
    ]
    static let curatedLexiconSources: Set<String> = [
        "zaonhe", "suwu", "extra", "fw", "manual", "rime",
    ]
    private static func annotationSourceTier(for source: String) -> Int {
        switch source {
        case "extra", "manual", "fw": return 3
        case "zaonhe", "suwu": return 2
        case "rime": return 1
        default: return 0
        }
    }
    private static let extraGrammarClusterWords: Set<String> = [
        "我", "你", "您", "他", "她", "它", "我們", "你們", "他們", "她們", "它們",
        "這", "那", "哪", "誰", "啥", "這個", "那個", "哪個", "這裏", "那裏", "哪裏",
        "的", "了", "嗎", "呢", "吧", "啊", "呀", "哇", "喔", "哦", "噢",
        "不", "沒", "別", "很", "在",
    ]
    let converter: ChineseConverter
    public let memory: UserMemoryStore
    /// 虛詞標記 → rank 0 寫法（僅限有多種寫法的虛詞）
    let defaultWritingByTag: [String: String]
    /// 語法虛詞簇與方位詞變體全集（含 `function_word`、所有 `fw_tag` 詞條及 `{laon}` 四字形改寫、單字語氣助詞／代詞），永不寫入自組詞或靜態 Bigram 目標。
    let functionWordClusterTexts: Set<String>
    /// 虛詞文字 → 底層規範讀音集合（用於精準識別詞首／詞尾語法詞素，同時不誤傷「個人 ku gnin」「格式 kaq tzy」「辣椒 laeq tsiau」等異讀實詞）。
    private let functionWordReadingsByText: [String: Set<String>]
    static func isGrammaticalFunctionTag(_ tag: String?) -> Bool {
        guard let tag else { return false }
        return tag.hasPrefix("{")
    }

    static func isLexicalVariantTag(_ tag: String?) -> Bool {
        guard let tag else { return false }
        return tag.hasPrefix("[")
    }

    /// `(繁體字形|底層規範讀音)` → `fw_tag` 映射（用於動態選詞偏好時區分同組正字法異寫與跨組／實詞競爭）。
    private let fwTagByTextAndReading: [String: String]
    let baseSyllables: Set<String>
    let devoicedDbSyllables: Set<String>
    let dbSyllableTopScore: [String: Int]
    var acceptableInputsCache: [String: Set<String>] = [:]
    /// 未套用「蘇州口音 `suzhouOeE`」時的允許輸入集合（供逐字檢驗 `Wugniu.suzhouOeECharacters` 分歧字集）。
    var acceptableInputsWithoutSuzhouOeECache: [String: Set<String>] = [:]
    var inputToDbSyllables: [String: Set<String>] = [:]
    var initialToDbSyllables: [String: Set<String>] = [:]
    var t9PhonologyIndex: T9PhonologyIndex = .empty
    var mandarinT9Index: T9PhonologyIndex = .empty
    var mandarinInputToSyls: [String: Set<String>] = [:]
    var mandarinInitialToSyls: [String: Set<String>] = [:]
    /// 詞條快取：按詞條總數限額（約 1.5 萬條），避免鍵盤擴展長時間打字後膨脹至被系統殺掉。
    var wordCache = CostBoundedCache<[Entry]>(budget: 15_000)
    var t9WordCache = CostBoundedCache<[Entry]>(budget: 10_000)
    var t9MandarinCache = CostBoundedCache<[MandarinPart]>(budget: 6_000)
    /// 輸入 → 按詞庫證據選定的主切分與備選精確切分（見 `resolveTokenSegmentations`）。
    private var tokenChoiceCache: [String: ResolvedTokenSegmentations] = [:]
    /// Token 序列 → 整句 Viterbi 最佳路徑快取（讓 `disambiguatedTokens` 與 `bestSentences` 共用同一次計算結果）。
    var sentencePathsCache = CostBoundedCache<[SentencePath]>(budget: 8_000)
    /// 普通話 26 鍵詞條與整句快取（消除打字與鄰鍵音節格重複 SQLite 查詢）。
    var mandarinWordCache = CostBoundedCache<[MandarinPart]>(budget: 16_000)
    var mandarinSentencePathsCache = CostBoundedCache<[MandarinPath]>(budget: 8_000)
    /// 詞庫已知詞快取（避免 `recordSelection` 重複查詢 SQLite）。
    private var knownWordCache: [String: Bool] = [:]
    /// 繁體詞條 → 普通話釋義快取（消除 Emoji 與聯想預測時的重複 SQLite 查詢）。
    private var glossCache: [String: String?] = [:]
    /// 文字 → 上海話讀音標註快取（詞庫優先＋子詞／單字合成）。
    private var wuAnnotationCache: [String: String] = [:]
    private var _stagedOptions: EngineOptions
    var _options: EngineOptions
    private var lastCommittedText: String?
    private var previousLastCommittedText: String?
    /// 組字分段選詞期間由 `InputSession` 傳入的當前段前綴上下文（僅在單次 `lookupCandidates` 鎖內有效）。
    var transientComposingContext: String?
    var effectivePreviousContext: String? {
        if let transient = transientComposingContext, !transient.isEmpty {
            return transient
        }
        return lastCommittedText
    }
    private var cachedCoinedRevision: Int = -1
    var cachedCoinedByCount: [Int: [Entry]] = [:]
    private var cachedMandarinCoinedRevision: Int = -1
    var cachedMandarinCoinedByCount: [Int: [MandarinPart]] = [:]
    let hasEnglishTable: Bool
    /// 每個詞扣除 ln(語料總頻次)，使整句分數成為 unigram 對數機率之和（從 meta.log_total 讀取）。
    var segmentPenalty = 19_000

    public var options: EngineOptions {
        get { optionsLock.withLock { _stagedOptions } }
        set {
            lock.withLock {
                optionsLock.withLock { _stagedOptions = newValue }
                applyOptionsLocked(newValue)
            }
        }
    }

    /// 非阻塞暫存新選項（供鍵盤主線程呼叫，不爭用 `self.lock`），快取失效與音節表重建隨後於 `engineQueue` 上經 `applyStagedOptions()` 執行。
    @discardableResult
    public func stageOptions(_ newValue: EngineOptions) -> Bool {
        let changed = optionsLock.withLock { () -> Bool in
            guard _stagedOptions != newValue else { return false }
            _stagedOptions = newValue
            return true
        }
        if changed {
            let flag = newValue.isMandarinMode
            let t9Flag = newValue.letterLayout == .t9
            syllabifierLock.withLock {
                isMandarinLookupActive = flag
                isT9LayoutActive = t9Flag
            }
        }
        return changed
    }

    /// 於背景引擎佇列套用已暫存的選項變更（快取失效與可接受音節表重建）。
    public func applyStagedOptions() {
        lock.withLock {
            syncPendingStagedOptionsLocked()
        }
    }

    func syncPendingStagedOptionsLocked() {
        let target = optionsLock.withLock { _stagedOptions }
        if _options != target {
            applyOptionsLocked(target)
        }
    }

    private func applyOptionsLocked(_ newValue: EngineOptions) {
        guard _options != newValue else { return }
        let old = _options
        _options = newValue
        if old.isMandarinMode != newValue.isMandarinMode || old.showWuReadingInMandarin != newValue.showWuReadingInMandarin {
            let flag = newValue.isMandarinMode
            syllabifierLock.withLock {
                isMandarinLookupActive = flag
            }
            tokenChoiceCache.removeAll(keepingCapacity: true)
            sentencePathsCache.removeAll()
        }
        // 僅當影響底層讀音匹配或正字法排序的選項改變時才清空靜態詞庫快取（純簡繁切換無需清空 SQLite 快取）
        if old.scheme != newValue.scheme
            || old.distinguishesTsiedoe != newValue.distinguishesTsiedoe
            || old.accent != newValue.accent
            || old.affricateShorthand != newValue.affricateShorthand
            || old.nasalMedialShorthand != newValue.nasalMedialShorthand
            || old.palatalNasalShorthand != newValue.palatalNasalShorthand
            || old.checkedToneCoda != newValue.checkedToneCoda
            || old.toneKeyEnabled != newValue.toneKeyEnabled
            || old.enabledDomains != newValue.enabledDomains
            || old.preferredVariants != newValue.preferredVariants {
            wordCache.removeAll()
            mandarinWordCache.removeAll()
            mandarinSentencePathsCache.removeAll()
            t9WordCache.removeAll()
            t9MandarinCache.removeAll()
            tokenChoiceCache.removeAll(keepingCapacity: true)
            sentencePathsCache.removeAll()
            wuAnnotationCache.removeAll(keepingCapacity: true)
            knownWordCache.removeAll(keepingCapacity: true)
            cachedCoinedRevision = -1
            rebuildAcceptableInputsCache()
        } else if old.usesStrictToneInput != newValue.usesStrictToneInput {
            wordCache.removeAll()
            mandarinWordCache.removeAll()
            mandarinSentencePathsCache.removeAll()
            t9WordCache.removeAll()
            tokenChoiceCache.removeAll(keepingCapacity: true)
            sentencePathsCache.removeAll()
            wuAnnotationCache.removeAll(keepingCapacity: true)
        } else if old.letterLayout != newValue.letterLayout
            || old.enhancedTypoCorrection != newValue.enhancedTypoCorrection {
            let t9Flag = newValue.letterLayout == .t9
            syllabifierLock.withLock {
                isT9LayoutActive = t9Flag
            }
            tokenChoiceCache.removeAll(keepingCapacity: true)
        }
    }

    enum ToneRequirement: Int, Sendable {
        case any = 0
        case requireTone1 = 1
        case requireNonTone1 = 2
    }

    struct Entry {
        var text: String
        var simp: String
        var reading: String
        var score: Int
        var gloss: String?
        var fwTag: String?
        var source: String = "zaonhe"
        var domain: String?
        var yinping: Int = 0
    }

    public init(
        databaseURL: URL,
        t9DatabaseURL: URL? = nil,
        options: EngineOptions = EngineOptions(),
        memory: UserMemoryStore = UserMemoryStore(defaults: nil)
    ) throws {
        db = try SQLiteDatabase(readOnly: databaseURL)
        if let explicitT9 = t9DatabaseURL {
            self.t9DatabaseURL = explicitT9
        } else {
            let siblingT9 = databaseURL.deletingLastPathComponent().appendingPathComponent("navi_t9.sqlite", isDirectory: false)
            self.t9DatabaseURL = FileManager.default.fileExists(atPath: siblingT9.path) ? siblingT9 : nil
        }
        _stagedOptions = options
        _options = options
        self.memory = memory
        isT9LayoutActive = options.letterLayout == .t9

        var syllables = Set<String>()
        try db.query("SELECT text FROM syllable") { syllables.insert($0.string(0)) }
        baseSyllables = syllables
        var devSyls: Set<String> = ["leq", "neq", "liq", "noq", "maq", "laq", "laeq", "gniq"]
        try? db.query("SELECT reading, yinping FROM entry WHERE (yinping & 32767) != 0") { row in
            let rdg = row.string(0)
            let mask = row.int(1) & 0x7FFF
            for (idx, part) in rdg.split(separator: " ").enumerated() where idx < 15 && ((mask >> idx) & 1) != 0 {
                devSyls.insert(String(part))
            }
        }
        devoicedDbSyllables = devSyls
        var sylTopScores: [String: Int] = [:]
        sylTopScores.reserveCapacity(syllables.count)
        try? db.query("SELECT reading, MAX(score) FROM entry WHERE syllable_count = 1 GROUP BY reading") { row in
            sylTopScores[row.string(0)] = row.int(1)
        }
        dbSyllableTopScore = sylTopScores
        activeSyllabifier = Syllabifier(
            syllables: syllables,
            initials: Set(Wugniu.standaloneInitials(for: options.scheme, allowsSonorantDevoiced: !options.toneKeyEnabled))
        )

        var pinyin = Set<String>()
        try db.query("SELECT text FROM pinyin_syllable") { pinyin.insert($0.string(0)) }
        pinyinSyllabifier = Syllabifier(syllables: pinyin)
        pinyinInputSyllabifier = Syllabifier(syllables: pinyin, initials: Self.mandarinStandaloneInitials)
        isMandarinLookupActive = options.isMandarinMode
        var engTableExists = false
        try? db.query("SELECT 1 FROM sqlite_master WHERE type='table' AND name='english' LIMIT 1") { _ in
            engTableExists = true
        }
        hasEnglishTable = engTableExists
        var mdTopScores: [String: Int] = [:]
        mdTopScores.reserveCapacity(pinyin.count)
        try? db.query("SELECT pinyin, MAX(score) FROM mandarin WHERE domain IS NULL AND instr(pinyin, ' ') = 0 GROUP BY pinyin") { row in
            mdTopScores[row.string(0)] = row.int(1)
        }
        let builtMdT9 = Self.buildMandarinT9PhonologyIndex(
            pinyinSyllables: pinyin,
            initials: Self.mandarinStandaloneInitials,
            syllableTopScore: mdTopScores
        )
        mandarinT9Index = builtMdT9.index
        mandarinInputToSyls = builtMdT9.inputToSyls
        mandarinInitialToSyls = builtMdT9.initialToSyls
        activeMandarinT9Index = builtMdT9.index

        var t2s: [String: String] = [:]
        try db.query("SELECT k, v FROM t2s") { t2s[$0.string(0)] = $0.string(1) }
        var invariant = Set<Character>()
        try db.query("SELECT v FROM meta WHERE k = 't2s_invariant'") { invariant = Set($0.string(0)) }
        converter = ChineseConverter(table: t2s, invariant: invariant)

        var defaults: [String: String] = [:]
        var sizes: [String: Int] = [:]
        var fwTexts = Self.extraGrammarClusterWords
        var fwReadings: [String: Set<String>] = [:]
        var fwTagMap: [String: String] = [:]
        try db.query("SELECT tag, text, rank FROM function_word") { row in
            let tag = row.string(0)
            let text = row.string(1)
            sizes[tag, default: 0] += 1
            if row.int(2) == 0 { defaults[tag] = text }
            fwTexts.insert(text)
        }
        try db.query("SELECT text, reading, fw_tag FROM entry WHERE fw_tag IS NOT NULL") { row in
            let text = row.string(0)
            let reading = row.string(1)
            let tag = row.string(2)
            fwTagMap["\(text)|\(reading)"] = tag
            guard Self.isGrammaticalFunctionTag(tag) else { return }
            fwTexts.insert(text)
            fwReadings[text, default: []].insert(reading)
            if tag == "{laon_loc}" || tag == "{laon shian}" {
                let chars = Array(text)
                let syls = reading.split(separator: " ")
                if chars.count == syls.count {
                    for variantChar in [Character("丄"), Character("浪"), Character("埌"), Character("上")] {
                        var copy = chars
                        var changed = false
                        for idx in 0..<copy.count where syls[idx] == "laon" && (copy[idx] == "浪" || copy[idx] == "丄" || copy[idx] == "埌" || copy[idx] == "上") {
                            copy[idx] = variantChar
                            changed = true
                        }
                        if changed {
                            let rewritten = String(copy)
                            fwTexts.insert(rewritten)
                            fwReadings[rewritten, default: []].insert(reading)
                            fwTagMap["\(rewritten)|\(reading)"] = tag
                        }
                    }
                }
            }
        }
        for pronounReading in [
            ("我", "ngu"), ("你", "ni"), ("他", "tha"), ("她", "tha"), ("它", "tha"),
            ("這", "tse"), ("那", "na"), ("誰", "ze"), ("啥", "sa"),
            ("的", "tiq"), ("不", "peq"), ("在", "ze"), ("在", "le"),
        ] {
            fwReadings[pronounReading.0, default: []].insert(pronounReading.1)
        }
        defaults["{geq gheq}"] = "箇個"
        defaultWritingByTag = defaults.filter { sizes[$0.key, default: 0] > 1 }
        functionWordClusterTexts = fwTexts
        functionWordReadingsByText = fwReadings
        fwTagByTextAndReading = fwTagMap

        try db.query("SELECT v FROM meta WHERE k = 'log_total'") { segmentPenalty = Int($0.string(0)) ?? segmentPenalty }
        rebuildAcceptableInputsCache()
    }

    private func rebuildAcceptableInputsCache() {
        var map: [String: Set<String>] = [:]
        var noSuzhouMap: [String: Set<String>] = [:]
        var inToDb: [String: Set<String>] = [:]
        var initMap: [String: Set<String>] = [:]
        var syllabifierVocab = Set<String>()
        map.reserveCapacity(baseSyllables.count)
        let scheme = _options.scheme
        let shorthand = _options.usesAffricateShorthand
        let nasalMedial = _options.usesNasalMedialShorthand
        let palatalNasal = _options.usesPalatalNasalShorthand
        let coda = _options.checkedToneCoda
        let allowsDevoiced = !_options.toneKeyEnabled
        for s in baseSyllables {
            let canDevoice = devoicedDbSyllables.contains(s)
            var accepted = Wugniu.acceptableInputs(
                for: s,
                distinguishesTsiedoe: _options.distinguishesTsiedoe,
                accent: _options.accent,
                scheme: scheme,
                checkedToneCoda: coda,
                nasalMedialShorthand: nasalMedial,
                palatalNasalShorthand: palatalNasal,
                allowsSonorantDevoiced: allowsDevoiced && canDevoice
            )
            if shorthand { accepted = Wugniu.applyAffricateShorthand(accepted) }
            map[s] = accepted
            if _options.accent.suzhouOeE {
                var plainAccent = _options.accent
                plainAccent.suzhouOeE = false
                var plainAccepted = Wugniu.acceptableInputs(
                    for: s,
                    distinguishesTsiedoe: _options.distinguishesTsiedoe,
                    accent: plainAccent,
                    scheme: scheme,
                    checkedToneCoda: coda,
                    nasalMedialShorthand: nasalMedial,
                    palatalNasalShorthand: palatalNasal,
                    allowsSonorantDevoiced: allowsDevoiced && canDevoice
                )
                if shorthand { plainAccepted = Wugniu.applyAffricateShorthand(plainAccepted) }
                noSuzhouMap[s] = plainAccepted
            }
            syllabifierVocab.formUnion(accepted)
            if !_options.distinguishesTsiedoe || _options.accent.mergesIeI {
                // 保留合併前的 -ie 以維持既有攔截；不分尖團時，被禁尖音不可作完整音節，但仍可拆成聲母與後續音節。
                var unmergedAccent = _options.accent
                unmergedAccent.mergesIeI = false
                var unmerged = Wugniu.acceptableInputs(
                    for: s,
                    distinguishesTsiedoe: true,
                    accent: unmergedAccent,
                    scheme: scheme,
                    checkedToneCoda: coda,
                    nasalMedialShorthand: nasalMedial,
                    palatalNasalShorthand: palatalNasal,
                    allowsSonorantDevoiced: allowsDevoiced && canDevoice
                )
                if shorthand { unmerged = Wugniu.applyAffricateShorthand(unmerged) }
                if !_options.distinguishesTsiedoe {
                    unmerged = unmerged.filter {
                        !Wugniu.isDisallowedSyllable(
                            $0,
                            distinguishesTsiedoe: false,
                            accent: unmergedAccent,
                            affricateShorthand: shorthand,
                            scheme: scheme,
                            toneKeyEnabled: _options.toneKeyEnabled
                        )
                    }
                }
                syllabifierVocab.formUnion(unmerged)
            }
            // 脣音容錯只放寬完整音節（vu／wu、vi→we），不擴大單打聲母 v／w 的範圍，以免 wi 等簡拼改變
            var labialAliases = Set<String>()
            if _options.accent.labialVW {
                var plain = _options.accent
                plain.labialVW = false
                var base = Wugniu.acceptableInputs(
                    for: s,
                    distinguishesTsiedoe: _options.distinguishesTsiedoe,
                    accent: plain,
                    scheme: scheme,
                    checkedToneCoda: coda,
                    nasalMedialShorthand: nasalMedial,
                    palatalNasalShorthand: palatalNasal,
                    allowsSonorantDevoiced: allowsDevoiced && canDevoice
                )
                if shorthand { base = Wugniu.applyAffricateShorthand(base) }
                labialAliases = accepted.subtracting(base)
            }
            for acc in accepted {
                inToDb[acc, default: []].insert(s)
                if labialAliases.contains(acc) { continue }
                if Wugniu.isStandaloneSonorantYinping(acc, scheme: scheme) { continue }
                if Wugniu.isNonStandaloneSonorantDevoiced(acc, scheme: scheme) {
                    if allowsDevoiced {
                        if acc.hasPrefix("lh") {
                            initMap["lh", default: []].insert(s)
                        } else if scheme == .wugniu, acc.hasPrefix("kn") {
                            initMap["kn", default: []].insert(s)
                        }
                    }
                    continue
                }
                let (initStr, _) = Wugniu.splitInitialFinal(acc, scheme: scheme)
                if !initStr.isEmpty {
                    initMap[initStr, default: []].insert(s)
                } else if let first = acc.first {
                    initMap[String(first), default: []].insert(s)
                }
            }
        }
        var initials = Set(Wugniu.standaloneInitials(for: scheme, allowsSonorantDevoiced: allowsDevoiced))
        var disallowedStandalonePartials = Set<String>()
        if scheme == .qianNairong && !_options.accent.qianVFh {
            initials.remove("v")
        }
        if shorthand {
            // 擦音簡打整套重新映射：單打聲母同樣只認 tz／ts／z，不再認 tsh／zh
            initials.subtract(["tsh", "zh"])
            initials.insert("tz")
        }
        if palatalNasal {
            // 鼻音省略：不再將 gn／ny 視為獨立單打輔音或未完雙輔音前綴，按常規輔音切分（如 gn → g n、ny → n y）
            initials.subtract(["gn", "ny"])
            initMap.removeValue(forKey: "gn")
            initMap.removeValue(forKey: "ny")
            disallowedStandalonePartials.formUnion(["gn", "ny"])
        }
        acceptableInputsCache = map
        acceptableInputsWithoutSuzhouOeECache = noSuzhouMap
        inputToDbSyllables = inToDb
        initialToDbSyllables = initMap
        let updatedSyllabifier = Syllabifier(
            syllables: syllabifierVocab,
            initials: initials,
            disallowedStandalonePartials: disallowedStandalonePartials
        )
        let updatedT9Index = Self.buildT9PhonologyIndex(
            options: _options,
            acceptableInputsCache: map,
            initialToDbSyllables: initMap,
            initials: initials,
            dbSyllableTopScore: dbSyllableTopScore
        )
        t9PhonologyIndex = updatedT9Index
        let t9Flag = _options.letterLayout == .t9
        syllabifierLock.withLock {
            activeSyllabifier = updatedSyllabifier
            activeT9Index = updatedT9Index
            isT9LayoutActive = t9Flag
        }
    }

    /// 詞庫音節不在快取時（極少見），按當前設定即時推導可接受的輸入。
    func uncachedAcceptableInputs(for entrySyl: String) -> Set<String> {
        let forms = Wugniu.acceptableInputs(
            for: entrySyl,
            distinguishesTsiedoe: _options.distinguishesTsiedoe,
            accent: _options.accent,
            scheme: _options.scheme,
            checkedToneCoda: _options.checkedToneCoda,
            nasalMedialShorthand: _options.usesNasalMedialShorthand,
            palatalNasalShorthand: _options.usesPalatalNasalShorthand,
            allowsSonorantDevoiced: !_options.toneKeyEnabled && devoicedDbSyllables.contains(entrySyl)
        )
        return _options.usesAffricateShorthand ? Wugniu.applyAffricateShorthand(forms) : forms
    }

    @inline(__always)
    func isDisallowedInputSyllable(_ syllable: String) -> Bool {
        Wugniu.isDisallowedSyllable(
            syllable,
            distinguishesTsiedoe: _options.distinguishesTsiedoe,
            accent: _options.accent,
            affricateShorthand: _options.usesAffricateShorthand,
            scheme: _options.scheme,
            toneKeyEnabled: _options.toneKeyEnabled
        )
    }

    // MARK: - InputEngine

    public func lookup(_ input: String, limit: Int) -> LookupResult {
        lookupCandidates(input, limit: limit, touchSamples: [:])
    }

    public func lookup(_ input: String, limit: Int, alternatives: [Int: Character]) -> LookupResult {
        lookupCandidates(input, limit: limit, alternatives: alternatives)
    }

    public func lookup(_ input: String, limit: Int, touchSamples: [Int: KeyTouchSample]) -> LookupResult {
        lookupCandidates(input, limit: limit, touchSamples: touchSamples)
    }

    private func lookupCandidates(_ input: String, limit: Int) -> LookupResult {
        lookupCandidates(input, limit: limit, touchSamples: [:])
    }

    public func isPlausibleContinuation(after rawInput: String, next: Character) -> Bool {
        let (wuSyl, isMandarin) = syllabifierLock.withLock { (activeSyllabifier, isMandarinLookupActive) }
        let target = isMandarin ? pinyinInputSyllabifier : wuSyl
        return target.isPlausibleContinuation(after: rawInput, next: next)
    }

    public func convertToActiveScript(_ traditionalText: String) -> String {
        guard !traditionalText.isEmpty else { return "" }
        let activeScript = options.script
        return activeScript == .simplified ? converter.toSimplified(traditionalText) : traditionalText
    }

    func annotateMandarinCandidateWuReadingsLocked(_ candidates: inout [Candidate], maxCount: Int = Int.max) {
        guard _options.showWuReadingInMandarin, !candidates.isEmpty else { return }
        var annotatedCount = 0
        for i in candidates.indices {
            guard annotatedCount < maxCount else { break }
            guard candidates[i].kind == .mandarin, !candidates[i].isEmoji, candidates[i].wuReading == nil else { continue }
            let wu = computeWuReadingAnnotationLocked(for: candidates[i].traditionalText, allowSimpFallback: false)
            if !wu.isEmpty {
                candidates[i].wuReading = wu
            }
            annotatedCount += 1
        }
    }

    public func wuReadingAnnotation(for text: String) -> String {
        guard !text.isEmpty else { return "" }
        return lock.withLock {
            syncPendingStagedOptionsLocked()
            return computeWuReadingAnnotationLocked(for: text, allowSimpFallback: true)
        }
    }

    /// 按鍵容錯查詢入口：統一交由 `compute` 內的預算受控音節格（Syllable Lattice）處理。
    /// - 開啟「增強糾錯」（預設）時，高置信度糾錯可直接升任第 1 候選並動態投射預編輯分詞；
    /// - 關閉「增強糾錯」時，仍執行同一套音節格糾錯（支援複合聲母與多詞長句），但鎖定保留原字面第 1 候選與原分詞，糾錯結果一律置於第 2–3 位。
    public func lookupCandidates(_ input: String, limit: Int, alternatives: [Int: Character]) -> LookupResult {
        var samples: [Int: KeyTouchSample] = [:]
        samples.reserveCapacity(alternatives.count)
        for (idx, ch) in alternatives {
            samples[idx] = KeyTouchSample(alt1: ch, penalty1: 1200)
        }
        return lookupCandidates(input, limit: limit, touchSamples: samples)
    }

    public func lookupCandidates(_ input: String, limit: Int, touchSamples: [Int: KeyTouchSample]) -> LookupResult {
        lookupCandidates(input, limit: limit, touchSamples: touchSamples, composingContext: nil)
    }

    public func lookupCandidates(
        _ input: String,
        limit: Int,
        touchSamples: [Int: KeyTouchSample],
        composingContext: String?
    ) -> LookupResult {
        lock.withLock {
            syncPendingStagedOptionsLocked()
            transientComposingContext = composingContext
            defer { transientComposingContext = nil }
            return (try? compute(input, limit: limit, touchSamples: touchSamples)) ?? LookupResult()
        }
    }

    public func candidates(for input: String, limit: Int) -> [Candidate] {
        lookup(input, limit: limit).candidates
    }

    /// 純記憶體即時分詞（不等待 `self.lock`，不查 SQLite），用於主線程在每次按鍵時零延遲更新預編輯文字。
    public func fastPreeditDisplay(for input: String) -> String {
        let (wuSyl, t9Idx, mdT9Idx, isMandarin, isT9) = syllabifierLock.withLock {
            (activeSyllabifier, activeT9Index, activeMandarinT9Index, isMandarinLookupActive, isT9LayoutActive)
        }
        let hasDigits = input.contains { ("2"..."9").contains($0) }
        if isMandarin {
            if isT9 || hasDigits {
                return Self.fastT9PreeditDisplay(for: input, syllabifier: pinyinInputSyllabifier, t9Index: mdT9Idx)
            }
            let parsed = ParsedInput(input)
            let seg = pinyinInputSyllabifier.segment(parsed.letters, forced: parsed.forced)
            return Self.formatPreedit(tokens: seg.tokens, parsed: parsed, fallbackSeg: seg)
        }
        if isT9 || hasDigits {
            return Self.fastT9PreeditDisplay(for: input, syllabifier: wuSyl, t9Index: t9Idx)
        }
        let parsed = ParsedInput(input)
        let seg = wuSyl.segment(parsed.letters, forced: parsed.forced)
        return Self.formatPreedit(tokens: seg.tokens, parsed: parsed, fallbackSeg: seg)
    }

    public func preeditDisplay(for input: String) -> String {
        lookupCandidates(input, limit: 5, touchSamples: [:]).preedit ?? fastPreeditDisplay(for: input)
    }

    private static func formatPreedit(
        tokens: [Syllabifier.Token],
        parsed: ParsedInput,
        fallbackSeg: Syllabifier.Segmentation,
        scheme: RomanizationScheme = .wugniu
    ) -> String {
        if !tokens.isEmpty {
            var out = ""
            for (idx, tok) in tokens.enumerated() {
                if idx > 0 {
                    let prevEnd = tokens[idx - 1].end
                    if let cnt = parsed.apostropheCounts[prevEnd], cnt > 0 {
                        out += String(repeating: "'", count: cnt)
                    } else {
                        out += " "
                    }
                }
                var piece: String
                if tok.start >= 0, tok.end <= parsed.letters.count, tok.start < tok.end {
                    piece = parsed.letterString(tok.start..<tok.end)
                } else {
                    piece = tok.text
                }
                if parsed.tone1Ends.contains(tok.end) {
                    piece = Wugniu.applyAcuteAccent(piece, scheme: scheme)
                }
                out += piece
            }
            if let tailCnt = parsed.apostropheCounts[parsed.letters.count], tailCnt > 0 {
                out += String(repeating: "'", count: tailCnt)
            }
            return out
        }
        var out = (fallbackSeg.syllables + (fallbackSeg.trailingPartial.isEmpty ? [] : [fallbackSeg.trailingPartial]))
            .joined(separator: " ")
        if let tailCnt = parsed.apostropheCounts[parsed.letters.count], tailCnt > 0 {
            out += String(repeating: "'", count: tailCnt)
        }
        return out
    }

    /// 判斷指定繁體詞條是否屬於虛詞簇（含正字法異寫、`{laon_loc}` 方位詞與核心語法代詞／助詞）。初始化後唯讀免鎖。
    public func isFunctionWordCluster(_ traditionalText: String) -> Bool {
        functionWordClusterTexts.contains(traditionalText)
    }

    private func isKnownLexiconWordLocked(_ traditionalText: String, input: String = "", canonicalReading: String? = nil) -> Bool {
        guard traditionalText.count >= 2 else { return true }
        if let canonicalReading, !canonicalReading.isEmpty {
            let cacheKey = "\(traditionalText)|r:\(canonicalReading)"
            if let cached = knownWordCache[cacheKey] {
                return cached
            }
            var existsWithReading = false
            try? db.query(
                "SELECT source, domain FROM entry WHERE text = ? AND reading = ? LIMIT 8",
                [.text(traditionalText), .text(canonicalReading)]
            ) { row in
                if existsWithReading { return }
                let probe = Entry(
                    text: traditionalText,
                    simp: traditionalText,
                    reading: canonicalReading,
                    score: 0,
                    gloss: nil,
                    fwTag: nil,
                    source: row.string(0),
                    domain: row.optionalString(1)
                )
                if filterAndScoreDomain(probe) != nil {
                    existsWithReading = true
                }
            }
            if knownWordCache.count > 1024 { knownWordCache.removeAll() }
            knownWordCache[cacheKey] = existsWithReading
            return existsWithReading
        }
        if let cached = knownWordCache[traditionalText] {
            return cached
        }
        var exists = false
        try? db.query("SELECT source, domain FROM entry WHERE text = ? LIMIT 8", [.text(traditionalText)]) { row in
            if exists { return }
            let probe = Entry(
                text: traditionalText,
                simp: traditionalText,
                reading: "",
                score: 0,
                gloss: nil,
                fwTag: nil,
                source: row.string(0),
                domain: row.optionalString(1)
            )
            if filterAndScoreDomain(probe) != nil {
                exists = true
            }
        }
        if !exists {
            let domainClause = mandarinDomainSQLClause()
            // 若帶拼音索引先走 mandarin_key 索引（微秒級），否則在背景引擎佇列直接查 mmap 唯讀表，不預載 11.3 萬條字串進記憶體
            if !input.isEmpty {
                try? db.query("SELECT domain FROM mandarin WHERE replace(pinyin, ' ', '') = ? AND text = ? \(domainClause) LIMIT 4", [.text(input), .text(traditionalText)]) { row in
                    if filterAndScoreMandarinDomain(score: 0, domain: row.optionalString(0)) != nil {
                        exists = true
                    }
                }
            }
            if !exists {
                try? db.query("SELECT domain FROM mandarin WHERE text = ? \(domainClause) LIMIT 4", [.text(traditionalText)]) { row in
                    if filterAndScoreMandarinDomain(score: 0, domain: row.optionalString(0)) != nil {
                        exists = true
                    }
                }
            }
        }
        if knownWordCache.count > 1024 { knownWordCache.removeAll() }
        knownWordCache[traditionalText] = exists
        return exists
    }

    /// 將任意方案／口音合流／簡打下的候選讀音正規化為底層詞庫吳語學堂音節（優先採用 `Candidate.canonicalReading` 無損值；
    /// 對舊版升級記憶無 `canonicalHint` 者，逐字比對詞庫單字讀音以還原尖團與未合流母音，如 `("相", "shian") → "sian"`、`("白", "bah") → "baq"`）。
    private func canonicalizeReadingLocked(rawReading: String, canonicalHint: String?, traditionalText: String) -> String {
        if let hint = canonicalHint, !hint.isEmpty {
            let hintSyls = hint.split(separator: " ").map { Wugniu.indexSyllable(String($0)) }
            if !hintSyls.isEmpty, hintSyls.allSatisfy({ baseSyllables.contains($0) }) {
                return hintSyls.joined(separator: " ")
            }
        }
        let rawSyls = rawReading.split(separator: " ").map(String.init)
        guard !rawSyls.isEmpty else { return "" }
        let chars = Array(traditionalText)
        let hasAlignedChars = chars.count == rawSyls.count

        var resolved: [String] = []
        resolved.reserveCapacity(rawSyls.count)
        for (idx, syl) in rawSyls.enumerated() {
            let lowerSyl = syl.lowercased()
            let indexed = Wugniu.indexSyllable(lowerSyl)

            if hasAlignedChars {
                let chStr = String(chars[idx])
                var charDbSyllables: [String] = []
                try? db.query(
                    "SELECT reading FROM entry WHERE text = ? AND syllable_count = 1 ORDER BY reading_weight DESC, score DESC LIMIT 8",
                    [.text(chStr)]
                ) { row in
                    let r = row.string(0)
                    if !charDbSyllables.contains(r) {
                        charDbSyllables.append(r)
                    }
                }
                if charDbSyllables.contains(indexed) {
                    resolved.append(indexed)
                    continue
                }
                var matchedCharSyl: String?
                for dbSyl in charDbSyllables {
                    if Self.legacySyllableMatches(rawInputSyl: lowerSyl, canonicalDbSyl: dbSyl) {
                        matchedCharSyl = dbSyl
                        break
                    }
                }
                if let matchedCharSyl {
                    resolved.append(matchedCharSyl)
                    continue
                }
            }

            if baseSyllables.contains(indexed) {
                resolved.append(indexed)
                continue
            }
            if let candidates = inputToDbSyllables[lowerSyl], !candidates.isEmpty {
                resolved.append(candidates.sorted().first!)
                continue
            }
            resolved.append(indexed)
        }
        return resolved.joined(separator: " ")
    }

    /// 供舊版記憶升級遷移時判定某個舊存檔音節（可能為學堂團音／新派合流、協會式或錢拼）是否對應某單字的底層詞庫音節。
    private static func legacySyllableMatches(rawInputSyl: String, canonicalDbSyl: String) -> Bool {
        if Wugniu.indexSyllable(rawInputSyl) == canonicalDbSyl { return true }
        var permissiveAccent = AccentOptions.newStyle
        permissiveAccent.suzhouOeE = true
        permissiveAccent.labialVW = true
        permissiveAccent.qianOuAu = true
        permissiveAccent.qianShZ = true
        permissiveAccent.qianVFh = true
        for scheme in RomanizationScheme.allCases {
            for tsiedoe in [false, true] {
                let forms = Wugniu.acceptableInputs(
                    for: canonicalDbSyl,
                    distinguishesTsiedoe: tsiedoe,
                    accent: permissiveAccent,
                    scheme: scheme,
                    nasalMedialShorthand: true,
                    palatalNasalShorthand: scheme != .qianNairong
                )
                if forms.contains(rawInputSyl) { return true }
                if scheme != .qianNairong, Wugniu.applyAffricateShorthand(forms).contains(rawInputSyl) {
                    return true
                }
            }
        }
        return false
    }

    private func inferYinpingMaskLocked(text: String, canonicalReading: String) -> Int {
        let chars = Array(text)
        let syls = canonicalReading.split(separator: " ").map(String.init)
        guard chars.count == syls.count, chars.count <= 15 else { return 0 }
        var t1Mask = 0
        var dualMask = 0
        for (idx, (ch, syl)) in zip(chars, syls).enumerated() {
            var charYinping: Int?
            try? db.query(
                "SELECT yinping FROM entry WHERE text = ? AND reading = ? ORDER BY reading_weight DESC, score DESC LIMIT 1",
                [.text(String(ch)), .text(syl)]
            ) { row in
                charYinping = row.int(0)
            }
            if let y = charYinping {
                if (y & 1) != 0 { t1Mask |= (1 << idx) }
                if ((y >> 16) & 1) != 0 { dualMask |= (1 << idx) }
            }
        }
        return t1Mask | (dualMask << 16)
    }

    /// 檢查詞條整體或首尾音節是否為語法虛詞簇詞素（如「勿曉得」「儂箇𡍲」「搿個人」「勒海喫飯」「早浪好」「喫飯哉」），
    /// 同時藉由 `(字形, 底層讀音)` 雙重比對放行「個人 ku gnin」「格式 kaq tzy」「辣椒 laeq tsiau」等異音實詞。
    private func containsFunctionWordMorphemeLocked(text: String, canonicalReading: String) -> Bool {
        if functionWordClusterTexts.contains(text) {
            return true
        }
        let chars = Array(text)
        let syls = canonicalReading.split(separator: " ").map(String.init)
        guard chars.count == syls.count, chars.count >= 2 else { return false }

        // 檢查詞首 1–2 字語法虛詞（如 勿+曉得、搿個+人、勒海+喫飯、我+歡喜、早浪+好）
        for prefixLen in 1...min(2, chars.count - 1) {
            let subText = String(chars[0..<prefixLen])
            let subReading = syls[0..<prefixLen].joined(separator: " ")
            if let fwReadings = functionWordReadingsByText[subText], fwReadings.contains(subReading) {
                return true
            }
        }
        // 檢查詞尾 1–2 字語法虛詞／助詞／方位詞（如 儂+箇𡍲、喫飯+哉、好+伐、歡喜+儂、桌+丄向）
        for suffixLen in 1...min(2, chars.count - 1) {
            let start = chars.count - suffixLen
            let subText = String(chars[start..<chars.count])
            let subReading = syls[start..<chars.count].joined(separator: " ")
            if let fwReadings = functionWordReadingsByText[subText], fwReadings.contains(subReading) {
                return true
            }
        }
        return false
    }

    private static func isCleanWordText(_ text: String, maxLen: Int) -> Bool {
        guard !text.isEmpty, text.count <= maxLen else { return false }
        for scalar in text.unicodeScalars {
            if scalar.properties.isWhitespace || scalar.properties.isEmojiPresentation || (scalar.properties.isEmoji && scalar.value > 0x00FF) {
                return false
            }
            if CharacterSet.punctuationCharacters.contains(scalar) || CharacterSet.symbols.contains(scalar) {
                return false
            }
        }
        return true
    }

    private func isEligibleBigramContext(_ prev: String) -> Bool {
        let body = prev.hasPrefix("md:") ? String(prev.dropFirst(3)) : prev
        return Self.isCleanWordText(body, maxLen: 8)
    }

    private func isEligibleBigramTarget(_ target: String) -> Bool {
        guard Self.isCleanWordText(target, maxLen: 6) else { return false }
        return !functionWordClusterTexts.contains(target)
    }

    private func isKnownMandarinWordLocked(_ traditionalText: String, pinyinKey: String = "") -> Bool {
        guard traditionalText.count >= 2 else { return true }
        let domainClause = mandarinDomainSQLClause()
        var exists = false
        if !pinyinKey.isEmpty {
            try? db.query(
                "SELECT domain FROM mandarin WHERE replace(pinyin, ' ', '') = ? AND text = ? \(domainClause) LIMIT 4",
                [.text(pinyinKey), .text(traditionalText)]
            ) { row in
                if filterAndScoreMandarinDomain(score: 0, domain: row.optionalString(0)) != nil {
                    exists = true
                }
            }
        } else {
            try? db.query(
                "SELECT domain FROM mandarin WHERE text = ? \(domainClause) LIMIT 4",
                [.text(traditionalText)]
            ) { row in
                if filterAndScoreMandarinDomain(score: 0, domain: row.optionalString(0)) != nil {
                    exists = true
                }
            }
        }
        return exists
    }

    private func matchesMandarinMemoryInput(_ input: String, pinyin: String) -> Bool {
        let p = ParsedInput(input)
        guard !p.letters.isEmpty else { return false }
        let compactLetters = String(p.letters)
        let compactPinyin = pinyin.replacingOccurrences(of: " ", with: "")
        if compactPinyin == compactLetters {
            return true
        }
        let seg = pinyinInputSyllabifier.segment(p.letters, forced: p.forced)
        if matchesMandarinTokens(seg.tokens, pinyin: pinyin) {
            return true
        }
        if p.letters.count <= 18 {
            for alt in pinyinInputSyllabifier.exactSyllableSegmentations(p.letters, forced: p.forced, maxExtraSyllables: 2, limit: 12) {
                if matchesMandarinTokens(alt, pinyin: pinyin) {
                    return true
                }
            }
        }
        return false
    }

    private func validatedCoinedTupleLocked(
        input: String,
        candidate: Candidate
    ) -> (input: String, traditionalText: String, canonicalReading: String)? {
        guard !candidate.isEmoji,
              !candidate.containsFunctionWord,
              !input.isEmpty else {
            return nil
        }
        let trad = candidate.traditionalText
        guard (2...5).contains(trad.count),
              Self.isCleanWordText(trad, maxLen: 5),
              !functionWordClusterTexts.contains(trad) else {
            return nil
        }

        if _options.isMandarinMode {
            guard candidate.kind == .mandarin else { return nil }
            let normPy = candidate.reading.lowercased()
                .split(separator: " ")
                .map(String.init)
                .filter { !$0.isEmpty }
            guard normPy.count == trad.count,
                  normPy.allSatisfy({ pinyinSyllabifier.syllables.contains($0) }) else {
                return nil
            }
            let joinedPy = normPy.joined(separator: " ")
            let isLiteralMatch = input.contains(where: { ("2"..."9").contains($0) })
                ? matchesMandarinT9MemoryInput(input, pinyin: joinedPy)
                : matchesMandarinMemoryInput(input, pinyin: joinedPy)
            guard isLiteralMatch else { return nil }
            let compactKey = normPy.joined()
            guard !isKnownMandarinWordLocked(trad, pinyinKey: compactKey) else { return nil }
            return ("md:\(compactKey)", trad, joinedPy)
        }

        guard candidate.kind == .lexicon else { return nil }
        let canonical = canonicalizeReadingLocked(
            rawReading: candidate.reading,
            canonicalHint: candidate.canonicalReading,
            traditionalText: trad
        )
        let syls = canonical.split(separator: " ").map(String.init)
        guard syls.count == trad.count,
              syls.allSatisfy({ baseSyllables.contains($0) }) else {
            return nil
        }
        // 若提供的是組字按鍵輸入，必須與讀音字面匹配（鄰鍵糾錯候選不寫入自組詞）
        let isLiteralMatch: Bool
        if input.contains(where: { ("2"..."9").contains($0) }) {
            isLiteralMatch = matchesT9MemoryInput(input, entryReading: canonical, entryText: trad)
                || matchesT9MemoryInput(input, entryReading: candidate.reading, entryText: trad)
        } else {
            let parsed = ParsedInput(input)
            isLiteralMatch = matchesAnyExactSegmentation(parsed, entryReading: canonical, entryText: trad)
                || matchesAnyExactSegmentation(parsed, entryReading: candidate.reading, entryText: trad)
        }
        guard isLiteralMatch else { return nil }
        guard !containsFunctionWordMorphemeLocked(text: trad, canonicalReading: canonical) else {
            return nil
        }
        let canonicalKey = syls.joined()
        guard !isKnownLexiconWordLocked(trad, input: canonicalKey, canonicalReading: canonical) else {
            return nil
        }
        return (canonicalKey, trad, canonical)
    }

    /// 一次性深度清洗從舊版升級或舊備份導入的打字記憶（鎖內版本）：
    /// 1. 剔除舊版誤標為 `isUserCoined == true` 的語法虛詞短語（如「勿曉得」「儂箇𡍲」「搿個人」「早浪好」）與已在詞庫中的既有詞；
    /// 2. 將真正保留下來的用戶自組詞（含舊版以協會式／錢拼／合流團音存儲者）逐字還原為規範吳語學堂音節與索引鍵，完整保留原有使用次數 `count`；
    /// 3. 剔除舊版 `bigrams` 中的虛詞簇、語氣詞與 Emoji 目標，僅保留純實詞上下文搭配（同時完整保留 `"md:"` 普通話自組詞與 Bigram）。
    @discardableResult
    private func migrateUpgradedMemoryLocked() -> (changed: Bool, stats: UserMemoryStore.Stats) {
        guard memory.needsLexiconMigration else {
            return (false, UserMemoryStore.Stats())
        }
        let outcome = memory.applyLexiconMigration { rawUnigrams, rawBigrams in
            var cleanedUnigrams: [String: [UserMemoryStore.LearnedItem]] = [:]
            for (rawKey, items) in rawUnigrams {
                let isMandarinBucket = rawKey.hasPrefix("md:")
                for item in items {
                    let trad = item.text
                    guard item.isUserCoined,
                          item.count > 0,
                          (2...5).contains(trad.count),
                          Self.isCleanWordText(trad, maxLen: 5),
                          !functionWordClusterTexts.contains(trad) else {
                        continue
                    }
                    if isMandarinBucket {
                        let pySyls = item.reading.lowercased().split(separator: " ").map(String.init)
                        guard pySyls.count == trad.count,
                              pySyls.allSatisfy({ pinyinSyllabifier.syllables.contains($0) }) else {
                            continue
                        }
                        let normPy = pySyls.joined(separator: " ")
                        let mdKey = "md:\(pySyls.joined())"
                        guard !isKnownMandarinWordLocked(trad, pinyinKey: pySyls.joined()) else {
                            continue
                        }
                        let migratedItem = UserMemoryStore.LearnedItem(
                            text: trad,
                            reading: normPy,
                            count: item.count,
                            lastUsed: item.lastUsed,
                            isUserCoined: true
                        )
                        var bucket = cleanedUnigrams[mdKey] ?? []
                        if let idx = bucket.firstIndex(where: { $0.text == trad }) {
                            bucket[idx].count = max(bucket[idx].count, migratedItem.count)
                            bucket[idx].lastUsed = max(bucket[idx].lastUsed, migratedItem.lastUsed)
                        } else {
                            bucket.append(migratedItem)
                        }
                        cleanedUnigrams[mdKey] = bucket
                        continue
                    }
                    let canonical = canonicalizeReadingLocked(
                        rawReading: item.reading,
                        canonicalHint: nil,
                        traditionalText: trad
                    )
                    let syls = canonical.split(separator: " ").map(String.init)
                    guard syls.count == trad.count,
                          syls.allSatisfy({ baseSyllables.contains($0) }),
                          !containsFunctionWordMorphemeLocked(text: trad, canonicalReading: canonical) else {
                        continue
                    }
                    let canonicalKey = syls.joined()
                    guard !canonicalKey.isEmpty,
                          !isKnownLexiconWordLocked(trad, input: canonicalKey) else {
                        continue
                    }
                    let migratedItem = UserMemoryStore.LearnedItem(
                        text: trad,
                        reading: canonical,
                        count: item.count,
                        lastUsed: item.lastUsed,
                        isUserCoined: true
                    )
                    var bucket = cleanedUnigrams[canonicalKey] ?? []
                    if let idx = bucket.firstIndex(where: { $0.text == trad }) {
                        bucket[idx].count = max(bucket[idx].count, migratedItem.count)
                        bucket[idx].lastUsed = max(bucket[idx].lastUsed, migratedItem.lastUsed)
                        bucket[idx].reading = canonical
                    } else {
                        bucket.append(migratedItem)
                    }
                    cleanedUnigrams[canonicalKey] = bucket
                }
            }

            var cleanedBigrams: [String: [String: UserMemoryStore.BigramStat]] = [:]
            for (prev, nextMap) in rawBigrams where isEligibleBigramContext(prev) {
                var validNext: [String: UserMemoryStore.BigramStat] = [:]
                for (nextWord, stat) in nextMap where stat.count > 0 && isEligibleBigramTarget(nextWord) {
                    validNext[nextWord] = stat
                }
                if !validNext.isEmpty {
                    cleanedBigrams[prev] = validNext
                }
            }
            return (cleanedUnigrams, cleanedBigrams)
        }
        if outcome.changed {
            cachedCoinedRevision = -1
            cachedMandarinCoinedRevision = -1
            wordCache.removeAll()
            tokenChoiceCache.removeAll(keepingCapacity: true)
            sentencePathsCache.removeAll()
        }
        return outcome
    }

    /// 對升級上來或剛從舊版備份導入／恢復的記憶執行一次性詞庫清洗並落盤。
    @discardableResult
    public func migrateUpgradedMemoryIfNeeded() -> UserMemoryStore.Stats {
        guard memory.needsLexiconMigration else { return memory.stats() }
        let outcome = lock.withLock {
            syncPendingStagedOptionsLocked()
            return migrateUpgradedMemoryLocked()
        }
        if outcome.changed {
            memory.flush()
        }
        return outcome.stats
    }

    func refreshCoinedIndexIfNeededLocked() {
        if memory.needsLexiconMigration {
            let outcome = migrateUpgradedMemoryLocked()
            if outcome.changed {
                memory.flushAsync()
            }
        }
        let snap = memory.coinedSnapshot()
        if snap.revision != cachedCoinedRevision {
            var byCount: [Int: [Entry]] = [:]
            for (rawKey, item) in snap.items where !rawKey.hasPrefix("md:") {
                guard item.isUserCoined,
                      (2...5).contains(item.text.count),
                      !functionWordClusterTexts.contains(item.text) else {
                    continue
                }
                let canonical = canonicalizeReadingLocked(
                    rawReading: item.reading,
                    canonicalHint: nil,
                    traditionalText: item.text
                )
                let syls = canonical.split(separator: " ")
                guard syls.count == item.text.count,
                      syls.allSatisfy({ baseSyllables.contains(String($0)) }),
                      !containsFunctionWordMorphemeLocked(text: item.text, canonicalReading: canonical) else {
                    continue
                }
                let entry = Entry(
                    text: item.text,
                    simp: converter.toSimplified(item.text),
                    reading: canonical,
                    score: 24_500 + min(item.count, 20) * 600,
                    gloss: nil,
                    fwTag: nil,
                    source: "user",
                    domain: nil,
                    yinping: inferYinpingMaskLocked(text: item.text, canonicalReading: canonical)
                )
                byCount[syls.count, default: []].append(entry)
            }
            cachedCoinedByCount = byCount
            cachedCoinedRevision = snap.revision
        }

        if snap.revision != cachedMandarinCoinedRevision {
            var mdByCount: [Int: [MandarinPart]] = [:]
            for (rawKey, item) in snap.items where rawKey.hasPrefix("md:") {
                guard item.isUserCoined,
                      (2...5).contains(item.text.count),
                      !functionWordClusterTexts.contains(item.text) else {
                    continue
                }
                let syls = item.reading.lowercased().split(separator: " ").map(String.init)
                guard syls.count == item.text.count,
                      syls.allSatisfy({ pinyinSyllabifier.syllables.contains($0) }) else {
                    continue
                }
                let part = MandarinPart(
                    text: item.text,
                    simp: converter.toSimplified(item.text),
                    pinyin: syls.joined(separator: " "),
                    score: 16_500 + min(item.count, 20) * 600,
                    isUserMemory: true
                )
                mdByCount[syls.count, default: []].append(part)
            }
            cachedMandarinCoinedByCount = mdByCount
            cachedMandarinCoinedRevision = snap.revision
        }
    }

    func matchingMandarinCoinedEntriesLocked(tokens: [Syllabifier.Token]) -> [MandarinPart] {
        let k = tokens.count
        guard (2...5).contains(k) else { return [] }
        refreshCoinedIndexIfNeededLocked()
        guard let bucket = cachedMandarinCoinedByCount[k], !bucket.isEmpty else { return [] }
        return bucket.filter { matchesMandarinTokens(tokens, pinyin: $0.pinyin) }
    }

    private func matchingCoinedEntriesLocked(
        tokens: [Syllabifier.Token],
        toneReqs: [ToneRequirement]
    ) -> [Entry] {
        let k = tokens.count
        guard (2...5).contains(k) else { return [] }
        refreshCoinedIndexIfNeededLocked()
        guard let bucket = cachedCoinedByCount[k], !bucket.isEmpty else { return [] }
        return bucket.filter { e in
            matchesToneRequirements(toneReqs, yinpingMask: e.yinping)
                && matchesTokens(tokens, entryReading: e.reading, entryText: e.text)
        }
    }

    private func matchingCoinedEntriesLocked(
        syllables: [String],
        toneReqs: [ToneRequirement]
    ) -> [Entry] {
        let k = syllables.count
        guard (2...5).contains(k) else { return [] }
        refreshCoinedIndexIfNeededLocked()
        guard let bucket = cachedCoinedByCount[k], !bucket.isEmpty else { return [] }
        return bucket.filter { e in
            matchesToneRequirements(toneReqs, yinpingMask: e.yinping)
                && matchesActiveAccent(inputSyllables: syllables, entryReading: e.reading, entryText: e.text)
        }
    }

    /// 判定某繁體寫法是否符合當前正字法偏好（供動態選詞偏好過濾同組非首選異寫，如 `{veq}` 設為「弗」時不因偶選「勿」而覆蓋正字法）。
    private func isPreferredOrthographicForm(tag: String, text: String, reading: String, opts: EngineOptions) -> Bool {
        let prefs = opts.effectivePreferredVariants
        let prefGeq = prefs["{geq}"] ?? defaultWritingByTag["{geq}"] ?? "箇"
        let prefE = prefs["{e}"] ?? defaultWritingByTag["{e}"] ?? "埃"
        let prefGhaLi = prefs["{gha li}"] ?? defaultWritingByTag["{gha li}"] ?? "何裏"
        let prefTaq = prefs["{taeq}"] ?? defaultWritingByTag["{taeq}"] ?? "𡍲"
        let prefLaon = prefs["{laon}（上面）"] ?? prefs["{laon}"] ?? defaultWritingByTag["{laon}（上面）"] ?? defaultWritingByTag["{laon}"] ?? "丄"
        let prefClf = prefs["{gheq}（量詞）"] ?? defaultWritingByTag["{gheq}（量詞）"] ?? "個"
        let prefPoss = prefs["{gheq}（所屬）"] ?? prefs["{gheq}"] ?? defaultWritingByTag["{gheq}（所屬）"] ?? "个"
        let prefYi = prefs["{yi}"] ?? defaultWritingByTag["{yi}"] ?? "伊"
        let prefPeq = prefs["{peq}"] ?? defaultWritingByTag["{peq}"] ?? "撥"

        if tag == "{laon_loc}" {
            return rewriteLocativeLaon(in: text, reading: reading, prefLaon: prefLaon) == text
        }
        if tag == "{fw_phrase}" {
            return rewriteFunctionWordPhrase(in: text, reading: reading, opts: opts) == text
        }
        if let explicit = prefs[tag] {
            return text == explicit
        }
        if tag == "{laon}" {
            return text == prefLaon
        }
        if tag == "{laon shian}" {
            return text.hasPrefix(prefLaon)
        }
        if tag == "{gheq}" {
            return text == prefPoss || text == prefClf
        }
        var matchedCompound = false
        var penalty = 0
        if tag.hasPrefix("{geq ") {
            matchedCompound = true
            if !text.hasPrefix(prefGeq) { penalty += 1 }
        } else if tag.hasPrefix("{e ") {
            matchedCompound = true
            if !text.hasPrefix(prefE) { penalty += 1 }
        } else if tag.hasPrefix("{gha li ") {
            matchedCompound = true
            if !text.hasPrefix(prefGhaLi) { penalty += 1 }
        } else if tag == "{yi la}" {
            matchedCompound = true
            if !text.hasPrefix(prefYi) { penalty += 1 }
        } else if tag.hasPrefix("{peq ") {
            matchedCompound = true
            if !text.hasPrefix(prefPeq) { penalty += 1 }
            if tag == "{peq yi}", !text.hasSuffix(prefYi) { penalty += 1 }
        }
        if tag.hasSuffix(" gheq}") {
            matchedCompound = true
            if !text.hasSuffix(prefClf) { penalty += 1 }
        } else if tag.hasSuffix(" taeq}") {
            matchedCompound = true
            if !text.hasSuffix(prefTaq) { penalty += 1 }
        }
        if matchedCompound {
            return penalty == 0
        }
        if let fallback = defaultWritingByTag[tag] {
            return text == fallback
        }
        return true
    }

    /// 計算候選詞條在動態選詞偏好表中的目標識別鍵：
    /// - 帶正字法組標籤（`fw_tag`）者：僅當前正字法首選寫法參與，並以 `"tag:{...}"` 儲存，切換正字法預設時自動連動到新字形；
    /// - 多字組合含正字法變體詞素者：若符合當前正字法首選寫法，轉為 `"tpl:..."` 正字法模板鍵（如 `"tpl:{veq}曉得"`），既能記住用戶選詞偏好，切換正字法時又自動連動不凍結舊字形；偶選非首選異寫則回傳 `nil`；
    /// - 一般實詞／無異寫組的單字或語氣詞組合（如「了」「老」「好呀」「好啦」）：以 `"text:..."` 儲存，隨習慣動態調整。
    func selectionPreferenceTargetLocked(text: String, reading: String, explicitTag: String?) -> String? {
        let resolvedTag = explicitTag ?? fwTagByTextAndReading["\(text)|\(reading)"]
        if let tag = resolvedTag {
            if Self.isLexicalVariantTag(tag) {
                return "text:\(text)"
            }
            guard isPreferredOrthographicForm(tag: tag, text: text, reading: reading, opts: _options) else {
                return nil
            }
            if tag == "{gheq}" || tag == "{leq}" || tag == "{fen}" || tag == "{tse}" || tag == "{ku}" {
                return "text:\(text)"
            }
            if tag == "{fw_phrase}" {
                return multiCharOrthographyTemplateTargetLocked(text: text, canonicalReading: reading)
            }
            if tag == "{laon_loc}" {
                let normalized = text
                    .replacingOccurrences(of: "丄", with: "浪")
                    .replacingOccurrences(of: "埌", with: "浪")
                    .replacingOccurrences(of: "上", with: "浪")
                return "loc:\(normalized)"
            }
            return "tag:\(tag)"
        }
        if text.count >= 2, !reading.isEmpty {
            return multiCharOrthographyTemplateTargetLocked(text: text, canonicalReading: reading)
        }
        return "text:\(text)"
    }

    private func multiCharOrthographyTemplateTargetLocked(text: String, canonicalReading: String) -> String? {
        let chars = Array(text)
        let syls = canonicalReading.split(separator: " ").map(String.init)
        guard chars.count == syls.count, chars.count >= 2 else {
            return text.count <= 12 ? "text:\(text)" : nil
        }
        let literalTags: Set<String> = ["{gheq}", "{leq}", "{fen}", "{tse}", "{ku}"]
        var template = ""
        var hasTemplateTag = false
        var i = 0
        while i < chars.count {
            var matchedSpan = 0
            for len in stride(from: min(2, chars.count - i), through: 1, by: -1) {
                let subText = String(chars[i..<(i + len)])
                let subReading = syls[i..<(i + len)].joined(separator: " ")
                guard let tag = fwTagByTextAndReading["\(subText)|\(subReading)"],
                      Self.isGrammaticalFunctionTag(tag),
                      tag != "{fw_phrase}" else {
                    continue
                }
                if tag == "{laon_loc}" {
                    guard isPreferredOrthographicForm(tag: tag, text: subText, reading: subReading, opts: _options) else {
                        return nil
                    }
                    let normalized = subText
                        .replacingOccurrences(of: "丄", with: "{laon}")
                        .replacingOccurrences(of: "浪", with: "{laon}")
                        .replacingOccurrences(of: "埌", with: "{laon}")
                        .replacingOccurrences(of: "上", with: "{laon}")
                    template += normalized
                    hasTemplateTag = true
                    matchedSpan = len
                    break
                }
                if defaultWritingByTag[tag] != nil, !literalTags.contains(tag) {
                    guard isPreferredOrthographicForm(tag: tag, text: subText, reading: subReading, opts: _options) else {
                        // 偶選違反當前正字法預設的異寫（如 `{veq}=弗` 時偶選「勿曉得」），不寫入偏好以免覆蓋正字法設定
                        return nil
                    }
                    template += tag
                    hasTemplateTag = true
                    matchedSpan = len
                    break
                }
            }
            if matchedSpan > 0 {
                i += matchedSpan
            } else {
                template.append(chars[i])
                i += 1
            }
        }
        if hasTemplateTag {
            let key = "tpl:\(template)"
            return key.count <= 24 ? key : nil
        }
        return "text:\(text)"
    }

    private func validatedSelectionPrefLocked(
        input: String,
        candidate: Candidate
    ) -> (inputKey: String, target: String)? {
        guard !candidate.isEmoji else { return nil }
        let trad = candidate.traditionalText
        guard Self.isCleanWordText(trad, maxLen: 6) else { return nil }
        let isT9Input = input.contains { ("2"..."9").contains($0) }

        if _options.isMandarinMode {
            guard candidate.kind == .mandarin else { return nil }
            let normKey: String
            if isT9Input {
                let cleaned = String(input.lowercased().filter { ("a"..."z").contains($0) || ("2"..."9").contains($0) })
                normKey = cleaned.isEmpty ? "" : "mdt9:\(cleaned)"
            } else {
                let cleaned = UserMemoryStore.normalizeKey(input)
                normKey = cleaned.isEmpty ? "" : "md:\(cleaned)"
            }
            guard !normKey.isEmpty, normKey.count <= 25 else { return nil }
            let normPy = candidate.reading.lowercased().split(separator: " ").map(String.init).joined(separator: " ")
            guard !normPy.isEmpty else { return nil }
            let isLiteralMatch = isT9Input
                ? matchesMandarinT9MemoryInput(input, pinyin: normPy)
                : matchesMandarinMemoryInput(input, pinyin: normPy)
            guard isLiteralMatch else { return nil }
            return (normKey, "text:\(trad)")
        }

        guard candidate.kind == .lexicon else { return nil }
        let normKey: String
        if isT9Input {
            let cleaned = String(input.lowercased().filter { ("a"..."z").contains($0) || ("2"..."9").contains($0) })
            normKey = cleaned.isEmpty ? "" : "t9:\(cleaned)"
        } else {
            normKey = UserMemoryStore.normalizeKey(input)
        }
        guard (1...20).contains(normKey.count) else {
            return nil
        }
        let canonical = canonicalizeReadingLocked(
            rawReading: candidate.reading,
            canonicalHint: candidate.canonicalReading,
            traditionalText: trad
        )
        let isLiteralMatch: Bool
        if isT9Input {
            isLiteralMatch = (!canonical.isEmpty && matchesT9MemoryInput(input, entryReading: canonical, entryText: trad))
                || (!candidate.reading.isEmpty && matchesT9MemoryInput(input, entryReading: candidate.reading, entryText: trad))
        } else {
            let parsed = ParsedInput(input)
            guard !parsed.letters.isEmpty else { return nil }
            isLiteralMatch = (!canonical.isEmpty && matchesAnyExactSegmentation(parsed, entryReading: canonical, entryText: trad))
                || (!candidate.reading.isEmpty && matchesAnyExactSegmentation(parsed, entryReading: candidate.reading, entryText: trad))
        }
        guard isLiteralMatch else { return nil }
        let effectiveReading = canonical.isEmpty ? candidate.reading : canonical
        guard let target = selectionPreferenceTargetLocked(text: trad, reading: effectiveReading, explicitTag: nil) else {
            return nil
        }
        return (normKey, target)
    }

    public func recordCommittedTurn(segments: [Candidate], composed: Candidate?, previousContext: String?) {
        lock.withLock {
            syncPendingStagedOptionsLocked()
            if segments.contains(where: { $0.kind == .english })
                && segments.allSatisfy({ $0.isEmoji || $0.kind == .english }) {
                return
            }
            let eligibleSegments = segments.filter { $0.kind != .english }
            let beforeUnigramRev = memory.coinedSnapshot().revision
            previousLastCommittedText = lastCommittedText
            let startPrev = previousContext ?? lastCommittedText

            var coinedTuple: (input: String, traditionalText: String, canonicalReading: String)?
            if let composed, composed.kind != .english {
                coinedTuple = validatedCoinedTupleLocked(input: composed.matchedInput, candidate: composed)
            }

            var bigramsToRecord: [(previous: String, current: String)] = []
            var selectionUpdates: [(inputKey: String, target: String)] = []
            let isMandarin = _options.isMandarinMode
            let expectedKind: CandidateKind = isMandarin ? .mandarin : .lexicon

            if let coined = coinedTuple {
                if let prev = startPrev {
                    let storedPrev = isMandarin ? "md:\(prev)" : prev
                    if isEligibleBigramContext(storedPrev), isEligibleBigramTarget(coined.traditionalText) {
                        bigramsToRecord.append((storedPrev, coined.traditionalText))
                    }
                }
            } else {
                var rolling = startPrev
                for seg in eligibleSegments where !seg.isEmoji {
                    if let prev = rolling {
                        let storedPrev = isMandarin ? "md:\(prev)" : prev
                        if isEligibleBigramContext(storedPrev), isEligibleBigramTarget(seg.traditionalText) {
                            bigramsToRecord.append((storedPrev, seg.traditionalText))
                        }
                    }
                    rolling = seg.traditionalText
                }
            }

            for seg in eligibleSegments where !seg.isEmoji && !seg.matchedInput.isEmpty {
                if let sp = validatedSelectionPrefLocked(input: seg.matchedInput, candidate: seg) {
                    selectionUpdates.append(sp)
                    if !isMandarin {
                        let trad = seg.traditionalText
                        let canonical = canonicalizeReadingLocked(
                            rawReading: seg.reading,
                            canonicalHint: seg.canonicalReading,
                            traditionalText: trad
                        )
                        let effectiveReading = canonical.isEmpty ? seg.reading : canonical
                        if let tag = fwTagByTextAndReading["\(trad)|\(effectiveReading)"] ?? fwTagByTextAndReading["\(trad)|\(seg.reading)"],
                           Self.isLexicalVariantTag(tag) {
                            selectionUpdates.append((inputKey: "lx:\(tag)", target: "text:\(trad)"))
                        }
                    }
                }
            }
            if eligibleSegments.count >= 2,
               eligibleSegments.allSatisfy({ !$0.isEmoji && $0.kind == expectedKind && !$0.matchedInput.isEmpty && !$0.reading.isEmpty }) {
                let fullTrad = eligibleSegments.map(\.traditionalText).joined()
                if (2...6).contains(fullTrad.count) {
                    let fullInput = eligibleSegments.map(\.matchedInput).joined()
                    let fullDisp = eligibleSegments.map(\.reading).joined(separator: " ")
                    let fullCanon = eligibleSegments.map { $0.canonicalReading ?? $0.reading }.joined(separator: " ")
                    let syntheticFull = Candidate(
                        text: eligibleSegments.map(\.text).joined(),
                        traditionalText: fullTrad,
                        reading: fullDisp,
                        canonicalReading: fullCanon,
                        matchedInput: fullInput,
                        kind: expectedKind
                    )
                    if let fullSP = validatedSelectionPrefLocked(input: fullInput, candidate: syntheticFull),
                       !selectionUpdates.contains(where: { $0.inputKey == fullSP.inputKey && $0.target == fullSP.target }) {
                        selectionUpdates.append(fullSP)
                    }
                }
            }

            memory.recordTurn(coinedWord: coinedTuple, bigrams: bigramsToRecord, selectionPrefs: selectionUpdates)
            if let coined = coinedTuple {
                lastCommittedText = coined.traditionalText
            } else {
                let finalText = eligibleSegments.filter { !$0.isEmoji }.map(\.traditionalText).joined()
                if !finalText.isEmpty {
                    lastCommittedText = finalText
                }
            }

            let afterUnigramRev = memory.coinedSnapshot().revision
            if afterUnigramRev != beforeUnigramRev || !selectionUpdates.isEmpty {
                wordCache.removeAll()
                t9WordCache.removeAll()
                t9MandarinCache.removeAll()
            }
            tokenChoiceCache.removeAll(keepingCapacity: true)
            sentencePathsCache.removeAll()
        }
    }

    public func recordSelection(input: String, candidate: Candidate, previousContext: String? = nil) {
        var adjusted = candidate
        if adjusted.matchedInput.isEmpty && !input.isEmpty {
            adjusted.matchedInput = input
        }
        recordCommittedTurn(
            segments: [adjusted],
            composed: input.isEmpty ? nil : adjusted,
            previousContext: previousContext
        )
    }

    public func undoLastSelection() {
        lock.withLock {
            syncPendingStagedOptionsLocked()
            guard memory.undoLastTurn() else { return }
            lastCommittedText = previousLastCommittedText
            previousLastCommittedText = nil
            cachedCoinedRevision = -1
            cachedMandarinCoinedRevision = -1
            wordCache.removeAll()
            mandarinWordCache.removeAll()
            mandarinSentencePathsCache.removeAll()
            t9WordCache.removeAll()
            t9MandarinCache.removeAll()
            tokenChoiceCache.removeAll(keepingCapacity: true)
            sentencePathsCache.removeAll()
        }
    }

    @discardableResult
    public func removeUserMemoryCandidate(_ candidate: Candidate) -> Bool {
        guard candidate.isUserMemory, !candidate.traditionalText.isEmpty else { return false }
        let removed = memory.removeLearnedEntries(
            text: candidate.traditionalText,
            canonicalReading: candidate.canonicalReading,
            persistAsync: true
        )
        guard removed else { return false }
        lock.withLock {
            cachedCoinedRevision = -1
            cachedMandarinCoinedRevision = -1
            wordCache.removeAll()
            mandarinWordCache.removeAll()
            mandarinSentencePathsCache.removeAll()
            t9WordCache.removeAll()
            t9MandarinCache.removeAll()
            tokenChoiceCache.removeAll(keepingCapacity: true)
            sentencePathsCache.removeAll()
        }
        return true
    }

    /// 跨進程重新載入打字記憶（如主 App 刪除詞條或從 iCloud 恢復後，鍵盤 `viewWillAppear` 時排入引擎佇列執行）。
    public func reloadMemoryIfNeeded() {
        let beforeRev = memory.coinedSnapshot().revision
        memory.reloadIfNeeded()
        if memory.needsLexiconMigration {
            _ = migrateUpgradedMemoryIfNeeded()
            return
        }
        let afterRev = memory.coinedSnapshot().revision
        guard afterRev != beforeRev else { return }
        lock.withLock {
            cachedCoinedRevision = -1
            cachedMandarinCoinedRevision = -1
            wordCache.removeAll()
            mandarinWordCache.removeAll()
            mandarinSentencePathsCache.removeAll()
            t9WordCache.removeAll()
            t9MandarinCache.removeAll()
            tokenChoiceCache.removeAll(keepingCapacity: true)
            sentencePathsCache.removeAll()
        }
    }

    /// 在無後續輸入時，根據剛上屏的上下文詞彙：
    /// 1. 保留該目標詞彙對應的語義 Emoji（供用戶上屏詞彙後直接點選）；
    /// 2. 結合用戶 Bigram 記憶、詞庫前綴續寫與滬語語法搭配模型推薦後續候選字詞。
    public func predictions(after context: String, limit: Int = 24) -> [Candidate] {
        lock.withLock {
            syncPendingStagedOptionsLocked()
            return (try? computePredictions(after: context, limit: limit)) ?? []
        }
    }

    /// 鍵盤出現時於背景預熱：SQLite B-Tree 頁快取在毫秒內完成並立即釋放引擎鎖，
    /// 多維語義 Emoji 向量索引改於獨立背景執行緒預熱，絕不長時間佔用 `engineQueue` 阻塞首鍵上屏。
    public func warmUp() {
        var didMigrate = false
        lock.withLock {
            syncPendingStagedOptionsLocked()
            if memory.needsLexiconMigration {
                didMigrate = migrateUpgradedMemoryLocked().changed
            }
            _ = try? words(forSyllables: ["non", "hau"], limit: 8)
            _ = try? words(forSyllables: ["zaon"], limit: 8)
            _ = try? mandarinWords(forTokens: [.init(text: "shi", start: 0, end: 3, kind: .syllable)], limit: 8)
            if _options.letterLayout == .t9 {
                warmUpT9Locked()
            }
        }
        if didMigrate {
            memory.flushAsync()
        }
    }

    /// 釋放可重建的快取（鍵盤收起或收到記憶體警告時調用）：詞條／切分／整句快取、釋義快取與 SQLite 頁快取。
    public func trimMemory() {
        lock.withLock {
            wordCache.removeAll()
            mandarinWordCache.removeAll()
            mandarinSentencePathsCache.removeAll()
            t9WordCache.removeAll()
            t9MandarinCache.removeAll()
            tokenChoiceCache.removeAll()
            sentencePathsCache.removeAll()
            knownWordCache.removeAll()
            glossCache.removeAll()
            wuAnnotationCache.removeAll()
            db.releaseMemory()
            t9State?.db.releaseMemory()
        }
    }

    public func clearMemory() {
        lock.withLock {
            memory.clear()
            cachedCoinedRevision = -1
            cachedCoinedByCount.removeAll()
            cachedMandarinCoinedRevision = -1
            cachedMandarinCoinedByCount.removeAll()
            lastCommittedText = nil
            previousLastCommittedText = nil
            wordCache.removeAll()
            mandarinWordCache.removeAll()
            mandarinSentencePathsCache.removeAll()
            t9WordCache.removeAll()
            t9MandarinCache.removeAll()
            tokenChoiceCache.removeAll(keepingCapacity: true)
            sentencePathsCache.removeAll()
        }
    }

    /// 整串是否為合法的漢語拼音全拼（每個音節完整）。
    public func isFullMandarinPinyin(_ input: String) -> Bool {
        let letters = Array(input.lowercased().filter { $0 != "'" })
        guard !letters.isEmpty else { return false }
        return pinyinSyllabifier.segment(letters).trailingPartial.isEmpty
    }

    /// 詞庫查詢（如 `kasan.noadiah.com`：支援漢字、拼音、普通話釋義檢索，讀音根據當前「分尖團」與「拼音方案」即時顯示）。
    public func searchLexicon(_ query: String, limit: Int = 150) -> [LexiconEntry] {
        lock.withLock {
            syncPendingStagedOptionsLocked()
            return (try? performLexiconSearch(query, limit: limit)) ?? []
        }
    }

    private func performLexiconSearch(_ query: String, limit: Int) throws -> [LexiconEntry] {
        let opts = _options
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var out: [LexiconEntry] = []
        var seen = Set<String>()
        let parsedRomanization = Wugniu.parseRomanizationSearchQuery(trimmed)
        let hasExplicitToneQuery: Bool = if let parsedRomanization {
            parsedRomanization.normalizedRaw.contains("´") || !parsedRomanization.acuteLetterIndices.isEmpty
        } else {
            false
        }
        let showsToneAccents = opts.toneKeyEnabled || hasExplicitToneQuery
        let prefLaon = opts.effectivePreferredVariants["{laon}（上面）"]
            ?? opts.effectivePreferredVariants["{laon}"]
            ?? defaultWritingByTag["{laon}（上面）"]
            ?? defaultWritingByTag["{laon}"]
            ?? "丄"

        func appendEntry(
            text: String,
            simp: String,
            reading: String,
            score: Int,
            gloss: String?,
            source: String = "zaonhe",
            domain: String? = nil,
            yinping: Int = 0,
            fwTag: String? = nil,
            toneFilter: [ToneRequirement] = []
        ) {
            guard matchesToneRequirements(toneFilter, yinpingMask: yinping) else { return }
            let entry = Entry(text: text, simp: simp, reading: reading, score: score, gloss: gloss, fwTag: fwTag, source: source, domain: domain, yinping: yinping)
            guard var filtered = filterAndScoreDomain(entry) else { return }
            if filtered.fwTag == "{laon_loc}" {
                let rewritten = rewriteLocativeLaon(in: filtered.text, reading: filtered.reading, prefLaon: prefLaon)
                if rewritten != filtered.text {
                    filtered.text = rewritten
                    filtered.simp = converter.toSimplified(rewritten)
                }
            } else if filtered.fwTag == "{fw_phrase}" {
                let rewritten = rewriteFunctionWordPhrase(in: filtered.text, reading: filtered.reading, opts: opts)
                if rewritten != filtered.text {
                    filtered.text = rewritten
                    filtered.simp = converter.toSimplified(rewritten)
                }
            }
            let displayText = opts.script == .simplified ? filtered.simp : filtered.text
            let displayGloss = filtered.gloss.flatMap { g -> String? in
                guard !g.isEmpty else { return nil }
                return opts.script == .simplified ? converter.toSimplified(g) : g
            }

            let t1Mask = yinping & 0x7FFF
            let dualMask = (yinping >> 16) & 0x7FFF
            let masksToEmit: [Int]
            if !showsToneAccents {
                masksToEmit = [0]
            } else if dualMask != 0 && !filtered.reading.contains(" ") {
                // 單字同音雙調（如「看 khoe / khóe」「囡 noe / nhoe」「旛 ve / ve1」）：
                // 若查詢已指定陰平則只顯示陰平讀音，否則同時列出平聲與非陰平兩讀供詞典查閱
                if toneFilter.first == .requireTone1 {
                    masksToEmit = [t1Mask]
                } else if toneFilter.first == .requireNonTone1 {
                    masksToEmit = [0]
                } else {
                    masksToEmit = [0, t1Mask]
                }
            } else {
                // 精校詞條顯示完整陰平；純合成多字詞若含雙調字則僅對無歧義陰平音節標重音（若搜尋顯式指定某位陰平亦一併標出）
                var displayMask = t1Mask & ~dualMask
                for (idx, req) in toneFilter.enumerated() where idx < 15 && req == .requireTone1 {
                    if ((t1Mask >> idx) & 1) != 0 {
                        displayMask |= (1 << idx)
                    }
                }
                masksToEmit = [displayMask]
            }

            for mask in masksToEmit {
                let displayReading = Wugniu.displayReading(
                    filtered.reading,
                    distinguishesTsiedoe: opts.distinguishesTsiedoe,
                    accent: opts.accent,
                    scheme: opts.scheme,
                    checkedToneCoda: opts.checkedToneCoda,
                    text: filtered.text,
                    yinpingMask: mask
                )
                let dedupKey = "\(displayText)|\(displayReading)"
                guard seen.insert(dedupKey).inserted else { continue }
                out.append(LexiconEntry(displayText, displayReading, filtered.score, comment: displayGloss))
            }
        }

        if trimmed.isEmpty {
            try db.query(
                "SELECT text, COALESCE(simp, text), reading, score, gloss, source, domain, yinping, fw_tag FROM entry WHERE gloss IS NOT NULL AND gloss != '' ORDER BY score DESC LIMIT ?",
                [.int(limit * 2)]
            ) { row in
                appendEntry(
                    text: row.string(0),
                    simp: row.string(1),
                    reading: row.string(2),
                    score: row.int(3),
                    gloss: row.optionalString(4),
                    source: row.string(5),
                    domain: row.optionalString(6),
                    yinping: row.int(7),
                    fwTag: row.optionalString(8)
                )
            }
            return Array(out.prefix(limit))
        }

        if let parsedRomanization {
            let p = ParsedInput(parsedRomanization.normalizedRaw)
            if !p.letters.isEmpty {
                let resolvedSearchSegs = resolveTokenSegmentations(p)
                let tokens = resolvedSearchSegs.primary
                let hasImplicitDevoicedTone = tokens.contains {
                    !isDisallowedInputSyllable($0.text)
                        && Wugniu.isSonorantYinpingInput($0.text, scheme: opts.scheme, checkedToneCoda: opts.checkedToneCoda)
                }
                func searchToneReqs(for seq: [Syllabifier.Token]) -> [ToneRequirement] {
                    guard hasExplicitToneQuery || seq.contains(where: {
                        !isDisallowedInputSyllable($0.text)
                            && Wugniu.isSonorantYinpingInput($0.text, scheme: opts.scheme, checkedToneCoda: opts.checkedToneCoda)
                    }) else { return [] }
                    return seq.map { tok in
                        if p.tone1Ends.contains(tok.end)
                            || parsedRomanization.acuteLetterIndices.contains(where: { tok.start <= $0 && $0 < tok.end })
                            || (!isDisallowedInputSyllable(tok.text) && Wugniu.isSonorantYinpingInput(tok.text, scheme: opts.scheme, checkedToneCoda: opts.checkedToneCoda)) {
                            return .requireTone1
                        }
                        return .any
                    }
                }
                let queryToneReqs = searchToneReqs(for: tokens)

                let exactMatches = try words(forTokens: tokens, toneReqs: queryToneReqs, limit: limit)
                // 先加入常用精確音節匹配（或前 8 個高頻單字／詞），保留空間給高頻多音節詞（如「謝謝」、「儂好」）
                for (idx, e) in exactMatches.enumerated() where idx < 8 || e.score >= 7800 {
                    appendEntry(text: e.text, simp: e.simp, reading: e.reading, score: e.score, gloss: e.gloss, source: e.source, domain: e.domain, yinping: e.yinping, toneFilter: queryToneReqs)
                }
                for altSeq in (resolvedSearchSegs.equalCountAlternatives + resolvedSearchSegs.antiGluedAlternatives) {
                    let altReqs = searchToneReqs(for: altSeq)
                    for e in try words(forTokens: altSeq, toneReqs: altReqs, limit: 8) where e.score >= 4200 {
                        appendEntry(text: e.text, simp: e.simp, reading: e.reading, score: e.score, gloss: e.gloss, source: e.source, domain: e.domain, yinping: e.yinping, fwTag: e.fwTag, toneFilter: altReqs)
                    }
                }

                let pyKey = String(p.letters)
                // 普通話拼音反查詞條（當查詢未帶吳拼「´」陰平標記時啟用）
                if !hasExplicitToneQuery {
                    let domainClause = mandarinDomainSQLClause()
                    let queryLimit = _options.enabledDomains.isEmpty ? 12 : 24
                    var mandarinScored: [(mandarinText: String, score: Int)] = []
                    try db.query(
                        "SELECT text, score, domain FROM mandarin WHERE replace(pinyin, ' ', '') = ? \(domainClause) ORDER BY score DESC LIMIT ?",
                        [.text(pyKey), .int(queryLimit)]
                    ) { row in
                        guard let adjScore = filterAndScoreMandarinDomain(score: row.int(1), domain: row.optionalString(2)) else { return }
                        mandarinScored.append((row.string(0), adjScore))
                    }
                    if !_options.enabledDomains.isEmpty {
                        mandarinScored.sort { $0.score > $1.score }
                    }
                    for mText in mandarinScored.prefix(12).map(\.mandarinText) {
                        try db.query(
                            "SELECT text, COALESCE(simp, text), reading, score, gloss, source, domain, yinping, fw_tag FROM entry WHERE text = ? ORDER BY reading_weight DESC, score DESC LIMIT 4",
                            [.text(mText)]
                        ) { row in
                            appendEntry(
                                text: row.string(0),
                                simp: row.string(1),
                                reading: row.string(2),
                                score: row.int(3),
                                gloss: row.optionalString(4),
                                source: row.string(5),
                                domain: row.optionalString(6),
                                yinping: row.int(7),
                                fwTag: row.optionalString(8)
                            )
                        }
                    }
                }

                // 補充讀音前綴匹配的多音節詞條（如查 non 時列出「儂好 non hau」、查 tháon / thaon´ 時精準列出「湯糰 tháon doe」而不混入「燙傷」）
                if out.count < limit, pyKey.count >= 2, tokens.allSatisfy({ $0.kind == .syllable }),
                   !tokens.contains(where: { isDisallowedInputSyllable($0.text) }) {
                    let minSylCount = max(2, tokens.count + 1)
                    var fuzzyPrefixes: [String] = []
                    var canBuildPrefix = true
                    if opts.scheme == .wugniu && opts.checkedToneCoda.effective(for: .wugniu) == .q && !hasImplicitDevoicedTone {
                        fuzzyPrefixes = [tokens.map { Wugniu.fuzzySyllable(Wugniu.indexSyllable($0.text)) }.joined()]
                    } else {
                        fuzzyPrefixes = [""]
                        for tok in tokens {
                            guard let dbSyls = inputToDbSyllables[tok.text], !dbSyls.isEmpty else {
                                canBuildPrefix = false
                                break
                            }
                            let fs = Set(dbSyls.map(Wugniu.fuzzySyllable))
                            var next: [String] = []
                            for pfx in fuzzyPrefixes {
                                for f in fs { next.append(pfx + f) }
                            }
                            fuzzyPrefixes = Array(next.prefix(16))
                        }
                    }
                    if canBuildPrefix {
                        for fp in fuzzyPrefixes {
                            try db.query(
                                "SELECT text, COALESCE(simp, text), reading, score, gloss, source, domain, yinping, fw_tag FROM entry WHERE syllable_count >= ? AND fuzzy_key >= ? AND fuzzy_key < ? ORDER BY score DESC LIMIT 80",
                                [.int(minSylCount), .text(fp), .text(fp + "{")]
                            ) { row in
                                let text = row.string(0)
                                let reading = row.string(2)
                                let yinping = row.int(7)
                                guard matchesToneRequirements(queryToneReqs, yinpingMask: yinping) else { return }
                                if hasImplicitDevoicedTone {
                                    let rdgSyls = reading.split(separator: " ").prefix(tokens.count).joined(separator: " ")
                                    let pfxText = String(text.prefix(tokens.count))
                                    guard matchesTokens(tokens, entryReading: rdgSyls, entryText: pfxText) else { return }
                                } else {
                                    let disp = Wugniu.displayReading(reading, distinguishesTsiedoe: opts.distinguishesTsiedoe, accent: opts.accent, scheme: opts.scheme, checkedToneCoda: opts.checkedToneCoda, text: text)
                                    guard disp.replacingOccurrences(of: " ", with: "").hasPrefix(pyKey) else { return }
                                }
                                appendEntry(
                                    text: text,
                                    simp: row.string(1),
                                    reading: reading,
                                    score: row.int(3),
                                    gloss: row.optionalString(4),
                                    source: row.string(5),
                                    domain: row.optionalString(6),
                                    yinping: yinping,
                                    fwTag: row.optionalString(8),
                                    toneFilter: queryToneReqs
                                )
                            }
                        }
                    }
                }
                for e in exactMatches {
                    appendEntry(text: e.text, simp: e.simp, reading: e.reading, score: e.score, gloss: e.gloss, source: e.source, domain: e.domain, yinping: e.yinping, fwTag: e.fwTag, toneFilter: queryToneReqs)
                }
            }
            return Array(out.prefix(limit))
        }

        // 漢字或普通話釋義檢索：
        // 1. 精確漢字匹配（列出該字／詞在詞庫中的全部讀音，按讀音權重與詞頻排序；若輸入異寫如「勿曉得／邊浪向／搿辰光／阿里搭」，同步檢索基準正字）
        let canonicalQuery = Self.canonicalizeOrthographySearchQuery(trimmed)
        let exactQueryTerms = canonicalQuery != trimmed ? [trimmed, canonicalQuery] : [trimmed]
        for qTerm in exactQueryTerms {
            try db.query(
                "SELECT text, COALESCE(simp, text), reading, score, gloss, source, domain, yinping, fw_tag FROM entry WHERE text = ? OR simp = ? ORDER BY reading_weight DESC, score DESC LIMIT 50",
                [.text(qTerm), .text(qTerm)]
            ) { row in
                appendEntry(
                    text: row.string(0),
                    simp: row.string(1),
                    reading: row.string(2),
                    score: row.int(3),
                    gloss: row.optionalString(4),
                    source: row.string(5),
                    domain: row.optionalString(6),
                    yinping: row.int(7),
                    fwTag: row.optionalString(8)
                )
            }
        }

        // 2. 普通話釋義（gloss）匹配
        try db.query(
            "SELECT text, COALESCE(simp, text), reading, score, gloss, source, domain, yinping, fw_tag FROM entry WHERE gloss LIKE ? ORDER BY score DESC LIMIT 80",
            [.text("%\(trimmed)%")]
        ) { row in
            appendEntry(
                text: row.string(0),
                simp: row.string(1),
                reading: row.string(2),
                score: row.int(3),
                gloss: row.optionalString(4),
                source: row.string(5),
                domain: row.optionalString(6),
                yinping: row.int(7),
                fwTag: row.optionalString(8)
            )
        }

        // 3. 詞首匹配與包含匹配
        if out.count < limit {
            for qTerm in exactQueryTerms {
                try db.query(
                    "SELECT text, COALESCE(simp, text), reading, score, gloss, source, domain, yinping, fw_tag FROM entry WHERE text LIKE ? OR simp LIKE ? ORDER BY score DESC LIMIT 80",
                    [.text("\(qTerm)%"), .text("\(qTerm)%")]
                ) { row in
                    appendEntry(
                        text: row.string(0),
                        simp: row.string(1),
                        reading: row.string(2),
                        score: row.int(3),
                        gloss: row.optionalString(4),
                        source: row.string(5),
                        domain: row.optionalString(6),
                        yinping: row.int(7),
                        fwTag: row.optionalString(8)
                    )
                }
            }
        }
        if out.count < limit {
            for qTerm in exactQueryTerms {
                try db.query(
                    "SELECT text, COALESCE(simp, text), reading, score, gloss, source, domain, yinping, fw_tag FROM entry WHERE text LIKE ? OR simp LIKE ? ORDER BY score DESC LIMIT 80",
                    [.text("%\(qTerm)%"), .text("%\(qTerm)%")]
                ) { row in
                    appendEntry(
                        text: row.string(0),
                        simp: row.string(1),
                        reading: row.string(2),
                        score: row.int(3),
                        gloss: row.optionalString(4),
                        source: row.string(5),
                        domain: row.optionalString(6),
                        yinping: row.int(7),
                        fwTag: row.optionalString(8)
                    )
                }
            }
        }

        return Array(out.prefix(limit))
    }

    // MARK: - Core

    private struct ParsedInput {
        let raw: [Character]
        let letters: [Character]
        /// letters 下標 → raw 中「該字母之後、並跳過 '」的位置
        let rawEnd: [Int]
        let apostropheEnds: Set<Int>
        let apostropheCounts: [Int: Int]
        let tone1Ends: Set<Int>
        let forced: Set<Int>

        init(_ input: String) {
            raw = Array(input.lowercased())
            var letters: [Character] = []
            var rawEnd: [Int] = [0]
            var apostropheEnds = Set<Int>()
            var apostropheCounts: [Int: Int] = [:]
            var tone1Ends = Set<Int>()
            var forced = Set<Int>()
            for (i, c) in raw.enumerated() {
                if c == "'" {
                    if !letters.isEmpty {
                        apostropheEnds.insert(letters.count)
                        apostropheCounts[letters.count, default: 0] += 1
                        forced.insert(letters.count)
                    }
                    rawEnd[rawEnd.count - 1] = i + 1
                } else if c == "´" {
                    if !letters.isEmpty {
                        tone1Ends.insert(letters.count)
                        forced.insert(letters.count)
                    }
                    rawEnd[rawEnd.count - 1] = i + 1
                } else {
                    letters.append(c)
                    rawEnd.append(i + 1)
                }
            }
            self.letters = letters
            self.rawEnd = rawEnd
            self.apostropheEnds = apostropheEnds
            self.apostropheCounts = apostropheCounts
            self.tone1Ends = tone1Ends
            self.forced = forced
        }

        func letterString(_ range: Range<Int>) -> String { String(letters[range]) }

        func rawPrefix(letters count: Int) -> String {
            count >= letters.count ? String(raw) : String(raw[0..<rawEnd[count]])
        }
    }

    private func compute(_ input: String, limit: Int, touchSamples: [Int: KeyTouchSample] = [:]) throws -> LookupResult {
        if _options.isMandarinReverseLookup {
            return try computeMandarinReverseLookup(input, limit: limit, touchSamples: touchSamples)
        }
        if _options.letterLayout == .t9 || input.contains(where: { ("2"..."9").contains($0) }) {
            return try computeT9(input, limit: limit)
        }
        let p = ParsedInput(input)
        let n = p.letters.count
        guard n > 0 else { return LookupResult() }
        let opts = _options
        let seg = activeSyllabifier.segment(p.letters, forced: p.forced)
        let resolvedSegs = resolveTokenSegmentations(p)
        let tokens = resolvedSegs.primary
        var activeTokens = tokens
        let activeToneReqs = toneRequirements(for: tokens, tone1Ends: p.tone1Ends)
        let whole = p.letterString(0..<n)
        let fullRaw = String(p.raw)
        var hasFullMatch = !tokens.isEmpty
            && tokens.last?.end == n
            && (tokens.count >= 2 || tokens[0].kind == .syllable)
        var hasDisallowedSharp = tokens.contains {
            isDisallowedInputSyllable($0.text)
        }
        let pinyinSeg = pinyinSyllabifier.segment(p.letters, forced: p.forced)
        let fullPinyin = opts.allowsMandarinPinyin && p.tone1Ends.isEmpty && pinyinSeg.trailingPartial.isEmpty

        var out: [Candidate] = []
        var seen = Set<String>()
        /// 可觸發推薦的候選（覆蓋整串輸入的詞庫匹配／整句／普通話全拼），存繁體
        var triggers: [String] = []
        var primaryLongSentence: [Character]?
        var longSentenceVariants = 0
        var pinnedHeadCount = 1
        var literalExactTopScore = 0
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
        func candidate(_ e: Entry, matched: String, kind: CandidateKind = .lexicon) -> Candidate {
            let rawGloss = (e.gloss?.isEmpty == false) ? e.gloss : nil
            return Candidate(
                text: opts.script == .simplified ? e.simp : e.text,
                traditionalText: e.text,
                reading: Wugniu.displayReading(e.reading, distinguishesTsiedoe: opts.distinguishesTsiedoe, accent: opts.accent, scheme: opts.scheme, checkedToneCoda: opts.checkedToneCoda, text: e.text),
                canonicalReading: e.reading,
                containsFunctionWord: Self.isGrammaticalFunctionTag(e.fwTag) || functionWordClusterTexts.contains(e.text),
                matchedInput: matched,
                comment: rawGloss,
                kind: kind,
                isUserMemory: e.source == "user"
            )
        }

        func addPrefixWords(for baseTokens: [Syllabifier.Token], preferredText: String) throws {
            guard baseTokens.count > 2 else { return }
            let baseReqs = toneRequirements(for: baseTokens, tone1Ends: p.tone1Ends)
            var hits: [(entry: Entry, matched: String)] = []
            for len in stride(from: min(4, baseTokens.count - 1), through: 2, by: -1) {
                let prefixTokens = Array(baseTokens.prefix(len))
                let prefixReqs = Array(baseReqs.prefix(len))
                let end = prefixTokens.last!.end
                let key = prefixTokens.map(\.text).joined()
                let matched = p.rawPrefix(letters: end)
                for entry in try words(forTokens: prefixTokens, toneReqs: prefixReqs, limit: 16, fullInputKey: key)
                    where (2...4).contains(entry.text.count) {
                    hits.append((entry, matched))
                }
            }
            // 若開頭沒有詞庫短詞，從首選的實際路徑提供部分上屏選項；它是組句前綴，不當成詞庫詞。
            if hits.isEmpty, let path = try sentencePaths(tokens: baseTokens, toneReqs: baseReqs).first(where: {
                $0.parts.map(\.text).joined() == preferredText
            }) {
                var prefixParts: [Entry] = []
                var usedTokens = 0
                for part in path.parts {
                    prefixParts.append(part)
                    usedTokens += part.reading.split(separator: " ").count
                    let text = prefixParts.map(\.text).joined()
                    guard text.count <= 4, usedTokens < baseTokens.count else { break }
                    guard text.count >= 2, usedTokens > 0 else { continue }
                    let canon = prefixParts.map(\.reading).joined(separator: " ")
                    let hasFW = prefixParts.contains { $0.fwTag != nil || functionWordClusterTexts.contains($0.text) }
                    add(Candidate(
                        text: prefixParts.map { opts.script == .simplified ? $0.simp : $0.text }.joined(),
                        traditionalText: text,
                        reading: prefixParts.map {
                            Wugniu.displayReading($0.reading, distinguishesTsiedoe: opts.distinguishesTsiedoe,
                                                  accent: opts.accent, scheme: opts.scheme, checkedToneCoda: opts.checkedToneCoda, text: $0.text)
                        }.joined(separator: " "),
                        canonicalReading: canon,
                        containsFunctionWord: hasFW,
                        matchedInput: p.rawPrefix(letters: baseTokens[usedTokens - 1].end)
                    ))
                }
            }
            // 優先首選句實際使用的開頭詞，其次才是其他同音詞。
            for preferred in [true, false] {
                for hit in hits where preferredText.hasPrefix(hit.entry.text) == preferred {
                    add(candidate(hit.entry, matched: hit.matched))
                }
            }
        }

        let isAllInitials = tokens.count >= 2 && tokens.allSatisfy { $0.kind == .initial }
        let hasSharpTouch = touchSamples.values.contains { $0.penalty1 <= 1550 }

        // 預先查詢字面吳語整詞、用戶自組詞、整句路徑與普通話全拼，使糾錯層（Layer 1/2 Lattice）能始終在組裝最終候選列表之前先行仲裁。
        let coinedEntries = hasDisallowedSharp ? [] : matchingCoinedEntriesLocked(tokens: tokens, toneReqs: activeToneReqs)
        let exactLimit = tokens.count == 1 ? max(limit, 256) : 16
        let exactTokens: [Entry] = hasDisallowedSharp
            ? []
            : try words(forTokens: tokens, toneReqs: activeToneReqs, limit: exactLimit, fullInputKey: whole, allowSelectionBoost: true)
        literalExactTopScore = max(coinedEntries.first?.score ?? 0, exactTokens.first?.score ?? 0)

        // 收集備選同音節數切分（如協會 `inyi`：`i|nyi` 與 `in|yi`、`zene`：`ze|ne` 與 `zen|e`）的整詞與整句候選
        var secondaryEqualCoined: [Entry] = []
        var secondaryEqualExact: [Entry] = []
        var secondaryEqualSentenceCandidates: [Candidate] = []
        for altSeq in resolvedSegs.equalCountAlternatives {
            let altReqs = toneRequirements(for: altSeq, tone1Ends: p.tone1Ends)
            secondaryEqualCoined.append(contentsOf: matchingCoinedEntriesLocked(tokens: altSeq, toneReqs: altReqs))
            let altWords = try words(forTokens: altSeq, toneReqs: altReqs, limit: 12, fullInputKey: whole, allowSelectionBoost: true)
            secondaryEqualExact.append(contentsOf: altWords)
            if altSeq.count >= 2 {
                let altPaths = try sentencePaths(tokens: altSeq, toneReqs: altReqs)
                for path in altPaths.prefix(1) where path.parts.count >= 2 || altSeq.contains(where: { $0.kind != .syllable }) {
                    let trad = path.parts.map(\.text).joined()
                    let dispText = path.parts.map { opts.script == .simplified ? $0.simp : $0.text }.joined()
                    let rdg = path.parts.map(\.reading).joined(separator: " ")
                    let hasFW = path.parts.contains { Self.isGrammaticalFunctionTag($0.fwTag) || functionWordClusterTexts.contains($0.text) }
                    secondaryEqualSentenceCandidates.append(Candidate(
                        text: dispText,
                        traditionalText: trad,
                        reading: Wugniu.displayReading(rdg, distinguishesTsiedoe: opts.distinguishesTsiedoe, accent: opts.accent, scheme: opts.scheme, checkedToneCoda: opts.checkedToneCoda, text: trad),
                        canonicalReading: rdg,
                        containsFunctionWord: hasFW,
                        matchedInput: fullRaw
                    ))
                }
            }
        }
        if secondaryEqualExact.count > 1 {
            secondaryEqualExact.sort { $0.score > $1.score }
        }

        // 收集跨音節黏連反拆切分（如 `khue` → `khu|e`「可愛」、`shioe` → `shi|oe`「西安」）的實證多字詞與整句候選
        var secondaryAntiGluedEntries: [Entry] = []
        var secondaryAntiGluedSentences: [Candidate] = []
        let baseRefBounds = Set((resolvedSegs.displacedBaseTokens ?? tokens).map(\.end))
        for altSeq in resolvedSegs.antiGluedAlternatives {
            let altReqs = toneRequirements(for: altSeq, tone1Ends: p.tone1Ends)
            let altCoined = matchingCoinedEntriesLocked(tokens: altSeq, toneReqs: altReqs)
            let altWords = try words(forTokens: altSeq, toneReqs: altReqs, limit: 6, fullInputKey: whole, allowSelectionBoost: true)
                .filter { e in
                    e.text.count == altSeq.count
                        && e.score >= 4_200
                        && !(tokens.count == 1 && e.text.last.map { Self.modalExclamationSuffixes.contains($0) } == true)
                }
            if !altCoined.isEmpty || !altWords.isEmpty {
                secondaryAntiGluedEntries.append(contentsOf: altCoined)
                secondaryAntiGluedEntries.append(contentsOf: altWords)
            } else if altSeq.count >= 3 {
                let extraBounds = altSeq.map(\.end).filter { !baseRefBounds.contains($0) }
                let altPaths = try sentencePaths(tokens: altSeq, toneReqs: altReqs)
                for path in altPaths where Self.sentencePathBridgesExtraBoundaries(path, tokens: altSeq, extraBoundaries: extraBounds) {
                    let trad = path.parts.map(\.text).joined()
                    let dispText = path.parts.map { opts.script == .simplified ? $0.simp : $0.text }.joined()
                    let rdg = path.parts.map(\.reading).joined(separator: " ")
                    let hasFW = path.parts.contains { Self.isGrammaticalFunctionTag($0.fwTag) || functionWordClusterTexts.contains($0.text) }
                    secondaryAntiGluedSentences.append(Candidate(
                        text: dispText,
                        traditionalText: trad,
                        reading: Wugniu.displayReading(rdg, distinguishesTsiedoe: opts.distinguishesTsiedoe, accent: opts.accent, scheme: opts.scheme, checkedToneCoda: opts.checkedToneCoda, text: trad),
                        canonicalReading: rdg,
                        containsFunctionWord: hasFW,
                        matchedInput: fullRaw
                    ))
                    break
                }
            }
        }
        if secondaryAntiGluedEntries.count > 1 {
            secondaryAntiGluedEntries.sort { $0.score > $1.score }
        }

        // 若反黏連多字詞直接升任首選（如 `beu` →「被窩」壓過罕字「瓿」），保留原少音節切分的候選作後備
        let displacedBaseEntries: [Entry] = if let baseSeq = resolvedSegs.displacedBaseTokens,
                                               !baseSeq.contains(where: { isDisallowedInputSyllable($0.text) }) {
            try words(
                forTokens: baseSeq,
                toneReqs: toneRequirements(for: baseSeq, tone1Ends: p.tone1Ends),
                limit: baseSeq.count == 1 ? max(limit, 256) : 16,
                fullInputKey: whole,
                allowSelectionBoost: true
            )
        } else {
            []
        }

        let literalPaths: [SentencePath] = (!hasDisallowedSharp && tokens.count >= 2)
            ? (try sentencePaths(tokens: tokens, toneReqs: activeToneReqs))
            : []
        let wholeSelectionBoosts = whole.isEmpty ? [:] : memory.selectionPreferenceBoosts(for: whole)
        func selectionBoostForSentence(traditional: String, canonicalReading: String) -> Int {
            guard !wholeSelectionBoosts.isEmpty,
                  let target = selectionPreferenceTargetLocked(text: traditional, reading: canonicalReading, explicitTag: nil) else {
                return 0
            }
            return wholeSelectionBoosts[target] ?? 0
        }
        let sentences: [(text: String, traditional: String, reading: String, isAllSingleChars: Bool, containsFunctionWord: Bool, score: Int, selBoost: Int)] = {
            guard tokens.count >= 2 else { return [] }
            let finals = literalPaths.filter { $0.parts.count >= 2 || tokens.contains(where: { $0.kind != .syllable }) }
            guard !finals.isEmpty else { return [] }
            let script = opts.script
            var items = finals.map { path in
                let allSingle = path.parts.count >= 3 && path.parts.allSatisfy { $0.text.count == 1 }
                let hasFW = path.parts.contains { Self.isGrammaticalFunctionTag($0.fwTag) || functionWordClusterTexts.contains($0.text) }
                let trad = path.parts.map(\.text).joined()
                let rdg = path.parts.map(\.reading).joined(separator: " ")
                let sb = selectionBoostForSentence(traditional: trad, canonicalReading: rdg)
                return (
                    text: path.parts.map { script == .simplified ? $0.simp : $0.text }.joined(),
                    traditional: trad,
                    reading: rdg,
                    isAllSingleChars: allSingle,
                    containsFunctionWord: hasFW,
                    score: path.score + sb,
                    selBoost: sb
                )
            }
            if items.contains(where: { $0.selBoost != 0 }) {
                items.sort { $0.score > $1.score }
            }
            return items
        }()
        let sentenceCandidates = sentences.map {
            Candidate(
                text: $0.text,
                traditionalText: $0.traditional,
                reading: Wugniu.displayReading($0.reading, distinguishesTsiedoe: opts.distinguishesTsiedoe, accent: opts.accent, scheme: opts.scheme, checkedToneCoda: opts.checkedToneCoda, text: $0.traditional),
                canonicalReading: $0.reading,
                containsFunctionWord: $0.containsFunctionWord,
                matchedInput: fullRaw
            )
        }

        var mandarinCandidates: [Candidate] = []
        var mandarinTriggers: [String] = []
        var exactMandarinCount = 0
        var topMandarinPathScore = Int.min / 4
        if fullPinyin {
            let domainClause = mandarinDomainSQLClause()
            let queryLimit = _options.enabledDomains.isEmpty ? 6 : 16
            var exactRows: [(text: String, simp: String, pinyin: String, score: Int)] = []
            try db.query(
                "SELECT text, COALESCE(simp, text), pinyin, score, domain FROM mandarin WHERE replace(pinyin, ' ', '') = ? \(domainClause) ORDER BY score DESC LIMIT ?",
                [.text(whole), .int(queryLimit)]
            ) { row in
                guard let sc = filterAndScoreMandarinDomain(score: row.int(3), domain: row.optionalString(4)) else { return }
                exactRows.append((row.string(0), row.string(1), row.string(2), sc))
            }
            if !_options.enabledDomains.isEmpty {
                exactRows.sort { $0.score > $1.score }
            }
            for item in exactRows.prefix(6) {
                exactMandarinCount += 1
                if exactMandarinCount == 1 {
                    let sylCount = max(1, pinyinSeg.syllables.count)
                    topMandarinPathScore = item.score - segmentPenalty + 5_500 * max(0, sylCount - 1)
                }
                let text = opts.script == .simplified ? item.simp : item.text
                mandarinCandidates.append(
                    Candidate(text: text, traditionalText: item.text, reading: item.pinyin, matchedInput: fullRaw, kind: .mandarin)
                )
                if mandarinTriggers.count < 3 { mandarinTriggers.append(item.text) }
            }
            if exactMandarinCount == 0, pinyinSeg.syllables.count >= 2, pinyinSeg.syllables.count <= 8 {
                for ms in try bestMandarinSentences(syllables: pinyinSeg.syllables) {
                    if ms.score > topMandarinPathScore { topMandarinPathScore = ms.score }
                    mandarinCandidates.append(
                        Candidate(text: ms.text, traditionalText: ms.traditional, reading: ms.pinyin, matchedInput: fullRaw, kind: .mandarin)
                    )
                    if mandarinTriggers.count < 3 { mandarinTriggers.append(ms.traditional) }
                }
            }
        }

        // 判定字面吳拼是否明顯碎裂混亂不可用（供糾錯閘門與漢語拼音排序仲裁共用；對與漢語拼音拼法高度重疊的「錢拼」採取更嚴格門檻）
        let isLiteralWuClearlyBroken: Bool = {
            guard coinedEntries.isEmpty, literalExactTopScore == 0, !isAllInitials else { return false }
            if hasDisallowedSharp { return true }
            // 當漢語拼音已完整切分為合法全拼（fullPinyin == true，即末尾非單獨輔音聲母），而吳拼卻在句中／句尾殘留非音節碎片（如 wocao → wo|c|a|o、women → w|o|men、zenme → z|en|me），代表吳拼音系無法解析該輸入。
            let hasBrokenNonSyllable = tokens.contains { $0.kind != .syllable }
            if opts.scheme == .qianNairong {
                // 錢拼與漢語拼音共享 -ao、zh/ch/sh、j/q/x、b/p/d/t/g/k：僅在出現非音節死胡同碎片（.partial）或碎裂數比漢語拼音多出至少 2 截且含孤立輔音時才視為吳拼失效。
                let hasDeadPartial = tokens.contains { $0.kind == .partial }
                return hasDeadPartial || (fullPinyin && hasBrokenNonSyllable && tokens.count >= pinyinSeg.syllables.count + 2)
            }
            if hasBrokenNonSyllable { return true }
            // 全為合法吳語音節時（如 zhidao → zhi|da|o），僅當碎裂節數比漢語拼音多出至少 2 截（如 zaogao → za|o|ga|o 4 截對 2 截）且無多字吳語詞支撐時才視為明顯混亂，保留一般吳語優先原則。
            guard fullPinyin, tokens.count >= pinyinSeg.syllables.count + 2 else { return false }
            if let topWuPath = literalPaths.first,
               topWuPath.parts.contains(where: { $0.reading.contains(" ") && $0.score >= 2_000 }) {
                return false
            }
            return true
        }()

        // 0. 輕量英語高置信識別閘門（與中文重疊時絕不劫持中文首位）
        let englishOutcome = evaluateEnglishGateLocked(
            parsed: p,
            wuTokens: tokens,
            mandarinTokens: pinyinSeg.tokens,
            coinedCount: coinedEntries.count,
            exactWuCount: exactTokens.count,
            exactWuTopScore: literalExactTopScore,
            exactMandarinCount: exactMandarinCount,
            exactMandarinTopScore: exactMandarinCount > 0 ? (mandarinCandidates.first.map { _ in topMandarinPathScore + segmentPenalty - 5_500 * max(0, pinyinSeg.syllables.count - 1) } ?? 0) : 0,
            hasSharpTouch: hasSharpTouch
        )
        let shouldPromoteEnglish = englishOutcome?.promotesToPrimary == true

        // 1. 糾錯層先行（始終在組裝最終候選列表前執行）：
        //    若字面輸入已是明確的精準普通話詞或高置信英語詞且無邊界滑鍵證據，不強行做靜態鄰鍵改字；否則先跑音節格糾錯，確保真實吳語手滑（如 tvusa → 做啥、nonhou → 儂好）優先勝出且不與普通話衝突。
        let hasSplitDiphthongExactMandarin = exactMandarinCount > 0
            && touchSamples.isEmpty
            && literalExactTopScore == 0
            && fullPinyin
            && tokens.count > pinyinSeg.syllables.count
            && tokens.enumerated().contains(where: { $0.offset > 0 && Self.diphthongSplitVowels.contains($0.element.text) })
        let latticeOutcome: FuzzyLatticeOutcome? = if !shouldPromoteEnglish,
                                                      (2...24).contains(n),
                                                      !(exactMandarinCount > 0 && !hasSharpTouch && literalExactTopScore == 0 && (isLiteralWuClearlyBroken || hasSplitDiphthongExactMandarin)) {
            try evaluateFuzzyLattice(
                parsed: p,
                literalTokens: tokens,
                literalExactTopScore: literalExactTopScore,
                hasDisallowedSharp: hasDisallowedSharp,
                touchSamples: touchSamples,
                makeCandidate: { e, matched in candidate(e, matched: matched) }
            )
        } else {
            nil
        }

        // 2. 判定是否調高普通話排序：僅在糾錯層未命中有效吳語詞句（latticeOutcome == nil）、吳拼明顯碎裂混亂不可用、且漢語拼音具備高置信成詞／成句時觸發。
        let literalWuBestScore = literalPaths.first?.score ?? -45_000
        let shouldPromoteMandarin: Bool = {
            guard !shouldPromoteEnglish,
                  fullPinyin,
                  !mandarinCandidates.isEmpty,
                  latticeOutcome == nil,
                  isLiteralWuClearlyBroken,
                  (pinyinSeg.syllables.count >= 2 || hasDisallowedSharp) else {
                return false
            }
            if exactMandarinCount > 0 {
                return true
            }
            // 非單一詞條的普通話整句（如 wocao → 我草／我操）：要求無單母音碎裂且整句對數機率顯著優於碎裂吳拼
            let hasBareMandarinVowel = pinyinSeg.syllables.dropFirst().contains {
                Self.mandarinBareSplitSyllables.contains($0)
            }
            return !hasBareMandarinVowel && topMandarinPathScore > literalWuBestScore + 8_000
        }()

        // 3. 按仲裁結果組裝候選列表
        if shouldPromoteEnglish, let engCand = englishOutcome?.candidate {
            add(engCand)
            pinnedHeadCount = 1
        }
        if let outcome = latticeOutcome, outcome.promotesToPrimary {
            activeTokens = outcome.primaryTokens
            hasFullMatch = true
            hasDisallowedSharp = false

            let literalFirstWu: Candidate? = coinedEntries.first.map { candidate($0, matched: fullRaw) }
                ?? exactTokens.first.map { candidate($0, matched: fullRaw) }
                ?? sentenceCandidates.first
            add(outcome.primaryCandidate)
            if let second = outcome.secondaryDistinctCandidate {
                add(second)
                if let lit = literalFirstWu { add(lit) }
            } else if let lit = literalFirstWu {
                add(lit)
            }
            pinnedHeadCount = activeTokens.count >= 3 ? 1 : min(3, out.count)
            for extra in outcome.additionalCandidates {
                add(extra)
            }
            triggers = [outcome.primaryCandidate.traditionalText]
        }

        if shouldPromoteMandarin {
            if p.tone1Ends.isEmpty, !pinyinSeg.tokens.isEmpty {
                activeTokens = pinyinSeg.tokens
            }
            for mc in mandarinCandidates {
                add(mc)
            }
            pinnedHeadCount = max(pinnedHeadCount, min(mandarinCandidates.count, out.count))
        }

        if !hasDisallowedSharp {
            for coinedEntry in coinedEntries {
                add(candidate(coinedEntry, matched: fullRaw), trigger: hasFullMatch && latticeOutcome?.promotesToPrimary != true)
            }
            for coinedEntry in secondaryEqualCoined {
                add(candidate(coinedEntry, matched: fullRaw), trigger: hasFullMatch && latticeOutcome?.promotesToPrimary != true)
            }

            if exactTokens.isEmpty {
                for (i, sc) in sentenceCandidates.enumerated() {
                    add(sc, trigger: hasFullMatch && !shouldPromoteMandarin && latticeOutcome?.promotesToPrimary != true && (i == 0 || (i < 5 && sc.traditionalText.contains("不"))))
                    if i == 0 { try addPrefixWords(for: tokens, preferredText: sc.traditionalText) }
                    if i == 0, !secondaryEqualExact.isEmpty {
                        for e in secondaryEqualExact.prefix(8) {
                            add(candidate(e, matched: fullRaw), trigger: hasFullMatch && latticeOutcome?.promotesToPrimary != true)
                        }
                    }
                }
                if sentenceCandidates.isEmpty {
                    for e in secondaryEqualExact.prefix(8) {
                        add(candidate(e, matched: fullRaw), trigger: hasFullMatch && latticeOutcome?.promotesToPrimary != true)
                    }
                }
                for sc in secondaryEqualSentenceCandidates {
                    add(sc)
                }
            } else {
                let exactCap = tokens.count == 1 ? exactTokens.count : 12
                let primaryHead = exactTokens[0]
                let headSelBoost: Int = if !wholeSelectionBoosts.isEmpty,
                                           let t = selectionPreferenceTargetLocked(text: primaryHead.text, reading: primaryHead.reading, explicitTag: primaryHead.fwTag) {
                    wholeSelectionBoosts[t] ?? 0
                } else {
                    0
                }
                let isCuratedOrNormalizedPhrase = Self.curatedLexiconSources.contains(primaryHead.source)
                    || primaryHead.source.hasPrefix("wuphin")
                    || primaryHead.fwTag != nil
                let unverifiedPenalty = (!isCuratedOrNormalizedPhrase && (primaryHead.score - headSelBoost) < 6_200) ? 1_600 : 0
                let exactComparable = primaryHead.score - segmentPenalty + 5_500 * max(0, tokens.count - 1) - unverifiedPenalty
                let sentenceBeatsExact: Bool = if let topSent = sentences.first {
                    (!isCuratedOrNormalizedPhrase && topSent.score > exactComparable)
                        || (topSent.selBoost > headSelBoost && topSent.selBoost >= 2_250 && (primaryHead.score - headSelBoost) < 9_500)
                        || (topSent.selBoost >= 3_700 && headSelBoost == 0)
                } else {
                    false
                }

                if sentenceBeatsExact, let topSC = sentenceCandidates.first {
                    add(topSC, trigger: hasFullMatch && latticeOutcome?.promotesToPrimary != true && topSC.traditionalText.contains("不"))
                    try addPrefixWords(for: tokens, preferredText: topSC.traditionalText)
                    add(candidate(primaryHead, matched: fullRaw), trigger: hasFullMatch && latticeOutcome?.promotesToPrimary != true)
                } else {
                    add(candidate(primaryHead, matched: fullRaw), trigger: hasFullMatch && latticeOutcome?.promotesToPrimary != true)
                    try addPrefixWords(for: tokens, preferredText: primaryHead.text)
                }

                if secondaryEqualExact.isEmpty {
                    for (idx, e) in exactTokens.dropFirst().prefix(max(0, exactCap - 1)).enumerated() {
                        add(candidate(e, matched: fullRaw), trigger: hasFullMatch && latticeOutcome?.promotesToPrimary != true && idx < 2)
                    }
                } else {
                    var mergedTail = Array(exactTokens.dropFirst().prefix(max(0, exactCap - 1))) + Array(secondaryEqualExact.prefix(8))
                    mergedTail.sort { $0.score > $1.score }
                    for (idx, e) in mergedTail.prefix(14).enumerated() {
                        add(candidate(e, matched: fullRaw), trigger: hasFullMatch && latticeOutcome?.promotesToPrimary != true && idx < 3)
                    }
                }
                for (i, sc) in sentenceCandidates.enumerated() {
                    // 詞庫已有整詞匹配時，放行否定／程度結構（如「不好→弗好」「很好→老好」「太貴→忒貴」），其餘單字拼接不觸發以免 leq he 拼出「在海→扗許海」
                    add(sc, trigger: hasFullMatch && latticeOutcome?.promotesToPrimary != true && i < 5 && sc.traditionalText.contains("不"))
                }
                for sc in secondaryEqualSentenceCandidates.prefix(1) {
                    add(sc)
                }
            }

            // 跨音節黏連反拆候選（如 `khue` →「可愛 khu e」、`shioe` →「西安 si oe」、`chiaq` →「氣壓 chi aeq」）
            if !secondaryAntiGluedEntries.isEmpty || !secondaryAntiGluedSentences.isEmpty {
                var antiGluedCands: [Candidate] = []
                var antiGluedSeen = seen
                for e in secondaryAntiGluedEntries.prefix(3) where antiGluedSeen.insert(opts.script == .simplified ? e.simp : e.text).inserted {
                    antiGluedCands.append(candidate(e, matched: fullRaw))
                }
                if antiGluedCands.isEmpty {
                    for sc in secondaryAntiGluedSentences.prefix(2) where antiGluedSeen.insert(sc.text).inserted {
                        antiGluedCands.append(sc)
                    }
                }
                if !antiGluedCands.isEmpty {
                    if tokens.count == 1, latticeOutcome?.promotesToPrimary != true, !shouldPromoteMandarin {
                        let topAntiScore = secondaryAntiGluedEntries.first?.score ?? 0
                        let insertIdx = topAntiScore >= 6_000 ? min(1, out.count) : min(2, out.count)
                        out.insert(contentsOf: antiGluedCands, at: insertIdx)
                        for c in antiGluedCands {
                            seen.insert(c.text)
                            if triggers.count < 3 { triggers.append(c.traditionalText) }
                        }
                        pinnedHeadCount = max(pinnedHeadCount, min(insertIdx + antiGluedCands.count, out.count))
                    } else {
                        for c in antiGluedCands {
                            add(c, trigger: hasFullMatch && latticeOutcome?.promotesToPrimary != true && triggers.count < 3)
                        }
                    }
                }
            }

            for e in displacedBaseEntries {
                add(candidate(e, matched: fullRaw))
            }

            // 首字母縮寫（2–6 個字母，補充雙字母聲母如 zh 同時作為 z+h「上海」的情況）
            if opts.scheme == .wugniu, (2...6).contains(n), seg.syllables.count < n, p.tone1Ends.isEmpty {
                let zMeansZh = !opts.distinguishesTsiedoe && !opts.usesAffricateShorthand
                let acronymToneReqs = opts.usesStrictToneInput ? Array(repeating: ToneRequirement.requireNonTone1, count: n) : []
                let rawAcronyms = try words(key: whole, column: "initials", limit: 8).filter { e in
                    e.text.count == n
                        && !(zMeansZh && e.reading.split(separator: " ").contains { $0.hasPrefix("zi") })
                        && matchesToneRequirements(acronymToneReqs, yinpingMask: e.yinping)
                }
                let acronymHits = applyMemoryAndContext(rawAcronyms, inputKey: whole, allowSelectionBoost: true)
                for (i, e) in acronymHits.enumerated() {
                    add(candidate(e, matched: fullRaw), trigger: i == 0 && !shouldPromoteMandarin && latticeOutcome?.promotesToPrimary != true)
                }
            }
        }

        // Tier 2 ／ 關閉「增強糾錯」保守模式：原輸入維持第 1 位與原分詞，將糾錯整串候選插入第 2／3 位
        if let outcome = latticeOutcome, !outcome.promotesToPrimary {
            let fullTexts = Set(out.filter { $0.matchedInput == fullRaw }.map(\.text))
            let fresh = outcome.additionalCandidates.filter { $0.matchedInput == fullRaw && !fullTexts.contains($0.text) }
            if !fresh.isEmpty {
                let freshTexts = Set(fresh.map(\.text))
                if out.count > 1 {
                    let head = out[0]
                    let tail = out.dropFirst().filter { !freshTexts.contains($0.text) }
                    out = [head] + tail
                }
                let fullMatchCount = out.prefix(while: { $0.matchedInput == fullRaw && !$0.isEmoji }).count
                let insertAt = literalExactTopScore >= 1600 && !outcome.usedTouchSample
                    ? min(max(1, min(fullMatchCount, 2)), out.count)
                    : min(1, out.count)
                out.insert(contentsOf: fresh, at: insertAt)
                for c in fresh { seen.insert(c.text) }
                pinnedHeadCount = max(pinnedHeadCount, min(insertAt + fresh.count, out.count))
            }
        }

        // 常规情況下普通話全拼排在所有整串上海話候選之後、局部前綴單字之前
        if !shouldPromoteMandarin {
            for mc in mandarinCandidates {
                add(mc)
            }
        }
        if !shouldPromoteEnglish, let eng = englishOutcome?.candidate {
            add(eng)
        }

        // 6. 僅檢查字面合法切分的前綴自身；後面的不允許音節不應使合法前綴一起消失。
        //    增強糾錯僅服務整詞／整句快打與真實手滑多字詞前綴，絕不將鄰鍵替換音節（activeTokens）注入單字或一般前綴候選，
        //    避免如 Dvorak 打 `phuin` 想分段選「破音」時下拉候選欄被非實際輸入的 `phe` 單字劫持而丟失合法音節 `phu`；
        //    若存在備選同音節數切分（如協會 `inyi`：`i|nyi` 與 `in|yi`），首音節前綴交替列出兩邊高頻單字（如「以 i」與「音 in」），免手動加 `'` 亦能分段選詞。
        var prefixTokenSequences: [[Syllabifier.Token]] = [tokens]
        for altSeq in resolvedSegs.equalCountAlternatives where !prefixTokenSequences.contains(altSeq) {
            prefixTokenSequences.append(altSeq)
        }
        if let baseSeq = resolvedSegs.displacedBaseTokens, baseSeq.count >= 2, !prefixTokenSequences.contains(baseSeq) {
            prefixTokenSequences.append(baseSeq)
        }
        let validPrefixSeqs = prefixTokenSequences.filter { $0.count >= 2 }
        if let maxSeqLen = validPrefixSeqs.map(\.count).max(), maxSeqLen >= 2 {
            var seenPrefixKeys = Set<String>()
            for len in stride(from: maxSeqLen - 1, through: 1, by: -1) {
                if len == 1 && validPrefixSeqs.count >= 2 {
                    var fetchedBySeq: [(matched: String, entries: [Entry])] = []
                    for tokenSeq in validPrefixSeqs {
                        let prefixTokens = [tokenSeq[0]]
                        let endLetterIdx = prefixTokens[0].end
                        let prefixKey = prefixTokens[0].text
                        guard endLetterIdx < n, seenPrefixKeys.insert("1:\(endLetterIdx):\(prefixKey)").inserted else { continue }
                        if isDisallowedInputSyllable(prefixKey) { continue }
                        let matched = p.rawPrefix(letters: endLetterIdx)
                        let prefixToneReqs = toneRequirements(for: prefixTokens, tone1Ends: p.tone1Ends)
                        let list = try words(forTokens: prefixTokens, toneReqs: prefixToneReqs, limit: 256, fullInputKey: prefixKey)
                        if !list.isEmpty {
                            fetchedBySeq.append((matched, list))
                        }
                    }
                    // 先交替放出各合法切分的首音節前 4 個高頻字（如 `以/已/意/衣` 與 `應/因/英/音`），再補齊剩餘字
                    let headPreviewCount = 4
                    for item in fetchedBySeq {
                        for e in item.entries.prefix(headPreviewCount) {
                            add(candidate(e, matched: item.matched))
                        }
                    }
                    for item in fetchedBySeq {
                        for e in item.entries.dropFirst(headPreviewCount) {
                            add(candidate(e, matched: item.matched))
                        }
                    }
                } else {
                    for tokenSeq in validPrefixSeqs where len < tokenSeq.count {
                        let prefixTokens = Array(tokenSeq.prefix(len))
                        let endLetterIdx = prefixTokens.last!.end
                        guard endLetterIdx < n else { continue }
                        if prefixTokens.contains(where: { isDisallowedInputSyllable($0.text) }) {
                            continue
                        }
                        let prefixKey = prefixTokens.map(\.text).joined()
                        guard seenPrefixKeys.insert("\(len):\(endLetterIdx):\(prefixKey)").inserted else { continue }
                        let matched = p.rawPrefix(letters: endLetterIdx)
                        let prefixToneReqs = toneRequirements(for: prefixTokens, tone1Ends: p.tone1Ends)
                        let prefixLimit = len == 1 ? 256 : 16
                        for e in try words(forTokens: prefixTokens, toneReqs: prefixToneReqs, limit: prefixLimit, fullInputKey: prefixKey) {
                            add(candidate(e, matched: matched))
                        }
                    }
                }
            }
        }

        // 首選（及高置信糾錯保底前排）固定，其餘長輸入候選依字數由長到短，同長保留原有相關度順序。
        if activeTokens.count >= 3, out.first?.matchedInput == fullRaw, out.count > pinnedHeadCount {
            let head = Array(out.prefix(pinnedHeadCount))
            let tail = out.dropFirst(pinnedHeadCount).enumerated().sorted { lhs, rhs in
                if lhs.element.text.count != rhs.element.text.count {
                    return lhs.element.text.count > rhs.element.text.count
                }
                return lhs.offset < rhs.offset
            }.map(\.element)
            out = head + tail
        }

        let resolvedPreedit = shouldPromoteEnglish
            ? whole
            : Self.formatPreedit(tokens: activeTokens, parsed: p, fallbackSeg: seg, scheme: opts.scheme)
        var finalWuCandidates = Array(out.prefix(limit))
        annotateMandarinCandidateWuReadingsLocked(&finalWuCandidates)
        return LookupResult(
            candidates: finalWuCandidates,
            preedit: resolvedPreedit
        )
    }

    // MARK: - Budgeted Fuzzy Syllable Lattice Decoder

    private struct FuzzyLatticeOutcome {
        var promotesToPrimary: Bool
        var primaryTokens: [Syllabifier.Token]
        var primaryCandidate: Candidate
        var secondaryDistinctCandidate: Candidate?
        var additionalCandidates: [Candidate]
        var hasExactWord: Bool
        var usedTouchSample: Bool
    }

    private static let bareSplitSyllables: Set<String> = ["a", "e", "i", "o", "u", "y", "m", "n", "r"]
    /// 複韻母滑鍵碎裂出的孤立單字母後綴韻尾（如 hau → ho|u）。
    private static let diphthongSplitVowels: Set<String> = ["o", "u"]

    /// 預算受控的音節格（Syllable Lattice）解碼器：
    /// 1. 高頻原詞與單音節正常輸入零開銷短路；
    /// 2. 扁平陣列音節 Trie 展開至多 1-edit/音節、整句至多 2 處糾錯的模糊音節邊；
    /// 3. Beam Search 取 Top-5 音節序列假設，共享 `wordCache` 與 `sentencePaths` 計算詞頻＋上下文＋構詞結構後驗分。
    private func evaluateFuzzyLattice(
        parsed p: ParsedInput,
        literalTokens: [Syllabifier.Token],
        literalExactTopScore: Int,
        hasDisallowedSharp: Bool,
        touchSamples: [Int: KeyTouchSample],
        makeCandidate: (Entry, String) -> Candidate
    ) throws -> FuzzyLatticeOutcome? {
        let n = p.letters.count
        let opts = _options
        let fullRaw = String(p.raw)
        let isAllInitials = literalTokens.count >= 2 && literalTokens.allSatisfy { $0.kind == .initial }

        // 判定某個非完整音節 Token 是否屬於「不分尖團」下被刻意拆開的尖音拼法（如 tshin → tsh + in），此類不視為打字手滑異常
        func isIntentionalSharpSplit(at idx: Int) -> Bool {
            guard !opts.distinguishesTsiedoe, touchSamples.isEmpty, idx + 1 < literalTokens.count else { return false }
            let combined = literalTokens[idx].text + literalTokens[idx + 1].text
            return Wugniu.isSharpSyllable(combined, scheme: opts.scheme)
        }

        let hasShatteredToken = !isAllInitials && literalTokens.enumerated().contains { idx, tok in
            guard tok.kind != .syllable else { return false }
            if isIntentionalSharpSplit(at: idx) { return false }
            return idx < literalTokens.count - 1 || !activeSyllabifier.prefixes.contains(tok.text)
        }
        let hasBareSplitAnomaly = !isAllInitials
            && literalExactTopScore == 0
            && n >= 3
            && literalTokens.count >= 2
            && literalTokens.enumerated().contains { idx, tok in
                idx > 0 && tok.kind == .syllable && Self.diphthongSplitVowels.contains(tok.text)
            }
        let literalHasAnomaly = hasShatteredToken || hasBareSplitAnomaly
        let hasSharpTouch = touchSamples.values.contains { $0.penalty1 <= 1550 }

        // 若整句含被拆開的尖音拼法且無真實觸點偏移，維持尖團切分規則不干預
        if !opts.distinguishesTsiedoe, touchSamples.isEmpty,
           literalTokens.indices.contains(where: { isIntentionalSharpSplit(at: $0) }) {
            return nil
        }

        // 嚴格預算閘門 1：正常無異常的高頻輸入、單音節與純聲母簡拼直接 0ms 短路
        if !literalHasAnomaly {
            if literalTokens.count == 1, touchSamples.isEmpty { return nil }
            if isAllInitials, touchSamples.isEmpty { return nil }
            if hasDisallowedSharp, touchSamples.isEmpty { return nil }
            if literalExactTopScore >= 2800, !hasSharpTouch { return nil }
            // 多詞長句若句尾已命中常用多音節整詞且無觸點交界偏移（如 nonlaqhetzusa 的「做啥」、aqlaveqshiauteq 的「曉得」），直接短路零開銷
            let litToneReqs = toneRequirements(for: literalTokens, tone1Ends: p.tone1Ends)
            if touchSamples.isEmpty, literalTokens.count >= 3,
               let topLitPath = (try? sentencePaths(tokens: literalTokens, toneReqs: litToneReqs))?.first,
               let lastPart = topLitPath.parts.last,
               lastPart.score >= 2500,
               lastPart.reading.contains(" ") {
                return nil
            }
        } else if hasDisallowedSharp, touchSamples.isEmpty {
            return nil
        }

        // 音系邊界保護：無真實觸點證據時，不跨「擦音簡打」與「尖團」設定邊界做靜態鄰鍵替換
        let wholeLower = p.letterString(0..<n)
        if touchSamples.isEmpty {
            if !opts.usesAffricateShorthand, wholeLower.hasPrefix("tz") { return nil }
            if opts.usesAffricateShorthand, (wholeLower.hasPrefix("tsh") || wholeLower.hasPrefix("zhi")) { return nil }
        }

        // 建立每個字母位置的允許鄰鍵集合：僅在實際異常 Token 鄰域（或無異常時的句尾活躍區）展開靜態鄰鍵，保護其餘已合法音節（如 tvusaaqla 的 sa aq la）不被過度合併
        let staticTable = KeyboardNeighborMap.table(for: opts.letterLayout)
        var enableStaticAt = Array(repeating: false, count: n)
        if literalHasAnomaly {
            for (idx, tok) in literalTokens.enumerated() {
                let isAnomTok = (tok.kind != .syllable && idx < literalTokens.count - 1 && !isIntentionalSharpSplit(at: idx))
                    || (tok.kind == .partial && !activeSyllabifier.prefixes.contains(tok.text))
                    || (idx > 0 && tok.kind == .syllable && Self.diphthongSplitVowels.contains(tok.text))
                if isAnomTok {
                    let prevStart = idx > 0 ? literalTokens[idx - 1].start : tok.start
                    let lo = max(0, (Self.diphthongSplitVowels.contains(tok.text) ? prevStart : tok.start - 1))
                    let hi = min(n - 1, tok.end + 1)
                    if lo <= hi {
                        for pos in lo...hi { enableStaticAt[pos] = true }
                    }
                }
            }
        } else if literalTokens.count >= 2 {
            let tailStart = literalTokens[max(0, literalTokens.count - 2)].start
            for pos in tailStart..<n { enableStaticAt[pos] = true }
        }

        var allowedAltsAt = Array(repeating: [Syllabifier.AltSpec](), count: n)
        for pos in 0..<n {
            var mapByChar: [Int: (penalty: Int, fromTouch: Bool)] = [:]
            if let sample = touchSamples[pos] {
                if let a1 = sample.alt1 {
                    let ci = Syllabifier.charIndex(a1)
                    if ci >= 0 { mapByChar[ci] = (Int(sample.penalty1), true) }
                }
                if let a2 = sample.alt2 {
                    let ci = Syllabifier.charIndex(a2)
                    if ci >= 0, mapByChar[ci] == nil { mapByChar[ci] = (Int(sample.penalty2), true) }
                }
            }
            if enableStaticAt[pos] {
                let origIdx = Syllabifier.charIndex(p.letters[pos])
                if origIdx >= 0 {
                    for nb in staticTable[origIdx] {
                        // 音系保護：無觸點偏移時不將簡打/非簡打的 ts- 與 tz- 靜態互轉
                        if pos > 0, p.letters[pos - 1] == "t" {
                            if !opts.usesAffricateShorthand, p.letters[pos] == "z", nb.character == "s" { continue }
                            if opts.usesAffricateShorthand, p.letters[pos] == "s", nb.character == "z" { continue }
                        }
                        if let cur = mapByChar[nb.charIndex] {
                            if nb.penalty < cur.penalty {
                                mapByChar[nb.charIndex] = (nb.penalty, cur.fromTouch)
                            }
                        } else {
                            mapByChar[nb.charIndex] = (nb.penalty, false)
                        }
                    }
                }
            }
            if !mapByChar.isEmpty {
                allowedAltsAt[pos] = mapByChar.map {
                    Syllabifier.AltSpec(charIdx: $0.key, penalty: $0.value.penalty, fromTouch: $0.value.fromTouch)
                }.sorted {
                    if $0.penalty != $1.penalty { return $0.penalty < $1.penalty }
                    if $0.fromTouch != $1.fromTouch { return $0.fromTouch && !$1.fromTouch }
                    return $0.charIdx < $1.charIdx
                }
            }
        }

        guard allowedAltsAt.contains(where: { !$0.isEmpty }) || literalHasAnomaly else { return nil }

        let edgeGraph = activeSyllabifier.fuzzyEdges(
            letters: p.letters,
            forced: p.forced,
            allowedAltsAt: allowedAltsAt,
            allowTransposition: literalHasAnomaly
        )

        // 前向 Beam DP 提取 Top-5 模糊音節路徑（整句最多 2 處音節編輯）
        struct LatticeBeamState {
            var tokens: [Syllabifier.Token]
            var editCount: Int
            var touchEditCount: Int
            var editPenalty: Int
            var usedTouch: Bool
            var editedMask: UInt32
            var rankCost: Int

            static func precedes(_ lhs: LatticeBeamState, _ rhs: LatticeBeamState) -> Bool {
                if lhs.rankCost != rhs.rankCost { return lhs.rankCost < rhs.rankCost }
                if lhs.touchEditCount != rhs.touchEditCount { return lhs.touchEditCount > rhs.touchEditCount }
                return lhs.editCount < rhs.editCount
            }
        }

        let beamWidth = 8
        let maxTotalEdits = 2
        var dp = Array(repeating: [LatticeBeamState](), count: n + 1)
        dp[0] = [LatticeBeamState(tokens: [], editCount: 0, touchEditCount: 0, editPenalty: 0, usedTouch: false, editedMask: 0, rankCost: 0)]

        for i in 0..<n where !dp[i].isEmpty {
            let states = dp[i]
            for edge in edgeGraph[i] {
                if isDisallowedInputSyllable(edge.text) {
                    continue
                }
                if edge.editCount > 0,
                   Wugniu.isStandaloneSonorantYinping(edge.text, scheme: opts.scheme)
                   || Wugniu.isNonStandaloneSonorantDevoiced(edge.text, scheme: opts.scheme) {
                    continue
                }
                let stepStructCost: Int
                if edge.kind == .initial {
                    stepStructCost = 7_500
                } else if Wugniu.isStandaloneSonorantYinping(edge.text, scheme: opts.scheme) {
                    stepStructCost = 7_800
                } else if n > 1 && Self.bareSplitSyllables.contains(edge.text) {
                    stepStructCost = 3_900
                } else if Wugniu.isNonStandaloneSonorantDevoiced(edge.text, scheme: opts.scheme) {
                    stepStructCost = 3_400
                } else {
                    stepStructCost = 3_000
                }
                let tok = Syllabifier.Token(text: edge.text, start: edge.start, end: edge.end, kind: edge.kind)
                for st in states {
                    let nextEdits = st.editCount + edge.editCount
                    guard nextEdits <= maxTotalEdits else { continue }
                    let tokIdx = st.tokens.count
                    let bit: UInt32 = (edge.editCount > 0 && tokIdx < 30) ? (UInt32(1) << UInt32(tokIdx)) : 0
                    let nextState = LatticeBeamState(
                        tokens: st.tokens + [tok],
                        editCount: nextEdits,
                        touchEditCount: st.touchEditCount + (edge.usedTouchSample ? 1 : 0),
                        editPenalty: st.editPenalty + edge.penalty,
                        usedTouch: st.usedTouch || edge.usedTouchSample,
                        editedMask: st.editedMask | bit,
                        rankCost: st.rankCost + stepStructCost + edge.penalty
                    )
                    dp[edge.end].append(nextState)
                }
            }
            // 剪枝後續抵達節點將在其自身迴圈前統一處理
            for target in Set(edgeGraph[i].map(\.end)).sorted() where dp[target].count > beamWidth * 2 {
                dp[target].sort(by: LatticeBeamState.precedes)
                dp[target] = Array(dp[target].prefix(beamWidth))
            }
        }

        var rawFinals = dp[n].filter { $0.editCount >= 1 && $0.editCount <= maxTotalEdits }
        guard !rawFinals.isEmpty else { return nil }
        rawFinals.sort(by: LatticeBeamState.precedes)

        var topStates: [LatticeBeamState] = []
        var seenSig = Set<String>()
        let literalSig = literalTokens.map { "\($0.kind):\($0.text)" }.joined(separator: "'")
        seenSig.insert(literalSig)
        for st in rawFinals {
            // 拒絕產生句中孤立聲母的劣質路徑
            if st.tokens.count >= 2, st.tokens.dropLast().contains(where: { $0.kind != .syllable }) {
                continue
            }
            let sig = st.tokens.map { "\($0.kind):\($0.text)" }.joined(separator: "'")
            if seenSig.insert(sig).inserted {
                topStates.append(st)
                if topStates.count >= 3 { break }
            }
        }
        guard !topStates.isEmpty else { return nil }

        // 計算原字面基準分數（含句中孤立聲母與碎裂單字母結構懲罰）
        let litExactScore: Int = if literalExactTopScore > 0 {
            literalExactTopScore - segmentPenalty + 5_500 * max(0, literalTokens.count - 1)
        } else {
            Int.min / 4
        }
        let litToneReqsForScore = toneRequirements(for: literalTokens, tone1Ends: p.tone1Ends)
        let litPathScore: Int = if !hasDisallowedSharp, literalTokens.count >= 2,
                                   let topPath = (try? sentencePaths(tokens: literalTokens, toneReqs: litToneReqsForScore))?.first {
            topPath.score
        } else {
            Int.min / 4
        }
        let litRawBest = max(litExactScore, litPathScore)
        var litAnomalyPenalty = 0
        if !isAllInitials {
            for (idx, tok) in literalTokens.enumerated() {
                if tok.kind == .partial, !activeSyllabifier.prefixes.contains(tok.text) {
                    litAnomalyPenalty += 9_500
                } else if tok.kind != .syllable, idx < literalTokens.count - 1 {
                    litAnomalyPenalty += 6_800
                } else if hasBareSplitAnomaly, tok.kind == .syllable, Self.bareSplitSyllables.contains(tok.text) {
                    litAnomalyPenalty += 3_600
                }
            }
        }
        let literalBestScore = (litRawBest <= Int.min / 8) ? -45_000 : (litRawBest - litAnomalyPenalty)

        struct EvaluatedHypothesis {
            var state: LatticeBeamState
            var totalScore: Int
            var primaryCandidate: Candidate
            var secondaryCandidates: [Candidate]
            var hasExactWord: Bool
            var hasMultiSyllableSupport: Bool
        }

        var evaluated: [EvaluatedHypothesis] = []
        for st in topStates {
            let hKey = st.tokens.map(\.text).joined()
            let hToneReqs = toneRequirements(for: st.tokens, tone1Ends: p.tone1Ends)
            let hExact = try words(forTokens: st.tokens, toneReqs: hToneReqs, limit: 4, fullInputKey: hKey)
            let hPaths = st.tokens.count >= 2 ? (try sentencePaths(tokens: st.tokens, toneReqs: hToneReqs)) : []
            let hExactBest: Int = if let firstE = hExact.first {
                firstE.score - segmentPenalty + 5_500 * max(0, st.tokens.count - 1)
            } else {
                Int.min / 4
            }
            let hPathBest = hPaths.first?.score ?? (Int.min / 4)
            let hLexScore = max(hExactBest, hPathBest)
            guard hLexScore > Int.min / 8 else { continue }

            // 檢查被修改的音節是否構成真實多音節詞彙或強語法搭配（防止合法音節被誤糾為生僻單字拼盤）
            var multiSylSupport = false
            if st.tokens.count >= 2, let firstE = hExact.first, firstE.score >= 1800 {
                multiSylSupport = true
            } else if !hPaths.isEmpty {
                multiSylSupport = hPaths.contains { candPath in
                    guard !candPath.parts.isEmpty else { return false }
                    var tokCursor = 0
                    for (partIdx, part) in candPath.parts.enumerated() {
                        let len = max(1, part.reading.split(separator: " ").count)
                        let rangeEnd = tokCursor + len
                        var touchesEdit = false
                        for ti in tokCursor..<min(rangeEnd, 30) {
                            if (st.editedMask & (UInt32(1) << UInt32(ti))) != 0 {
                                touchesEdit = true
                                break
                            }
                        }
                        if touchesEdit {
                            let prevPart = partIdx > 0 ? candPath.parts[partIdx - 1] : nil
                            let nextPart = (partIdx + 1 < candPath.parts.count) ? candPath.parts[partIdx + 1] : nil
                            let prevBonus = prevPart.map { contextBonus(prev: $0, curr: part, spanLength: len, isStart: false) } ?? 0
                            let nextBonus = nextPart.map { contextBonus(prev: part, curr: $0, spanLength: 1, isStart: false) } ?? 0
                            let hasStrongPair = (len >= 2 && part.score >= 2000)
                                || prevBonus >= 3400
                                || nextBonus >= 3400
                                || (prevBonus >= 1800 && nextBonus >= 1800 && prevBonus + nextBonus >= 3800)
                            if !hasStrongPair {
                                return false
                            }
                        }
                        tokCursor = rangeEnd
                    }
                    return true
                }
            }

            // 嚴格判別閘門（Dual-Gate Discriminator）：無論字面是否碎裂，任何改動過的音節假設都必須形成真實多音節詞彙或強語法搭配（杜絕將漢語拼音如 wocao 誤糾為「還哈丫」等生僻單字拼盤）
            let singleTouchHighFreq = st.tokens.count == 1 && st.usedTouch && (hExact.first?.score ?? 0) >= 8500
            guard multiSylSupport || singleTouchHighFreq else { continue }
            if hExact.isEmpty, let bestPath = hPaths.first {
                var tokCursor = 0
                var leavesDanglingSplitVowel = false
                for (partIdx, part) in bestPath.parts.enumerated() {
                    let span = max(1, part.reading.split(separator: " ").count)
                    if span == 1, tokCursor > 0, tokCursor < st.tokens.count,
                       Self.diphthongSplitVowels.contains(st.tokens[tokCursor].text),
                       !p.apostropheEnds.contains(st.tokens[tokCursor].start) {
                        let prevPart = partIdx > 0 ? bestPath.parts[partIdx - 1] : nil
                        let strongPrev = prevPart.map { contextBonus(prev: $0, curr: part, spanLength: 1, isStart: false) >= 3400 } == true
                        if !strongPrev {
                            leavesDanglingSplitVowel = true
                            break
                        }
                    }
                    tokCursor += span
                }
                if leavesDanglingSplitVowel { continue }
            }

            var cands: [Candidate] = []
            var candSeen = Set<String>()
            func push(_ c: Candidate) {
                if candSeen.insert(c.text).inserted { cands.append(c) }
            }
            if !hExact.isEmpty {
                for e in hExact.prefix(2) {
                    push(makeCandidate(e, fullRaw))
                }
            }
            for path in hPaths.prefix(hExact.isEmpty ? 2 : 1) {
                let text = path.parts.map { opts.script == .simplified ? $0.simp : $0.text }.joined()
                let trad = path.parts.map(\.text).joined()
                let readingRaw = path.parts.map(\.reading).joined(separator: " ")
                let dispReading = Wugniu.displayReading(
                    readingRaw,
                    distinguishesTsiedoe: opts.distinguishesTsiedoe,
                    accent: opts.accent,
                    scheme: opts.scheme,
                    checkedToneCoda: opts.checkedToneCoda,
                    text: trad
                )
                push(Candidate(
                    text: text,
                    traditionalText: trad,
                    reading: dispReading,
                    canonicalReading: readingRaw,
                    matchedInput: fullRaw,
                    isUserMemory: path.parts.count == 1 && path.parts[0].source == "user"
                ))
            }

            guard let primary = cands.first else { continue }
            evaluated.append(EvaluatedHypothesis(
                state: st,
                totalScore: hLexScore - st.editPenalty,
                primaryCandidate: primary,
                secondaryCandidates: Array(cands.dropFirst()),
                hasExactWord: !hExact.isEmpty,
                hasMultiSyllableSupport: multiSylSupport
            ))
        }

        guard !evaluated.isEmpty else { return nil }
        evaluated.sort { $0.totalScore > $1.totalScore }
        let best = evaluated[0]

        // Tier 1 升任第 1 位判定（僅在開啟「增強糾錯」時允許升任第 1 位與改動預編輯分詞）
        let wouldPromote: Bool
        if literalHasAnomaly {
            wouldPromote = best.totalScore > literalBestScore + 1_200
        } else if best.state.usedTouch && literalExactTopScore < 2_400 {
            wouldPromote = best.totalScore > literalBestScore + 3_800
        } else if literalTokens.count >= 2 && literalExactTopScore == 0 && best.hasMultiSyllableSupport {
            wouldPromote = best.totalScore > literalBestScore + 4_600
        } else {
            wouldPromote = false
        }

        if opts.usesEnhancedTypoCorrection && wouldPromote {
            let secondDistinct = evaluated.dropFirst().first {
                $0.primaryCandidate.reading != best.primaryCandidate.reading
                    && $0.primaryCandidate.text != best.primaryCandidate.text
                    && $0.totalScore > literalBestScore + 2_200
            }?.primaryCandidate
            var extras = best.secondaryCandidates
            // 僅對勝出的最佳路徑提取真正發生糾錯、且原字面同區間並無詞庫整詞的開頭 2–4 音節多字前綴詞（如 tvusaaqla → 做啥），
            // 絕不提取單字，亦不搶佔原字面已合法成詞的前綴
            if best.state.tokens.count > 2 {
                var extraSeen = Set([best.primaryCandidate.text] + extras.map(\.text))
                if let s = secondDistinct { extraSeen.insert(s.text) }
                for prefLen in stride(from: min(4, best.state.tokens.count - 1), through: 2, by: -1) {
                    let prefixMask: UInt32 = (UInt32(1) << UInt32(min(prefLen, 30))) - 1
                    guard (best.state.editedMask & prefixMask) != 0 else { continue }
                    let prefToks = Array(best.state.tokens.prefix(prefLen))
                    let prefEnd = prefToks.last!.end
                    if let litEndIdx = literalTokens.firstIndex(where: { $0.end == prefEnd }) {
                        let litPrefToks = Array(literalTokens[0...litEndIdx])
                        if litPrefToks.count >= 2,
                           litPrefToks.allSatisfy({ $0.kind == .syllable && !isDisallowedInputSyllable($0.text) }) {
                            let litPrefKey = litPrefToks.map(\.text).joined()
                            let litToneReqs = toneRequirements(for: litPrefToks, tone1Ends: p.tone1Ends)
                            if let topLitPref = (try words(forTokens: litPrefToks, toneReqs: litToneReqs, limit: 1, fullInputKey: litPrefKey)).first,
                               topLitPref.score >= 1_800 {
                                continue
                            }
                        }
                    }
                    let prefKey = prefToks.map(\.text).joined()
                    let prefMatched = p.rawPrefix(letters: prefEnd)
                    for pe in (try words(forTokens: prefToks, limit: 3, fullInputKey: prefKey)).prefix(2)
                        where (2...4).contains(pe.text.count) {
                        let c = makeCandidate(pe, prefMatched)
                        if extraSeen.insert(c.text).inserted {
                            extras.append(c)
                        }
                    }
                }
            }
            for other in evaluated.dropFirst().prefix(2) where other.totalScore > literalBestScore {
                if other.primaryCandidate.text != secondDistinct?.text {
                    extras.append(other.primaryCandidate)
                }
            }
            return FuzzyLatticeOutcome(
                promotesToPrimary: true,
                primaryTokens: best.state.tokens,
                primaryCandidate: best.primaryCandidate,
                secondaryDistinctCandidate: secondDistinct,
                additionalCandidates: extras,
                hasExactWord: best.hasExactWord,
                usedTouchSample: best.state.usedTouch
            )
        }

        // Tier 2 ／ 關閉「增強糾錯」保守輔助（置於第 2／3 位，不改第 1 位與預編輯切分）
        let tier2Margin = best.state.usedTouch ? -1_800 : 1_200
        guard wouldPromote || (literalExactTopScore < 8_000 && best.totalScore > literalBestScore + tier2Margin) else {
            return nil
        }
        var tier2List: [Candidate] = [best.primaryCandidate]
        if let sec = evaluated.dropFirst().first,
           sec.primaryCandidate.text != best.primaryCandidate.text,
           sec.totalScore > literalBestScore + tier2Margin {
            tier2List.append(sec.primaryCandidate)
        }
        return FuzzyLatticeOutcome(
            promotesToPrimary: false,
            primaryTokens: literalTokens,
            primaryCandidate: best.primaryCandidate,
            secondaryDistinctCandidate: nil,
            additionalCandidates: tier2List,
            hasExactWord: best.hasExactWord,
            usedTouchSample: best.state.usedTouch
        )
    }

    func lookupGloss(for traditionalText: String) -> String? {
        guard !traditionalText.isEmpty else { return nil }
        if let cached = glossCache[traditionalText] {
            return cached
        }
        var found: String?
        try? db.query(
            "SELECT gloss FROM entry WHERE text = ? AND gloss IS NOT NULL AND gloss != '' ORDER BY score DESC LIMIT 1",
            [.text(traditionalText)]
        ) { row in
            found = row.optionalString(0)
        }
        if glossCache.count > 4096 { glossCache.removeAll(keepingCapacity: true) }
        glossCache[traditionalText] = found
        return found
    }

    private func computePredictions(after context: String, limit: Int) throws -> [Candidate] {
        let trimmed = context.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, limit > 0 else { return [] }
        let opts = _options
        var out: [Candidate] = []
        var seen = Set<String>()
        let predKind: CandidateKind = opts.isMandarinMode ? .mandarin : .lexicon

        func appendCandidate(traditional: String, reading: String = "") {
            guard !traditional.isEmpty else { return }
            let resolvedTrad = (opts.isMandarinMode && !traditional.contains("{"))
                ? traditional
                : resolvePreferredFunctionWords(in: traditional, opts: opts)
            guard !resolvedTrad.contains("{"), !resolvedTrad.contains("}") else { return }
            let display = opts.script == .simplified ? converter.toSimplified(resolvedTrad) : resolvedTrad
            guard seen.insert(display).inserted else { return }
            out.append(Candidate(
                text: display,
                traditionalText: resolvedTrad,
                reading: reading,
                matchedInput: "",
                kind: predKind
            ))
        }

        if opts.isMandarinMode {
            // 普通話模式隔離 Bigram（嚴禁讀取未加 "md:" 前綴的吳語 Bigram）
            for nextTrad in memory.topBigrams(after: "md:\(trimmed)", limit: 6) where !functionWordClusterTexts.contains(nextTrad) {
                appendCandidate(traditional: nextTrad)
            }
            if trimmed.count > 2 {
                let tail2 = String(trimmed.suffix(2))
                for nextTrad in memory.topBigrams(after: "md:\(tail2)", limit: 4) where !functionWordClusterTexts.contains(nextTrad) {
                    appendCandidate(traditional: nextTrad)
                }
            }
            if (1...3).contains(trimmed.count) {
                let domainClause = mandarinDomainSQLClause()
                var suffixItems: [(suffix: String, score: Int)] = []
                var seenSuffix = Set<String>()
                try db.query(
                    "SELECT text, score, domain FROM mandarin WHERE text > ? AND text < ? \(domainClause) ORDER BY score DESC LIMIT 36",
                    [.text(trimmed), .text(trimmed + "\u{FFFF}")]
                ) { row in
                    let full = row.string(0)
                    guard full.hasPrefix(trimmed), full.count > trimmed.count else { return }
                    guard let sc = filterAndScoreMandarinDomain(score: row.int(1), domain: row.optionalString(2)) else { return }
                    let suffix = String(full.dropFirst(trimmed.count))
                    guard (1...3).contains(suffix.count), seenSuffix.insert(suffix).inserted else { return }
                    suffixItems.append((suffix, sc))
                }
                if !_options.enabledDomains.isEmpty {
                    suffixItems.sort { $0.score > $1.score }
                }
                for item in suffixItems.prefix(6) {
                    appendCandidate(traditional: item.suffix)
                }
            }
            var sliced = Array(out.prefix(limit))
            annotateMandarinCandidateWuReadingsLocked(&sliced)
            return sliced
        }

        // 2. 用戶個人實詞 Bigram 記憶（僅用於上屏後聯想列，過濾虛詞簇以確保正字法偏好始終即時生效）
        for nextTrad in memory.topBigrams(after: trimmed, limit: 6) where !functionWordClusterTexts.contains(nextTrad) {
            appendCandidate(traditional: nextTrad)
        }
        if trimmed.count > 2 {
            let tail2 = String(trimmed.suffix(2))
            for nextTrad in memory.topBigrams(after: tail2, limit: 4) where !functionWordClusterTexts.contains(nextTrad) {
                appendCandidate(traditional: nextTrad)
            }
        }

        // 3. 詞庫複合詞前綴續寫（如「上海」→「閒話／人／話／市」、「歡」→「喜」、「白」→「相」，並套用正字法偏好如「早」→「丄向／浪向」）
        if (1...3).contains(trimmed.count) {
            var fetchedEntries: [Entry] = []
            var queryPrefixes = [trimmed]
            let laonNormalized = trimmed
                .replacingOccurrences(of: "丄", with: "浪")
                .replacingOccurrences(of: "埌", with: "浪")
                .replacingOccurrences(of: "上", with: "浪")
            if laonNormalized != trimmed {
                queryPrefixes.append(laonNormalized)
            }
            for qp in queryPrefixes {
                try db.query(
                    "SELECT text, COALESCE(simp, text), reading, score, gloss, fw_tag, source, domain, yinping FROM entry WHERE text > ? AND text < ? ORDER BY score DESC LIMIT 36",
                    [.text(qp), .text(qp + "\u{FFFF}")]
                ) { row in
                    guard let e = filterAndScoreDomain(Entry(row)) else { return }
                    guard e.text.hasPrefix(qp), e.text.count > qp.count else { return }
                    if qp != trimmed || trimmed == "丄" || trimmed == "埌" {
                        guard e.fwTag == "{laon_loc}" || e.fwTag == "{laon shian}" else { return }
                    }
                    fetchedEntries.append(e)
                }
            }
            let rankedEntries = applyFunctionWordPreference(fetchedEntries)
            var suffixEntries: [(suffix: String, score: Int)] = []
            var seenSuffix = Set<String>()
            let literaryZaiWords: Set<String> = [
                "善哉", "哀哉", "悠哉", "優哉", "優哉游哉", "怪哉", "妙哉", "悲哉", "嗚呼哀哉", "得其所哉", "謝覺哉", "木村拓哉",
            ]
            for e in rankedEntries {
                var suffix = String(e.text.dropFirst(trimmed.count))
                if suffix.hasSuffix("哉"), !literaryZaiWords.contains(e.text) {
                    suffix = String(suffix.dropLast()) + "了"
                }
                guard (1...3).contains(suffix.count), seenSuffix.insert(suffix).inserted else { continue }
                suffixEntries.append((suffix, e.score))
            }
            for item in suffixEntries.prefix(5) {
                appendCandidate(traditional: item.suffix)
            }
        }

        return Array(out.prefix(limit))
    }

    // MARK: - Words & Token Matching

    func filterAndScoreDomain(_ e: Entry) -> Entry? {
        guard let domStr = e.domain, !domStr.isEmpty else {
            return e.source == "domain" ? nil : e
        }
        let enabled = _options.enabledDomains
        let matched = !enabled.isEmpty && domStr.split(separator: ",").contains {
            if let d = LexiconDomain(rawValue: String($0)) { return enabled.contains(d) }
            return false
        }
        if e.source == "domain", !matched {
            return nil
        }
        var out = e
        if matched {
            out.score += 1200
        }
        return out
    }

    /// 過濾並為 `mandarin` 表中的專業領域詞條（`domain != nil`）計分：
    /// 基礎普通話詞庫（`domain == nil`）始終保留；領域詞條僅於對應領域已開啟時保留並加 `+1200` 提權。
    func filterAndScoreMandarinDomain(score: Int, domain: String?) -> Int? {
        guard let domStr = domain, !domStr.isEmpty else { return score }
        let enabled = _options.enabledDomains
        guard !enabled.isEmpty else { return nil }
        let matched = domStr.split(separator: ",").contains {
            if let d = LexiconDomain(rawValue: String($0)) { return enabled.contains(d) }
            return false
        }
        return matched ? score + 1200 : nil
    }

    /// 為 `mandarin` SQL 查詢附加領域過濾條件，避免停用領域的高分詞在 SQL `LIMIT` 階段擠掉基礎詞條或已開啟領域詞條。
    func mandarinDomainSQLClause() -> String {
        let enabled = _options.enabledDomains
        if enabled.isEmpty {
            return "AND domain IS NULL"
        }
        let clauses = enabled.map(\.rawValue).sorted().map { "domain LIKE '%\($0)%'" }.joined(separator: " OR ")
        return "AND (domain IS NULL OR \(clauses))"
    }

    /// 套用整串輸入動態選詞偏好（如打 `l` 常選「了」時升至「老」之前，不影響正字法組內設定亦不污染底層 Viterbi）。
    func applyMemoryAndContext(
        _ entries: [Entry],
        inputKey: String?,
        allowSelectionBoost: Bool = false
    ) -> [Entry] {
        guard !entries.isEmpty else { return entries }
        let selectionBoosts: [String: Int] = if allowSelectionBoost, let key = inputKey, !key.isEmpty {
            memory.selectionPreferenceBoosts(for: key)
        } else {
            [:]
        }
        guard !selectionBoosts.isEmpty else { return entries }
        var anyBoosted = false
        var adjusted = entries
        for i in adjusted.indices {
            let e = adjusted[i]
            if let target = selectionPreferenceTargetLocked(text: e.text, reading: e.reading, explicitTag: e.fwTag),
               let selDelta = selectionBoosts[target], selDelta != 0 {
                adjusted[i].score += selDelta
                anyBoosted = true
            }
        }
        guard anyBoosted else { return entries }
        return adjusted.enumerated().sorted { lhs, rhs in
            if lhs.element.score != rhs.element.score { return lhs.element.score > rhs.element.score }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }

    private func matchingDbSyllables(for token: Syllabifier.Token, allowBareNasalAsInitial: Bool = false) -> Set<String> {
        if isDisallowedInputSyllable(token.text) {
            return []
        }
        switch token.kind {
        case .syllable:
            var out = inputToDbSyllables[token.text] ?? []
            if allowBareNasalAsInitial, token.text == "n" || token.text == "m" {
                out.formUnion(initialToDbSyllables[token.text] ?? [])
            }
            return out
        case .initial:
            return initialToDbSyllables[token.text] ?? []
        case .partial:
            var out = Set<String>()
            for (dbSyl, allowed) in acceptableInputsCache {
                if allowed.contains(where: { $0.hasPrefix(token.text) }) {
                    out.insert(dbSyl)
                }
            }
            return out
        }
    }

    private func toneRequirements(for tokens: [Syllabifier.Token], tone1Ends: Set<Int>) -> [ToneRequirement] {
        let strict = _options.usesStrictToneInput
        let scheme = _options.scheme
        let coda = _options.checkedToneCoda
        let hasImplicitDevoiced = tokens.contains { tok in
            Wugniu.isSonorantYinpingInput(tok.text, scheme: scheme, checkedToneCoda: coda)
                || (tok.kind == .initial && scheme == .wugniu && tok.text == "kn")
        }
        if tone1Ends.isEmpty && !strict && !hasImplicitDevoiced {
            return []
        }
        return tokens.map { tok in
            if tone1Ends.contains(tok.end) {
                return .requireTone1
            }
            if Wugniu.isSonorantYinpingInput(tok.text, scheme: scheme, checkedToneCoda: coda)
                || (tok.kind == .initial && scheme == .wugniu && tok.text == "kn") {
                return .requireTone1
            }
            if strict && (tok.kind == .syllable || tok.kind == .initial) {
                return .requireNonTone1
            }
            return .any
        }
    }

    @inline(__always)
    func matchesToneRequirements(_ reqs: [ToneRequirement], yinpingMask: Int) -> Bool {
        guard !reqs.isEmpty else { return true }
        for (idx, req) in reqs.enumerated() where idx < 15 {
            switch req {
            case .any:
                continue
            case .requireTone1:
                if ((yinpingMask >> idx) & 1) == 0 { return false }
            case .requireNonTone1:
                let hasTone1 = ((yinpingMask >> idx) & 1) != 0
                let isDual = ((yinpingMask >> (idx + 16)) & 1) != 0
                if hasTone1 && !isDual { return false }
            }
        }
        return true
    }

    static func toneCacheSuffix(_ reqs: [ToneRequirement]) -> String {
        guard !reqs.isEmpty, reqs.contains(where: { $0 != .any }) else { return "" }
        return "|t:" + reqs.map { String($0.rawValue) }.joined()
    }

    func passesSuzhouOeEGate(inputSyl: String, entrySyl: String, entryChar: Character?) -> Bool {
        guard _options.accent.suzhouOeE else { return true }
        if let plainSet = acceptableInputsWithoutSuzhouOeECache[entrySyl], !plainSet.contains(inputSyl) {
            guard let ch = entryChar, Wugniu.suzhouOeECharacters.contains(ch) else {
                return false
            }
        }
        return true
    }

    func passesDevoicedCheckedGate(inputSyl: String, entryChar: Character?) -> Bool {
        guard Wugniu.isCheckedSonorantDevoicedInput(inputSyl, scheme: _options.scheme, checkedToneCoda: _options.checkedToneCoda) else {
            return true
        }
        guard let ch = entryChar, Wugniu.devoicedCheckedCharacters.contains(ch) else {
            return false
        }
        return true
    }

    private func matchesTokens(_ tokens: [Syllabifier.Token], entryReading: String, entryText: String = "") -> Bool {
        let entrySyls = entryReading.split(separator: " ").map(String.init)
        guard entrySyls.count == tokens.count else { return false }
        let entryChars = Array(entryText)
        let hasAlignedChars = entryChars.count == entrySyls.count
        let hasInitialToken = tokens.contains { $0.kind == .initial }
        for (idx, (tok, entrySyl)) in zip(tokens, entrySyls).enumerated() {
            let allowed = acceptableInputsCache[entrySyl] ?? uncachedAcceptableInputs(for: entrySyl)
            let ch: Character? = hasAlignedChars ? entryChars[idx] : nil
            switch tok.kind {
            case .syllable:
                if isDisallowedInputSyllable(tok.text) { return false }
                if allowed.contains(tok.text) {
                    if !passesSuzhouOeEGate(inputSyl: tok.text, entrySyl: entrySyl, entryChar: ch) { return false }
                    if !passesDevoicedCheckedGate(inputSyl: tok.text, entryChar: ch) { return false }
                    continue
                }
                if hasInitialToken, tok.text == "n" || tok.text == "m",
                   initialToDbSyllables[tok.text]?.contains(entrySyl) == true {
                    continue
                }
                return false
            case .initial:
                if initialToDbSyllables[tok.text]?.contains(entrySyl) != true {
                    return false
                }
                if tok.text == "lh" {
                    let isCheckedDevoiced = ch.map { Wugniu.devoicedCheckedCharacters.contains($0) } == true
                    if !isCheckedDevoiced, !devoicedDbSyllables.contains(entrySyl) {
                        return false
                    }
                }
            case .partial:
                if isDisallowedInputSyllable(tok.text) { return false }
                let ok = allowed.contains { cand in
                    cand.hasPrefix(tok.text)
                        && passesSuzhouOeEGate(inputSyl: cand, entrySyl: entrySyl, entryChar: ch)
                        && passesDevoicedCheckedGate(inputSyl: cand, entryChar: ch)
                }
                if !ok { return false }
            }
        }
        return true
    }

    /// 根據 Token 序列（支援完整音節、單打聲母、句尾聲母與音節前綴）查詢詞條，嚴格要求 `syllable_count == tokens.count`。
    func words(
        forTokens tokens: [Syllabifier.Token],
        toneReqs: [ToneRequirement] = [],
        limit: Int = 24,
        fullInputKey: String? = nil,
        allowSelectionBoost: Bool = false
    ) throws -> [Entry] {
        guard !tokens.isEmpty else { return [] }
        if tokens.contains(where: { isDisallowedInputSyllable($0.text) }) {
            return []
        }
        let allCompleteSyllables = tokens.allSatisfy { $0.kind == .syllable }
        if allCompleteSyllables {
            var res = try words(forSyllables: tokens.map(\.text), toneReqs: toneReqs, limit: limit)
            // 若為單字母 n 或 m，同時補充作為聲母的候選並按總分排序（讓「儂 non」排在「嗯 n」之前）
            if tokens.count == 1, tokens[0].text == "n" || tokens[0].text == "m" {
                let initTok = Syllabifier.Token(text: tokens[0].text, start: tokens[0].start, end: tokens[0].end, kind: .initial)
                let extra = try wordsForSingleNonSyllableToken(initTok, toneReq: toneReqs.first ?? .any, limit: limit)
                // 成音節鼻音（嗯 n、姆 m、嘸 m）分數普遍低於同聲母常用字，單按分數排會落到十幾位之後而「打不出」：
                // 保留前 3 個聲母字（儂、㑚、你／末、沒…），之後緊接分數最高的 4 個成音節字，其餘仍按分數。
                let nasalTop = Array(res.sorted { $0.score > $1.score }.prefix(4))
                var seen = Set(res.map(\.text))
                var merged = res
                for e in extra where seen.insert(e.text).inserted {
                    merged.append(e)
                }
                merged.sort { $0.score > $1.score }
                let nasalTexts = Set(nasalTop.map(\.text))
                let rest = merged.filter { !nasalTexts.contains($0.text) }
                res = Array(rest.prefix(3)) + nasalTop + Array(rest.dropFirst(3))
            }
            if fullInputKey != nil {
                res = applyMemoryAndContext(res, inputKey: fullInputKey, allowSelectionBoost: allowSelectionBoost)
            }
            return Array(res.prefix(limit))
        }

        let tokenDesc = tokens.map { "\($0.kind):\($0.text)" }.joined(separator: "'")
        let cacheKey = "tok|\(tokenDesc)|\(limit)\(Self.toneCacheSuffix(toneReqs))"
        if let cached = wordCache[cacheKey] {
            return fullInputKey != nil
                ? applyMemoryAndContext(cached, inputKey: fullInputKey, allowSelectionBoost: allowSelectionBoost)
                : cached
        }

        var result: [Entry] = []
        let k = tokens.count

        if k == 1 {
            result = try wordsForSingleNonSyllableToken(tokens[0], toneReq: toneReqs.first ?? .any, limit: limit)
        } else if tokens[0].kind == .syllable, tokens[0].text != "n", tokens[0].text != "m" {
            // 前綴為一個或多個完整音節，後續為聲母或前綴（如 chian khau d、ya su c、non h）
            let leadingSyls = tokens.prefix(while: { $0.kind == .syllable }).map(\.text)
            var fuzzySets: [Set<String>] = []
            for ls in leadingSyls {
                guard let dbSyls = inputToDbSyllables[ls], !dbSyls.isEmpty else {
                    return []
                }
                fuzzySets.append(Set(dbSyls.map(Wugniu.fuzzySyllable)))
            }
            var fuzzyPrefixes: [String] = [""]
            for fs in fuzzySets {
                var next: [String] = []
                for pfx in fuzzyPrefixes {
                    for f in fs {
                        next.append(pfx + f)
                    }
                }
                fuzzyPrefixes = Array(next.prefix(16))
            }
            var byText: [String: Entry] = [:]
            let queryLimit = max(limit * 8, 128)
            for fp in fuzzyPrefixes {
                try db.query(
                    "SELECT text, COALESCE(simp, text), reading, score, gloss, fw_tag, source, domain, yinping FROM entry WHERE syllable_count = ? AND fuzzy_key >= ? AND fuzzy_key < ? ORDER BY score DESC LIMIT ?",
                    [.int(k), .text(fp), .text(fp + "{"), .int(queryLimit)]
                ) { row in
                    guard let e = filterAndScoreDomain(Entry(row)) else { return }
                    guard matchesToneRequirements(toneReqs, yinpingMask: e.yinping) else { return }
                    guard matchesTokens(tokens, entryReading: e.reading, entryText: e.text) else { return }
                    if byText[e.text].map({ e.score > $0.score }) ?? true {
                        byText[e.text] = e
                    }
                }
            }
            result = byText.values.sorted { $0.score > $1.score }
            result = applyFunctionWordPreference(result)
        } else if k <= 6 {
            // 首個 Token 即為聲母（如 nh、bd、shgh 等多聲母簡拼）
            var byText: [String: Entry] = [:]
            var charSets: [Set<Character>] = []
            for tok in tokens {
                let syls = matchingDbSyllables(for: tok, allowBareNasalAsInitial: true)
                let chars = Set(syls.compactMap(\.first))
                charSets.append(chars)
            }
            if !charSets.contains(where: \.isEmpty) {
                var initKeys: [String] = [""]
                for cs in charSets {
                    var next: [String] = []
                    for prefix in initKeys {
                        for c in cs {
                            next.append(prefix + String(c))
                        }
                    }
                    initKeys = Array(next.prefix(16))
                }
                let queryLimit = max(limit * 8, 128)
                for ik in initKeys {
                    try db.query(
                        "SELECT text, COALESCE(simp, text), reading, score, gloss, fw_tag, source, domain, yinping FROM entry WHERE initials = ? AND syllable_count = ? ORDER BY score DESC LIMIT ?",
                        [.text(ik), .int(k), .int(queryLimit)]
                    ) { row in
                        guard let e = filterAndScoreDomain(Entry(row)) else { return }
                        guard matchesToneRequirements(toneReqs, yinpingMask: e.yinping) else { return }
                        guard matchesTokens(tokens, entryReading: e.reading, entryText: e.text) else { return }
                        if byText[e.text].map({ e.score > $0.score }) ?? true {
                            byText[e.text] = e
                        }
                    }
                }
            }
            result = byText.values.sorted { $0.score > $1.score }
            result = applyFunctionWordPreference(result)
        }

        result = matchingCoinedEntriesLocked(tokens: tokens, toneReqs: toneReqs) + result
        if result.count > limit { result = Array(result.prefix(limit)) }
        wordCache.set(result, forKey: cacheKey, cost: result.count)
        return fullInputKey != nil
            ? applyMemoryAndContext(result, inputKey: fullInputKey, allowSelectionBoost: allowSelectionBoost)
            : result
    }

    private func wordsForSingleNonSyllableToken(_ token: Syllabifier.Token, toneReq: ToneRequirement = .any, limit: Int) throws -> [Entry] {
        let standardCap = 256
        let initCacheKey = "init1|\(_options.scheme.rawValue)|\(token.kind)|\(token.text)|t:\(toneReq.rawValue)"
        if limit <= standardCap, let cached = wordCache[initCacheKey] {
            return cached.count > limit ? Array(cached.prefix(limit)) : cached
        }
        let matchingSyls = matchingDbSyllables(for: token, allowBareNasalAsInitial: true)
        guard !matchingSyls.isEmpty else { return [] }
        let singleReqs = toneReq == .any ? [] : [toneReq]
        var byText: [String: Entry] = [:]
        // 全庫單音節最大 fuzzy_key 桶僅 321 條，以 fuzzy_key 聚合查詢並精篩 matchingSyls，減少重複 SQLite 查詢且零遺漏
        let fuzzySyls = Set(matchingSyls.map(Wugniu.fuzzySyllable)).sorted()
        let perBucketLimit = 384
        for fSyl in fuzzySyls {
            try db.query(
                "SELECT text, COALESCE(simp, text), reading, score, gloss, fw_tag, source, domain, yinping FROM entry WHERE fuzzy_key = ? AND syllable_count = 1 ORDER BY score DESC LIMIT ?",
                [.text(fSyl), .int(perBucketLimit)]
            ) { row in
                let rawReading = row.string(2)
                guard matchingSyls.contains(rawReading) else { return }
                guard let e = filterAndScoreDomain(Entry(row)) else { return }
                guard matchesToneRequirements(singleReqs, yinpingMask: e.yinping) else { return }
                if token.kind == .initial, token.text == "lh" {
                    let isTone1 = (e.yinping & 1) != 0
                    let isCheckedDevoiced = e.text.first.map { Wugniu.devoicedCheckedCharacters.contains($0) } == true
                    guard isTone1 || isCheckedDevoiced else { return }
                }
                if token.kind == .partial {
                    guard matchesTokens([token], entryReading: e.reading, entryText: e.text) else { return }
                }
                if byText[e.text].map({ e.score > $0.score }) ?? true {
                    byText[e.text] = e
                }
            }
        }
        var result = byText.values.sorted { $0.score > $1.score }
        result = applyFunctionWordPreference(result)
        let stored = result.count > standardCap ? Array(result.prefix(standardCap)) : result
        wordCache.set(stored, forKey: initCacheKey, cost: stored.count)
        if result.count > limit { result = Array(result.prefix(limit)) }
        return result
    }

    private func words(key: String, column: String, limit: Int = 24) throws -> [Entry] {
        let cacheKey = "\(column)|\(key)|\(limit)"
        if let cached = wordCache[cacheKey] { return cached }
        var result: [Entry] = []
        try db.query(
            "SELECT text, COALESCE(simp, text), reading, score, gloss, fw_tag, source, domain, yinping FROM entry WHERE \(column) = ? ORDER BY score DESC LIMIT ?",
            [.text(key), .int(limit * 2)]
        ) {
            if let e = filterAndScoreDomain(Entry($0)) {
                result.append(e)
            }
        }
        result.sort { $0.score > $1.score }
        result = applyFunctionWordPreference(result)
        if result.count > limit { result = Array(result.prefix(limit)) }
        wordCache.set(result, forKey: cacheKey, cost: result.count)
        return result
    }

    /// 根據當前「拼音方案」、「分尖團」、「口音」與「聲調」設定嚴格查詢匹配的詞條。
    private func words(forSyllables inputSyllables: [String], toneReqs: [ToneRequirement] = [], limit: Int = 24) throws -> [Entry] {
        guard !inputSyllables.isEmpty else { return [] }
        let scheme = _options.scheme
        if inputSyllables.contains(where: { isDisallowedInputSyllable($0) }) {
            return []
        }

        let standardCap = inputSyllables.count == 1 ? 256 : 32
        let baseCacheKey = "syl|\(scheme.rawValue)|\(inputSyllables.joined(separator: "'"))\(Self.toneCacheSuffix(toneReqs))"
        if limit <= standardCap, let cached = wordCache[baseCacheKey] {
            return cached.count > limit ? Array(cached.prefix(limit)) : cached
        }
        let customCacheKey = "\(baseCacheKey)|\(limit)"
        if limit > standardCap, let cached = wordCache[customCacheKey] {
            return cached
        }

        var fuzzySets: [Set<String>] = []
        for inSyl in inputSyllables {
            guard let dbSyls = inputToDbSyllables[inSyl], !dbSyls.isEmpty else {
                return []
            }
            fuzzySets.append(Set(dbSyls.map(Wugniu.fuzzySyllable)))
        }

        let fetchCap = max(limit, standardCap)
        var byText: [String: Entry] = [:]
        let joinedInput = inputSyllables.joined(separator: " ")

        var exactTexts = Set<String>()
        var maxExactScore: Int?
        func scoreForDisplayMatch(_ e: inout Entry) {
            let display = Wugniu.displayReading(e.reading, distinguishesTsiedoe: _options.distinguishesTsiedoe, accent: _options.accent, scheme: scheme, checkedToneCoda: _options.checkedToneCoda, text: e.text)
            let isExact: Bool
            if display == joinedInput {
                isExact = true
            } else {
                let dispSyls = display.split(separator: " ").map(String.init)
                isExact = dispSyls.count == inputSyllables.count
                    && zip(dispSyls, inputSyllables).allSatisfy { dispSyl, inSyl in
                        if dispSyl == inSyl { return true }
                        if _options.usesAffricateShorthand, Wugniu.applyAffricateShorthand([dispSyl]).contains(inSyl) { return true }
                        if _options.usesNasalMedialShorthand {
                            if dispSyl.hasPrefix("gni"), inSyl == "gn" + dispSyl.dropFirst(3) { return true }
                            if dispSyl.hasPrefix("nyi"), inSyl == "ny" + dispSyl.dropFirst(3) { return true }
                            if dispSyl.hasPrefix("ny"), inSyl == "nyi" + dispSyl.dropFirst(2) { return true }
                            if scheme == .qianNairong, (dispSyl == "nyuoe" && inSyl == "nyoe") || (dispSyl == "nhyuoe" && inSyl == "nhyoe") { return true }
                        } else if scheme == .yahwe, dispSyl.hasPrefix("ny"), !dispSyl.hasPrefix("nyi"), inSyl == "nyi" + dispSyl.dropFirst(2) {
                            return true
                        }
                        if _options.usesPalatalNasalShorthand {
                            if (dispSyl.hasPrefix("gni") || dispSyl.hasPrefix("nyi")), inSyl == "ni" + dispSyl.dropFirst(3) { return true }
                            if scheme == .yahwe, dispSyl.hasPrefix("ny"), !dispSyl.hasPrefix("nyi"), inSyl == "ni" + dispSyl.dropFirst(2) { return true }
                        }
                        if scheme != .qianNairong {
                            let canonDisp = Wugniu.fromYahwe(Wugniu.indexSyllable(dispSyl))
                            let devForms = Wugniu.sonorantDevoicedForms(
                                for: [dispSyl],
                                canonicalDbSyl: canonDisp,
                                scheme: scheme,
                                includeNonStandalone: !_options.toneKeyEnabled
                            )
                            if devForms.contains(inSyl) { return true }
                        }
                        return false
                    }
            }
            if isExact {
                e.score += 10
                exactTexts.insert(e.text)
                if let cur = maxExactScore {
                    if e.score > cur { maxExactScore = e.score }
                } else {
                    maxExactScore = e.score
                }
            }
        }

        // 口音／尖團／拼音方案模糊桶查詢（全庫單音節最大桶僅 321 條、多音節最大桶僅 31 條，一次覆蓋精確與合流讀音並經 scoreForDisplayMatch 為精確拼寫 +10）
        var coarseKeys: [String] = [""]
        for fs in fuzzySets {
            var next: [String] = []
            for pfx in coarseKeys {
                for f in fs {
                    next.append(pfx + f)
                }
            }
            coarseKeys = Array(next.prefix(24))
        }

        let queryLimit = inputSyllables.count == 1 ? max(fetchCap * 4, 512) : max(fetchCap * 4, 64)
        for ck in coarseKeys {
            try db.query(
                "SELECT text, COALESCE(simp, text), reading, score, gloss, fw_tag, source, domain, yinping FROM entry WHERE fuzzy_key = ? ORDER BY score DESC LIMIT ?",
                [.text(ck), .int(queryLimit)]
            ) { row in
                guard var e = filterAndScoreDomain(Entry(row)) else { return }
                guard matchesToneRequirements(toneReqs, yinpingMask: e.yinping) else { return }
                guard matchesActiveAccent(inputSyllables: inputSyllables, entryReading: e.reading, entryText: e.text) else { return }
                scoreForDisplayMatch(&e)
                if byText[e.text].map({ e.score > $0.score }) ?? true {
                    byText[e.text] = e
                }
            }
        }

        if inputSyllables.count == 1, let exactCap = maxExactScore {
            // 單音節模糊合流字（如打 veq 經由 -ah/-eh 弗分帶出的 伐 vaq）不得壓過精確本音首字（弗 veq），同時不影響中段常用合流字（如 齊、維）排序
            let fuzzyCap = exactCap - 100
            for (k, var e) in byText where !exactTexts.contains(k) && e.score > fuzzyCap {
                e.score = fuzzyCap
                byText[k] = e
            }
        }

        var result = byText.values.sorted { $0.score > $1.score }
        result = applyFunctionWordPreference(result)
        let coinedHits = matchingCoinedEntriesLocked(syllables: inputSyllables, toneReqs: toneReqs)
        if !coinedHits.isEmpty {
            var seenTexts = Set(coinedHits.map(\.text))
            result = coinedHits + result.filter { seenTexts.insert($0.text).inserted }
        }
        if limit <= standardCap {
            let stored = result.count > standardCap ? Array(result.prefix(standardCap)) : result
            wordCache.set(stored, forKey: baseCacheKey, cost: stored.count)
            return stored.count > limit ? Array(stored.prefix(limit)) : stored
        } else {
            let stored = result.count > limit ? Array(result.prefix(limit)) : result
            wordCache.set(stored, forKey: customCacheKey, cost: stored.count)
            return stored
        }
    }

    private func matchesActiveAccent(inputSyllables: [String], entryReading: String, entryText: String = "") -> Bool {
        let entrySyllables = entryReading.split(separator: " ").map(String.init)
        guard entrySyllables.count == inputSyllables.count else { return false }
        let entryChars = Array(entryText)
        let hasAlignedChars = entryChars.count == entrySyllables.count
        for (idx, (inputSyl, entrySyl)) in zip(inputSyllables, entrySyllables).enumerated() {
            if isDisallowedInputSyllable(inputSyl) {
                return false
            }
            let allowed = acceptableInputsCache[entrySyl] ?? uncachedAcceptableInputs(for: entrySyl)
            if !allowed.contains(inputSyl) { return false }
            let ch: Character? = hasAlignedChars ? entryChars[idx] : nil
            if !passesSuzhouOeEGate(inputSyl: inputSyl, entrySyl: entrySyl, entryChar: ch) {
                return false
            }
            if !passesDevoicedCheckedGate(inputSyl: inputSyl, entryChar: ch) {
                return false
            }
        }
        return true
    }

    /// 將標記為 `{laon_loc}` 的方位詞條中讀作 `laon` 的「浪／丄／埌／上」依用戶 `{laon}（上面）` 正字法偏好替換。
    private func rewriteLocativeLaon(in text: String, reading: String, prefLaon: String) -> String {
        guard let prefChar = prefLaon.first else { return text }
        var chars = Array(text)
        let syls = reading.split(separator: " ")
        guard chars.count == syls.count else { return text }
        var changed = false
        for i in 0..<chars.count {
            if syls[i] == "laon", chars[i] == "浪" || chars[i] == "丄" || chars[i] == "埌" || chars[i] == "上" {
                if i > 0, chars[i - 1] == "勒" || chars[i - 1] == "拉" || chars[i - 1] == "來" || chars[i - 1] == "辣" || chars[i - 1] == "垃" || chars[i - 1] == "扗" {
                    continue
                }
                if chars[i] != prefChar {
                    chars[i] = prefChar
                    changed = true
                }
            }
        }
        return changed ? String(chars) : text
    }

    private static let dativePeqWords: Set<String> = [
        "買撥", "送撥", "先撥", "併撥", "再撥儂", "傳撥儂", "傳撥我",
        "弗撥", "撥了", "撥人家", "也撥", "是撥", "就撥", "沒撥", "撥拉篤",
    ]

    /// 將標記為 `{fw_phrase}` 的多字口語虛詞短語（基準表記為 弗／箇／埃／何裏／𡍲／丄／伐／咾／儂／在／个／撥／扗許／扗居／扗丄／垃拉）
    /// 按用戶當前正字法預設（如「通用吳語」「上海話大詞典」「傳教士」）動態改寫。
    private func rewriteFunctionWordPhrase(in text: String, reading: String, opts: EngineOptions) -> String {
        let prefs = opts.effectivePreferredVariants
        let prefVeq = prefs["{veq}"] ?? defaultWritingByTag["{veq}"] ?? "弗"
        let prefGeq = prefs["{geq}"] ?? defaultWritingByTag["{geq}"] ?? "箇"
        let prefE = prefs["{e}"] ?? defaultWritingByTag["{e}"] ?? "埃"
        let prefGhaLi = prefs["{gha li}"] ?? defaultWritingByTag["{gha li}"] ?? "何裏"
        let prefTaq = prefs["{taeq}"] ?? defaultWritingByTag["{taeq}"] ?? "𡍲"
        let prefLaon = prefs["{laon}（上面）"] ?? prefs["{laon}"] ?? defaultWritingByTag["{laon}（上面）"] ?? defaultWritingByTag["{laon}"] ?? "丄"
        let prefVaq = prefs["{va}"] ?? defaultWritingByTag["{va}"] ?? "伐"
        let prefLau = prefs["{lau}"] ?? defaultWritingByTag["{lau}"] ?? "咾"
        let prefMeq = prefs["{meq}"] ?? defaultWritingByTag["{meq}"] ?? "末"
        let prefNon = prefs["{non}"] ?? defaultWritingByTag["{non}"] ?? "儂"
        let prefYi = prefs["{yi}"] ?? defaultWritingByTag["{yi}"] ?? "伊"
        let prefPeq = prefs["{peq}"] ?? defaultWritingByTag["{peq}"] ?? "撥"
        let prefClf = prefs["{gheq}（量詞）"] ?? defaultWritingByTag["{gheq}（量詞）"] ?? "個"
        let prefPoss = prefs["{gheq}（所屬）"] ?? prefs["{gheq}"] ?? defaultWritingByTag["{gheq}（所屬）"] ?? "个"
        let prefLeqSingle = prefs["{leq/laq}"] ?? defaultWritingByTag["{leq/laq}"] ?? "在"
        let prefLeqHe = prefs["{leq he}"] ?? defaultWritingByTag["{leq he}"] ?? "扗許"
        let prefLeqKe = prefs["{leq ke}"] ?? defaultWritingByTag["{leq ke}"] ?? "扗居"
        let prefLeqLaon = prefs["{leq laon}"] ?? defaultWritingByTag["{leq laon}"] ?? "扗丄"
        let prefLeqLaq = prefs["{leq laq}"] ?? defaultWritingByTag["{leq laq}"] ?? "垃拉"
        let allowsDativePeq = Self.dativePeqWords.contains(text)
        let allowsLeadingYi = text.hasPrefix("伊𡍲") || text.hasPrefix("伊歇") || text.hasPrefix("伊頭") || text.hasPrefix("伊隻")

        if prefVeq == "弗", prefGeq == "箇", prefE == "埃", prefGhaLi == "何裏", prefTaq == "𡍲", prefLaon == "丄",
           prefVaq == "伐", prefLau == "咾", prefMeq == "末", prefNon == "儂",
           (prefYi == "伊" || !allowsLeadingYi),
           (prefPeq == "撥" || !allowsDativePeq),
           prefClf == "個", prefPoss == "个", prefLeqSingle == "在",
           prefLeqHe == "扗許", prefLeqKe == "扗居", prefLeqLaon == "扗丄",
           (prefLeqLaq == "垃拉" || !text.contains("垃拉")) {
            return text
        }

        let chars = Array(text)
        let syls = reading.split(separator: " ")
        guard chars.count == syls.count else { return text }
        var out = ""
        out.reserveCapacity(text.count)
        var changed = false
        var i = 0
        while i < chars.count {
            if i + 1 < chars.count {
                if chars[i] == "何", chars[i + 1] == "裏", (syls[i] == "gha" || syls[i] == "a"), syls[i + 1] == "li" {
                    if prefGhaLi != "何裏" { changed = true }
                    out += prefGhaLi
                    i += 2
                    continue
                }
                if chars[i] == "扗", chars[i + 1] == "許" {
                    if prefLeqHe != "扗許" { changed = true }
                    out += prefLeqHe
                    i += 2
                    continue
                }
                if chars[i] == "扗", chars[i + 1] == "居" {
                    if prefLeqKe != "扗居" { changed = true }
                    out += prefLeqKe
                    i += 2
                    continue
                }
                if chars[i] == "扗", chars[i + 1] == "丄" {
                    if prefLeqLaon != "扗丄" { changed = true }
                    out += prefLeqLaon
                    i += 2
                    continue
                }
                if chars[i] == "垃", chars[i + 1] == "拉", syls[i] == "laq" || syls[i] == "leq" || syls[i] == "laeq" {
                    if prefLeqLaq != "垃拉" { changed = true }
                    out += prefLeqLaq
                    i += 2
                    continue
                }
                if (chars[i] == "箇" || chars[i] == "埃"), chars[i + 1] == "個", syls[i + 1] == "gheq" {
                    let head = chars[i] == "箇" ? prefGeq : prefE
                    let combined = head + prefClf
                    if combined != String(chars[i...(i + 1)]) { changed = true }
                    out += combined
                    i += 2
                    continue
                }
            }
            let ch = chars[i]
            let syl = syls[i]
            let rep: String
            if ch == "弗", syl == "veq" {
                rep = prefVeq
            } else if ch == "箇", syl == "geq" {
                rep = prefGeq
            } else if ch == "埃", syl == "e" || syl == "ae" {
                rep = prefE
            } else if ch == "𡍲", syl == "taeq" || syl == "taq" {
                rep = prefTaq
            } else if ch == "丄", syl == "laon" {
                rep = prefLaon
            } else if ch == "伐", syl == "va" || syl == "vaq" {
                rep = prefVaq
            } else if ch == "咾", syl == "lau" {
                rep = prefLau
            } else if ch == "末", syl == "meq" {
                rep = prefMeq
            } else if ch == "儂", syl == "non" {
                rep = prefNon
            } else if i == 0, allowsLeadingYi, ch == "伊", syl == "yi" {
                rep = prefYi
            } else if allowsDativePeq, ch == "撥", syl == "peq" {
                rep = prefPeq
            } else if ch == "在", syl == "leq" || syl == "laq" || syl == "laeq" || syl == "la" || syl == "le" {
                rep = prefLeqSingle
            } else if ch == "个", syl == "gheq" {
                rep = prefPoss
            } else {
                rep = String(ch)
            }
            if rep != String(ch) { changed = true }
            out += rep
            i += 1
        }
        return changed ? out : text
    }

    /// 將詞典檢索或讀音反查中輸入的非基準虛詞異寫（如「勿曉得」「邊浪向」「搿辰光」「阿里搭」「嚡裏」「傳畀儂」）映射回詞庫基準表記以供檢索。
    private static func canonicalizeOrthographySearchQuery(_ query: String) -> String {
        guard query.count >= 2 else { return query }
        var s = query
            .replacingOccurrences(of: "辣海", with: "扗許")
            .replacingOccurrences(of: "勒海", with: "扗許")
            .replacingOccurrences(of: "垃壗", with: "扗許")
            .replacingOccurrences(of: "辣蓋", with: "扗居")
            .replacingOccurrences(of: "勒該", with: "扗居")
            .replacingOccurrences(of: "垃垓", with: "扗居")
            .replacingOccurrences(of: "辣浪", with: "扗丄")
            .replacingOccurrences(of: "勒浪", with: "扗丄")
            .replacingOccurrences(of: "垃埌", with: "扗丄")
        if s.hasPrefix("嚡裏") || s.hasPrefix("鞋裏") || s.hasPrefix("阿裏") {
            s = "何裏" + s.dropFirst(2)
        } else if s.hasPrefix("阿里"), !s.hasPrefix("阿里山"), !s.hasPrefix("阿里巴巴"), !s.hasPrefix("阿里地"), !s.hasPrefix("阿里郎"), !s.hasPrefix("阿里斯"), !s.hasPrefix("阿里漢") {
            s = "何裏" + s.dropFirst(2)
        }
        if s.hasPrefix("哀個") || s.hasPrefix("哀歇") || s.hasPrefix("哀能") || s.hasPrefix("哀點") || s.hasPrefix("哀眼") || s.hasPrefix("哀搭") || s.hasPrefix("哀𡍲") || s.hasPrefix("哀面") || s == "哀樣" {
            s = "埃" + s.dropFirst()
        }
        s = s
            .replacingOccurrences(of: "勿", with: "弗")
            .replacingOccurrences(of: "搿", with: "箇")
            .replacingOccurrences(of: "嗰", with: "箇")
            .replacingOccurrences(of: "𠲎", with: "伐")
            .replacingOccurrences(of: "𡢿", with: "儂")
            .replacingOccurrences(of: "墶", with: "𡍲")
            .replacingOccurrences(of: "埌", with: "丄")
            .replacingOccurrences(of: "畀", with: "撥")
        if s.hasSuffix("浪向") {
            s = String(s.dropLast(2)) + "丄向"
        } else if s.hasSuffix("浪") {
            s = String(s.dropLast()) + "丄"
        }
        if s.hasPrefix("阿里搭") || s.hasPrefix("何裏搭") || s.hasPrefix("嚡裏搭") || s.hasPrefix("落裏搭") || s.hasPrefix("陸裏搭") || s.hasPrefix("別搭") || s.hasPrefix("各搭") || s.hasPrefix("箇搭") || s.hasPrefix("迭搭") || s.hasPrefix("埃搭") || s.hasSuffix("面搭") {
            s = s.replacingOccurrences(of: "搭", with: "𡍲")
        }
        return s
    }

    /// 同一虛詞（同 tag）的寫法中，首選寫法提升至該虛詞組的原本最高分（不額外虛增，避免破壞整句 Viterbi
    /// `score < segmentPenalty` 的對數機率尺度而壓過多字實詞），其餘異寫壓後；複合虛詞（如 `{geq gheq}`、
    /// `{geq taeq}`、`{laon shian}`、`{e taeq}`、`{yi la}`）與 `{laon_loc}` 方位詞自動根據單一詞素偏好連動。
    func applyFunctionWordPreference(_ entries: [Entry]) -> [Entry] {
        guard entries.contains(where: { $0.fwTag != nil }) else { return entries }
        let prefs = _options.effectivePreferredVariants
        let prefGeq = prefs["{geq}"] ?? defaultWritingByTag["{geq}"] ?? "箇"
        let prefE = prefs["{e}"] ?? defaultWritingByTag["{e}"] ?? "埃"
        let prefGhaLi = prefs["{gha li}"] ?? defaultWritingByTag["{gha li}"] ?? "何裏"
        let prefTaq = prefs["{taeq}"] ?? defaultWritingByTag["{taeq}"] ?? "𡍲"
        let prefLaon = prefs["{laon}（上面）"] ?? prefs["{laon}"] ?? defaultWritingByTag["{laon}（上面）"] ?? defaultWritingByTag["{laon}"] ?? "丄"
        let prefClf = prefs["{gheq}（量詞）"] ?? defaultWritingByTag["{gheq}（量詞）"] ?? "個"
        let prefPoss = prefs["{gheq}（所屬）"] ?? prefs["{gheq}"] ?? defaultWritingByTag["{gheq}（所屬）"] ?? "个"
        let prefYi = prefs["{yi}"] ?? defaultWritingByTag["{yi}"] ?? "伊"
        let prefPeq = prefs["{peq}"] ?? defaultWritingByTag["{peq}"] ?? "撥"

        // 記錄每個虛詞組／實詞異寫組在當前候選集中的原本最高分，作為該組首選寫法的錨點上限。
        var maxScoreByTag: [String: Int] = [:]
        for e in entries {
            guard let tag = e.fwTag, tag != "{laon_loc}", tag != "{fw_phrase}" else { continue }
            if let cur = maxScoreByTag[tag] {
                if e.score > cur { maxScoreByTag[tag] = e.score }
            } else {
                maxScoreByTag[tag] = e.score
            }
        }
        var lexicalBoostsByTag: [String: [String: Int]] = [:]

        var out: [Entry] = []
        var seenText = Set<String>()
        for rawEntry in entries {
            guard let tag = rawEntry.fwTag else {
                if seenText.insert(rawEntry.text).inserted { out.append(rawEntry) }
                continue
            }
            var e = rawEntry
            if Self.isLexicalVariantTag(tag) {
                let groupMax = maxScoreByTag[tag] ?? e.score
                let boosts: [String: Int]
                if let cached = lexicalBoostsByTag[tag] {
                    boosts = cached
                } else {
                    let loaded = memory.selectionPreferenceBoosts(for: "lx:\(tag)")
                    lexicalBoostsByTag[tag] = loaded
                    boosts = loaded
                }
                if let boost = boosts["text:\(e.text)"], boost > 0 {
                    e.score = groupMax + min(boost, 1_800)
                }
                if seenText.insert(e.text).inserted { out.append(e) }
                continue
            }
            if tag == "{laon_loc}" {
                let rewritten = rewriteLocativeLaon(in: e.text, reading: e.reading, prefLaon: prefLaon)
                if rewritten != e.text {
                    var preferredEntry = e
                    preferredEntry.text = rewritten
                    preferredEntry.simp = converter.toSimplified(rewritten)
                    preferredEntry.score += 500
                    if seenText.insert(preferredEntry.text).inserted {
                        out.append(preferredEntry)
                    }
                    e.score -= 500
                }
                if seenText.insert(e.text).inserted {
                    out.append(e)
                }
                continue
            }
            if tag == "{fw_phrase}" {
                let rewritten = rewriteFunctionWordPhrase(in: e.text, reading: e.reading, opts: _options)
                if rewritten != e.text {
                    var preferredEntry = e
                    preferredEntry.text = rewritten
                    preferredEntry.simp = converter.toSimplified(rewritten)
                    preferredEntry.score += 500
                    if seenText.insert(preferredEntry.text).inserted {
                        out.append(preferredEntry)
                    }
                    e.score -= 500
                }
                if seenText.insert(e.text).inserted {
                    out.append(e)
                }
                continue
            }
            let groupMax = maxScoreByTag[tag] ?? e.score
            // 1. 直接指定該 tag（含向後兼容舊複合鍵如 "{geq gheq}"）
            if let explicit = prefs[tag] {
                e.score = (e.text == explicit) ? groupMax : (e.score - 2400)
                if seenText.insert(e.text).inserted { out.append(e) }
                continue
            }
            if tag == "{laon}" {
                e.score = (e.text == prefLaon) ? groupMax : (e.score - 2400)
                if seenText.insert(e.text).inserted { out.append(e) }
                continue
            }
            if tag == "{laon shian}" {
                e.score = e.text.hasPrefix(prefLaon) ? groupMax : (e.score - 2400)
                if seenText.insert(e.text).inserted { out.append(e) }
                continue
            }
            // 2. {gheq} 單音節：同時提升「所屬（个）」與「量詞（個）」首選字形
            if tag == "{gheq}" {
                if e.text == prefPoss {
                    e.score = groupMax
                } else if e.text == prefClf {
                    e.score = groupMax - 200
                } else {
                    e.score -= 2400
                }
                if seenText.insert(e.text).inserted { out.append(e) }
                continue
            }
            // 3. 複合虛詞自動由原子詞素偏好（{geq} / {e} / {taeq} / {gheq}（量詞） / {yi} / {peq}）合成排序
            var matchedCompound = false
            var penalty = 0
            if tag.hasPrefix("{geq ") {
                matchedCompound = true
                if !e.text.hasPrefix(prefGeq) { penalty += 1200 }
            } else if tag.hasPrefix("{e ") {
                matchedCompound = true
                if !e.text.hasPrefix(prefE) { penalty += 1200 }
            } else if tag.hasPrefix("{gha li ") {
                matchedCompound = true
                if !e.text.hasPrefix(prefGhaLi) { penalty += 1200 }
            } else if tag == "{yi la}" {
                matchedCompound = true
                if !e.text.hasPrefix(prefYi) { penalty += 1200 }
            } else if tag.hasPrefix("{peq ") {
                matchedCompound = true
                if !e.text.hasPrefix(prefPeq) { penalty += 1200 }
                if tag == "{peq yi}", !e.text.hasSuffix(prefYi) {
                    penalty += 800
                }
            }
            if tag.hasSuffix(" gheq}") {
                matchedCompound = true
                if !e.text.hasSuffix(prefClf) { penalty += 800 }
            } else if tag.hasSuffix(" taeq}") {
                matchedCompound = true
                if !e.text.hasSuffix(prefTaq) { penalty += 800 }
            }
            if matchedCompound {
                e.score = (penalty == 0) ? groupMax : (min(e.score, groupMax) - penalty)
                if seenText.insert(e.text).inserted { out.append(e) }
                continue
            }
            // 4. 一般原子虛詞 tag（如 {leq he}、{veq}、{geq}、{e}、{taeq}、{yi}、{peq} 等）
            if let fallback = defaultWritingByTag[tag] {
                e.score = (e.text == fallback) ? groupMax : (e.score - 2400)
            }
            if seenText.insert(e.text).inserted { out.append(e) }
        }
        return out.sorted { $0.score > $1.score }
    }

    // MARK: - Contextual Sentence Composition (Viterbi + Collocation LM)

    static let pronouns: Set<String> = [
        "儂", "𡢿", "我", "伊", "佢", "渠", "阿拉", "我拉", "伊拉", "佢拉", "渠拉", "㑚", "倷",
        "你", "他", "她", "它", "我們", "你們", "他們", "她們",
    ]
    private static let wuPronouns: Set<String> = [
        "儂", "𡢿", "我", "伊", "佢", "渠", "阿拉", "我拉", "伊拉", "佢拉", "渠拉", "㑚", "倷",
    ]
    private static let mandarinPronouns: Set<String> = [
        "你", "您", "他", "她", "它", "我們", "你們", "他們", "她們", "它們",
        "這", "那", "哪", "這個", "那個", "哪個", "誰",
    ]
    private static let progressiveMarkers: Set<String> = [
        "在", "正在", "扗", "勒", "垃", "辣", "扗許", "勒海", "垃壗", "勒壗", "在許", "來海", "辣海",
        "扗居", "勒該", "垃垓", "辣蓋", "垃拉", "勒拉", "辣辣", "扗丄", "勒浪", "拉浪", "來浪", "辣浪", "垃埌",
    ]
    private static let interrogativeWords: Set<String> = [
        "什麼", "啥", "什麼東西", "啥物事", "什麼人", "啥人", "誰",
        "什麼時候", "啥辰光", "爲什麼", "爲啥", "做什麼", "幹什麼", "做啥",
        "怎麼", "怎樣", "怎麼樣", "哪能", "哪裏", "阿里", "何裏", "幾化", "多少",
    ]
    private static let demonstratives: Set<String> = [
        "箇個", "搿個", "嗰個", "格個", "箇个", "搿个", "迭個", "迭个", "埃個", "哀個", "埃个", "哀个",
        "箇𡍲", "搿𡍲", "箇搭", "搿搭", "箇墶", "搿墶", "迭𡍲", "迭搭", "迭墶", "埃𡍲", "埃搭", "埃墶",
        "箇", "搿", "嗰", "格", "迭", "埃", "哀", "啥", "啥人", "哪能", "幾",
        "這個", "那個", "哪個", "這裏", "那裏", "哪裏",
    ]
    private static let classifiers: Set<String> = [
        "個", "个", "嗰", "隻", "本", "雙", "家", "人", "樣", "點", "趟", "回", "塊", "件",
        "記", "頓", "場", "陣", "聲", "口", "眼", "碗", "杯", "客", "盤", "瓶", "張", "條",
        "頂", "部", "輛", "座", "間", "位", "種", "批", "套", "頁", "句", "封", "支", "顆",
    ]
    static let commonPredicates: Set<String> = [
        "扗許", "勒海", "垃壗", "垃拉", "歡喜", "喜歡", "曉得", "知道", "認得", "認識",
        "是", "有", "好", "講", "說", "做", "幹", "去", "來", "要", "會", "能", "可以",
        "勿", "弗", "不", "覅", "不要", "嘸沒", "沒有", "喫", "吃", "喝", "看", "想", "買",
        "玩", "白相", "睏", "睏覺", "睡", "睡覺", "做什麼", "幹什麼", "做啥",
        "老", "很", "也", "都",
    ]
    static let transitivePredicates: Set<String> = [
        "歡喜", "喜歡", "愛", "曉得", "知道", "認得", "認識", "尋", "找", "看", "望",
        "幫", "相幫", "撥", "畀", "給", "問", "講", "說", "做", "幹", "吃", "喫", "喝", "買", "玩",
        "罵", "打", "謝謝", "請", "叫", "等", "陪", "想", "要", "有", "是", "爲", "怕", "恨", "信", "相信",
    ]

    private static let degreeAndNegationAdverbs: Set<String> = [
        "弗", "勿", "不", "老", "很", "蠻", "忒", "頂", "太", "挺", "也", "都",
    ]
    /// 純程度副詞（後接性質形容詞或心理動詞，不可直接修飾「更／再／又」等純副詞，亦不在句尾懸空修飾助動詞「要」）。
    private static let pureDegreeAdverbs: Set<String> = [
        "老", "蠻", "忒", "頂", "太", "挺", "邪氣", "交關", "真", "好", "實在", "非常", "特別", "過於",
    ]
    /// 滬語與通用高頻性質形容詞與狀態詞（受程度副詞「老／蠻／忒／頂／很／太」及否定詞「弗／勿／不」修飾）。
    private static let qualitativeAdjectives: Set<String> = [
        "好", "冷", "熱", "靈", "大", "小", "多", "少", "快", "慢", "早", "晏", "晚", "遲", "貴", "便宜",
        "近", "遠", "長", "短", "高", "低", "胖", "瘦", "新", "舊", "香", "鮮", "甜", "鹹",
        "辣", "苦", "酸", "難", "對", "錯", "忙", "空", "累", "餓", "飽", "亮", "暗", "重", "輕",
        "髒", "亂", "臭", "美", "帥", "醜", "壞", "差", "棒", "傻", "呆", "笨", "蠢", "懶", "煩",
        "乾淨", "清爽", "適意", "寫意", "舒服", "結棍", "靈光", "聰明", "漂亮", "可愛", "客氣",
        "開心", "快活", "高興", "光火", "生氣", "討厭", "觸氣", "懶惰", "懶樸", "無聊", "厭氣",
        "厲害", "熱鬧", "鬧猛", "害羞", "倒霉", "小氣", "過分", "離譜", "麻煩", "重要", "奇怪",
        "好看", "好喫", "好吃", "好聽", "好玩", "好笑", "老卵", "老𡳞", "有腔調", "紮臺型",
        "推板", "蹩腳", "恘", "齷齪", "邋遢", "戇", "難過", "傷心", "喫力", "要緊", "便當", "方便",
    ]
    /// 不可緊跟在純程度副詞（如「老／蠻／忒」）之後的純功能副詞（防止九鍵同碼誤組出「老更」等病句）。
    private static let pureAdverbsIncompatibleWithDegree: Set<String> = [
        "更", "再", "又", "也", "都", "儕", "才", "就", "只", "剛", "偏", "卻",
    ]
    /// 可帶結果／程度補語標記「得／脫／煞／牢」的核心動作動詞。
    private static let complementTakingVerbs: Set<String> = [
        "講", "說", "做", "燒", "汏", "洗", "寫", "看", "走", "跑", "喫", "吃", "睏", "睡",
        "記", "拿", "抓", "擺", "囥", "關", "開", "穿", "買", "賣", "學", "考", "拍", "唱",
        "打", "罵", "笑", "哭", "氣", "嚇", "餓", "凍", "熱", "累", "忘", "忘記", "曉", "懂",
    ]
    private static let complementMarkers: Set<String> = ["得", "脫", "煞", "牢", "着", "好"]
    private static let sentenceInitialConjunctives: Set<String> = [
        "如果", "假使", "其實", "因爲", "所以", "但是", "不過", "可是", "雖然", "既然", "原來", "難怪", "怪弗得", "怪勿得", "乃末",
    ]
    private static let sentenceFinalParticles: Set<String> = [
        "了", "哉", "伐", "𠲎", "否", "个", "咾", "罷", "吧", "啊", "呀", "喔", "呢", "哇", "末", "朆",
    ]
    private static let determinersAndNumerals: Set<String> = [
        "箇", "搿", "嗰", "格", "迭", "埃", "哀", "伊", "這", "那", "哪", "啥", "幾",
        "一", "兩", "二", "三", "四", "五", "六", "七", "八", "九", "十", "半", "每", "各",
    ]
    func contextBonus(
        prev: Entry?,
        curr: Entry,
        spanLength: Int,
        isStart: Bool,
        isEnd: Bool = false
    ) -> Int {
        var bonus = 0
        // 多音節成詞獎勵（優先整詞如「箇個」「搿個」「喜歡」「歡喜」「什麼」「做什麼」，減少碎裂單字拼接）
        if spanLength >= 2 {
            bonus += 5_500 * (spanLength - 1)
        }
        if isStart {
            if Self.pronouns.contains(curr.text) {
                bonus += 1_500
            } else if Self.sentenceInitialConjunctives.contains(curr.text) {
                bonus += 1_400
            }
        }
        if isEnd, spanLength == 1 {
            if Self.sentenceFinalParticles.contains(curr.text) {
                bonus += 1_550
            } else if curr.fwTag == "{leq/laq}" || (curr.text == "在" && curr.reading == "leq") {
                // 句尾單音節 leq 優先體助詞「了」，抑制處所介詞「在／扗／勒／垃／辣」懸空於句末
                bonus -= 900
            }
        } else if !isEnd, spanLength == 1, curr.fwTag == "{leq}" {
            // 非句末單音節 leq（如 leq chiq vae「在喫飯」、zyu leq zaon he「住在上海」）優先處所／進行體 {leq/laq}，防止語助詞「了」搶位
            bonus -= 1_800
        }
        if let prev {
            if Self.pronouns.contains(prev.text) {
                if Self.demonstratives.contains(curr.text) {
                    bonus += 4_200
                } else if Self.transitivePredicates.contains(curr.text) {
                    bonus += 3_200
                } else if Self.commonPredicates.contains(curr.text) || (Self.isGrammaticalFunctionTag(curr.fwTag) && curr.fwTag != "{leq}") {
                    bonus += 2_400
                }
                if Self.mandarinPronouns.contains(prev.text), curr.text == "在" || curr.text.hasPrefix("在") {
                    bonus += 5_000
                }
                if curr.fwTag == "{gheq}" {
                    let prefPoss = _options.preferredVariants["{gheq}（所屬）"]
                        ?? defaultWritingByTag["{gheq}（所屬）"] ?? "个"
                    if curr.text == prefPoss {
                        bonus += 2_000
                    }
                }
            }
            if Self.progressiveMarkers.contains(prev.text),
               !Self.progressiveMarkers.contains(curr.text),
               !Self.pureAdverbsIncompatibleWithDegree.contains(curr.text),
               Self.commonPredicates.contains(curr.text) || Self.transitivePredicates.contains(curr.text) || Self.interrogativeWords.contains(curr.text) {
                bonus += 3_600
            }
            if Self.transitivePredicates.contains(prev.text), Self.interrogativeWords.contains(curr.text) {
                bonus += 4_200
            }
            if Self.transitivePredicates.contains(prev.text), Self.pronouns.contains(curr.text) {
                bonus += 3_400
                if Self.wuPronouns.contains(curr.text) {
                    bonus += 500
                }
            }
            if !isEnd, Self.transitivePredicates.contains(prev.text), Self.classifiers.contains(curr.text) {
                // 滬語高頻光桿量詞賓語起首（如「喫 + 碗…」「買 + 雙…」「講 + 句…」）
                bonus += 5_600
            }
            // 細粒度句法槽位 1：程度／否定副詞 + 性質形容詞 vs 純副詞互斥
            if Self.pureDegreeAdverbs.contains(prev.text) {
                if Self.qualitativeAdjectives.contains(curr.text) {
                    bonus += 2_900
                } else if Self.pureAdverbsIncompatibleWithDegree.contains(curr.text) {
                    bonus -= 2_200
                } else if !isEnd, (Self.commonPredicates.contains(curr.text) || Self.transitivePredicates.contains(curr.text)) {
                    bonus += 1_800
                }
            } else if Self.degreeAndNegationAdverbs.contains(prev.text) {
                if Self.qualitativeAdjectives.contains(curr.text) {
                    bonus += 2_600
                } else if Self.commonPredicates.contains(curr.text) || Self.transitivePredicates.contains(curr.text) {
                    bonus += 2_600
                }
            }
            // 細粒度句法槽位 2：動詞 + 動補標記（如「講得老靈光」「喫脫」「記牢」）
            let prevTail = prev.text.count >= 2 ? String(prev.text.suffix(1)) : prev.text
            if Self.complementTakingVerbs.contains(prev.text) || Self.complementTakingVerbs.contains(prevTail) {
                if curr.text == "得" && !isEnd {
                    bonus += 2_750
                } else if Self.complementMarkers.contains(curr.text) && curr.text != "得" {
                    bonus += 1_850
                }
            }
            // 細粒度句法槽位 3：數詞／指示詞 + 名量詞／動量詞（如「一記」「兩碗」「箇隻」；「個」作量詞嚴禁讀文讀 ku）
            if curr.text == "個", curr.reading == "ku",
               Self.determinersAndNumerals.contains(prev.text) || Self.determinersAndNumerals.contains(prevTail) || Self.demonstratives.contains(prev.text) {
                bonus -= 8_000
            } else if Self.determinersAndNumerals.contains(prev.text) || Self.determinersAndNumerals.contains(prevTail),
                      Self.classifiers.contains(curr.text) {
                bonus += 2_650
                if curr.fwTag == "{gheq}" {
                    let prefClf = _options.preferredVariants["{gheq}（量詞）"]
                        ?? defaultWritingByTag["{gheq}（量詞）"] ?? "個"
                    if curr.text == prefClf {
                        bonus += 2_000
                    }
                }
            }
        }
        return bonus
    }

    struct SentencePath {
        var score: Int
        var parts: [Entry]
    }

    private func bestSentences(
        tokens: [Syllabifier.Token],
        toneReqs: [ToneRequirement] = []
    ) throws -> [(text: String, traditional: String, reading: String, isAllSingleChars: Bool, containsFunctionWord: Bool)] {
        let count = tokens.count
        guard count >= 2 else { return [] }
        let paths = try sentencePaths(tokens: tokens, toneReqs: toneReqs)
        let finals = paths.filter { $0.parts.count >= 2 || tokens.contains(where: { $0.kind != .syllable }) }
        guard !finals.isEmpty else { return [] }
        let script = _options.script
        return finals.map { path in
            let allSingle = path.parts.count >= 3 && path.parts.allSatisfy { $0.text.count == 1 }
            let hasFW = path.parts.contains { Self.isGrammaticalFunctionTag($0.fwTag) || functionWordClusterTexts.contains($0.text) }
            return (
                path.parts.map { script == .simplified ? $0.simp : $0.text }.joined(),
                path.parts.map(\.text).joined(),
                path.parts.map(\.reading).joined(separator: " "),
                allSingle,
                hasFW
            )
        }
    }

    /// 整句 Viterbi：返回覆蓋全部 Token 的最佳若干路徑（分數高→低，含單一整詞路徑）。
    private func sentencePaths(tokens: [Syllabifier.Token], toneReqs: [ToneRequirement] = []) throws -> [SentencePath] {
        let count = tokens.count
        guard count >= 1 else { return [] }
        let pathKey = tokens.map { "\($0.kind):\($0.text)" }.joined(separator: "'") + Self.toneCacheSuffix(toneReqs)
        if let cached = sentencePathsCache[pathKey] {
            return cached
        }
        let maxWordTokens = 6
        let beamSize = 5
        var best = Array(repeating: [SentencePath](), count: count + 1)
        best[0] = [SentencePath(score: 0, parts: [])]

        for i in 0..<count where !best[i].isEmpty {
            for k in 1...maxWordTokens where i + k <= count {
                let spanTokens = Array(tokens[i..<(i + k)])
                let spanReqs = toneReqs.count == count ? Array(toneReqs[i..<(i + k)]) : []
                let allSyllables = spanTokens.allSatisfy { $0.kind == .syllable }
                let recallLimit = allSyllables ? (k == 1 ? 20 : 5) : 3
                let topEntries = try words(forTokens: spanTokens, toneReqs: spanReqs, limit: recallLimit)
                guard !topEntries.isEmpty else { continue }
                let candidatePool = allSyllables ? topEntries : Array(topEntries.prefix(2))
                let isStart = (i == 0)
                let isEnd = (i + k == count)
                for base in best[i] {
                    var bestStep1: (score: Int, entry: Entry)?
                    var bestStep2: (score: Int, entry: Entry)?
                    for entry in candidatePool {
                        let s = base.score + entry.score - segmentPenalty
                            + contextBonus(
                                prev: base.parts.last,
                                curr: entry,
                                spanLength: k,
                                isStart: isStart,
                                isEnd: isEnd
                            )
                        if bestStep1 == nil || s > bestStep1!.score {
                            bestStep2 = bestStep1
                            bestStep1 = (s, entry)
                        } else if bestStep2 == nil || s > bestStep2!.score {
                            bestStep2 = (s, entry)
                        }
                    }
                    for chosen in [bestStep1, bestStep2].compactMap({ $0 }) {
                        best[i + k].append(SentencePath(score: chosen.score, parts: base.parts + [chosen.entry]))
                    }
                }
                if best[i + k].count > beamSize {
                    best[i + k].sort { $0.score > $1.score }
                    var dedup: [SentencePath] = []
                    var seenText = Set<String>()
                    for path in best[i + k] {
                        let joined = path.parts.map(\.text).joined()
                        if seenText.insert(joined).inserted {
                            dedup.append(path)
                            if dedup.count == beamSize { break }
                        }
                    }
                    best[i + k] = dedup
                }
            }
        }

        let sortedPaths = Array(best[count].sorted { $0.score > $1.score }.prefix(6))
        sentencePathsCache.set(sortedPaths, forKey: pathKey, cost: sortedPaths.reduce(0) { $0 + $1.parts.count })
        return sortedPaths
    }

    private struct ResolvedTokenSegmentations {
        var primary: [Syllabifier.Token]
        var equalCountAlternatives: [[Syllabifier.Token]] = []
        var antiGluedAlternatives: [[Syllabifier.Token]] = []
        var displacedBaseTokens: [Syllabifier.Token]? = nil
    }

    private static let modalExclamationSuffixes: Set<Character> = ["啊", "呀", "哇", "喔", "哦", "噢", "啦", "囉"]

    private static func sentencePathBridgesExtraBoundaries(
        _ path: SentencePath,
        tokens: [Syllabifier.Token],
        extraBoundaries: [Int]
    ) -> Bool {
        guard !extraBoundaries.isEmpty else { return true }
        var spans: [(start: Int, end: Int, entry: Entry)] = []
        var tokIdx = 0
        for part in path.parts {
            let k = max(1, part.reading.split(separator: " ").count)
            guard tokIdx + k <= tokens.count else { return false }
            let startPos = tokens[tokIdx].start
            let endPos = tokens[tokIdx + k - 1].end
            spans.append((startPos, endPos, part))
            tokIdx += k
        }
        guard tokIdx == tokens.count else { return false }
        for b in extraBoundaries {
            guard let covering = spans.first(where: { $0.start < b && b < $0.end }) else {
                return false
            }
            let e = covering.entry
            guard e.source == "user" || e.score >= 4_200 else { return false }
            if e.text.count == 2, let last = e.text.last, modalExclamationSuffixes.contains(last), e.score < 9_500 {
                return false
            }
        }
        return true
    }

    private func matchesAnyExactSegmentation(
        _ p: ParsedInput,
        entryReading: String,
        entryText: String
    ) -> Bool {
        let resolved = resolveTokenSegmentations(p)
        if matchesTokens(resolved.primary, entryReading: entryReading, entryText: entryText) {
            return true
        }
        for alt in resolved.equalCountAlternatives where matchesTokens(alt, entryReading: entryReading, entryText: entryText) {
            return true
        }
        for alt in resolved.antiGluedAlternatives where matchesTokens(alt, entryReading: entryReading, entryText: entryText) {
            return true
        }
        if let base = resolved.displacedBaseTokens, matchesTokens(base, entryReading: entryReading, entryText: entryText) {
            return true
        }
        // 支援用戶在歧義拼音上直接逐字分段選詞自組新詞（如協會 `inyi` 揀「音」＋「系」組新詞，此時詞尚未入詞庫，不在 antiGluedAlternatives 中）
        if p.letters.count <= 18 {
            let segs = activeSyllabifier.exactSyllableSegmentations(p.letters, forced: p.forced, maxExtraSyllables: 2, limit: 12)
            for alt in segs where !alt.contains(where: { isDisallowedInputSyllable($0.text) }) {
                if matchesTokens(alt, entryReading: entryReading, entryText: entryText) {
                    return true
                }
            }
        }
        return false
    }

    /// 統一解析主切分與備選合法切分：
    /// 1. 同音節數消歧（如 `nanen`：`na|nen`「哪能」vs `nan|en`、協會 `inyi`：`i|nyi`「意念」與 `in|yi`「音系」雙向召回）；
    /// 2. 跨音節黏連反拆（如 `khue`：`khue`「塊」＋`khu|e`「可愛」、`lie`：`li|e`「戀愛」、`haukhue`：`hau|khu|e`「好可愛」、`ngueni`：`ngu|e|ni`「我愛你」）。
    private func resolveTokenSegmentations(_ p: ParsedInput) -> ResolvedTokenSegmentations {
        let ctxSuffix = effectivePreviousContext.map { "|ctx:\($0)" } ?? ""
        let key = String(p.raw) + ctxSuffix
        if let cached = tokenChoiceCache[key] { return cached }

        let defaultTokens = activeSyllabifier.segment(p.letters, forced: p.forced).tokens
        guard (2...18).contains(p.letters.count), !defaultTokens.isEmpty else {
            return ResolvedTokenSegmentations(primary: defaultTokens)
        }

        var completePrefixCount = 0
        while completePrefixCount < defaultTokens.count, defaultTokens[completePrefixCount].kind == .syllable {
            completePrefixCount += 1
        }
        guard completePrefixCount >= 1 else {
            return ResolvedTokenSegmentations(primary: defaultTokens)
        }

        let completeEnd = defaultTokens[completePrefixCount - 1].end
        guard completeEnd >= 2 else {
            return ResolvedTokenSegmentations(primary: defaultTokens)
        }
        let tailTokens = Array(defaultTokens.dropFirst(completePrefixCount))
        let prefixForced = Set(p.forced.filter { $0 > 0 && $0 < completeEnd })
        let rawPrefixSegs = activeSyllabifier.exactSyllableSegmentations(
            Array(p.letters[0..<completeEnd]),
            forced: prefixForced,
            maxExtraSyllables: 2,
            limit: 12
        )
        let allCandidates: [[Syllabifier.Token]] = rawPrefixSegs.isEmpty
            ? [defaultTokens]
            : rawPrefixSegs.map { $0 + tailTokens }

        let nasalAliases: Set<String> = ["mh", "nh", "nk"]
        let defaultUsesAlias = defaultTokens.contains { nasalAliases.contains($0.text) }
        let defaultDevoicedStarts = Set(
            defaultTokens
                .filter { Wugniu.isNonStandaloneSonorantDevoiced($0.text, scheme: _options.scheme) }
                .map(\.start)
        )
        let defaultBoundaries = Set(defaultTokens.map(\.end))
        let whole = p.letterString(0..<p.letters.count)

        func isAllowedAlt(_ alt: [Syllabifier.Token]) -> Bool {
            if !defaultUsesAlias, alt.contains(where: { nasalAliases.contains($0.text) }) {
                return false
            }
            if alt.contains(where: { isDisallowedInputSyllable($0.text) }) {
                return false
            }
            if alt.count > defaultTokens.count {
                if alt.contains(where: {
                    Wugniu.isNonStandaloneSonorantDevoiced($0.text, scheme: _options.scheme)
                        && !defaultDevoicedStarts.contains($0.start)
                }) {
                    return false
                }
                if defaultTokens.count == 1, alt.count == 2 {
                    let s0 = alt[0].text, s1 = alt[1].text
                    if s0 == "m" || s0 == "n" || s1 == "m" || s1 == "n" {
                        return false
                    }
                }
            }
            return true
        }

        func scoreSegmentation(_ seq: [Syllabifier.Token]) -> (bestScore: Int, exactTopScore: Int) {
            let reqs = toneRequirements(for: seq, tone1Ends: p.tone1Ends)
            let coined = tailTokens.isEmpty ? matchingCoinedEntriesLocked(tokens: seq, toneReqs: reqs) : []
            let exact = ((try? words(forTokens: seq, toneReqs: reqs, limit: 8, fullInputKey: whole, allowSelectionBoost: true)) ?? [])
            let exactTop = max(coined.first?.score ?? 0, exact.first?.score ?? 0)
            let k = seq.count
            let wholeWordScore = exactTop > 0 ? (exactTop - segmentPenalty + (k >= 2 ? 5_500 * (k - 1) : 0)) : (Int.min / 4)
            let pathScore = (k >= 2 ? (try? sentencePaths(tokens: seq, toneReqs: reqs))?.first?.score : nil) ?? wholeWordScore
            return (max(wholeWordScore, pathScore), exactTop)
        }

        let sameCountAlts = allCandidates.filter { $0.count == defaultTokens.count && isAllowedAlt($0) }
        var bestSameSeq: [Syllabifier.Token]?
        var bestSameScore = Int.min / 4
        var bestSameExactTop = 0
        var bestSameTopText: String?

        func scoreSegmentationWithTop(_ seq: [Syllabifier.Token]) -> (bestScore: Int, exactTopScore: Int, topText: String?) {
            let reqs = toneRequirements(for: seq, tone1Ends: p.tone1Ends)
            let coined = tailTokens.isEmpty ? matchingCoinedEntriesLocked(tokens: seq, toneReqs: reqs) : []
            let exact = ((try? words(forTokens: seq, toneReqs: reqs, limit: 8, fullInputKey: whole, allowSelectionBoost: true)) ?? [])
            let exactTop = max(coined.first?.score ?? 0, exact.first?.score ?? 0)
            let topText = (coined.first?.score ?? 0) >= (exact.first?.score ?? 0) && !coined.isEmpty
                ? coined.first?.text
                : exact.first?.text
            let k = seq.count
            let wholeWordScore = exactTop > 0 ? (exactTop - segmentPenalty + (k >= 2 ? 5_500 * (k - 1) : 0)) : (Int.min / 4)
            let pathScore = (k >= 2 ? (try? sentencePaths(tokens: seq, toneReqs: reqs))?.first?.score : nil) ?? wholeWordScore
            return (max(wholeWordScore, pathScore), exactTop, topText)
        }

        for alt in sameCountAlts {
            let eval = scoreSegmentationWithTop(alt)
            if bestSameSeq == nil
                || eval.bestScore > bestSameScore
                || (eval.bestScore == bestSameScore && alt.map(\.end) == defaultTokens.map(\.end)) {
                bestSameSeq = alt
                bestSameScore = eval.bestScore
                bestSameExactTop = eval.exactTopScore
                bestSameTopText = eval.topText
            }
        }

        struct ScoredAntiGlued {
            var tokens: [Syllabifier.Token]
            var normScore: Int
            var exactTopScore: Int
            var topText: String?
        }
        var validAntiGlued: [ScoredAntiGlued] = []
        for alt in allCandidates where alt.count > defaultTokens.count && isAllowedAlt(alt) {
            let extraSyls = alt.count - defaultTokens.count
            let extraBounds = alt.map(\.end).filter { !defaultBoundaries.contains($0) }
            guard !extraBounds.isEmpty else { continue }
            let altReqs = toneRequirements(for: alt, tone1Ends: p.tone1Ends)

            let coined = tailTokens.isEmpty ? matchingCoinedEntriesLocked(tokens: alt, toneReqs: altReqs) : []
            let exact = tailTokens.isEmpty
                ? (((try? words(forTokens: alt, toneReqs: altReqs, limit: 8, fullInputKey: whole, allowSelectionBoost: true)) ?? [])
                    .filter { e in
                        e.text.count == alt.count
                            && e.score >= 4_200
                            && !(defaultTokens.count == 1 && e.text.last.map { Self.modalExclamationSuffixes.contains($0) } == true)
                    })
                : []
            let exactTop = max(coined.first?.score ?? 0, exact.first?.score ?? 0)
            let topText = (coined.first?.score ?? 0) >= (exact.first?.score ?? 0) && !coined.isEmpty
                ? coined.first?.text
                : exact.first?.text
            var bridgedBestRaw: Int?
            if exactTop > 0 {
                bridgedBestRaw = exactTop - segmentPenalty + 5_500 * max(0, alt.count - 1)
            }
            if alt.count >= 3 {
                let paths = (try? sentencePaths(tokens: alt, toneReqs: altReqs)) ?? []
                if let bridgedPath = paths.first(where: { Self.sentencePathBridgesExtraBoundaries($0, tokens: alt, extraBoundaries: extraBounds) }) {
                    bridgedBestRaw = max(bridgedBestRaw ?? (Int.min / 4), bridgedPath.score)
                }
            }
            if let raw = bridgedBestRaw {
                validAntiGlued.append(ScoredAntiGlued(
                    tokens: alt,
                    normScore: raw - 5_500 * extraSyls,
                    exactTopScore: exactTop,
                    topText: topText
                ))
            }
        }
        validAntiGlued.sort { $0.normScore > $1.normScore }

        let selBoosts = tailTokens.isEmpty ? memory.selectionPreferenceBoosts(for: whole) : [:]
        var chosen: [Syllabifier.Token]
        var displacedBase: [Syllabifier.Token]?
        if let bestSame = bestSameSeq {
            chosen = bestSame
            if let topAnti = validAntiGlued.first {
                let sameSelBoost = bestSameTopText.flatMap { selBoosts["text:\($0)"] } ?? 0
                let antiSelBoost = topAnti.topText.flatMap { selBoosts["text:\($0)"] } ?? 0
                let shouldPromoteAnti: Bool
                if defaultTokens.count == 1 {
                    shouldPromoteAnti = (antiSelBoost > sameSelBoost && topAnti.exactTopScore + antiSelBoost >= bestSameExactTop)
                        || (bestSameExactTop < 7_500 && topAnti.exactTopScore > bestSameExactTop)
                        || topAnti.exactTopScore > bestSameExactTop + 800
                } else {
                    shouldPromoteAnti = (antiSelBoost > sameSelBoost && antiSelBoost > 0)
                        || (bestSameExactTop == 0 && topAnti.normScore > bestSameScore)
                }
                if shouldPromoteAnti {
                    displacedBase = bestSame
                    chosen = topAnti.tokens
                }
            }
        } else if let topAnti = validAntiGlued.first {
            // 原少音節切分被當前音系設定禁用（如新派 `lie` 禁用 `-ie`），直接升任合法反黏連切分 `li|e`（「戀愛」）
            chosen = topAnti.tokens
        } else {
            chosen = defaultTokens
        }

        let finalEqualAlts = sameCountAlts.filter { $0 != chosen && $0 != displacedBase }
        let finalAntiAlts = validAntiGlued.map(\.tokens).filter { $0 != chosen }
        let resolved = ResolvedTokenSegmentations(
            primary: chosen,
            equalCountAlternatives: finalEqualAlts,
            antiGluedAlternatives: finalAntiAlts,
            displacedBaseTokens: displacedBase
        )
        if tokenChoiceCache.count > 2048 { tokenChoiceCache.removeAll() }
        tokenChoiceCache[key] = resolved
        return resolved
    }

    private func disambiguatedTokens(_ p: ParsedInput) -> [Syllabifier.Token] {
        resolveTokenSegmentations(p).primary
    }

    // MARK: - Mandarin Multi-Word Sentence Composition, Reverse Lookup & Idiomatic Coining

    struct MandarinPart {
        var text: String
        var simp: String
        var pinyin: String
        var score: Int
        var isUserMemory: Bool = false
    }

    struct MandarinPath {
        var score: Int
        var parts: [MandarinPart]
    }

    // MARK: - R4 High-Confidence English Recognition & Conflict-Safe Gate

    private static let canonicalSpecialEnglishKeys: Set<String> = [
        "ok", "ios", "ipad", "iphone", "macos", "watchos", "visionos",
        "ai", "api", "wifi", "usb", "pdf", "url", "http", "https", "gps",
        "tv", "pc", "mac", "github", "xcode", "wechat", "google", "navi",
        "app", "email", "swift", "python",
    ]

    struct EnglishHit {
        let display: String
        let rank: Int
        let isCanonicalSpecial: Bool
    }

    func lookupEnglishWordLocked(_ rawKey: String) -> EnglishHit? {
        guard hasEnglishTable, (2...24).contains(rawKey.count),
              rawKey.allSatisfy({ $0 >= "a" && $0 <= "z" }) else {
            return nil
        }
        var found: EnglishHit?
        try? db.query(
            "SELECT COALESCE(text, key), rank FROM english WHERE key = ? LIMIT 1",
            [.text(rawKey)]
        ) { row in
            let disp = row.string(0)
            let rank = row.int(1)
            let special = disp != rawKey || Self.canonicalSpecialEnglishKeys.contains(rawKey)
            found = EnglishHit(display: disp, rank: rank, isCanonicalSpecial: special)
        }
        return found
    }

    func lookupEnglishT9WordsLocked(_ digits: String, limit: Int = 3) -> [EnglishHit] {
        guard hasEnglishTable, (4...18).contains(digits.count),
              digits.allSatisfy({ $0 >= "2" && $0 <= "9" }) else {
            return []
        }
        var out: [EnglishHit] = []
        try? db.query(
            "SELECT COALESCE(text, key), key, rank FROM english WHERE t9_key = ? ORDER BY rank ASC LIMIT ?",
            [.text(digits), .int(limit)]
        ) { row in
            let disp = row.string(0)
            let key = row.string(1)
            let rank = row.int(2)
            let special = disp != key || Self.canonicalSpecialEnglishKeys.contains(key)
            out.append(EnglishHit(display: disp, rank: rank, isCanonicalSpecial: special))
        }
        return out
    }

    private func maxChineseAcronymScoreLocked(_ whole: String) -> Int {
        guard (2...6).contains(whole.count) else { return 0 }
        var maxScore = 0
        if !_options.isMandarinMode {
            try? db.query(
                "SELECT score, source, domain FROM entry WHERE initials = ? AND syllable_count = ? ORDER BY score DESC LIMIT 4",
                [.text(whole), .int(whole.count)]
            ) { row in
                let probe = Entry(text: "", simp: "", reading: "", score: row.int(0), gloss: nil, fwTag: nil, source: row.string(1), domain: row.optionalString(2))
                if let filtered = filterAndScoreDomain(probe) {
                    maxScore = max(maxScore, filtered.score)
                }
            }
        } else {
            let domainClause = mandarinDomainSQLClause()
            try? db.query(
                "SELECT score, pinyin, domain FROM mandarin WHERE initials = ? \(domainClause) ORDER BY score DESC LIMIT 4",
                [.text(whole)]
            ) { row in
                let py = row.string(1)
                guard py.split(separator: " ").count == whole.count else { return }
                if let sc = filterAndScoreMandarinDomain(score: row.int(0), domain: row.optionalString(2)) {
                    maxScore = max(maxScore, sc)
                }
            }
        }
        return maxScore
    }

    private func evaluateEnglishGateLocked(
        parsed p: ParsedInput,
        wuTokens: [Syllabifier.Token],
        mandarinTokens: [Syllabifier.Token],
        coinedCount: Int,
        exactWuCount: Int,
        exactWuTopScore: Int,
        exactMandarinCount: Int,
        exactMandarinTopScore: Int,
        hasSharpTouch: Bool
    ) -> (candidate: Candidate, promotesToPrimary: Bool)? {
        guard p.tone1Ends.isEmpty, p.apostropheEnds.isEmpty, (2...24).contains(p.letters.count) else {
            return nil
        }
        let whole = p.letterString(0..<p.letters.count)
        guard let hit = lookupEnglishWordLocked(whole) else { return nil }
        let fullRaw = String(p.raw)
        let cand = Candidate(
            text: hit.display,
            traditionalText: hit.display,
            reading: hit.display,
            matchedInput: fullRaw,
            kind: .english
        )

        let n = whole.count
        let isCuratedSpecial = Self.canonicalSpecialEnglishKeys.contains(whole)
        let activeChineseTopScore = _options.isMandarinMode ? exactMandarinTopScore : exactWuTopScore
        let exactThreshold = (isCuratedSpecial && n >= 3) ? 8_000 : 6_500
        let lengthAllowed = n >= 4 || whole == "ok" || (n == 3 && (hit.rank <= 3_000 || hit.isCanonicalSpecial))
        let rankAllowed = hit.rank <= 8_000 || hit.isCanonicalSpecial
        guard lengthAllowed, rankAllowed,
              coinedCount == 0,
              exactWuTopScore < exactThreshold,
              exactMandarinTopScore < exactThreshold,
              !hasSharpTouch else {
            return n >= 3 ? (cand, false) : nil
        }

        let isSingleWuSyl = wuTokens.count == 1 && wuTokens[0].kind == .syllable
        let isSingleMdSyl = mandarinTokens.count == 1 && mandarinTokens[0].kind == .syllable
        if isSingleWuSyl || isSingleMdSyl {
            return n >= 3 ? (cand, false) : nil
        }

        let isPureWu = !wuTokens.isEmpty && wuTokens.allSatisfy { $0.kind == .syllable }
        let isPureMd = !mandarinTokens.isEmpty && mandarinTokens.allSatisfy { $0.kind == .syllable }
        let acronymScore = maxChineseAcronymScoreLocked(whole)
        guard acronymScore < 8_000 else {
            return n >= 3 ? (cand, false) : nil
        }

        if isPureWu || isPureMd {
            if (isCuratedSpecial && n >= 3 && activeChineseTopScore < 8_000)
                || (hit.isCanonicalSpecial && !isPureMd && exactWuCount == 0 && exactMandarinCount == 0) {
                return (cand, true)
            }
            return n >= 3 ? (cand, false) : nil
        }

        return (cand, true)
    }

    private func matchesMandarinTokens(_ tokens: [Syllabifier.Token], pinyin: String) -> Bool {
        let syls = pinyin.split(separator: " ")
        guard syls.count == tokens.count else { return false }
        for (tok, syl) in zip(tokens, syls) {
            switch tok.kind {
            case .syllable:
                if syl != Substring(tok.text) { return false }
            case .initial, .partial:
                if !syl.hasPrefix(tok.text) { return false }
            }
        }
        return true
    }

    private func mandarinWords(forTokens tokens: [Syllabifier.Token], limit: Int = 24) throws -> [MandarinPart] {
        guard !tokens.isEmpty else { return [] }
        let k = tokens.count
        let standardCap = k == 1 ? 256 : 32
        let cacheKey = tokens.map { "\($0.kind == .syllable ? "=" : "^")\($0.text)" }.joined(separator: " ")
        if limit <= standardCap, let cached = mandarinWordCache[cacheKey] {
            return cached.count > limit ? Array(cached.prefix(limit)) : cached
        }

        let allComplete = tokens.allSatisfy { $0.kind == .syllable }
        let hasEnabledDomains = !_options.enabledDomains.isEmpty
        let domainClause = mandarinDomainSQLClause()

        if allComplete {
            let key = tokens.map(\.text).joined()
            let exactLimit = k == 1 ? max(limit * 2, 256) : max(limit * 2, 64)
            var byText: [String: MandarinPart] = [:]
            var ordered: [MandarinPart] = []
            try db.query(
                "SELECT text, COALESCE(simp, text), pinyin, score, domain FROM mandarin WHERE replace(pinyin, ' ', '') = ? \(k == 1 ? "AND domain IS NULL" : domainClause) ORDER BY score DESC LIMIT ?",
                [.text(key), .int(exactLimit)]
            ) { row in
                let t = row.string(0)
                let py = row.string(2)
                guard py.split(separator: " ").count == k else { return }
                guard let sc = filterAndScoreMandarinDomain(score: row.int(3), domain: row.optionalString(4)) else { return }
                let part = MandarinPart(text: t, simp: row.string(1), pinyin: py, score: sc)
                if let existing = byText[t] {
                    if sc > existing.score {
                        byText[t] = part
                    }
                } else {
                    byText[t] = part
                    ordered.append(part)
                }
            }
            let res: [MandarinPart] = if hasEnabledDomains && k >= 2 {
                byText.values.sorted { $0.score > $1.score }
            } else {
                ordered
            }
            let stored = res.count > standardCap ? Array(res.prefix(standardCap)) : res
            if limit <= standardCap {
                mandarinWordCache.set(stored, forKey: cacheKey, cost: max(1, stored.count))
            }
            return res.count > limit ? Array(res.prefix(limit)) : res
        }

        if k == 1 {
            let prefix = tokens[0].text
            var ordered: [MandarinPart] = []
            var seen = Set<String>()
            let firstChar = prefix.first.map(String.init) ?? ""
            if !firstChar.isEmpty {
                // 直接走預排序索引 mandarin_initials(initials, score DESC)，零臨時 B-Tree 排序開銷
                let scanCap = prefix.count == 1 ? max(limit * 2, 256) : max(limit * 6, 512)
                try db.query(
                    "SELECT text, COALESCE(simp, text), pinyin, score FROM mandarin WHERE initials = ? AND domain IS NULL ORDER BY score DESC LIMIT ?",
                    [.text(firstChar), .int(scanCap)]
                ) { row in
                    let t = row.string(0)
                    let py = row.string(2)
                    guard !py.contains(" "), py.hasPrefix(prefix), seen.insert(t).inserted else { return }
                    ordered.append(MandarinPart(text: t, simp: row.string(1), pinyin: py, score: row.int(3)))
                }
            }
            let stored = ordered.count > standardCap ? Array(ordered.prefix(standardCap)) : ordered
            if limit <= standardCap {
                mandarinWordCache.set(stored, forKey: cacheKey, cost: max(1, stored.count))
            }
            return ordered.count > limit ? Array(ordered.prefix(limit)) : ordered
        }

        // 多音節前綴／簡拼統一走 mandarin_initials(initials, score DESC) 等值索引（每個音節首字母皆確定，避免範圍掃描臨時排序）
        if k <= 6 {
            let initKey = tokens.compactMap { $0.text.first }.map(String.init).joined()
            guard initKey.count == k else { return [] }
            let leadingCount = tokens.prefix(while: { $0.kind == .syllable }).count
            let scanCap = leadingCount == k - 1 ? max(limit * 10, 320) : max(limit * 8, 224)
            var byText: [String: MandarinPart] = [:]
            try db.query(
                "SELECT text, COALESCE(simp, text), pinyin, score, domain FROM mandarin WHERE initials = ? \(domainClause) ORDER BY score DESC LIMIT ?",
                [.text(initKey), .int(scanCap)]
            ) { row in
                let t = row.string(0)
                let py = row.string(2)
                guard matchesMandarinTokens(tokens, pinyin: py) else { return }
                guard let sc = filterAndScoreMandarinDomain(score: row.int(3), domain: row.optionalString(4)) else { return }
                if byText[t].map({ sc > $0.score }) ?? true {
                    byText[t] = MandarinPart(text: t, simp: row.string(1), pinyin: py, score: sc)
                }
            }
            let sorted = byText.values.sorted { $0.score > $1.score }
            let stored = sorted.count > standardCap ? Array(sorted.prefix(standardCap)) : sorted
            if limit <= standardCap {
                mandarinWordCache.set(stored, forKey: cacheKey, cost: max(1, stored.count))
            }
            return sorted.count > limit ? Array(sorted.prefix(limit)) : sorted
        }

        return []
    }

    private func mandarinSentencePaths(tokens: [Syllabifier.Token]) throws -> [MandarinPath] {
        let count = tokens.count
        guard count >= 2, count <= 12 else { return [] }
        let cacheKey = tokens.map { "\($0.kind == .syllable ? "=" : "^")\($0.text)" }.joined(separator: " ")
        if let cached = mandarinSentencePathsCache[cacheKey] {
            return cached
        }
        let maxSpan = min(6, count)
        let beamSize = 3
        var best = Array(repeating: [MandarinPath](), count: count + 1)
        best[0] = [MandarinPath(score: 0, parts: [])]

        for i in 0..<count where !best[i].isEmpty {
            for k in 1...maxSpan where i + k <= count {
                let spanTokens = Array(tokens[i..<(i + k)])
                let items = try mandarinWords(forTokens: spanTokens, limit: 2)
                guard !items.isEmpty else { continue }
                for base in best[i] {
                    for item in items {
                        var bonus = k >= 2 ? 5_500 * (k - 1) : 0
                        if i == 0, Self.pronouns.contains(item.text) { bonus += 1_500 }
                        if let prev = base.parts.last {
                            if Self.pronouns.contains(prev.text), Self.transitivePredicates.contains(item.text) || Self.commonPredicates.contains(item.text) {
                                bonus += 2_800
                            }
                            if Self.transitivePredicates.contains(prev.text), Self.pronouns.contains(item.text) {
                                bonus += 3_200
                            }
                        }
                        let s = base.score + item.score - segmentPenalty + bonus
                        best[i + k].append(MandarinPath(score: s, parts: base.parts + [item]))
                    }
                }
                if best[i + k].count > beamSize {
                    best[i + k].sort { $0.score > $1.score }
                    var dedup: [MandarinPath] = []
                    var seen = Set<String>()
                    for path in best[i + k] {
                        let joined = path.parts.map(\.text).joined()
                        if seen.insert(joined).inserted {
                            dedup.append(path)
                            if dedup.count == beamSize { break }
                        }
                    }
                    best[i + k] = dedup
                }
            }
        }
        let result = best[count].sorted { $0.score > $1.score }
        mandarinSentencePathsCache.set(result, forKey: cacheKey, cost: max(1, result.count))
        return result
    }

    private static let mandarinBareSplitSyllables: Set<String> = ["a", "e", "o"]
    private static let mandarinDiphthongSplitVowels: Set<String> = ["o"]

    /// 漢語拼音反查模式的預算受控音節格（Syllable Lattice）解碼器：
    /// 共用 `pinyinInputSyllabifier.fuzzyEdges` 扁平音節 Trie 與當前鍵盤佈局鄰鍵表（QWERTY／Dvorak），
    /// 嚴格跟隨 `opts.enhancedTypoCorrection`（開啟時升任第 1 候選並投射預編輯分詞邊界；關閉時保留字面第 1 候選與原分詞，糾錯置於第 2／3 位）。
    private func evaluateMandarinFuzzyLattice(
        parsed p: ParsedInput,
        literalTokens: [Syllabifier.Token],
        literalExactTopScore: Int,
        touchSamples: [Int: KeyTouchSample],
        makeCandidate: (MandarinPart, String) -> Candidate
    ) throws -> FuzzyLatticeOutcome? {
        let n = p.letters.count
        let opts = _options
        let fullRaw = String(p.raw)
        let isAllInitials = literalTokens.count >= 2 && literalTokens.allSatisfy { $0.kind == .initial }

        let hasShatteredToken = !isAllInitials && literalTokens.enumerated().contains { idx, tok in
            guard tok.kind != .syllable else { return false }
            return idx < literalTokens.count - 1 || !pinyinInputSyllabifier.prefixes.contains(tok.text)
        }
        let hasBareSplitAnomaly = !isAllInitials
            && literalExactTopScore == 0
            && n >= 3
            && literalTokens.count >= 2
            && literalTokens.enumerated().contains { idx, tok in
                idx > 0 && tok.kind == .syllable && Self.mandarinDiphthongSplitVowels.contains(tok.text)
            }
        let literalHasAnomaly = hasShatteredToken || hasBareSplitAnomaly
        let hasSharpTouch = touchSamples.values.contains { $0.penalty1 <= 1550 }

        // 嚴格預算閘門 1：正常無異常的高頻整詞、單音節、純聲母簡拼與通順多詞長句直接 0ms 短路
        let cachedTopLitPath: MandarinPath? = (!literalHasAnomaly && literalTokens.count >= 2 && literalTokens.count <= 12)
            ? (try? mandarinSentencePaths(tokens: literalTokens))?.first
            : nil
        if !literalHasAnomaly {
            if literalTokens.count == 1, touchSamples.isEmpty { return nil }
            if isAllInitials, touchSamples.isEmpty { return nil }
            if literalExactTopScore >= 7_800, !hasSharpTouch { return nil }
            if !hasSharpTouch, literalTokens.count >= 2,
               let topLitPath = cachedTopLitPath,
               topLitPath.parts.contains(where: { $0.pinyin.contains(" ") && $0.score >= 7_800 }) {
                let singleParts = topLitPath.parts.filter { !$0.pinyin.contains(" ") }
                let multiPartsOk = topLitPath.parts.allSatisfy { !$0.pinyin.contains(" ") || $0.score >= 7_200 }
                let singlePartsOk = (singleParts.count <= 1 && singleParts.allSatisfy { $0.score >= 10_200 })
                    || (singleParts.count <= 2 && singleParts.allSatisfy { Self.pronouns.contains($0.text) || $0.score >= 12_200 })
                if multiPartsOk && singlePartsOk {
                    return nil
                }
            }
        }

        let staticTable = KeyboardNeighborMap.table(for: opts.letterLayout)
        var enableStaticAt = Array(repeating: false, count: n)
        if literalHasAnomaly {
            for (idx, tok) in literalTokens.enumerated() {
                let isAnomTok = (tok.kind != .syllable && idx < literalTokens.count - 1)
                    || (tok.kind == .partial && !pinyinInputSyllabifier.prefixes.contains(tok.text))
                    || (idx > 0 && tok.kind == .syllable && Self.mandarinDiphthongSplitVowels.contains(tok.text))
                if isAnomTok {
                    let prevStart = idx > 0 ? literalTokens[idx - 1].start : tok.start
                    let lo = max(0, (Self.mandarinDiphthongSplitVowels.contains(tok.text) ? prevStart : tok.start - 1))
                    let hi = min(n - 1, tok.end + 1)
                    if lo <= hi {
                        for pos in lo...hi { enableStaticAt[pos] = true }
                    }
                }
            }
        } else if literalTokens.count >= 2 {
            if literalExactTopScore == 0, literalTokens.count >= 3, let topLitPath = cachedTopLitPath {
                // 僅對未能組成高頻多音節詞的碎裂單字區段展開靜態鄰鍵，保護句中已成詞區段（如 tuguonihao 中的 nihao「你好」）
                var tokCursor = 0
                var enabledAny = false
                for part in topLitPath.parts {
                    let len = max(1, part.pinyin.split(separator: " ").count)
                    let nextCursor = min(literalTokens.count, tokCursor + len)
                    let isSolidMultiWord = len >= 2 && part.score >= 8_000
                    if !isSolidMultiWord, tokCursor < nextCursor {
                        let startPos = literalTokens[tokCursor].start
                        let endPos = literalTokens[nextCursor - 1].end
                        for pos in startPos..<endPos {
                            enableStaticAt[pos] = true
                            enabledAny = true
                        }
                    }
                    tokCursor = nextCursor
                }
                if !enabledAny {
                    let tailStart = literalTokens[max(0, literalTokens.count - 2)].start
                    for pos in tailStart..<n { enableStaticAt[pos] = true }
                }
            } else if literalExactTopScore == 0, literalTokens.count == 2 {
                for pos in 0..<n { enableStaticAt[pos] = true }
            } else {
                let tailStart = literalTokens[max(0, literalTokens.count - 2)].start
                for pos in tailStart..<n { enableStaticAt[pos] = true }
            }
        }

        var allowedAltsAt = Array(repeating: [Syllabifier.AltSpec](), count: n)
        for pos in 0..<n {
            var mapByChar: [Int: (penalty: Int, fromTouch: Bool)] = [:]
            if let sample = touchSamples[pos] {
                if let a1 = sample.alt1 {
                    let ci = Syllabifier.charIndex(a1)
                    if ci >= 0 { mapByChar[ci] = (Int(sample.penalty1), true) }
                }
                if let a2 = sample.alt2 {
                    let ci = Syllabifier.charIndex(a2)
                    if ci >= 0, mapByChar[ci] == nil { mapByChar[ci] = (Int(sample.penalty2), true) }
                }
            }
            if enableStaticAt[pos] {
                let origIdx = Syllabifier.charIndex(p.letters[pos])
                if origIdx >= 0 {
                    for nb in staticTable[origIdx] {
                        if let cur = mapByChar[nb.charIndex] {
                            if nb.penalty < cur.penalty {
                                mapByChar[nb.charIndex] = (nb.penalty, cur.fromTouch)
                            }
                        } else {
                            mapByChar[nb.charIndex] = (nb.penalty, false)
                        }
                    }
                }
            }
            if !mapByChar.isEmpty {
                allowedAltsAt[pos] = mapByChar.map {
                    Syllabifier.AltSpec(charIdx: $0.key, penalty: $0.value.penalty, fromTouch: $0.value.fromTouch)
                }.sorted { $0.penalty < $1.penalty }
            }
        }

        let allowTransposition = literalHasAnomaly || (literalExactTopScore < 7_800 && !isAllInitials && n <= 12)
        guard allowedAltsAt.contains(where: { !$0.isEmpty }) || allowTransposition else { return nil }

        let edgeGraph = pinyinInputSyllabifier.fuzzyEdges(
            letters: p.letters,
            forced: p.forced,
            allowedAltsAt: allowedAltsAt,
            allowTransposition: allowTransposition
        )

        struct LatticeBeamState {
            var tokens: [Syllabifier.Token]
            var editCount: Int
            var editPenalty: Int
            var usedTouch: Bool
            var editedMask: UInt32
            var rankCost: Int
        }

        let beamWidth = 12
        let maxTotalEdits = 2
        var dp = Array(repeating: [LatticeBeamState](), count: n + 1)
        dp[0] = [LatticeBeamState(tokens: [], editCount: 0, editPenalty: 0, usedTouch: false, editedMask: 0, rankCost: 0)]

        for i in 0..<n where !dp[i].isEmpty {
            let states = dp[i]
            for edge in edgeGraph[i] {
                let stepStructCost: Int
                if edge.kind == .initial {
                    stepStructCost = 7_500
                } else if n > 1 && Self.mandarinBareSplitSyllables.contains(edge.text) {
                    stepStructCost = 3_900
                } else {
                    stepStructCost = 3_000
                }
                let tok = Syllabifier.Token(text: edge.text, start: edge.start, end: edge.end, kind: edge.kind)
                for st in states {
                    let nextEdits = st.editCount + edge.editCount
                    guard nextEdits <= maxTotalEdits else { continue }
                    let tokIdx = st.tokens.count
                    let bit: UInt32 = (edge.editCount > 0 && tokIdx < 30) ? (UInt32(1) << UInt32(tokIdx)) : 0
                    let nextState = LatticeBeamState(
                        tokens: st.tokens + [tok],
                        editCount: nextEdits,
                        editPenalty: st.editPenalty + edge.penalty,
                        usedTouch: st.usedTouch || edge.usedTouchSample,
                        editedMask: st.editedMask | bit,
                        rankCost: st.rankCost + stepStructCost + edge.penalty
                    )
                    dp[edge.end].append(nextState)
                }
            }
            for target in Set(edgeGraph[i].map(\.end)) where dp[target].count > beamWidth * 2 {
                dp[target].sort { $0.rankCost < $1.rankCost }
                dp[target] = Array(dp[target].prefix(beamWidth))
            }
        }

        var rawFinals = dp[n].filter { $0.editCount >= 1 && $0.editCount <= maxTotalEdits }
        guard !rawFinals.isEmpty else { return nil }
        rawFinals.sort { $0.rankCost < $1.rankCost }

        var topStates: [LatticeBeamState] = []
        var seenSig = Set<String>()
        let literalSig = literalTokens.map { "\($0.kind):\($0.text)" }.joined(separator: "'")
        seenSig.insert(literalSig)
        // 漢語拼音橫向鄰鍵同為 2350 罰分，保留前 12 條等權音節路徑交由詞庫分數裁決
        for st in rawFinals {
            if st.tokens.count >= 2, st.tokens.dropLast().contains(where: { $0.kind != .syllable }) {
                continue
            }
            let sig = st.tokens.map { "\($0.kind):\($0.text)" }.joined(separator: "'")
            if seenSig.insert(sig).inserted {
                topStates.append(st)
                if topStates.count >= 12 { break }
            }
        }
        guard !topStates.isEmpty else { return nil }

        let litExactScore: Int = if literalExactTopScore > 0 {
            literalExactTopScore - segmentPenalty + 5_500 * max(0, literalTokens.count - 1)
        } else {
            Int.min / 4
        }
        let litPathScore: Int = if let topPath = cachedTopLitPath {
            topPath.score
        } else if literalTokens.count >= 2,
                  let topPath = (try? mandarinSentencePaths(tokens: literalTokens))?.first {
            topPath.score
        } else {
            Int.min / 4
        }
        let litRawBest = max(litExactScore, litPathScore)
        var litAnomalyPenalty = 0
        if !isAllInitials {
            for (idx, tok) in literalTokens.enumerated() {
                if tok.kind == .partial, !pinyinInputSyllabifier.prefixes.contains(tok.text) {
                    litAnomalyPenalty += 9_500
                } else if tok.kind != .syllable, idx < literalTokens.count - 1 {
                    litAnomalyPenalty += 6_800
                } else if hasBareSplitAnomaly, tok.kind == .syllable, Self.mandarinBareSplitSyllables.contains(tok.text) {
                    litAnomalyPenalty += 3_600
                }
            }
        }
        let literalBestScore = (litRawBest <= Int.min / 8) ? -45_000 : (litRawBest - litAnomalyPenalty)

        struct EvaluatedMandarinHypothesis {
            var state: LatticeBeamState
            var totalScore: Int
            var primaryCandidate: Candidate
            var secondaryCandidates: [Candidate]
            var hasExactWord: Bool
            var hasMultiSyllableSupport: Bool
        }

        var evaluated: [EvaluatedMandarinHypothesis] = []
        let hasDeadEndLiteralToken = literalTokens.contains { $0.kind != .syllable }

        for st in topStates {
            let hExact = try mandarinWords(forTokens: st.tokens, limit: 4)
            let hPaths = (st.tokens.count >= 2 && st.tokens.count <= 12) ? (try mandarinSentencePaths(tokens: st.tokens)) : []
            let hExactBest: Int = if let firstE = hExact.first {
                firstE.score - segmentPenalty + 5_500 * max(0, st.tokens.count - 1)
            } else {
                Int.min / 4
            }
            let hPathBest = hPaths.first?.score ?? (Int.min / 4)
            let hLexScore = max(hExactBest, hPathBest)
            guard hLexScore > Int.min / 8 else { continue }

            var multiSylSupport = false
            if st.tokens.count >= 2, let firstE = hExact.first, firstE.score >= 7_200 {
                multiSylSupport = true
            } else if let bestPath = hPaths.first {
                var tokCursor = 0
                var allEditedSupported = true
                for part in bestPath.parts {
                    let len = max(1, part.pinyin.split(separator: " ").count)
                    let rangeEnd = tokCursor + len
                    var touchesEdit = false
                    for ti in tokCursor..<min(rangeEnd, 30) {
                        if (st.editedMask & (UInt32(1) << UInt32(ti))) != 0 {
                            touchesEdit = true
                            break
                        }
                    }
                    if touchesEdit, !(len >= 2 && part.score >= 7_200) {
                        allEditedSupported = false
                        break
                    }
                    tokCursor = rangeEnd
                }
                multiSylSupport = allEditedSupported && !bestPath.parts.isEmpty
            }

            if !literalHasAnomaly {
                let singleTouchHighFreq = st.tokens.count == 1 && st.usedTouch && (hExact.first?.score ?? 0) >= 12_500
                guard multiSylSupport || singleTouchHighFreq else { continue }
            } else if st.tokens.count == 1 {
                guard (st.usedTouch || hasDeadEndLiteralToken) && (hExact.first?.score ?? 0) >= 10_500 else { continue }
            }

            var cands: [Candidate] = []
            var candSeen = Set<String>()
            func push(_ c: Candidate) {
                if candSeen.insert(c.text).inserted { cands.append(c) }
            }
            if !hExact.isEmpty {
                for e in hExact.prefix(2) {
                    push(makeCandidate(e, fullRaw))
                }
            }
            for path in hPaths.prefix(hExact.isEmpty ? 2 : 1) {
                let text = path.parts.map { opts.script == .simplified ? $0.simp : $0.text }.joined()
                let trad = path.parts.map(\.text).joined()
                let py = path.parts.map(\.pinyin).joined(separator: " ")
                push(Candidate(text: text, traditionalText: trad, reading: py, matchedInput: fullRaw, kind: .mandarin))
            }

            guard let primary = cands.first else { continue }
            evaluated.append(EvaluatedMandarinHypothesis(
                state: st,
                totalScore: hLexScore - st.editPenalty,
                primaryCandidate: primary,
                secondaryCandidates: Array(cands.dropFirst()),
                hasExactWord: !hExact.isEmpty,
                hasMultiSyllableSupport: multiSylSupport
            ))
        }

        guard !evaluated.isEmpty else { return nil }
        evaluated.sort { $0.totalScore > $1.totalScore }
        let best = evaluated[0]

        let wouldPromote: Bool
        if literalHasAnomaly && literalExactTopScore == 0 {
            wouldPromote = best.totalScore > literalBestScore + 1_200
        } else if best.state.usedTouch && literalExactTopScore < 8_200 {
            wouldPromote = best.totalScore > literalBestScore + 3_200
        } else if literalTokens.count >= 2 && literalExactTopScore == 0 && best.hasMultiSyllableSupport {
            wouldPromote = best.totalScore > literalBestScore + 4_600
        } else {
            wouldPromote = false
        }

        if opts.usesEnhancedTypoCorrection && wouldPromote {
            let secondDistinct = evaluated.dropFirst().first {
                $0.primaryCandidate.reading != best.primaryCandidate.reading
                    && $0.primaryCandidate.text != best.primaryCandidate.text
                    && $0.totalScore > literalBestScore + 2_200
            }?.primaryCandidate
            var extras = best.secondaryCandidates
            if best.state.tokens.count > 2 {
                var extraSeen = Set([best.primaryCandidate.text] + extras.map(\.text))
                if let s = secondDistinct { extraSeen.insert(s.text) }
                for prefLen in stride(from: min(4, best.state.tokens.count - 1), through: 2, by: -1) {
                    let prefixMask: UInt32 = (UInt32(1) << UInt32(min(prefLen, 30))) - 1
                    guard (best.state.editedMask & prefixMask) != 0 else { continue }
                    let prefToks = Array(best.state.tokens.prefix(prefLen))
                    let prefEnd = prefToks.last!.end
                    if let litEndIdx = literalTokens.firstIndex(where: { $0.end == prefEnd }) {
                        let litPrefToks = Array(literalTokens[0...litEndIdx])
                        if litPrefToks.count >= 2,
                           litPrefToks.allSatisfy({ $0.kind == .syllable }),
                           let topLitPref = (try mandarinWords(forTokens: litPrefToks, limit: 1)).first,
                           topLitPref.score >= 1_800 {
                            continue
                        }
                    }
                    let prefMatched = p.rawPrefix(letters: prefEnd)
                    for pe in (try mandarinWords(forTokens: prefToks, limit: 3)).prefix(2)
                        where (2...4).contains(pe.text.count) {
                        let c = makeCandidate(pe, prefMatched)
                        if extraSeen.insert(c.text).inserted {
                            extras.append(c)
                        }
                    }
                }
            }
            for other in evaluated.dropFirst().prefix(2) where other.totalScore > literalBestScore {
                if other.primaryCandidate.text != secondDistinct?.text {
                    extras.append(other.primaryCandidate)
                }
            }
            return FuzzyLatticeOutcome(
                promotesToPrimary: true,
                primaryTokens: best.state.tokens,
                primaryCandidate: best.primaryCandidate,
                secondaryDistinctCandidate: secondDistinct,
                additionalCandidates: extras,
                hasExactWord: best.hasExactWord,
                usedTouchSample: best.state.usedTouch
            )
        }

        let tier2Margin = best.state.usedTouch ? -1_800 : 1_200
        guard wouldPromote || (literalExactTopScore < 9_200 && best.totalScore > literalBestScore + tier2Margin) else {
            return nil
        }
        var tier2List: [Candidate] = [best.primaryCandidate]
        if let sec = evaluated.dropFirst().first,
           sec.primaryCandidate.text != best.primaryCandidate.text,
           sec.totalScore > literalBestScore + tier2Margin {
            tier2List.append(sec.primaryCandidate)
        }
        return FuzzyLatticeOutcome(
            promotesToPrimary: false,
            primaryTokens: literalTokens,
            primaryCandidate: best.primaryCandidate,
            secondaryDistinctCandidate: nil,
            additionalCandidates: tier2List,
            hasExactWord: best.hasExactWord,
            usedTouchSample: best.state.usedTouch
        )
    }

    private func computeMandarinReverseLookup(
        _ input: String,
        limit: Int,
        touchSamples: [Int: KeyTouchSample] = [:]
    ) throws -> LookupResult {
        if _options.letterLayout == .t9 || input.contains(where: { ("2"..."9").contains($0) }) {
            return try computeMandarinT9ReverseLookup(input, limit: limit)
        }
        let p = ParsedInput(input)
        let n = p.letters.count
        guard n > 0 else { return LookupResult() }
        let opts = _options
        let seg = pinyinInputSyllabifier.segment(p.letters, forced: p.forced)
        var tokens = seg.tokens
        // 音節數相同的漢語拼音歧義切分（如 fangan -> fang|an vs fan|gan），按整句分數挑選最佳邊界
        if tokens.count >= 2, n <= 16, tokens.allSatisfy({ $0.kind == .syllable }) {
            let alts = pinyinInputSyllabifier.minimalSyllableSegmentations(p.letters, forced: p.forced, limit: 6)
                .filter { $0.count == tokens.count }
            if alts.count >= 2 {
                var bestScore = Int.min
                for alt in alts {
                    guard let s = (try? mandarinSentencePaths(tokens: alt))?.first?.score else { continue }
                    if s > bestScore || (s == bestScore && alt.map(\.end) == tokens.map(\.end)) {
                        bestScore = s
                        tokens = alt
                    }
                }
            }
        }
        var activeTokens = tokens

        let whole = p.letterString(0..<n)
        let fullRaw = String(p.raw)
        let allComplete = !tokens.isEmpty && tokens.allSatisfy { $0.kind == .syllable }

        var out: [Candidate] = []
        var seen = Set<String>()
        var mandarinTriggers: [String] = []
        var literalExactTopScore = 0
        var exactMandarinCount = 0
        var pinnedHeadCount = 1

        func add(_ c: Candidate, trigger: Bool = false) {
            if seen.insert(c.text).inserted {
                out.append(c)
                if trigger, mandarinTriggers.count < 4 {
                    mandarinTriggers.append(c.traditionalText)
                }
            }
        }

        func makeMandarinCandidate(_ part: MandarinPart, matched: String) -> Candidate {
            Candidate(
                text: opts.script == .simplified ? part.simp : part.text,
                traditionalText: part.text,
                reading: part.pinyin,
                matchedInput: matched,
                kind: .mandarin,
                isUserMemory: part.isUserMemory
            )
        }

        let mdSelectionBoosts = whole.isEmpty ? [:] : memory.selectionPreferenceBoosts(for: "md:\(whole)")
        let coinedMdParts = matchingMandarinCoinedEntriesLocked(tokens: tokens)
        for part in coinedMdParts {
            var boosted = part
            if let sb = mdSelectionBoosts["text:\(part.text)"] { boosted.score += sb }
            literalExactTopScore = max(literalExactTopScore, boosted.score)
            add(makeMandarinCandidate(boosted, matched: fullRaw), trigger: true)
        }

        // 1. 整串直接匹配（若為全拼，直接查 whole key 以同時涵蓋 fang'an 與 fan'gan 等同鍵詞條）
        let domainClause = mandarinDomainSQLClause()
        let hasEnabledDomains = !_options.enabledDomains.isEmpty
        if allComplete {
            let exactLimit = tokens.count == 1 ? max(limit, 256) : (hasEnabledDomains ? 48 : 24)
            var exactParts: [MandarinPart] = []
            try db.query(
                "SELECT text, COALESCE(simp, text), pinyin, score, domain FROM mandarin WHERE replace(pinyin, ' ', '') = ? \(tokens.count == 1 ? "AND domain IS NULL" : domainClause) ORDER BY score DESC LIMIT ?",
                [.text(whole), .int(exactLimit)]
            ) { row in
                guard let sc = filterAndScoreMandarinDomain(score: row.int(3), domain: row.optionalString(4)) else { return }
                let t = row.string(0)
                let sb = mdSelectionBoosts["text:\(t)"] ?? 0
                let part = MandarinPart(text: t, simp: row.string(1), pinyin: row.string(2), score: sc + sb)
                exactParts.append(part)
            }
            if (hasEnabledDomains && tokens.count >= 2) || !mdSelectionBoosts.isEmpty {
                exactParts.sort { $0.score > $1.score }
            }
            let cap = tokens.count == 1 ? max(limit, 256) : 24
            for part in exactParts.prefix(cap) {
                exactMandarinCount += 1
                literalExactTopScore = max(literalExactTopScore, part.score)
                add(makeMandarinCandidate(part, matched: fullRaw), trigger: true)
            }
        } else if !tokens.isEmpty {
            let tokenLimit = tokens.count == 1 ? max(limit, 256) : 20
            var parts = try mandarinWords(forTokens: tokens, limit: tokenLimit)
            if !mdSelectionBoosts.isEmpty {
                for i in parts.indices {
                    if let sb = mdSelectionBoosts["text:\(parts[i].text)"] {
                        parts[i].score += sb
                    }
                }
                parts.sort { $0.score > $1.score }
            }
            if tokens.count >= 2, let topPart = parts.first {
                exactMandarinCount = parts.count
                let nonSylCount = tokens.filter { $0.kind != .syllable }.count
                literalExactTopScore = max(literalExactTopScore, max(0, topPart.score - 2_800 * nonSylCount))
            }
            for part in parts {
                add(makeMandarinCandidate(part, matched: fullRaw), trigger: tokens.count >= 2)
            }
        }

        // 2. 多音節整句組詞（Viterbi）
        var sentencePaths: [MandarinPath] = []
        if tokens.count >= 2, tokens.count <= 12 {
            sentencePaths = try mandarinSentencePaths(tokens: tokens)
            if !mdSelectionBoosts.isEmpty {
                for i in sentencePaths.indices {
                    let trad = sentencePaths[i].parts.map(\.text).joined()
                    if let sb = mdSelectionBoosts["text:\(trad)"] {
                        sentencePaths[i].score += sb
                    }
                }
                sentencePaths.sort { $0.score > $1.score }
            }
            for path in sentencePaths where path.parts.count >= 2 || tokens.contains(where: { $0.kind != .syllable }) {
                let text = path.parts.map { opts.script == .simplified ? $0.simp : $0.text }.joined()
                let trad = path.parts.map(\.text).joined()
                let py = path.parts.map(\.pinyin).joined(separator: " ")
                add(Candidate(text: text, traditionalText: trad, reading: py, matchedInput: fullRaw, kind: .mandarin), trigger: true)
            }
        }

        // 2b. R4 輕量英語高置信識別閘門（優先於鄰鍵糾錯與諧音推導）
        let hasSharpTouch = touchSamples.values.contains { $0.penalty1 <= 1550 }
        let englishOutcome: (candidate: Candidate, promotesToPrimary: Bool)? = {
            guard p.tone1Ends.isEmpty, p.apostropheEnds.isEmpty, (2...24).contains(n),
                  lookupEnglishWordLocked(whole) != nil else {
                return nil
            }
            let wuSeg = activeSyllabifier.segment(p.letters, forced: p.forced)
            return evaluateEnglishGateLocked(
                parsed: p,
                wuTokens: wuSeg.tokens,
                mandarinTokens: tokens,
                coinedCount: coinedMdParts.count,
                exactWuCount: 0,
                exactWuTopScore: 0,
                exactMandarinCount: allComplete ? exactMandarinCount : 0,
                exactMandarinTopScore: allComplete ? literalExactTopScore : 0,
                hasSharpTouch: hasSharpTouch
            )
        }()
        let shouldPromoteEnglish = englishOutcome?.promotesToPrimary == true
        if shouldPromoteEnglish, let engCand = englishOutcome?.candidate {
            var engOut = [engCand]
            for existing in out where existing.text != engCand.text {
                engOut.append(existing)
            }
            var finalEng = Array(engOut.prefix(limit))
            annotateMandarinCandidateWuReadingsLocked(&finalEng)
            return LookupResult(
                candidates: finalEng,
                preedit: whole
            )
        }

        // 3. 首字母縮寫補查（處理如 sh 預設切為單個雙字母聲母 sh，但用戶同時想打 s+h「上海／什麼」的情況）
        if (2...6).contains(n), tokens.count < n {
            var initHits: [MandarinPart] = []
            try db.query(
                "SELECT text, COALESCE(simp, text), pinyin, score, domain FROM mandarin WHERE initials = ? \(domainClause) ORDER BY score DESC LIMIT ?",
                [.text(whole), .int(hasEnabledDomains ? 32 : 16)]
            ) { row in
                let t = row.string(0)
                let py = row.string(2)
                guard py.split(separator: " ").count == n else { return }
                guard let sc = filterAndScoreMandarinDomain(score: row.int(3), domain: row.optionalString(4)) else { return }
                let sb = mdSelectionBoosts["text:\(t)"] ?? 0
                initHits.append(MandarinPart(text: t, simp: row.string(1), pinyin: py, score: sc + sb))
            }
            if hasEnabledDomains || !mdSelectionBoosts.isEmpty {
                initHits.sort { $0.score > $1.score }
            }
            for (i, part) in initHits.prefix(16).enumerated() {
                add(makeMandarinCandidate(part, matched: fullRaw), trigger: i == 0)
            }
        }

        // 3b. Layer 2 預算受控漢語拼音音節格鄰鍵／換位動態糾錯與分詞邊界投射（嚴格跟隨 opts.enhancedTypoCorrection）
        if (2...24).contains(n),
           let latticeOutcome = try evaluateMandarinFuzzyLattice(
               parsed: p,
               literalTokens: tokens,
               literalExactTopScore: literalExactTopScore,
               touchSamples: touchSamples,
               makeCandidate: { part, matched in makeMandarinCandidate(part, matched: matched) }
           ) {
            if latticeOutcome.promotesToPrimary {
                activeTokens = latticeOutcome.primaryTokens
                let literalAsItIs = out.first(where: { !$0.isEmoji })
                let existingSnapshot = out
                out.removeAll(keepingCapacity: true)
                seen.removeAll(keepingCapacity: true)
                mandarinTriggers.removeAll(keepingCapacity: true)
                add(latticeOutcome.primaryCandidate, trigger: true)
                if let second = latticeOutcome.secondaryDistinctCandidate {
                    add(second, trigger: true)
                    if let lit = literalAsItIs { add(lit) }
                } else if let lit = literalAsItIs {
                    add(lit)
                }
                pinnedHeadCount = activeTokens.count >= 3 ? 1 : min(3, out.count)
                for extra in latticeOutcome.additionalCandidates {
                    add(extra)
                }
                for existing in existingSnapshot {
                    add(existing)
                }
            } else {
                let fullTexts = Set(out.filter { $0.matchedInput == fullRaw }.map(\.text))
                let fresh = latticeOutcome.additionalCandidates.filter { $0.matchedInput == fullRaw && !fullTexts.contains($0.text) }
                if !fresh.isEmpty {
                    let freshTexts = Set(fresh.map(\.text))
                    if out.count > 1 {
                        let head = out[0]
                        let tail = out.dropFirst().filter { !freshTexts.contains($0.text) }
                        out = [head] + tail
                    }
                    let fullMatchCount = out.prefix(while: { $0.matchedInput == fullRaw && !$0.isEmoji }).count
                    let insertAt = literalExactTopScore >= 6_000 && !latticeOutcome.usedTouchSample
                        ? min(max(1, min(fullMatchCount, 2)), out.count)
                        : min(1, out.count)
                    out.insert(contentsOf: fresh, at: insertAt)
                    for c in fresh {
                        seen.insert(c.text)
                        if mandarinTriggers.count < 4 {
                            mandarinTriggers.append(c.traditionalText)
                        }
                    }
                    pinnedHeadCount = max(pinnedHeadCount, min(insertAt + fresh.count, out.count))
                }
            }
        }

        if !shouldPromoteEnglish, let eng = englishOutcome?.candidate {
            add(eng)
        }

        // 4. 分段選詞前綴候選（僅按原字面 tokens 提取前綴與單字，絕不讓鄰鍵糾錯音節劫持下拉候選欄單字；多字糾錯前綴已於 evaluateMandarinFuzzyLattice 按需提供）
        if tokens.count >= 2 {
            for len in stride(from: tokens.count - 1, through: 1, by: -1) {
                let prefixTokens = Array(tokens.prefix(len))
                let endIdx = prefixTokens.last!.end
                guard endIdx < n else { continue }
                let matched = p.rawPrefix(letters: endIdx)
                let prefixLimit = len == 1 ? 256 : 16
                for part in try mandarinWords(forTokens: prefixTokens, limit: prefixLimit) {
                    add(makeMandarinCandidate(part, matched: matched))
                }
            }
        }

        if activeTokens.count >= 3, out.first?.matchedInput == fullRaw, out.count > pinnedHeadCount {
            let head = Array(out.prefix(pinnedHeadCount))
            let tail = out.dropFirst(pinnedHeadCount).enumerated().sorted { lhs, rhs in
                if lhs.element.text.count != rhs.element.text.count {
                    return lhs.element.text.count > rhs.element.text.count
                }
                return lhs.offset < rhs.offset
            }.map(\.element)
            out = head + tail
        }

        var finalCandidates = Array(out.prefix(limit))
        annotateMandarinCandidateWuReadingsLocked(&finalCandidates)
        var resolvedPreedit = Self.formatPreedit(tokens: activeTokens, parsed: p, fallbackSeg: seg)
        if p.apostropheCounts.isEmpty,
           let top = finalCandidates.first,
           top.kind == .mandarin, !top.isEmoji, !top.reading.isEmpty,
           top.reading.replacingOccurrences(of: " ", with: "") == whole {
            resolvedPreedit = top.reading
        }
        return LookupResult(
            candidates: finalCandidates,
            preedit: resolvedPreedit
        )
    }

    // MARK: - Wu Reading Annotation (Lexicon First, Compositional Fallback)

    private struct RawReadingCandidate {
        var canonicalText: String
        var reading: String
        var weight: Int
        var score: Int
        var source: String
        var domain: String?
        var yinping: Int
    }

    private func queryExactEntryReadingsLocked(for queryText: String, allowSimpFallback: Bool = false) -> [RawReadingCandidate] {
        var rows: [RawReadingCandidate] = []
        func collect(column: String, extraWhere: String = "") {
            try? db.query(
                "SELECT text, COALESCE(simp, text), reading, reading_weight, score, source, domain, yinping FROM entry WHERE \(column) = ? \(extraWhere) ORDER BY reading_weight DESC, score DESC LIMIT 16",
                [.text(queryText)]
            ) { row in
                let text = row.string(0)
                let simp = row.string(1)
                let reading = row.string(2)
                let weight = row.int(3)
                let score = row.int(4)
                let source = row.string(5)
                let domain = row.optionalString(6)
                let yinping = row.int(7)
                let probe = Entry(text: text, simp: simp, reading: reading, score: score, gloss: nil, fwTag: nil, source: source, domain: domain, yinping: yinping)
                guard let filtered = filterAndScoreDomain(probe) else { return }
                rows.append(RawReadingCandidate(
                    canonicalText: filtered.text,
                    reading: filtered.reading,
                    weight: weight,
                    score: filtered.score,
                    source: filtered.source,
                    domain: filtered.domain,
                    yinping: filtered.yinping
                ))
            }
        }
        collect(column: "text")
        if rows.isEmpty, allowSimpFallback, queryText.count <= 4 {
            collect(column: "simp", extraWhere: "AND simp IS NOT NULL")
        }
        if rows.isEmpty {
            let canonical = Self.canonicalizeOrthographySearchQuery(queryText)
            if canonical != queryText {
                try? db.query(
                    "SELECT text, COALESCE(simp, text), reading, reading_weight, score, source, domain, yinping FROM entry WHERE text = ? ORDER BY reading_weight DESC, score DESC LIMIT 16",
                    [.text(canonical)]
                ) { row in
                    let probe = Entry(
                        text: row.string(0), simp: row.string(1), reading: row.string(2),
                        score: row.int(4), gloss: nil, fwTag: nil, source: row.string(5),
                        domain: row.optionalString(6), yinping: row.int(7)
                    )
                    guard let filtered = filterAndScoreDomain(probe) else { return }
                    rows.append(RawReadingCandidate(
                        canonicalText: filtered.text, reading: filtered.reading, weight: row.int(3),
                        score: filtered.score, source: filtered.source, domain: filtered.domain, yinping: filtered.yinping
                    ))
                }
            }
        }
        rows.sort { lhs, rhs in
            if lhs.weight != rhs.weight { return lhs.weight > rhs.weight }
            let tierL = Self.annotationSourceTier(for: lhs.source)
            let tierR = Self.annotationSourceTier(for: rhs.source)
            if tierL != tierR { return tierL > tierR }
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return lhs.reading < rhs.reading
        }
        return rows
    }

    /// 短語合成時，獨立單字詞素（作動詞謂語、口語定語或名詞後綴，如「問問題」「大問題」「上海人」「學英文」）優先採用的口語白讀基底音節。
    private static let standaloneColloquialReading: [Character: String] = [
        "問": "men",
        "大": "du",
        "人": "gnin",
        "生": "san",
        "學": "ghoq",
        "聽": "thin",
        "物": "meq",
        "熟": "zoq",
        "白": "baq",
        "日": "gniq",
        "貴": "ciu",
    ]

    /// 計算指定文字的上海話讀音標註：
    /// 1. 詞庫內存在單字或精校整詞時優先使用，過濾極低權重生僻音與機械合成雜訊，多音以 ` / ` 分隔；
    /// 2. 詞庫內無精校整詞（或為 3 字以上自由合成短語）時，以 Viterbi 動態規劃最優切詞＋上下文文白異讀選音計算合成。
    private func computeWuReadingAnnotationLocked(for rawText: String, allowSimpFallback: Bool = false) -> String {
        let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if let cached = wuAnnotationCache[trimmed] {
            return cached
        }
        let opts = _options

        func formatReading(_ rawReading: String, text: String, yinping: Int = 0) -> String {
            let mask = opts.toneKeyEnabled ? ((yinping & 0x7FFF) & ~((yinping >> 16) & 0x7FFF)) : 0
            return Wugniu.displayReading(
                rawReading,
                distinguishesTsiedoe: opts.distinguishesTsiedoe,
                accent: opts.accent,
                scheme: opts.scheme,
                checkedToneCoda: opts.checkedToneCoda,
                text: text,
                yinpingMask: mask
            )
        }

        let chars = Array(trimmed)
        let directHits = queryExactEntryReadingsLocked(for: trimmed, allowSimpFallback: allowSimpFallback)

        if chars.count == 1 {
            guard !directHits.isEmpty else {
                if wuAnnotationCache.count > 4096 { wuAnnotationCache.removeAll(keepingCapacity: true) }
                wuAnnotationCache[trimmed] = ""
                return ""
            }
            // 單字：過濾極低權重（< 15）的罕見訓讀音，若全數低於閾值則保底保留首選
            let prominent = directHits.filter { $0.weight >= 15 }
            let selected = prominent.isEmpty ? [directHits[0]] : prominent
            var formatted: [String] = []
            var seen = Set<String>()
            for item in selected {
                let t1 = item.yinping & 0x7FFF
                let dual = (item.yinping >> 16) & 0x7FFF
                let masks = (opts.toneKeyEnabled && dual != 0) ? [0, t1] : [opts.toneKeyEnabled ? t1 : 0]
                for m in masks {
                    let disp = Wugniu.displayReading(
                        item.reading,
                        distinguishesTsiedoe: opts.distinguishesTsiedoe,
                        accent: opts.accent,
                        scheme: opts.scheme,
                        checkedToneCoda: opts.checkedToneCoda,
                        text: item.canonicalText,
                        yinpingMask: m
                    )
                    guard !disp.isEmpty, seen.insert(disp).inserted else { continue }
                    formatted.append(disp)
                    if formatted.count >= 2 { break }
                }
                if formatted.count >= 2 { break }
            }
            let joined = formatted.joined(separator: " / ")
            if wuAnnotationCache.count > 2048 { wuAnnotationCache.removeAll(keepingCapacity: true) }
            wuAnnotationCache[trimmed] = joined
            return joined
        }

        // 多字整詞：人工精校源（或無文白歧義的雙字詞如「如果」）直接採用；3 字以上純語料合成短語（如 essay「大問題」）交由 Viterbi 切詞與上下文文白推導
        let curatedDirect = directHits.filter { Self.curatedLexiconSources.contains($0.source) }
        if !curatedDirect.isEmpty || (chars.count == 2 && !directHits.isEmpty && !chars.contains(where: { Self.standaloneColloquialReading[$0] != nil })) {
            let selected: [RawReadingCandidate]
            if !curatedDirect.isEmpty {
                let hasAuthoritativePrimary = curatedDirect.contains {
                    Self.annotationSourceTier(for: $0.source) >= 3 && $0.weight >= 100
                }
                let prominent = curatedDirect.filter { item in
                    if hasAuthoritativePrimary {
                        return (Self.annotationSourceTier(for: item.source) >= 3 && item.weight >= 20) || item.weight >= 75
                    }
                    return item.weight >= 20
                }
                selected = prominent.isEmpty ? [curatedDirect[0]] : prominent
            } else {
                selected = [directHits[0]]
            }
            var formatted: [String] = []
            var seen = Set<String>()
            for item in selected {
                let disp = formatReading(item.reading, text: item.canonicalText, yinping: item.yinping)
                guard !disp.isEmpty, seen.insert(disp).inserted else { continue }
                formatted.append(disp)
                if formatted.count >= 2 { break }
            }
            let joined = formatted.joined(separator: " / ")
            if wuAnnotationCache.count > 2048 { wuAnnotationCache.removeAll(keepingCapacity: true) }
            wuAnnotationCache[trimmed] = joined
            return joined
        }

        // Viterbi 動態規劃最優切詞（避免左向貪婪把「問問題」誤切成「問問 + 題」）＋ 上下文文白異讀推導
        struct WordSpan {
            var text: String
            var hits: [RawReadingCandidate]
        }

        let m = chars.count
        var bestScore = Array(repeating: Int.min / 4, count: m + 1)
        var backpointer: [(prev: Int, span: WordSpan)?] = Array(repeating: nil, count: m + 1)
        bestScore[0] = 0

        for i in 0..<m where bestScore[i] > Int.min / 8 {
            let maxK = min(6, m - i)
            for k in 1...maxK {
                let sub = String(chars[i..<(i + k)])
                let hits = queryExactEntryReadingsLocked(for: sub)
                if k >= 2, hits.isEmpty { continue }
                let stepScore: Int
                if let top = hits.first {
                    let topTier = hits.map { Self.annotationSourceTier(for: $0.source) }.max() ?? 0
                    let curatedBonus = topTier * 600
                    let multiBonus = k >= 2 ? 4_800 * (k - 1) : 0
                    stepScore = top.score + multiBonus + curatedBonus - segmentPenalty
                } else {
                    // 非詞庫字符（如夾雜標點或罕見字）單字保底通過
                    stepScore = -segmentPenalty - 5_000
                }
                let candidateTotal = bestScore[i] + stepScore
                if candidateTotal > bestScore[i + k] {
                    bestScore[i + k] = candidateTotal
                    backpointer[i + k] = (i, WordSpan(text: sub, hits: hits))
                }
            }
        }

        var spans: [WordSpan] = []
        var cursor = m
        while cursor > 0, let step = backpointer[cursor] {
            spans.append(step.span)
            cursor = step.prev
        }
        spans.reverse()

        var segments: [String] = []
        for span in spans {
            guard !span.hits.isEmpty else { continue }
            let spanChars = Array(span.text)
            let chosen: RawReadingCandidate
            if spanChars.count == 1, let colloq = Self.standaloneColloquialReading[spanChars[0]],
               let colloqHit = span.hits.first(where: { $0.reading == colloq }) {
                // 短語中獨立成詞的單音節動詞／定語／名詞後綴（如「問 + 問題」「大 + 問題」），取口語白讀
                chosen = colloqHit
            } else if spanChars.count == 2, spanChars[0] == spanChars[1],
                      let colloq = Self.standaloneColloquialReading[spanChars[0]],
                      let redupHit = span.hits.first(where: { $0.reading == "\(colloq) \(colloq)" }) {
                // AA 式動詞重疊（如「問問 + 問題」中的「問問」），優先採用口語白讀重疊
                chosen = redupHit
            } else {
                let curatedSpanHits = span.hits.filter { Self.annotationSourceTier(for: $0.source) > 0 }
                chosen = curatedSpanHits.first ?? span.hits[0]
            }
            let disp = formatReading(chosen.reading, text: chosen.canonicalText, yinping: chosen.yinping)
            if !disp.isEmpty {
                segments.append(disp)
            }
        }

        let result = segments.joined(separator: " ")
        if wuAnnotationCache.count > 2048 { wuAnnotationCache.removeAll(keepingCapacity: true) }
        wuAnnotationCache[trimmed] = result
        return result
    }

    private func bestMandarinSentences(
        syllables: [String]
    ) throws -> [(text: String, traditional: String, pinyin: String, score: Int)] {
        let count = syllables.count
        guard count >= 2, count <= 8 else { return [] }
        let maxSpan = min(4, count)
        let beamSize = 2
        var best = Array(repeating: [MandarinPath](), count: count + 1)
        best[0] = [MandarinPath(score: 0, parts: [])]

        let domainClause = mandarinDomainSQLClause()
        let hasEnabledDomains = !_options.enabledDomains.isEmpty
        for i in 0..<count where !best[i].isEmpty {
            for k in 1...maxSpan where i + k <= count {
                let key = syllables[i..<(i + k)].joined()
                var items: [MandarinPart] = []
                try db.query(
                    "SELECT text, COALESCE(simp, text), pinyin, score, domain FROM mandarin WHERE replace(pinyin, ' ', '') = ? \(k == 1 ? "AND domain IS NULL" : domainClause) ORDER BY score DESC LIMIT ?",
                    [.text(key), .int(hasEnabledDomains && k >= 2 ? 8 : 2)]
                ) { row in
                    let t = row.string(0)
                    guard t.count == k else { return }
                    guard let sc = filterAndScoreMandarinDomain(score: row.int(3), domain: row.optionalString(4)) else { return }
                    items.append(MandarinPart(text: t, simp: row.string(1), pinyin: row.string(2), score: sc))
                }
                if hasEnabledDomains && k >= 2 && items.count > 1 {
                    items.sort { $0.score > $1.score }
                    if items.count > 2 { items = Array(items.prefix(2)) }
                }
                guard !items.isEmpty else { continue }
                for base in best[i] {
                    for item in items {
                        var bonus = k >= 2 ? 5_500 * (k - 1) : 0
                        if i == 0, Self.pronouns.contains(item.text) { bonus += 1_500 }
                        if let prev = base.parts.last {
                            if Self.pronouns.contains(prev.text), Self.transitivePredicates.contains(item.text) || Self.commonPredicates.contains(item.text) {
                                bonus += 2_800
                            }
                            if Self.transitivePredicates.contains(prev.text), Self.pronouns.contains(item.text) {
                                bonus += 3_200
                            }
                        }
                        let s = base.score + item.score - segmentPenalty + bonus
                        best[i + k].append(MandarinPath(score: s, parts: base.parts + [item]))
                    }
                }
                if best[i + k].count > beamSize {
                    best[i + k].sort { $0.score > $1.score }
                    best[i + k] = Array(best[i + k].prefix(beamSize))
                }
            }
        }

        let finals = best[count].filter { $0.parts.count >= 2 }
        guard !finals.isEmpty else { return [] }
        let script = _options.script
        return finals.prefix(2).map { path in
            (
                path.parts.map { script == .simplified ? $0.simp : $0.text }.joined(),
                path.parts.map(\.text).joined(),
                path.parts.map(\.pinyin).joined(separator: " "),
                path.score
            )
        }
    }

    /// 將單一預測模板套用用戶當前的正字法偏好（涵蓋所有虛詞設定與方位詞 `{laon}（上面）`）。
    func resolvePreferredFunctionWords(in word: String, opts: EngineOptions) -> String {
        let prefs = opts.effectivePreferredVariants
        func pref(_ tag: String, fallback: String) -> String {
            prefs[tag] ?? defaultWritingByTag[tag] ?? fallback
        }
        let prefLeqSingle = pref("{leq/laq}", fallback: "在")
        let prefLeqHe = pref("{leq he}", fallback: "扗許")
        let prefLeqKe = pref("{leq ke}", fallback: "扗居")
        let prefLeqLaq = pref("{leq laq}", fallback: "垃拉")
        let prefLeqLaon = pref("{leq laon}", fallback: "扗丄")
        let prefGeq = pref("{geq}", fallback: "箇")
        let prefE = pref("{e}", fallback: "埃")
        let prefGhaLi = pref("{gha li}", fallback: "何裏")
        let prefTaq = pref("{taeq}", fallback: "𡍲")
        let prefLaon = prefs["{laon}（上面）"] ?? prefs["{laon}"] ?? defaultWritingByTag["{laon}（上面）"] ?? defaultWritingByTag["{laon}"] ?? "丄"
        let prefClf = pref("{gheq}（量詞）", fallback: "個")
        let prefPoss = prefs["{gheq}（所屬）"] ?? prefs["{gheq}"] ?? defaultWritingByTag["{gheq}（所屬）"] ?? "个"
        let prefVaq = pref("{va}", fallback: "伐")
        let prefLau = pref("{lau}", fallback: "咾")
        let prefMeq = pref("{meq}", fallback: "末")
        let prefVeq = pref("{veq}", fallback: "弗")
        let prefViau = pref("{viau}", fallback: "覅")
        let prefMMeq = pref("{m meq}", fallback: "嘸沒")
        let prefNon = pref("{non}", fallback: "儂")
        let prefAqLa = pref("{aq la}", fallback: "阿拉")
        let prefNa = pref("{na}", fallback: "㑚")
        let prefYi = pref("{yi}", fallback: "伊")
        let prefPeq = pref("{peq}", fallback: "撥")

        var w = word
        if w.contains("{") {
            w = w
                .replacingOccurrences(of: "{leq/laq}", with: prefLeqSingle)
                .replacingOccurrences(of: "{leq he}", with: prefLeqHe)
                .replacingOccurrences(of: "{leq ke}", with: prefLeqKe)
                .replacingOccurrences(of: "{leq laq}", with: prefLeqLaq)
                .replacingOccurrences(of: "{leq laon}", with: prefLeqLaon)
                .replacingOccurrences(of: "{geq}", with: prefGeq)
                .replacingOccurrences(of: "{e}", with: prefE)
                .replacingOccurrences(of: "{gha li}", with: prefGhaLi)
                .replacingOccurrences(of: "{taeq}", with: prefTaq)
                .replacingOccurrences(of: "{laon}（上面）", with: prefLaon)
                .replacingOccurrences(of: "{laon shian}", with: prefLaon + "向")
                .replacingOccurrences(of: "{tsau laon}", with: "早" + prefLaon)
                .replacingOccurrences(of: "{tson laon}", with: "中" + prefLaon)
                .replacingOccurrences(of: "{laon}", with: prefLaon)
                .replacingOccurrences(of: "{gheq}（量詞）", with: prefClf)
                .replacingOccurrences(of: "{gheq}（所屬）", with: prefPoss)
                .replacingOccurrences(of: "{va}", with: prefVaq)
                .replacingOccurrences(of: "{lau}", with: prefLau)
                .replacingOccurrences(of: "{meq}", with: prefMeq)
                .replacingOccurrences(of: "{veq}", with: prefVeq)
                .replacingOccurrences(of: "{viau}", with: prefViau)
                .replacingOccurrences(of: "{m meq}", with: prefMMeq)
                .replacingOccurrences(of: "{non}", with: prefNon)
                .replacingOccurrences(of: "{aq la}", with: prefAqLa)
                .replacingOccurrences(of: "{na}", with: prefNa)
                .replacingOccurrences(of: "{yi}", with: prefYi)
                .replacingOccurrences(of: "{peq}", with: prefPeq)
        }

        switch w {
        case "對勿起", "對弗起": return "對\(prefVeq)起"
        case "勿客氣", "弗客氣": return "\(prefVeq)客氣"
        case "差勿多", "差弗多": return "差\(prefVeq)多"
        case "怪勿得", "怪弗得": return "怪\(prefVeq)得"
        case "勿曉得", "弗曉得": return "\(prefVeq)曉得"
        case "是勿是", "是弗是": return "是\(prefVeq)是"
        case "拎勿清", "拎弗清": return "拎\(prefVeq)清"
        case "謝謝儂", "謝謝𡢿": return "謝謝\(prefNon)"
        case "儂好", "𡢿好": return "\(prefNon)好"
        case "扗許", "勒海", "垃壗", "勒壗", "在許", "來海", "辣海": return prefLeqHe
        case "扗居", "勒該", "垃垓", "垃該", "在居", "扗該", "來該", "辣蓋": return prefLeqKe
        case "垃拉", "勒拉", "在扗", "辣辣": return prefLeqLaq
        case "扗丄", "勒浪", "拉浪", "來浪", "辣浪", "垃埌": return prefLeqLaon
        case "丄向", "浪向", "埌向", "上向": return prefLaon + "向"
        case "早丄", "早浪", "早埌": return "早" + prefLaon
        case "早丄向", "早浪向", "早埌向", "早上向": return "早" + prefLaon + "向"
        case "中丄", "中浪", "中埌": return "中" + prefLaon
        case "中丄向", "中浪向", "中埌向", "中上向": return "中" + prefLaon + "向"
        case "箇個", "搿個", "嗰個", "格個", "箇个", "搿个": return prefGeq + prefClf
        case "箇𡍲", "搿𡍲", "箇搭", "搿搭", "嗰搭", "格搭", "箇墶", "搿墶": return prefGeq + prefTaq
        case "箇歇", "搿歇", "嗰歇": return prefGeq + "歇"
        case "箇能", "搿能", "個能": return prefGeq + "能"
        case "箇面", "搿面", "嗰面", "格面": return prefGeq + "面"
        case "箇點", "搿點", "嗰點": return prefGeq + "點"
        case "箇眼", "搿眼": return prefGeq + "眼"
        case "箇種", "搿種", "嗰種", "格種": return prefGeq + "種"
        case "埃個", "哀個", "埃个", "哀个": return prefE + prefClf
        case "埃𡍲", "哀𡍲", "埃搭", "哀搭", "埃墶", "哀墶": return prefE + prefTaq
        case "埃能", "哀能": return prefE + "能"
        case "埃面", "哀面": return prefE + "面"
        case "埃點", "哀點": return prefE + "點"
        case "何裏", "阿里", "嚡裏", "阿裏": return prefGhaLi
        case "何裏𡍲", "阿里𡍲", "嚡裏𡍲", "何裏搭", "阿里搭", "嚡裏搭", "何裏墶", "阿里墶", "嚡裏墶": return prefGhaLi + prefTaq
        case "何裏個", "阿里個", "嚡裏個": return prefGhaLi + prefClf
        case "伊拉", "佢拉", "渠拉": return prefYi + "拉"
        case "伊個", "伊个": return prefYi + prefClf
        case "伊𡍲", "伊搭", "伊墶": return prefYi + prefTaq
        case "撥拉", "畀拉": return prefPeq + "拉"
        case "撥我", "畀我": return prefPeq + "我"
        case "撥儂", "畀儂", "撥𡢿", "畀𡢿": return prefPeq + prefNon
        case "撥伊", "畀伊", "撥佢", "畀佢", "撥渠", "畀渠": return prefPeq + prefYi
        case "弗", "勿": return prefVeq
        case "覅", "嫑": return prefViau
        case "嘸沒", "嘸末": return prefMMeq
        case "儂", "𡢿": return prefNon
        case "阿拉", "我拉": return prefAqLa
        case "㑚", "倷": return prefNa
        case "伊", "佢", "渠": return prefYi
        case "撥", "畀": return prefPeq
        case "伐", "𠲎": return prefVaq
        case "咾", "嘮": return prefLau
        case "末", "麼": return prefMeq
        case "𡍲", "墶": return prefTaq
        default: return w
        }
    }

}

extension NaviLexiconEngine.Entry {
    init(_ row: SQLiteDatabase.Row) {
        let text = row.string(0)
        self.init(
            text: text, simp: row.optionalString(1) ?? text, reading: row.string(2), score: row.int(3),
            gloss: row.optionalString(4), fwTag: row.optionalString(5),
            source: row.string(6), domain: row.optionalString(7),
            yinping: row.int(8)
        )
    }
}

/// 繁→簡最長匹配轉換（與 OpenCC MaxMatch 一致，表由建庫腳本導出）。
public struct ChineseConverter: Sendable {
    let table: [String: String]
    let invariant: Set<Character>
    let maxLength: Int

    public init(table: [String: String], invariant: Set<Character>) {
        self.table = table
        self.invariant = invariant
        self.maxLength = table.keys.map(\.count).max() ?? 1
    }

    public func toSimplified(_ text: String) -> String {
        let chars = Array(text)
        var out = ""
        var i = 0
        while i < chars.count {
            if invariant.contains(chars[i]) {
                out.append(chars[i]); i += 1; continue
            }
            var matched = false
            for len in stride(from: min(maxLength, chars.count - i), through: 1, by: -1) {
                if let v = table[String(chars[i..<i + len])] {
                    out += v; i += len; matched = true; break
                }
            }
            if !matched { out.append(chars[i]); i += 1 }
        }
        return out
    }
}

extension FunctionWordGroup {
    /// 從詞庫讀取所有虛詞，按 function_words.tsv 中的順序排列。
    public static func load(databaseURL: URL) -> [FunctionWordGroup] {
        guard let db = try? SQLiteDatabase(readOnly: databaseURL) else { return samples }
        var groups: [FunctionWordGroup] = []
        var index: [String: Int] = [:]
        try? db.query("SELECT tag, category, text FROM function_word ORDER BY ord") { row in
            let tag = row.string(0)
            if let i = index[tag] {
                groups[i].variants.append(row.string(2))
            } else {
                index[tag] = groups.count
                groups.append(FunctionWordGroup(id: tag, category: row.string(1), reading: tag, variants: [row.string(2)]))
            }
        }
        return groups.isEmpty ? samples : groups
    }
}
