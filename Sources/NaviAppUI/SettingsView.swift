import NaviCore
import NaviKeyboardUI
import NaviLexiconData
import SwiftUI
import UniformTypeIdentifiers

#if canImport(UIKit)
import UIKit
#endif

struct SettingsView: View {
    @Binding var script: ScriptOutput
    @Binding var outputScript: ScriptOutput
    var onRestartOnboarding: (() -> Void)? = nil

    init(
        uiScript: Binding<ScriptOutput>,
        outputScript: Binding<ScriptOutput>,
        onRestartOnboarding: (() -> Void)? = nil
    ) {
        self._script = uiScript
        self._outputScript = outputScript
        self.onRestartOnboarding = onRestartOnboarding
    }
    @AppStorage(NaviSettingsKey.scheme, store: NaviSettingsStore.defaults)
    private var scheme: RomanizationScheme = .wugniu
    @AppStorage(NaviSettingsKey.mandarinPinyin, store: NaviSettingsStore.defaults)
    private var mandarinPinyin = true
    @AppStorage(NaviSettingsKey.mandarinShowWuReading, store: NaviSettingsStore.defaults)
    private var mandarinShowWuReading = false
    @AppStorage(NaviSettingsKey.inlinePreedit, store: NaviSettingsStore.defaults)
    private var inlinePreedit = true
    @AppStorage(NaviSettingsKey.longPressReturnForNewline, store: NaviSettingsStore.defaults)
    private var longPressReturnForNewline = false
    @AppStorage(NaviSettingsKey.keyCallouts, store: NaviSettingsStore.defaults)
    private var keyCallouts = false
    @AppStorage(NaviSettingsKey.letterLayout, store: NaviSettingsStore.defaults)
    private var letterLayout: LetterLayout = .qwerty
    @AppStorage(NaviSettingsKey.toneKeyEnabled, store: NaviSettingsStore.defaults)
    private var toneKeyEnabled = false
    @AppStorage(NaviSettingsKey.strictToneInput, store: NaviSettingsStore.defaults)
    private var strictToneInput = false
    @AppStorage(NaviSettingsKey.enhancedTypoCorrection, store: NaviSettingsStore.defaults)
    private var enhancedTypoCorrection = true
    @AppStorage(NaviSettingsKey.haptics, store: NaviSettingsStore.defaults)
    private var haptics = true
    @AppStorage(NaviSettingsKey.hapticIntensity, store: NaviSettingsStore.defaults)
    private var hapticIntensity = 0.50
    @AppStorage(NaviSettingsKey.keySound, store: NaviSettingsStore.defaults)
    private var keySound = true
    @AppStorage(NaviSettingsKey.distinguishesTsiedoe, store: NaviSettingsStore.defaults)
    private var distinguishesTsiedoe = false
    @AppStorage(NaviSettingsKey.affricateShorthand, store: NaviSettingsStore.defaults)
    private var affricateShorthand = false
    @AppStorage(NaviSettingsKey.accentIeI, store: NaviSettingsStore.defaults)
    private var accentIeI = true
    @AppStorage(NaviSettingsKey.accentAehAh, store: NaviSettingsStore.defaults)
    private var accentAehAh = true
    @AppStorage(NaviSettingsKey.accentAonAn, store: NaviSettingsStore.defaults)
    private var accentAonAn = true
    @AppStorage(NaviSettingsKey.accentIuhIoh, store: NaviSettingsStore.defaults)
    private var accentIuhIoh = true
    @AppStorage(NaviSettingsKey.accentIaqIq, store: NaviSettingsStore.defaults)
    private var accentIaqIq: Bool?
    @AppStorage(NaviSettingsKey.accentAhEh, store: NaviSettingsStore.defaults)
    private var accentAhEh = true
    @AppStorage(NaviSettingsKey.accentZhiJi, store: NaviSettingsStore.defaults)
    private var accentZhiJi = true
    @AppStorage(NaviSettingsKey.accentUoeOe, store: NaviSettingsStore.defaults)
    private var accentUoeOe = true
    @AppStorage(NaviSettingsKey.accentAeE, store: NaviSettingsStore.defaults)
    private var accentAeE = true
    @AppStorage(NaviSettingsKey.accentYuY, store: NaviSettingsStore.defaults)
    private var accentYuY = true
    @AppStorage(NaviSettingsKey.appIcon, store: NaviSettingsStore.defaults)
    private var appIcon: NaviAppIcon = .genesis
    @State private var showPhoneticReference = false
    @State private var showInlineNavigationTitle = false
    @Environment(\.colorScheme) private var colorScheme

    private func t(_ key: String) -> String {
        NaviI18n.text(key, script: script)
    }

    private var currentAccentPreset: AccentPreset {
        AccentOptionPresentation.effectiveOptions(
            AccentOptions(
                mergesIeI: accentIeI,
                mergesAehAh: accentAehAh,
                mergesAonAn: accentAonAn,
                mergesIuhIoh: accentIuhIoh,
                mergesIaqIq: accentIaqIq ?? AccentOptions.load().mergesIaqIq,
                mergesAhEh: accentAhEh,
                mergesZhiJi: accentZhiJi,
                mergesUoeOe: accentUoeOe,
                mergesAeE: accentAeE,
                mergesYuY: accentYuY
            ),
            scheme: scheme
        ).preset
    }

    private var referenceAccentColor: Color {
        colorScheme == .dark
            ? Color(red: 0.839, green: 0.306, blue: 0.243)
            : Color(red: 0.604, green: 0.173, blue: 0.125)
    }

