import Foundation
import Observation

#if canImport(UIKit)
import UIKit
#endif

/// 單條剪貼簿歷史記錄。
public struct ClipboardItem: Codable, Hashable, Identifiable, Sendable {
    public var id: String
    public var text: String
    public var copiedAt: Date

    public init(id: String = UUID().uuidString, text: String, copiedAt: Date = Date()) {
        self.id = id
        self.text = text
        self.copiedAt = copiedAt
    }
}

/// 跨 App 與鍵盤擴展共用的剪貼簿歷史儲存與監聽器（透過 App Group `UserDefaults` 同步）。
///
/// 隱私與系統橫幅保護設計：
/// 1. **被動監聽零橫幅**：打字與一般鍵盤活動期間（`startMonitoring`、`notifyHostInteraction`、`UIPasteboard.changedNotification`），
///    絕不讀取 `UIPasteboard.general.string`／`.strings`／`.urls` 內容（僅查詢不觸發橫幅的 `changeCount`、`hasStrings`、`hasURLs` 元數據，
///    並搭配 `textDocumentProxy` 零權限捕獲當前輸入框內的複製／剪下），徹底消除打字時無故彈出 `"Navi IME pasted from …"`。
/// 2. **主動打開剪貼簿單次嘗試保證**：僅當用戶主動點開鍵盤「剪貼簿」面板或主 App「管理剪貼簿」（`syncNow()`）時，
///    才對每個新的 `changeCount` 嘗試讀取一次系統剪貼簿（完整支援 Mac 通用剪貼簿多項目富文本、附件佔位符清理與 URL），
///    並將 `lastAttemptedChangeCountKey` 持久化至 App Group `UserDefaults`，確保同一 `changeCount` 無論被攔截或為空內容都絕不重試第二次。
@MainActor
@Observable
public final class ClipboardHistoryStore {
    public static let shared = ClipboardHistoryStore()

    public static let storageKey = "navi.clipboardHistory"
    public static let pinnedStorageKey = "navi.clipboardPinned"
    public static let lastRecordedChangeCountKey = "navi.clipboardLastChangeCount"
    public static let lastAttemptedChangeCountKey = "navi.clipboardLastAttemptedChangeCount"
    public static let maxItems = 30

    public enum PinResult: Equatable, Sendable {
        case pinned
        case unpinned
        case alreadyPinned
    }

    public enum SystemPasteboardReadOutcome: Equatable, Sendable {
        case found(String)
        case emptyContent
        case blocked
    }

    public private(set) var items: [ClipboardItem] = []
    /// 「鉚牢」欄目：永久保存，不受 `maxItems` 上限淘汰，亦不會被 `clear()` 清空。
    public private(set) var pinnedItems: [ClipboardItem] = []
    /// 當系統剪貼簿（含 Mac 通用剪貼簿）有新文字或連結、但因未開啟「從其他 App 貼上 → 允許」而被系統攔截自動讀取時為 `true`。
    public private(set) var hasPendingSystemPasteboard: Bool = false

    /// 由 `NaviInputViewController` 注入，提供宿主輸入框當前的 `(before, selected, after)` 上下文。
    @ObservationIgnored public var hostContextProvider: (() -> (before: String?, selected: String?, after: String?))?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var lastLoadedClipboardCounter: Int?
    @ObservationIgnored private var lastSeenChangeCount: Int = -1
    @ObservationIgnored private var pollTimer: Timer?
    @ObservationIgnored private var isObserversRegistered = false
    @ObservationIgnored private var isProcessActive = false

    @ObservationIgnored private var currentHostSelectedText: String?
    @ObservationIgnored private var lastNonEmptyHostSelectedText: String?
    @ObservationIgnored private var lastNonEmptyHostSelectedAt: Date = .distantPast
    @ObservationIgnored private var currentHostFullContext: String = ""
    @ObservationIgnored private var lastHostContextShrinkDiff: String?
    @ObservationIgnored private var lastHostContextShrinkAt: Date = .distantPast
    /// 打字活躍冷卻截止時間（`systemUptime`）：敲鍵期間跳過高頻剪貼簿跨進程 XPC 與宿主全文比對，消除打字微卡頓。
    @ObservationIgnored private var typingCooldownUntil: TimeInterval = 0

    public init(defaults: UserDefaults = NaviSettingsStore.defaults) {
        self.defaults = defaults
        reload()
    }

