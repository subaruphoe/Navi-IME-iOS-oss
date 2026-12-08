import Foundation

/// 字母鍵位排列。
public enum LetterLayout: String, CaseIterable, Identifiable, Sendable {
    case qwerty
    case dvorak
    case t9

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .qwerty: "QWERTY"
        case .dvorak: "Dvorak"
        case .t9: "九鍵"
        }
    }

    public func title(for script: ScriptOutput) -> String {
        NaviI18n.text(title, script: script)
    }
}

/// 「鼻介音簡打」與「鼻音省略」互斥與鎖定規則：任一項開啟時，另一項關閉並鎖定（錢拼無「鼻音省略」，故在錢拼下不鎖定「鼻介音簡打」）。
public enum NasalShorthandPolicy {
    public static func supportsPalatalNasal(scheme: RomanizationScheme) -> Bool {
        scheme != .qianNairong
    }

    public static func effectiveState(
        scheme: RomanizationScheme,
        storedNasalMedial: Bool,
        storedPalatalNasal: Bool
    ) -> (nasalMedial: Bool, palatalNasal: Bool) {
        guard supportsPalatalNasal(scheme: scheme) else {
            return (storedNasalMedial, false)
        }
        if storedNasalMedial {
            return (true, false)
        }
        if storedPalatalNasal {
            return (false, true)
        }
        return (false, false)
    }

    public static func canEditNasalMedial(
        scheme: RomanizationScheme,
        storedNasalMedial: Bool,
        storedPalatalNasal: Bool
    ) -> Bool {
        !effectiveState(
            scheme: scheme,
            storedNasalMedial: storedNasalMedial,
            storedPalatalNasal: storedPalatalNasal
        ).palatalNasal
    }

    public static func canEditPalatalNasal(
        scheme: RomanizationScheme,
        storedNasalMedial: Bool,
        storedPalatalNasal: Bool
    ) -> Bool {
        supportsPalatalNasal(scheme: scheme) && !effectiveState(
            scheme: scheme,
            storedNasalMedial: storedNasalMedial,
            storedPalatalNasal: storedPalatalNasal
        ).nasalMedial
    }
}

/// 輸出字形與 App 介面變體（`wuu-Hant` 繁體滬語 ／ `wuu-Hans` 簡體滬語）。
public enum ScriptOutput: String, CaseIterable, Identifiable, Sendable {
    case traditional
    case simplified

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .traditional: "繁體"
        case .simplified: "简体"
        }
    }

    public var localeIdentifier: String {
        switch self {
        case .traditional: "wuu-Hant"
        case .simplified: "wuu-Hans"
        }
    }
}

/// 主 App 圖標款式（對應系統桌面替換圖標與 App 內展示圖標）。
public enum NaviAppIcon: String, CaseIterable, Identifiable, Sendable {
    case genesis
    case seigaiha

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .genesis: "創世記"
        case .seigaiha: "青海波"
        }
    }

    public func title(for script: ScriptOutput) -> String {
        NaviI18n.text(title, script: script)
    }

    /// 傳入 `UIApplication.setAlternateIconName` 的圖標資產名稱（預設主圖標為 `nil`）。
    public var alternateIconName: String? {
        switch self {
        case .genesis: nil
        case .seigaiha: "AppIconSeigaiha"
        }
    }

    /// App 內預覽用的 Asset Catalog 圖片名稱。
    public var previewImageName: String {
        switch self {
        case .genesis: "OnboardingAppIcon"
        case .seigaiha: "SeigaihaAppIcon"
        }
    }

    public init(alternateIconName: String?) {
        switch alternateIconName {
        case "AppIconSeigaiha":
            self = .seigaiha
        default:
            self = .genesis
        }
    }

    public static func load(from defaults: UserDefaults = NaviSettingsStore.defaults) -> NaviAppIcon {
        guard let raw = defaults.string(forKey: NaviSettingsKey.appIcon),
              let icon = NaviAppIcon(rawValue: raw) else {
            return .genesis
        }
        return icon
    }
}

