import NaviCore
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// 鍵盤頂欄：空閒時顯示工具列，組字時顯示候選詞。仿 iOS 27 拼音鍵盤：無底色、無陰影、無動畫。
struct TopBar: View {
    let model: KeyboardViewModel

    @Environment(\.naviKeyboardTheme) private var theme
    @Environment(\.openURL) private var openURL

    private var session: InputSession { model.session }

    /// 組字中，或上屏後有聯想候選（且未開工具面板）時顯示候選列。
    private var showsCandidateBar: Bool {
        model.showsKaomoji || (!model.isEnglish && (session.isComposing || (!session.candidates.isEmpty && model.activePanel == nil)))
    }

    var body: some View {
        ZStack {
            toolbarContent
                .opacity(showsCandidateBar ? 0 : 1)
                .allowsHitTesting(!showsCandidateBar)
                .accessibilityHidden(showsCandidateBar)

            candidateBar
                .opacity(showsCandidateBar ? 1 : 0)
                .allowsHitTesting(showsCandidateBar)
                .accessibilityHidden(!showsCandidateBar)
        }
        .transaction { $0.animation = nil }
        .padding(.horizontal, theme.horizontalPadding)
        .frame(height: theme.topBarHeight)
    }

    // MARK: - Composing & Post-Commit Predictions

