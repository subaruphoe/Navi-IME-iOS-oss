import Foundation
import NaviCore
import Observation
import SwiftUI

#if canImport(AudioToolbox)
import AudioToolbox
#endif
#if canImport(UIKit)
import UIKit
#endif

/// 回車鍵語義類型（對齊 `UIReturnKeyType`，決定圖標與是否顯示系統藍底）。
public enum ReturnKeyKind: Hashable, Sendable {
    case `default`
    case go
    case search
    case join
    case next
    case route
    case send
    case done
    case `continue`
    case emergencyCall

    public var symbolName: String {
        switch self {
        case .search:
            "magnifyingglass"
        case .go, .next, .continue, .join, .route:
            "arrow.right"
        case .send:
            "arrow.up"
        case .done:
            "checkmark"
        case .emergencyCall:
            "phone.fill"
        case .default:
            "return.left"
        }
    }

    public var isProminent: Bool {
        self != .default
    }

    public var titleKey: String {
        switch self {
        case .search: "搜尋"
        case .go: "前往"
        case .send: "傳送"
        case .done: "完成"
        case .next: "下一個"
        case .continue: "繼續"
        case .join: "加入"
        case .route: "路線"
        case .emergencyCall: "確認"
        case .default: "換行"
        }
    }

    #if canImport(UIKit)
    public init(returnKeyType: UIReturnKeyType) {
        switch returnKeyType {
        case .go: self = .go
        case .google, .search, .yahoo: self = .search
        case .join: self = .join
        case .next: self = .next
        case .route: self = .route
        case .send: self = .send
        case .done: self = .done
        case .continue: self = .continue
        case .emergencyCall: self = .emergencyCall
        case .default: self = .default
        @unknown default: self = .default
        }
    }
    #endif
}

/// 按鍵回饋（觸覺／聲音）。
@MainActor
public protocol KeyFeedback {
    func keyDown(_ action: KeyAction)
    func keyRepeat(_ action: KeyAction)
    /// 點選候選詞／詞典詞條／剪貼簿內容上屏（輕脆點觸震動＋清脆 1104 點擊音）。
    func candidateSelected()
    /// 展開面板、切換工具列／繁簡／關閉彈窗等輕量 UI 點擊。
    func uiTap()
    /// 空白鍵觸控板進入或左右滑動移標（純無聲精密刻度震動，不播按鍵音）。
    func cursorMoved()
    /// 長按二級選單彈出（只震動，不發聲）。
    func secondaryMenuOpened()
    /// 長按二級選單換選（只震動，不發聲）。
    func secondaryMenuSelectionChanged()
}

public extension KeyFeedback {
    func keyRepeat(_ action: KeyAction) {
        keyDown(action)
    }
    func candidateSelected() {
        keyDown(.character(""))
    }
    func uiTap() {
        keyDown(.space)
    }
    func cursorMoved() {}
    func secondaryMenuOpened() {}
    func secondaryMenuSelectionChanged() {}
}

public struct SilentKeyFeedback: KeyFeedback {
    public init() {}
    public func keyDown(_ action: KeyAction) {}
    public func keyRepeat(_ action: KeyAction) {}
    public func candidateSelected() {}
    public func uiTap() {}
    public func cursorMoved() {}
}

/// 震動回饋強度檔位（對齊倉輸入法 Hamster `HapticIntensity` / `StandardHapticFeedbackEngine`）。
public enum HapticIntensity: Int, CaseIterable, Sendable {
    /// 超輕：`UISelectionFeedbackGenerator.selectionChanged()`
    case softImpact = 0
    /// 輕：`UIImpactFeedbackGenerator(style: .light).impactOccurred()`
    case lightImpact = 1
    /// 預設：`UIImpactFeedbackGenerator(style: .rigid).impactOccurred()`
    case rigidImpact = 2
    /// 較強：`UIImpactFeedbackGenerator(style: .medium).impactOccurred()`
    case mediumImpact = 3
    /// 強：`UIImpactFeedbackGenerator(style: .heavy).impactOccurred()`
    case heavyImpact = 4

    /// 由設定滑桿值（`0.0...1.0`，預設 `0.50`）映射至對應檔位。
    public static func from(sliderValue: Double) -> HapticIntensity {
        switch sliderValue {
        case ..<0.15: return .softImpact
        case ..<0.38: return .lightImpact
        case ..<0.63: return .rigidImpact
        case ..<0.88: return .mediumImpact
        default: return .heavyImpact
        }
    }

    /// 計算雙指極速連擊時的瞬態阻尼係數：
    /// - 常速打字（間隔 `>= 85ms`）：維持 `1.0` 完整清脆力道；
    /// - 中高速連擊（`45ms..<85ms`）：於 `0.78...1.0` 間線性平滑收斂；
    /// - 雙指爆發重疊（`<= 45ms`）：收斂至 `0.78`，消除線性馬達餘振疊加造成的指尖發麻與機殼共振。
    public static func rapidFireDampingFactor(interval: TimeInterval) -> CGFloat {
        guard interval >= 0 else { return 1.0 }
        if interval >= 0.085 { return 1.0 }
        if interval <= 0.045 { return 0.78 }
        let t = CGFloat((interval - 0.045) / 0.040)
        return 0.78 + 0.22 * t
    }
}

#if canImport(UIKit)
/// 獨立 `userInteractive` 系統按鍵音派發器：
/// 將 `AudioServicesPlaySystemSound` 跨進程 IPC 移出主線程 `touchesBegan` 關鍵路徑（消除首鍵音訊冷喚醒或藍牙耳機連線時的 10–30ms 主線程停頓），
/// 並在音訊服務繁忙或雙指同毫秒同時觸地（`< 12ms`）時自動防堆積合併，確保按鍵音永遠緊貼當下指尖、絕不延遲追趕。
private final class SystemKeySoundDispatcher: @unchecked Sendable {
    static let shared = SystemKeySoundDispatcher()

    private let queue = DispatchQueue(label: "org.noadiah.navi.open.keyaudio", qos: .userInteractive)
    private let lock = NSLock()
    private var isPlayingIPC = false
    private var lastDispatchedUptime: TimeInterval = 0
    private var lastSoundID: UInt32 = 0

    func warmUp() {
        queue.async {}
    }

    func play(soundID: UInt32) {
        let now = ProcessInfo.processInfo.systemUptime
        let shouldEnqueue = lock.withLock { () -> Bool in
            // 前一次跨進程呼叫尚未返回（如藍牙音訊握手）或同音色極短同毫秒重疊時跳過，防止音效排隊馬後炮
            if isPlayingIPC { return false }
            if soundID == lastSoundID, now - lastDispatchedUptime < 0.012 { return false }
            isPlayingIPC = true
            lastDispatchedUptime = now
            lastSoundID = soundID
            return true
        }
        guard shouldEnqueue else { return }
        queue.async { [self] in
            #if canImport(AudioToolbox)
            AudioServicesPlaySystemSound(SystemSoundID(soundID))
            #endif
            lock.withLock {
                isPlayingIPC = false
            }
        }
    }
}

/// 系統觸覺與按鍵音回饋：
/// - 採用現代短脈衝線性馬達波形（`.soft` / `.rigid` / `.heavy`）搭配按鍵微動態與語義分級（選詞輕點觸＋`1104` 清脆音、滑動移標純無聲刻度）；
/// - 內建雙指極速連擊動態阻尼（`< 85ms` 瞬態微衰減），防止 Taptic Engine 線性振子餘振疊加發悶；
/// - 按鍵音經獨立 `userInteractive` 佇列非同步播放，主線程零 IPC 等待。
@MainActor
public final class HapticKeyFeedback: KeyFeedback {
    public static let shared = HapticKeyFeedback()

    private let softGenerator = UIImpactFeedbackGenerator(style: .soft)
    private let rigidImpactGenerator = UIImpactFeedbackGenerator(style: .rigid)
    private let heavyImpactGenerator = UIImpactFeedbackGenerator(style: .heavy)
    private let selectionGenerator = UISelectionFeedbackGenerator()

    @ObservationIgnored private var isReloadScheduled = false
    @ObservationIgnored private var lastHapticUptime: TimeInterval = 0