/// 拼音方案。Wugniu 為權威存儲，其餘方案由 `RomanizationConverter` 規則推導。
public enum RomanizationScheme: String, CaseIterable, Identifiable, Sendable {
    case wugniu
    case yahwe
    case qianNairong

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .wugniu: "吳語學堂拼音"
        case .yahwe: "吳語協會式"
        case .qianNairong: "錢乃榮方案"
        }
    }

    public func title(for script: ScriptOutput) -> String {
        NaviI18n.text(title, script: script)
    }

    /// 該方案原生的入聲韻尾（學堂 `-q`、協會 `-h`、錢拼 `-k`）。
    public var defaultCheckedToneCoda: CheckedToneCoda {
        switch self {
        case .wugniu: .q
        case .yahwe: .h
        case .qianNairong: .k
        }
    }
}

/// 入聲韻尾自選設定（跟牢方案 ／ `-q` ／ `-h` ／ `-k`）。
public enum CheckedToneCoda: String, CaseIterable, Identifiable, Sendable {
    case followScheme = "follow"
    case q = "q"
    case h = "h"
    case k = "k"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .followScheme: "跟牢方案"
        case .q: "-q"
        case .h: "-h"
        case .k: "-k"
        }
    }

    public func title(for script: ScriptOutput) -> String {
        NaviI18n.text(title, script: script)
    }

    /// 對應的單一尾音字母（`.followScheme` 時為 `nil`）。
    public var codaLetter: Character? {
        switch self {
        case .followScheme: nil
        case .q: "q"
        case .h: "h"
        case .k: "k"
        }
    }

    /// 根據當前方案解析實際生效的入聲韻尾（保證必為 `.q`、`.h` 或 `.k`）。
    public func effective(for scheme: RomanizationScheme) -> CheckedToneCoda {
        switch self {
        case .followScheme:
            scheme.defaultCheckedToneCoda
        case .q, .h, .k:
            self
        }
    }

    /// 根據當前方案正規化 UI 選取項：若自選韻尾與當前方案原生韻尾相同，歸一為 `.followScheme`。
    public func normalizedSelection(for scheme: RomanizationScheme) -> CheckedToneCoda {
        self == scheme.defaultCheckedToneCoda ? .followScheme : self
    }

    /// 依當前方案動態提供「跟牢方案」以及另外兩個非當前方案預設的韻尾選項。
    public static func availableOptions(for scheme: RomanizationScheme) -> [CheckedToneCoda] {
        let native = scheme.defaultCheckedToneCoda
        let others = [CheckedToneCoda.q, .h, .k].filter { $0 != native }
        return [.followScheme] + others
    }

    public static func load(from defaults: UserDefaults = NaviSettingsStore.defaults) -> CheckedToneCoda {
        guard let raw = defaults.string(forKey: NaviSettingsKey.checkedToneCoda),
              let coda = CheckedToneCoda(rawValue: raw) else {
            return .followScheme
        }
        return coda
    }
}

