import NaviCore
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

/// Emoji 膚色變體氣泡座標與命中計算（跨平台純幾何模型，保證永遠錨定在被按壓 Emoji 正上方並自動跟隨水平位置）。
struct EmojiSkinTonePopoverGeometry: Sendable, Equatable {
    let frame: CGRect
    /// 各變體格在氣泡自身座標系內的矩形（`0..<frame.width, 0..<frame.height`）。
    let slotFrames: [CGRect]
    /// 黃色基礎款（第 0 格）與 5 款膚色（第 1..5 格）之間的原生分隔線矩形。
    let dividerFrame: CGRect

    static func compute(
        cellRectInContainer: CGRect,
        containerWidth: CGFloat,
        choiceCount: Int,
        initialIndex: Int,
        isPadFull: Bool = false
    ) -> EmojiSkinTonePopoverGeometry {
        let count = max(1, choiceCount)
        let slotW: CGFloat = isPadFull ? 44 : 38
        let slotH: CGFloat = isPadFull ? 44 : 38
        let padX: CGFloat = 8
        let padY: CGFloat = 4
        let dividerGap: CGFloat = count > 1 ? 9 : 0
        let slotSpacing: CGFloat = 2
        let popoverH = slotH + padY * 2

        var slots: [CGRect] = []
        slots.reserveCapacity(count)
        var cursorX = padX
        var divFrame: CGRect = .zero
        for i in 0..<count {
            slots.append(CGRect(x: cursorX, y: padY, width: slotW, height: slotH))
            if i == 0 && count > 1 {
                divFrame = CGRect(
                    x: cursorX + slotW + floor((dividerGap - 1) * 0.5),
                    y: floor((popoverH - 22) * 0.5),
                    width: 1,
                    height: 22
                )
                cursorX += slotW + dividerGap
            } else if i < count - 1 {
                cursorX += slotW + slotSpacing
            } else {
                cursorX += slotW
            }
        }

        let popoverW = cursorX + padX
        let safeIndex = min(max(0, initialIndex), count - 1)
        let anchorOffset = slots[safeIndex].midX
        let idealX = cellRectInContainer.midX - anchorOffset
        let edgeMargin: CGFloat = 6
        let clampedX = min(max(edgeMargin, idealX), max(edgeMargin, containerWidth - popoverW - edgeMargin))
        // 永遠出現在當前按壓 Emoji 的正上方（最小 Y >= 0，絕不越界或遮住被按壓格）
        let clampedY = max(0, cellRectInContainer.minY - popoverH - 2)

        return EmojiSkinTonePopoverGeometry(
            frame: CGRect(x: round(clampedX), y: round(clampedY), width: popoverW, height: popoverH),
            slotFrames: slots,
            dividerFrame: divFrame
        )
    }

    func slotIndex(forContainerPoint pt: CGPoint, pressedCellMaxY: CGFloat) -> Int? {
        if pt.y < frame.minY - 44 || pt.y > pressedCellMaxY + 44 {
            return nil
        }
        let localX = pt.x - frame.minX
        if localX < -24 || localX > frame.width + 24 {
            return nil
        }
        var bestIdx = 0
        var bestDist = CGFloat.greatestFiniteMagnitude
        for (i, slot) in slotFrames.enumerated() {
            let d = abs(localX - slot.midX)
            if d < bestDist {
                bestDist = d
                bestIdx = i
            }
        }
        return bestIdx
    }
}

/// 仿 iOS 原生排列與分類方式的內建 Emoji 鍵盤面板（靜態資源驅動，零私有 API）：
/// - iOS 下標題列、橫向滾動網格與原生上方跟隨式膚色變體氣泡統一由 `EmojiGridContainerView` 承載（全區域 `alpha 0.001` 無死角接收觸控，第 0 列長按膚色氣泡亦完整浮於 Emoji 正上方絕不裁切）；
/// - 膚色氣泡同時支援「按住滑動鬆手即選」與「長按彈出後點選變體」兩種原生操作；
/// - 底欄左側「ABC／滬」一鍵返回原輸入鍵盤，中央 9 大分類圖示快速跳轉，右側原生 `EmojiDeleteControl` 支援單擊與按住連續刪除（絕不退回主鍵盤）。
struct EmojiKeyboardView: View {
    let model: KeyboardViewModel

    @Environment(\.naviKeyboardTheme) private var theme
    @State private var selectedCategory: EmojiCategoryID = .recents
    @State private var recentItems: [String] = EmojiCatalog.shared.emojis(for: .recents)
    @State private var skinRefreshToken: Int = 0
    @State private var dismissPopoverToken: Int = 0
    @State private var jumpRequest: (token: Int, category: EmojiCategoryID)?
    @State private var repeatDeleteTask: Task<Void, Never>?

    private let catalog = EmojiCatalog.shared

    private var rowCount: Int {
        theme.layoutClass.isPadFull ? 6 : 5
    }

    private func t(_ key: String) -> String {
        NaviI18n.text(key, script: model.uiScript)
    }

