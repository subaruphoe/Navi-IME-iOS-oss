#if canImport(UIKit) && !os(watchOS)
import NaviCore
import NaviKeyboardUI
import NaviLexiconData
import SwiftUI
import UIKit

/// 鍵盤擴展的基底控制器。擴展內只需：
/// ```swift
/// final class KeyboardViewController: NaviInputViewController {}
/// ```
open class NaviInputViewController: UIInputViewController {
    public private(set) lazy var session = InputSession(engine: makeEngine())
    public private(set) lazy var keyboardModel = KeyboardViewModel(session: session)

    private var hostingController: UIHostingController<AnyView>?
    private var heightConstraint: NSLayoutConstraint?
    private var isHostConnected = false
    private lazy var proxyOutput = ProxyTextOutput(controller: self)
    nonisolated(unsafe) private var hostResignObserver: NSObjectProtocol?
    nonisolated(unsafe) private var hostBackgroundObserver: NSObjectProtocol?

    deinit {
        if let hostResignObserver {
            NotificationCenter.default.removeObserver(hostResignObserver)
        }
        if let hostBackgroundObserver {
            NotificationCenter.default.removeObserver(hostBackgroundObserver)
        }
    }

    /// 默認使用打包的 navi.sqlite；子類可覆寫。
    open func makeEngine() -> any InputEngine {
        NaviLexiconData.makeEngine()
    }

    open var theme: NaviKeyboardTheme {
        .theme(for: keyboardModel.skin, layoutClass: keyboardModel.layoutClass)
    }