/// 專業領域下載型拓展詞庫包（藥品、宗教、人名、電腦、科技、商業、法律、語言學、網絡熱詞）。
public enum LexiconDomain: String, CaseIterable, Identifiable, Sendable {
    case medicine = "medicine"
    case religion = "religion"
    case names = "names"
    case computing = "computing"
    case scienceTech = "science_tech"
    case business = "business"
    case law = "law"
    case linguistics = "linguistics"
    case slang = "slang"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .medicine: "藥品"
        case .religion: "宗教"
        case .names: "人名"
        case .computing: "電腦"
        case .scienceTech: "科技"
        case .business: "商業"
        case .law: "法律"
        case .linguistics: "語言學"
        case .slang: "網絡熱詞"
        }
    }

    public func title(for script: ScriptOutput) -> String {
        NaviI18n.text(title, script: script)
    }

    public var subtitle: String {
        switch self {
        case .medicine: "中西藥名、抗生素、慢病藥、靶向藥搭常用醫療術語。"
        case .religion: "佛教、基督宗教、猶太教、道教、伊斯蘭教搭傳統術數詞彙。"
        case .names: "古今歷史名人、學者、作家搭上海文化人物。"
        case .computing: "軟硬體、寫程序、網路、系統搭資料庫。"
        case .scienceTech: "人工智能、半導體、航太、理化生醫搭現代工程。"
        case .business: "金融、財經、貿易、會計、投資搭企業管理。"
        case .law: "民商法、刑法、打官司、法條術語搭司法實務。"
        case .linguistics: "語音、音系、漢語音韻、方言調查搭句法語義術語。"
        case .slang: "網路流行語、衝浪熱梗、職場黑話搭二次元詞彙。"
        }
    }

    public func subtitle(for script: ScriptOutput) -> String {
        NaviI18n.text(subtitle, script: script)
    }

    public var systemImage: String {
        switch self {
        case .medicine: "pills"
        case .religion: "sparkles"
        case .names: "person.2"
        case .computing: "desktopcomputer"
        case .scienceTech: "atom"
        case .business: "chart.line.uptrend.xyaxis"
        case .law: "scalemass"
        case .linguistics: "character.phonetic"
        case .slang: "flame"
        }
    }

    public var estimatedEntryCount: Int {
        switch self {
        case .medicine: 4_423
        case .religion: 2_614
        case .names: 5_131
        case .computing: 5_210
        case .scienceTech: 1_484
        case .business: 4_529
        case .law: 5_900
        case .linguistics: 1_444
        case .slang: 695
        }
    }

    public var estimatedBytes: Int {
        switch self {
        case .medicine: 706_059
        case .religion: 409_809
        case .names: 759_252
        case .computing: 883_577
        case .scienceTech: 258_833
        case .business: 717_326
        case .law: 1_089_396
        case .linguistics: 221_939
        case .slang: 103_620
        }
    }

    public static let keyPrefix = "navi.domain."
    public var settingsKey: String { Self.keyPrefix + rawValue }
    public var downloadedKey: String { Self.keyPrefix + "downloaded." + rawValue }
    public var countKey: String { Self.keyPrefix + "count." + rawValue }
    public var bytesKey: String { Self.keyPrefix + "bytes." + rawValue }
    public var versionKey: String { Self.keyPrefix + "version." + rawValue }

    public static func loadEnabled(from defaults: UserDefaults = NaviSettingsStore.defaults) -> Set<LexiconDomain> {
        var out = Set<LexiconDomain>()
        for domain in Self.allCases {
            if defaults.bool(forKey: domain.settingsKey),
               DomainPackManager.isDownloaded(domain, defaults: defaults) {
                out.insert(domain)
            }
        }
        return out
    }
}

/// 虛詞的一個「說法」（同一讀音）及其各種寫法，用戶可選偏好寫法。
/// 同一意義類別下可以有多個不同說法，例如「這」有 geq 和 diq，它們各自有自己的寫法。
/// 正式數據來自詞庫 `variant` 表（Data/extra/variant_groups.tsv）；`samples` 只作離線後備。
public struct FunctionWordGroup: Identifiable, Hashable, Sendable {
    public var id: String
    /// 意義類別，例如「這（近指）」。
    public var category: String
    public var reading: String
    public var variants: [String]

    public init(id: String, category: String, reading: String, variants: [String]) {
        self.id = id
        self.category = category
        self.reading = reading
        self.variants = variants
    }

    public static let keyPrefix = "navi.variant."
    public var settingsKey: String { Self.keyPrefix + id }

    /// 改過名的虛詞標記（舊 → 新）：{taq} 改按本音寫 {taeq}（八百弗分時顯示仍爲 taq），{vaq} 改 {va}。
    public static let renamedTags: [String: String] = ["{taq}": "{taeq}", "{vaq}": "{va}"]

    /// 把舊標記下存的寫法搬到新標記（新標記已有值則不覆蓋），再刪舊鍵。可重複呼叫。
    public static func migrateRenamedTags(in defaults: UserDefaults) {
        for (old, new) in renamedTags {
            let oldKey = keyPrefix + old
            guard let value = defaults.string(forKey: oldKey) else { continue }
            if defaults.string(forKey: keyPrefix + new) == nil {
                defaults.set(value, forKey: keyPrefix + new)
            }
            defaults.removeObject(forKey: oldKey)
        }
    }

    public static let samples: [FunctionWordGroup] = [
        .init(id: "{leq he}", category: "在（處所／進行）", reading: "{leq he}", variants: ["扗許", "勒海", "垃𡋤", "垃壗"]),
        .init(id: "{leq ke}", category: "在（處所／進行）", reading: "{leq ke}", variants: ["扗居", "勒該", "垃垓"]),
        .init(id: "{veq}", category: "否定", reading: "{veq}", variants: ["弗", "勿"]),
    ]
}

