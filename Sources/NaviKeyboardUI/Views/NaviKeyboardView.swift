import NaviCore
import NaviLexiconData
import SwiftUI

/// 鍵盤根視圖。鍵盤擴展與 App 內預覽共用。
public struct NaviKeyboardView: View {
    let model: KeyboardViewModel

    @Environment(\.naviKeyboardTheme) private var theme

    public init(model: KeyboardViewModel) {
        self.model = model
    }

    private var showsDictionaryPopup: Bool { model.activePanel == .dictionary }
    private var showsT9Syllables: Bool { model.showsT9SyllableBar }
    private var baseTheme: NaviKeyboardTheme {
        (theme.skinID == model.skin && theme.layoutClass == model.layoutClass)
            ? theme
            : .theme(for: model.skin, layoutClass: model.layoutClass)
    }
    private var effectiveTheme: NaviKeyboardTheme {
        model.usesT9Grid ? baseTheme.applyingT9CompactMetrics() : baseTheme
    }

    public var body: some View {
        let currentBaseTheme = baseTheme
        let activeTheme = effectiveTheme
        let targetHeight = model.preferredHeight(for: currentBaseTheme)
        let hasTopBars = model.activePanel != .emoji && showsT9Syllables
        VStack(spacing: 2) {
            if model.activePanel == .emoji {
                EmojiKeyboardView(model: model)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transaction { $0.animation = nil }
            } else {
                TopBar(model: model)
                    .zIndex(0)

                if showsDictionaryPopup {
                    DictionaryPopupView(model: model)
                        .padding(.bottom, activeTheme.dictionaryPopupBottomPadding)
                        .transition(
                            .asymmetric(
                                insertion: .opacity
                                    .combined(with: .scale(scale: 0.94, anchor: .top))
                                    .combined(with: .offset(y: -8)),
                                removal: .opacity
                                    .combined(with: .scale(scale: 0.96, anchor: .top))
                                    .combined(with: .offset(y: -4))
                            )
                        )
                        .zIndex(2)
                }

                ZStack {
                    if model.activePanel == .clipboard {
                        ClipboardPanelView(model: model)
                            .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
                    } else {
                        // 展開候選面板時鍵位區不銷毀，只淡出並停止接收觸控：收起時無需重建整塊鍵盤
                        KeyboardKeysView(model: model)
                            .opacity(model.isCandidatePanelExpanded ? 0 : 1)
                            .allowsHitTesting(!model.isCandidatePanelExpanded)
                            // 開關詞典框時鍵位區直接移到新位置，不跟隨彈簧動畫：動畫期間觸控按最終位置判定、畫面卻仍在途中，會令按鍵錯位
                            .transaction { $0.animation = nil }
                    }
                }
                // 候選面板自頂向下鋪開；只裁切面板自身的容器，不影響首行按鍵向上彈出的放大氣泡或九鍵十字標點浮層
                .overlay(alignment: .top) {
                    ZStack(alignment: .top) {
                        if model.isCandidatePanelExpanded {
                            CandidatePanel(model: model)
                                .transition(.move(edge: .top))
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .clipped()
                }
                .zIndex((model.showsSecondaryMenu || model.t9FlickPopup != nil) ? 3 : 1)
            }
        }
        .animation(.spring(response: 0.28, dampingFraction: 0.85), value: model.activePanel)
        .padding(.top, model.activePanel == .emoji ? 2 : 7)
        .padding(.bottom, activeTheme.bottomPadding)
        .scrollEdgeEffectHidden()
        .environment(\.locale, Locale(identifier: model.uiScript.localeIdentifier))
        // 高度由宿主約束決定；九鍵選讀音欄與詞典彈窗變動時直接更新高度。
        .frame(maxHeight: .infinity, alignment: .bottom)
        .overlay(alignment: .top) {
            if hasTopBars {
                T9SyllableStripView(model: model)
                    .transaction { $0.animation = nil }
                    .padding(.top, 7)
            }
        }
        .overlay {
            if let deleteMenu = model.candidateDeleteMenu {
                CandidateDeleteMenuOverlay(
                    menu: deleteMenu,
                    script: model.uiScript,
                    onDelete: { model.confirmDeleteUserMemoryCandidate() },
                    onDismiss: { model.dismissCandidateDeleteMenu() }
                )
                .transition(.opacity.combined(with: .scale(scale: 0.92)))
                .zIndex(20)
            }
            if let mirror = model.voiceMirrorSession, mirror.activePopoverSegmentID != nil {
                VoiceMirrorAlternativePopover(model: model, mirror: mirror)
                    .zIndex(22)
            }
        }
        .background {
            if let boardBackground = activeTheme.boardBackground {
                FeatheredSkinBackground(
                    color: boardBackground,
                    topFeatherHeight: hasTopBars ? 28 : 24,
                    bottomFeatherHeight: 36
                )
            }
        }
        .environment(\.naviKeyboardTheme, activeTheme)
        .onChange(of: targetHeight, initial: true) { _, nextHeight in
            model.onPreferredHeightChange?(nextHeight)
        }
    }
}

/// 長按候選列／候選面板中的用戶記憶詞時，自候選上方彈起的 Liquid Glass「刪脫」浮動按鈕。
private struct CandidateDeleteMenuOverlay: View {
    let menu: CandidateDeleteMenuState
    let script: ScriptOutput
    let onDelete: () -> Void
    let onDismiss: () -> Void

    @State private var isPoppedUp = false

    private static let pillWidth: CGFloat = 94
    private static let pillHeight: CGFloat = 36

    var body: some View {
        GeometryReader { proxy in
            let rootGlobal = proxy.frame(in: .global)
            let size = proxy.size
            let localRect = menu.anchorGlobalRect.offsetBy(dx: -rootGlobal.minX, dy: -rootGlobal.minY)
            let halfW = Self.pillWidth * 0.5
            let halfH = Self.pillHeight * 0.5
            let minX = min(12 + halfW, size.width * 0.5)
            let maxX = max(minX, size.width - 12 - halfW)
            let centerX = min(max(localRect.midX, minX), maxX)
            // 優先自候選正上方彈起；僅在頂部毫無空間時退回正下方以免完全遮蓋目標詞。
            let placesAbove = localRect.minY >= 24
            let desiredY: CGFloat = placesAbove
                ? max(2 + halfH, localRect.minY - 5 - halfH)
                : localRect.maxY + 6 + halfH
            let centerY = min(max(desiredY, 2 + halfH), max(2 + halfH, size.height - 8 - halfH))

            ZStack(alignment: .topLeading) {
                Color.primary.opacity(0.001)
                    .contentShape(.rect)
                    .onTapGesture {
                        onDismiss()
                    }

                Button(role: .destructive) {
                    onDelete()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "trash")
                            .font(.system(size: 13.5, weight: .semibold))
                        Text(NaviI18n.text("刪脫", script: script))
                            .font(.system(size: 15, weight: .semibold))
                    }
                    .foregroundStyle(.red)
                    .padding(.horizontal, 14)
                    .frame(minWidth: Self.pillWidth, minHeight: Self.pillHeight)
                    .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .glassEffect(.regular.interactive(), in: .capsule)
                .scaleEffect(isPoppedUp ? 1.0 : 0.55, anchor: placesAbove ? .bottom : .top)
                .offset(y: isPoppedUp ? 0 : (placesAbove ? 10 : -10))
                .opacity(isPoppedUp ? 1.0 : 0.0)
                .position(x: centerX, y: centerY)
                .accessibilityLabel(NaviI18n.text("刪脫", script: script))
            }
            .frame(width: size.width, height: size.height)
            .onAppear {
                isPoppedUp = false
                withAnimation(.spring(response: 0.28, dampingFraction: 0.72)) {
                    isPoppedUp = true
                }
            }
        }
    }
}

/// 自訂皮膚底色：因 iOS 鍵盤擴展上下外框（頂部圓角帽沿與底部地球／聽寫列）由系統獨立繪製且不可越界覆寫，
/// 自訂皮膚底部整體抬高 5pt（共 11pt 留白），並於頂部（24–28pt）與底部（36pt：從末列鍵帽後方提前起漸變、在底部 11pt 留白區柔和收尾至全透明）採用高密度餘弦平滑曲線融入系統 Liquid Glass 毛玻璃。
private struct FeatheredSkinBackground: View {
    let color: Color
    var topFeatherHeight: CGFloat = 28
    var bottomFeatherHeight: CGFloat = 36