    /// 組字與上屏聯想共用同一個候選列：`CandidateStrip` 在 HStack 中位置固定，兩種狀態切換時
    /// 不重建底層 `UIScrollView` 與 chip 池（以前上屏瞬間整條重建，正撞上用戶開始橫滑的時刻）。
    private var candidateBar: some View {
        let composing = session.isComposing && !model.showsKaomoji
        return HStack(spacing: 0) {
            if !composing {
                Button {
                    model.dismissPredictions()
                } label: {
                    ZStack {
                        Color.primary.opacity(0.001)
                        Image(systemName: "chevron.left")
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    .frame(width: 36)
                    .frame(maxHeight: .infinity)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(NaviI18n.text("返回工具列", script: model.uiScript))

                Rectangle()
                    .fill(.separator)
                    .frame(width: 1, height: 22)
            }

            VStack(alignment: .leading, spacing: 0) {
                if composing, model.showsPreeditInBar {
                    PreeditView(session: session)
                        .padding(.leading, 8)
                }
                CandidateStrip(model: model, highlightsPrimary: composing)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Rectangle()
                .fill(.separator)
                .frame(width: 1, height: 22)

            CandidateExpandButton(isExpanded: model.isCandidatePanelExpanded, script: model.uiScript) {
                model.toggleCandidatePanel()
            }
        }
    }

    // MARK: - Toolbar

    private var toolbarContent: some View {
        HStack(spacing: 0) {
            ToolbarIcon(systemImage: "gearshape", label: NaviI18n.text("設定", script: model.uiScript)) {
                model.feedback.uiTap()
                NaviSettingsStore.defaults.set(true, forKey: "navi.openSettingsRequested")
                NotificationCenter.default.post(name: Notification.Name("NaviOpenSettingsTab"), object: nil)
                model.onOpenSettings?()
                if let url = URL(string: "navi://settings") {
                    openURL(url)
                }
            }
            if model.isEnglish {
                ToolbarIcon(systemImage: "character", label: NaviI18n.text("繁簡切換", script: model.uiScript)) {
                    model.toggleScript()
                }
            } else {
                ToolbarIcon(text: model.script == .traditional ? "繁" : "简", label: NaviI18n.text("繁簡切換", script: model.uiScript)) {
                    model.toggleScript()
                }
            }
            ToolbarIcon(
                systemImage: "clipboard",
                label: NaviI18n.text("剪貼簿", script: model.uiScript),
                isActive: model.activePanel == .clipboard
            ) {
                model.togglePanel(.clipboard)
            }
            ToolbarIcon(
                customSymbol: "custom.book.pages.badge.magnifyingglass",
                label: NaviI18n.text("詞庫", script: model.uiScript),
                isActive: model.activePanel == .dictionary
            ) {
                model.togglePanel(.dictionary)
            }
            Spacer(minLength: 0)
            ToolbarIcon(systemImage: "arrow.down.circle", label: NaviI18n.text("收起鍵盤", script: model.uiScript)) {
                model.feedback.uiTap()
                model.onDismissKeyboard?()
            }
        }
        .foregroundStyle(theme.toolbarTintColor ?? .secondary)
    }
}

/// 預編輯：已選詞（實色）+ 剩餘拼音（次要色）。只在關閉「在輸入框內顯示拼音」時出現。
struct PreeditView: View {
    let session: InputSession

    var body: some View {
        let selected = Text(session.preeditSelectedText).foregroundStyle(.primary)
        let raw = Text(session.preeditReading).foregroundStyle(.secondary)
        return Text("\(selected)\(raw)")
            .font(.system(size: 13))
            .lineLimit(1)
            .truncationMode(.head)
            .frame(height: 16)
    }
}

/// 橫向候選列。組字時首選帶灰色膠囊底；無後續輸入的聯想／保留 Emoji 狀態下不加首選膠囊底。
/// iOS 下採用原生 `UIScrollView` + 單一 `UITapGestureRecognizer`：
/// - 子視圖不攔截觸控（`isUserInteractionEnabled = false`），100% 觸控直達 `UIScrollView`，起手 0 延遲 1:1 跟手；
/// - 寬度以文字為鍵全域快取（同一個詞只量一次），座標逐頁（每頁 50 個）排版，滑近末端前 2.5 屏即補下一頁，
///   只加長 `contentSize`、不動 `contentOffset`，慣性滾動不中斷；
/// - chip 依可見範圍重用（只建立可見範圍前後半屏），新資料到達時只重新配置可見的十來個；
/// - 用戶手指按在候選列上或慣性滾動中途，同一輸入的資料更新暫存到停下後才套用，不把畫面從手下抽走。
struct CandidateStrip: View {
    let model: KeyboardViewModel
    var highlightsPrimary: Bool = true

    @Environment(\.naviKeyboardTheme) private var theme

    var body: some View {
        let showsMandarinBadge = !model.isMandarinReverseLookup
        #if canImport(UIKit)
        NativeCandidateStripView(
            candidates: model.displayedCandidates,
            highlightsPrimary: highlightsPrimary,
            showsMandarinBadge: showsMandarinBadge,
            isPanelExpanded: model.isCandidatePanelExpanded,
            skinID: theme.skinID,
            onSelect: { candidate in model.select(candidate) },
            onLongPressUserMemory: { candidate, globalRect in
                model.presentCandidateDeleteMenu(for: candidate, anchorGlobalRect: globalRect, isFromPanel: false)
            },
            onFullyVisibleIDsChange: { ids in
                model.updateCandidateStripVisibleIDs(ids)
            }
        )
        .scrollEdgeEffectHidden()
        .frame(height: 40)
        #else
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    let primaryID = highlightsPrimary ? model.displayedCandidates.first?.id : nil
                    ForEach(model.displayedCandidates) { candidate in
                        Button {
                            model.select(candidate)
                        } label: {
                            CandidateChip(
                                candidate: candidate,
                                isPrimary: candidate.id == primaryID,
                                showsMandarinBadge: showsMandarinBadge
                            )
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            if candidate.isUserMemory {
                                Button(role: .destructive) {
                                    model.session.deleteUserMemoryCandidate(candidate)
                                } label: {
                                    Label(NaviI18n.text("刪脫", script: model.uiScript), systemImage: "trash")
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 2)
                .id("leading")
            }
            .scrollIndicators(.hidden)
            .scrollEdgeEffectHidden()
            .frame(height: 40)
            .onChange(of: model.displayedCandidates.first?.id) {
                proxy.scrollTo("leading", anchor: .leading)
            }
        }
        #endif
    }
}

/// 候選文字量測（以文字為鍵的全域快取）。候選列與展開面板共用，同一個詞只量一次。
@MainActor
enum CandidateMetrics {
    #if canImport(UIKit)
    static let textFont = UIFont.systemFont(ofSize: 21, weight: .regular)
    static let badgeFont = UIFont.systemFont(ofSize: 11, weight: .regular)
    #elseif canImport(AppKit)
    static let textFont = NSFont.systemFont(ofSize: 21, weight: .regular)
    static let badgeFont = NSFont.systemFont(ofSize: 11, weight: .regular)
    #endif

    private static var cache: [String: CGFloat] = [:]

    static func textWidth(_ text: String) -> CGFloat {
        if let cached = cache[text] { return cached }
        #if canImport(UIKit) || canImport(AppKit)
        let width = ceil((text as NSString).size(withAttributes: [.font: textFont]).width)
        #else
        let width = CGFloat(text.count) * 21
        #endif
        if cache.count > 4000 { cache.removeAll(keepingCapacity: true) }
        cache[text] = width
        return width
    }

    static let badgeWidth: CGFloat = {
        #if canImport(UIKit) || canImport(AppKit)
        ceil(("普" as NSString).size(withAttributes: [.font: badgeFont]).width)
        #else
        11
        #endif
    }()

    /// 候選列 chip 寬度：左右各 11pt 內距；普通話混打候選後附 4pt 間距 +「普」小字。
    static func stripChipWidth(_ candidate: Candidate, showsMandarinBadge: Bool = true) -> CGFloat {
        let text = textWidth(candidate.text)
        if showsMandarinBadge, candidate.kind == .mandarin {
            return ceil(11 + text + 4 + badgeWidth + 11)
        }
        return ceil(11 + text + 11)
    }

    /// 展開面板格子的理想寬度：左右各 10pt 內距；普通話混打候選後附 3pt 間距 +「普」小字。
    static func panelCellWidth(_ candidate: Candidate, showsMandarinBadge: Bool = true) -> CGFloat {
        let text = textWidth(candidate.text)
        if showsMandarinBadge, candidate.kind == .mandarin {
            return ceil(10 + text + 3 + badgeWidth + 10)
        }
        return ceil(10 + text + 10)
    }
}

#if canImport(UIKit)
private struct NativeCandidateStripView: UIViewRepresentable {
    let candidates: [Candidate]
    let highlightsPrimary: Bool
    let showsMandarinBadge: Bool
    let isPanelExpanded: Bool
    let skinID: KeyboardSkinID
    let onSelect: (Candidate) -> Void
    let onLongPressUserMemory: (Candidate, CGRect) -> Void
    let onFullyVisibleIDsChange: ([String]) -> Void

    func makeUIView(context: Context) -> CandidateStripScrollView {
        let scrollView = CandidateStripScrollView()
        update(scrollView)
        return scrollView
    }

    func updateUIView(_ scrollView: CandidateStripScrollView, context: Context) {
        update(scrollView)
    }

    private func update(_ scrollView: CandidateStripScrollView) {
        scrollView.onSelect = onSelect
        scrollView.onLongPressUserMemory = onLongPressUserMemory
        scrollView.onFullyVisibleIDsChange = onFullyVisibleIDsChange
        scrollView.setSkin(skinID)
        scrollView.update(
            candidates: candidates,
            highlightsPrimary: highlightsPrimary,
            showsMandarinBadge: showsMandarinBadge
        )
        scrollView.setPanelExpanded(isPanelExpanded)
    }
}

@MainActor
private final class CandidateStripScrollView: UIScrollView, UIScrollViewDelegate {
    static let hitTestableClear = UIColor(white: 1, alpha: 0.001)
    /// 每次排版的候選數；滑到距已排版末端 2.5 屏內時補下一頁。
    private static let pageSize = 50
    private static let chipHeight: CGFloat = 36
    private static let edgeInset: CGFloat = 2

    var onSelect: ((Candidate) -> Void)?
    var onLongPressUserMemory: ((Candidate, CGRect) -> Void)?
    var onFullyVisibleIDsChange: (([String]) -> Void)?

    private var candidates: [Candidate] = []
    private var candidateIDs: [String] = []
    private var highlightsPrimary = true
    private var showsMandarinBadge = true
    private var skinID: KeyboardSkinID = .system
    private var queryKey = ""
    /// 已排版部分的 chip 座標（按 x 遞增）。
    private var frames: [CGRect] = []
    private var visibleChips: [Int: CandidateChipUIView] = [:]
    private var reusePool: [CandidateChipUIView] = []
    /// 用戶正在滑動時暫存的新資料，停下後套用。
    private var pending: (candidates: [Candidate], highlightsPrimary: Bool, showsMandarinBadge: Bool)?
    private var isPanelExpanded = false
    private var lastReportedVisibleIDs: [String]?
    private weak var highlightedChip: CandidateChipUIView?

    override init(frame: CGRect) {
        super.init(frame: frame)
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        alwaysBounceHorizontal = true
        alwaysBounceVertical = false
        isDirectionalLockEnabled = true
        delaysContentTouches = false
        canCancelContentTouches = true
        clipsToBounds = true
        // 鍵盤擴展不把全透明像素上的觸摸交給視圖：用幾乎透明的底色，讓候選之間的空隙也能滑動
        backgroundColor = Self.hitTestableClear
        topEdgeEffect.isHidden = true
        leftEdgeEffect.isHidden = true
        bottomEdgeEffect.isHidden = true
        rightEdgeEffect.isHidden = true
        delegate = self

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        tap.cancelsTouchesInView = false
        addGestureRecognizer(tap)

        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
        longPress.minimumPressDuration = 0.38
        longPress.allowableMovement = 10
        longPress.cancelsTouchesInView = true
        addGestureRecognizer(longPress)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setSkin(_ newSkin: KeyboardSkinID) {
        guard newSkin != skinID else { return }
        skinID = newSkin
        for (_, chip) in visibleChips {
            chip.applySkin(newSkin)
        }
    }

    /// 展開候選面板時強制歸位到最前（仿系統輸入法）：橫列只保留完整可見的候選，
    /// 看不全的那個及其後全部移到面板（面板從它開始排），橫列不再同時露出半個；收起後恢復完整候選列。
    func setPanelExpanded(_ expanded: Bool) {
        guard expanded != isPanelExpanded else { return }
        isPanelExpanded = expanded
        isScrollEnabled = !expanded
        if expanded {
            if let pending {
                self.pending = nil
                apply(
                    pending.candidates,
                    highlightsPrimary: pending.highlightsPrimary,
                    showsMandarinBadge: pending.showsMandarinBadge,
                    resetOffset: true
                )
            } else if contentOffset.x != 0 {
                setContentOffset(.zero, animated: false)
            }
        }
        updateContentSize()
        setNeedsLayout()
    }

    /// 橫列實際顯示的候選數：展開面板時只顯示歸位後完整可見的部分。
    private var displayedCount: Int {
        isPanelExpanded ? fullyVisibleCount() : frames.count
    }

    private func updateContentSize() {
        let count = displayedCount
        let width = count > 0 ? frames[count - 1].maxX : 0
        contentSize = CGSize(width: width + Self.edgeInset, height: 40)
    }

    func update(
        candidates newCandidates: [Candidate],
        highlightsPrimary newHighlights: Bool,
        showsMandarinBadge newShowsBadge: Bool
    ) {
        let newIDs = newCandidates.map(\.id)
        if newIDs == candidateIDs, newHighlights == highlightsPrimary, newShowsBadge == showsMandarinBadge {
            candidates = newCandidates
            pending = nil
            return
        }
        let isNewQuery = Self.queryKey(newCandidates, highlightsPrimary: newHighlights) != queryKey
        // 手指按在候選列上：任何更新都暫存。慣性滾動中：同一輸入的補充結果暫存；換了輸入（用戶已在打下一個字）則立即套用並停下滾動。
        if isTracking || isDragging || (isDecelerating && !isNewQuery) {
            pending = (newCandidates, newHighlights, newShowsBadge)
            return
        }
        pending = nil
        apply(
            newCandidates,
            highlightsPrimary: newHighlights,
            showsMandarinBadge: newShowsBadge,
            resetOffset: isNewQuery
        )
    }

    /// 候選所屬輸入的指紋：組字時取最長的 matchedInput（即整串輸入），聯想時取首個聯想詞。
    private static func queryKey(_ candidates: [Candidate], highlightsPrimary: Bool) -> String {
        if highlightsPrimary {
            let full = candidates.max { $0.matchedInput.count < $1.matchedInput.count }?.matchedInput ?? ""
            return "c|" + full
        }
        return "p|" + (candidates.first?.text ?? "")
    }

    private func apply(
        _ newCandidates: [Candidate],
        highlightsPrimary newHighlights: Bool,
        showsMandarinBadge newShowsBadge: Bool,
        resetOffset: Bool
    ) {
        let signpost = NaviSignpost.signposter.beginInterval("stripUpdate")
        defer { NaviSignpost.signposter.endInterval("stripUpdate", signpost) }

        candidates = newCandidates
        candidateIDs = newCandidates.map(\.id)
        highlightsPrimary = newHighlights
        showsMandarinBadge = newShowsBadge
        queryKey = Self.queryKey(newCandidates, highlightsPrimary: newHighlights)
        clearHighlightedChip()

        for (_, chip) in visibleChips {
            chip.isHidden = true
            reusePool.append(chip)
        }
        visibleChips.removeAll(keepingCapacity: true)
        frames.removeAll(keepingCapacity: true)
        layoutNextPage()
        if !resetOffset {
            // 同一輸入的補充結果保持當前位置：先排版到覆蓋當前偏移，否則只排第一頁會令已滑遠的列表跳回最前
            while frames.count < candidates.count, contentOffset.x + bounds.width * 2.5 > contentSize.width {
                layoutNextPage()
            }
        }
        // 新的一次輸入：回到最前（同時停下慣性滾動）；同一輸入的補充結果保持當前位置
        if resetOffset || contentOffset.x > max(0, contentSize.width - bounds.width) {
            setContentOffset(.zero, animated: false)
        }
        setNeedsLayout()
        reportFullyVisibleCount()
    }

    /// 排版下一頁（只加長 contentSize，不動 contentOffset）。
    private func layoutNextPage() {
        guard frames.count < candidates.count || frames.isEmpty else { return }
        var x = frames.last?.maxX ?? Self.edgeInset
        let end = min(candidates.count, frames.count + Self.pageSize)
        if frames.count < end {
            for index in frames.count..<end {
                let width = CandidateMetrics.stripChipWidth(candidates[index], showsMandarinBadge: showsMandarinBadge)
                frames.append(CGRect(x: x, y: 2, width: width, height: Self.chipHeight))
                x += width
            }
        }
        updateContentSize()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // 滑近已排版末端前 2.5 屏即補下一頁，讓慣性滾動永遠碰不到「暫時的結尾」
        while !isPanelExpanded, frames.count < candidates.count, contentOffset.x + bounds.width * 2.5 > contentSize.width {
            layoutNextPage()
        }
        tileVisibleChips()
        reportFullyVisibleCount()
    }

    /// 只為可見範圍（前後各半屏緩衝）配置 chip，滑出範圍的回收重用。
    private func tileVisibleChips() {
        guard !frames.isEmpty, bounds.width > 0 else {
            for (_, chip) in visibleChips {
                chip.isHidden = true
                reusePool.append(chip)
            }
            visibleChips.removeAll(keepingCapacity: true)
            return
        }
        let buffer = bounds.width * 0.5
        let minX = bounds.minX - buffer
        let maxX = bounds.maxX + buffer
        let first = firstIndex(endingAfter: minX)
        let limit = displayedCount
        var last = min(first, limit)
        while last < limit, frames[last].minX < maxX { last += 1 }
        let range = min(first, last)..<last

        for (index, chip) in visibleChips where !range.contains(index) {
            chip.isHidden = true
            reusePool.append(chip)
            visibleChips.removeValue(forKey: index)
        }
        for index in range where visibleChips[index] == nil {
            guard index < candidates.count, index < frames.count else { continue }
            let chip = reusePool.popLast() ?? makeChip()
            chip.configure(
                candidate: candidates[index],
                isPrimary: highlightsPrimary && index == 0,
                showsMandarinBadge: showsMandarinBadge,
                skinID: skinID,
                width: frames[index].width
            )
            chip.frame = frames[index]
            chip.isHidden = false
            visibleChips[index] = chip
        }
    }

    private func makeChip() -> CandidateChipUIView {
        let chip = CandidateChipUIView()
        addSubview(chip)
        return chip
    }

    /// 二分查找第一個 maxX > x 的 chip。
    private func firstIndex(endingAfter x: CGFloat) -> Int {
        var low = 0
        var high = frames.count
        while low < high {
            let mid = (low + high) / 2
            if frames[mid].maxX <= x { low = mid + 1 } else { high = mid }
        }
        return low
    }

    /// 回到最前時完整可見的候選數（展開面板從第一個看不全的候選開始排）。
    private func fullyVisibleCount() -> Int {
        guard bounds.width > 0 else { return 0 }
        var count = 0
        while count < frames.count, frames[count].maxX <= bounds.width { count += 1 }
        return count
    }

    private func reportFullyVisibleCount() {
        guard bounds.width > 0 else { return }
        let ids = candidates.prefix(fullyVisibleCount()).map(\.id)
        guard ids != lastReportedVisibleIDs else { return }
        lastReportedVisibleIDs = ids
        onFullyVisibleIDsChange?(ids)
    }

    private func applyPendingIfIdle() {
        guard !isTracking, !isDragging, !isDecelerating, let pending else { return }
        self.pending = nil
        let isNewQuery = Self.queryKey(pending.candidates, highlightsPrimary: pending.highlightsPrimary) != queryKey
        apply(
            pending.candidates,
            highlightsPrimary: pending.highlightsPrimary,
            showsMandarinBadge: pending.showsMandarinBadge,
            resetOffset: isNewQuery
        )
    }

    private func clearHighlightedChip(animated: Bool = true) {
        highlightedChip?.setLongPressSinking(false, animated: animated)
        highlightedChip?.setTouchHighlighted(false)
        highlightedChip = nil
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
        guard !isDragging, !isDecelerating, let touch = touches.first else { return }
        let point = touch.location(in: self)
        clearHighlightedChip(animated: false)
        for (index, chip) in visibleChips where index < candidates.count {
            if chip.frame.insetBy(dx: 0, dy: -2).contains(point) {
                chip.setTouchHighlighted(true)
                if candidates[index].isUserMemory {
                    chip.setLongPressSinking(true, animated: true)
                }
                highlightedChip = chip
                break
            }
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        clearHighlightedChip()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesCancelled(touches, with: event)
        clearHighlightedChip()
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        clearHighlightedChip()
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { applyPendingIfIdle() }
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        applyPendingIfIdle()
    }

    @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended else { return }
        clearHighlightedChip()
        let point = recognizer.location(in: self)
        for (index, chip) in visibleChips where index < candidates.count {
            if chip.frame.insetBy(dx: 0, dy: -2).contains(point) {
                onSelect?(candidates[index])
                break
            }
        }
    }

    @objc private func handleLongPress(_ recognizer: UILongPressGestureRecognizer) {
        guard recognizer.state == .began else { return }
        let point = recognizer.location(in: self)
        for (index, chip) in visibleChips where index < candidates.count {
            if chip.frame.insetBy(dx: 0, dy: -2).contains(point) {
                let candidate = candidates[index]
                guard candidate.isUserMemory else {
                    clearHighlightedChip(animated: true)
                    recognizer.isEnabled = false
                    recognizer.isEnabled = true
                    return
                }
                let globalRect = convert(chip.frame, to: nil)
                clearHighlightedChip(animated: true)
                onLongPressUserMemory?(candidate, globalRect)
                return
            }
        }
        clearHighlightedChip(animated: true)
        recognizer.isEnabled = false
        recognizer.isEnabled = true
    }
}

@MainActor
private final class CandidateChipUIView: UIView {
    private let textLabel = UILabel()
    private let badgeLabel = UILabel()
    private var lastText: String?
    private var lastIsMandarin = false
    private var lastIsPrimary: Bool?
    private var lastSkinID: KeyboardSkinID?
    private var lastWidth: CGFloat = 0
    private var isTouchHighlighted = false
    private var isLongPressSinking = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        layer.cornerRadius = 9
        layer.cornerCurve = .continuous

        textLabel.font = CandidateMetrics.textFont
        textLabel.textColor = .label
        addSubview(textLabel)

        badgeLabel.font = CandidateMetrics.badgeFont
        badgeLabel.textColor = .secondaryLabel
        badgeLabel.text = "普"
        addSubview(badgeLabel)

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            if let skin = self.lastSkinID {
                self.refreshAppearance(skinID: skin, isPrimary: self.lastIsPrimary ?? false)
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func applySkin(_ skinID: KeyboardSkinID) {
        guard lastSkinID != skinID else { return }
        lastSkinID = skinID
        refreshAppearance(skinID: skinID, isPrimary: lastIsPrimary ?? false)
    }

    func setTouchHighlighted(_ highlighted: Bool) {
        guard isTouchHighlighted != highlighted else { return }
        isTouchHighlighted = highlighted
        if let skin = lastSkinID {
            refreshAppearance(skinID: skin, isPrimary: lastIsPrimary ?? false)
        }
    }

    /// 長按記憶詞時模擬 iOS 系統元素按壓下凹（微縮＋微暗），放開或彈出「刪脫」時以彈性曲線回彈。
    func setLongPressSinking(_ sinking: Bool, animated: Bool) {
        guard isLongPressSinking != sinking || (!sinking && (transform != .identity || alpha != 1.0)) else { return }
        isLongPressSinking = sinking
        guard animated else {
            layer.removeAllAnimations()
            transform = sinking ? CGAffineTransform(scaleX: 0.88, y: 0.88) : .identity
            alpha = sinking ? 0.82 : 1.0
            return
        }
        if sinking {
            UIView.animate(
                withDuration: 0.24,
                delay: 0.06,
                options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut]
            ) {
                self.transform = CGAffineTransform(scaleX: 0.88, y: 0.88)
                self.alpha = 0.82
            }
        } else {
            UIView.animate(
                withDuration: 0.34,
                delay: 0,
                usingSpringWithDamping: 0.62,
                initialSpringVelocity: 0.8,
                options: [.beginFromCurrentState, .allowUserInteraction]
            ) {
                self.transform = .identity
                self.alpha = 1.0
            }
        }
    }

    private func refreshAppearance(skinID: KeyboardSkinID, isPrimary: Bool) {
        let theme = NaviKeyboardTheme.theme(for: skinID)
        if isTouchHighlighted {
            backgroundColor = UIColor(theme.pressedKeyFill)
            layer.borderWidth = 0
            textLabel.textColor = isPrimary
                ? (theme.primaryCandidateTextColor.map { UIColor($0) } ?? .label)
                : (theme.characterTextColor.map { UIColor($0) } ?? .label)
        } else if isPrimary {
            backgroundColor = UIColor(theme.capsuleFill)
            if theme.capsuleBorderColor != .clear {
                layer.borderWidth = 1.0
                layer.borderColor = UIColor(theme.capsuleBorderColor).resolvedColor(with: traitCollection).cgColor
            } else {
                layer.borderWidth = 0
            }
            textLabel.textColor = theme.primaryCandidateTextColor.map { UIColor($0) } ?? .label
        } else {
            backgroundColor = .clear
            layer.borderWidth = 0
            textLabel.textColor = theme.characterTextColor.map { UIColor($0) } ?? .label
        }
    }

    /// 寬度由 `CandidateMetrics` 預先算好傳入，這裏只做擺放，不再量測。
    func configure(
        candidate: Candidate,
        isPrimary: Bool,
        showsMandarinBadge: Bool,
        skinID: KeyboardSkinID,
        width: CGFloat
    ) {
        if isLongPressSinking || transform != .identity || alpha != 1.0 {
            setLongPressSinking(false, animated: false)
        }
        if isTouchHighlighted || lastIsPrimary != isPrimary || lastSkinID != skinID {
            isTouchHighlighted = false
            lastIsPrimary = isPrimary
            lastSkinID = skinID
            refreshAppearance(skinID: skinID, isPrimary: isPrimary)
        }
        let isMandarin = showsMandarinBadge && candidate.kind == .mandarin
        guard lastText != candidate.text || lastIsMandarin != isMandarin || lastWidth != width else { return }
        lastText = candidate.text
        lastIsMandarin = isMandarin
        lastWidth = width

        let textFont = CandidateMetrics.textFont
        let badgeFont = CandidateMetrics.badgeFont
        textLabel.text = candidate.text
        let textWidth = CandidateMetrics.textWidth(candidate.text)
        let textHeight = ceil(textFont.lineHeight)
        let textY = floor((36.0 - textHeight) * 0.5)
        textLabel.frame = CGRect(x: 11, y: textY, width: textWidth, height: textHeight)

        badgeLabel.isHidden = !isMandarin
        if isMandarin {
            let badgeY = floor(textY + textFont.ascender - badgeFont.ascender)
            badgeLabel.frame = CGRect(
                x: textLabel.frame.maxX + 4,
                y: badgeY,
                width: CandidateMetrics.badgeWidth,
                height: ceil(badgeFont.lineHeight)
            )
        }
    }
}
#endif

#if !canImport(UIKit)
/// 候選詞（非 UIKit 預覽後備）。
struct CandidateChip: View {
    let candidate: Candidate
    let isPrimary: Bool
    var showsMandarinBadge: Bool = true

    @Environment(\.naviKeyboardTheme) private var theme

    var body: some View {
        let showsBadge = showsMandarinBadge && candidate.kind == .mandarin
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(candidate.text)
                .font(.system(size: 21))
                .foregroundStyle(isPrimary ? (theme.primaryCandidateTextColor ?? .primary) : (theme.characterTextColor ?? .primary))
            if showsBadge {
                Text("普")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 11)
        .frame(height: 36)
        .background {
            if isPrimary {
                let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
                shape.fill(theme.capsuleFill)
                    .overlay {
                        if theme.capsuleBorderColor != .clear {
                            shape.strokeBorder(theme.capsuleBorderColor, lineWidth: 1)
                        }
                    }
            }
        }
        .contentShape(.rect)
        .accessibilityLabel(showsBadge ? "\(candidate.text)，普通話" : candidate.text)
    }
}
#endif

/// 展開的候選面板，往下鋪開覆蓋鍵位區（仿系統輸入法）：
/// - 候選列歸位到最前，其上完整可見的候選留在原處，面板從第一個看不全的候選開始往下排；
/// - 可變跨度網格（長詞自動跨多欄），非末行把剩餘寬度按跨度分給各格、貼滿整行；行高固定，
///   座標一次算好，iOS 下以 UIScrollView 只為可見範圍配置格子，捲動時不做 SwiftUI 排版。
struct CandidatePanel: View {
    let model: KeyboardViewModel

    @Environment(\.naviKeyboardTheme) private var theme

    static let columnsCount = 5
    static let rowHeight: CGFloat = 48

    var body: some View {
        #if canImport(UIKit)
        let all = model.displayedCandidates
        let start = CandidatePanelRows.startIndex(candidates: all, visibleIDs: model.candidateStripVisibleIDs)
        NativeCandidatePanelView(
            candidates: Array(all[start...]),
            columns: theme.layoutClass.candidatePanelColumns,
            rowHeight: theme.layoutClass.candidatePanelRowHeight,
            horizontalPadding: theme.horizontalPadding,
            showsMandarinBadge: !model.isMandarinReverseLookup,
            skinID: theme.skinID,
            onSelect: { candidate in model.select(candidate) },
            onLongPressUserMemory: { candidate, globalRect in
                model.presentCandidateDeleteMenu(for: candidate, anchorGlobalRect: globalRect, isFromPanel: true)
            }
        )
        .scrollEdgeEffectHidden()
        .frame(height: theme.keysAreaHeight)
        #else
        fallbackBody
        #endif
    }

    #if !canImport(UIKit)
    /// 非 UIKit（macOS 測試／預覽）：與 iOS 共用 `CandidatePanelRows.frames` 的排列。
    private var fallbackBody: some View {
        GeometryReader { proxy in
            let width = max(proxy.size.width - theme.horizontalPadding * 2, 1)
            let all = model.displayedCandidates
            let start = CandidatePanelRows.startIndex(candidates: all, visibleIDs: model.candidateStripVisibleIDs)
            let items = Array(all[start...])
            let frames = CandidatePanelRows.frames(
                items,
                columns: theme.layoutClass.candidatePanelColumns,
                width: width,
                rowHeight: theme.layoutClass.candidatePanelRowHeight
            )

            ScrollView {
                ZStack(alignment: .topLeading) {
                    ForEach(items.indices, id: \.self) { index in
                        Button {
                            model.select(items[index])
                        } label: {
                            Text(items[index].text)
                                .font(.system(size: 21))
                                .foregroundStyle(theme.characterTextColor ?? .primary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.5)
                                .frame(width: frames[index].width, height: frames[index].height)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            if items[index].isUserMemory {
                                Button(role: .destructive) {
                                    model.session.deleteUserMemoryCandidate(items[index])
                                } label: {
                                    Label(NaviI18n.text("刪脫", script: model.uiScript), systemImage: "trash")
                                }
                            }
                        }
                        .offset(x: frames[index].minX, y: frames[index].minY)
                    }
                }
                .frame(width: width, height: frames.last?.maxY ?? 0, alignment: .topLeading)
                .padding(.horizontal, theme.horizontalPadding)
            }
            .scrollIndicators(.hidden)
        }
        .frame(height: theme.keysAreaHeight)
    }
    #endif
}

/// 面板排列：按快取的文字寬度貪婪填行。
@MainActor
enum CandidatePanelRows {
    /// 增量分頁狀態：記錄目前已排版的候選數，以及最末一行（尚未塞滿、仍可能補入後續候選）的起始下標與 Y 座標。
    struct IncrementalState {
        var frames: [CGRect] = []
        var laidOutCount: Int = 0
        var tailRowStartIndex: Int = 0
        var tailRowOriginY: CGFloat = 0

        mutating func reset() {
            frames.removeAll(keepingCapacity: true)
            laidOutCount = 0
            tailRowStartIndex = 0
            tailRowOriginY = 0
        }
    }

    /// 只跳過橫列與當前候選序列完全一致的開頭；異步更新時不可使用舊列表的數量。
    static func startIndex(candidates: [Candidate], visibleIDs: [String]) -> Int {
        zip(candidates, visibleIDs).prefix { $0.id == $1 }.count
    }

    /// 向後增量追加一頁（預設每頁 60 個候選），結果與全量 `frames(_:columns:width:rowHeight:)` 座標完全一致，
    /// 避免展開面板瞬間一次對 300 個生僻字／Emoji／顏文字做 CoreText 字型瀑布查找導致記憶體暴衝觸發 Jetsam。
    static func appendNextPage(
        into state: inout IncrementalState,
        candidates: [Candidate],
        pageSize: Int,
        columns: Int,
        width: CGFloat,
        rowHeight: CGFloat,
        xOffset: CGFloat = 0,
        showsMandarinBadge: Bool = true
    ) {
        guard columns > 0, width > 0, state.laidOutCount < candidates.count else { return }
        let start = state.tailRowStartIndex
        let end = min(candidates.count, state.laidOutCount + max(1, pageSize))
        guard start < end else { return }

        let slice = Array(candidates[start..<end])
        let sliceFrames = frames(
            slice,
            columns: columns,
            width: width,
            rowHeight: rowHeight,
            showsMandarinBadge: showsMandarinBadge
        )
        if start < state.frames.count {
            state.frames.removeSubrange(start..<state.frames.count)
        }
        state.frames.reserveCapacity(end)

        var lastY: CGFloat = -1
        var lastRowStart = start
        for (offset, rect) in sliceFrames.enumerated() {
            if rect.minY != lastY {
                lastY = rect.minY
                lastRowStart = start + offset
            }
            state.frames.append(rect.offsetBy(dx: xOffset, dy: state.tailRowOriginY))
        }
        state.laidOutCount = end
        state.tailRowStartIndex = lastRowStart
        state.tailRowOriginY += max(0, lastY)
    }

    /// 每個候選的格子座標（不含水平內距），仿系統中文輸入法：
    /// 格寬 = max(標準欄寬, 文字自然寬度)，不再取整到欄寬倍數；貪婪填行，非末行把剩餘寬度平均分給各格、貼滿整行；
    /// 末行保持各自寬度靠左。行高固定。
    static func frames(
        _ candidates: [Candidate],
        columns: Int,
        width: CGFloat,
        rowHeight: CGFloat,
        showsMandarinBadge: Bool = true
    ) -> [CGRect] {
        guard columns > 0, width > 0 else { return [] }
        let colWidth = width / CGFloat(columns)
        var rows: [[CGFloat]] = []
        var current: [CGFloat] = []
        var used: CGFloat = 0
        for candidate in candidates {
            let w = min(width, max(colWidth, CandidateMetrics.panelCellWidth(candidate, showsMandarinBadge: showsMandarinBadge)))
            if !current.isEmpty, used + w > width + 0.5 {
                rows.append(current)
                current = []
                used = 0
            }
            current.append(w)
            used += w
        }
        if !current.isEmpty { rows.append(current) }

        var result: [CGRect] = []
        result.reserveCapacity(candidates.count)
        for (rowIndex, row) in rows.enumerated() {
            let isLast = rowIndex == rows.count - 1
            let extra = isLast ? 0 : max(0, width - row.reduce(0, +)) / CGFloat(row.count)
            var x: CGFloat = 0
            for w in row {
                result.append(CGRect(x: x, y: CGFloat(rowIndex) * rowHeight, width: w + extra, height: rowHeight))
                x += w + extra
            }
        }
        return result
    }
}

#if canImport(UIKit)
private struct NativeCandidatePanelView: UIViewRepresentable {
    let candidates: [Candidate]
    let columns: Int
    let rowHeight: CGFloat
    let horizontalPadding: CGFloat
    let showsMandarinBadge: Bool
    let skinID: KeyboardSkinID
    let onSelect: (Candidate) -> Void
    let onLongPressUserMemory: (Candidate, CGRect) -> Void

    func makeUIView(context: Context) -> CandidatePanelScrollView {
        let view = CandidatePanelScrollView()
        update(view)
        return view
    }

    func updateUIView(_ view: CandidatePanelScrollView, context: Context) {
        update(view)
    }

    private func update(_ view: CandidatePanelScrollView) {
        view.onSelect = onSelect
        view.onLongPressUserMemory = onLongPressUserMemory
        view.setSkin(skinID)
        view.columns = columns
        view.rowHeight = rowHeight
        view.horizontalPadding = horizontalPadding
        view.showsMandarinBadge = showsMandarinBadge
        view.update(candidates: candidates)
    }
}

@MainActor
private final class CandidatePanelScrollView: UIScrollView {
    static let hitTestableClear = UIColor(white: 1, alpha: 0.001)
    private static let pageSize = 60
    var onSelect: ((Candidate) -> Void)?
    var onLongPressUserMemory: ((Candidate, CGRect) -> Void)?
    var columns: Int = CandidatePanel.columnsCount {
        didSet { if oldValue != columns { invalidateGrid() } }
    }
    var rowHeight: CGFloat = CandidatePanel.rowHeight {
        didSet { if oldValue != rowHeight { invalidateGrid() } }
    }
    var horizontalPadding: CGFloat = 0 {
        didSet { if oldValue != horizontalPadding { invalidateGrid() } }
    }
    var showsMandarinBadge: Bool = true {
        didSet { if oldValue != showsMandarinBadge { invalidateGrid() } }
    }

    private var candidates: [Candidate] = []
    private var candidateIDs: [String] = []
    private var skinID: KeyboardSkinID = .system
    private var layoutState = CandidatePanelRows.IncrementalState()
    private var frames: [CGRect] { layoutState.frames }
    private var gridWidth: CGFloat = -1
    private var visibleCells: [Int: CandidatePanelCellUIView] = [:]
    private var reusePool: [CandidatePanelCellUIView] = []
    private weak var sinkingCell: CandidatePanelCellUIView?

    override init(frame: CGRect) {
        super.init(frame: frame)
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        alwaysBounceVertical = true
        alwaysBounceHorizontal = false
        delaysContentTouches = false
        canCancelContentTouches = true
        clipsToBounds = true
        // 鍵盤擴展不把全透明像素上的觸摸交給視圖：用幾乎透明的底色，讓候選之間的空隙也能滑動
        backgroundColor = Self.hitTestableClear
        topEdgeEffect.isHidden = true
        leftEdgeEffect.isHidden = true
        bottomEdgeEffect.isHidden = true
        rightEdgeEffect.isHidden = true

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        tap.cancelsTouchesInView = false
        addGestureRecognizer(tap)

        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
        longPress.minimumPressDuration = 0.38
        longPress.allowableMovement = 10
        longPress.cancelsTouchesInView = true
        addGestureRecognizer(longPress)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func setSkin(_ newSkin: KeyboardSkinID) {
        guard newSkin != skinID else { return }
        skinID = newSkin
        for (_, cell) in visibleCells {
            cell.applySkin(newSkin)
        }
    }

    /// 補齊到 300 條等同一輸入的更新只延長網格、不動捲動位置；換了開頭候選（新輸入）才回到頂部。
    func update(candidates newCandidates: [Candidate]) {
        let newIDs = newCandidates.map(\.id)
        guard newIDs != candidateIDs else {
            candidates = newCandidates
            return
        }
        let isNewQuery = newIDs.first != candidateIDs.first
        let isPrefixExtension = !isNewQuery
            && newIDs.count > candidateIDs.count
            && newIDs.starts(with: candidateIDs)

        candidates = newCandidates
        candidateIDs = newIDs
        if isPrefixExtension, gridWidth > 0 {
            // 同一輸入由 120 補齊至 300：保留已排好的行，只按需往後增量補頁
            setNeedsLayout()
            return
        }
        invalidateGrid()
        if isNewQuery, contentOffset != .zero {
            setContentOffset(.zero, animated: false)
        }
    }

    private func recycleAllVisibleCells() {
        for (_, cell) in visibleCells {
            cell.isHidden = true
            reusePool.append(cell)
        }
        visibleCells.removeAll(keepingCapacity: true)
    }

    private func invalidateGrid() {
        gridWidth = -1
        // 立即清空舊 frames 與可見格子，杜絕視圖尚未獲得正寬度或 setContentOffset 觸發同步佈局時用舊索引讀新 candidates 越界崩潰
        layoutState.reset()
        recycleAllVisibleCells()
        setNeedsLayout()
    }

    private func layoutNextPage(width: CGFloat) {
        CandidatePanelRows.appendNextPage(
            into: &layoutState,
            candidates: candidates,
            pageSize: Self.pageSize,
            columns: columns,
            width: width,
            rowHeight: rowHeight,
            xOffset: horizontalPadding,
            showsMandarinBadge: showsMandarinBadge
        )
        contentSize = CGSize(width: bounds.width, height: frames.last?.maxY ?? 0)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = bounds.width - 2 * horizontalPadding
        guard width > 0 else {
            if !frames.isEmpty || !visibleCells.isEmpty {
                layoutState.reset()
                recycleAllVisibleCells()
            }
            return
        }
        if width != gridWidth {
            gridWidth = width
            layoutState.reset()
            recycleAllVisibleCells()
            layoutNextPage(width: width)
        }
        let lookahead = max(bounds.height * 2.5, rowHeight * 8)
        while layoutState.laidOutCount < candidates.count, contentOffset.y + lookahead > contentSize.height {
            layoutNextPage(width: width)
        }
        let maxOffset = max(0, contentSize.height - bounds.height)
        if contentOffset.y > maxOffset { contentOffset.y = maxOffset }
        tileVisibleCells()
    }

    /// 只為可見範圍（上下各半屏緩衝）配置格子。
    private func tileVisibleCells() {
        guard !frames.isEmpty, bounds.height > 0 else { return }
        let buffer = bounds.height * 0.5
        let minY = bounds.minY - buffer
        let maxY = bounds.maxY + buffer
        var low = 0
        var high = frames.count
        while low < high {
            let mid = (low + high) / 2
            if frames[mid].maxY <= minY { low = mid + 1 } else { high = mid }
        }
        var last = low
        while last < frames.count, frames[last].minY < maxY { last += 1 }
        let safeUpper = min(last, candidates.count)
        let range = min(low, safeUpper)..<safeUpper

        for (index, cell) in visibleCells where !range.contains(index) {
            cell.isHidden = true
            reusePool.append(cell)
            visibleCells.removeValue(forKey: index)
        }
        for index in range {
            if let existing = visibleCells[index] {
                if existing.frame != frames[index] {
                    existing.frame = frames[index]
                    existing.configure(candidate: candidates[index], showsMandarinBadge: showsMandarinBadge, skinID: skinID)
                }
            } else {
                let cell = reusePool.popLast() ?? makeCell()
                cell.frame = frames[index]
                cell.configure(candidate: candidates[index], showsMandarinBadge: showsMandarinBadge, skinID: skinID)
                cell.isHidden = false
                visibleCells[index] = cell
            }
        }
    }

    private func makeCell() -> CandidatePanelCellUIView {
        let cell = CandidatePanelCellUIView()
        addSubview(cell)
        return cell
    }

    private func clearSinkingCell(animated: Bool = true) {
        sinkingCell?.setLongPressSinking(false, animated: animated)
        sinkingCell = nil
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
        guard !isDragging, !isDecelerating, let touch = touches.first else { return }
        let point = touch.location(in: self)
        clearSinkingCell(animated: false)
        for (index, cell) in visibleCells where index < candidates.count && cell.frame.contains(point) {
            if candidates[index].isUserMemory {
                cell.setLongPressSinking(true, animated: true)
                sinkingCell = cell
            }
            break
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        clearSinkingCell(animated: true)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesCancelled(touches, with: event)
        clearSinkingCell(animated: true)
    }

    @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended else { return }
        clearSinkingCell(animated: true)
        let point = recognizer.location(in: self)
        for (index, cell) in visibleCells where index < candidates.count && cell.frame.contains(point) {
            onSelect?(candidates[index])
            break
        }
    }

    @objc private func handleLongPress(_ recognizer: UILongPressGestureRecognizer) {
        guard recognizer.state == .began else { return }
        let point = recognizer.location(in: self)
        for (index, cell) in visibleCells where index < candidates.count && cell.frame.contains(point) {
            let candidate = candidates[index]
            guard candidate.isUserMemory else {
                clearSinkingCell(animated: true)
                recognizer.isEnabled = false
                recognizer.isEnabled = true
                return
            }
            let globalRect = convert(cell.frame, to: nil)
            clearSinkingCell(animated: true)
            onLongPressUserMemory?(candidate, globalRect)
            return
        }
        clearSinkingCell(animated: true)
        recognizer.isEnabled = false
        recognizer.isEnabled = true
    }

    override var accessibilityElements: [Any]? {
        get {
            visibleCells.sorted { $0.key < $1.key }.compactMap { index, cell in
                guard index < candidates.count else { return nil }
                cell.onActivate = { [weak self] in
                    guard let self, index < self.candidates.count else { return }
                    self.onSelect?(self.candidates[index])
                }
                return cell
            }
        }
        set {}
    }
}

/// 面板格子：文字（及普通話「普」）在格內置中；超長顏文字單行縮小，不換行，保證行高固定。
@MainActor
private final class CandidatePanelCellUIView: UIView {
    private static let padding: CGFloat = 10

    private let textLabel = UILabel()
    private let badgeLabel = UILabel()
    private var lastText: String?
    private var lastIsMandarin = false
    private var lastSize: CGSize = .zero
    private var lastSkinID: KeyboardSkinID?
    private var isLongPressSinking = false
    var onActivate: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = true
        accessibilityTraits = .button

        textLabel.font = CandidateMetrics.textFont
        textLabel.textColor = .label
        textLabel.textAlignment = .center
        textLabel.adjustsFontSizeToFitWidth = true
        textLabel.minimumScaleFactor = 0.5
        textLabel.lineBreakMode = .byClipping
        addSubview(textLabel)

        badgeLabel.font = CandidateMetrics.badgeFont
        badgeLabel.textColor = .secondaryLabel
        badgeLabel.text = "普"
        addSubview(badgeLabel)

        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: Self, _) in
            if let skin = self.lastSkinID {
                self.applySkin(skin, force: true)
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func applySkin(_ skinID: KeyboardSkinID, force: Bool = false) {
        guard force || lastSkinID != skinID else { return }
        lastSkinID = skinID
        let theme = NaviKeyboardTheme.theme(for: skinID)
        textLabel.textColor = theme.characterTextColor.map { UIColor($0) } ?? .label
    }

    func setLongPressSinking(_ sinking: Bool, animated: Bool) {
        guard isLongPressSinking != sinking || (!sinking && (transform != .identity || alpha != 1.0)) else { return }
        isLongPressSinking = sinking
        guard animated else {
            layer.removeAllAnimations()
            transform = sinking ? CGAffineTransform(scaleX: 0.88, y: 0.88) : .identity
            alpha = sinking ? 0.82 : 1.0
            return
        }
        if sinking {
            UIView.animate(
                withDuration: 0.24,
                delay: 0.06,
                options: [.beginFromCurrentState, .allowUserInteraction, .curveEaseOut]
            ) {
                self.transform = CGAffineTransform(scaleX: 0.88, y: 0.88)
                self.alpha = 0.82
            }
        } else {
            UIView.animate(
                withDuration: 0.34,
                delay: 0,
                usingSpringWithDamping: 0.62,
                initialSpringVelocity: 0.8,
                options: [.beginFromCurrentState, .allowUserInteraction]
            ) {
                self.transform = .identity
                self.alpha = 1.0
            }
        }
    }

    func configure(candidate: Candidate, showsMandarinBadge: Bool, skinID: KeyboardSkinID) {
        if isLongPressSinking || transform != .identity || alpha != 1.0 {
            setLongPressSinking(false, animated: false)
        }
        applySkin(skinID)
        let isMandarin = showsMandarinBadge && candidate.kind == .mandarin
        let size = bounds.size
        guard lastText != candidate.text || lastIsMandarin != isMandarin || lastSize != size else { return }
        lastText = candidate.text
        lastIsMandarin = isMandarin
        lastSize = size
        accessibilityLabel = isMandarin ? "\(candidate.text)，普通話" : candidate.text

        let textFont = CandidateMetrics.textFont
        let badgeWidth = isMandarin ? 3 + CandidateMetrics.badgeWidth : 0
        let available = max(0, size.width - 2 * Self.padding - badgeWidth)
        let textWidth = min(CandidateMetrics.textWidth(candidate.text), available)
        let textHeight = ceil(textFont.lineHeight)
        let originX = floor((size.width - textWidth - badgeWidth) / 2)
        let textY = floor((size.height - textHeight) / 2)
        textLabel.text = candidate.text
        textLabel.frame = CGRect(x: originX, y: textY, width: textWidth, height: textHeight)

        badgeLabel.isHidden = !isMandarin
        if isMandarin {
            let badgeFont = CandidateMetrics.badgeFont
            badgeLabel.frame = CGRect(
                x: textLabel.frame.maxX + 3,
                y: floor(textY + textFont.ascender - badgeFont.ascender),
                width: CandidateMetrics.badgeWidth,
                height: ceil(badgeFont.lineHeight)
            )
        }
    }

    override func accessibilityActivate() -> Bool {
        onActivate?()
        return onActivate != nil
    }
}
#endif

// MARK: - Small components

/// 候選展開按鈕：整塊區域皆可點擊觸發，純圖標、無動畫。
struct CandidateExpandButton: View {
    let isExpanded: Bool
    var script: ScriptOutput = .traditional
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Color.primary.opacity(0.001)
                Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(.primary)
            }
            .frame(width: 52)
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .frame(width: 52)
        .frame(maxHeight: .infinity)
        .contentShape(.rect)
        .accessibilityLabel(NaviI18n.text(isExpanded ? "收起候選" : "展開候選", script: script))
    }
}

struct ToolbarIcon: View {
    var systemImage: String?
    var customSymbol: String?
    var text: String?
    let label: String
    var isActive: Bool = false
    let action: () -> Void

    @Environment(\.naviKeyboardTheme) private var theme

    init(systemImage: String, label: String, isActive: Bool = false, action: @escaping () -> Void) {
        self.systemImage = systemImage
        self.label = label
        self.isActive = isActive
        self.action = action
    }

    init(customSymbol: String, label: String, isActive: Bool = false, action: @escaping () -> Void) {
        self.customSymbol = customSymbol
        self.label = label
        self.isActive = isActive
        self.action = action
    }

    init(text: String, label: String, isActive: Bool = false, action: @escaping () -> Void) {
        self.text = text
        self.label = label
        self.isActive = isActive
        self.action = action
    }

    /// 針對各個 SF Symbol 的視覺邊界框高度做光學字級校準，讓五顆工具列圖標視覺大小完全一致。
    private func opticalSymbolSize(for name: String) -> CGFloat {
        switch name {
        case "clipboard":
            // clipboard 含頂部夾子，原字級下偏高，縮小至 17pt 使其與齒輪同高
            return 17
        case "custom.book.pages.badge.magnifyingglass":
            // 字典圖標為縱向長方形，微調至 17.5pt 平衡面積
            return 17.5
        case "gearshape":
            return 18.5
        case "arrow.down.circle":
            // 圓形外框微調尺寸，使其與其他圖標視覺平衡
            return 19.5
        default:
            return 18.5
        }
    }

    var body: some View {
        let inactiveStyle: AnyShapeStyle = if let tint = theme.toolbarTintColor {
            AnyShapeStyle(tint)
        } else {
            AnyShapeStyle(.secondary)
        }
        Button(action: action) {
            ZStack {
                Color.primary.opacity(0.001)
                if isActive {
                    RoundedRectangle(cornerRadius: 10)
                        .fill(theme.capsuleFill)
                        .frame(width: 40, height: 36)
                }
                if let systemImage {
                    Image(systemName: systemImage)
                        .imageScale(.medium)
                        .font(.system(size: opticalSymbolSize(for: systemImage), weight: isActive ? .semibold : .regular))
                } else if let customSymbol {
                    let assetName = isActive ? "\(customSymbol).semibold" : customSymbol
                    Image(assetName, bundle: .module)
                        .renderingMode(.template)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 20, height: 24.4)
                        .offset(y: 0.4)
                } else if let text {
                    Text(text)
                        .font(.system(size: 19.5, weight: .medium))
                }
            }
            .foregroundStyle(isActive ? AnyShapeStyle(.primary) : inactiveStyle)
            .frame(width: 46)
            .frame(maxHeight: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .frame(width: 46)
        .frame(maxHeight: .infinity)
        .contentShape(.rect)
        .accessibilityLabel(label)
    }
}

// MARK: - Clipboard & Dictionary Panels

/// 剪貼簿面板：提供「剪貼簿」（最近複製記錄）與「鉚牢」（永久保存）兩欄，點擊即上屏。
struct ClipboardPanelView: View {
    private enum SectionTab: Equatable {
        case history
        case pinned
    }

    let model: KeyboardViewModel

    @Environment(\.naviKeyboardTheme) private var theme
    @Environment(\.openURL) private var openURL
    @State private var selectedTab: SectionTab = .history

    private func t(_ key: String) -> String {
        NaviI18n.text(key, script: model.uiScript)
    }

    private func tabButton(
        _ tab: SectionTab,
        title: String,
        systemImage: String,
        count: Int? = nil
    ) -> some View {
        let isSelected = selectedTab == tab
        return Button {
            model.feedback.uiTap()
            withAnimation(.easeInOut(duration: 0.16)) {
                selectedTab = tab
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: systemImage)
                    .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                Text(title)
                    .font(.system(size: 13.5, weight: isSelected ? .semibold : .medium))
                if let count, count > 0 {
                    Text("\(count)")
                        .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(isSelected ? .primary : .secondary)
                }
            }
            .foregroundStyle(isSelected ? .primary : .secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background {
                if isSelected {
                    Capsule().fill(theme.capsuleFill)
                } else {
                    Capsule().fill(Color.primary.opacity(0.001))
                }
            }
            .overlay {
                if isSelected && theme.capsuleBorderColor != .clear {
                    Capsule().strokeBorder(theme.capsuleBorderColor, lineWidth: 1)
                }
            }
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
    }

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                HStack(spacing: 4) {
                    tabButton(.history, title: t("剪貼簿"), systemImage: "clipboard")
                    tabButton(
                        .pinned,
                        title: t("鉚牢"),
                        systemImage: "pin.fill",
                        count: model.clipboardStore.pinnedItems.count
                    )
                }

                Spacer(minLength: 4)

                if selectedTab == .history && !model.clipboardStore.items.isEmpty {
                    Button {
                        model.feedback.uiTap()
                        model.clipboardStore.clear()
                        if !model.clipboardStore.pinnedItems.isEmpty {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                selectedTab = .pinned
                            }
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "trash")
                            Text(t("揩脫"))
                        }
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(theme.capsuleFill, in: .capsule)
                        .contentShape(.capsule)
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    model.feedback.uiTap()
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                        model.activePanel = nil
                    }
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(.secondary)
                        .padding(4)
                        .background(Color.primary.opacity(0.001))
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(t("關閉"))
            }
            .padding(.horizontal, theme.horizontalPadding + 6)

            if selectedTab == .history && model.clipboardStore.hasPendingSystemPasteboard {
                HStack(spacing: 8) {
                    Button {
                        model.feedback.uiTap()
                        NaviSettingsStore.defaults.set(true, forKey: "navi.openSystemSettingsRequested")
                        model.onOpenSettings?()
                        if let url = URL(string: "navi://settings") {
                            openURL(url)
                        }
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: "hand.raised.fill")
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(.orange)
                            Text(t("系統攔牢自動讀取，撳右邊載入，或撳箇𡍲到設定揀「允許」"))
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.leading)
                                .lineLimit(2)
                            Spacer(minLength: 2)
                        }
                        .background(Color.primary.opacity(0.001))
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)

                    #if os(iOS)
                    SystemPasteImportControl(
                        backgroundColor: UIColor(theme.prominentReturnKeyFill),
                        foregroundColor: UIColor(theme.prominentReturnTextColor)
                    ) { pastedText in
                        model.feedback.candidateSelected()
                        model.clipboardStore.record(
                            pastedText,
                            changeCount: UIPasteboard.general.changeCount
                        )
                    }
                    .frame(width: 78, height: 30)
                    #endif
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(theme.characterKeyFill, in: .rect(cornerRadius: 10))
                .padding(.horizontal, theme.horizontalPadding + 4)
            }

            switch selectedTab {
            case .history:
                historyContent
            case .pinned:
                pinnedContent
            }
        }
        .frame(height: theme.keysAreaHeight)
        .onAppear {
            model.clipboardStore.reload()
            if model.clipboardStore.items.isEmpty && !model.clipboardStore.pinnedItems.isEmpty {
                selectedTab = .pinned
            }
        }
    }