    /// 清理富文本附件佔位符（`U+FFFC` Object Replacement Character，常見於 macOS 備忘錄／郵件／網頁通用剪貼簿）。
    public static func cleanPasteboardString(_ raw: String) -> String {
        raw.replacingOccurrences(of: "\u{FFFC}", with: "")
    }

    /// 從多段剪貼簿文字與 URL 列表中提取有效內容（支援 Mac 通用剪貼簿多項目富文本與純連結複製）。
    public static func extractCleanedText(strings: [String]?, urls: [URL]?, itemStrings: [String] = []) -> String? {
        if let strings, !strings.isEmpty {
            let nonEmptySegments = strings
                .map(cleanPasteboardString)
                .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            if !nonEmptySegments.isEmpty {
                return nonEmptySegments.count == 1 ? nonEmptySegments[0] : nonEmptySegments.joined(separator: "\n")
            }
        }
        if let urls, !urls.isEmpty {
            let urlStrings = urls
                .map(\.absoluteString)
                .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            if !urlStrings.isEmpty {
                return urlStrings.count == 1 ? urlStrings[0] : urlStrings.joined(separator: "\n")
            }
        }
        if !itemStrings.isEmpty {
            let cleanedItems = itemStrings
                .map(cleanPasteboardString)
                .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            if !cleanedItems.isEmpty {
                return cleanedItems[0]
            }
        }
        return nil
    }

    /// 從 App Group 重新載入歷史記錄與「鉚牢」項目（以 `clipboardCounter` 快速短路，避免每次按鍵或輪詢重複解碼 JSON）。
    public func reload() {
        let currentCounter = defaults.integer(forKey: NaviSettingsKey.clipboardCounter)
        if let lastLoadedClipboardCounter, lastLoadedClipboardCounter == currentCounter {
            return
        }
        lastLoadedClipboardCounter = currentCounter

        if let data = defaults.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode([ClipboardItem].self, from: data) {
            if items != decoded {
                items = decoded
            }
        } else if !items.isEmpty {
            items = []
        }

        if let pinnedData = defaults.data(forKey: Self.pinnedStorageKey),
           let decodedPinned = try? JSONDecoder().decode([ClipboardItem].self, from: pinnedData) {
            if pinnedItems != decodedPinned {
                pinnedItems = decodedPinned
            }
        } else if !pinnedItems.isEmpty {
            pinnedItems = []
        }
    }

    /// 記錄一段新複製的文字（自動去重並置頂）。
    /// 無論傳入文字是否僅含空白或附件佔位符，只要提供了 `changeCount` 即刻推進 `lastRecordedChangeCountKey` 與 `lastAttemptedChangeCountKey`，
    /// 徹底杜絕空字串／富文本佔位符導致重複讀取系統剪貼簿的無限循環。
    public func record(_ rawText: String, changeCount: Int? = nil) {
        if let changeCount {
            defaults.set(changeCount, forKey: Self.lastRecordedChangeCountKey)
            defaults.set(changeCount, forKey: Self.lastAttemptedChangeCountKey)
        }
        hasPendingSystemPasteboard = false

        let cleaned = Self.cleanPasteboardString(rawText)
        let trimmed = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        reload()
        if items.first?.text == cleaned {
            return
        }
        items.removeAll { $0.text == cleaned }
        items.insert(ClipboardItem(text: cleaned), at: 0)
        if items.count > Self.maxItems {
            items = Array(items.prefix(Self.maxItems))
        }
        persist()
    }