    open override func viewDidLoad() {
        super.viewDidLoad()

        // 背景交給系統（iOS 26/27 鍵盤自帶 Liquid Glass 毛玻璃），保持全透明；自訂皮膚由 NaviKeyboardView 內部以上下細漸變融入毛玻璃
        view.backgroundColor = .clear
        inputView?.backgroundColor = .clear

        session.output = proxyOutput
        // 候選在背景查詢，敲擊時主線程只更新拼音與按鍵狀態
        session.usesAsyncLookup = true
        // 鍵盤一出現就在背景預熱詞庫（普通話詞表、SQLite 頁快取、聯想索引），首次按鍵與上屏不再冷啟動
        session.warmUpEngine()
        // 宿主退至非活躍／背景時非阻塞刷盤打字記憶（一律用 queue: nil 避免同步跨執行緒通知阻塞）
        hostResignObserver = NotificationCenter.default.addObserver(
            forName: .NSExtensionHostWillResignActive,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                (self?.session.engine as? NaviLexiconEngine)?.memory.flushAsync()
            }
        }
        hostBackgroundObserver = NotificationCenter.default.addObserver(
            forName: .NSExtensionHostDidEnterBackground,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                (self?.session.engine as? NaviLexiconEngine)?.memory.flushAsync()
            }
        }
        keyboardModel.feedback = HapticKeyFeedback.shared
        keyboardModel.onNextKeyboard = { [weak self] in self?.advanceToNextInputMode() }
        keyboardModel.onHandleInputModeList = { [weak self] view, event in
            self?.handleInputModeList(from: view, with: event)
        }
        keyboardModel.onDismissKeyboard = { [weak self] in self?.dismissKeyboard() }
        keyboardModel.onOpenSettings = { [weak self] in self?.openContainerAppSettings() }
        keyboardModel.onAttachVoiceWebView = { [weak self] wv in
            guard let self else { return }
            self.keyboardModel.voiceWebEngine.attachWebViewIfUnparented(into: self.view)
        }
        keyboardModel.onPreferredHeightChange = { [weak self] height in
            guard let self, let constraint = self.heightConstraint, abs(constraint.constant - height) > 0.01 else { return }
            constraint.constant = height
            self.view.setNeedsLayout()
        }

        let root = NaviKeyboardView(model: keyboardModel)
            .naviKeyboardTheme(theme)
        let host = UIHostingController(rootView: AnyView(root))
        host.view.backgroundColor = .clear
        host.sizingOptions = []
        // 允許多指同時按鍵（兩指交替快打時第二指不被吞掉）
        host.view.isMultipleTouchEnabled = true
        view.isMultipleTouchEnabled = true
        addChild(host)
        view.addSubview(host.view)
        host.view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: view.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        host.didMove(toParent: self)
        hostingController = host

        let initialHeight = keyboardModel.preferredHeight(for: theme)
        let height = view.heightAnchor.constraint(equalToConstant: initialHeight)
        // 必須高於系統給鍵盤的默認高度約束，否則改 constant 無效（推薦欄會被擠出可見範圍）
        height.priority = UILayoutPriority(999)
        height.isActive = true
        heightConstraint = height
    }

    open override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        NaviSettingsStore.defaults.set(true, forKey: "navi.keyboardHasAppeared")
        ClipboardHistoryStore.shared.hostContextProvider = { [weak self] in
            guard let proxy = self?.textDocumentProxy else { return (nil, nil, nil) }
            return (
                proxy.documentContextBeforeInput,
                proxy.selectedText,
                proxy.documentContextAfterInput
            )
        }
        ClipboardHistoryStore.shared.startMonitoring()
        // 每次鍵盤出現時重新讀取 App Group 設定，讓 App 內的修改即時生效（排入引擎佇列套用，主線程不爭用引擎鎖）
        var options = EngineOptions.load()
        options.isMandarinMode = keyboardModel.isMandarinMode
        session.updateEngineOptions { $0 = options }
        session.reloadEngineMemoryIfNeeded()
        keyboardModel.script = options.script
        keyboardModel.reloadPreferences()
        keyboardModel.hasHostFullAccess = hasFullAccess
        let initialWidth = view.bounds.width > 0 ? view.bounds.width : (view.window?.bounds.width ?? 0)
        syncLayoutClass(for: initialWidth)
        let defaults = NaviSettingsStore.defaults
        let inline = defaults.object(forKey: NaviSettingsKey.inlinePreedit) as? Bool ?? true
        session.usesInlinePreedit = inline
        keyboardModel.showsPreeditInBar = !inline
        keyboardModel.showsKeyCallouts = defaults.object(forKey: NaviSettingsKey.keyCallouts) as? Bool ?? false
        keyboardModel.letterLayout = defaults.string(forKey: NaviSettingsKey.letterLayout).flatMap(LetterLayout.init(rawValue:)) ?? .qwerty
        let targetHeight = keyboardModel.preferredHeight(for: theme)
        if let constraint = heightConstraint, abs(constraint.constant - targetHeight) > 0.01 {
            constraint.constant = targetHeight
        }
        HapticKeyFeedback.shared.reloadSettings()
        HapticKeyFeedback.shared.prepare()
        syncReturnKeyType()
        #if canImport(WebKit)
        keyboardModel.attachVoiceCaptureIfPermitted(into: view)
        #endif
    }

    open override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        isHostConnected = true
        keyboardModel.showsNextKeyboardKey = needsInputModeSwitchKey
        disableSystemGestureTouchDelayIfNeeded()
        #if canImport(WebKit)
        keyboardModel.attachVoiceCaptureIfPermitted(into: view)
        #endif
    }

    open override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        disableSystemGestureTouchDelayIfNeeded()
    }

    /// 系統在鍵盤視窗（`_UIHostedWindow`）與宿主容器上掛有邊緣手勢閘門（`_UISystemGestureGateGestureRecognizer` 等），預設 `delaysTouchesBegan`，
    /// 且每次切換輸入框時 `_UIViewServiceViewControllerOperator` 會在同一 `window` 上重新掛載新手勢實例；
    /// 必須每次出現與佈局後即時清除 `delaysTouchesBegan`／`delaysTouchesEnded`，防止快速連點被系統手勢閘門延遲或吞沒。
    private func disableSystemGestureTouchDelayIfNeeded() {
        guard view.window != nil else { return }
        var current: UIView? = hostingController?.view ?? view
        while let node = current {
            for recognizer in node.gestureRecognizers ?? [] {
                if recognizer.delaysTouchesBegan {
                    recognizer.delaysTouchesBegan = false
                }
                if recognizer.delaysTouchesEnded {
                    recognizer.delaysTouchesEnded = false
                }
            }
            current = node.superview
        }
    }

    open override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        isHostConnected = false
        keyboardModel.handleKeyboardWillDisappear()
        ClipboardHistoryStore.shared.stopMonitoring()
        // 打字記憶平時延遲存檔；鍵盤收起時排入背景存檔佇列立即寫入，不阻塞主線程收起動畫
        (session.engine as? NaviLexiconEngine)?.memory.flushAsync()
        // 鍵盤擴展記憶體上限約 170MB：收起時釋放可重建的快取，下次打字再按需重建
        session.trimEngineMemory()
    }

    open override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        keyboardModel.trimVoiceEngineMemoryIfLoaded()
        if !session.isComposing && keyboardModel.voiceBigBangState.phase == .idle {
            session.trimEngineMemory()
        }
    }

    open override func viewWillLayoutSubviews() {
        super.viewWillLayoutSubviews()
        if isHostConnected, view.window != nil {
            keyboardModel.showsNextKeyboardKey = needsInputModeSwitchKey
        }
        syncLayoutClass(for: view.bounds.width)
    }

    private func syncLayoutClass(for width: CGFloat) {
        guard width > 0 else { return }
        let isPad = traitCollection.userInterfaceIdiom == .pad
        let nextClass = NaviKeyboardTheme.resolveLayoutClass(isPadIdiom: isPad, containerWidth: width)
        if keyboardModel.layoutClass != nextClass {
            keyboardModel.layoutClass = nextClass
            let targetHeight = keyboardModel.preferredHeight(for: theme)
            if let constraint = heightConstraint, abs(constraint.constant - targetHeight) > 0.01 {
                constraint.constant = targetHeight
            }
        }
    }

    open override func selectionWillChange(_ textInput: (any UITextInput)?) {
        super.selectionWillChange(textInput)
    }

    open override func selectionDidChange(_ textInput: (any UITextInput)?) {
        super.selectionDidChange(textInput)
        if !session.isComposing {
            ClipboardHistoryStore.shared.notifyHostInteraction()
        }
    }

    open override func textWillChange(_ textInput: (any UITextInput)?) {
        super.textWillChange(textInput)
        if !session.isComposing {
            syncReturnKeyType()
        }
    }

    open override func textDidChange(_ textInput: (any UITextInput)?) {
        super.textDidChange(textInput)
        if session.isComposing && session.overrideOutput == nil {
            let now = ProcessInfo.processInfo.systemUptime
            let proxy = textDocumentProxy
            let isProxyCompletelyEmpty = !proxy.hasText
                && (proxy.documentContextBeforeInput ?? "").isEmpty
                && (proxy.documentContextAfterInput ?? "").isEmpty
                && (proxy.selectedText ?? "").isEmpty
            if isProxyCompletelyEmpty && (now - proxyOutput.lastMutationUptime) > 0.20 {
                session.handleExternalHostClear()
                keyboardModel.clearAllKeyPressStates()
            }
        }
        if !session.isComposing && session.overrideOutput == nil {
            ClipboardHistoryStore.shared.notifyHostInteraction()
        }
        syncReturnKeyType()
    }

    private func syncReturnKeyType() {
        let kind = ReturnKeyKind(returnKeyType: textDocumentProxy.returnKeyType ?? .default)
        if keyboardModel.returnKeyKind != kind {
            keyboardModel.returnKeyKind = kind
        }
    }

    private func openContainerAppSettings() {
        NaviSettingsStore.defaults.set(true, forKey: "navi.openSettingsRequested")
        guard let url = URL(string: "navi://settings") else { return }
        var responder: UIResponder? = self
        while let current = responder {
            if let app = current as? UIApplication {
                app.open(url, options: [:], completionHandler: nil)
                return
            }
            responder = current.next
        }
        extensionContext?.open(url, completionHandler: nil)
    }
}