    public init() {
        reloadSettings()
        prepare()
        // 注意：切勿使用 queue: .main 註冊 UserDefaults.didChangeNotification，否則 Foundation 會以 waitUntilFinished: YES
        // 阻塞背景存檔執行緒（如 UserMemoryStore.saveQueue）等待主線程，引發跨佇列死鎖。
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: nil) { _ in
            DispatchQueue.main.async {
                let shared = HapticKeyFeedback.shared
                guard !shared.isReloadScheduled else { return }
                shared.isReloadScheduled = true
                DispatchQueue.main.async {
                    shared.isReloadScheduled = false
                    shared.reloadSettings()
                }
            }
        }
    }

    /// 快取的回饋設定：每次敲擊不再讀 App Group UserDefaults（鍵盤出現時由宿主調用 `reloadSettings()` 刷新）。
    private var hapticsOn = true
    private var hapticIntensity: HapticIntensity = .rigidImpact
    private var soundOn = true

    public func reloadSettings() {
        let defaults = NaviSettingsStore.defaults
        hapticsOn = defaults.object(forKey: NaviSettingsKey.haptics) as? Bool ?? true
        let rawIntensity = defaults.object(forKey: NaviSettingsKey.hapticIntensity) as? Double ?? 0.50
        hapticIntensity = HapticIntensity.from(sliderValue: rawIntensity)
        soundOn = defaults.object(forKey: NaviSettingsKey.keySound) as? Bool ?? true
    }

    /// 讓 Taptic Engine 與音訊工作執行緒保持就緒：僅預熱當前檔位實際使用的單一 Generator，避免每次敲鍵發送多餘 IPC。
    public func prepare() {
        if soundOn {
            SystemKeySoundDispatcher.shared.warmUp()
        }
        guard hapticsOn else { return }
        switch hapticIntensity {
        case .softImpact:
            softGenerator.prepare()
        case .lightImpact, .rigidImpact, .mediumImpact:
            rigidImpactGenerator.prepare()
        case .heavyImpact:
            heavyImpactGenerator.prepare()
        }
    }

    public func keyDown(_ action: KeyAction) {
        if hapticsOn {
            trigger(hapticIntensity, for: action)
        }
        if soundOn {
            playSystemKeyClick(for: action)
        }
    }

    public func keyRepeat(_ action: KeyAction) {
        if hapticsOn {
            selectionGenerator.selectionChanged()
            selectionGenerator.prepare()
        }
        if soundOn {
            playSystemKeyClick(for: action)
        }
    }

    public func candidateSelected() {
        if hapticsOn {
            triggerLightTap(scale: 0.80)
        }
        if soundOn {
            SystemKeySoundDispatcher.shared.play(soundID: 1104)
        }
    }

    public func uiTap() {
        if hapticsOn {
            triggerLightTap(scale: 0.72)
        }
        if soundOn {
            SystemKeySoundDispatcher.shared.play(soundID: 1104)
        }
    }

    public func cursorMoved() {
        if hapticsOn {
            selectionGenerator.selectionChanged()
            selectionGenerator.prepare()
        }
    }

    public func secondaryMenuOpened() {
        if hapticsOn {
            trigger(hapticIntensity, for: .space)
        }
    }

    public func secondaryMenuSelectionChanged() {
        if hapticsOn {
            selectionGenerator.selectionChanged()
            selectionGenerator.prepare()
        }
    }

    public func triggerHaptic(intensity: Double) {
        lastHapticUptime = 0
        trigger(HapticIntensity.from(sliderValue: intensity), for: nil)
    }

    public func trigger(_ intensity: HapticIntensity, for action: KeyAction? = nil) {
        let now = ProcessInfo.processInfo.systemUptime
        let interval = lastHapticUptime > 0 ? (now - lastHapticUptime) : 1.0
        lastHapticUptime = now
        let damping = HapticIntensity.rapidFireDampingFactor(interval: interval)

        let isActionKey: Bool = switch action {
        case .space, .returnKey, .delete: true
        default: false
        }
        switch intensity {
        case .softImpact:
            let base: CGFloat = isActionKey ? 0.65 : 0.50
            softGenerator.impactOccurred(intensity: max(0.32, base * damping))
            softGenerator.prepare()
        case .lightImpact:
            let base: CGFloat = isActionKey ? 0.58 : 0.48
            rigidImpactGenerator.impactOccurred(intensity: max(0.34, base * damping))
            rigidImpactGenerator.prepare()
        case .rigidImpact:
            let base: CGFloat = isActionKey ? 0.82 : 0.70
            rigidImpactGenerator.impactOccurred(intensity: max(0.45, base * damping))
            rigidImpactGenerator.prepare()
        case .mediumImpact:
            rigidImpactGenerator.impactOccurred(intensity: max(0.62, 0.96 * damping))
            rigidImpactGenerator.prepare()
        case .heavyImpact:
            heavyImpactGenerator.impactOccurred(intensity: max(0.72, 1.0 * damping))
            heavyImpactGenerator.prepare()
        }
    }

    private func triggerLightTap(scale: CGFloat) {
        let now = ProcessInfo.processInfo.systemUptime
        let interval = lastHapticUptime > 0 ? (now - lastHapticUptime) : 1.0
        lastHapticUptime = now
        let factor = scale * HapticIntensity.rapidFireDampingFactor(interval: interval)

        switch hapticIntensity {
        case .softImpact:
            softGenerator.impactOccurred(intensity: max(0.30, 0.50 * factor))
            softGenerator.prepare()
        case .lightImpact:
            rigidImpactGenerator.impactOccurred(intensity: max(0.32, 0.48 * factor))
            rigidImpactGenerator.prepare()
        case .rigidImpact:
            rigidImpactGenerator.impactOccurred(intensity: max(0.42, 0.70 * factor))
            rigidImpactGenerator.prepare()
        case .mediumImpact:
            rigidImpactGenerator.impactOccurred(intensity: max(0.55, 0.92 * factor))
            rigidImpactGenerator.prepare()
        case .heavyImpact:
            heavyImpactGenerator.impactOccurred(intensity: max(0.68, 1.0 * factor))
            heavyImpactGenerator.prepare()
        }
    }

    /// 經專用高優先級佇列調用 iOS 系統原生鍵盤按鍵音效（自動跟隨系統音量與硬體靜音開關，零主線程阻塞）：
    /// - `1104`: 一般字元與選詞點擊（`key_press_click.caf`）
    /// - `1155`: 退格刪除鍵（`key_press_delete.caf`）
    /// - `1156`: 功能／修飾／空白／回車鍵（`key_press_modifier.caf`）
    public func playSystemKeyClick(for action: KeyAction = .character("a")) {
        let soundID: UInt32 = switch action {
        case .character:
            1104
        case .delete:
            1155
        default:
            1156
        }
        SystemKeySoundDispatcher.shared.play(soundID: soundID)
    }
}
#endif

/// 單顆鍵帽狀態（iOS 真機按壓視覺由 `KeyboardTouchSurfaceView` 原生 UIKit 圖層直接驅動，此模型僅供氣泡、下滑提示與非 UIKit 預覽同步）。
@MainActor
@Observable
public final class KeyPressState {
    public var isPressed = false
    public var isFlickingDown = false

    public init() {}

    public func pressDown(at _: TimeInterval = 0) {
        if !isPressed {
            isPressed = true
        }
    }

    public func releaseUp(at _: TimeInterval = 0) {
        if isFlickingDown {
            isFlickingDown = false
        }
        if isPressed {
            isPressed = false
        }
    }

    public func setFlickingDown(_ flicking: Bool) {
        guard isFlickingDown != flicking else { return }
        var tx = Transaction()
        tx.animation = nil
        withTransaction(tx) {
            isFlickingDown = flicking
        }
    }

    public func clearImmediately() {
        releaseUp()
    }
}

/// 鍵盤頂欄工具面板類型。
public enum ToolbarPanel: Equatable, Sendable {
    case clipboard
    case dictionary
    case emoji
}

/// 九鍵標點鍵（`，。?!`）四向十字滑動／長按十字引導浮層狀態。
public struct T9FlickPopupState: Equatable, Sendable {
    public enum Mode: Equatable, Sendable {
        case cross
        case directional(FlickDirection)
    }

    public let spec: FlickCrossSpec
    public let row: Int
    public let col: Int
    public let visualMinX: CGFloat
    public let visualWidth: CGFloat
    public var mode: Mode

    public init(
        spec: FlickCrossSpec,
        row: Int,
        col: Int,
        visualMinX: CGFloat,
        visualWidth: CGFloat,
        mode: Mode
    ) {
        self.spec = spec
        self.row = row
        self.col = col
        self.visualMinX = visualMinX
        self.visualWidth = visualWidth
        self.mode = mode
    }
}

/// 長按候選列／候選面板中的用戶記憶詞時彈出的「刪脫」氣泡狀態。
public struct CandidateDeleteMenuState: Equatable, Sendable {
    public let candidate: Candidate
    /// 該候選詞在視窗全域座標系下的外框（供根視圖精準定位「刪脫」氣泡）。
    public let anchorGlobalRect: CGRect
    /// 是否來自展開的候選面板（`false` 表示來自頂部橫向候選列）。
    public let isFromPanel: Bool

    public init(candidate: Candidate, anchorGlobalRect: CGRect, isFromPanel: Bool) {
        self.candidate = candidate
        self.anchorGlobalRect = anchorGlobalRect
        self.isFromPanel = isFromPanel
    }
}

/// 詞典「普通話反查」模式下，依用戶實際選字粒度生成的單個注音積木塊（上標上海話讀音、下排漢字）。
public struct ReverseLookupBlock: Identifiable, Equatable, Sendable {
    public let id: String
    /// 顯示文字（隨當前繁／簡設定）。
    public var text: String
    /// 繁體底本（供切換繁簡或退格截斷時重算讀音）。
    public var traditionalText: String
    /// 上海話讀音（多音字以 ` / ` 分隔；標點符號等無讀音字元為空字串）。
    public var reading: String
    /// 是否為長句分段選詞中途尚未最終上屏的預覽片段。
    public var isComposingPreview: Bool

    public init(
        id: String = UUID().uuidString,
        text: String,
        traditionalText: String? = nil,
        reading: String,
        isComposingPreview: Bool = false
    ) {
        self.id = id
        self.text = text
        self.traditionalText = traditionalText ?? text
        self.reading = reading
        self.isComposingPreview = isComposingPreview
    }
}