    @ViewBuilder
    private var historyContent: some View {
        if model.clipboardStore.items.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "clipboard")
                    .font(.system(size: 28))
                    .foregroundStyle(.tertiary)
                Text(t("暫時嘸沒複製記錄"))
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(t("複製過个文字會自動記扗箇𡍲，撳一記就好貼進輸入框。"))
                    .font(.system(size: 12))
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(model.clipboardStore.items) { item in
                        let pinned = model.clipboardStore.isPinned(text: item.text)
                        HStack(spacing: 2) {
                            Button {
                                model.insertClipboardItem(item)
                            } label: {
                                Text(item.text)
                                    .font(.system(size: 15))
                                    .foregroundStyle(theme.characterTextColor ?? .primary)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.vertical, 8)
                                    .padding(.leading, 12)
                                    .background(Color.primary.opacity(0.001))
                                    .contentShape(.rect)
                            }
                            .buttonStyle(.plain)

                            Button {
                                model.feedback.uiTap()
                                _ = model.clipboardStore.togglePin(for: item)
                            } label: {
                                Image(systemName: pinned ? "pin.fill" : "pin")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(pinned ? AnyShapeStyle(theme.prominentReturnKeyFill) : AnyShapeStyle(.secondary))
                                    .frame(width: 32, height: 32)
                                    .background(Color.primary.opacity(0.001))
                                    .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(t(pinned ? "取消鉚牢" : "鉚牢"))

                            Button {
                                model.feedback.uiTap()
                                model.clipboardStore.remove(id: item.id)
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 30, height: 32)
                                    .background(Color.primary.opacity(0.001))
                                    .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .padding(.trailing, 4)
                            .accessibilityLabel(t("揩脫"))
                        }
                        .background(theme.characterKeyFill, in: .rect(cornerRadius: 10))
                    }
                }
                .padding(.horizontal, theme.horizontalPadding + 4)
                .padding(.bottom, 6)
            }
            .scrollIndicators(.hidden)
            .scrollEdgeEffectHidden()
        }
    }

    @ViewBuilder
    private var pinnedContent: some View {
        if model.clipboardStore.pinnedItems.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "pin")
                    .font(.system(size: 28))
                    .foregroundStyle(.tertiary)
                Text(t("暫時嘸沒鉚牢內容"))
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.secondary)
                Text(t("撳記錄旁邊个鉚釘，常用文字就會永遠留扗箇𡍲。"))
                    .font(.system(size: 12))
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(model.clipboardStore.pinnedItems) { item in
                        HStack(spacing: 2) {
                            Button {
                                model.insertClipboardItem(item)
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "pin.fill")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(theme.prominentReturnKeyFill)
                                    Text(item.text)
                                        .font(.system(size: 15))
                                        .foregroundStyle(theme.characterTextColor ?? .primary)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .padding(.vertical, 8)
                                .padding(.leading, 12)
                                .background(Color.primary.opacity(0.001))
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)

                            Button {
                                model.feedback.uiTap()
                                model.clipboardStore.removePinned(id: item.id)
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 32, height: 32)
                                    .background(Color.primary.opacity(0.001))
                                    .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .padding(.trailing, 4)
                            .accessibilityLabel(t("揩脫"))
                        }
                        .background(theme.characterKeyFill, in: .rect(cornerRadius: 10))
                    }
                }
                .padding(.horizontal, theme.horizontalPadding + 4)
                .padding(.bottom, 6)
            }
            .scrollIndicators(.hidden)
            .scrollEdgeEffectHidden()
        }
    }
}