    private var cardBackground: Color {
        #if canImport(UIKit)
        Color(uiColor: .secondarySystemGroupedBackground)
        #else
        Color.primary.opacity(0.06)
        #endif
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 0) {
                        NaviBrandHeroView(script: script)
                            .frame(maxWidth: .infinity)

                        Button {
                            #if canImport(UIKit)
                            HapticKeyFeedback.shared.keyDown(.space)
                            #endif
                            onRestartOnboarding?()
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "gearshape.arrow.trianglehead.2.clockwise.rotate.90")
                                    .font(.system(size: 18, weight: .medium))
                                    .foregroundStyle(.tint)
                                Text(t("引導頁重新來過"))
                                    .font(.body.weight(.medium))
                                    .foregroundStyle(.tint)
                                Spacer()
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 14)
                            .background(cardBackground, in: .capsule)
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 14)

                        Button {
                            showPhoneticReference = true
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "list.dash")
                                    .font(.system(size: 18, weight: .medium))
                                    .foregroundStyle(.tint)
                                Text(t("看拼音"))
                                    .font(.body.weight(.medium))
                                    .foregroundStyle(.tint)
                                Spacer()
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 14)
                            .background(cardBackground, in: .capsule)
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 8)

                        Text(t("設定"))
                            .font(.system(size: 34, weight: .bold))
                            .padding(.top, 20)
                            .padding(.horizontal, 4)
                            .opacity(showInlineNavigationTitle ? 0 : 1)
                            .onGeometryChange(for: Bool.self) { proxy in
                                proxy.frame(in: .global).minY < 96
                            } action: { isCollapsed in
                                withAnimation(.easeInOut(duration: 0.18)) {
                                    showInlineNavigationTitle = isCollapsed
                                }
                            }
                    }
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: 4, trailing: 0))
                }

                Section {
                    Picker(t("拼音方案"), selection: $scheme) {
                        ForEach(RomanizationScheme.allCases) { Text($0.title(for: script)).tag($0) }
                    }
                    NavigationLink(t("打法")) {
                        TypingMethodSettingsView(script: script)
                    }
                    Toggle(t("分尖團"), isOn: $distinguishesTsiedoe)
                    NavigationLink {
                        AccentSettingsView(script: script)
                    } label: {
                        LabeledContent(t("口音"), value: currentAccentPreset.title(for: script))
                    }
                    Picker(t("鍵盤佈局"), selection: $letterLayout) {
                        ForEach(LetterLayout.allCases) { Text($0.title(for: script)).tag($0) }
                    }
                    Toggle(t("在輸入框裏向顯示拼音"), isOn: $inlinePreedit)
                    Toggle(t("撳牢 Enter 強制換行"), isOn: $longPressReturnForNewline)
                    Toggle(t("聲調撳鈕"), isOn: $toneKeyEnabled)
                    if toneKeyEnabled {
                        Toggle(t("強制打聲調"), isOn: $strictToneInput)
                    }
                    Toggle(
                        t("增強糾錯"),
                        isOn: letterLayout == .t9 ? .constant(false) : $enhancedTypoCorrection
                    )
                    .disabled(letterLayout == .t9)
                    NavigationLink {
                        VoiceInputSettingsView(script: script)
                    } label: {
                        VoiceInputSummaryRow(script: script)
                    }
                } header: {
                    Text(t("輸入"))
                } footer: {
                    let lines = [
                        toneKeyEnabled ? t("儂好撳「´」來指定陰平調个字。") : nil,
                        toneKeyEnabled ? t("開啓聲調撳鈕之後，弗好再用 mh- / nh- / lh- 打次濁轉清个字，假使要指定，儂需要撳聲調撳鈕。") : nil,
                        (enhancedTypoCorrection && letterLayout != .t9) ? t("增強糾錯開啓个辰光會得動態調整鍵盤響應。") : nil,
                    ].compactMap { $0 }
                    if !lines.isEmpty {
                        Text(lines.joined(separator: "\n"))
                    }
                }

                Section(t("樣式")) {
                    NavigationLink {
                        KeyboardSkinGalleryView(script: script, outputScript: outputScript)
                    } label: {
                        KeyboardSkinSummaryRow(script: script)
                    }
                }

                Section {
                    Toggle(t("混打漢語拼音"), isOn: $mandarinPinyin)
                    Toggle(t("普通話候選顯示上海話讀音"), isOn: $mandarinShowWuReading)
                } header: {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        Text(t("普通話"))
                        Text("beta")
                            .font(.caption2.weight(.semibold))
                            .textCase(nil)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(.quaternary, in: .capsule)
                    }
                } footer: {
                    mandarinSectionFooter
                }

                Section {
                    NavigationLink(t("正字法")) {
                        FunctionWordPreferencesView(script: script)
                    }
                    NavigationLink {
                        DomainLexiconsView(script: script)
                    } label: {
                        DomainSummaryRow(script: script)
                    }
                    NavigationLink {
                        TypingMemorySettingsView(script: script)
                    } label: {
                        TypingMemorySummaryRow(script: script)
                    }
                    NavigationLink {
                        ClipboardManagementView(script: script)
                    } label: {
                        ClipboardSummaryRow(script: script)
                    }
                } header: {
                    Text(t("用字搭記憶"))
                } footer: {
                    Text(t("打字記憶會記牢儂揀過个詞搭自組詞。"))
                }

                Section(t("回饋")) {
                    Toggle(t("按鍵放大氣泡"), isOn: $keyCallouts)
                    VStack(spacing: 12) {
                        Toggle(t("觸覺回饋"), isOn: $haptics)
                        if haptics {
                            Slider(value: $hapticIntensity, in: 0.0...1.0, step: 0.25) {
                                EmptyView()
                            } minimumValueLabel: {
                                Image(systemName: "iphone.gen3")
                                    .foregroundStyle(.secondary)
                            } maximumValueLabel: {
                                Image(systemName: "iphone.radiowaves.left.and.right")
                                    .foregroundStyle(.secondary)
                            }
                            .onChange(of: hapticIntensity) { _, newValue in
                                #if canImport(UIKit)
                                HapticKeyFeedback.shared.triggerHaptic(intensity: newValue)
                                #endif
                            }
                        }
                    }
                    Toggle(t("按鍵聲"), isOn: $keySound)
                }

                Section("App") {
                    HStack(spacing: 12) {
                        Label(t("介面字形"), systemImage: "character")
                        Spacer(minLength: 8)
                        Picker(
                            t("介面字形"),
                            selection: Binding(
                                get: { script },
                                set: { newValue in
                                    script = newValue
                                    NaviI18n.setAppScript(newValue)
                                }
                            )
                        ) {
                            ForEach(ScriptOutput.allCases) { Text($0.title).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .fixedSize()
                    }
                    NavigationLink {
                        AppIconSettingsView(script: script)
                    } label: {
                        LabeledContent {
                            Text(appIcon.title(for: script))
                        } label: {
                            Label(t("圖標"), systemImage: "app.grid")
                        }
                    }
                    NavigationLink {
                        TryoutView(script: script)
                    } label: {
                        Label(t("試打"), systemImage: "keyboard.badge.eye")
                    }
                    NavigationLink {
                        AboutInfoView(script: script)
                    } label: {
                        Label(t("搭界信息"), systemImage: "info.circle")
                    }
                }
            }
            .navigationDestination(isPresented: $showPhoneticReference) {
                PhoneticReferenceScreen(script: script, accentColor: referenceAccentColor)
            }
            .navigationTitle(t("設定"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(t("設定"))
                        .font(.headline)
                        .opacity(showInlineNavigationTitle ? 1 : 0)
                        .animation(.easeInOut(duration: 0.18), value: showInlineNavigationTitle)
                }
            }
            .onAppear {
                #if canImport(UIKit)
                if UIApplication.shared.supportsAlternateIcons {
                    let current = NaviAppIcon(alternateIconName: UIApplication.shared.alternateIconName)
                    if appIcon != current {
                        appIcon = current
                    }
                }
                #endif
            }
        }
    }

    private var mandarinSectionFooter: Text {
        let modeIcon = Image(systemName: "square.on.square.intersection.dashed")
        let dictIcon = Self.inlineDictionarySymbolImage
        return Text("\(t("儂好撳")) \(modeIcon) \(t("進入普通話輸入模式，撳")) \(dictIcon) \(t("來看完整个上海閑話發音。"))")
    }

    private static var inlineDictionarySymbolImage: Image {
        #if canImport(UIKit)
        if let raw = UIImage(named: "custom.book.pages.badge.magnifyingglass", in: .module, compatibleWith: nil) {
            let targetSize = CGSize(width: 12.2, height: 14.9)
            let format = UIGraphicsImageRendererFormat.default()
            format.opaque = false
            let scaled = UIGraphicsImageRenderer(size: targetSize, format: format).image { _ in
                raw.draw(in: CGRect(origin: .zero, size: targetSize))
            }
            .withRenderingMode(.alwaysTemplate)
            .withBaselineOffset(fromBottom: 2.4)
            return Image(uiImage: scaled)
        }
        #endif
        return Image(systemName: "character.book.closed")
    }
}

/// 「圖標」二級選單：切換主 App 桌面圖標（「創世記」／「青海波」）。
struct AppIconSettingsView: View {
    var script: ScriptOutput = .traditional
    @AppStorage(NaviSettingsKey.appIcon, store: NaviSettingsStore.defaults)
    private var selectedIcon: NaviAppIcon = .genesis

    private func t(_ key: String) -> String {
        NaviI18n.text(key, script: script)
    }