    var body: some View {
        GeometryReader { proxy in
            let totalHeight = max(proxy.size.height, 180)
            let bottomBarHeight: CGFloat = 36
            let headerAreaHeight: CGFloat = theme.layoutClass.isPadFull ? 54 : 48
            let containerHeight = max(150, totalHeight - bottomBarHeight - 3)
            let gridHeight = max(102, containerHeight - headerAreaHeight)
            let cellHeight = floor((gridHeight - CGFloat(rowCount - 1) * 2) / CGFloat(rowCount))
            let fontSize = min(30, max(21, cellHeight * 0.75))

            VStack(spacing: 3) {
                #if canImport(UIKit)
                NativeEmojiGridView(
                    recentItems: recentItems,
                    categoryTitle: t(selectedCategory.titleKey),
                    rowCount: rowCount,
                    headerAreaHeight: headerAreaHeight,
                    cellHeight: cellHeight,
                    fontSize: fontSize,
                    horizontalInset: theme.horizontalPadding + 6,
                    isPadFull: theme.layoutClass.isPadFull,
                    skinRefreshToken: skinRefreshToken,
                    dismissPopoverToken: dismissPopoverToken,
                    jumpRequest: jumpRequest,
                    onSelectEmoji: { displayed, base in
                        insertEmoji(displayed, base: base)
                    },
                    onSkinTonePopoverOpened: {
                        model.feedback.secondaryMenuOpened()
                    },
                    onSkinToneSelectionChanged: {
                        model.feedback.secondaryMenuSelectionChanged()
                    },
                    onCommitSkinToneEmoji: { chosen, base in
                        insertEmoji(chosen, base: base)
                        skinRefreshToken &+= 1
                    },
                    onVisibleCategoryChange: { cat in
                        if selectedCategory != cat {
                            selectedCategory = cat
                        }
                    }
                )
                .frame(height: containerHeight)
                #else
                HStack {
                    Text(t(selectedCategory.titleKey))
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, theme.horizontalPadding + 8)
                .frame(height: headerAreaHeight, alignment: .bottom)

                let rows = Array(repeating: GridItem(.fixed(cellHeight), spacing: 2), count: rowCount)
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(EmojiCategoryID.allCases) { category in
                            let items = category == .recents ? recentItems : catalog.emojis(for: category)
                            if !items.isEmpty {
                                LazyHGrid(rows: rows, spacing: 4) {
                                    ForEach(Array(items.enumerated()), id: \.offset) { _, baseEmoji in
                                        let _ = skinRefreshToken
                                        let displayed = category == .recents ? baseEmoji : catalog.resolvedEmoji(for: baseEmoji)
                                        Button {
                                            insertEmoji(displayed, base: category == .recents ? nil : baseEmoji)
                                        } label: {
                                            Text(displayed)
                                                .font(.system(size: fontSize))
                                                .frame(width: cellHeight + 4, height: cellHeight)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                    }
                    .padding(.horizontal, theme.horizontalPadding + 6)
                }
                .frame(height: gridHeight)
                #endif

                // 底部導覽列：返回鍵盤 + 9 大分類圖示 + 按住連續刪除退格鍵
                HStack(spacing: 4) {
                    Button {
                        dismissPopoverToken &+= 1
                        model.closeEmojiKeyboard()
                    } label: {
                        Text(model.effectiveLetterLayout == .t9 && !model.isEnglish ? (model.isMandarinMode ? "普" : (model.script == .traditional ? "滬" : "沪")) : "ABC")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(theme.functionTextColor ?? .primary)
                            .frame(width: 42, height: 32)
                            .background(theme.capsuleFill, in: .capsule)
                            .contentShape(.capsule)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(t("返回工具列"))

                    HStack(spacing: 0) {
                        ForEach(EmojiCategoryID.allCases) { category in
                            let isSelected = selectedCategory == category
                            Button {
                                dismissPopoverToken &+= 1
                                model.feedback.uiTap()
                                selectedCategory = category
                                let nextToken = (jumpRequest?.token ?? 0) &+ 1
                                jumpRequest = (nextToken, category)
                            } label: {
                                Group {
                                    if category == .people {
                                        Image("EmojiKeyLight", bundle: .module)
                                            .renderingMode(.template)
                                            .resizable()
                                            .aspectRatio(contentMode: .fit)
                                            .frame(width: 15.5, height: 15.5)
                                    } else {
                                        Image(systemName: category.symbolName)
                                            .font(.system(size: 14.5, weight: isSelected ? .semibold : .regular))
                                    }
                                }
                                .foregroundStyle(isSelected ? .primary : .secondary)
                                .frame(maxWidth: .infinity)
                                .frame(height: 30)
                                .background {
                                    if isSelected {
                                        Capsule().fill(theme.capsuleFill)
                                    } else {
                                        Color.primary.opacity(0.001)
                                    }
                                }
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(t(category.titleKey))
                        }
                    }
                    .frame(maxWidth: .infinity)

                    #if canImport(UIKit)
                    NativeEmojiDeleteButton(
                        accessibilityTitle: t("揩脫"),
                        onInitialDelete: {
                            dismissPopoverToken &+= 1
                            model.feedback.keyDown(.delete)
                            model.handle(.delete)
                        },
                        onRepeatDelete: {
                            model.performRepeatDelete()
                        }
                    )
                    .frame(width: 42, height: 32)
                    #else
                    Image(systemName: "delete.left")
                        .font(.system(size: 17, weight: .regular))
                        .foregroundStyle(theme.functionTextColor ?? .primary)
                        .frame(width: 42, height: 32)
                        .background(theme.capsuleFill, in: .capsule)
                        .contentShape(.capsule)
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { _ in
                                    guard repeatDeleteTask == nil else { return }
                                    dismissPopoverToken &+= 1
                                    model.feedback.keyDown(.delete)
                                    model.handle(.delete)
                                    repeatDeleteTask = Task { @MainActor in
                                        try? await Task.sleep(for: .milliseconds(380))
                                        while !Task.isCancelled {
                                            if !model.performRepeatDelete() {
                                                break
                                            }
                                            try? await Task.sleep(for: .milliseconds(65))
                                        }
                                    }
                                }
                                .onEnded { _ in
                                    repeatDeleteTask?.cancel()
                                    repeatDeleteTask = nil
                                }
                        )
                        .accessibilityLabel(t("揩脫"))
                    #endif
                }
                .padding(.horizontal, theme.horizontalPadding + 4)
                .frame(height: bottomBarHeight)
            }
            // 鍵盤擴展中透明背景必須帶極微 alpha（0.001），防止空白區域觸控穿透至宿主 App
            .background(Color.primary.opacity(0.001))
            .scrollEdgeEffectHidden()
        }
        .onAppear {
            recentItems = catalog.emojis(for: .recents)
            selectedCategory = .recents
        }
        .onDisappear {
            repeatDeleteTask?.cancel()
            repeatDeleteTask = nil
            dismissPopoverToken &+= 1
        }
    }

    private func insertEmoji(_ emoji: String, base: String?) {
        model.feedback.candidateSelected()
        catalog.recordUsedEmoji(emoji, base: base)
        recentItems = catalog.emojis(for: .recents)
        model.session.insertLiteral(emoji)
    }
}

#if canImport(UIKit)
private struct NativeEmojiDeleteButton: UIViewRepresentable {
    let accessibilityTitle: String
    let onInitialDelete: () -> Void
    let onRepeatDelete: () -> Bool

    func makeUIView(context: Context) -> EmojiDeleteControl {
        let view = EmojiDeleteControl()
        update(view)
        return view
    }

    func updateUIView(_ uiView: EmojiDeleteControl, context: Context) {
        update(uiView)
    }

    private func update(_ view: EmojiDeleteControl) {
        view.accessibilityLabel = accessibilityTitle
        view.onInitialDelete = onInitialDelete
        view.onRepeatDelete = onRepeatDelete
    }
}

/// 原生 UIKit 刪除鍵：按下即刪 1 字，按住滿 380ms 後每 65ms 連續刪除，全程保持在 Emoji 鍵盤內不跳回主鍵盤。
@MainActor
final class EmojiDeleteControl: UIControl {
    var onInitialDelete: (() -> Void)?
    var onRepeatDelete: (() -> Bool)?

    private let backgroundPill = UIView()
    private let iconView = UIImageView()
    private var repeatTask: Task<Void, Never>?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isAccessibilityElement = true
        accessibilityTraits = .button
        backgroundColor = UIColor(white: 1, alpha: 0.001)

        backgroundPill.isUserInteractionEnabled = false
        backgroundPill.layer.cornerCurve = .continuous
        addSubview(backgroundPill)

        let config = UIImage.SymbolConfiguration(pointSize: 17, weight: .regular)
        iconView.image = UIImage(systemName: "delete.left", withConfiguration: config)
        iconView.tintColor = .label
        iconView.contentMode = .center
        iconView.isUserInteractionEnabled = false
        addSubview(iconView)

        updateVisualState(pressed: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        backgroundPill.frame = bounds
        backgroundPill.layer.cornerRadius = bounds.height * 0.5
        iconView.frame = bounds
    }

    private func updateVisualState(pressed: Bool) {
        backgroundPill.backgroundColor = UIColor { trait in
            if pressed {
                return trait.userInterfaceStyle == .dark
                    ? UIColor(white: 1.0, alpha: 0.30)
                    : UIColor(white: 0.0, alpha: 0.18)
            }
            return trait.userInterfaceStyle == .dark
                ? UIColor(white: 1.0, alpha: 0.14)
                : UIColor(white: 0.0, alpha: 0.08)
        }
    }

    private func stopRepeating() {
        repeatTask?.cancel()
        repeatTask = nil
        updateVisualState(pressed: false)
    }

    override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        if newWindow == nil {
            stopRepeating()
        }
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
        stopRepeating()
        updateVisualState(pressed: true)
        onInitialDelete?()
        repeatTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(380))
            while !Task.isCancelled {
                guard let self else { break }
                if !(self.onRepeatDelete?() ?? false) {
                    break
                }
                try? await Task.sleep(for: .milliseconds(65))
            }
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        stopRepeating()
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesCancelled(touches, with: event)
        stopRepeating()
    }
}

private struct NativeEmojiGridView: UIViewRepresentable {
    let recentItems: [String]
    let categoryTitle: String
    let rowCount: Int
    let headerAreaHeight: CGFloat
    let cellHeight: CGFloat
    let fontSize: CGFloat
    let horizontalInset: CGFloat
    let isPadFull: Bool
    let skinRefreshToken: Int
    let dismissPopoverToken: Int
    let jumpRequest: (token: Int, category: EmojiCategoryID)?
    let onSelectEmoji: (String, String?) -> Void
    let onSkinTonePopoverOpened: () -> Void
    let onSkinToneSelectionChanged: () -> Void
    let onCommitSkinToneEmoji: (String, String) -> Void
    let onVisibleCategoryChange: (EmojiCategoryID) -> Void

    func makeUIView(context: Context) -> EmojiGridContainerView {
        let view = EmojiGridContainerView()
        update(view)
        return view
    }

    func updateUIView(_ view: EmojiGridContainerView, context: Context) {
        update(view)
    }

    private func update(_ view: EmojiGridContainerView) {
        view.onSelectEmoji = onSelectEmoji
        view.onSkinTonePopoverOpened = onSkinTonePopoverOpened
        view.onSkinToneSelectionChanged = onSkinToneSelectionChanged
        view.onCommitSkinToneEmoji = onCommitSkinToneEmoji
        view.onVisibleCategoryChange = onVisibleCategoryChange
        view.configure(
            recentItems: recentItems,
            categoryTitle: categoryTitle,
            rowCount: rowCount,
            headerAreaHeight: headerAreaHeight,
            cellHeight: cellHeight,
            fontSize: fontSize,
            horizontalInset: horizontalInset,
            isPadFull: isPadFull,
            skinRefreshToken: skinRefreshToken,
            dismissPopoverToken: dismissPopoverToken
        )
        if let req = jumpRequest {
            view.applyJumpIfNeeded(token: req.token, category: req.category)
        }
    }
}

/// 原生上方跟隨式 Emoji 膚色變體氣泡（對齊 iOS 原生視覺：左側黃色基礎款＋細分隔線＋右側 5 款膚色，支援按住滑動鬆手與點選兩種操作）。
@MainActor
private final class EmojiSkinTonePopoverView: UIView {
    private(set) var baseEmoji: String = ""
    private(set) var choices: [String] = []
    private(set) var geometry: EmojiSkinTonePopoverGeometry?
    private(set) var pressedCellMaxY: CGFloat = 0

    var onSelectionChanged: (() -> Void)?
    var onCommitChoice: ((String, String) -> Void)?

    private let selectionPill = UIView()
    private let dividerView = UIView()
    private var slotLabels: [UILabel] = []

    var selectedIndex: Int? {
        didSet {
            guard selectedIndex != oldValue else { return }
            updateSelectionHighlight()
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isHidden = true
        layer.cornerRadius = 18
        layer.cornerCurve = .continuous
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.20
        layer.shadowRadius = 10
        layer.shadowOffset = CGSize(width: 0, height: 4)
        backgroundColor = UIColor { trait in
            trait.userInterfaceStyle == .dark
                ? UIColor(red: 0.23, green: 0.23, blue: 0.25, alpha: 0.98)
                : UIColor.white
        }

        selectionPill.isUserInteractionEnabled = false
        selectionPill.layer.cornerRadius = 10
        selectionPill.layer.cornerCurve = .continuous
        selectionPill.backgroundColor = UIColor { trait in
            trait.userInterfaceStyle == .dark
                ? UIColor(red: 0.38, green: 0.38, blue: 0.41, alpha: 1.0)
                : UIColor(red: 0.90, green: 0.90, blue: 0.92, alpha: 1.0)
        }
        addSubview(selectionPill)

        dividerView.isUserInteractionEnabled = false
        dividerView.backgroundColor = .separator
        addSubview(dividerView)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func present(
        baseEmoji: String,
        choices: [String],
        initialIndex: Int,
        geometry: EmojiSkinTonePopoverGeometry,
        pressedCellMaxY: CGFloat,
        isPadFull: Bool
    ) {
        self.baseEmoji = baseEmoji
        self.choices = choices
        self.geometry = geometry
        self.pressedCellMaxY = pressedCellMaxY

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        frame = geometry.frame
        dividerView.frame = geometry.dividerFrame
        dividerView.isHidden = geometry.dividerFrame.isEmpty

        while slotLabels.count < choices.count {
            let lbl = UILabel()
            lbl.isUserInteractionEnabled = false
            lbl.textAlignment = .center
            lbl.backgroundColor = .clear
            addSubview(lbl)
            slotLabels.append(lbl)
        }

        let font = UIFont.systemFont(ofSize: isPadFull ? 30 : 27)
        for (i, lbl) in slotLabels.enumerated() {
            if i < choices.count && i < geometry.slotFrames.count {
                lbl.font = font
                lbl.text = choices[i]
                lbl.frame = geometry.slotFrames[i]
                lbl.isHidden = false
            } else {
                lbl.isHidden = true
            }
        }

        selectedIndex = min(max(0, initialIndex), max(0, choices.count - 1))
        updateSelectionHighlight()
        isHidden = false
        CATransaction.commit()
    }

    func dismiss() {
        isHidden = true
        geometry = nil
        choices = []
        baseEmoji = ""
    }

    private func updateSelectionHighlight() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let idx = selectedIndex, let geom = geometry, idx >= 0, idx < geom.slotFrames.count {
            selectionPill.frame = geom.slotFrames[idx]
            selectionPill.isHidden = false
        } else {
            selectionPill.isHidden = true
        }
        CATransaction.commit()
    }

    // 支援長按放手後直接在氣泡上點選或橫滑選擇變體
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first, let superview, let geom = geometry else { return }
        let pt = touch.location(in: superview)
        if let idx = geom.slotIndex(forContainerPoint: pt, pressedCellMaxY: frame.maxY + 20) {
            if selectedIndex != idx {
                selectedIndex = idx
                onSelectionChanged?()
            }
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first, let superview, let geom = geometry else { return }
        let pt = touch.location(in: superview)
        let nextIdx = geom.slotIndex(forContainerPoint: pt, pressedCellMaxY: frame.maxY + 20)
        if selectedIndex != nextIdx {
            selectedIndex = nextIdx
            if nextIdx != nil {
                onSelectionChanged?()
            }
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        if let idx = selectedIndex, idx >= 0, idx < choices.count {
            let chosen = choices[idx]
            let base = baseEmoji
            dismiss()
            onCommitChoice?(chosen, base)
        } else {
            dismiss()
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        dismiss()
    }
}

/// 包含頂部分類標題、橫向 Emoji 滾動網格與上方跟隨式膚色變體氣泡的統一原生容器：
/// - 預留頂部 `headerAreaHeight`（48–54pt），使第 0 列 Emoji 長按彈出的 46pt 膚色氣泡亦 100% 位於容器 `bounds` 正上方，絕不向下遮擋、絕不被視窗裁切且觸控 100% 命中。
@MainActor
final class EmojiGridContainerView: UIView {
    var onSelectEmoji: ((String, String?) -> Void)?
    var onSkinTonePopoverOpened: (() -> Void)?
    var onSkinToneSelectionChanged: (() -> Void)?
    var onCommitSkinToneEmoji: ((String, String) -> Void)?
    var onVisibleCategoryChange: ((EmojiCategoryID) -> Void)?

    private let headerLabel = UILabel()
    private let scrollView = EmojiGridScrollView()
    private let dismissBackdrop = UIControl()
    private let popoverView = EmojiSkinTonePopoverView()

    private var headerAreaHeight: CGFloat = 48
    private var horizontalInset: CGFloat = 10
    private var isPadFull: Bool = false
    private var lastDismissToken: Int = 0

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor(white: 1, alpha: 0.001)
        clipsToBounds = false

        headerLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        headerLabel.textColor = .secondaryLabel
        headerLabel.isUserInteractionEnabled = false
        addSubview(headerLabel)

        addSubview(scrollView)

        dismissBackdrop.backgroundColor = UIColor(white: 1, alpha: 0.001)
        dismissBackdrop.isHidden = true
        dismissBackdrop.addTarget(self, action: #selector(handleBackdropTap), for: .touchDown)
        addSubview(dismissBackdrop)

        addSubview(popoverView)

        scrollView.onSelectEmoji = { [weak self] displayed, base in
            guard let self else { return }
            if !self.popoverView.isHidden {
                self.hidePopover()
                return
            }
            self.onSelectEmoji?(displayed, base)
        }
        scrollView.onVisibleCategoryChange = { [weak self] cat in
            self?.onVisibleCategoryChange?(cat)
        }
        scrollView.onBeginSkinToneLongPress = { [weak self] base, displayed, choices, cellFrameInScroll in
            self?.presentPopover(base: base, displayed: displayed, choices: choices, cellFrameInScroll: cellFrameInScroll)
        }
        scrollView.onMoveSkinToneLongPress = { [weak self] pointInScroll in
            guard let self, !self.popoverView.isHidden, let geom = self.popoverView.geometry else { return }
            let pt = self.scrollView.convert(pointInScroll, to: self)
            let nextIdx = geom.slotIndex(forContainerPoint: pt, pressedCellMaxY: self.popoverView.pressedCellMaxY)
            if self.popoverView.selectedIndex != nextIdx {
                self.popoverView.selectedIndex = nextIdx
                if nextIdx != nil {
                    self.onSkinToneSelectionChanged?()
                }
            }
        }
        scrollView.onEndSkinToneLongPress = { [weak self] didDrag in
            guard let self, !self.popoverView.isHidden else { return }
            if didDrag {
                if let idx = self.popoverView.selectedIndex, idx >= 0, idx < self.popoverView.choices.count {
                    let chosen = self.popoverView.choices[idx]
                    let base = self.popoverView.baseEmoji
                    self.hidePopover()
                    self.onCommitSkinToneEmoji?(chosen, base)
                } else {
                    self.hidePopover()
                }
            } else {
                // 長按後未滑動即鬆手：保留上方氣泡並啟用背景遮罩，讓用戶可直接點選任意膚色變體
                self.dismissBackdrop.isHidden = false
            }
        }
        scrollView.onCancelSkinToneLongPress = { [weak self] in
            self?.hidePopover()
        }

        popoverView.onSelectionChanged = { [weak self] in
            self?.onSkinToneSelectionChanged?()
        }
        popoverView.onCommitChoice = { [weak self] chosen, base in
            guard let self else { return }
            self.dismissBackdrop.isHidden = true
            self.onCommitSkinToneEmoji?(chosen, base)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(
        recentItems: [String],
        categoryTitle: String,
        rowCount: Int,
        headerAreaHeight: CGFloat,
        cellHeight: CGFloat,
        fontSize: CGFloat,
        horizontalInset: CGFloat,
        isPadFull: Bool,
        skinRefreshToken: Int,
        dismissPopoverToken: Int
    ) {
        self.headerAreaHeight = headerAreaHeight
        self.horizontalInset = horizontalInset
        self.isPadFull = isPadFull
        if headerLabel.text != categoryTitle {
            headerLabel.text = categoryTitle
        }
        if dismissPopoverToken != lastDismissToken {
            lastDismissToken = dismissPopoverToken
            hidePopover()
        }
        scrollView.configure(
            recentItems: recentItems,
            rowCount: rowCount,
            cellHeight: cellHeight,
            fontSize: fontSize,
            horizontalInset: horizontalInset,
            skinRefreshToken: skinRefreshToken
        )
        setNeedsLayout()
    }

    func applyJumpIfNeeded(token: Int, category: EmojiCategoryID) {
        scrollView.applyJumpIfNeeded(token: token, category: category)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let labelHeight: CGFloat = 20
        headerLabel.frame = CGRect(
            x: horizontalInset + 2,
            y: max(0, headerAreaHeight - labelHeight - 3),
            width: max(0, bounds.width - (horizontalInset + 2) * 2),
            height: labelHeight
        )
        scrollView.frame = CGRect(
            x: 0,
            y: headerAreaHeight,
            width: bounds.width,
            height: max(0, bounds.height - headerAreaHeight)
        )
        dismissBackdrop.frame = bounds
    }

    private func presentPopover(base: String, displayed: String, choices: [String], cellFrameInScroll: CGRect) {
        let cellInContainer = scrollView.convert(cellFrameInScroll, to: self)
        let initialIdx = choices.firstIndex(of: displayed) ?? 0
        let geom = EmojiSkinTonePopoverGeometry.compute(
            cellRectInContainer: cellInContainer,
            containerWidth: bounds.width,
            choiceCount: choices.count,
            initialIndex: initialIdx,
            isPadFull: isPadFull
        )
        dismissBackdrop.isHidden = true
        popoverView.present(
            baseEmoji: base,
            choices: choices,
            initialIndex: initialIdx,
            geometry: geom,
            pressedCellMaxY: cellInContainer.maxY,
            isPadFull: isPadFull
        )
        onSkinTonePopoverOpened?()
    }

    private func hidePopover() {
        popoverView.dismiss()
        dismissBackdrop.isHidden = true
    }

    @objc private func handleBackdropTap() {
        hidePopover()
    }
}

/// 原生 UIKit 橫向 Emoji 滾動視圖：
/// - `backgroundColor = UIColor(white: 1, alpha: 0.001)` 覆蓋 100% 空白縫隙與未填滿欄，手指落在任意空白位置皆可 0 延遲橫滑；
/// - 所有 `UILabel` 子視圖 `isUserInteractionEnabled = false`，長按進入膚色選擇時暫停滾動並將後續滑動／抬手全程轉發予上方跟隨式氣泡。
@MainActor
final class EmojiGridScrollView: UIScrollView, UIScrollViewDelegate {
    private struct CellSpec {
        let frame: CGRect
        let category: EmojiCategoryID
        let baseEmoji: String
        let displayedEmoji: String
    }

    var onSelectEmoji: ((String, String?) -> Void)?
    var onBeginSkinToneLongPress: ((String, String, [String], CGRect) -> Void)?
    var onMoveSkinToneLongPress: ((CGPoint) -> Void)?
    var onEndSkinToneLongPress: ((Bool) -> Void)?
    var onCancelSkinToneLongPress: (() -> Void)?
    var onVisibleCategoryChange: ((EmojiCategoryID) -> Void)?

    private var cells: [CellSpec] = []
    private var categoryOffsets: [(category: EmojiCategoryID, minX: CGFloat)] = []
    private var visibleLabels: [Int: UILabel] = [:]
    private var reusePool: [UILabel] = []
    private let pressHighlight = UIView()

    private var lastRecentItems: [String] = []
    private var lastRowCount: Int = 0
    private var lastCellHeight: CGFloat = 0
    private var lastFontSize: CGFloat = 0
    private var lastInset: CGFloat = 0
    private var lastSkinToken: Int = -1
    private var lastAppliedJumpToken: Int?
    private var isProgrammaticJump = false

    private var isTrackingSkinPopover = false
    private var longPressOrigin: CGPoint = .zero
    private var longPressHasMoved = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        delegate = self
        contentInsetAdjustmentBehavior = .never
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        alwaysBounceHorizontal = true
        alwaysBounceVertical = false
        delaysContentTouches = false
        canCancelContentTouches = true
        // 徹底關閉 iOS 26/27 UIScrollView 四邊自動疊加的 Liquid Glass 模糊邊緣遮罩，避免遮擋首行 Emoji 影響閱讀
        topEdgeEffect.isHidden = true
        leftEdgeEffect.isHidden = true
        bottomEdgeEffect.isHidden = true
        rightEdgeEffect.isHidden = true
        // 鍵盤擴展內全透明區域無法接收觸摸，必須設極微 alpha 0.001
        backgroundColor = UIColor(white: 1, alpha: 0.001)

        pressHighlight.isHidden = true
        pressHighlight.isUserInteractionEnabled = false
        pressHighlight.layer.cornerRadius = 8
        pressHighlight.layer.cornerCurve = .continuous
        pressHighlight.backgroundColor = UIColor { trait in
            trait.userInterfaceStyle == .dark
                ? UIColor(white: 1.0, alpha: 0.18)
                : UIColor(white: 0.0, alpha: 0.10)
        }
        addSubview(pressHighlight)

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        tap.cancelsTouchesInView = false

        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
        longPress.minimumPressDuration = 0.28
        longPress.allowableMovement = 12
        longPress.cancelsTouchesInView = false
        tap.require(toFail: longPress)

        addGestureRecognizer(tap)
        addGestureRecognizer(longPress)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configure(
        recentItems: [String],
        rowCount: Int,
        cellHeight: CGFloat,
        fontSize: CGFloat,
        horizontalInset: CGFloat,
        skinRefreshToken: Int
    ) {
        guard recentItems != lastRecentItems
            || rowCount != lastRowCount
            || abs(cellHeight - lastCellHeight) > 0.1
            || abs(fontSize - lastFontSize) > 0.1
            || abs(horizontalInset - lastInset) > 0.1
            || skinRefreshToken != lastSkinToken else {
            return
        }

        lastRecentItems = recentItems
        lastRowCount = rowCount
        lastCellHeight = cellHeight
        lastFontSize = fontSize
        lastInset = horizontalInset
        lastSkinToken = skinRefreshToken

        rebuildLayout()
    }

    func applyJumpIfNeeded(token: Int, category: EmojiCategoryID) {
        guard lastAppliedJumpToken != token else { return }
        lastAppliedJumpToken = token
        guard let entry = categoryOffsets.first(where: { $0.category == category }) else { return }
        let maxOffset = max(0, contentSize.width - bounds.width)
        let targetX = min(max(0, entry.minX - lastInset), maxOffset)
        isProgrammaticJump = true
        setContentOffset(CGPoint(x: targetX, y: 0), animated: false)
        layoutVisibleCells()
        isProgrammaticJump = false
    }

    private func rebuildLayout() {
        let catalog = EmojiCatalog.shared
        let rows = max(1, lastRowCount)
        let cellW = lastCellHeight + 4
        let cellH = lastCellHeight
        let colGap: CGFloat = 4
        let rowGap: CGFloat = 2
        let catGap: CGFloat = 14

        var builtCells: [CellSpec] = []
        builtCells.reserveCapacity(1950)
        var builtCatOffsets: [(EmojiCategoryID, CGFloat)] = []

        var cursorX = lastInset
        for category in EmojiCategoryID.allCases {
            let items = category == .recents ? lastRecentItems : catalog.emojis(for: category)
            guard !items.isEmpty else { continue }
            builtCatOffsets.append((category, cursorX))

            let colCount = (items.count + rows - 1) / rows
            for (idx, base) in items.enumerated() {
                let col = idx / rows
                let row = idx % rows
                let x = cursorX + CGFloat(col) * (cellW + colGap)
                let y = CGFloat(row) * (cellH + rowGap)
                let displayed = category == .recents ? base : catalog.resolvedEmoji(for: base)
                builtCells.append(
                    CellSpec(
                        frame: CGRect(x: x, y: y, width: cellW, height: cellH),
                        category: category,
                        baseEmoji: base,
                        displayedEmoji: displayed
                    )
                )
            }
            cursorX += CGFloat(colCount) * cellW + CGFloat(max(0, colCount - 1)) * colGap + catGap
        }

        let totalW = max(bounds.width, cursorX - catGap + lastInset)
        let totalH = CGFloat(rows) * cellH + CGFloat(max(0, rows - 1)) * rowGap

        cells = builtCells
        categoryOffsets = builtCatOffsets
        contentSize = CGSize(width: totalW, height: totalH)

        for (_, label) in visibleLabels {
            label.isHidden = true
            reusePool.append(label)
        }
        visibleLabels.removeAll(keepingCapacity: true)
        layoutVisibleCells()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layoutVisibleCells()
    }

    private func layoutVisibleCells() {
        guard bounds.width > 0, !cells.isEmpty else { return }
        let minVisibleX = contentOffset.x - 80
        let maxVisibleX = contentOffset.x + bounds.width + 80

        for (index, label) in Array(visibleLabels) {
            if index >= cells.count || cells[index].frame.maxX < minVisibleX || cells[index].frame.minX > maxVisibleX {
                label.isHidden = true
                visibleLabels.removeValue(forKey: index)
                reusePool.append(label)
            }
        }

        let font = UIFont.systemFont(ofSize: lastFontSize)
        var lo = 0
        var hi = cells.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if cells[mid].frame.maxX < minVisibleX {
                lo = mid + 1
            } else {
                hi = mid
            }
        }

        var idx = lo
        while idx < cells.count {
            let spec = cells[idx]
            if spec.frame.minX > maxVisibleX { break }
            if visibleLabels[idx] == nil {
                let label = dequeueLabel()
                label.font = font
                label.text = spec.displayedEmoji
                label.frame = spec.frame
                label.isHidden = false
                visibleLabels[idx] = label
            }
            idx += 1
        }
    }

    private func dequeueLabel() -> UILabel {
        if let reused = reusePool.popLast() {
            return reused
        }
        let label = UILabel()
        label.isUserInteractionEnabled = false
        label.textAlignment = .center
        label.backgroundColor = .clear
        addSubview(label)
        return label
    }

    private func cellIndex(at point: CGPoint) -> Int? {
        for (idx, label) in visibleLabels where !label.isHidden {
            if label.frame.insetBy(dx: -2, dy: -1).contains(point) {
                return idx
            }
        }
        return nil
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesBegan(touches, with: event)
        guard let pt = touches.first?.location(in: self), let idx = cellIndex(at: pt), idx < cells.count else {
            pressHighlight.isHidden = true
            return
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pressHighlight.frame = cells[idx].frame
        pressHighlight.isHidden = false
        CATransaction.commit()
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesEnded(touches, with: event)
        pressHighlight.isHidden = true
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        super.touchesCancelled(touches, with: event)
        pressHighlight.isHidden = true
    }

    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        pressHighlight.isHidden = true
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        layoutVisibleCells()
        guard !isProgrammaticJump, !categoryOffsets.isEmpty else { return }
        let probeX = scrollView.contentOffset.x + lastInset + 24
        var active = categoryOffsets[0].category
        for item in categoryOffsets where item.minX <= probeX {
            active = item.category
        }
        onVisibleCategoryChange?(active)
    }

    @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
        guard recognizer.state == .ended else { return }
        pressHighlight.isHidden = true
        let pt = recognizer.location(in: self)
        guard let idx = cellIndex(at: pt), idx < cells.count else { return }
        let spec = cells[idx]
        onSelectEmoji?(spec.displayedEmoji, spec.category == .recents ? nil : spec.baseEmoji)
    }

    @objc private func handleLongPress(_ recognizer: UILongPressGestureRecognizer) {
        switch recognizer.state {
        case .began:
            pressHighlight.isHidden = true
            let pt = recognizer.location(in: self)
            guard let idx = cellIndex(at: pt), idx < cells.count else { return }
            let spec = cells[idx]
            guard spec.category != .recents else { return }
            let choices = EmojiCatalog.shared.skinToneChoices(for: spec.baseEmoji)
            guard choices.count > 1 else { return }

            // 暫停滾動並中斷尚處於 .possible 的 pan 手勢，使後續橫向滑動 100% 用於在上方氣泡中切換膚色
            isScrollEnabled = false
            isTrackingSkinPopover = true
            longPressOrigin = pt
            longPressHasMoved = false
            onBeginSkinToneLongPress?(spec.baseEmoji, spec.displayedEmoji, choices, spec.frame)

        case .changed:
            guard isTrackingSkinPopover else { return }
            let pt = recognizer.location(in: self)
            if !longPressHasMoved, hypot(pt.x - longPressOrigin.x, pt.y - longPressOrigin.y) >= 5 {
                longPressHasMoved = true
            }
            if longPressHasMoved {
                onMoveSkinToneLongPress?(pt)
            }

        case .ended:
            guard isTrackingSkinPopover else { return }
            let didMove = longPressHasMoved
            isTrackingSkinPopover = false
            longPressHasMoved = false
            isScrollEnabled = true
            onEndSkinToneLongPress?(didMove)

        case .cancelled, .failed:
            guard isTrackingSkinPopover else { return }
            isTrackingSkinPopover = false
            longPressHasMoved = false
            isScrollEnabled = true
            onCancelSkinToneLongPress?()

        default:
            break
        }
    }
}
#endif