#if os(iOS)
/// 系統原生一鍵貼上載入控制項（`UIPasteControl`）：
/// 當 iOS「從其他 App 貼上」維持預設「詢問」而攔截鍵盤擴展自動讀取 Mac 通用剪貼簿／跨 App 剪貼簿時，
/// 用戶點按此按鈕即可由系統直接授權傳入剪貼簿文字／URL 並寫入 Navi 剪貼簿歷史，無需跳出鍵盤改系統設定。
private struct SystemPasteImportControl: UIViewRepresentable {
    let backgroundColor: UIColor
    let foregroundColor: UIColor
    let onPasteText: (String) -> Void

    func makeUIView(context: Context) -> SystemPasteReceiverView {
        let view = SystemPasteReceiverView(
            backgroundColor: backgroundColor,
            foregroundColor: foregroundColor
        )
        view.onPasteText = onPasteText
        return view
    }

    func updateUIView(_ uiView: SystemPasteReceiverView, context: Context) {
        uiView.onPasteText = onPasteText
        uiView.updateColors(backgroundColor: backgroundColor, foregroundColor: foregroundColor)
    }
}

@MainActor
private final class SystemPasteReceiverView: UIView {
    var onPasteText: ((String) -> Void)?
    private let pasteControl: UIPasteControl
    private var currentBg: UIColor
    private var currentFg: UIColor