/// 鍵盤 UI 狀態，包裝 `InputSession` 並處理模式、大小寫、面板展開等純 UI 狀態。
@MainActor
@Observable
public final class KeyboardViewModel {
    public let session: InputSession
    public var mode: KeyboardMode = .letters
    public var shift: ShiftState = .off
    public var isCandidatePanelExpanded = false {
        didSet {
            guard isCandidatePanelExpanded != oldValue else { return }
            if isCandidatePanelExpanded, candidateStripVisibleIDs != latestStripVisibleIDs {
                candidateStripVisibleIDs = latestStripVisibleIDs
            }
            // 引擎查詢成本與條數幾乎無關（全部候選都會算出，limit 只做截斷），候選列靠逐頁排版與 chip 重用控制成本
            session.candidateLimit = isCandidatePanelExpanded ? 300 : 120
            if isCandidatePanelExpanded, session.isComposing {
                session.expandCandidatesIfNeeded()
            }
        }
    }
    /// 候選列回到最前時完整可見的候選數（由候選列回報）。展開面板從下一個候選開始排，仿系統輸入法。
    public var candidateStripVisibleIDs: [String] = []
    @ObservationIgnored private var latestStripVisibleIDs: [String] = []

    /// 候選列可見 ID 更新：平時打字僅寫入 `@ObservationIgnored` 快取，避免每次敲鍵觸發額外一輪 SwiftUI 觀察重繪；僅在面板展開時同步。
    public func updateCandidateStripVisibleIDs(_ ids: [String]) {
        latestStripVisibleIDs = ids
        if isCandidatePanelExpanded, candidateStripVisibleIDs != ids {
            candidateStripVisibleIDs = ids
        }
    }

    /// 下拉鍵：以往下鋪開的快速動畫展開／收起候選面板。補齊到 300 條的查詢在按下瞬間即開始，與動畫時間重疊。
    public func toggleCandidatePanel() {
        candidateDeleteMenu = nil
        feedback.uiTap()
        clearAllKeyPressStates()
        withAnimation(.easeOut(duration: 0.22)) {
            isCandidatePanelExpanded.toggle()
        }
    }
    /// 長按用戶記憶候選詞彈出的「刪脫」氣泡狀態（`nil` 表示未顯示）。
    public var candidateDeleteMenu: CandidateDeleteMenuState? = nil

    public func presentCandidateDeleteMenu(for candidate: Candidate, anchorGlobalRect: CGRect, isFromPanel: Bool) {
        guard candidate.isUserMemory, !showsKaomoji else { return }
        showsSecondaryMenu = false
        candidateDeleteMenu = CandidateDeleteMenuState(
            candidate: candidate,
            anchorGlobalRect: anchorGlobalRect,
            isFromPanel: isFromPanel
        )
        feedback.secondaryMenuOpened()
    }

    public func confirmDeleteUserMemoryCandidate() {
        guard let menu = candidateDeleteMenu else { return }
        candidateDeleteMenu = nil
        feedback.uiTap()
        session.deleteUserMemoryCandidate(menu.candidate)
    }

    public func dismissCandidateDeleteMenu() {
        if candidateDeleteMenu != nil {
            candidateDeleteMenu = nil
        }
    }
    public var activePanel: ToolbarPanel? = nil
    public var dictionaryQuery: String = ""
    public var dictionaryResults: [LexiconEntry] = []
    /// 詞典面板內是否已進入「漢語拼音反查」輸入模式（開啟後只能透過再點工具列詞典按鈕關閉退出）。
    public private(set) var isMandarinReverseLookup = false
    /// 反查期間已正式上屏至宿主輸入框的選字積木塊序列（與用戶退格刪除保持同步）。
    public private(set) var committedReverseLookupBlocks: [ReverseLookupBlock] = []
    /// 分段選詞預覽塊的穩定 ID 池：令預覽片段正式上屏時沿用同一 ID 平滑過渡，按退格撤銷預覽時亦可觸發淡出動畫。
    @ObservationIgnored private var previewReverseLookupBlockIDs: [String] = []
    /// 常規詞典搜尋欄是否攔截鍵盤輸入（未開啟反查時為 `true`；開啟反查後鍵盤走正常漢語拼音組字直接上屏）。
    private var isInlineDictionarySearchActive: Bool {
        activePanel == .dictionary && !isMandarinReverseLookup
    }

    /// 反查面板實際顯示的積木塊列表（已上屏片段 ＋ 分段選詞中已揀定的預覽片段）。
    public var displayedReverseLookupBlocks: [ReverseLookupBlock] {
        guard isMandarinReverseLookup else { return [] }
        let composingSegs = session.selectedSegments
        guard !composingSegs.isEmpty else {
            previewReverseLookupBlockIDs.removeAll(keepingCapacity: true)
            return committedReverseLookupBlocks
        }
        if previewReverseLookupBlockIDs.count > composingSegs.count {
            previewReverseLookupBlockIDs.removeLast(previewReverseLookupBlockIDs.count - composingSegs.count)
        }
        while previewReverseLookupBlockIDs.count < composingSegs.count {
            previewReverseLookupBlockIDs.append(UUID().uuidString)
        }
        let previews = composingSegs.enumerated().map { idx, seg in
            let annotation = session.engine.wuReadingAnnotation(for: seg.traditionalText)
            return ReverseLookupBlock(
                id: previewReverseLookupBlockIDs[idx],
                text: seg.text,
                traditionalText: seg.traditionalText,
                reading: annotation,
                isComposingPreview: true
            )
        }
        return committedReverseLookupBlocks + previews
    }
    public var showsNextKeyboardKey: Bool
    public var isEnglish = false
    public var showsSecondaryMenu = false
    public var secondaryMenuIndex = 0
    /// 選項按邏輯次序排列，首項為按鍵本身的符號。
    public var secondaryMenuOptions: [String] = []
    public var secondaryMenuLayout: SecondaryMenuLayout?
    /// 觸發鍵所在行，決定選單的垂直位置。
    public var secondaryMenuRow = 0
    public static let currencySymbols = PunctuationVariants.currency

    /// 長按符號鍵時彈出二級選單：主符號預選，選單從按鍵位置向鍵盤中央展開。
    public func beginSecondaryMenu(options: [String], row: Int, keyCenterX: CGFloat, keyboardWidth: CGFloat, margin: CGFloat) {
        pendingVariantTap = nil
        var seen = Set<String>()
        let unique = options.filter { seen.insert($0).inserted }
        guard !unique.isEmpty else { return }
        secondaryMenuOptions = unique
        secondaryMenuIndex = 0
        secondaryMenuRow = row
        secondaryMenuLayout = SecondaryMenuLayout(
            count: unique.count,
            keyCenterX: keyCenterX,
            keyboardWidth: keyboardWidth,
            margin: margin,
            preferredSlotWidth: layoutClass.secondaryMenuPreferredSlotWidth,
            slotHeight: layoutClass.secondaryMenuSlotHeight
        )
        showsSecondaryMenu = true
        feedback.secondaryMenuOpened()
    }

    /// 手指滑動時按 x 座標（鍵位區座標）換選；選項改變才觸發震動。
    public func updateSecondaryMenu(atX x: CGFloat) {
        guard showsSecondaryMenu, let layout = secondaryMenuLayout else { return }
        let index = layout.index(atX: x)
        if index != secondaryMenuIndex {
            secondaryMenuIndex = index
            feedback.secondaryMenuSelectionChanged()
        }
    }

    public func commitSecondaryMenu() {
        guard showsSecondaryMenu else { return }
        let symbol = secondaryMenuOptions[secondaryMenuIndex]
        showsSecondaryMenu = false
        commitPendingPresses()
        handle(.character(symbol))
    }

    public func cancelSecondaryMenu() {
        showsSecondaryMenu = false
    }

    /// 按下帶長按變體的符號鍵（如底列中文逗號 `，`）：先把按住中的字母上屏，短按抬起時輸出首選符號，若未抬起前已按下後續鍵則依時間戳順序先行提交。
    public func beginVariantKeyPress(_ action: KeyAction, time: Date = Date()) {
        flushPendingSpaceIfNeeded()
        flushPendingReturnIfNeeded()
        flushPendingVariantIfNeeded()
        flushPendingFlickCrossIfNeeded()
        commitPendingPresses()
        feedback.keyDown(action)
        pendingVariantTap = (action, time)
    }

    public func endVariantKeyPress() {
        commitPendingPresses()
        if let tap = pendingVariantTap {
            pendingVariantTap = nil
            handle(tap.action)
        }
    }

    public func cancelVariantKeyPress() {
        pendingVariantTap = nil
        cancelSecondaryMenu()
    }

    private func flushPendingVariantIfNeeded() {
        if let tap = pendingVariantTap {
            pendingVariantTap = nil
            commitPendingPresses()
            handle(tap.action)
        }
    }

    public private(set) var t9FlickPopup: T9FlickPopupState? = nil

    /// 按下九鍵三向／四向十字滑動鍵（標點鍵 `，。?!` 與字母鍵 `ABC`–`WXYZ`）：
    /// - 短按抬起執行 `primaryAction`（如輸入九鍵數字或輸出 `，`）；
    /// - 朝有效方向滑動輸出對應符號或英文字母並顯示方向氣泡，長按靜止顯示十字引導浮層。
    public func beginFlickCrossKeyPress(
        spec: FlickCrossSpec,
        primaryAction: KeyAction,
        row: Int,
        col: Int,
        visualMinX: CGFloat,
        visualWidth: CGFloat,
        time: Date = Date()
    ) {
        flushPendingSpaceIfNeeded()
        flushPendingReturnIfNeeded()
        flushPendingVariantIfNeeded()
        flushPendingFlickCrossIfNeeded()
        commitPendingPresses()
        showsSecondaryMenu = false
        feedback.keyDown(primaryAction)
        if case .t9Key(let digit, _) = primaryAction {
            prefetchIfComposingT9Digit(digit)
        }
        pendingFlickCrossTap = (spec, primaryAction, .center, visualMinX, visualWidth, row, col, time)
        t9FlickPopup = nil
    }