/// 口音預設（已移除老派口音；詞庫以中派口音為基底，預設採用新派口音配置）。
public enum AccentPreset: String, CaseIterable, Identifiable, Sendable {
    case newStyle
    case middleStyle
    case custom

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .newStyle: "新派口音"
        case .middleStyle: "中派口音"
        case .custom: "自訂"
        }
    }

    public func title(for script: ScriptOutput) -> String {
        NaviI18n.text(title, script: script)
    }
}

/// 口音細項設定。預設為新派口音配置（所有噝音 -yu 併入 -y、-ae 併入 -e，濁音一律寫 zi-）。
public struct AccentOptions: Equatable, Sendable {
    // 中派口音合流（新派、中派預設開啟）
    /// 衣煙弗分：-ie 與 -i 合併（如「煙 ie」＝「衣 i」、「天 thie」＝「梯 thi」）。
    public var mergesIeI: Bool
    /// 八百弗分（-aeq -aq / 協會 -aeh -ah）：前後短入聲合併（如「八 paeq」＝「百 paq」）。
    public var mergesAehAh: Bool
    // 新派口音合流（新派預設開啟，中派關閉）
    /// 打黨弗分（-aon -an）：前後鼻音合併（如「黨 taon」⇄「打 tan」）。
    public var mergesAonAn: Bool
    /// 約一弗分：-iaq 可用 -iq 輸入，保留原來的 -iaq 拼法。
    public var mergesIaqIq: Bool
    /// -iuh -ioh 弗分（學堂 -iuq -ioq）：撮口與合口入聲合併（如「肉 gnioq」⇄「玉 gniuq」、「菊 ciuq/cioq」）。
    public var mergesIuhIoh: Bool
    /// -ah -eh 弗分（學堂 -aq -eq）：前後入聲合併（如「白 baq」⇄「拔 beq」）。
    public var mergesAhEh: Bool
    /// zi- ji- 弗分：濁擦音與濁塞擦音合併（如「齊 zi」⇄「奇 ji」）。屬性名沿用舊稱以保持設定鍵相容。
    public var mergesZhiJi: Bool
    /// 弗分宛安（-uoe -oe）：合口與開口半開圓唇韻合併（如「宛 uoe」⇄「安 oe」、「官 kuoe」⇄「干 koe」、「完 woe」⇄「汗 ghoe」）。
    public var mergesUoeOe: Bool
    /// 來蘭弗分（-ae -e）：老派 -ae 也可用 -e 輸入（如「蘭 lae」打 le）。新派、中派皆開。
    public var mergesAeE: Bool
    /// 司書弗分（-yu -y）：老派噝音 -yu 也可用 -y 輸入（如「書 syu」打 sy）。新派、中派皆開。
    public var mergesYuY: Bool

    // 連讀弱化與方言擴展（預設關閉）
    /// 國骨弗分（-ueq -oq）：合口入聲 -ueq 與 -oq 混淆合併（如「國 kueq/koq」、「骨 kueq/koq」）。
    public var mergesUeqOq: Bool
    /// 地上／衣裳 zaon 讀 laon（derive/^zaon$/laon/）。
    public var mergesZaonLaon: Bool
    /// 謝謝／好像 zia 讀 ya（derive/^zi(?=a)/y/）。
    public var mergesZiaYa: Bool
    /// 蘇州口音：擦音後具蘇滬分歧之字（提取自 wugniu_suwu）允許將 -oe 打作 -e（如「歲 se」「最 tse」「脆 tshe」），不影響「酸」「算」「鑽」等字。
    public var suzhouOeE: Bool
    /// 脣音容錯：vu／wu 互通，vi 可用 we 輸入；wi 及其他 v-／w- 音節不變。
    public var labialVW: Bool
    /// 錢拼容錯：ou 允許用 au 輸入，-ao / -iao 也可用 -au / -iau 輸入（預設關閉）。
    public var qianOuAu: Bool
    /// 錢拼容錯：濁擦音 sh- 可用 z- 輸入（預設關閉）。
    public var qianShZ: Bool
    /// 錢拼容錯：濁脣齒音 fh- 可用 v- 輸入（預設開啟）。
    public var qianVFh: Bool