    /// 評估單次系統剪貼簿讀取結果並更新持久化的 `changeCount` 水位（供正式環境與單元測試共用驗證）。
    public func applySystemPasteboardReadOutcome(
        _ outcome: SystemPasteboardReadOutcome,
        changeCount: Int,
        fallbackHostText: String? = nil
    ) {
        defaults.set(changeCount, forKey: Self.lastAttemptedChangeCountKey)
        switch outcome {
        case .found(let text):
            record(text, changeCount: changeCount)
        case .emptyContent:
            defaults.set(changeCount, forKey: Self.lastRecordedChangeCountKey)
            hasPendingSystemPasteboard = false
        case .blocked:
            if let fallback = fallbackHostText,
               !Self.cleanPasteboardString(fallback).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                record(fallback, changeCount: changeCount)
            } else {
                hasPendingSystemPasteboard = true
            }
        }
    }

    /// 查詢給定 `changeCount` 是否仍允許嘗試一次程式化讀取（尚未記錄且從未嘗試過該 `changeCount`）。
    public func shouldAttemptSystemPasteboardRead(forChangeCount currentCount: Int) -> Bool {
        let recordedCount = defaults.object(forKey: Self.lastRecordedChangeCountKey) as? Int ?? -1
        if currentCount == recordedCount { return false }
        let attemptedCount = defaults.object(forKey: Self.lastAttemptedChangeCountKey) as? Int ?? -1
        return currentCount != attemptedCount
    }

    /// 檢查指定文字是否已在「鉚牢」欄中。
    public func isPinned(text: String) -> Bool {
        pinnedItems.contains { $0.text == text }
    }

    /// 將指定文字加入「鉚牢」欄（永久保存）。
    @discardableResult
    public func pin(_ rawText: String) -> PinResult {
        let cleaned = Self.cleanPasteboardString(rawText)
        let trimmed = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .alreadyPinned }
        reload()
        if pinnedItems.contains(where: { $0.text == cleaned }) {
            return .alreadyPinned
        }
        pinnedItems.insert(ClipboardItem(text: cleaned), at: 0)
        persist()
        return .pinned
    }

    /// 切換某條記錄的「鉚牢」狀態：已鉚牢則取消鉚牢，未鉚牢則加入鉚牢。
    @discardableResult
    public func togglePin(for item: ClipboardItem) -> PinResult {
        reload()
        if isPinned(text: item.text) {
            unpin(text: item.text)
            return .unpinned
        }
        return pin(item.text)
    }

    /// 取消鉚牢（按 ID）：從「鉚牢」移除；若一般複製記錄中尚無該文字，放回複製記錄頂端以免誤觸遺失。
    public func unpin(id: String) {
        reload()
        guard let idx = pinnedItems.firstIndex(where: { $0.id == id }) else { return }
        let removed = pinnedItems.remove(at: idx)
        if !items.contains(where: { $0.text == removed.text }) {
            items.insert(ClipboardItem(text: removed.text), at: 0)
            if items.count > Self.maxItems {
                items = Array(items.prefix(Self.maxItems))
            }
        }
        persist()
    }

    /// 取消鉚牢（按文字內容）。
    public func unpin(text: String) {
        reload()
        let matching = pinnedItems.filter { $0.text == text }
        guard !matching.isEmpty else { return }
        pinnedItems.removeAll { $0.text == text }
        if !items.contains(where: { $0.text == text }) {
            items.insert(ClipboardItem(text: text), at: 0)
            if items.count > Self.maxItems {
                items = Array(items.prefix(Self.maxItems))
            }
        }
        persist()
    }

    /// 直接從「鉚牢」欄永久刪除指定條目。
    public func removePinned(id: String) {
        reload()
        pinnedItems.removeAll { $0.id == id }
        #if canImport(UIKit) && !os(watchOS)
        let cc = UIPasteboard.general.changeCount
        defaults.set(cc, forKey: Self.lastRecordedChangeCountKey)
        defaults.set(cc, forKey: Self.lastAttemptedChangeCountKey)
        #endif
        hasPendingSystemPasteboard = false
        persist()
    }

    /// 編輯已鉚牢條目的文字內容。
    public func updatePinned(id: String, newText: String) {
        let cleaned = Self.cleanPasteboardString(newText)
        let trimmed = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        reload()
        guard let idx = pinnedItems.firstIndex(where: { $0.id == id }) else { return }
        pinnedItems[idx].text = cleaned
        let keepID = pinnedItems[idx].id
        pinnedItems.removeAll { $0.id != keepID && $0.text == cleaned }
        persist()
    }

    /// 調整「鉚牢」欄條目的排列順序。
    public func movePinned(fromOffsets source: IndexSet, toOffset destination: Int) {
        reload()
        let validIndices = source.filter { $0 >= 0 && $0 < pinnedItems.count }
        guard !validIndices.isEmpty else { return }
        let moving = validIndices.map { pinnedItems[$0] }
        let adjustedDestination = destination - validIndices.filter { $0 < destination }.count
        for index in validIndices.sorted(by: >) {
            pinnedItems.remove(at: index)
        }
        let target = min(max(0, adjustedDestination), pinnedItems.count)
        pinnedItems.insert(contentsOf: moving, at: target)
        persist()
    }

    public func remove(id: String) {
        reload()
        items.removeAll { $0.id == id }
        #if canImport(UIKit) && !os(watchOS)
        let cc = UIPasteboard.general.changeCount
        defaults.set(cc, forKey: Self.lastRecordedChangeCountKey)
        defaults.set(cc, forKey: Self.lastAttemptedChangeCountKey)
        #endif
        hasPendingSystemPasteboard = false
        persist()
    }

    /// 清空一般複製記錄（「鉚牢」欄永久保存，不受影響）。
    public func clear() {
        reload()
        items.removeAll()
        #if canImport(UIKit) && !os(watchOS)
        let cc = UIPasteboard.general.changeCount
        defaults.set(cc, forKey: Self.lastRecordedChangeCountKey)
        defaults.set(cc, forKey: Self.lastAttemptedChangeCountKey)
        #endif
        hasPendingSystemPasteboard = false
        persist()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(items) {
            defaults.set(data, forKey: Self.storageKey)
        }
        if let pinnedData = try? JSONEncoder().encode(pinnedItems) {
            defaults.set(pinnedData, forKey: Self.pinnedStorageKey)
        }
        let nextCounter = (defaults.integer(forKey: NaviSettingsKey.clipboardCounter) &+ 1)
        defaults.set(nextCounter, forKey: NaviSettingsKey.clipboardCounter)
        lastLoadedClipboardCounter = nextCounter
    }

    /// 由鍵盤擴展更新宿主輸入框的選取文字與前後文，以便在宿主 App 內執行「拷貝／剪下」時零橫幅即時捕獲。
    public func updateHostContext(before: String?, selected: String?, after: String?) {
        let trimmedSelected = selected?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmedSelected.isEmpty, let selected {
            currentHostSelectedText = selected
            lastNonEmptyHostSelectedText = selected
            lastNonEmptyHostSelectedAt = Date()
        } else {
            currentHostSelectedText = nil
        }

        let full = (before ?? "") + (selected ?? "") + (after ?? "")
        if full != currentHostFullContext {
            if !currentHostFullContext.isEmpty,
               full.count < currentHostFullContext.count,
               currentHostFullContext.count <= 600 {
                if let removed = Self.removedSubstring(from: currentHostFullContext, to: full),
                   !removed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    lastHostContextShrinkDiff = removed
                    lastHostContextShrinkAt = Date()
                }
            }
            currentHostFullContext = full
        }
    }

    /// 標記鍵盤剛發生按鍵輸入：在短暫冷卻視窗內跳過被動剪貼簿 XPC 輪詢與宿主上下文擷取。
    public func notifyTypingActivity() {
        typingCooldownUntil = ProcessInfo.processInfo.systemUptime + 0.85
    }

    /// 當鍵盤宿主發生選取或文字變化時呼叫：僅做被動無橫幅檢查（只看 `changeCount` 與輸入框選取／剪下，不讀取系統剪貼簿字串）。
    public func notifyHostInteraction() {
        #if canImport(UIKit) && !os(watchOS)
        guard ProcessInfo.processInfo.systemUptime >= typingCooldownUntil else { return }
        checkPasteboard(allowSystemPasteboardRead: false)
        #endif
    }

    /// 啟動被動監聽：打字與鍵盤常駐期間絕不讀取 `UIPasteboard` 內容，不會觸發 `"Navi IME pasted from …"` 橫幅。
    public func startMonitoring() {
        reload()
        #if canImport(UIKit) && !os(watchOS)
        let wasActive = isProcessActive
        isProcessActive = true
        if !wasActive {
            lastSeenChangeCount = UIPasteboard.general.changeCount
        }
        registerLifecycleObserversIfNeeded()
        startPollTimerIfNeeded()
        checkPasteboard(allowSystemPasteboardRead: false)
        #endif
    }

    /// 停止剪貼簿輪詢（於 App 退到背景或鍵盤收起時呼叫）。
    public func stopMonitoring() {
        isProcessActive = false
        pollTimer?.invalidate()
        pollTimer = nil
        lastSeenChangeCount = -1
        currentHostSelectedText = nil
        lastNonEmptyHostSelectedText = nil
        lastNonEmptyHostSelectedAt = .distantPast
        currentHostFullContext = ""
        lastHostContextShrinkDiff = nil
        lastHostContextShrinkAt = .distantPast
    }

    /// 用戶主動打開「剪貼簿」面板或主 App「管理剪貼簿」時呼叫：
    /// 若存在尚未嘗試過的新 `changeCount`，執行單次系統剪貼簿讀取（含 Mac 通用剪貼簿富文本與 URL），且同一 `changeCount` 永不重試第二次。
    public func syncNow() {
        reload()
        #if canImport(UIKit) && !os(watchOS)
        let prevActive = isProcessActive
        isProcessActive = true
        checkPasteboard(allowSystemPasteboardRead: true)
        isProcessActive = prevActive || pollTimer != nil
        #endif
    }

    /// 取得當前剪貼簿最新文字（供速查貼上使用，優先讀取最新複製記錄，若空則回退首條鉚牢內容）。
    public var latestString: String? {
        if let first = items.first?.text.trimmingCharacters(in: .whitespacesAndNewlines),
           !first.isEmpty {
            return first
        }
        if let firstPinned = pinnedItems.first?.text.trimmingCharacters(in: .whitespacesAndNewlines),
           !firstPinned.isEmpty {
            return firstPinned
        }
        return nil
    }

    #if canImport(UIKit) && !os(watchOS)
    private func startPollTimerIfNeeded() {
        guard pollTimer == nil, hostContextProvider != nil else { return }
        // 僅在鍵盤擴展中以低頻檢查 `changeCount` 整數（不讀剪貼簿內容、不彈橫幅），以便即時捕獲在輸入框選字後點選系統選單「拷貝」的操作
        let timer = Timer.scheduledTimer(withTimeInterval: 1.40, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.checkPasteboard(allowSystemPasteboardRead: false)
            }
        }
        timer.tolerance = 0.40
        pollTimer = timer
    }

    private func registerLifecycleObserversIfNeeded() {
        guard !isObserversRegistered else { return }
        isObserversRegistered = true

        let nc = NotificationCenter.default
        nc.addObserver(
            forName: UIPasteboard.changedNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            DispatchQueue.main.async { [weak self] in
                guard let self, self.isProcessActive else { return }
                self.checkPasteboard(allowSystemPasteboardRead: false)
            }
        }

        let activeNames: [Notification.Name] = [
            UIApplication.didBecomeActiveNotification,
            NSNotification.Name.NSExtensionHostDidBecomeActive,
        ]
        for name in activeNames {
            nc.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    self.isProcessActive = true
                    self.lastSeenChangeCount = UIPasteboard.general.changeCount
                    self.reload()
                    self.startPollTimerIfNeeded()
                    self.checkPasteboard(allowSystemPasteboardRead: false)
                }
            }
        }

        let inactiveNames: [Notification.Name] = [
            UIApplication.willResignActiveNotification,
            UIApplication.didEnterBackgroundNotification,
            NSNotification.Name.NSExtensionHostWillResignActive,
            NSNotification.Name.NSExtensionHostDidEnterBackground,
        ]
        for name in inactiveNames {
            nc.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                DispatchQueue.main.async { [weak self] in
                    self?.stopMonitoring()
                }
            }
        }
    }

    private func checkPasteboard(allowSystemPasteboardRead: Bool) {
        guard isProcessActive else { return }
        if !allowSystemPasteboardRead, ProcessInfo.processInfo.systemUptime < typingCooldownUntil {
            return
        }

        if let provider = hostContextProvider {
            let ctx = provider()
            updateHostContext(before: ctx.before, selected: ctx.selected, after: ctx.after)
        }

        let pb = UIPasteboard.general
        let currentCount = pb.changeCount
        let recordedCount = defaults.object(forKey: Self.lastRecordedChangeCountKey) as? Int ?? -1

        let changedWhileActive = (lastSeenChangeCount != -1 && currentCount != lastSeenChangeCount)
        lastSeenChangeCount = currentCount

        if currentCount == recordedCount {
            if hasPendingSystemPasteboard {
                hasPendingSystemPasteboard = false
            }
            reload()
            return
        }

        // 1. 若在鍵盤前台活動期間偵測到 changeCount 遞增，優先使用從宿主輸入框捕獲的選取或剪下文字（零系統讀取、零隱私橫幅）。
        if changedWhileActive, let exactHostText = resolveExactActiveHostSelectionOrCut() {
            record(exactHostText, changeCount: currentCount)
            return
        }

        // 2. 純圖片／非文字剪貼簿：僅檢查元數據（不觸發系統貼上橫幅），直接推進 changeCount 避免後續重複檢查。
        guard pb.hasStrings || pb.hasURLs else {
            defaults.set(currentCount, forKey: Self.lastRecordedChangeCountKey)
            defaults.set(currentCount, forKey: Self.lastAttemptedChangeCountKey)
            hasPendingSystemPasteboard = false
            return
        }

        let attemptedCount = defaults.object(forKey: Self.lastAttemptedChangeCountKey) as? Int ?? -1
        if currentCount == attemptedCount {
            // 該 changeCount 先前已嘗試過自動讀取但被系統攔截：絕不再次觸發 pb.strings / pb.urls（杜絕無限橫幅），維持提示供用戶一鍵載入。
            if !hasPendingSystemPasteboard {
                hasPendingSystemPasteboard = true
            }
            return
        }

        // 被動監聽（用戶正在打字、尚未點開剪貼簿面板）：絕不主動讀取系統剪貼簿內容，完全不彈橫幅。
        guard allowSystemPasteboardRead else {
            return
        }

        // 3. 用戶主動打開剪貼簿：對該 changeCount 執行唯一一次系統剪貼簿內容提取（支援 Mac 通用剪貼簿多項目字串與 URL）。
        let outcome = Self.readSystemPasteboard(pb)
        let fallback = resolveFallbackHostText(changedWhileActive: changedWhileActive)
        applySystemPasteboardReadOutcome(outcome, changeCount: currentCount, fallbackHostText: fallback)
    }

    private static func readSystemPasteboard(_ pb: UIPasteboard) -> SystemPasteboardReadOutcome {
        let rawStrings = pb.hasStrings ? pb.strings : nil
        let rawURLs = pb.hasURLs ? pb.urls : nil

        var extraItemStrings: [String] = []
        if rawStrings == nil && rawURLs == nil {
            // 部分 macOS App 透過通用剪貼簿傳遞 UTF-8 Data 字典項：補充檢查公開純文字類型
            for dict in pb.items {
                for key in ["public.utf8-plain-text", "public.plain-text", "public.text", "public.url"] {
                    if let s = dict[key] as? String {
                        extraItemStrings.append(s)
                    } else if let d = dict[key] as? Data, let s = String(data: d, encoding: .utf8) {
                        extraItemStrings.append(s)
                    } else if let u = dict[key] as? URL {
                        extraItemStrings.append(u.absoluteString)
                    }
                }
            }
        }

        if let extracted = extractCleanedText(strings: rawStrings, urls: rawURLs, itemStrings: extraItemStrings) {
            return .found(extracted)
        }

        // 區分「剪貼簿本身僅含空白／附件佔位符（已成功讀取但無有效字元）」與「被 iOS 跨 App 貼上權限攔截（回傳 nil / 空 items）」
        let hadReadableContainer = (rawStrings != nil && !(rawStrings?.isEmpty ?? true) && !(rawStrings == [""] && pb.items.isEmpty))
            || (rawURLs != nil && !(rawURLs?.isEmpty ?? true))
            || !pb.items.isEmpty
        return hadReadableContainer ? .emptyContent : .blocked
    }

    private func resolveExactActiveHostSelectionOrCut() -> String? {
        if let current = currentHostSelectedText,
           !current.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return current
        }
        let now = Date()
        if let recentSelected = lastNonEmptyHostSelectedText,
           now.timeIntervalSince(lastNonEmptyHostSelectedAt) < 6.0,
           !recentSelected.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return recentSelected
        }
        if let diff = lastHostContextShrinkDiff,
           now.timeIntervalSince(lastHostContextShrinkAt) < 3.0,
           !diff.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return diff
        }
        return nil
    }

    private func resolveFallbackHostText(changedWhileActive: Bool) -> String? {
        if let exact = resolveExactActiveHostSelectionOrCut() {
            return exact
        }
        if changedWhileActive {
            let trimmedContext = currentHostFullContext.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedContext.isEmpty && trimmedContext.count <= 200 {
                return currentHostFullContext
            }
        }
        return nil
    }
    #endif

    /// 計算 `oldStr` 刪除單一連續片段成為 `newStr` 時所被刪除的子字串（用於捕獲「全選／選取 + 剪下」）。
    static func removedSubstring(from oldStr: String, to newStr: String) -> String? {
        guard oldStr.count > newStr.count else { return nil }
        let oldChars = Array(oldStr)
        let newChars = Array(newStr)

        var prefixLen = 0
        while prefixLen < newChars.count && oldChars[prefixLen] == newChars[prefixLen] {
            prefixLen += 1
        }

        var suffixLen = 0
        while suffixLen < (newChars.count - prefixLen)
            && oldChars[oldChars.count - 1 - suffixLen] == newChars[newChars.count - 1 - suffixLen] {
            suffixLen += 1
        }

        guard prefixLen + suffixLen == newChars.count else { return nil }
        let removedStart = prefixLen
        let removedEnd = oldChars.count - suffixLen
        guard removedEnd > removedStart else { return nil }
        return String(oldChars[removedStart..<removedEnd])
    }
}