    public func showFlickCrossGuide() {
        guard let tap = pendingFlickCrossTap else { return }
        if t9FlickPopup == nil {
            t9FlickPopup = T9FlickPopupState(
                spec: tap.spec,
                row: tap.row,
                col: tap.col,
                visualMinX: tap.visualMinX,
                visualWidth: tap.visualWidth,
                mode: .cross
            )
            feedback.secondaryMenuOpened()
        }
    }

    public func updateFlickCrossDirection(_ direction: FlickDirection, isLongPressed: Bool) {
        guard var tap = pendingFlickCrossTap else { return }
        let resolvedDir: FlickDirection = (direction != .center && tap.spec.symbol(for: direction) == nil) ? .center : direction
        let changed = tap.direction != resolvedDir
        tap.direction = resolvedDir
        pendingFlickCrossTap = tap
        if resolvedDir != .center {
            t9FlickPopup = T9FlickPopupState(
                spec: tap.spec,
                row: tap.row,
                col: tap.col,
                visualMinX: tap.visualMinX,
                visualWidth: tap.visualWidth,
                mode: .directional(resolvedDir)
            )
            if changed {
                feedback.secondaryMenuSelectionChanged()
            }
        } else if isLongPressed {
            t9FlickPopup = T9FlickPopupState(
                spec: tap.spec,
                row: tap.row,
                col: tap.col,
                visualMinX: tap.visualMinX,
                visualWidth: tap.visualWidth,
                mode: .cross
            )
            if changed {
                feedback.secondaryMenuSelectionChanged()
            }
        } else {
            t9FlickPopup = nil
        }
    }

    public func endFlickCrossKeyPress() {
        t9FlickPopup = nil
        commitPendingPresses()
        if let tap = pendingFlickCrossTap {
            pendingFlickCrossTap = nil
            executeFlickCrossTap(spec: tap.spec, primaryAction: tap.primaryAction, direction: tap.direction)
        }
    }

    public func cancelFlickCrossKeyPress() {
        t9FlickPopup = nil
        pendingFlickCrossTap = nil
    }

    private func flushPendingFlickCrossIfNeeded() {
        t9FlickPopup = nil
        if let tap = pendingFlickCrossTap {
            pendingFlickCrossTap = nil
            commitPendingPresses()
            executeFlickCrossTap(spec: tap.spec, primaryAction: tap.primaryAction, direction: tap.direction)
        }
    }

    private func executeFlickCrossTap(spec: FlickCrossSpec, primaryAction: KeyAction, direction: FlickDirection) {
        if let symbol = spec.symbol(for: direction) {
            handleFlickLiteral(symbol)
        } else {
            handle(primaryAction)
        }
    }

    public var showsKaomoji = false
    /// 顏文字按用戶清單順序載入；使用獨立資源避免轉義影響反斜線與組合字元。
    public static let kaomoji: [String] = {
        guard let url = Bundle.module.url(forResource: "kaomoji", withExtension: "txt"),
              let contents = try? String(contentsOf: url, encoding: .utf8) else {
            assertionFailure("找不到顏文字資源")
            return ["^_^"]
        }
        return contents.split(whereSeparator: \.isNewline).map(String.init)
    }()
    private static let kaomojiCandidates = kaomoji.map {
        Candidate(text: $0, reading: "", matchedInput: "")
    }

    public var displayedCandidates: [Candidate] {
        showsKaomoji ? Self.kaomojiCandidates : session.candidates
    }
    /// 鍵盤打字候選的輸出字形（由鍵盤頂欄「繁／简」與設定頁「輸出字形」控制，與 App 介面語言脫鉤）。
    public var script: ScriptOutput = .traditional
    /// 鍵盤自身 UI 文案的介面語言（跟隨「設定 → App → 介面字形」與系統語言，不受鍵盤「繁／简」切換影響）。
    public var uiScript: ScriptOutput = NaviI18n.loadAppScript()
    /// 在鍵盤頂欄顯示當前拼音。拼音已內嵌在輸入框（默認）時不需要。
    public var showsPreeditInBar = false
    /// 按下字符鍵時的放大氣泡。iOS 27 系統鍵盤默認不顯示，這裡跟隨。
    public var showsKeyCallouts = false
    /// 計算當前鍵盤狀態對應的精確容器高度（九鍵選讀音欄位於候選欄上方，組字時展開）。
    public func preferredHeight(for baseTheme: NaviKeyboardTheme) -> CGFloat {
        let activeTheme = usesT9Grid ? baseTheme.applyingT9CompactMetrics() : baseTheme
        return activeTheme.height(
            showingDictionaryPopup: activePanel == .dictionary,
            isReverseLookup: isMandarinReverseLookup,
            showingT9Syllables: showsT9SyllableBar
        )
    }
    public var skin: KeyboardSkinID = KeyboardSkinPreferences.activeSkin()
    public var layoutClass: KeyboardLayoutClass = .compact {
        didSet {
            guard layoutClass != oldValue else { return }
            showsSecondaryMenu = false
            candidateDeleteMenu = nil
            clearAllKeyPressStates()
        }
    }
    public var letterLayout: LetterLayout = .qwerty {
        didSet {
            guard letterLayout != oldValue else { return }
            candidateDeleteMenu = nil
            clearAllKeyPressStates()
            syncEngineTypoPreferences()
        }
    }
    /// 當前是否渲染緊湊九鍵（九宮格）鍵位網格（普通話反查下同樣保持九鍵；iPad 全寬、英文模式與常規詞典搜尋欄啟用時自動使用 26 鍵）。
    public var usesT9Grid: Bool {
        mode == .letters
            && letterLayout == .t9
            && !layoutClass.isPadFull
            && !isEnglish
            && !isInlineDictionarySearchActive
            && activePanel != .clipboard
            && activePanel != .emoji
    }
    /// 九鍵組字時是否於候選列正上方顯示橫向「選讀音列」（如 `mi  ni  m  n  o`，含普通話九鍵反查；組字全程保持開啟直至上屏或清空）。
    public var showsT9SyllableBar: Bool {
        usesT9Grid
            && session.isComposing
            && !showsKaomoji
            && (activePanel == nil || isMandarinReverseLookup)
    }
    /// 是否開啟增強糾錯（交界無形動態寬容區＋多詞音節格動態糾錯與分詞；九鍵模式下停用）。
    public var enhancedTypoCorrection: Bool = (NaviSettingsStore.defaults.object(forKey: NaviSettingsKey.enhancedTypoCorrection) as? Bool) ?? true {
        didSet {
            guard enhancedTypoCorrection != oldValue else { return }
            syncEngineTypoPreferences()
        }
    }
    /// 當前佈局下實際生效的增強糾錯狀態（九鍵模式下固定為 `false`，保留用戶為 26 鍵存儲的設定值）。
    public var effectiveEnhancedTypoCorrection: Bool {
        enhancedTypoCorrection && letterLayout != .t9
    }
    /// 是否開啟空白鍵右側的「´」陰平聲調撳鈕。
    public var toneKeyEnabled: Bool = NaviSettingsStore.defaults.bool(forKey: NaviSettingsKey.toneKeyEnabled) {
        didSet {
            guard toneKeyEnabled != oldValue else { return }
            clearAllKeyPressStates()
            syncEngineTypoPreferences()
        }
    }
    /// 是否開啟「強制打聲調」（陰平字詞必須按「´」標註）。
    public var strictToneInput: Bool = NaviSettingsStore.defaults.bool(forKey: NaviSettingsKey.strictToneInput) {
        didSet {
            guard strictToneInput != oldValue else { return }
            syncEngineTypoPreferences()
        }
    }
    public var showsToneKey: Bool {
        toneKeyEnabled && mode == .letters && !isEnglish && !isMandarinReverseLookup
    }
    /// 當前宿主輸入框要求的回車鍵類型（如 `.search`、`.go`、`.send`、`.done` 等）。
    public var returnKeyKind: ReturnKeyKind = .default
    /// 在 Enter 鍵具有其他行為（如發送、搜尋、完成、組字確認等）時，長按 Enter 是否強制換行。
    public var longPressReturnForNewline: Bool = (NaviSettingsStore.defaults.object(forKey: NaviSettingsKey.longPressReturnForNewline) as? Bool) ?? false
    /// 長按 Enter 已觸發強制換行時為 `true`（按住期間圖示切為換行箭頭）。
    public var isForcingNewlineReturn = false
    @ObservationIgnored private var pendingReturnTapTime: Date?
    /// 按住空白鍵進入游標移動觸控板模式（隱藏按鍵標籤，左右滑動移動游標）。
    public var isTrackpadMode = false
    /// 待命空白鍵的觸點按下時間：雙指快打「先按字母、秒按空白」時，若空白手勢同幀先送達，可憑時間戳將晚到的前一字母歸回空白之前。
    @ObservationIgnored private var pendingSpaceTapTime: Date?
    /// 已按下、尚未放開的帶變體符號鍵（如中文逗號 `，`），用於與雙指快打的字母鍵嚴格保持時間先後次序。
    @ObservationIgnored private var pendingVariantTap: (action: KeyAction, time: Date)?
    /// 已按下、尚未放開的九鍵三向／四向十字滑動鍵（`，。?!` 與 `ABC`–`WXYZ`）。
    @ObservationIgnored private var pendingFlickCrossTap: (
        spec: FlickCrossSpec,
        primaryAction: KeyAction,
        direction: FlickDirection,
        visualMinX: CGFloat,
        visualWidth: CGFloat,
        row: Int,
        col: Int,
        time: Date
    )?