    public init(
        mergesIeI: Bool = true,
        mergesAehAh: Bool = true,
        mergesAonAn: Bool = true,
        mergesIuhIoh: Bool = true,
        mergesIaqIq: Bool = true,
        mergesAhEh: Bool = true,
        mergesZhiJi: Bool = true,
        mergesUoeOe: Bool = true,
        mergesAeE: Bool = true,
        mergesYuY: Bool = true,
        mergesUeqOq: Bool = false,
        mergesZaonLaon: Bool = false,
        mergesZiaYa: Bool = false,
        suzhouOeE: Bool = false,
        labialVW: Bool = false,
        qianOuAu: Bool = false,
        qianShZ: Bool = false,
        qianVFh: Bool = true
    ) {
        self.mergesIeI = mergesIeI
        self.mergesAehAh = mergesAehAh
        self.mergesAonAn = mergesAonAn
        self.mergesIuhIoh = mergesIuhIoh
        self.mergesIaqIq = mergesIaqIq
        self.mergesAhEh = mergesAhEh
        self.mergesZhiJi = mergesZhiJi
        self.mergesUoeOe = mergesUoeOe
        self.mergesAeE = mergesAeE
        self.mergesYuY = mergesYuY
        self.mergesUeqOq = mergesUeqOq
        self.mergesZaonLaon = mergesZaonLaon
        self.mergesZiaYa = mergesZiaYa
        self.suzhouOeE = suzhouOeE
        self.labialVW = labialVW
        self.qianOuAu = qianOuAu
        self.qianShZ = qianShZ
        self.qianVFh = qianVFh
    }

    public static let newStyle = AccentOptions()

    public static let middleStyle = AccentOptions(
        mergesIeI: true, mergesAehAh: true, mergesAonAn: false,
        mergesIuhIoh: false, mergesIaqIq: false, mergesAhEh: false, mergesZhiJi: false, mergesUoeOe: false
    )

    public var preset: AccentPreset {
        var copy = self
        copy.mergesUeqOq = false
        copy.mergesZaonLaon = false
        copy.mergesZiaYa = false
        copy.suzhouOeE = false
        copy.labialVW = false
        copy.qianOuAu = false
        copy.qianShZ = false
        copy.qianVFh = true
        if copy == .newStyle { return .newStyle }
        if copy == .middleStyle { return .middleStyle }
        return .custom
    }

    public mutating func apply(_ preset: AccentPreset) {
        let target: AccentOptions
        switch preset {
        case .newStyle: target = .newStyle
        case .middleStyle: target = .middleStyle
        case .custom: return
        }
        mergesIeI = target.mergesIeI
        mergesAehAh = target.mergesAehAh
        mergesAonAn = target.mergesAonAn
        mergesIuhIoh = target.mergesIuhIoh
        mergesIaqIq = target.mergesIaqIq
        mergesAhEh = target.mergesAhEh
        mergesZhiJi = target.mergesZhiJi
        mergesUoeOe = target.mergesUoeOe
        mergesAeE = target.mergesAeE
        mergesYuY = target.mergesYuY
    }

    public static func load(from defaults: UserDefaults = NaviSettingsStore.defaults) -> AccentOptions {
        func bool(_ key: String, default def: Bool) -> Bool {
            defaults.object(forKey: key) != nil ? defaults.bool(forKey: key) : def
        }
        return AccentOptions(
            mergesIeI: bool(NaviSettingsKey.accentIeI, default: true),
            mergesAehAh: bool(NaviSettingsKey.accentAehAh, default: true),
            mergesAonAn: bool(NaviSettingsKey.accentAonAn, default: true),
            mergesIuhIoh: bool(NaviSettingsKey.accentIuhIoh, default: true),
            // 舊版沒有此鍵：只有原本四項新派合流都開啟才沿用新派預設；中派及自訂不擅自開啟。
            mergesIaqIq: bool(NaviSettingsKey.accentIaqIq, default:
                bool(NaviSettingsKey.accentIuhIoh, default: true)
                && bool(NaviSettingsKey.accentAhEh, default: true)
                && bool(NaviSettingsKey.accentZhiJi, default: true)
                && bool(NaviSettingsKey.accentUoeOe, default: true)),
            mergesAhEh: bool(NaviSettingsKey.accentAhEh, default: true),
            mergesZhiJi: bool(NaviSettingsKey.accentZhiJi, default: true),
            mergesUoeOe: bool(NaviSettingsKey.accentUoeOe, default: true),
            mergesAeE: bool(NaviSettingsKey.accentAeE, default: true),
            mergesYuY: bool(NaviSettingsKey.accentYuY, default: true),
            mergesUeqOq: bool(NaviSettingsKey.accentUeqOq, default: false),
            mergesZaonLaon: bool(NaviSettingsKey.accentZaonLaon, default: false),
            mergesZiaYa: bool(NaviSettingsKey.accentZiaYa, default: false),
            suzhouOeE: defaults.object(forKey: NaviSettingsKey.accentSuzhouOeE) != nil
                ? defaults.bool(forKey: NaviSettingsKey.accentSuzhouOeE)
                : bool(NaviSettingsKey.accentNingboOeE, default: false),
            labialVW: bool(NaviSettingsKey.accentLabialVW, default: false),
            qianOuAu: bool(NaviSettingsKey.qianOuAu, default: false),
            qianShZ: bool(NaviSettingsKey.qianShZ, default: false),
            qianVFh: bool(NaviSettingsKey.qianVFh, default: true)
        )
    }
}