    var body: some View {
        Form {
            Section {
                ForEach(NaviAppIcon.allCases) { icon in
                    Button {
                        selectIcon(icon)
                    } label: {
                        HStack(spacing: 14) {
                            NaviAppIconPreview(icon: icon, size: 56, cornerRadius: 13.5)

                            Text(icon.title(for: script))
                                .font(.body.weight(.medium))
                                .foregroundStyle(.primary)

                            Spacer(minLength: 8)

                            if selectedIcon == icon {
                                Image(systemName: "checkmark")
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(.tint)
                            }
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .listRowInsets(EdgeInsets(top: 8, leading: 12, bottom: 8, trailing: 16))
                }
            }
        }
        .navigationTitle(t("圖標"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .onAppear {
            #if canImport(UIKit)
            if UIApplication.shared.supportsAlternateIcons {
                let current = NaviAppIcon(alternateIconName: UIApplication.shared.alternateIconName)
                if selectedIcon != current {
                    selectedIcon = current
                }
            }
            #endif
        }
    }

    private func selectIcon(_ icon: NaviAppIcon) {
        #if canImport(UIKit)
        HapticKeyFeedback.shared.uiTap()
        guard UIApplication.shared.supportsAlternateIcons else {
            selectedIcon = icon
            return
        }
        let targetName = icon.alternateIconName
        guard UIApplication.shared.alternateIconName != targetName else {
            selectedIcon = icon
            return
        }
        selectedIcon = icon
        Task { @MainActor in
            do {
                try await UIApplication.shared.setAlternateIconName(targetName)
            } catch {
                selectedIcon = NaviAppIcon(alternateIconName: UIApplication.shared.alternateIconName)
            }
        }
        #else
        selectedIcon = icon
        #endif
    }
}

private struct NaviAppIconPreview: View {
    let icon: NaviAppIcon
    let size: CGFloat
    let cornerRadius: CGFloat

    var body: some View {
        iconArtwork
            .frame(width: size, height: size)
            .clipShape(.rect(cornerRadius: cornerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.6)
            }
            .shadow(color: .black.opacity(0.10), radius: 3, y: 1)
    }

    @ViewBuilder
    private var iconArtwork: some View {
        #if canImport(UIKit)
        if let image = UIImage(named: icon.previewImageName) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
        } else {
            fallbackArtwork
        }
        #else
        fallbackArtwork
        #endif
    }

    private var fallbackArtwork: some View {
        ZStack {
            switch icon {
            case .genesis:
                Color(red: 0.94, green: 0.84, blue: 0.66)
                Text("吳")
                    .font(.system(size: size * 0.54, weight: .bold, design: .serif))
                    .foregroundStyle(.black)
            case .seigaiha:
                Color(red: 0.09, green: 0.18, blue: 0.35)
                Text("吳")
                    .font(.system(size: size * 0.54, weight: .bold, design: .serif))
                    .foregroundStyle(Color(red: 0.96, green: 0.95, blue: 0.91))
            }
        }
    }
}

/// 「搭界信息」二級選單：顯示版本號、聯絡電郵與詞庫網址。
struct AboutInfoView: View {
    var script: ScriptOutput = .traditional

    private func t(_ key: String) -> String {
        NaviI18n.text(key, script: script)
    }

    private var appVersion: String {
        (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String) ?? "0.2.0"
    }

    var body: some View {
        Form {
            Section {} footer: {
                Text(t("箇隻 app 獻畀阿拉姆媽，\n讓我張嘴巴講上海閑話个人。\n\n感謝：\n吳語學堂\n吳語協會\n錢乃榮先生\n吳飛得 Federico Demarco\n交關別他貢獻詞表、權重咾啥个人\n\n還有在許箇𡍲个儂\n交所有歡喜上海閑話个人\n\nTikkun Olam \u{2721}\u{FE0E}"))
                    .font(.subheadline)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 8)
            }

            Section {
                LabeledContent(t("版本"), value: appVersion)
                LabeledContent(t("版權"), value: "© 2026 / AM 5787 Noadiah ב״ה")
                LabeledContent(t("聯絡電郵")) {
                    if let url = URL(string: "mailto:navi.ime@noadiah.com") {
                        Link("navi.ime@noadiah.com", destination: url)
                    } else {
                        Text("navi.ime@noadiah.com")
                    }
                }
                LabeledContent(t("詞庫網址")) {
                    if let url = URL(string: "https://kasan.noadiah.com") {
                        Link("https://kasan.noadiah.com", destination: url)
                    } else {
                        Text("https://kasan.noadiah.com")
                    }
                }
                LabeledContent(t("官方網站")) {
                    Link("https://navi.noadiah.com", destination: KeyboardSkinPreferences.officialWebsiteURL)
                }
                LabeledContent(t("隱私權政策")) {
                    Link("navi.noadiah.com/privacy", destination: KeyboardSkinPreferences.privacyPolicyURL)
                }
                LabeledContent(t("使用條款")) {
                    Link("navi.noadiah.com/terms", destination: KeyboardSkinPreferences.termsOfUseURL)
                }
            }

            Section {
                UpstreamCreditLinkRow(
                    title: t("上海吳語拼音輸入方案"),
                    repoLabel: "NGLI/rime-wugniu_zaonhe",
                    urlString: "https://github.com/NGLI/rime-wugniu_zaonhe"
                )
                UpstreamCreditLinkRow(
                    title: t("吳語協會式上海話輸入法"),
                    repoLabel: "wugniu/rime-yahwe_zaonhe",
                    urlString: "https://github.com/wugniu/rime-yahwe_zaonhe"
                )
                UpstreamCreditLinkRow(
                    title: t("Rime 吳語·上海話輸入方案"),
                    repoLabel: "rime/rime-wugniu",
                    urlString: "https://github.com/rime/rime-wugniu"
                )
                UpstreamCreditLinkRow(
                    title: t("上海話口語加權詞頻表"),
                    repoLabel: "Verbavia · doi:10.6084/m9.figshare.34001649",
                    urlString: "https://figshare.com/articles/dataset/Shanghainese_Word_Frequency_v1_0_a_spoken-weighted_frequency_list_with_rank_uncertainty/34001649?file=69360885"
                )
                UpstreamCreditLinkRow(
                    title: t("吳拼詞庫搭蘇滬詞表"),
                    repoLabel: "SiqYin/wugniu_suwu (wuphin)",
                    urlString: "https://github.com/SiqYin/wugniu_suwu"
                )
                UpstreamCreditLinkRow(
                    title: t("Rime 明月拼音搭八股文語料"),
                    repoLabel: "rime/rime-luna-pinyin · rime-essay",
                    urlString: "https://github.com/rime/rime-luna-pinyin"
                )
                UpstreamCreditLinkRow(
                    title: t("OpenCC 開放中文轉換"),
                    repoLabel: "BYVoid/OpenCC",
                    urlString: "https://github.com/BYVoid/OpenCC"
                )
                UpstreamCreditLinkRow(
                    title: t("THUOCL 清華開放中文詞庫"),
                    repoLabel: "thuocl.thunlp.org",
                    urlString: "http://thuocl.thunlp.org/"
                )
            } header: {
                Text(t("開源搭詞庫致謝"))
            }
        }
        .navigationTitle(t("搭界信息"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}

private struct UpstreamCreditLinkRow: View {
    let title: String
    let repoLabel: String
    let urlString: String

    var body: some View {
        if let url = URL(string: urlString) {
            Link(destination: url) {
                HStack(spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(.body)
                            .foregroundStyle(.primary)
                        Text(repoLabel)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: "arrow.up.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
            }
        }
    }
}

/// 虛詞寫法偏好。按意義類別分組；並根據 App 的繁體／簡體設定透過 `NaviI18n` 映射顯示對應字形，不再繁簡堆在一起。
struct FunctionWordPreferencesView: View {
    var script: ScriptOutput = .traditional
    var outputScript: ScriptOutput = .traditional

    private let groups: [FunctionWordGroup] = {
        FunctionWordGroup.migrateRenamedTags(in: NaviSettingsStore.defaults)
        return NaviLexiconData.databaseURL.map(FunctionWordGroup.load(databaseURL:)) ?? FunctionWordGroup.samples
    }()

    private func t(_ key: String) -> String {
        NaviI18n.text(key, script: script)
    }

    /// 保持詞庫中的類別順序
    private var categories: [(name: String, groups: [FunctionWordGroup])] {
        var order: [String] = []
        var byCategory: [String: [FunctionWordGroup]] = [:]
        for g in groups {
            if byCategory[g.category] == nil { order.append(g.category) }
            byCategory[g.category, default: []].append(g)
        }
        return order.map { ($0, byCategory[$0]!) }
    }

    /// 各組當前寫法（未存過的按詞庫預設）；每次重算，跟隨下方各行的改動。
    @State private var revision = 0

    private var currentSelections: [String: String] {
        _ = revision
        let defaults = NaviSettingsStore.defaults
        var out: [String: String] = [:]
        for g in groups {
            if let v = defaults.string(forKey: g.settingsKey) { out[g.id] = v }
        }
        return out
    }

    private var presetBinding: Binding<OrthographyPreset> {
        Binding(
            get: { OrthographyPreset.matching(currentSelections, groups: groups) },
            set: { preset in
                guard preset != .custom else { return }
                let defaults = NaviSettingsStore.defaults
                for (tag, value) in preset.selections(for: groups) {
                    defaults.set(value, forKey: FunctionWordGroup.keyPrefix + tag)
                }
                revision &+= 1
            }
        )
    }

    var body: some View {
        Form {
            Section {
                Picker(t("正字法預設"), selection: presetBinding) {
                    ForEach([OrthographyPreset.common, .dictionary, .missionary]) { preset in
                        Text(preset.title(for: script)).tag(preset)
                    }
                    if presetBinding.wrappedValue == .custom {
                        Text(OrthographyPreset.custom.title(for: script)).tag(OrthographyPreset.custom)
                    }
                }
            }
            ForEach(categories, id: \.name) { category in
                Section(t(category.name)) {
                    ForEach(category.groups) { group in
                        FunctionWordRow(group: group, script: script, variantScript: outputScript)
                    }
                }
            }
        }
        .navigationTitle(t("正字法"))
        // 下方逐項改動寫入 App Group 後，刷新預設選單的顯示
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)) { _ in
            revision &+= 1
        }
    }
}

private struct FunctionWordRow: View {
    let group: FunctionWordGroup
    let script: ScriptOutput
    let variantScript: ScriptOutput
    @AppStorage private var selection: String
    @AppStorage(NaviSettingsKey.scheme, store: NaviSettingsStore.defaults)
    private var scheme: RomanizationScheme = .wugniu
    @AppStorage(NaviSettingsKey.distinguishesTsiedoe, store: NaviSettingsStore.defaults)
    private var distinguishesTsiedoe = false
    @AppStorage(NaviSettingsKey.accentIeI, store: NaviSettingsStore.defaults)
    private var accentIeI = true
    @AppStorage(NaviSettingsKey.accentAehAh, store: NaviSettingsStore.defaults)
    private var accentAehAh = true
    @AppStorage(NaviSettingsKey.accentAeE, store: NaviSettingsStore.defaults)
    private var accentAeE = true
    @AppStorage(NaviSettingsKey.accentYuY, store: NaviSettingsStore.defaults)
    private var accentYuY = true
    @AppStorage(NaviSettingsKey.checkedToneCoda, store: NaviSettingsStore.defaults)
    private var checkedToneCoda: CheckedToneCoda = .followScheme

    init(group: FunctionWordGroup, script: ScriptOutput, variantScript: ScriptOutput? = nil) {
        self.group = group
        self.script = script
        self.variantScript = variantScript ?? script
        _selection = AppStorage(wrappedValue: group.variants.first ?? "", group.settingsKey, store: NaviSettingsStore.defaults)
    }

    private var localizedVariants: [(canonical: String, display: String)] {
        OrthographyVariantOrdering.grouped(NaviI18n.displayVariants(for: group, script: variantScript))
    }

    private var formattedReadingLabel: String {
        let base = NaviI18n.text(group.reading, script: script)
        guard let openIdx = base.firstIndex(of: "{"),
              let closeIdx = base.firstIndex(of: "}"),
              openIdx < closeIdx else {
            return base
        }
        let rawReading = String(base[base.index(after: openIdx)..<closeIdx])
        let accent = AccentOptions(mergesIeI: accentIeI, mergesAehAh: accentAehAh, mergesAeE: accentAeE, mergesYuY: accentYuY)
        let converted = rawReading
            .split(separator: "/")
            .map {
                Wugniu.displayReading(
                    String($0),
                    distinguishesTsiedoe: distinguishesTsiedoe,
                    accent: accent,
                    scheme: scheme,
                    checkedToneCoda: checkedToneCoda
                )
            }
            .joined(separator: "/")
        let suffix = String(base[base.index(after: closeIdx)...])
        return "{\(converted)}\(suffix)"
    }

    var body: some View {
        let items = localizedVariants
        Group {
            if items.count > 1 {
                Picker(selection: $selection) {
                    ForEach(items, id: \.canonical) { item in
                        Text(item.display).tag(item.canonical)
                    }
                } label: {
                    Text(formattedReadingLabel).font(.body)
                }
            } else {
                LabeledContent {
                    Text(items.first?.display ?? "")
                } label: {
                    Text(formattedReadingLabel).font(.body)
                }
            }
        }
        .onAppear {
            if group.id == "{va}", selection == "哇", let fallback = group.variants.first {
                selection = fallback
            }
        }
    }
}

/// 打法二級選單：入聲韻尾自選（跟牢方案与非當前方案的另外兩個韻尾）、擦音簡打（學堂／協會）與錢拼容錯（ou-au、sh-z、fh-v）。
struct TypingMethodSettingsView: View {
    var script: ScriptOutput = .traditional
    @AppStorage(NaviSettingsKey.scheme, store: NaviSettingsStore.defaults)
    private var scheme: RomanizationScheme = .wugniu
    @AppStorage(NaviSettingsKey.checkedToneCoda, store: NaviSettingsStore.defaults)
    private var checkedToneCoda: CheckedToneCoda = .followScheme
    @AppStorage(NaviSettingsKey.affricateShorthand, store: NaviSettingsStore.defaults)
    private var affricateShorthand = false
    @AppStorage(NaviSettingsKey.nasalMedialShorthand, store: NaviSettingsStore.defaults)
    private var nasalMedialShorthand = true
    @AppStorage(NaviSettingsKey.palatalNasalShorthand, store: NaviSettingsStore.defaults)
    private var palatalNasalShorthand = false
    @AppStorage(NaviSettingsKey.qianOuAu, store: NaviSettingsStore.defaults)
    private var qianOuAu = false
    @AppStorage(NaviSettingsKey.qianShZ, store: NaviSettingsStore.defaults)
    private var qianShZ = false
    @AppStorage(NaviSettingsKey.qianVFh, store: NaviSettingsStore.defaults)
    private var qianVFh = true

    private func t(_ key: String) -> String {
        NaviI18n.text(key, script: script)
    }

    private var codaBinding: Binding<CheckedToneCoda> {
        Binding(
            get: { checkedToneCoda.normalizedSelection(for: scheme) },
            set: { checkedToneCoda = $0.normalizedSelection(for: scheme) }
        )
    }

    private var nasalMedialBinding: Binding<Bool> {
        Binding(
            get: {
                NasalShorthandPolicy.effectiveState(
                    scheme: scheme,
                    storedNasalMedial: nasalMedialShorthand,
                    storedPalatalNasal: palatalNasalShorthand
                ).nasalMedial
            },
            set: { newValue in
                guard NasalShorthandPolicy.canEditNasalMedial(
                    scheme: scheme,
                    storedNasalMedial: nasalMedialShorthand,
                    storedPalatalNasal: palatalNasalShorthand
                ) else { return }
                nasalMedialShorthand = newValue
                if newValue {
                    palatalNasalShorthand = false
                }
            }
        )
    }

    private var palatalNasalBinding: Binding<Bool> {
        Binding(
            get: {
                NasalShorthandPolicy.effectiveState(
                    scheme: scheme,
                    storedNasalMedial: nasalMedialShorthand,
                    storedPalatalNasal: palatalNasalShorthand
                ).palatalNasal
            },
            set: { newValue in
                guard NasalShorthandPolicy.canEditPalatalNasal(
                    scheme: scheme,
                    storedNasalMedial: nasalMedialShorthand,
                    storedPalatalNasal: palatalNasalShorthand
                ) else { return }
                palatalNasalShorthand = newValue
                if newValue {
                    nasalMedialShorthand = false
                }
            }
        )
    }

    private var canEditNasalMedial: Bool {
        NasalShorthandPolicy.canEditNasalMedial(
            scheme: scheme,
            storedNasalMedial: nasalMedialShorthand,
            storedPalatalNasal: palatalNasalShorthand
        )
    }

    private var canEditPalatalNasal: Bool {
        NasalShorthandPolicy.canEditPalatalNasal(
            scheme: scheme,
            storedNasalMedial: nasalMedialShorthand,
            storedPalatalNasal: palatalNasalShorthand
        )
    }

    private var nasalMedialShorthandFooterKey: String {
        switch scheme {
        case .wugniu:
            "鼻介音簡打：gn- 後頭好省脫介音 -i-，全拼照樣好打（譬如 娘 gnan、元 gnoe、女 gnu）。"
        case .yahwe:
            "鼻介音簡打：ny- 後頭好省脫介音 -i-，全拼照樣好打（譬如 娘 nyan、元 nyoe、女 nyu）。"
        case .qianNairong:
            "鼻介音簡打：nyuoe 好省脫介音 -u-，全拼照樣好打（譬如 元 nyoe、軟 nyoe）。"
        }
    }

    private var palatalNasalShorthandFooterKey: String {
        scheme == .yahwe
            ? "鼻音省略：nyi- 好簡打做 ni-（譬如 人 nin、娘 nian、女 niu），開啟後 ny 照普通字母分詞。"
            : "鼻音省略：gni- 好簡打做 ni-（譬如 人 nin、娘 nian、女 niu），開啟後 gn 照普通字母分詞。"
    }

    var body: some View {
        Form {
            Section {
                Picker(t("入聲韻尾"), selection: codaBinding) {
                    ForEach(CheckedToneCoda.availableOptions(for: scheme)) { option in
                        Text(option.title(for: script)).tag(option)
                    }
                }
            } footer: {
                Text(t("自家揀入聲韻尾後，打字搭拼音顯示儕會得改成功儂歡喜个。"))
            }

            if scheme != .qianNairong {
                Section {
                    Toggle(t("擦音簡打"), isOn: $affricateShorthand)
                } footer: {
                    if affricateShorthand {
                        Text(t("擦音簡打：ts / tsh / zh 用 tz / ts / z 打（譬如 早 tzau、草 tsau、尋 zin）。"))
                    }
                }
            } else {
                Section {
                    Toggle(t("ou 搭 au 容錯"), isOn: $qianOuAu)
                    Toggle(t("sh 搭 z 容錯"), isOn: $qianShZ)
                    Toggle(t("fh 搭 v 容錯"), isOn: $qianVFh)
                } header: {
                    Text(t("錢拼容錯"))
                }
            }

            Section {
                Toggle(t("鼻介音簡打"), isOn: nasalMedialBinding)
                    .disabled(!canEditNasalMedial)
            } footer: {
                if nasalMedialBinding.wrappedValue {
                    Text(t(nasalMedialShorthandFooterKey))
                }
            }

            if scheme != .qianNairong {
                Section {
                    Toggle(t("鼻音省略"), isOn: palatalNasalBinding)
                        .disabled(!canEditPalatalNasal)
                } footer: {
                    if palatalNasalBinding.wrappedValue {
                        Text(t(palatalNasalShorthandFooterKey))
                    }
                }
            }
        }
        .navigationTitle(t("打法"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}

/// 口音二級選單。預設為「新派口音」配置，可一鍵切換新派／中派或逐項微調（已移除老派口音）。
struct AccentSettingsView: View {
    var script: ScriptOutput = .traditional
    @AppStorage(NaviSettingsKey.scheme, store: NaviSettingsStore.defaults)
    private var scheme: RomanizationScheme = .wugniu
    @AppStorage(NaviSettingsKey.accentIeI, store: NaviSettingsStore.defaults)
    private var mergesIeI = true
    @AppStorage(NaviSettingsKey.accentAehAh, store: NaviSettingsStore.defaults)
    private var mergesAehAh = true
    @AppStorage(NaviSettingsKey.accentAeE, store: NaviSettingsStore.defaults)
    private var mergesAeE = true
    @AppStorage(NaviSettingsKey.accentYuY, store: NaviSettingsStore.defaults)
    private var mergesYuY = true
    @AppStorage(NaviSettingsKey.accentAonAn, store: NaviSettingsStore.defaults)
    private var mergesAonAn = true
    @AppStorage(NaviSettingsKey.accentIuhIoh, store: NaviSettingsStore.defaults)
    private var mergesIuhIoh = true
    @AppStorage(NaviSettingsKey.accentIaqIq, store: NaviSettingsStore.defaults)
    private var mergesIaqIq: Bool?
    @AppStorage(NaviSettingsKey.accentAhEh, store: NaviSettingsStore.defaults)
    private var mergesAhEh = true
    @AppStorage(NaviSettingsKey.accentZhiJi, store: NaviSettingsStore.defaults)
    private var mergesZhiJi = true
    @AppStorage(NaviSettingsKey.accentUoeOe, store: NaviSettingsStore.defaults)
    private var mergesUoeOe = true
    @AppStorage(NaviSettingsKey.accentUeqOq, store: NaviSettingsStore.defaults)
    private var mergesUeqOq = false
    @AppStorage(NaviSettingsKey.accentZaonLaon, store: NaviSettingsStore.defaults)
    private var mergesZaonLaon = false
    @AppStorage(NaviSettingsKey.accentZiaYa, store: NaviSettingsStore.defaults)
    private var mergesZiaYa = false
    @AppStorage(NaviSettingsKey.accentSuzhouOeE, store: NaviSettingsStore.defaults)
    private var suzhouOeE: Bool?
    @AppStorage(NaviSettingsKey.accentLabialVW, store: NaviSettingsStore.defaults)
    private var labialVW = false

    private func t(_ key: String) -> String {
        NaviI18n.text(key, script: script)
    }

    private var effectiveSuzhouOeE: Bool {
        suzhouOeE ?? AccentOptions.load().suzhouOeE
    }

    private var options: AccentOptions {
        AccentOptionPresentation.effectiveOptions(
            AccentOptions(
                mergesIeI: mergesIeI,
                mergesAehAh: mergesAehAh,
                mergesAonAn: mergesAonAn,
                mergesIuhIoh: mergesIuhIoh,
                mergesIaqIq: mergesIaqIq ?? AccentOptions.load().mergesIaqIq,
                mergesAhEh: mergesAhEh,
                mergesZhiJi: mergesZhiJi,
                mergesUoeOe: mergesUoeOe,
                mergesAeE: mergesAeE,
                mergesYuY: mergesYuY,
                mergesUeqOq: mergesUeqOq,
                mergesZaonLaon: mergesZaonLaon,
                mergesZiaYa: mergesZiaYa,
                suzhouOeE: effectiveSuzhouOeE,
                labialVW: labialVW
            ),
            scheme: scheme
        )
    }

    private var presetBinding: Binding<AccentPreset> {
        Binding(
            get: { options.preset },
            set: { newPreset in
                var updated = options
                updated.apply(newPreset)
                mergesIeI = updated.mergesIeI
                mergesAehAh = updated.mergesAehAh
                mergesAonAn = updated.mergesAonAn
                mergesIuhIoh = updated.mergesIuhIoh
                mergesIaqIq = updated.mergesIaqIq
                mergesAhEh = updated.mergesAhEh
                mergesZhiJi = updated.mergesZhiJi
                mergesUoeOe = updated.mergesUoeOe
                mergesAeE = updated.mergesAeE
                mergesYuY = updated.mergesYuY
            }
        )
    }

    var body: some View {
        Form {
            Section {
                Picker(t("口音預設"), selection: presetBinding) {
                    ForEach([AccentPreset.newStyle, .middleStyle]) { preset in
                        Text(preset.title(for: script)).tag(preset)
                    }
                    if options.preset == .custom {
                        Text(AccentPreset.custom.title(for: script)).tag(AccentPreset.custom)
                    }
                }
            }

            Section {
                AccentToggleRow(
                    title: t("約一弗分"),
                    subtitle: t("-iaq 搭 -iq 合併。"),
                    isOn: Binding(
                        get: { mergesIaqIq ?? AccentOptions.load().mergesIaqIq },
                        set: { mergesIaqIq = $0 }
                    )
                )
                AccentToggleRow(
                    title: t("打黨弗分"),
                    subtitle: t("-an 搭 -aon 合併，譬如「打」「黨」。"),
                    isOn: $mergesAonAn
                )
                AccentToggleRow(
                    title: t("月肉弗分"),
                    subtitle: t("-iuq 搭 -ioq 合併。"),
                    isOn: $mergesIuhIoh
                )
                AccentToggleRow(
                    title: t("格割弗分"),
                    subtitle: t("-aq 搭 -eq 合併。"),
                    isOn: $mergesAhEh
                )
                AccentToggleRow(
                    title: t("齊其弗分"),
                    subtitle: t("zi- 搭 ji- 合併。"),
                    isOn: $mergesZhiJi
                )
                AccentToggleRow(
                    title: t("乾官弗分"),
                    subtitle: t("-oe 搭 -uoe 合併。"),
                    isOn: $mergesUoeOe
                )
            } header: {
                Text(t("新派合流"))
            }

            Section {
                AccentToggleRow(
                    title: t("衣煙弗分"),
                    subtitle: t("-i 搭 -ie 合併，譬如「衣」「煙」、「梯」「天」。"),
                    isOn: $mergesIeI
                )
                AccentToggleRow(
                    title: t("八百弗分"),
                    subtitle: t("-aeq 搭 -aq 合併，譬如「八」「百」。"),
                    isOn: $mergesAehAh
                )
                AccentToggleRow(
                    title: t("來蘭弗分"),
                    subtitle: t("-e 搭 -ae 合併，譬如「來」「蘭」。"),
                    isOn: $mergesAeE
                )
                AccentToggleRow(
                    title: t("司書弗分"),
                    subtitle: t("-y 搭 -yu 合併，譬如「司」「書」。"),
                    isOn: Binding(
                        get: {
                            AccentOptionPresentation.effectiveYuY(
                                scheme: scheme,
                                stored: mergesYuY
                            )
                        },
                        set: { value in
                            if AccentOptionPresentation.canEditYuY(scheme: scheme) {
                                mergesYuY = value
                            }
                        }
                    )
                )
                .disabled(!AccentOptionPresentation.canEditYuY(scheme: scheme))
            } header: {
                Text(t("中派合流"))
            }

            Section {
                AccentToggleRow(
                    title: t("國骨弗分"),
                    subtitle: t("-oq 搭 -ueq 合併，譬如「國」「骨」。"),
                    isOn: $mergesUeqOq
                )
                AccentToggleRow(
                    title: t("流音容錯"),
                    subtitle: t("「地上」「衣裳」裏向 zaon 弱化做 laon。"),
                    isOn: $mergesZaonLaon
                )
                AccentToggleRow(
                    title: t("弱化容錯"),
                    subtitle: t("「謝謝」「好像」裏向 zia 弱化做 ya。"),
                    isOn: $mergesZiaYa
                )
                AccentToggleRow(
                    title: t("脣音容錯"),
                    subtitle: t("容許 v- 搭 w- 有條件弗分，譬如「舞 wu」「吳 vu」「維 we」。"),
                    isOn: $labialVW
                )
                AccentToggleRow(
                    title: t("蘇州口音"),
                    subtitle: t("擦音後 -oe 搭 -e 有條件合併，譬如「歲 se」「最 tse」「脆 tshe」。"),
                    isOn: Binding(
                        get: { effectiveSuzhouOeE },
                        set: { suzhouOeE = $0 }
                    )
                )
            } header: {
                Text(t("連讀搭方言擴展"))
            }
        }
        .navigationTitle(t("口音"))
    }
}

private struct AccentToggleRow: View {
    let title: String
    let subtitle: String
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct DomainSummaryRow: View {
    let script: ScriptOutput
    @AppStorage(LexiconDomain.medicine.settingsKey, store: NaviSettingsStore.defaults)
    private var medicine = false
    @AppStorage(LexiconDomain.religion.settingsKey, store: NaviSettingsStore.defaults)
    private var religion = false
    @AppStorage(LexiconDomain.names.settingsKey, store: NaviSettingsStore.defaults)
    private var names = false
    @AppStorage(LexiconDomain.computing.settingsKey, store: NaviSettingsStore.defaults)
    private var computing = false
    @AppStorage(LexiconDomain.scienceTech.settingsKey, store: NaviSettingsStore.defaults)
    private var scienceTech = false
    @AppStorage(LexiconDomain.business.settingsKey, store: NaviSettingsStore.defaults)
    private var business = false
    @AppStorage(LexiconDomain.law.settingsKey, store: NaviSettingsStore.defaults)
    private var law = false
    @AppStorage(LexiconDomain.linguistics.settingsKey, store: NaviSettingsStore.defaults)
    private var linguistics = false
    @AppStorage(LexiconDomain.slang.settingsKey, store: NaviSettingsStore.defaults)
    private var slang = false

    private func t(_ key: String) -> String {
        NaviI18n.text(key, script: script)
    }

    private var summary: String {
        let enabled = LexiconDomain.loadEnabled()
        let active = LexiconDomain.allCases.filter { enabled.contains($0) }.map { $0.title(for: script) }
        _ = (medicine, religion, names, computing, scienceTech, business, law, linguistics, slang)
        return active.isEmpty ? t("嘸沒開啟") : active.joined(separator: "、")
    }

    var body: some View {
        LabeledContent(t("專業領域詞庫"), value: summary)
    }
}

/// 下載型專業領域拓展詞庫包設定頁（藥品、宗教、人名、電腦、科技、商業、法律）。
struct DomainLexiconsView: View {
    var script: ScriptOutput = .traditional
    @AppStorage(NaviSettingsKey.domainRemoteBaseURL, store: NaviSettingsStore.defaults)
    private var remoteBaseURL = DomainPackManager.defaultRemoteBaseURL

    @State private var manager = DomainPackManager.shared

    private func t(_ key: String) -> String {
        NaviI18n.text(key, script: script)
    }

    var body: some View {
        Form {
            Section {
                ForEach(LexiconDomain.allCases) { domain in
                    DomainPackRow(domain: domain, script: script, manager: manager)
                }
            } header: {
                Text(t("下載型拓展詞庫"))
            } footer: {
                Text(t("按需下載並開啟特定領域个拓展詞彙包（含藥品名稱、宗教、人名、電腦、科技、商業、法律、語言學、網絡熱詞），開啟後會解鎖對應个專業詞條並拉高候選排序。"))
            }

            Section {
                TextField(t("詞庫託管位址（CDN / GitHub）"), text: $remoteBaseURL)
                    .font(.footnote.monospaced())
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .autocorrectionDisabled()
            } header: {
                Text(t("遠端詞庫伺服器"))
            }
        }
        .navigationTitle(t("專業領域詞庫"))
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(t("全部下載")) {
                    Task {
                        for d in LexiconDomain.allCases where manager.states[d] == .notDownloaded {
                            await manager.download(d, databaseURL: NaviLexiconData.databaseURL)
                        }
                    }
                }
            }
        }
        .onAppear {
            manager.refreshStates()
            Task {
                await manager.migrateInstalledPacksIfNeeded(databaseURL: NaviLexiconData.databaseURL)
            }
        }
    }
}

private struct DomainPackRow: View {
    let domain: LexiconDomain
    let script: ScriptOutput
    let manager: DomainPackManager
    @AppStorage private var isOn: Bool

    init(domain: LexiconDomain, script: ScriptOutput, manager: DomainPackManager) {
        self.domain = domain
        self.script = script
        self.manager = manager
        _isOn = AppStorage(wrappedValue: false, domain.settingsKey, store: NaviSettingsStore.defaults)
    }

    private func t(_ key: String) -> String {
        NaviI18n.text(key, script: script)
    }

    private func formatMeta(count: Int, bytes: Int) -> String {
        let kb = max(1, bytes / 1024)
        let wordUnit = script == .simplified ? "词" : "詞"
        return "\(count) \(wordUnit) · \(kb) KB"
    }

    var body: some View {
        let state = manager.states[domain] ?? .notDownloaded
        HStack(spacing: 12) {
            Image(systemName: domain.systemImage)
                .font(.title3)
                .foregroundStyle(.tint)
                .frame(width: 28)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(domain.title(for: script))
                        .font(.body)
                    switch state {
                    case .notDownloaded:
                        Text(formatMeta(count: domain.estimatedEntryCount, bytes: domain.estimatedBytes))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    case .downloading:
                        Text(t("下載裏向…"))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    case .downloaded(let count, let bytes):
                        Text(formatMeta(count: count, bytes: bytes))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                Text(domain.subtitle(for: script))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            switch state {
            case .notDownloaded:
                Button {
                    Task {
                        await manager.download(domain, databaseURL: NaviLexiconData.databaseURL)
                    }
                } label: {
                    Label(t("下載"), systemImage: "arrow.down.circle.fill")
                        .labelStyle(.titleAndIcon)
                        .font(.subheadline.weight(.medium))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

            case .downloading:
                ProgressView()
                    .controlSize(.small)

            case .downloaded:
                Toggle("", isOn: $isOn)
                    .labelsHidden()
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
            if case .downloaded = state {
                Button(role: .destructive) {
                    manager.remove(domain)
                } label: {
                    Label(t("揩脫詞庫包"), systemImage: "trash")
                }
            }
        }
    }
}

// MARK: - 打字記憶二級選單（iCloud 雲端備份、JSON 檔案導入導出、詞條管理與清空）

private struct TypingMemorySummaryRow: View {
    let script: ScriptOutput
    @AppStorage(NaviSettingsKey.userMemoryCounter, store: NaviSettingsStore.defaults)
    private var memoryCounter = 0

    private func t(_ key: String) -> String {
        NaviI18n.text(key, script: script)
    }

    private var summary: String {
        _ = memoryCounter
        let stats = UserMemoryStore().stats()
        guard stats.wordCount > 0 || stats.bigramCount > 0 else {
            return t("暫時嘸沒記錄")
        }
        let wordUnit = script == .simplified ? "词" : "詞"
        return "\(stats.wordCount) \(wordUnit)"
    }

    var body: some View {
        LabeledContent(t("打字記憶"), value: summary)
    }
}

struct TypingMemoryBackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }

    var data: Data

    init(data: Data = Data()) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        guard let fileData = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        self.data = fileData
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct TypingMemorySettingsView: View {
    var script: ScriptOutput = .traditional
    @AppStorage(NaviSettingsKey.userMemoryCounter, store: NaviSettingsStore.defaults)
    private var memoryCounter = 0

    @State private var showingClearMemoryAlert = false
    @State private var showingImportModeDialog = false
    @State private var showingFileExporter = false
    @State private var showingFileImporter = false
    @State private var exportDocument = TypingMemoryBackupDocument()
    @State private var pendingImportData: Data?
    @State private var statusBanner: (message: String, isError: Bool)?

    private let store = UserMemoryStore()

    private func t(_ key: String) -> String {
        NaviI18n.text(key, script: script)
    }

    private var stats: UserMemoryStore.Stats {
        _ = memoryCounter
        return store.stats()
    }

    private var learnedEntries: [UserMemoryStore.LearnedEntrySummary] {
        _ = memoryCounter
        return store.allLearnedEntries(limit: 1500)
    }

    var body: some View {
        let currentStats = stats
        let wordUnit = script == .simplified ? "词" : "詞"
        let pairUnit = script == .simplified ? "组" : "組"

        Form {
            if let banner = statusBanner {
                Section {
                    HStack(spacing: 10) {
                        Image(systemName: banner.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                            .foregroundStyle(banner.isError ? .red : .green)
                        Text(banner.message)
                            .font(.subheadline)
                            .foregroundStyle(banner.isError ? .red : .primary)
                    }
                }
            }

            Section {
                LabeledContent(t("記牢个詞彙"), value: "\(currentStats.wordCount) \(wordUnit)")
                LabeledContent(t("上下文搭配"), value: "\(currentStats.bigramCount) \(pairUnit)")
            } header: {
                Text(t("記憶概覽"))
            }

            Section {
                Button {
                    prepareFileExport()
                } label: {
                    Label(t("導出打字記憶到檔案…"), systemImage: "square.and.arrow.up")
                }

                Button {
                    showingFileImporter = true
                } label: {
                    Label(t("從檔案導入打字記憶…"), systemImage: "square.and.arrow.down")
                }
                .confirmationDialog(t("揀導入方式"), isPresented: $showingImportModeDialog, titleVisibility: .visible) {
                    Button(t("合併到現有記憶（推薦）")) {
                        if let data = pendingImportData {
                            performDataImport(data, merge: true)
                            pendingImportData = nil
                        }
                    }
                    Button(t("覆蓋現有記憶"), role: .destructive) {
                        if let data = pendingImportData {
                            performDataImport(data, merge: false)
                            pendingImportData = nil
                        }
                    }
                    Button(t("取消"), role: .cancel) {
                        pendingImportData = nil
                    }
                } message: {
                    Text(t("合併會保留本地搭備份裏向个全部詞條，並取最高詞頻；覆蓋會用備份完全替換本地記憶。"))
                }
            } header: {
                Text(t("檔案導入搭導出"))
            } footer: {
                Text(t("導出个 JSON 備份檔好存到 iCloud Drive 或分享畀別个設備，隨時再導入回來。"))
            }

            let entries = learnedEntries
            Section {
                NavigationLink {
                    LearnedWordsListView(script: script, store: store)
                } label: {
                    LabeledContent(t("記牢个詞條"), value: "\(entries.count) \(wordUnit)")
                }
            } footer: {
                Text(t("打字个辰光，儂好撳牢記憶來个候選字來刪脫伊。"))
            }

            Section {
                Button(t("揩脫打字記憶"), role: .destructive) {
                    showingClearMemoryAlert = true
                }
                .disabled(currentStats.wordCount == 0 && currentStats.bigramCount == 0)
                .alert(t("確認要揩脫打字記憶伐？"), isPresented: $showingClearMemoryAlert) {
                    Button(t("取消"), role: .cancel) {}
                    Button(t("揩脫"), role: .destructive) {
                        store.clear()
                        statusBanner = nil
                    }
                } message: {
                    Text(t("揩脫後，記牢个常用詞頻搭自組詞儕會清空，弗好恢復。"))
                }
            }
        }
        .navigationTitle(t("打字記憶"))
        .fileExporter(
            isPresented: $showingFileExporter,
            document: exportDocument,
            contentType: .json,
            defaultFilename: UserMemoryStore.defaultBackupFilename
        ) { result in
            switch result {
            case .success:
                statusBanner = (t("已導出打字記憶備份"), false)
            case .failure(let error):
                statusBanner = (error.localizedDescription, true)
            }
        }
        .fileImporter(
            isPresented: $showingFileImporter,
            allowedContentTypes: [.json],
            allowsMultipleSelection: false
        ) { result in
            handleFileImportResult(result)
        }
        .task {
            let targetStore = store
            await Task.detached(priority: .userInitiated) {
                _ = NaviLexiconData.migrateMemoryIfNeeded(targetStore)
            }.value
        }
    }

    private func prepareFileExport() {
        do {
            let data = try store.exportJSONData()
            exportDocument = TypingMemoryBackupDocument(data: data)
            showingFileExporter = true
        } catch {
            statusBanner = (t(error.localizedDescription), true)
        }
    }

    private func handleFileImportResult(_ result: Result<[URL], any Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            let accessed = url.startAccessingSecurityScopedResource()
            defer {
                if accessed { url.stopAccessingSecurityScopedResource() }
            }
            do {
                let data = try Data(contentsOf: url)
                let currentStats = stats
                if currentStats.wordCount > 0 || currentStats.bigramCount > 0 {
                    pendingImportData = data
                    showingImportModeDialog = true
                } else {
                    performDataImport(data, merge: true)
                }
            } catch {
                statusBanner = (error.localizedDescription, true)
            }
        case .failure(let error):
            statusBanner = (error.localizedDescription, true)
        }
    }

    private func performDataImport(_ data: Data, merge: Bool) {
        do {
            _ = try store.importJSONData(data, merge: merge)
            let updated = NaviLexiconData.migrateMemoryIfNeeded(store)
            let wordUnit = script == .simplified ? "词" : "詞"
            let pairUnit = script == .simplified ? "组" : "組"
            statusBanner = ("\(t("已導入打字記憶備份"))（\(updated.wordCount) \(wordUnit) · \(updated.bigramCount) \(pairUnit)）", false)
        } catch {
            statusBanner = (t(error.localizedDescription), true)
        }
    }
}

/// 記牢个詞條二級選單：僅列出用戶自己合成（不在基礎詞庫中）的詞條，支援左滑單獨刪除。
struct LearnedWordsListView: View {
    var script: ScriptOutput = .traditional
    let store: UserMemoryStore
    @AppStorage(NaviSettingsKey.userMemoryCounter, store: NaviSettingsStore.defaults)
    private var memoryCounter = 0

    private func t(_ key: String) -> String {
        NaviI18n.text(key, script: script)
    }

    private var entries: [UserMemoryStore.LearnedEntrySummary] {
        _ = memoryCounter
        return store.allLearnedEntries(limit: 1500)
    }

    private func isMandarinEntry(_ entry: UserMemoryStore.LearnedEntrySummary) -> Bool {
        entry.inputKey.hasPrefix("md:") || entry.inputKey.hasPrefix("mdt9:")
    }

    private func formattedReading(for entry: UserMemoryStore.LearnedEntrySummary, options: EngineOptions) -> String {
        if isMandarinEntry(entry) {
            if !entry.reading.isEmpty {
                return entry.reading
            }
            if entry.inputKey.hasPrefix("mdt9:") {
                return String(entry.inputKey.dropFirst("mdt9:".count))
            }
            return String(entry.inputKey.dropFirst("md:".count))
        }
        guard !entry.reading.isEmpty else { return entry.inputKey }
        return Wugniu.displayReading(
            entry.reading,
            distinguishesTsiedoe: options.distinguishesTsiedoe,
            accent: options.accent,
            scheme: options.scheme,
            checkedToneCoda: options.checkedToneCoda,
            text: entry.text
        )
    }

    var body: some View {
        let items = entries
        let activeOptions = EngineOptions.load()
        let countUnit = "趟"

        Form {
            if items.isEmpty {
                Section {
                    Text(t("暫時嘸沒記錄"))
                        .foregroundStyle(.secondary)
                }
            } else {
                Section {
                    ForEach(items) { entry in
                        HStack(spacing: 6) {
                            Text(entry.text)
                                .font(.body)
                            if isMandarinEntry(entry) {
                                Text("普")
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 1)
                                    .background(.quaternary, in: .capsule)
                            }
                            Text(formattedReading(for: entry, options: activeOptions))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("\(entry.count) \(countUnit)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) {
                                store.removeLearnedEntry(inputKey: entry.inputKey, text: entry.text)
                            } label: {
                                Label(t("揩脫"), systemImage: "trash")
                            }
                        }
                    }
                } footer: {
                    Text(t("左滑詞條好單獨揩脫記錯个詞。"))
                }
            }
        }
        .navigationTitle(t("記牢个詞條"))
    }
}

// MARK: - 管理剪貼簿二級選單（「鉚牢」永久保存欄與一般複製記錄管理）

private struct ClipboardSummaryRow: View {
    let script: ScriptOutput
    @AppStorage(NaviSettingsKey.clipboardCounter, store: NaviSettingsStore.defaults)
    private var clipboardCounter = 0

    private let store = ClipboardHistoryStore.shared

    private func t(_ key: String) -> String {
        NaviI18n.text(key, script: script)
    }

    private var summary: String {
        _ = clipboardCounter
        let pinnedCount = store.pinnedItems.count
        let totalCount = Set(store.pinnedItems.map(\.text)).union(store.items.map(\.text)).count
        guard totalCount > 0 else {
            return t("暫時嘸沒記錄")
        }
        let itemUnit = script == .simplified ? "条" : "條"
        return "\(t("鉚牢"))\(pinnedCount)\(itemUnit)，\(t("亨不冷打"))\(totalCount)\(itemUnit)"
    }

    var body: some View {
        HStack(spacing: 8) {
            Text(t("管理剪貼簿"))
                .lineLimit(1)
            Spacer(minLength: 6)
            Text(summary)
                .lineLimit(1)
                .foregroundStyle(.secondary)
        }
        .onChange(of: clipboardCounter, initial: true) { _, _ in
            store.reload()
        }
    }
}

private enum PinnedEditorTarget: Identifiable {
    case add
    case edit(ClipboardItem)

    var id: String {
        switch self {
        case .add: "add"
        case .edit(let item): "edit-\(item.id)"
        }
    }
}

struct ClipboardManagementView: View {
    var script: ScriptOutput = .traditional
    @AppStorage(NaviSettingsKey.clipboardCounter, store: NaviSettingsStore.defaults)
    private var clipboardCounter = 0

    @State private var editorTarget: PinnedEditorTarget?
    @State private var showingClearHistoryAlert = false
    @State private var statusBanner: (message: String, isError: Bool)?

    private let store = ClipboardHistoryStore.shared

    private func t(_ key: String) -> String {
        NaviI18n.text(key, script: script)
    }

    private var itemUnit: String {
        script == .simplified ? "条" : "條"
    }

    private func copyTextToSystemPasteboard(_ text: String) {
        #if canImport(UIKit) && !os(watchOS)
        HapticKeyFeedback.shared.keyDown(.space)
        UIPasteboard.general.string = text
        #endif
        statusBanner = (t("已複製到剪貼簿"), false)
    }

    var body: some View {
        let _ = clipboardCounter
        Form {
            if let banner = statusBanner {
                Section {
                    HStack(spacing: 10) {
                        Image(systemName: banner.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                            .foregroundStyle(banner.isError ? .orange : .green)
                        Text(banner.message)
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                        Spacer(minLength: 4)
                        Button {
                            statusBanner = nil
                        } label: {
                            Image(systemName: "xmark")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Section {
                Button {
                    #if canImport(UIKit)
                    HapticKeyFeedback.shared.keyDown(.space)
                    #endif
                    statusBanner = nil
                    editorTarget = .add
                } label: {
                    Label(t("加鉚牢內容"), systemImage: "plus.circle.fill")
                }

                if store.pinnedItems.isEmpty {
                    Text(t("暫時嘸沒鉚牢內容"))
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(store.pinnedItems) { item in
                        HStack(spacing: 10) {
                            Button {
                                copyTextToSystemPasteboard(item.text)
                            } label: {
                                HStack(alignment: .top, spacing: 8) {
                                    Image(systemName: "pin.fill")
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.tint)
                                        .padding(.top, 4)
                                    Text(item.text)
                                        .font(.body)
                                        .foregroundStyle(.primary)
                                        .lineLimit(3)
                                        .multilineTextAlignment(.leading)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)

                            Button {
                                #if canImport(UIKit)
                                HapticKeyFeedback.shared.keyDown(.space)
                                #endif
                                store.unpin(id: item.id)
                            } label: {
                                Image(systemName: "pin.slash")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 30, height: 30)
                                    .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(t("取消鉚牢"))
                        }
                        .contextMenu {
                            Button {
                                copyTextToSystemPasteboard(item.text)
                            } label: {
                                Label(t("複製"), systemImage: "doc.on.doc")
                            }
                            Button {
                                editorTarget = .edit(item)
                            } label: {
                                Label(t("編輯"), systemImage: "pencil")
                            }
                            Button {
                                store.unpin(id: item.id)
                            } label: {
                                Label(t("取消鉚牢"), systemImage: "pin.slash")
                            }
                            Divider()
                            Button(role: .destructive) {
                                store.removePinned(id: item.id)
                            } label: {
                                Label(t("揩脫"), systemImage: "trash")
                            }
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) {
                                store.removePinned(id: item.id)
                            } label: {
                                Label(t("揩脫"), systemImage: "trash")
                            }
                            Button {
                                store.unpin(id: item.id)
                            } label: {
                                Label(t("取消鉚牢"), systemImage: "pin.slash")
                            }
                            .tint(.orange)
                            Button {
                                editorTarget = .edit(item)
                            } label: {
                                Label(t("編輯"), systemImage: "pencil")
                            }
                            .tint(.blue)
                        }
                    }
                    .onMove { from, to in
                        store.movePinned(fromOffsets: from, toOffset: to)
                    }
                }
            } header: {
                HStack(spacing: 6) {
                    Text(t("鉚牢"))
                    Spacer()
                    Text("\(store.pinnedItems.count) \(itemUnit)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                .textCase(nil)
            } footer: {
                Text(t("鉚牢个內容永遠保存，揩脫複製記錄也弗會刪脫。"))
            }

            Section {
                if store.items.isEmpty {
                    Text(t("暫時嘸沒複製記錄"))
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(store.items) { item in
                        let pinned = store.isPinned(text: item.text)
                        HStack(spacing: 10) {
                            Button {
                                copyTextToSystemPasteboard(item.text)
                            } label: {
                                Text(item.text)
                                    .font(.body)
                                    .foregroundStyle(.primary)
                                    .lineLimit(3)
                                    .multilineTextAlignment(.leading)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(.rect)
                            }
                            .buttonStyle(.plain)

                            Button {
                                #if canImport(UIKit)
                                HapticKeyFeedback.shared.keyDown(.space)
                                #endif
                                _ = store.togglePin(for: item)
                                statusBanner = nil
                            } label: {
                                Image(systemName: pinned ? "pin.fill" : "pin")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(pinned ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                                    .frame(width: 30, height: 30)
                                    .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(t(pinned ? "取消鉚牢" : "鉚牢"))
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button(role: .destructive) {
                                store.remove(id: item.id)
                            } label: {
                                Label(t("揩脫"), systemImage: "trash")
                            }
                            Button {
                                _ = store.togglePin(for: item)
                            } label: {
                                Label(t(pinned ? "取消鉚牢" : "鉚牢"), systemImage: pinned ? "pin.slash" : "pin.fill")
                            }
                            .tint(.accentColor)
                        }
                    }
                }
            } header: {
                HStack {
                    Text(t("複製記錄"))
                    Spacer()
                    if !store.items.isEmpty {
                        Text("\(store.items.count) \(itemUnit)")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .textCase(nil)
            } footer: {
                if !store.items.isEmpty {
                    Text(t("撳一記複製，左滑好鉚牢或揩脫。"))
                }
            }

            Section {
                Button(t("揩脫複製記錄"), role: .destructive) {
                    showingClearHistoryAlert = true
                }
                .disabled(store.items.isEmpty)
                .alert(t("確認要揩脫複製記錄伐？"), isPresented: $showingClearHistoryAlert) {
                    Button(t("取消"), role: .cancel) {}
                    Button(t("揩脫"), role: .destructive) {
                        store.clear()
                        statusBanner = nil
                    }
                } message: {
                    Text(t("複製記錄會全部清空；鉚牢个內容會保留，弗會揩脫。"))
                }
            }
        }
        .navigationTitle(t("管理剪貼簿"))
        #if os(iOS)
        .toolbar {
            if store.pinnedItems.count > 1 {
                EditButton()
            }
        }
        #endif
        .sheet(item: $editorTarget) { target in
            PinnedItemEditorSheet(script: script, target: target) { savedText in
                switch target {
                case .add:
                    _ = store.pin(savedText)
                case .edit(let existing):
                    store.updatePinned(id: existing.id, newText: savedText)
                }
            }
        }
        .onAppear {
            store.syncNow()
        }
    }
}

private struct PinnedItemEditorSheet: View {
    let script: ScriptOutput
    let target: PinnedEditorTarget
    let onSave: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var draftText: String
    @FocusState private var isFocused: Bool

    init(script: ScriptOutput, target: PinnedEditorTarget, onSave: @escaping (String) -> Void) {
        self.script = script
        self.target = target
        self.onSave = onSave
        switch target {
        case .add:
            _draftText = State(initialValue: "")
        case .edit(let item):
            _draftText = State(initialValue: item.text)
        }
    }

    private func t(_ key: String) -> String {
        NaviI18n.text(key, script: script)
    }

    private var canSave: Bool {
        !draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var sheetTitle: String {
        switch target {
        case .add: t("加鉚牢內容")
        case .edit: t("編輯鉚牢內容")
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ZStack(alignment: .topLeading) {
                        if draftText.isEmpty {
                            Text(t("輸入要永遠鉚牢个常用文字（譬如地址、電郵、簽名）…"))
                                .foregroundStyle(.tertiary)
                                .padding(.top, 8)
                                .padding(.leading, 4)
                                .allowsHitTesting(false)
                        }
                        TextEditor(text: $draftText)
                            .focused($isFocused)
                            .frame(minHeight: 130)
                    }
                }
            }
            .navigationTitle(sheetTitle)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(t("取消")) {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(t("儲存")) {
                        let cleaned = draftText.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !cleaned.isEmpty else { return }
                        onSave(draftText)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .disabled(!canSave)
                }
            }
            .onAppear {
                isFocused = true
            }
        }
        .presentationDetents([.medium, .large])
    }
}
