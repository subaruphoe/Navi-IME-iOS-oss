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
    private var effectiveTheme: NaviKeyboardTheme {
        (theme.skinID == model.skin && theme.layoutClass == model.layoutClass)
            ? theme
            : .theme(for: model.skin, layoutClass: model.layoutClass)
    }

    public var body: some View {
        let activeTheme = effectiveTheme
        VStack(spacing: 2) {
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
                    KeyboardKeysView(model: model)
                        .opacity(model.isCandidatePanelExpanded ? 0 : 1)
                        .allowsHitTesting(!model.isCandidatePanelExpanded)
                        .transaction { $0.animation = nil }
                }
            }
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
            .zIndex(1)
        }
        .animation(.spring(response: 0.28, dampingFraction: 0.85), value: model.activePanel)
        .padding(.top, 7)
        .padding(.bottom, activeTheme.bottomPadding)
        .scrollEdgeEffectHidden()
        .environment(\.locale, Locale(identifier: model.uiScript.localeIdentifier))
        .frame(maxHeight: .infinity, alignment: .bottom)
        .background {
            if let boardBackground = activeTheme.boardBackground {
                FeatheredSkinBackground(
                    color: boardBackground,
                    topFeatherHeight: 24,
                    bottomFeatherHeight: 36
                )
            }
        }
        .environment(\.naviKeyboardTheme, activeTheme)
        .onChange(of: showsDictionaryPopup, initial: true) { _, showsDict in
            model.onPreferredHeightChange?(activeTheme.height(
                showingDictionaryPopup: showsDict,
                isReverseLookup: model.isMandarinReverseLookup
            ))
        }
        .onChange(of: model.isMandarinReverseLookup) { _, isReverse in
            model.onPreferredHeightChange?(activeTheme.height(
                showingDictionaryPopup: showsDictionaryPopup,
                isReverseLookup: isReverse
            ))
        }
        .onChange(of: model.skin) { _, newSkin in
            let nextTheme = NaviKeyboardTheme.theme(for: newSkin, layoutClass: model.layoutClass)
            model.onPreferredHeightChange?(nextTheme.height(
                showingDictionaryPopup: showsDictionaryPopup,
                isReverseLookup: model.isMandarinReverseLookup
            ))
        }
        .onChange(of: model.layoutClass) { _, newClass in
            let nextTheme = NaviKeyboardTheme.theme(for: model.skin, layoutClass: newClass)
            model.onPreferredHeightChange?(nextTheme.height(
                showingDictionaryPopup: showsDictionaryPopup,
                isReverseLookup: model.isMandarinReverseLookup
            ))
        }
    }
}

private struct FeatheredSkinBackground: View {
    let color: Color
    var topFeatherHeight: CGFloat = 24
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

#if DEBUG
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
        _keyboardHeight = State(initialValue: NaviKeyboardTheme.standard.height())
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
                        keyboardHeight = currentTheme.height(
                            showingDictionaryPopup: model.activePanel == .dictionary,
                            isReverseLookup: model.isMandarinReverseLookup
                        )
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
#endif