/// App 與鍵盤擴展共享的設定鍵（存於 App Group UserDefaults）。
public enum NaviSettingsKey {
    public static let script = "navi.script"
    /// App 與鍵盤擴展自身 UI 文案的介面字形（`traditional` = `wuu-Hant` ／ `simplified` = `wuu-Hans`），與打字「輸出字形」`script` 完全脫鉤。
    public static let appScript = "navi.appScript"
    /// 主 App 圖標款式（`genesis` 創世記 ／ `seigaiha` 青海波，預設 `genesis`）。
    public static let appIcon = "navi.appIcon"
    public static let hasCompletedOnboarding = "navi.hasCompletedOnboarding"
    /// 新版分步引導頁版本號（>= 2 代表已看過新版 Onboarding；舊版 TestFlight 用戶升級後為 0，會自動顯示一次新版引導頁）。
    public static let onboardingCompletedVersion = "navi.onboardingCompletedVersion"
    public static let currentOnboardingVersion = 2
    /// 此版新增的拼音介紹獨立版本，不強迫舊用戶重做鍵盤安裝引導。
    public static let romanizationIntroCompletedVersion = "navi.romanizationIntroCompletedVersion"
    public static let currentRomanizationIntroVersion = 2
    public static let scheme = "navi.scheme"
    public static let mandarinPinyin = "navi.mandarinPinyin"
    /// 普通話模式下候選字下方附註上海話讀音（預設關閉）。
    public static let mandarinShowWuReading = "navi.mandarinShowWuReading"
    public static let inlinePreedit = "navi.inlinePreedit"
    public static let longPressReturnForNewline = "navi.longPressReturnForNewline"
    public static let keyCallouts = "navi.keyCallouts"
    public static let keyboardSkin = "navi.keyboardSkin"
    public static let letterLayout = "navi.letterLayout"
    /// 增強糾錯（開啟後啟用交界無形動態寬容區與多詞音節格動態糾錯／分詞，預設開啟）。
    public static let enhancedTypoCorrection = "navi.enhancedTypoCorrection"
    /// 聲調撳鈕（開啟後在空白鍵右側顯示與字母鍵同寬的「´」陰平標記鍵，預設關閉）。
    public static let toneKeyEnabled = "navi.toneKeyEnabled"
    /// 強制打聲調（僅在「聲調撳鈕」開啟時生效：開啟後陰平 1 調字詞必須按「´」標註，預設關閉）。
    public static let strictToneInput = "navi.strictToneInput"
    public static let haptics = "navi.haptics"
    public static let hapticIntensity = "navi.hapticIntensity"
    public static let keySound = "navi.keySound"
    public static let keySoundVolume = "navi.keySoundVolume"
    /// 分尖團（預設為 false，即默認不分尖團）。
    public static let distinguishesTsiedoe = "navi.distinguishesTsiedoe"
    /// 擦音簡打（學堂／協會：ts 打 tz、tsh 打 ts，預設關閉）。
    public static let affricateShorthand = "navi.affricateShorthand"
    /// 鼻介音簡打（學堂 gnan、協會 nyan 省略 -i-，同時保留 gnian/nyian 全拼；錢拼 nyuoe 允許打 nyoe 省略 -u-，預設開啟）。
    public static let nasalMedialShorthand = "navi.nasalMedialShorthand"
    /// 鼻音省略（學堂 gni-／協會 nyi- 允許簡打為 ni-，開啟後不再將 gn/ny 視為獨立單打輔音，預設關閉）。
    public static let palatalNasalShorthand = "navi.palatalNasalShorthand"
    /// 入聲韻尾自選（`follow` / `q` / `h` / `k`，預設 `follow` 跟牢方案）。
    public static let checkedToneCoda = "navi.checkedToneCoda"
    /// 錢拼容錯：ou 搭 au 容錯（預設關閉）。
    public static let qianOuAu = "navi.qian.ou_au"
    /// 錢拼容錯：sh 搭 z 容錯（預設關閉）。
    public static let qianShZ = "navi.qian.sh_z"
    /// 錢拼容錯：fh 搭 v 容錯（預設開啟）。
    public static let qianVFh = "navi.qian.v_fh"
    public static let fuzzyMatching = "navi.fuzzyMatching"