@MainActor
final class ProxyTextOutput: TextOutput {
    weak var controller: UIInputViewController?
    /// 同一主線程事件循環內是否剛執行過 `unmarkText()`。
    /// iOS 的 `UITextDocumentProxy`（`TIKeyboardOutput`）在同一同步批次中：
    /// 1. 會把 `insertText` 排在 `setMarkedText + unmarkText` 之前執行；
    /// 2. 單一批次只有一個 `markedText` 槽位，同幀再次 `setMarkedText` 會覆蓋尚未送出的確定文字。
    /// 因此一旦本輪已執行 `unmarkText()`，同輪後續對 proxy 的寫入延至下一主線程 tick 依序送出。
    private var unmarkedInCurrentTurn = false
    private var deferredOperations: [() -> Void] = []
    private(set) var lastMutationUptime: TimeInterval = 0

    init(controller: UIInputViewController) {
        self.controller = controller
    }

    private func recordMutation() {
        lastMutationUptime = ProcessInfo.processInfo.systemUptime
    }

    private func performOrDefer(_ op: @escaping () -> Void) {
        if unmarkedInCurrentTurn {
            deferredOperations.append(op)
        } else {
            op()
        }
    }

    private func drainDeferredOperations() {
        unmarkedInCurrentTurn = false
        guard !deferredOperations.isEmpty else { return }
        let ops = deferredOperations
        deferredOperations.removeAll()
        for op in ops {
            op()
            if unmarkedInCurrentTurn {
                // 若排隊操作中又觸發了一次 unmarkText，剩餘操作留到再下一輪送出
                break
            }
        }
    }