    public var clipboardStore: ClipboardHistoryStore { ClipboardHistoryStore.shared }

    #if canImport(UIKit)
    @ObservationIgnored public var feedback: any KeyFeedback = HapticKeyFeedback.shared
    #else
    @ObservationIgnored public var feedback: any KeyFeedback = SilentKeyFeedback()
    #endif
    @ObservationIgnored public var onNextKeyboard: (() -> Void)?
    #if canImport(UIKit)
    /// 綁定 `UIInputViewController.handleInputModeList(from:with:)`：短按地球鍵切換下一輸入法，長按或上滑彈出系統鍵盤列表。
    @ObservationIgnored public var onHandleInputModeList: ((UIView, UIEvent) -> Void)?
    #endif
    @ObservationIgnored public var onDismissKeyboard: (() -> Void)?
    @ObservationIgnored public var onOpenSettings: (() -> Void)?
    /// 鍵盤需要改變高度時（九鍵選讀音欄或詞典彈窗變動）由視圖回調，宿主據此更新高度約束。
    @ObservationIgnored public var onPreferredHeightChange: ((CGFloat) -> Void)?
    @ObservationIgnored private var lastShiftTap: Date = .distantPast
    @ObservationIgnored private var pressStatesGrid: [[KeyPressState]] = (0..<4).map { _ in
        (0..<16).map { _ in KeyPressState() }
    }

    @ObservationIgnored private var isPreferenceReloadScheduled = false