    // 口音細項設定鍵
    public static let accentIeI = "navi.accent.ie_i"
    public static let accentAehAh = "navi.accent.aeh_ah"
    public static let accentAonAn = "navi.accent.aon_an"
    public static let accentIaqIq = "navi.accent.iaq_iq"
    public static let accentIuhIoh = "navi.accent.iuh_ioh"
    public static let accentAhEh = "navi.accent.ah_eh"
    public static let accentZhiJi = "navi.accent.zhi_ji"
    public static let accentUoeOe = "navi.accent.uoe_oe"
    public static let accentUeqOq = "navi.accent.ueq_oq"
    public static let accentZaonLaon = "navi.accent.zaon_laon"
    public static let accentZiaYa = "navi.accent.zia_ya"
    public static let accentSuzhouOeE = "navi.accent.suzhou_oe_e"
    /// 舊「寧波口音」設定鍵（僅供升級遷移讀取至 `accentSuzhouOeE`）。
    public static let accentNingboOeE = "navi.accent.ningbo_oe_e"
    public static let accentAeE = "navi.accent.ae_e"
    public static let accentYuY = "navi.accent.yu_y"
    public static let accentLabialVW = "navi.accent.labial_v_w"
    public static let domainRemoteBaseURL = "navi.domain.remoteBaseURL"

    // 端側增強語音輸入（Qwen3-ASR 本地 WebGPU ＋ 大面積指腹按壓）設定鍵
    public static let voiceInputEnabled = "navi.voice.enabled"
    public static let voiceTouchRadiusThreshold = "navi.voice.touchRadiusThreshold"
    public static let voiceHoldDelayMs = "navi.voice.holdDelayMs"
    public static let voiceRemoteModelBaseURL = "navi.voice.remoteModelBaseURL"
    public static let voiceModelInstalledFlag = "navi.voice.modelInstalled"

    // 打字記憶、剪貼簿與 iCloud 雲端備份設定鍵
    public static let userMemoryCounter = "navi.userMemory.counter"
    public static let clipboardCounter = "navi.clipboard.counter"
    public static let iCloudAutoBackup = "navi.memory.iCloudAutoBackup"
    public static let lastICloudBackupTimestamp = "navi.memory.lastICloudBackupTimestamp"
    public static let lastICloudBackupWordCount = "navi.memory.lastICloudBackupWordCount"
    public static let lastICloudBackupBigramCount = "navi.memory.lastICloudBackupBigramCount"
    public static let lastICloudBackupRevision = "navi.memory.lastICloudBackupRevision"
}

public enum NaviSettingsStore {
    /// 需與 App 及鍵盤擴展的 entitlements 一致。
    public static let appGroupIdentifier = "group.org.noadiah.navi.open"
    /// 雲端容器識別碼（開源版預設僅使用本地 App Group 與 JSON 檔案導入／導出，免除免費開發者帳號無法簽署 iCloud 權限的限制）。
    public static let iCloudContainerIdentifier = "iCloud.org.noadiah.navi.open"

    nonisolated(unsafe) public static let defaults: UserDefaults =
        UserDefaults(suiteName: appGroupIdentifier) ?? .standard
}