    private static let sampleCount = 16

    private static func gradientStops(color: Color, topEnd: CGFloat, bottomStart: CGFloat) -> [Gradient.Stop] {
        var stops: [Gradient.Stop] = []
        stops.reserveCapacity((sampleCount + 1) * 2)

        for i in 0...sampleCount {
            let t = CGFloat(i) / CGFloat(sampleCount)
            let alpha = 0.5 - 0.5 * cos(.pi * Double(t))
            stops.append(.init(color: color.opacity(alpha), location: topEnd * t))
        }

        let bottomSpan = 1.0 - bottomStart
        for i in 0...sampleCount {
            let t = CGFloat(i) / CGFloat(sampleCount)
            let alpha = 0.5 + 0.5 * cos(.pi * Double(t))
            stops.append(.init(color: color.opacity(alpha), location: bottomStart + bottomSpan * t))
        }

        return stops
    }

    var body: some View {
        GeometryReader { proxy in
            let h = max(proxy.size.height, 1)
            let topEnd = min(topFeatherHeight / h, 0.48)
            let bottomStart = max(1.0 - bottomFeatherHeight / h, 0.52)
            // 直接以 LinearGradient 繪製帶透明度的底色（走原生 CAGradientLayer，不建 CALayer.mask 離屏點陣緩衝區，省下約 10MB 記憶體）
            LinearGradient(
                stops: Self.gradientStops(color: color, topEnd: topEnd, bottomStart: bottomStart),
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// 九鍵組字期間獨立排在候選欄正上方的橫向「選讀音列」（對齊 iOS 原生九鍵樣式，如按 64 顯示 `mi  ni  ng  m  n  o`）：
/// 點選任一讀音即鎖定首段拼音並自動插入 `'` 分隔符；配合左下角「選拼音」鍵可循環高亮並以「選定」空白鍵一鍵鎖定。
struct T9SyllableStripView: View {
    let model: KeyboardViewModel

    @Environment(\.naviKeyboardTheme) private var theme

    var body: some View {
        let options = model.session.syllableOptions
        let isSelecting = model.session.isSelectingSyllable
        let highlightedIdx = model.session.highlightedSyllableIndex

        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(Array(options.enumerated()), id: \.element.id) { index, option in
                        let isHighlighted = isSelecting && index == highlightedIdx
                        Button {
                            model.selectSyllableOption(option)
                        } label: {
                            Text(option.text)
                                .font(.system(size: 16.5, weight: isHighlighted ? .semibold : .regular))
                                .foregroundStyle(isHighlighted ? (theme.primaryCandidateTextColor ?? .primary) : .primary)
                                .padding(.horizontal, 9)
                                .frame(height: 24)
                                .background {
                                    if isHighlighted {
                                        Capsule().fill(theme.capsuleFill)
                                    } else {
                                        Color.primary.opacity(0.001)
                                    }
                                }
                                .overlay {
                                    if isHighlighted, theme.capsuleBorderColor != .clear {
                                        Capsule().strokeBorder(theme.capsuleBorderColor, lineWidth: 1)
                                    }
                                }
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .id(index)
                        .accessibilityLabel("拼音：\(option.text)")
                    }
                }
                .padding(.horizontal, theme.horizontalPadding + 4)
            }
            .scrollIndicators(.hidden)
            .scrollEdgeEffectHidden()
            .onChange(of: highlightedIdx) { _, newIdx in
                guard isSelecting, newIdx < options.count else { return }
                proxy.scrollTo(newIdx, anchor: .center)
            }
            .onChange(of: options.first?.id) { _, _ in
                if !options.isEmpty {
                    proxy.scrollTo(0, anchor: .leading)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: theme.t9SyllableBarHeight)
        .background(Color.primary.opacity(0.001))
    }
}

#if DEBUG
/// 獨立可運行的鍵盤遊樂場：桌布 + 模擬輸入框 + 鍵盤。僅供 Xcode Previews 調試使用，不編入 Release 產物。
struct NaviKeyboardPlayground: View {
    @State private var output: BufferTextOutput
    @State private var model: KeyboardViewModel
    @State private var keyboardHeight: CGFloat

    public init(initialText: String = "") {
        let output = BufferTextOutput(text: initialText)
        let session = InputSession(engine: NaviLexiconData.makeEngine(options: EngineOptions()), output: output)
        session.usesAsyncLookup = true
        let model = KeyboardViewModel(session: session)
        _output = State(initialValue: output)
        _model = State(initialValue: model)
        _keyboardHeight = State(initialValue: model.preferredHeight(for: .standard))
    }

    public var body: some View {
        ZStack(alignment: .bottom) {
            LiquidWallpaper()
                .ignoresSafeArea()

            VStack(spacing: 0) {
                playgroundText
                    .font(.title3)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(20)
                    .glassEffect(.regular, in: .rect(cornerRadius: 28))
                    .padding()

                NaviKeyboardView(model: model)
                    .frame(height: keyboardHeight)
                    .onGeometryChange(for: CGFloat.self) { proxy in
                        proxy.size.width
                    } action: { width in
                        #if canImport(UIKit)
                        let isPad = UIDevice.current.userInterfaceIdiom == .pad
                        #else
                        let isPad = width >= 700
                        #endif
                        let nextClass = NaviKeyboardTheme.resolveLayoutClass(isPadIdiom: isPad, containerWidth: width)
                        if model.layoutClass != nextClass {
                            model.layoutClass = nextClass
                        }
                    }
                    .onAppear {
                        let currentTheme = NaviKeyboardTheme.theme(for: model.skin, layoutClass: model.layoutClass)
                        keyboardHeight = model.preferredHeight(for: currentTheme)
                        model.onPreferredHeightChange = { height in
                            keyboardHeight = height
                        }
                    }
                    .onDisappear { model.onPreferredHeightChange = nil }
            }
        }
    }
}

extension NaviKeyboardPlayground {
    /// 正文 + 帶下劃線的暫定文字（模擬系統輸入框的 marked text）。
    @ViewBuilder
    fileprivate var playgroundText: some View {
        if output.text.isEmpty, output.markedText.isEmpty {
            Text(NaviI18n.text("試試隨便打打字...", script: model.uiScript))
                .foregroundStyle(.secondary)
        } else {
            let marked = Text(output.markedText).underline().foregroundStyle(.tint)
            Text("\(Text(output.text))\(marked)")
        }
    }
}

/// 帶顏色層次的背景，讓玻璃折射效果可見。
struct LiquidWallpaper: View {
    init() {}

    public var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { context in
            let t = Float(context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 20) / 20 * 2 * .pi)
            MeshGradient(
                width: 3,
                height: 3,
                points: [
                    [0, 0], [0.5, 0], [1, 0],
                    [0, 0.5], [0.5 + 0.15 * sin(t), 0.5 + 0.12 * cos(t)], [1, 0.5],
                    [0, 1], [0.5, 1], [1, 1],
                ],
                colors: [
                    .indigo, .purple, .pink,
                    .blue, .cyan, .orange,
                    .teal, .mint, .yellow,
                ]
            )
        }
    }
}

#Preview("鍵盤遊樂場") {
    NaviKeyboardPlayground()
}

#Preview("組字中") {
    let output = BufferTextOutput()
    let session = InputSession(engine: NaviLexiconData.makeEngine(options: EngineOptions()), output: output)
    for c in "sanchi" { session.type(String(c)) }
    let model = KeyboardViewModel(session: session)
    return ZStack(alignment: .bottom) {
        LiquidWallpaper().ignoresSafeArea()
        NaviKeyboardView(model: model)
            .frame(height: model.preferredHeight(for: .standard))
    }
}
#endif