    public init(session: InputSession, showsNextKeyboardKey: Bool = false) {
        self.session = session
        self.showsNextKeyboardKey = showsNextKeyboardKey
        reloadPreferences()
        bindReverseLookupCallbacks()
        // 切勿使用 queue: .main，否則任何背景執行緒（如 UserMemoryStore.saveQueue）寫入 UserDefaults 時會同步阻塞等待主線程，
        // 與主線程等待引擎佇列／引擎佇列等待 UserMemoryStore.lock 形成三方死鎖。
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: nil) { [weak self] _ in
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.isPreferenceReloadScheduled else { return }
                self.isPreferenceReloadScheduled = true
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.isPreferenceReloadScheduled = false
                    self.reloadPreferences()
                }
            }
        }
    }

    private func bindReverseLookupCallbacks() {
        session.onDidCommitSegments = { [weak self] segments in
            MainActor.assumeIsolated {
                self?.appendReverseLookupSegments(segments)
            }
        }
        session.onDidInsertLiteral = { [weak self] literal in
            MainActor.assumeIsolated {
                self?.appendReverseLookupLiteral(literal)
            }
        }
        session.onDidDeleteCommittedCharacter = { [weak self] in
            MainActor.assumeIsolated {
                self?.deleteLastReverseLookupCharacter()
            }
        }
    }

    private func appendReverseLookupSegments(_ segments: [Candidate]) {
        guard activePanel == .dictionary, isMandarinReverseLookup else {
            previewReverseLookupBlockIDs.removeAll(keepingCapacity: true)
            return
        }
        let reusableIDs = previewReverseLookupBlockIDs
        previewReverseLookupBlockIDs.removeAll(keepingCapacity: true)
        for (idx, seg) in segments.enumerated() where !seg.text.isEmpty {
            let blockID = idx < reusableIDs.count ? reusableIDs[idx] : UUID().uuidString
            let reading = session.engine.wuReadingAnnotation(for: seg.traditionalText)
            committedReverseLookupBlocks.append(
                ReverseLookupBlock(
                    id: blockID,
                    text: seg.text,
                    traditionalText: seg.traditionalText,
                    reading: reading
                )
            )
        }
    }

    private func appendReverseLookupLiteral(_ literal: String) {
        guard activePanel == .dictionary, isMandarinReverseLookup, !literal.isEmpty else { return }
        let reading = session.engine.wuReadingAnnotation(for: literal)
        committedReverseLookupBlocks.append(
            ReverseLookupBlock(
                text: literal,
                traditionalText: literal,
                reading: reading
            )
        )
    }

    private func deleteLastReverseLookupCharacter() {
        guard activePanel == .dictionary, isMandarinReverseLookup,
              var last = committedReverseLookupBlocks.last else { return }
        if last.text.count <= 1 {
            committedReverseLookupBlocks.removeLast()
            return
        }
        last.text.removeLast()
        if last.traditionalText.count > 1 {
            last.traditionalText.removeLast()
        } else {
            last.traditionalText = last.text
        }
        last.reading = session.engine.wuReadingAnnotation(for: last.traditionalText)
        committedReverseLookupBlocks[committedReverseLookupBlocks.count - 1] = last
    }

    /// 於詞典框內按下「反查」按鈕：進入漢語拼音反查模式（開啟後直至關閉詞典面板前保持此模式）。
    public func activateMandarinReverseLookup() {
        guard activePanel == .dictionary, !isMandarinReverseLookup else { return }
        feedback.uiTap()
        showsKaomoji = false
        showsSecondaryMenu = false
        isCandidatePanelExpanded = false
        if isEnglish {
            isEnglish = false
        }
        mode = .letters
        shift = .off
        dictionaryQuery = ""
        dictionaryResults = []
        committedReverseLookupBlocks = []
        previewReverseLookupBlockIDs.removeAll(keepingCapacity: true)
        session.reset()
        isMandarinReverseLookup = true
        syncEngineTypoPreferences()
    }

    private func deactivateMandarinReverseLookup() {
        guard isMandarinReverseLookup else { return }
        session.reset()
        isCandidatePanelExpanded = false
        isMandarinReverseLookup = false
        committedReverseLookupBlocks.removeAll()
        previewReverseLookupBlockIDs.removeAll(keepingCapacity: true)
        syncEngineTypoPreferences()
    }

    public func reloadPreferences() {
        let defaults = NaviSettingsStore.defaults
        let resolvedUIScript = NaviI18n.loadAppScript(from: defaults)
        if uiScript != resolvedUIScript {
            uiScript = resolvedUIScript
        }
        let longPressReturn = (defaults.object(forKey: NaviSettingsKey.longPressReturnForNewline) as? Bool) ?? false
        if longPressReturnForNewline != longPressReturn {
            longPressReturnForNewline = longPressReturn
        }
        let enhanced = (defaults.object(forKey: NaviSettingsKey.enhancedTypoCorrection) as? Bool) ?? true
        if enhancedTypoCorrection != enhanced {
            enhancedTypoCorrection = enhanced
        }
        let toneKey = defaults.bool(forKey: NaviSettingsKey.toneKeyEnabled)
        if toneKeyEnabled != toneKey {
            toneKeyEnabled = toneKey
        }
        let strictTone = defaults.bool(forKey: NaviSettingsKey.strictToneInput)
        if strictToneInput != strictTone {
            strictToneInput = strictTone
        }
        let activeSkin = KeyboardSkinPreferences.activeSkin(from: defaults)
        if skin != activeSkin {
            skin = activeSkin
        }
        syncEngineTypoPreferences()
    }

    private func syncEngineTypoPreferences() {
        let layout = letterLayout
        let enhanced = effectiveEnhancedTypoCorrection
        let toneKey = toneKeyEnabled
        let strictTone = strictToneInput
        let reverseLookup = isMandarinReverseLookup
        session.updateEngineOptions { opts in
            opts.letterLayout = layout
            opts.enhancedTypoCorrection = enhanced
            opts.toneKeyEnabled = toneKey
            opts.strictToneInput = strictTone
            opts.isMandarinReverseLookup = reverseLookup
        }
    }

    public func pressState(row: Int, col: Int) -> KeyPressState {
        guard row >= 0, row < pressStatesGrid.count, col >= 0, col < pressStatesGrid[row].count else {
            return KeyPressState()
        }
        return pressStatesGrid[row][col]
    }

    /// 點亮指定按鍵（單一排他按下狀態，按下新鍵即清除其餘鍵位）。
    public func setKeyPressed(row: Int, col: Int, at time: TimeInterval = 0) {
        guard row >= 0, row < pressStatesGrid.count, col >= 0, col < pressStatesGrid[row].count else { return }
        for r in pressStatesGrid.indices {
            for c in pressStatesGrid[r].indices where r != row || c != col {
                let other = pressStatesGrid[r][c]
                if other.isPressed || other.isFlickingDown {
                    other.clearImmediately()
                }
            }
        }
        pressStatesGrid[row][col].pressDown(at: time)
    }

    public func setKeyFlickingDown(row: Int, col: Int, isFlicking: Bool) {
        guard row >= 0, row < pressStatesGrid.count, col >= 0, col < pressStatesGrid[row].count else { return }
        pressStatesGrid[row][col].setFlickingDown(isFlicking)
    }

    public func setKeyReleased(row: Int, col: Int, at time: TimeInterval = 0) {
        guard row >= 0, row < pressStatesGrid.count, col >= 0, col < pressStatesGrid[row].count else { return }
        pressStatesGrid[row][col].releaseUp(at: time)
    }

    public func clearAllKeyPressStates() {
        t9FlickPopup = nil
        pendingFlickCrossTap = nil
        for row in pressStatesGrid {
            for state in row {
                state.clearImmediately()
            }
        }
    }

    public func releaseAllNonPendingKeyPressStates(at time: TimeInterval = 0) {
        for row in pressStatesGrid {
            for state in row where state.isPressed || state.isFlickingDown {
                state.releaseUp(at: time)
            }
        }
    }

    public var layout: KeyboardLayout {
        KeyboardLayout.make(
            mode: mode,
            showsNextKeyboardKey: showsNextKeyboardKey,
            letters: letterLayout,
            isEnglish: isEnglish,
            showsToneKey: showsToneKey,
            isMandarinReverseLookup: isMandarinReverseLookup,
            isInlineDictionarySearch: isInlineDictionarySearchActive,
            layoutClass: layoutClass
        )
    }

    // MARK: - Display

    func displayText(for character: String) -> String {
        // 先判斷 shift != .off，避免小寫狀態下 26 顆字母鍵因訂閱 isSeparatorKeyActive (session.isComposing) 而在組字狀態切換時全量重繪
        mode == .letters && shift != .off && !isSeparatorKeyActive ? character.uppercased() : character
    }

    /// 組字中（或詞典速查輸入拼音時）Shift 鍵轉為分詞鍵（輸入 `'` 音節分隔符）。
    public var isSeparatorKeyActive: Bool {
        mode == .letters && !isEnglish && (session.isComposing || (isInlineDictionarySearchActive && !dictionaryQuery.isEmpty))
    }

    /// 回車鍵當前應顯示的 SF Symbol 名稱。
    public var returnSymbolName: String {
        if isForcingNewlineReturn || isInlineDictionarySearchActive {
            return "return.left"
        }
        return returnKeyKind.symbolName
    }

    /// 當前按壓回車鍵是否啟用「長按強制換行」（僅當選項開啟且回車鍵目前具有非純換行行為時生效）。
    public var usesLongPressReturnForNewline: Bool {
        longPressReturnForNewline && (returnKeyKind != .default || session.isComposing || isInlineDictionarySearchActive)
    }

    /// 回車鍵是否使用系統藍色強調底色：
    /// - 對齊 iOS 原生九鍵視覺：九鍵模式下「確認」維持與一般鍵帽一致的通透底色，僅在 Search / Go / Send / Done 等明確宿主動作時轉為強調色；
    /// - 26 鍵模式下組字確認與宿主動作皆顯示強調色。
    public var isReturnKeyProminent: Bool {
        if isInlineDictionarySearchActive {
            return false
        }
        if usesT9Grid {
            return returnKeyKind.isProminent
        }
        return returnKeyKind.isProminent || session.isComposing
    }

    var spaceTitle: String {
        if isInlineDictionarySearchActive {
            return NaviI18n.text(dictionaryResults.isEmpty ? "上海閑話" : "選定", script: uiScript)
        }
        if isMandarinReverseLookup {
            return NaviI18n.text(session.isComposing ? "選定" : "漢語拼音", script: uiScript)
        }
        return NaviI18n.text(session.isComposing ? "選定" : "上海閑話", script: uiScript)
    }
    var returnTitle: String {
        if isInlineDictionarySearchActive {
            return NaviI18n.text("關閉", script: uiScript)
        }
        if session.isComposing {
            return NaviI18n.text("確認", script: uiScript)
        }
        return NaviI18n.text(returnKeyKind.titleKey, script: uiScript)
    }

    // MARK: - Actions

    func keyDown(_ action: KeyAction) {
        feedback.keyDown(action)
    }

    @ObservationIgnored private var pressCounter = 0
    /// 已按下、尚未上屏的字元鍵，按「按下」先後排列。
    @ObservationIgnored private var pendingPresses: [(token: Int, action: KeyAction, touchSample: KeyTouchSample?, time: Date)] = []

    /// 按下：觸覺與音效即時觸發；字元鍵延到抬起才上屏（同系統鍵盤），其他鍵即時執行。
    /// 上屏次序嚴格按「按下」先後。同系統鍵盤邏輯：單獨一鍵按住要等抬起才上屏；
    /// 但若在它抬起前又按下另一鍵（雙指快打重疊），則連同新按下的這鍵一起立即上屏，新鍵不再等自己抬起。
    /// - Parameter alternative: 觸點落在兩鍵交界時的鄰鍵字母（相容介面）。
    @discardableResult
    func pressBegan(_ action: KeyAction, alternative: Character? = nil, time: Date = Date()) -> Int {
        let sample = alternative.flatMap { $0.isLetter ? KeyTouchSample(alt1: $0, penalty1: 1200) : nil }
        return pressBegan(action, touchSample: sample, time: time)
    }

    private static func isDeferredInputAction(_ action: KeyAction) -> Bool {
        switch action {
        case .character, .t9Key: true
        default: false
        }
    }

    @discardableResult
    func pressBegan(_ action: KeyAction, touchSample: KeyTouchSample?, time: Date = Date()) -> Int {
        if candidateDeleteMenu != nil { candidateDeleteMenu = nil }
        let isInputKey = Self.isDeferredInputAction(action)
        if let spaceTime = pendingSpaceTapTime {
            if isInputKey, time < spaceTime {
                // 雙指快打時前一字母／九鍵觸點更早（time < spaceTime），但因同幀批次或邊緣延遲晚於空白鍵送達：
                // 先補送該按鍵，再重新執行這顆空白鍵（組字中即選首選上屏，英文／大寫則維持待命於放開時補空白於字母之後）。
                pendingSpaceTapTime = nil
                pressCounter &+= 1
                feedback.keyDown(action)
                commitPendingPresses()
                handle(action, touchSample: touchSample)
                if isInlineDictionarySearchActive || session.isComposing {
                    handle(.space)
                } else {
                    pendingSpaceTapTime = spaceTime
                }
                return pressCounter
            }
            flushPendingSpaceIfNeeded()
        }
        if let returnTime = pendingReturnTapTime {
            if isInputKey, time < returnTime {
                pendingReturnTapTime = nil
                pressCounter &+= 1
                feedback.keyDown(action)
                commitPendingPresses()
                handle(action, touchSample: touchSample)
                pendingReturnTapTime = returnTime
                return pressCounter
            }
            flushPendingReturnIfNeeded()
        }
        if let variant = pendingVariantTap {
            if isInputKey, time < variant.time {
                pressCounter &+= 1
                feedback.keyDown(action)
                commitPendingPresses()
                handle(action, touchSample: touchSample)
                return pressCounter
            }
            flushPendingVariantIfNeeded()
        }
        if let flickCross = pendingFlickCrossTap {
            if isInputKey, time < flickCross.time {
                pressCounter &+= 1
                feedback.keyDown(action)
                commitPendingPresses()
                handle(action, touchSample: touchSample)
                return pressCounter
            }
            flushPendingFlickCrossIfNeeded()
        }
        pressCounter &+= 1
        feedback.keyDown(action)
        if isInputKey {
            if pendingPresses.isEmpty {
                pendingPresses.append((pressCounter, action, touchSample, time))
                if case .character(let c) = action {
                    prefetchIfComposingLetter(c, touchSample: touchSample)
                } else if case .t9Key(let digit, _) = action {
                    prefetchIfComposingT9Digit(digit)
                }
            } else {
                var due = pendingPresses + [(pressCounter, action, touchSample, time)]
                due.sort { $0.time == $1.time ? $0.token < $1.token : $0.time < $1.time }
                pendingPresses.removeAll()
                commitCharacterPresses(due)
            }
        } else {
            commitPendingPresses()
            handle(action, touchSample: touchSample)
        }
        return pressCounter
    }

    private func prefetchIfComposingLetter(_ c: String, touchSample: KeyTouchSample?) {
        if mode == .letters, !isEnglish, shift == .off, (activePanel == nil || isMandarinReverseLookup),
           c.count == 1, let ch = c.first, ch.isASCII, ch.isLowercase {
            session.prefetchLookup(appending: c, touchSample: touchSample)
        }
    }

    private func prefetchIfComposingT9Digit(_ digit: String) {
        if usesT9Grid, digit.count == 1, let ch = digit.first, ("2"..."9").contains(ch) {
            session.prefetchLookup(appending: digit, touchSample: nil)
        }
    }

    private func commitCharacterPresses(_ due: [(token: Int, action: KeyAction, touchSample: KeyTouchSample?, time: Date)]) {
        guard !due.isEmpty else { return }
        if due.count > 1,
           !isInlineDictionarySearchActive,
           activePanel != .clipboard,
           !showsKaomoji,
           !isEnglish,
           mode == .letters,
           shift == .off {
            var t9Batch: [String] = []
            var allT9 = true
            for press in due {
                if case .t9Key(let digit, _) = press.action,
                   digit.count == 1,
                   let ch = digit.first,
                   ("2"..."9").contains(ch) {
                    t9Batch.append(digit)
                } else {
                    allT9 = false
                    break
                }
            }
            if allT9 {
                showsSecondaryMenu = false
                session.typeT9DigitBatch(t9Batch)
                if !session.isComposing { isCandidatePanelExpanded = false }
                return
            }

            var batch: [(character: String, touchSample: KeyTouchSample?)] = []
            batch.reserveCapacity(due.count)
            var allSimple = true
            for press in due {
                if case .character(let c) = press.action,
                   c.count == 1,
                   let ch = c.first,
                   ch.isASCII,
                   ch.isLowercase {
                    batch.append((c, press.touchSample))
                } else {
                    allSimple = false
                    break
                }
            }
            if allSimple {
                showsSecondaryMenu = false
                session.typeBatch(batch)
                if !session.isComposing { isCandidatePanelExpanded = false }
                return
            }
        }
        for press in due {
            handle(press.action, touchSample: press.touchSample)
        }
    }

    /// 抬起：該鍵及所有比它先按下的鍵依序上屏。
    func pressEnded(_ token: Int, action: KeyAction) {
        guard let index = pendingPresses.firstIndex(where: { $0.token == token }) else { return }
        let due = Array(pendingPresses[...index])
        pendingPresses.removeFirst(index + 1)
        commitCharacterPresses(due)
    }

    /// 按下後手指滑出按鍵或手勢被系統中斷：該鍵不上屏（同系統鍵盤）。
    func pressCancelled(_ token: Int) {
        pendingPresses.removeAll { $0.token == token }
    }

    /// 查詢指定 `token` 是否仍在待上屏佇列中（尚未因雙指重疊提前提交）。
    func hasPendingPress(token: Int) -> Bool {
        pendingPresses.contains { $0.token == token }
    }

    /// 單指按住尚未上屏時滑入鄰鍵（Slide-to-Key）：原地更新待上屏字元並預熱新候選，不重複播放按鍵音。
    @discardableResult
    func retargetPendingPress(token: Int, to action: KeyAction, touchSample: KeyTouchSample?) -> Bool {
        guard let index = pendingPresses.firstIndex(where: { $0.token == token }) else { return false }
        guard pendingPresses[index].action != action else { return true }
        pendingPresses[index].action = action
        pendingPresses[index].touchSample = touchSample
        feedback.secondaryMenuSelectionChanged()
        if case .character(let c) = action {
            prefetchIfComposingLetter(c, touchSample: touchSample)
        } else if case .t9Key(let digit, _) = action {
            prefetchIfComposingT9Digit(digit)
        }
        return true
    }

    /// iPad 全寬鍵盤向下輕掃（Flick Down）抬起：若該按鍵仍在 `pendingPresses` 中（尚未因雙指重疊快打而作為普通字母提交），
    /// 則先依序提交更早按下的字元，再將本鍵替換為下滑符號字面量上屏。
    @discardableResult
    func commitFlickDown(token: Int, flick: String) -> Bool {
        guard let index = pendingPresses.firstIndex(where: { $0.token == token }) else { return false }
        let earlier = Array(pendingPresses[..<index])
        pendingPresses.removeFirst(index + 1)
        for press in earlier {
            handle(press.action, touchSample: press.touchSample)
        }
        handleFlickLiteral(flick)
        return true
    }

    /// 帶長按變體的標點鍵（如 iPad 第三行 `，` → `！`、`。` → `？`）向下輕掃抬起：
    /// 若尚未被雙指重疊提前提交，則改為輸出下滑符號字面量。
    @discardableResult
    func commitVariantFlickDown(_ flick: String) -> Bool {
        guard pendingVariantTap != nil else { return false }
        pendingVariantTap = nil
        cancelSecondaryMenu()
        commitPendingPresses()
        handleFlickLiteral(flick)
        return true
    }

    /// 下滑快捷符號一律按字面量輸出（即便是 `'` 也不當作組字分詞符；組字中自動與首選候選原子合併上屏）。
    private func handleFlickLiteral(_ flick: String) {
        showsSecondaryMenu = false
        if isInlineDictionarySearchActive {
            dictionaryQuery += flick
            refreshDictionaryResults()
            return
        }
        if activePanel == .clipboard {
            activePanel = nil
        }
        if showsKaomoji {
            showsKaomoji = false
        }
        session.insertLiteral(flick)
        if !session.isComposing {
            isCandidatePanelExpanded = false
        }
    }

    /// 執行任何非字元操作（空格、回車、選詞等）前，先把按住中的字元依序上屏，保持輸入次序。
    func commitPendingPresses() {
        guard !pendingPresses.isEmpty else { return }
        let due = pendingPresses
        pendingPresses.removeAll()
        commitCharacterPresses(due)
    }

    /// 按下地球鍵：先把待命中的空白／回車／標點／字元依序提交，收起符號二級選單並觸發按鍵回饋；
    /// 實際短按切換下隻鍵盤或長按／上滑彈出系統輸入法列表交由 `UIInputViewController.handleInputModeList(from:with:)` 處理。
    public func beginNextKeyboardPress() {
        flushPendingSpaceIfNeeded()
        flushPendingReturnIfNeeded()
        flushPendingVariantIfNeeded()
        flushPendingFlickCrossIfNeeded()
        commitPendingPresses()
        showsSecondaryMenu = false
        feedback.keyDown(.nextKeyboard)
    }

    /// 當 `usesLongPressReturnForNewline` 為 `true` 時按下 Enter：先觸發按鍵回饋並待命，短按放開時執行原動作，長按達閾值時執行強制換行。
    public func beginReturnPress(time: Date = Date()) {
        flushPendingSpaceIfNeeded()
        flushPendingVariantIfNeeded()
        flushPendingFlickCrossIfNeeded()
        commitPendingPresses()
        feedback.keyDown(.returnKey)
        isForcingNewlineReturn = false
        pendingReturnTapTime = time
    }

    /// 長按 Enter 達閾值時強制換行。
    public func triggerLongPressReturnNewline() {
        guard pendingReturnTapTime != nil else { return }
        pendingReturnTapTime = nil
        isForcingNewlineReturn = true
        feedback.keyRepeat(.returnKey)
        if isInlineDictionarySearchActive {
            activePanel = nil
            dictionaryQuery = ""
            dictionaryResults = []
        }
        session.forceNewline()
        if !session.isComposing { isCandidatePanelExpanded = false }
    }

    /// 放開 Enter：若尚未觸發長按強制換行，則執行原本的 Enter 行為。
    public func endReturnPress() {
        isForcingNewlineReturn = false
        if pendingReturnTapTime != nil {
            pendingReturnTapTime = nil
            handle(.returnKey)
        }
    }

    public func cancelReturnPress() {
        isForcingNewlineReturn = false
        pendingReturnTapTime = nil
    }

    private func flushPendingReturnIfNeeded() {
        isForcingNewlineReturn = false
        if pendingReturnTapTime != nil {
            pendingReturnTapTime = nil
            handle(.returnKey)
        }
    }

    /// 按下空白鍵：若正在組字（或詞典面板中），立即上屏首選候選並回傳 `true`（本次按壓已完成選詞，靜止停留不再自動進入空白鍵觸控板模式）；
    /// 否則先記錄觸點時間進入待命狀態並回傳 `false`，若長按或左右滑動則轉為游標觸控板模式，若直接放開則輸入空白。
    @discardableResult
    public func beginSpacePress(time: Date = Date()) -> Bool {
        flushPendingReturnIfNeeded()
        flushPendingVariantIfNeeded()
        flushPendingFlickCrossIfNeeded()
        commitPendingPresses()
        feedback.keyDown(.space)
        if isInlineDictionarySearchActive || session.isComposing {
            pendingSpaceTapTime = nil
            handle(.space)
            return true
        } else {
            pendingSpaceTapTime = time
            return false
        }
    }

    /// 長按空白鍵達閾值或開始水平滑動時，進入游標移動觸控板模式（隱藏按鍵文字，不輸出空白，僅觸發無聲刻度震動）。
    public func activateTrackpadMode() {
        pendingSpaceTapTime = nil
        if !isTrackpadMode {
            isTrackpadMode = true
            let hasControllableText = session.isComposing
                || (session.output?.canMoveCursor(by: -1) ?? false)
                || (session.output?.canMoveCursor(by: 1) ?? false)
            if hasControllableText {
                feedback.cursorMoved()
            }
        }
    }

    /// 在觸控板模式下按步數移動游標（僅當輸入框內在該方向有可控制的文字時才移動並觸發無聲刻度震動）。
    public func moveCursor(by offset: Int) {
        guard offset != 0 else { return }
        activateTrackpadMode()
        let canMove = session.isComposing || (session.output?.canMoveCursor(by: offset) ?? false)
        guard canMove else { return }
        session.moveCursor(by: offset)
        feedback.cursorMoved()
    }

    /// 放開空白鍵：若未進入觸控板模式且尚有待命空白，則輸出空白字元；否則結束觸控板模式。
    public func endSpacePress() {
        if isTrackpadMode {
            isTrackpadMode = false
            pendingSpaceTapTime = nil
        } else if pendingSpaceTapTime != nil {
            pendingSpaceTapTime = nil
            handle(.space)
        }
    }

    public func cancelSpacePress() {
        isTrackpadMode = false
        pendingSpaceTapTime = nil
    }

    private func flushPendingSpaceIfNeeded() {
        if pendingSpaceTapTime != nil {
            pendingSpaceTapTime = nil
            handle(.space)
        }
    }

    /// 長按刪除鍵連續刪除時每步調用：對齊倉輸入法（`repeat: .selectionChanged`），每刪除一個字元／音節先行觸發輕快選擇震動與退格音效；
    /// 當組字與輸入框游標前已無內容可刪時停止觸發震動。
    @discardableResult
    public func performRepeatDelete() -> Bool {
        if isInlineDictionarySearchActive {
            guard !dictionaryQuery.isEmpty else { return false }
            feedback.keyRepeat(.delete)
            handle(.delete)
            return true
        }
        let canDelete = session.isComposing || (session.output?.hasTextBeforeCursor ?? true)
        if canDelete {
            feedback.keyRepeat(.delete)
        }
        handle(.delete)
        return canDelete
    }

    public func handle(_ action: KeyAction) {
        handle(action, touchSample: nil)
    }

    func handle(_ action: KeyAction, alternative: Character?) {
        let sample = alternative.flatMap { $0.isLetter ? KeyTouchSample(alt1: $0, penalty1: 1200) : nil }
        handle(action, touchSample: sample)
    }

    func handle(_ action: KeyAction, touchSample: KeyTouchSample?) {
        showsSecondaryMenu = false
        if candidateDeleteMenu != nil { candidateDeleteMenu = nil }
        if isInlineDictionarySearchActive {
            handleDictionaryAction(action)
            return
        }
        if activePanel == .clipboard || (activePanel == .emoji && action != .delete && action != .emojiKeyboard) {
            activePanel = nil
        }
        if showsKaomoji { showsKaomoji = false }
        switch action {
        case .kaomoji:
            if session.isComposing { session.space() }
            session.clearPredictions()
            showsKaomoji = true
        case .emojiKeyboard:
            togglePanel(.emoji)
        case .character(let c):
            if isEnglish {
                session.insertLiteral(mode == .letters && shift != .off ? c.uppercased() : c)
                if shift == .once { shift = .off }
            } else if mode == .letters, !session.isComposing, shift != .off, c.first?.isLetter == true {
                session.insertLiteral(c.uppercased())
                if shift == .once { shift = .off }
            } else {
                session.type(c, touchSample: mode == .letters ? touchSample : nil)
            }
        case .t9Key(let digit, _):
            session.typeT9Digit(digit)
        case .t9Separator:
            if session.isComposing {
                session.type("'")
            }
        case .t9SeparatorOrKaomoji:
            if session.isComposing {
                session.type("'")
            } else {
                session.clearPredictions()
                showsKaomoji = true
            }
        case .t9SelectSyllable:
            if session.isComposing && session.hasSyllableOptions {
                session.toggleOrAdvanceSyllableSelection()
            } else {
                session.insertLiteral("。")
            }
        case .t9EnglishMode:
            if session.isComposing { session.space() }
            session.clearPredictions()
            clearAllKeyPressStates()
            shift = .off
            isEnglish = true
        case .exitEnglishMode:
            session.clearPredictions()
            clearAllKeyPressStates()
            shift = .off
            isEnglish = false
        case .tallReturnBottom:
            session.returnKey()
        case .shift:
            if isSeparatorKeyActive {
                session.type("'")
            } else {
                let now = Date()
                if now.timeIntervalSince(lastShiftTap) < 0.3 {
                    shift = .locked
                } else {
                    shift = shift == .off ? .once : .off
                }
                lastShiftTap = now
            }
        case .delete:
            session.deleteBackward()
        case .space:
            session.space()
        case .returnKey:
            session.returnKey()
        case .nextKeyboard:
            onNextKeyboard?()
        case .dismissKeyboard:
            onDismissKeyboard?()
        case .mode(let newMode):
            if mode != newMode {
                clearAllKeyPressStates()
            }
            mode = newMode
        case .spacer:
            break
        }
        if !session.isComposing { isCandidatePanelExpanded = false }
    }

    private func handleDictionaryAction(_ action: KeyAction) {
        switch action {
        case .character(let c):
            if c == "´" {
                guard let last = dictionaryQuery.last, last.isASCII, last.isLetter else { return }
                dictionaryQuery += "´"
            } else {
                dictionaryQuery += c.lowercased()
            }
            refreshDictionaryResults()
        case .shift:
            if !dictionaryQuery.isEmpty, !dictionaryQuery.hasSuffix("'"), !dictionaryQuery.hasSuffix("´") {
                dictionaryQuery += "'"
                refreshDictionaryResults()
            }
        case .delete:
            if !dictionaryQuery.isEmpty {
                dictionaryQuery.removeLast()
                refreshDictionaryResults()
            } else {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                    activePanel = nil
                }
            }
        case .space:
            if let first = dictionaryResults.first {
                selectDictionaryEntry(first)
            }
        case .returnKey:
            withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                activePanel = nil
            }
        case .nextKeyboard:
            onNextKeyboard?()
        case .dismissKeyboard:
            activePanel = nil
            onDismissKeyboard?()
        case .mode(let newMode):
            if mode != newMode {
                clearAllKeyPressStates()
            }
            mode = newMode
        case .emojiKeyboard:
            togglePanel(.emoji)
        case .kaomoji, .spacer, .t9Key, .t9Separator, .t9SeparatorOrKaomoji, .t9SelectSyllable, .t9EnglishMode, .exitEnglishMode, .tallReturnBottom:
            break
        }
    }

    public func closeEmojiKeyboard() {
        feedback.uiTap()
        clearAllKeyPressStates()
        if activePanel == .emoji {
            var tx = Transaction()
            tx.animation = nil
            withTransaction(tx) {
                activePanel = nil
            }
        }
    }

    public func togglePanel(_ panel: ToolbarPanel) {
        feedback.uiTap()
        showsSecondaryMenu = false
        candidateDeleteMenu = nil
        clearAllKeyPressStates()
        if activePanel == panel {
            if panel == .dictionary {
                deactivateMandarinReverseLookup()
            }
            if panel == .emoji {
                var tx = Transaction()
                tx.animation = nil
                withTransaction(tx) {
                    activePanel = nil
                }
            } else {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                    activePanel = nil
                }
            }
            return
        }
        if activePanel == .dictionary {
            deactivateMandarinReverseLookup()
        }
        showsKaomoji = false
        isCandidatePanelExpanded = false
        if panel == .emoji {
            if session.isComposing {
                session.space()
            }
            session.clearPredictions()
            var tx = Transaction()
            tx.animation = nil
            withTransaction(tx) {
                activePanel = .emoji
            }
            return
        }
        if panel == .clipboard {
            ClipboardHistoryStore.shared.syncNow()
        } else {
            ClipboardHistoryStore.shared.reload()
        }
        if panel == .dictionary {
            mode = .letters
            if !session.rawInput.isEmpty {
                dictionaryQuery = session.rawInput
                session.reset()
            } else if dictionaryQuery.isEmpty, let ctx = contextLookupCandidate {
                dictionaryQuery = ctx
            }
            refreshDictionaryResults()
        }
        withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
            activePanel = panel
        }
    }

    public var contextLookupCandidate: String? {
        session.output?.contextTextForLookup
    }

    public func setDictionaryQuery(_ query: String) {
        dictionaryQuery = query
        refreshDictionaryResults()
    }

    /// 詞典搜尋框顯示字串（將尾隨「´」即時渲染為主元音重音符號，如 `thaon´` → `tháon`）。
    public var formattedDictionaryQuery: String {
        let activeScheme = (session.engine as? NaviLexiconEngine)?.options.scheme ?? .wugniu
        return Wugniu.formatRawInputWithTone(dictionaryQuery, scheme: activeScheme)
    }

    public func refreshDictionaryResults() {
        if let lexEngine = session.engine as? NaviLexiconEngine {
            var opts = lexEngine.options
            opts.script = script
            opts.toneKeyEnabled = toneKeyEnabled
            opts.strictToneInput = strictToneInput
            lexEngine.options = opts
            dictionaryResults = lexEngine.searchLexicon(dictionaryQuery, limit: 40)
            return
        }
        if let sampleEngine = session.engine as? SampleLexiconEngine {
            let q = dictionaryQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if q.isEmpty {
                dictionaryResults = Array(sampleEngine.entries.prefix(20))
            } else {
                dictionaryResults = sampleEngine.entries.filter {
                    $0.text.contains(q)
                        || $0.reading.replacingOccurrences(of: " ", with: "").hasPrefix(q)
                        || ($0.comment?.contains(q) ?? false)
                }
            }
        }
    }

    public func selectDictionaryEntry(_ entry: LexiconEntry) {
        feedback.candidateSelected()
        session.insertLiteral(entry.text)
        withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
            activePanel = nil
        }
    }

    public func insertClipboardItem(_ item: ClipboardItem) {
        feedback.candidateSelected()
        session.insertLiteral(item.text)
        withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
            activePanel = nil
        }
    }

    public func selectSyllableOption(_ option: SyllableOption) {
        candidateDeleteMenu = nil
        flushPendingSpaceIfNeeded()
        flushPendingReturnIfNeeded()
        flushPendingVariantIfNeeded()
        flushPendingFlickCrossIfNeeded()
        commitPendingPresses()
        feedback.candidateSelected()
        session.selectSyllableOption(option)
    }

    public func select(_ candidate: Candidate) {
        candidateDeleteMenu = nil
        flushPendingSpaceIfNeeded()
        flushPendingReturnIfNeeded()
        flushPendingVariantIfNeeded()
        flushPendingFlickCrossIfNeeded()
        commitPendingPresses()
        feedback.candidateSelected()
        if showsKaomoji {
            session.insertLiteral(candidate.text)
            showsKaomoji = false
            isCandidatePanelExpanded = false
            return
        }
        session.select(candidate)
        if !session.isComposing { isCandidatePanelExpanded = false }
    }

    public func dismissPredictions() {
        candidateDeleteMenu = nil
        showsKaomoji = false
        feedback.uiTap()
        session.clearPredictions()
        isCandidatePanelExpanded = false
    }

    public func toggleScript() {
        candidateDeleteMenu = nil
        feedback.uiTap()
        showsKaomoji = false
        session.clearPredictions()
        if isMandarinReverseLookup {
            script = (script == .traditional) ? .simplified : .traditional
        } else if isEnglish {
            isEnglish = false
            script = .traditional
        } else if script == .traditional {
            script = .simplified
        } else {
            isEnglish = true
        }
        NaviSettingsStore.defaults.set(script.rawValue, forKey: NaviSettingsKey.script)
        let targetScript = script
        session.updateEngineOptions { $0.script = targetScript }
        if isMandarinReverseLookup {
            for i in committedReverseLookupBlocks.indices {
                let trad = committedReverseLookupBlocks[i].traditionalText
                committedReverseLookupBlocks[i].text = session.engine.convertToActiveScript(trad)
            }
            if session.isComposing {
                session.expandCandidatesIfNeeded()
            }
        } else if activePanel == .dictionary {
            refreshDictionaryResults()
        }
    }
}