    func insert(_ text: String) {
        guard !text.isEmpty else { return }
        recordMutation()
        performOrDefer { [weak self] in
            self?.recordMutation()
            self?.controller?.textDocumentProxy.insertText(text)
        }
    }

    func deleteBackward() {
        recordMutation()
        performOrDefer { [weak self] in
            self?.recordMutation()
            self?.controller?.textDocumentProxy.deleteBackward()
        }
    }

    var supportsMarkedText: Bool { true }

    func setMarkedText(_ text: String) {
        setMarkedText(text, selectedUTF16Offset: nil)
    }

    func setMarkedText(_ text: String, selectedUTF16Offset: Int?) {
        recordMutation()
        performOrDefer { [weak self] in
            self?.recordMutation()
            let maxLen = (text as NSString).length
            let loc = min(max(selectedUTF16Offset ?? maxLen, 0), maxLen)
            self?.controller?.textDocumentProxy.setMarkedText(text, selectedRange: NSRange(location: loc, length: 0))
        }
    }

    func unmarkText() {
        recordMutation()
        if unmarkedInCurrentTurn {
            deferredOperations.append { [weak self] in
                self?.unmarkNow()
            }
            return
        }
        unmarkNow()
    }

    private func unmarkNow() {
        recordMutation()
        controller?.textDocumentProxy.unmarkText()
        unmarkedInCurrentTurn = true
        DispatchQueue.main.async { [weak self] in
            self?.drainDeferredOperations()
        }
    }

    var contextTextForLookup: String? {
        if let selected = controller?.textDocumentProxy.selectedText?.trimmingCharacters(in: .whitespacesAndNewlines),
           !selected.isEmpty {
            return String(selected.prefix(8))
        }
        if let before = controller?.textDocumentProxy.documentContextBeforeInput?.trimmingCharacters(in: .whitespacesAndNewlines),
           !before.isEmpty {
            return String(before.suffix(4))
        }
        return nil
    }

    var hasTextBeforeCursor: Bool {
        guard let proxy = controller?.textDocumentProxy else { return false }
        if let before = proxy.documentContextBeforeInput, !before.isEmpty {
            return true
        }
        if let selected = proxy.selectedText, !selected.isEmpty {
            return true
        }
        return proxy.hasText
    }

    func canMoveCursor(by offset: Int) -> Bool {
        guard offset != 0, let proxy = controller?.textDocumentProxy else { return false }
        if let selected = proxy.selectedText, !selected.isEmpty {
            return true
        }
        if offset < 0 {
            if let before = proxy.documentContextBeforeInput, !before.isEmpty {
                return true
            }
            return false
        } else {
            if let after = proxy.documentContextAfterInput, !after.isEmpty {
                return true
            }
            return false
        }
    }

    func adjustCursor(by offset: Int) {
        guard offset != 0 else { return }
        controller?.textDocumentProxy.adjustTextPosition(byCharacterOffset: offset)
    }

    @discardableResult
    func replaceTrailingText(expectedSuffix: String, with replacement: String) -> Bool {
        guard !expectedSuffix.isEmpty, let proxy = controller?.textDocumentProxy else { return false }
        // 校驗宿主游標前的可見尾端是否仍與剛上屏的語音句尾一致
        if let before = proxy.documentContextBeforeInput, !before.isEmpty {
            let checkLen = min(before.count, expectedSuffix.count)
            if checkLen > 0, before.suffix(checkLen) != expectedSuffix.suffix(checkLen) {
                return false
            }
        }
        recordMutation()
        performOrDefer { [weak self] in
            guard let self, let p = self.controller?.textDocumentProxy else { return }
            self.recordMutation()
            for _ in 0..<expectedSuffix.count {
                p.deleteBackward()
            }
            if !replacement.isEmpty {
                p.insertText(replacement)
            }
        }
        return true
    }
}
#endif