    init(backgroundColor: UIColor, foregroundColor: UIColor) {
        let config = UIPasteControl.Configuration()
        config.displayMode = .iconAndLabel
        config.cornerStyle = .capsule
        config.baseBackgroundColor = backgroundColor
        config.baseForegroundColor = foregroundColor
        self.pasteControl = UIPasteControl(configuration: config)
        self.currentBg = backgroundColor
        self.currentFg = foregroundColor
        super.init(frame: .zero)

        backgroundColor.withAlphaComponent(0) // keep container clear
        self.backgroundColor = .clear

        let pasteConfig = UIPasteConfiguration(forAccepting: NSString.self)
        pasteConfig.addTypeIdentifiers(forAccepting: NSURL.self)
        self.pasteConfiguration = pasteConfig

        pasteControl.target = self
        pasteControl.translatesAutoresizingMaskIntoConstraints = false
        addSubview(pasteControl)
        NSLayoutConstraint.activate([
            pasteControl.leadingAnchor.constraint(equalTo: leadingAnchor),
            pasteControl.trailingAnchor.constraint(equalTo: trailingAnchor),
            pasteControl.topAnchor.constraint(equalTo: topAnchor),
            pasteControl.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func updateColors(backgroundColor: UIColor, foregroundColor: UIColor) {
        guard backgroundColor != currentBg || foregroundColor != currentFg else { return }
        currentBg = backgroundColor
        currentFg = foregroundColor
        pasteControl.configuration.baseBackgroundColor = backgroundColor
        pasteControl.configuration.baseForegroundColor = foregroundColor
    }

    override func canPaste(_ itemProviders: [NSItemProvider]) -> Bool {
        itemProviders.contains {
            $0.canLoadObject(ofClass: NSString.self) || $0.canLoadObject(ofClass: NSURL.self)
        }
    }

    override func paste(itemProviders: [NSItemProvider]) {
        guard !itemProviders.isEmpty else { return }
        let box = PasteExtractBox(total: itemProviders.count) { [weak self] strings, urls in
            if let text = ClipboardHistoryStore.extractCleanedText(strings: strings, urls: urls) {
                self?.onPasteText?(text)
            }
        }
        for (idx, provider) in itemProviders.enumerated() {
            if provider.canLoadObject(ofClass: NSString.self) {
                _ = provider.loadObject(ofClass: NSString.self) { obj, _ in
                    let str = (obj as? String) ?? (obj as? NSString).map(String.init)
                    Task { @MainActor in
                        box.completeString(at: idx, value: str)
                    }
                }
            } else if provider.canLoadObject(ofClass: NSURL.self) {
                _ = provider.loadObject(ofClass: NSURL.self) { obj, _ in
                    let url = obj as? URL
                    Task { @MainActor in
                        box.completeURL(at: idx, value: url)
                    }
                }
            } else {
                box.completeString(at: idx, value: nil)
            }
        }
    }
}

@MainActor
private final class PasteExtractBox {
    private let total: Int
    private var remaining: Int
    private var stringsByIndex: [Int: String] = [:]
    private var urlsByIndex: [Int: URL] = [:]
    private let completion: ([String], [URL]) -> Void

    init(total: Int, completion: @escaping ([String], [URL]) -> Void) {
        self.total = total
        self.remaining = total
        self.completion = completion
    }

    func completeString(at index: Int, value: String?) {
        if let value { stringsByIndex[index] = value }
        advance()
    }

    func completeURL(at index: Int, value: URL?) {
        if let value { urlsByIndex[index] = value }
        advance()
    }

    private func advance() {
        remaining -= 1
        guard remaining <= 0 else { return }
        let orderedStrings = (0..<total).compactMap { stringsByIndex[$0] }
        let orderedURLs = (0..<total).compactMap { urlsByIndex[$0] }
        completion(orderedStrings, orderedURLs)
    }
}
#endif

/// 反查注音積木塊的行排列與寬度量測算法（參考 `CandidatePanelRows.frames` 貪婪填行）：
/// - 每個積木塊上標上海話拼音、下排漢字，自然寬度取兩者較大值加左右內距；
/// - 遇到換行符 `"\n"` 強制換行；
/// - 非末行（且非強制換行結尾）在剩餘空白適度時把餘寬按比例分給詞塊，貼齊白框左右邊緣；末行維持各自自然寬度靠左排列。
@MainActor
enum ReverseLookupBlockRows {
    struct PlacedBlock: Identifiable, Equatable {
        let block: ReverseLookupBlock
        let frame: CGRect
        var id: String { block.id }
    }

    #if canImport(UIKit)
    static let wordFont = UIFont.systemFont(ofSize: 18, weight: .medium)
    static let readingFont: UIFont = {
        let base = UIFont.systemFont(ofSize: 11.5, weight: .regular)
        if let desc = base.fontDescriptor.withDesign(.default)?.withSymbolicTraits(.traitCondensed) {
            return UIFont(descriptor: desc, size: 11.5)
        }
        return base
    }()
    #elseif canImport(AppKit)
    static let wordFont = NSFont.systemFont(ofSize: 18, weight: .medium)
    static let readingFont = NSFont.systemFont(ofSize: 11.5, weight: .regular)
    #endif

    private static var wordWidthCache: [String: CGFloat] = [:]
    private static var readingWidthCache: [String: CGFloat] = [:]

    static func measureWord(_ text: String) -> CGFloat {
        if let cached = wordWidthCache[text] { return cached }
        #if canImport(UIKit) || canImport(AppKit)
        let w = ceil((text as NSString).size(withAttributes: [.font: wordFont]).width)
        #else
        let w = CGFloat(text.count) * 18
        #endif
        if wordWidthCache.count > 2048 { wordWidthCache.removeAll(keepingCapacity: true) }
        wordWidthCache[text] = w
        return w
    }

    static func measureReading(_ reading: String) -> CGFloat {
        guard !reading.isEmpty else { return 0 }
        if let cached = readingWidthCache[reading] { return cached }
        #if canImport(UIKit) || canImport(AppKit)
        let w = ceil((reading as NSString).size(withAttributes: [.font: readingFont]).width)
        #else
        let w = CGFloat(reading.count) * 6.5
        #endif
        if readingWidthCache.count > 2048 { readingWidthCache.removeAll(keepingCapacity: true) }
        readingWidthCache[reading] = w
        return w
    }

    static func naturalWidth(for block: ReverseLookupBlock, maxWidth: CGFloat) -> CGFloat {
        if block.text == " " {
            return min(maxWidth, 12)
        }
        let hasReading = !block.reading.isEmpty
        let pad: CGFloat = hasReading ? 9 : 4
        let minW: CGFloat = hasReading ? 34 : 16
        let contentW = max(measureWord(block.text), measureReading(block.reading))
        return min(maxWidth, max(minW, ceil(contentW + pad * 2)))
    }

    static func layout(
        _ blocks: [ReverseLookupBlock],
        width: CGFloat,
        rowHeight: CGFloat = 42,
        itemSpacing: CGFloat = 5,
        rowSpacing: CGFloat = 5
    ) -> (items: [PlacedBlock], totalHeight: CGFloat) {
        guard width > 0, !blocks.isEmpty else { return ([], 0) }

        struct RowSlice {
            var entries: [(block: ReverseLookupBlock, width: CGFloat)] = []
            var forcedBreak = false
        }

        var rows: [RowSlice] = []
        var current = RowSlice()
        var usedWidth: CGFloat = 0

        for block in blocks {
            if block.text == "\n" {
                current.forcedBreak = true
                rows.append(current)
                current = RowSlice()
                usedWidth = 0
                continue
            }
            let w = naturalWidth(for: block, maxWidth: width)
            let gap = current.entries.isEmpty ? 0 : itemSpacing
            if !current.entries.isEmpty, usedWidth + gap + w > width + 0.5 {
                rows.append(current)
                current = RowSlice()
                usedWidth = 0
            }
            let actualGap = current.entries.isEmpty ? 0 : itemSpacing
            current.entries.append((block, w))
            usedWidth += actualGap + w
        }
        if !current.entries.isEmpty {
            rows.append(current)
        }
        guard !rows.isEmpty else { return ([], 0) }

        var placed: [PlacedBlock] = []
        placed.reserveCapacity(blocks.count)

        for (rowIdx, row) in rows.enumerated() {
            let y = CGFloat(rowIdx) * (rowHeight + rowSpacing)
            guard !row.entries.isEmpty else { continue }
            let isLastRow = (rowIdx == rows.count - 1) || row.forcedBreak
            let rawSum = row.entries.reduce(CGFloat(0)) { $0 + $1.width }
                + CGFloat(max(0, row.entries.count - 1)) * itemSpacing
            let slack = max(0, width - rawSum)
            let expandableCount = row.entries.filter { !$0.block.reading.isEmpty }.count
            // 仿候選字排列：當非末行自然換行且有帶讀音詞塊時，把剩餘寬度均分給各詞塊以貼齊整行
            let extraPerWord: CGFloat = (!isLastRow && expandableCount > 0 && slack <= width * 0.35)
                ? (slack / CGFloat(expandableCount))
                : 0

            var x: CGFloat = 0
            for (itemIdx, entry) in row.entries.enumerated() {
                if itemIdx > 0 { x += itemSpacing }
                let bonus = entry.block.reading.isEmpty ? 0 : extraPerWord
                let finalW = entry.width + bonus
                placed.append(PlacedBlock(
                    block: entry.block,
                    frame: CGRect(x: x, y: y, width: finalW, height: rowHeight)
                ))
                x += finalW
            }
        }

        let totalHeight = CGFloat(rows.count) * rowHeight + CGFloat(max(0, rows.count - 1)) * rowSpacing
        return (placed, totalHeight)
    }
}

/// 詞庫速查與漢語拼音反查彈窗：
/// - 預設狀態（增高）：最上方提供全寬度「反查」按鈕，下方保留輸入框／剪貼簿速查與結果列表；
/// - 按下「反查」後：收起搜尋列與結果列表，恢復標準白框高度，按鈕文字變為「打漢語拼音...」，
///   鍵盤切換為完整漢語拼音組字直接上屏，白框即時監聽選字並按用戶選詞粒度以積木塊（上標上海話讀音、下排漢字）流式排列與自動滾動。
struct DictionaryPopupView: View {
    let model: KeyboardViewModel

    /// 拼音用系統字體的窄體（接近 SF Compact 觀感），不用等寬。SF Compact 是 watchOS 系統字體，iOS 第三方 App 無公開 API 取用，授權亦不允許打包。
    static let readingFont: Font = .system(size: 13).width(.condensed)
    static let blockReadingFont: Font = .system(size: 11.5).width(.condensed)
    static let blockFadeDuration: TimeInterval = 0.18

    @Environment(\.naviKeyboardTheme) private var theme
    /// 畫面上實際渲染的反查積木塊：與 `model.displayedReverseLookupBlocks` 分離並以顯式 `withAnimation` 更新，確保新增與退格刪除都走平滑淡入／淡出。
    @State private var shownBlocks: [ReverseLookupBlock] = []
    /// 行數減少時短暫保留滾動內容高度，避免最末行 block 淡出途中因 ScrollView 高度驟減而被裁切跳動。
    @State private var retainedContentHeight: CGFloat = 0
    @State private var heightShrinkTask: Task<Void, Never>?

    private func t(_ key: String) -> String {
        NaviI18n.text(key, script: model.uiScript)
    }

    private var blocksScrollSignature: String {
        guard let last = shownBlocks.last else { return "empty" }
        return "\(shownBlocks.count)|\(last.id)|\(last.text)|\(last.reading)"
    }

    var body: some View {
        let isReverse = model.isMandarinReverseLookup
        let popupHeight = theme.dictionaryHeight(isReverseLookup: isReverse)
        let blockRowHeight: CGFloat = theme.layoutClass == .compact ? 42 : 46

        VStack(spacing: 6) {
            if !isReverse {
                // 最上方全寬度「反查普通話」按鈕（無邊框，與搜尋框一致的灰色文字與圖標）
                Button {
                    model.activateMandarinReverseLookup()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "rectangle.and.text.magnifyingglass")
                            .font(.system(size: 14, weight: .regular))
                            .foregroundStyle(.secondary)
                        Text(t("反查普通話"))
                            .font(.system(size: 14))
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: theme.dictionaryReverseButtonHeight)
                    .background(theme.capsuleFill, in: .capsule)
                    .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(t("反查普通話"))

                // 搜尋列 + 快捷查詢膠囊
                HStack(spacing: 6) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 14, weight: .regular))
                            .foregroundStyle(.secondary)

                        if model.dictionaryQuery.isEmpty {
                            Text(t("打拼音或貼漢字速查…"))
                                .font(.system(size: 14))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        } else {
                            Text(model.formattedDictionaryQuery)
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                        }

                        Spacer(minLength: 0)

                        if !model.dictionaryQuery.isEmpty {
                            Button {
                                model.feedback.uiTap()
                                model.setDictionaryQuery("")
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 15))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 32)
                    .background(theme.capsuleFill, in: .capsule)

                    if let ctx = model.contextLookupCandidate, !ctx.isEmpty, ctx != model.dictionaryQuery {
                        Button {
                            model.feedback.uiTap()
                            model.setDictionaryQuery(ctx)
                        } label: {
                            Text("\(t("查"))「\(ctx.prefix(3))」")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 8)
                                .frame(height: 30)
                                .background(theme.capsuleFill, in: .capsule)
                        }
                        .buttonStyle(.plain)
                    }

                    if let clip = model.clipboardStore.latestString, !clip.isEmpty, clip.count <= 10, clip != model.dictionaryQuery {
                        Button {
                            model.feedback.uiTap()
                            model.setDictionaryQuery(clip)
                        } label: {
                            Image(systemName: "clipboard")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 12)
                                .frame(height: 30)
                                .background(theme.capsuleFill, in: .capsule)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(t("貼上"))
                    }
                }

