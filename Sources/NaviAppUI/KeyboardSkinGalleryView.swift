import NaviCore
import NaviKeyboardUI
import NaviLexiconData
import SwiftUI

#if canImport(UIKit)
import UIKit
#endif

/// 設定頁「鍵盤皮膚」摘要列。
struct KeyboardSkinSummaryRow: View {
    let script: ScriptOutput
    @AppStorage(NaviSettingsKey.keyboardSkin, store: NaviSettingsStore.defaults)
    private var selectedSkinRaw: String = KeyboardSkinID.system.rawValue

    private func t(_ key: String) -> String {
        NaviI18n.text(key, script: script)
    }

    private var activeSkin: KeyboardSkinID {
        KeyboardSkinID(rawValue: selectedSkinRaw) ?? .system
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "paintpalette")
                .foregroundStyle(.tint)
            Text(t("鍵盤皮膚"))
                .lineLimit(1)
                .layoutPriority(1)
            Spacer(minLength: 6)
            Text(activeSkin.title(for: script))
                .lineLimit(1)
                .foregroundStyle(.secondary)
        }
    }
}

private enum PreviewAppearanceMode: Int, CaseIterable, Identifiable {
    case system = 0
    case light = 1
    case dark = 2

    var id: Int { rawValue }

    var titleKey: String {
        switch self {
        case .system: "跟牢系統"
        case .light: "淺色"
        case .dark: "深色"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

/// 鍵盤皮膚挑選與即時互動試打頁。
struct KeyboardSkinGalleryView: View {
    let script: ScriptOutput
    let outputScript: ScriptOutput

    @AppStorage(NaviSettingsKey.keyboardSkin, store: NaviSettingsStore.defaults)
    private var selectedSkinRaw: String = KeyboardSkinID.system.rawValue
    @Environment(\.colorScheme) private var systemColorScheme

    @State private var appearanceMode: PreviewAppearanceMode = .system
    @State private var previewSkin: KeyboardSkinID
    @State private var output: BufferTextOutput
    @State private var previewModel: KeyboardViewModel
    @State private var keyboardHeight: CGFloat
    @State private var containerWidth: CGFloat = 0

    init(script: ScriptOutput, outputScript: ScriptOutput? = nil) {
        let resolvedOutput = outputScript ?? script
        self.script = script
        self.outputScript = resolvedOutput
        var initialOptions = EngineOptions.load()
        initialOptions.script = resolvedOutput
        let out = BufferTextOutput(text: "")
        let session = InputSession(engine: NaviLexiconData.makeEngine(options: initialOptions), output: out)
        session.usesAsyncLookup = true
        let model = KeyboardViewModel(session: session)
        model.uiScript = script
        model.script = resolvedOutput
        model.returnKeyKind = .done
        _previewSkin = State(initialValue: model.skin)
        _output = State(initialValue: out)
        _previewModel = State(initialValue: model)
        let theme = NaviKeyboardTheme.theme(for: model.skin)
        _keyboardHeight = State(initialValue: theme.height())
    }

    private func t(_ key: String) -> String {
        NaviI18n.text(key, script: script)
    }

    private var activeSkin: KeyboardSkinID {
        KeyboardSkinID(rawValue: selectedSkinRaw) ?? .system
    }

    private var effectivePreviewScheme: ColorScheme {
        appearanceMode.colorScheme ?? systemColorScheme
    }

    private var pageBackground: Color {
        #if canImport(UIKit)
        Color(uiColor: .systemGroupedBackground)
        #else
        Color.primary.opacity(0.04)
        #endif
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    previewAppearancePicker

                    if containerWidth >= 680 {
                        LazyVGrid(
                            columns: [
                                GridItem(.flexible(), spacing: 12),
                                GridItem(.flexible(), spacing: 12),
                            ],
                            spacing: 10
                        ) {
                            ForEach(KeyboardSkinID.allCases) { skin in
                                SkinOptionCard(
                                    skin: skin,
                                    isApplied: activeSkin == skin,
                                    script: script,
                                    previewScheme: effectivePreviewScheme,
                                    onSelect: { selectSkin(skin) }
                                )
                            }
                        }
                    } else {
                        VStack(spacing: 10) {
                            ForEach(KeyboardSkinID.allCases) { skin in
                                SkinOptionCard(
                                    skin: skin,
                                    isApplied: activeSkin == skin,
                                    script: script,
                                    previewScheme: effectivePreviewScheme,
                                    onSelect: { selectSkin(skin) }
                                )
                            }
                        }
                    }

                    Text(t("調皮膚需要扗系統設定裏向開啟「允許完全取用」，鍵盤擴展再好讀到儂揀个外觀。"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 4)
                        .padding(.top, 2)
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 16)
                .frame(maxWidth: 860)
                .frame(maxWidth: .infinity)
            }

            Divider()

            interactivePreviewDock
                .environment(\.colorScheme, effectivePreviewScheme)
        }
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { width in
            containerWidth = width
            syncPreviewLayoutClass(for: width)
        }
        .background(pageBackground)
        .navigationTitle(t("鍵盤皮膚"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .onAppear {
            syncEngineAndKeyboardPreferences()
            #if canImport(UIKit)
            HapticKeyFeedback.shared.reloadSettings()
            HapticKeyFeedback.shared.prepare()
            #endif
            if containerWidth > 0 {
                syncPreviewLayoutClass(for: containerWidth)
            }
            updatePreviewHeight(for: previewModel.skin)
            previewModel.onPreferredHeightChange = { height in
                keyboardHeight = height
            }
            previewModel.onDismissKeyboard = { [previewModel] in
                previewModel.activePanel = nil
                previewModel.isCandidatePanelExpanded = false
            }
        }
        .onDisappear {
            previewModel.onPreferredHeightChange = nil
            previewModel.onDismissKeyboard = nil
        }
    }

    private func updatePreviewHeight(for skin: KeyboardSkinID) {
        let theme = NaviKeyboardTheme.theme(for: skin, layoutClass: previewModel.layoutClass)
        keyboardHeight = theme.height(
            showingDictionaryPopup: previewModel.activePanel == .dictionary
        )
    }

    private func syncPreviewLayoutClass(for width: CGFloat) {
        guard width > 0 else { return }
        #if canImport(UIKit)
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        #else
        let isPad = width >= 700
        #endif
        let nextClass = NaviKeyboardTheme.resolveLayoutClass(isPadIdiom: isPad, containerWidth: width)
        if previewModel.layoutClass != nextClass {
            previewModel.layoutClass = nextClass
            updatePreviewHeight(for: previewModel.skin)
        }
    }

    private var previewAppearancePicker: some View {
        HStack {
            Text(t("預覽色調"))
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
            Spacer(minLength: 12)
            Picker(t("預覽色調"), selection: $appearanceMode) {
                ForEach(PreviewAppearanceMode.allCases) { mode in
                    Text(t(mode.titleKey)).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 220)
        }
        .padding(.horizontal, 4)
    }

    private var interactivePreviewDock: some View {
        let platterGlass = effectivePreviewScheme == .dark
            ? Color(red: 0.11, green: 0.11, blue: 0.12)
            : Color(red: 0.910, green: 0.914, blue: 0.929)
        let barBackground = effectivePreviewScheme == .dark
            ? Color(white: 0.14)
            : Color(white: 0.96)
        let platterShape = UnevenRoundedRectangle(
            topLeadingRadius: 24,
            bottomLeadingRadius: 0,
            bottomTrailingRadius: 0,
            topTrailingRadius: 24,
            style: .continuous
        )

        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Group {
                    if output.text.isEmpty, output.markedText.isEmpty {
                        Text(t("試試隨便打打字..."))
                            .foregroundStyle(.secondary)
                    } else {
                        let marked = Text(output.markedText).underline().foregroundStyle(.tint)
                        Text("\(Text(output.text))\(marked)")
                            .foregroundStyle(.primary)
                    }
                }
                .font(.body)
                .lineLimit(1)
                .truncationMode(.head)
                .frame(maxWidth: .infinity, alignment: .leading)

                if !output.text.isEmpty || !output.markedText.isEmpty {
                    Button(t("清空")) {
                        previewModel.session.reset()
                        output.text = ""
                        output.unmarkText()
                    }
                    .font(.caption.weight(.medium))
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .controlSize(.mini)
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 38)

            VStack(spacing: 0) {
                Color.clear.frame(height: 8)
                NaviKeyboardView(model: previewModel)
                    .frame(height: keyboardHeight)
            }
            .background {
                platterGlass
                    .clipShape(platterShape)
                    .ignoresSafeArea(edges: .bottom)
            }
        }
        .background(barBackground)
    }

    private func selectSkin(_ skin: KeyboardSkinID) {
        #if canImport(UIKit)
        HapticKeyFeedback.shared.keyDown(.space)
        #endif
        previewSkin = skin
        previewModel.skin = skin
        updatePreviewHeight(for: skin)
        selectedSkinRaw = skin.rawValue
    }

    private func syncEngineAndKeyboardPreferences() {
        var opts = EngineOptions.load()
        opts.script = outputScript
        if let engine = previewModel.session.engine as? NaviLexiconEngine, engine.options != opts {
            engine.options = opts
        }
        previewModel.uiScript = script
        previewModel.script = outputScript
        previewSkin = activeSkin
        previewModel.skin = activeSkin
        let defaults = NaviSettingsStore.defaults
        let inline = defaults.object(forKey: NaviSettingsKey.inlinePreedit) as? Bool ?? true
        previewModel.session.usesInlinePreedit = inline
        previewModel.showsPreeditInBar = !inline
        previewModel.showsKeyCallouts = defaults.object(forKey: NaviSettingsKey.keyCallouts) as? Bool ?? false
        previewModel.letterLayout = defaults.string(forKey: NaviSettingsKey.letterLayout).flatMap(LetterLayout.init(rawValue:)) ?? .qwerty
    }
}

private struct SkinOptionCard: View {
    let skin: KeyboardSkinID
    let isApplied: Bool
    let script: ScriptOutput
    let previewScheme: ColorScheme
    let onSelect: () -> Void

    private var cardBackground: Color {
        #if canImport(UIKit)
        Color(uiColor: .secondarySystemGroupedBackground)
        #else
        Color.primary.opacity(0.06)
        #endif
    }

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 14) {
                SkinMiniatureSwatch(skin: skin)
                    .environment(\.colorScheme, previewScheme)

                VStack(alignment: .leading, spacing: 3) {
                    Text(skin.title(for: script))
                        .font(.headline)
                        .foregroundStyle(.primary)

                    Text(skin.subtitle(for: script))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                Spacer(minLength: 4)

                Image(systemName: isApplied ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(isApplied ? Color.accentColor : Color.secondary.opacity(0.35))
            }
            .padding(14)
            .background(cardBackground, in: .rect(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(isApplied ? Color.accentColor : Color.clear, lineWidth: 2)
            }
            .contentShape(.rect(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

private struct SkinMiniatureSwatch: View {
    let skin: KeyboardSkinID
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let theme = NaviKeyboardTheme.theme(for: skin)
        let fallbackBg = colorScheme == .dark
            ? Color(white: 0.16)
            : Color(red: 0.83, green: 0.85, blue: 0.88)
        let r = min(7.0, theme.keyCornerRadius * 0.55)

        VStack(spacing: 4) {
            HStack(spacing: 4) {
                miniCharCap(label: "滬", theme: theme, radius: r)
                miniCharCap(label: "A", theme: theme, radius: r)
            }
            HStack(spacing: 4) {
                RoundedRectangle(cornerRadius: r, style: .continuous)
                    .fill(theme.functionKeyFill)
                    .overlay {
                        if theme.keyBorderColor != .clear {
                            RoundedRectangle(cornerRadius: r, style: .continuous)
                                .strokeBorder(theme.keyBorderColor, lineWidth: 0.8)
                        }
                    }
                    .frame(width: 24, height: 15)

                RoundedRectangle(cornerRadius: r, style: .continuous)
                    .fill(theme.prominentReturnKeyFill)
                    .frame(width: 28, height: 15)
                    .overlay {
                        if theme.capStyle == .manuscriptSeal {
                            RoundedRectangle(cornerRadius: max(r - 1.5, 2.5), style: .continuous)
                                .strokeBorder(theme.prominentReturnTextColor.opacity(0.62), lineWidth: 0.7)
                                .padding(1.6)
                        }
                        Image(systemName: "checkmark")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(theme.prominentReturnTextColor)
                    }
            }
        }
        .padding(7)
        .background(theme.boardBackground ?? fallbackBg, in: .rect(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.8)
        }
    }

    private func miniCharCap(label: String, theme: NaviKeyboardTheme, radius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let hasLip = theme.capStyle == .manuscriptSeal
        return ZStack {
            if hasLip {
                shape.fill(theme.keyBottomLipColor)
            }
            shape
                .fill(theme.characterKeyFill)
                .overlay {
                    if theme.keyBorderColor != .clear {
                        shape.strokeBorder(theme.keyBorderColor, lineWidth: 0.8)
                    }
                }
                .padding(.bottom, hasLip ? 1.0 : 0)

            Text(label)
                .font(skin == .tanakh ? .system(size: 10, weight: .medium, design: .serif) : .system(size: 10, weight: .medium))
                .foregroundStyle(theme.characterTextColor ?? .primary)
                .offset(y: hasLip ? -0.5 : 0)
        }
        .frame(width: 26, height: 18)
    }
}