                // 速查結果列表
                if model.dictionaryResults.isEmpty {
                    HStack {
                        Spacer()
                        Text(t("嘸沒尋着搭界詞條"))
                            .font(.system(size: 14))
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    .frame(maxHeight: .infinity)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 4) {
                            ForEach(model.dictionaryResults, id: \.self) { entry in
                                Button {
                                    model.selectDictionaryEntry(entry)
                                } label: {
                                    HStack(spacing: 8) {
                                        Text(entry.text)
                                            .font(.system(size: 17, weight: .semibold))
                                            .foregroundStyle(.primary)
                                        Text(entry.reading)
                                            .font(Self.readingFont)
                                            .foregroundStyle(.secondary)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(theme.capsuleFill, in: .rect(cornerRadius: 5))
                                        Spacer(minLength: 4)
                                        if let comment = entry.comment, !comment.isEmpty {
                                            Text(comment)
                                                .font(.system(size: 13))
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .contentShape(.rect)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .scrollIndicators(.hidden)
                    .scrollEdgeEffectHidden()
                }
            } else {
                // 反查模式：頂部「打漢語拼音...」提示常駐，注音積木塊從其正下方開始排列並支援淡入／淡出與滾動
                HStack(spacing: 6) {
                    Text(t("打漢語拼音..."))
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .frame(height: theme.dictionaryReverseButtonHeight)
                .background(theme.capsuleFill, in: .capsule)

                GeometryReader { proxy in
                    let availableWidth = max(proxy.size.width, 1)
                    let laidOut = ReverseLookupBlockRows.layout(
                        shownBlocks,
                        width: availableWidth,
                        rowHeight: blockRowHeight
                    )
                    let canvasHeight = max(max(laidOut.totalHeight, retainedContentHeight), blockRowHeight)

                    ScrollViewReader { scrollProxy in
                        ScrollView {
                            VStack(spacing: 0) {
                                ZStack(alignment: .topLeading) {
                                    ForEach(laidOut.items) { item in
                                        ReverseLookupBlockChip(block: item.block)
                                            .frame(width: item.frame.width, height: item.frame.height)
                                            .offset(x: item.frame.minX, y: item.frame.minY)
                                            .transition(.opacity)
                                    }
                                }
                                .frame(width: availableWidth, height: canvasHeight, alignment: .topLeading)

                                Color.clear
                                    .frame(height: 1)
                                    .id("reverse.lookup.bottom")
                            }
                        }
                        .scrollIndicators(.hidden)
                        .scrollEdgeEffectHidden()
                        .allowsHitTesting(!shownBlocks.isEmpty)
                        .onChange(of: laidOut.totalHeight, initial: true) { _, newHeight in
                            heightShrinkTask?.cancel()
                            if newHeight >= retainedContentHeight {
                                retainedContentHeight = newHeight
                            } else {
                                heightShrinkTask = Task { @MainActor in
                                    try? await Task.sleep(for: .seconds(Self.blockFadeDuration))
                                    guard !Task.isCancelled else { return }
                                    withAnimation(.easeOut(duration: 0.14)) {
                                        retainedContentHeight = newHeight
                                    }
                                }
                            }
                        }
                        .onChange(of: blocksScrollSignature, initial: true) { _, _ in
                            guard !shownBlocks.isEmpty else { return }
                            withAnimation(.easeOut(duration: 0.16)) {
                                scrollProxy.scrollTo("reverse.lookup.bottom", anchor: .bottom)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(8)
        .frame(height: popupHeight)
        .background(theme.characterKeyFill, in: .rect(cornerRadius: 14))
        .shadow(color: .black.opacity(0.08), radius: 10, y: 3)
        .padding(.horizontal, theme.horizontalPadding + 2)
        .onChange(of: model.isMandarinReverseLookup, initial: true) { _, reverse in
            heightShrinkTask?.cancel()
            retainedContentHeight = 0
            shownBlocks = reverse ? model.displayedReverseLookupBlocks : []
        }
        .onChange(of: model.displayedReverseLookupBlocks) { _, latest in
            guard model.isMandarinReverseLookup else { return }
            withAnimation(.easeInOut(duration: Self.blockFadeDuration)) {
                shownBlocks = latest
            }
        }
        .onDisappear {
            heightShrinkTask?.cancel()
        }
    }
}

private struct ReverseLookupBlockChip: View {
    let block: ReverseLookupBlock

    @Environment(\.naviKeyboardTheme) private var theme

    var body: some View {
        let hasReading = !block.reading.isEmpty
        let targetOpacity = block.isComposingPreview ? 0.78 : 1.0
        VStack(spacing: 1) {
            if hasReading {
                Text(block.reading)
                    .font(DictionaryPopupView.blockReadingFont)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                    .contentTransition(.opacity)
            } else {
                Spacer(minLength: 13)
            }
            Text(block.text)
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(theme.characterTextColor ?? .primary)
                .lineLimit(1)
                .minimumScaleFactor(0.72)
                .contentTransition(.opacity)
        }
        .padding(.horizontal, hasReading ? 7 : 2)
        .padding(.vertical, 3)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            if hasReading {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(theme.capsuleFill.opacity(block.isComposingPreview ? 0.55 : 1.0))
            } else {
                Color.primary.opacity(0.001)
            }
        }
        .opacity(targetOpacity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(hasReading ? "\(block.text)，\(block.reading)" : block.text)
    }
}
