import NaviCore
import NaviKeyboardUI
import SwiftUI

#if canImport(AVFoundation)
import AVFoundation
#endif

#if canImport(UIKit)
import Symbols
import UIKit

/// 原生 UIKit `UIImageView` SF Symbols 7 Draw-On 封裝：
/// 1. 建立瞬間以 `addSymbolEffect(.drawOff, animated: false)` 置於 0% 未繪製態（絕不與 SwiftUI `withAnimation` 產生透明度漸顯衝突）；
/// 2. 頁面頂部大圖示透過 `UINavigationController.transitionCoordinator` 精確等待推頁／返回過場 100% 結束落地後，才開始執行 `addSymbolEffect(.drawOn)` 筆畫繪製。
private struct OnboardingDrawOnSymbol: UIViewRepresentable {
    let symbolName: String
    var isCustomBundleSymbol: Bool = false
    let pointSize: CGFloat
    var weight: UIImage.SymbolWeight = .semibold
    let tintColor: Color
    var byLayer: Bool = false
    var waitsForNavigationTransition: Bool = true

    final class HostView: UIView {
        let imageView = UIImageView()
        var byLayer: Bool = false
        var waitsForNavigationTransition: Bool = true
        private var hasPlayed = false
        private var pendingGeneration = 0

        override init(frame: CGRect) {
            super.init(frame: frame)
            backgroundColor = .clear
            isUserInteractionEnabled = false
            imageView.contentMode = .center
            imageView.translatesAutoresizingMaskIntoConstraints = false
            addSubview(imageView)
            NSLayoutConstraint.activate([
                imageView.centerXAnchor.constraint(equalTo: centerXAnchor),
                imageView.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError()
        }

        func primeHiddenState() {
            hasPlayed = false
            pendingGeneration &+= 1
            imageView.removeAllSymbolEffects(options: .nonRepeating, animated: false)
            if byLayer {
                imageView.addSymbolEffect(.drawOff.byLayer, options: .nonRepeating, animated: false)
            } else {
                imageView.addSymbolEffect(.drawOff, options: .nonRepeating, animated: false)
            }
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil {
                primeHiddenState()
                return
            }
            scheduleDrawOnIfNeeded()
        }

        private func scheduleDrawOnIfNeeded() {
            guard !hasPlayed else { return }
            let gen = pendingGeneration
            if !waitsForNavigationTransition {
                DispatchQueue.main.async { [weak self] in
                    guard let self, self.window != nil, !self.hasPlayed, self.pendingGeneration == gen else { return }
                    self.playDrawOn()
                }
                return
            }
            // 等一個極短週期（20ms）確保 NavigationStack 已將宿主 UIViewController 掛入 UINavigationController 並啟動過場協調器，
            // 再透過 transitionCoordinator 精確等待整段推頁滑動動畫 100% 結束後才開始繪製圖標。
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { [weak self] in
                guard let self, self.window != nil, !self.hasPlayed, self.pendingGeneration == gen else { return }
                if let coordinator = self.activeNavigationCoordinator(), coordinator.isAnimated {
                    coordinator.animate(alongsideTransition: nil) { [weak self] context in
                        guard let self, !context.isCancelled, self.window != nil, !self.hasPlayed, self.pendingGeneration == gen else { return }
                        self.playDrawOn()
                    }
                } else {
                    self.playDrawOn()
                }
            }
        }

        private func playDrawOn() {
            guard !hasPlayed else { return }
            hasPlayed = true
            if UIAccessibility.isReduceMotionEnabled {
                imageView.removeAllSymbolEffects(options: .nonRepeating, animated: false)
                return
            }
            if byLayer {
                imageView.addSymbolEffect(.drawOn.byLayer, options: .nonRepeating, animated: true)
            } else {
                imageView.addSymbolEffect(.drawOn, options: .nonRepeating, animated: true)
            }
        }

        private func activeNavigationCoordinator() -> (any UIViewControllerTransitionCoordinator)? {
            var responder: UIResponder? = next
            while let current = responder {
                if let vc = current as? UIViewController {
                    var cursor: UIViewController? = vc
                    while let candidate = cursor {
                        if let tc = candidate.transitionCoordinator {
                            return tc
                        }
                        if let navTC = candidate.navigationController?.transitionCoordinator {
                            return navTC
                        }
                        cursor = candidate.parent
                    }
                    break
                }
                responder = current.next
            }
            return window?.rootViewController?.transitionCoordinator
        }
    }

    func makeUIView(context: Context) -> HostView {
        let host = HostView()
        host.byLayer = byLayer
        host.waitsForNavigationTransition = waitsForNavigationTransition
        applyImageAndTint(to: host)
        host.primeHiddenState()
        return host
    }

    func updateUIView(_ uiView: HostView, context: Context) {
        uiView.byLayer = byLayer
        uiView.waitsForNavigationTransition = waitsForNavigationTransition
        uiView.imageView.tintColor = UIColor(tintColor)
    }

    private func applyImageAndTint(to host: HostView) {
        let config = UIImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
        let img: UIImage?
        if isCustomBundleSymbol {
            img = UIImage(named: symbolName, in: .module, with: config)?.withRenderingMode(.alwaysTemplate)
        } else {
            img = UIImage(systemName: symbolName, withConfiguration: config)?.withRenderingMode(.alwaysTemplate)
        }
        host.imageView.image = img
        host.imageView.tintColor = UIColor(tintColor)
    }
}
#endif

private enum CleanSurface {
    static var pageBackground: Color {
        #if canImport(UIKit)
        Color(uiColor: .systemGroupedBackground)
        #else
        Color.primary.opacity(0.04)
        #endif
    }

    static var cardBackground: Color {
        #if canImport(UIKit)
        Color(uiColor: .secondarySystemGroupedBackground)
        #else
        Color.primary.opacity(0.06)
        #endif
    }

    static var iconFill: Color {
        #if canImport(UIKit)
        Color(uiColor: .tertiarySystemFill)
        #else
        Color.primary.opacity(0.08)
        #endif
    }
}

enum OnboardingStep: Int, CaseIterable, Hashable {
    case addKeyboard = 0
    case permissions = 1
    case romanization = 2
    case phoneticReference = 3
    case enhancedVoice = 4
    case ready = 5

    var skipTarget: OnboardingStep? { self == .romanization ? .enhancedVoice : nil }

    var actionTitleKey: String {
        switch self {
        case .addKeyboard, .permissions, .phoneticReference, .enhancedVoice: "接落來"
        case .romanization: "繼續"
        case .ready: "開始使用"
        }
    }

    /// 原生返回鍵依前一頁的導航標題顯示文字；參考頁名稱隨當前方案更新。
    func navigationTitle(scheme: RomanizationScheme, script: ScriptOutput) -> String {
        switch self {
        case .addKeyboard: NaviI18n.appDisplayName(script: script)
        case .permissions: NaviI18n.text("（可選）允許完全取用", script: script)
        case .romanization: NaviI18n.text("認得認得儂个拼音", script: script)
        case .phoneticReference: scheme.title(for: script)
        case .enhancedVoice: NaviI18n.text("開啓增強語音輸入？", script: script)
        case .ready: NaviI18n.text("好哉", script: script)
        }
    }

    var next: OnboardingStep? {
        switch self {
        case .addKeyboard: .permissions
        case .permissions: .romanization
        case .romanization: .phoneticReference
        case .phoneticReference: .enhancedVoice
        case .enhancedVoice: .ready
        case .ready: nil
        }
    }
}

struct NaviBrandHeroView: View {
    let script: ScriptOutput
    @AppStorage(NaviSettingsKey.appIcon, store: NaviSettingsStore.defaults)
    private var appIcon: NaviAppIcon = .genesis

    private func t(_ key: String) -> String {
        NaviI18n.text(key, script: script)
    }

    var body: some View {
        VStack(spacing: 12) {
            appIconView
                .frame(width: 104, height: 104)
                .clipShape(.rect(cornerRadius: 25, style: .continuous))
                .shadow(color: .black.opacity(0.14), radius: 12, y: 5)

            Text(NaviI18n.appDisplayName(script: script))
                .font(.system(size: 26, weight: .bold))

            VStack(alignment: .leading, spacing: 4) {
                Text(t("「Navi」從希伯來閑話來，伊隻詞是「先知」个意思。"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Text("\u{202B}כִּכְתָבָהּ וְכִלְשׁוֹנָהּ\u{200F}...\u{200F} מְדַבֵּר כִּלְשׁוֹן עַמּוֹ\u{202C}")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: .infinity, alignment: .trailing)
                Text(t("照各人自家个文字，講各人自家屋裏向个閑話。"))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Text(t("以斯帖記1:22 / 8:9"))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
        }
    }

    @ViewBuilder
    private var appIconView: some View {
        #if canImport(UIKit)
        if let image = UIImage(named: appIcon.previewImageName)
            ?? UIImage(named: "OnboardingAppIcon")
            ?? UIImage(named: "AppIcon")
            ?? UIImage(named: "AppIcon60x60") {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
        } else {
            fallbackAppIcon
        }
        #else
        fallbackAppIcon
        #endif
    }

    private var fallbackAppIcon: some View {
        ZStack {
            Color(red: 0.94, green: 0.84, blue: 0.66)
            Text("吳")
                .font(.system(size: 56, weight: .bold, design: .serif))
                .foregroundStyle(.black)
        }
    }
}

struct SetupGuideView: View {
    @Binding var uiScript: ScriptOutput
    @Binding var outputScript: ScriptOutput
    var initialStep: OnboardingStep = .addKeyboard
    var hasPreviouslyUsedApp = false
    var onFinish: () -> Void = {}

    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(NaviSettingsKey.scheme, store: NaviSettingsStore.defaults)
    private var selectedScheme: RomanizationScheme = .wugniu

    @State private var navigationPath: [OnboardingStep] = []
    @State private var isKeyboardAdded: Bool = false

    private var currentStep: OnboardingStep {
        navigationPath.last ?? initialStep
    }

    private var accentColor: Color {
        colorScheme == .dark
            ? Color(red: 0.839, green: 0.306, blue: 0.243)
            : Color(red: 0.604, green: 0.173, blue: 0.125)
    }

    private func t(_ key: String) -> String {
        NaviI18n.text(key, script: uiScript)
    }

    var body: some View {
        NavigationStack(path: $navigationPath) {
            stepScreen(for: initialStep)
                .navigationDestination(for: OnboardingStep.self) { step in
                    stepScreen(for: step)
                }
        }
        .onAppear {
            OnboardingPreferences.prepare(defaults: NaviSettingsStore.defaults, hasPreviouslyUsedApp: hasPreviouslyUsedApp)
            if initialStep == .addKeyboard {
                refreshKeyboardInstalledState()
            }
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                refreshKeyboardInstalledState()
            }
        }
        #if canImport(UIKit)
        .onReceive(NotificationCenter.default.publisher(for: UITextInputMode.currentInputModeDidChangeNotification)) { _ in
            refreshKeyboardInstalledState()
        }
        #endif
        .task(id: currentStep) {
            guard currentStep == .addKeyboard else { return }
            while !Task.isCancelled {
                refreshKeyboardInstalledState()
                try? await Task.sleep(for: .milliseconds(800))
            }
        }
    }

    @ViewBuilder
    private func stepScreen(for step: OnboardingStep) -> some View {
        ScrollView {
            VStack(spacing: 20) {
                switch step {
                case .addKeyboard:
                    stepOneAndTwoContent
                case .permissions:
                    stepThreeContent
                case .ready:
                    stepFourContent
                case .romanization:
                    RomanizationIntroContent(uiScript: uiScript, outputScript: outputScript, accentColor: accentColor, hasPreviouslyUsedApp: hasPreviouslyUsedApp)
                case .phoneticReference:
                    PhoneticReferenceContent(script: uiScript, accentColor: accentColor)
                case .enhancedVoice:
                    EnhancedVoiceOnboardingContent(script: uiScript, accentColor: accentColor)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            // 留出足夠空間讓最後一行可捲到按鈕之上；其餘內容可從透明按鈕區後方滑過。
            .padding(.bottom, step.skipTarget == nil ? 112 : 180)
            .frame(maxWidth: step == .phoneticReference ? 740 : 640)
            .frame(maxWidth: .infinity)
        }
        .overlay(alignment: .bottom) {
            bottomActionBar(for: step)
                .frame(maxWidth: 460)
                .padding(.horizontal, 20)
                .padding(.top, 10)
                .padding(.bottom, 16)
                .frame(maxWidth: .infinity)
        }
        .background(CleanSurface.pageBackground)
        .navigationTitle(step.navigationTitle(scheme: selectedScheme, script: uiScript))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .principal) {
                stepIndicator(for: step)
            }
        }
    }

    // MARK: - Top Step Progress Indicator

    private func stepIndicator(for activeStep: OnboardingStep) -> some View {
        HStack(spacing: 6) {
            ForEach(OnboardingStep.allCases, id: \.rawValue) { step in
                Capsule()
                    .fill(step.rawValue <= activeStep.rawValue ? accentColor : Color.secondary.opacity(0.25))
                    .frame(width: step == activeStep ? 22 : 8, height: 6)
                    .animation(.spring(response: 0.3, dampingFraction: 0.8), value: activeStep)
            }
        }
    }

    // MARK: - Screen 1: App Icon + Script Selector + Steps 1 & 2

    private var stepOneAndTwoContent: some View {
        VStack(spacing: 18) {
            // 大 App Icon + 標題與引言
            NaviBrandHeroView(script: uiScript)
                .padding(.top, 4)

            // 簡繁選擇按鈕（首次引導同時設定 App 介面字形與鍵盤輸出字形；日常使用兩者於設定頁各自獨立控制）
            VStack(spacing: 8) {
                Text(t("先揀字形偏好"))
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.secondary)

                HStack(spacing: 12) {
                    ForEach(ScriptOutput.allCases) { option in
                        let isSelected = (outputScript == option)
                        Button {
                            #if canImport(UIKit)
                            HapticKeyFeedback.shared.keyDown(.space)
                            #endif
                            outputScript = option
                            uiScript = option
                            NaviI18n.setAppScript(option)
                        } label: {
                            HStack(spacing: 6) {
                                ZStack {
                                    if isSelected {
                                        #if canImport(UIKit)
                                        OnboardingDrawOnSymbol(
                                            symbolName: "checkmark.circle.fill",
                                            pointSize: 16,
                                            tintColor: accentColor,
                                            byLayer: false,
                                            waitsForNavigationTransition: false
                                        )
                                        #else
                                        Image(systemName: "checkmark.circle.fill")
                                            .font(.system(size: 16, weight: .semibold))
                                        #endif
                                    } else {
                                        Image(systemName: "circle")
                                            .font(.system(size: 16, weight: .semibold))
                                    }
                                }
                                .frame(width: 18, height: 18)
                                Text(option.title)
                                    .font(.system(size: 16, weight: .semibold))
                            }
                            .foregroundStyle(isSelected ? accentColor : Color.primary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(CleanSurface.cardBackground, in: .capsule)
                            .overlay {
                                Capsule()
                                    .strokeBorder(isSelected ? accentColor : Color.clear, lineWidth: 2)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            // 新增鍵盤步驟（完成後 grey out）
            VStack(spacing: 10) {
                StepRow(
                    icon: "gear",
                    title: t("打開「設定」"),
                    detail: Text(t("設定 → 一般 → 鍵盤 → 鍵盤")),
                    isCompleted: isKeyboardAdded,
                    accentColor: accentColor
                )
                StepRow(
                    icon: "plus.circle",
                    title: t("加鍵盤"),
                    detail: Text(t("揀「\(NaviI18n.appDisplayNameKey())」")),
                    isCompleted: isKeyboardAdded,
                    accentColor: accentColor
                )
            }
            .opacity(isKeyboardAdded ? 0.45 : 1.0)
            .animation(.easeInOut(duration: 0.25), value: isKeyboardAdded)

            if isKeyboardAdded {
                HStack(spacing: 6) {
                    #if canImport(UIKit)
                    OnboardingDrawOnSymbol(
                        symbolName: "checkmark.circle.fill",
                        pointSize: 15,
                        tintColor: accentColor,
                        byLayer: false,
                        waitsForNavigationTransition: false
                    )
                    .frame(width: 18, height: 18)
                    #else
                    Image(systemName: "checkmark.circle.fill")
                    #endif
                    Text(t("Navi 鍵盤添加好哉"))
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(accentColor)
                .padding(.top, 2)
            } else {
                Button {
                    openKeyboardSettings()
                } label: {
                    Label(t("到設定裏向開啟"), systemImage: "arrow.up.forward.app")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(CleanSurface.cardBackground, in: .capsule)
                }
                .buttonStyle(.plain)
                .foregroundStyle(accentColor)
            }
        }
    }

    // MARK: - Screen 2: Full Access & Pasteboard Permission "Always"

    private var stepThreeContent: some View {
        VStack(spacing: 18) {
            VStack(spacing: 10) {
                ZStack {
                    #if canImport(UIKit)
                    OnboardingDrawOnSymbol(
                        symbolName: "lock.open.fill",
                        pointSize: 36,
                        tintColor: accentColor,
                        byLayer: true,
                        waitsForNavigationTransition: true
                    )
                    #else
                    Image(systemName: "lock.open.fill")
                        .font(.system(size: 36, weight: .semibold))
                        .foregroundStyle(accentColor)
                    #endif
                }
                .frame(width: 76, height: 76)
                .background(CleanSurface.cardBackground, in: .circle)

                Text(t("（可選）允許完全取用"))
                    .font(.title2.weight(.bold))
                    .multilineTextAlignment(.center)
            }
            .padding(.top, 12)

            VStack(spacing: 12) {
                StepRow(
                    icon: "lock.open",
                    title: t("（可選）允許完全取用"),
                    detail: Text(t("開啟觸覺回饋搭用戶記憶同步")),
                    accentColor: accentColor
                )

                StepRow(
                    icon: "clipboard",
                    title: t("從別他 App 貼上"),
                    detail: Text(t("設定 → App → Navi → 從別他 App 貼上 → 揀「允許」，跨 App 拷貝文字自動記到剪貼簿裏向")),
                    accentColor: accentColor
                )
            }

            Button {
                openAppPasteboardSettings()
            } label: {
                Label(t("到設定裏向開啟"), systemImage: "arrow.up.forward.app")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(CleanSurface.cardBackground, in: .capsule)
            }
            .buttonStyle(.plain)
            .foregroundStyle(accentColor)
        }
    }

    // MARK: - 最後頁：「好哉」+ 切換鍵盤 + 開始使用

    private var stepFourContent: some View {
        VStack(spacing: 22) {
            VStack(spacing: 12) {
                ZStack {
                    #if canImport(UIKit)
                    OnboardingDrawOnSymbol(
                        symbolName: "checkmark.circle.fill",
                        pointSize: 64,
                        tintColor: accentColor,
                        byLayer: false,
                        waitsForNavigationTransition: true
                    )
                    #else
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 64, weight: .semibold))
                        .foregroundStyle(accentColor)
                    #endif
                }
                .frame(width: 76, height: 76)

                Text(t("好哉"))
                    .font(.system(size: 34, weight: .bold))
            }
            .padding(.top, 12)

            let appNameKey = NaviI18n.appDisplayNameKey()
            StepRow(
                icon: "globe",
                title: t("轉到 \(appNameKey)"),
                detail: Text("\(t("撳牢隨便啥个輸入框 "))\(Image(systemName: "globe"))\(t(" 揀 \(appNameKey)"))"),
                accentColor: accentColor
            )
        }
    }

    // MARK: - Bottom Action Bar

    @ViewBuilder
    private func bottomActionBar(for step: OnboardingStep) -> some View {
        VStack(spacing: 6) {
            if let skipTarget = step.skipTarget {
                Button {
                    #if canImport(UIKit)
                    HapticKeyFeedback.shared.keyDown(.space)
                    #endif
                    navigationPath.append(skipTarget)
                } label: {
                    Text(t("跳過"))
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 9)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.capsule)
                .controlSize(.regular)
                .foregroundStyle(.primary)
                .frame(minHeight: 54)
            }

            Button {
                #if canImport(UIKit)
                HapticKeyFeedback.shared.keyDown(.space)
                #endif
                if step == .ready {
                    onFinish()
                } else if let next = step.next {
                    navigationPath.append(next)
                }
            } label: {
                HStack(spacing: 6) {
                    Text(t(step.actionTitleKey))
                    Image(systemName: "arrow.right")
                }
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
            }
            .buttonStyle(.glassProminent)
            .buttonBorderShape(.capsule)
            .controlSize(.regular)
            .frame(minHeight: 54)
            .disabled(step == .addKeyboard && !isKeyboardAdded)
        }
    }

    // MARK: - Subviews & Helpers

    private func refreshKeyboardInstalledState() {
        let installed = Self.checkNaviKeyboardInstalled()
        if isKeyboardAdded != installed {
            withAnimation(.easeInOut(duration: 0.22)) {
                isKeyboardAdded = installed
            }
        }
    }

    static func checkNaviKeyboardInstalled() -> Bool {
        #if canImport(UIKit)
        let bundleID = Bundle.main.bundleIdentifier ?? "org.noadiah.navi.open"
        if let keyboards = UserDefaults.standard.stringArray(forKey: "AppleKeyboards"),
           keyboards.contains(where: { $0.hasPrefix(bundleID) || $0.contains(".navi.") || $0.contains("NaviKeyboard") }) {
            return true
        }
        for mode in UITextInputMode.activeInputModes {
            if let lang = mode.primaryLanguage?.lowercased(), lang.hasPrefix("wuu") {
                return true
            }
        }
        if NaviSettingsStore.defaults.bool(forKey: "navi.keyboardHasAppeared") {
            return true
        }
        return false
        #else
        return true
        #endif
    }

    private func openKeyboardSettings() {
        #if canImport(UIKit)
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url, options: [:], completionHandler: nil)
        }
        #endif
    }

    private func triggerPasteboardPermissionPrompt() {
        #if canImport(UIKit)
        _ = UIPasteboard.general.hasStrings
        _ = UIPasteboard.general.string
        _ = UIPasteboard.general.strings
        #endif
    }

    private func openAppPasteboardSettings() {
        #if canImport(UIKit)
        // 先觸發系統剪貼簿讀取以註冊權限項，再直接跳轉至「設定 → App → Navi」（內含「從其他 App 貼上」）
        triggerPasteboardPermissionPrompt()
        if let url = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(url, options: [:], completionHandler: nil)
        }
        #endif
    }
}

private struct StepRow: View {
    let icon: String
    let title: String
    let detail: Text
    var isCompleted: Bool = false
    var accentColor: Color

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                if isCompleted {
                    #if canImport(UIKit)
                    OnboardingDrawOnSymbol(
                        symbolName: "checkmark",
                        pointSize: 17,
                        tintColor: accentColor,
                        byLayer: false,
                        waitsForNavigationTransition: false
                    )
                    #else
                    Image(systemName: "checkmark")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(accentColor)
                    #endif
                } else {
                    Image(systemName: icon)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Color.secondary)
                }
            }
            .frame(width: 40, height: 40)
            .background(CleanSurface.iconFill, in: .circle)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                detail.font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .background(CleanSurface.cardBackground, in: .rect(cornerRadius: 24, style: .continuous))
    }
}

/// 引導完成前介紹所選拼音；選擇直接寫入與鍵盤共用的 App Group 設定。
private struct RomanizationIntroContent: View {
    let uiScript: ScriptOutput
    let outputScript: ScriptOutput
    let accentColor: Color
    let hasPreviouslyUsedApp: Bool
    @AppStorage(NaviSettingsKey.scheme, store: NaviSettingsStore.defaults)
    private var scheme: RomanizationScheme = .wugniu
    @AppStorage(NaviSettingsKey.distinguishesTsiedoe, store: NaviSettingsStore.defaults)
    private var distinguishesTsiedoe = false
    @AppStorage(NaviSettingsKey.affricateShorthand, store: NaviSettingsStore.defaults)
    private var affricateShorthand = false
    @AppStorage(NaviSettingsKey.checkedToneCoda, store: NaviSettingsStore.defaults)
    private var checkedToneCoda: CheckedToneCoda = .followScheme
    @State private var accentOptions = AccentOptions.load()

    private func t(_ key: String) -> String { NaviI18n.text(key, script: uiScript) }

    var body: some View {
        VStack(spacing: 20) {
            VStack(spacing: 12) {
                ZStack {
                    #if canImport(UIKit)
                    OnboardingDrawOnSymbol(
                        symbolName: "custom.character.phonetic.rectangle.stack",
                        isCustomBundleSymbol: true,
                        pointSize: 31,
                        tintColor: accentColor,
                        byLayer: true,
                        waitsForNavigationTransition: true
                    )
                    #else
                    Image("custom.character.phonetic.rectangle.stack", bundle: .module)
                        .font(.system(size: 31, weight: .semibold))
                        .foregroundStyle(accentColor)
                    #endif
                }
                .frame(width: 76, height: 76)
                .background(CleanSurface.cardBackground, in: .circle)
                Text(t("認得認得儂个拼音"))
                    .font(.title2.weight(.bold))
                    .multilineTextAlignment(.center)
            }
            .padding(.top, 12)

            VStack(spacing: 0) {
                HStack {
                    Text(t("拼音方案"))
                    Spacer(minLength: 8)
                    Picker(t("拼音方案"), selection: $scheme) {
                        ForEach(RomanizationScheme.allCases) { option in
                            Text(option.title(for: uiScript)).tag(option)
                        }
                    }
                    .pickerStyle(.menu)
                    .labelsHidden()
                    .frame(minWidth: 44, minHeight: 44)
                }
                .frame(minHeight: 44)
                .padding(.horizontal, 16)
                .padding(.vertical, 4)
                Divider().padding(.horizontal, 16)
                Toggle(t("分尖團"), isOn: $distinguishesTsiedoe)
                    .frame(minHeight: 44)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 4)
                Divider().padding(.horizontal, 16)
                NavigationLink {
                    AccentSettingsView(script: uiScript)
                        .onDisappear { accentOptions = AccentOptions.load() }
                } label: {
                    HStack(spacing: 8) {
                        Text(t("口音"))
                        Spacer(minLength: 8)
                        Text(AccentOptionPresentation.effectiveOptions(accentOptions, scheme: scheme).preset.title(for: uiScript))
                            .foregroundStyle(.secondary)
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .background(CleanSurface.cardBackground, in: .rect(cornerRadius: 24, style: .continuous))

            VStack(alignment: .leading, spacing: 16) {
                ForEach(OnboardingRomanizationExample.paragraphs.indices, id: \.self) { paragraphIndex in
                    let paragraph = OnboardingWordGrouping.make(OnboardingRomanizationExample.paragraphs[paragraphIndex])
                    OnboardingWordFlow(spacing: 8, rowSpacing: 12) {
                        ForEach(paragraph.indices, id: \.self) { tokenIndex in
                            let item = paragraph[tokenIndex]
                            let token = item.token
                            OnboardingWordCard(
                                token: token,
                                punctuation: item.punctuation,
                                script: outputScript,
                                transitionKey: "\(scheme.rawValue)|\(distinguishesTsiedoe)|\(affricateShorthand)|\(checkedToneCoda.rawValue)|\(String(describing: accentOptions))",
                                reading: token.displayReading(
                                    scheme: scheme,
                                    distinguishesTsiedoe: distinguishesTsiedoe,
                                    accent: accentOptions,
                                    affricateShorthand: affricateShorthand,
                                    checkedToneCoda: checkedToneCoda
                                )
                            )
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity)
        .onAppear {
            OnboardingPreferences.prepare(defaults: NaviSettingsStore.defaults, hasPreviouslyUsedApp: hasPreviouslyUsedApp)
            accentOptions = AccentOptions.load()
        }
    }
}

private struct OnboardingWordCard: View {
    let token: OnboardingRomanizationExample.Token
    let punctuation: String
    let script: ScriptOutput
    let transitionKey: String
    let reading: String

    var body: some View {
        HStack(alignment: .bottom, spacing: 0) {
            // 拼音與漢字仍在同一個獨立 VStack 中置中；標點不參與其寬度計算。
            VStack(spacing: 3) {
                ZStack {
                    if !reading.isEmpty {
                        Text(reading)
                            .id("\(transitionKey)|\(reading)")
                            .transition(.opacity)
                    }
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(height: 16)
                .animation(.easeInOut(duration: 0.18), value: transitionKey)

                Text(token.text(script: script))
                    .font(.system(size: 18, weight: .medium))
                    .fixedSize()
            }
            // 標點獨立佔右側空間，不參與左側文字與拼音的置中計算。
            if !punctuation.isEmpty {
                Text(punctuation)
                    .font(.system(size: 18, weight: .medium))
                    .fixedSize()
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(CleanSurface.cardBackground)
                .shadow(color: .black.opacity(0.13), radius: 0, x: 0, y: 2)
        }
        .accessibilityElement(children: .combine)
    }
}

/// 拼音參考表：依用戶當前方案、分尖團、擦音簡打與口音設定動態顯示對應聲韻母。
struct PhoneticReferenceContent: View {
    let script: ScriptOutput
    let accentColor: Color
    @AppStorage(NaviSettingsKey.scheme, store: NaviSettingsStore.defaults)
    private var scheme: RomanizationScheme = .wugniu
    @AppStorage(NaviSettingsKey.distinguishesTsiedoe, store: NaviSettingsStore.defaults)
    private var distinguishesTsiedoe = false
    @AppStorage(NaviSettingsKey.affricateShorthand, store: NaviSettingsStore.defaults)
    private var affricateShorthand = false
    @AppStorage(NaviSettingsKey.checkedToneCoda, store: NaviSettingsStore.defaults)
    private var checkedToneCoda: CheckedToneCoda = .followScheme
    @State private var accentOptions = AccentOptions.load()
    @State private var sectionWidth: CGFloat = 0

    private func t(_ key: String) -> String { NaviI18n.text(key, script: script) }

    private var isWideLayout: Bool { sectionWidth >= 540 }

    private var visibleConsonants: [PhoneticReferenceEntry] {
        PhoneticReference.consonants(
            scheme: scheme,
            distinguishesTsiedoe: distinguishesTsiedoe,
            affricateShorthand: affricateShorthand,
            accent: accentOptions
        )
    }

    private var visibleVowels: [PhoneticReferenceEntry] {
        PhoneticReference.vowels(
            scheme: scheme,
            accent: accentOptions,
            checkedToneCoda: checkedToneCoda
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(spacing: 12) {
                ZStack {
                    #if canImport(UIKit)
                    OnboardingDrawOnSymbol(
                        symbolName: "list.dash",
                        pointSize: 36,
                        tintColor: accentColor,
                        byLayer: true,
                        waitsForNavigationTransition: true
                    )
                    #else
                    Image(systemName: "list.dash")
                        .font(.system(size: 36, weight: .semibold))
                        .foregroundStyle(accentColor)
                    #endif
                }
                .frame(width: 76, height: 76)
                .background(CleanSurface.cardBackground, in: .circle)
                Text(scheme.title(for: script))
                    .font(.title2.weight(.bold))
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 12)

            referenceSection(title: t("輔音"), entries: visibleConsonants, columns: isWideLayout ? 8 : 6)
            referenceSection(title: t("元音"), entries: visibleVowels, columns: isWideLayout ? 7 : 5)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { width in
            sectionWidth = width
        }
        .onAppear {
            accentOptions = AccentOptions.load()
        }
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)) { _ in
            accentOptions = AccentOptions.load()
        }
    }

    private func referenceSection(title: String, entries: [PhoneticReferenceEntry], columns: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.headline)
                .frame(maxWidth: .infinity, alignment: .leading)
            // 一般聲母六欄、韻母五欄；複合聲母跨兩欄，避免縮得過小。
            let rows = PhoneticReferenceRows.make(entries, scheme: scheme, columns: columns)
            GeometryReader { geometry in
                let spacing: CGFloat = 8
                let unit = max(0, (geometry.size.width - spacing * CGFloat(columns - 1)) / CGFloat(columns))
                VStack(alignment: .leading, spacing: spacing) {
                    ForEach(rows.indices, id: \.self) { rowIndex in
                        HStack(spacing: spacing) {
                            ForEach(rows[rowIndex], id: \.entry) { cell in
                                referenceCard(cell.entry)
                                    .frame(width: unit * CGFloat(cell.span) + spacing * CGFloat(cell.span - 1))
                            }
                        }
                    }
                }
            }
            .frame(height: CGFloat(rows.count) * 49 + CGFloat(max(0, rows.count - 1)) * 8)
        }
    }

    private func referenceCard(_ entry: PhoneticReferenceEntry) -> some View {
        VStack(spacing: 3) {
            Text(entry.spelling(for: scheme))
                .font(.system(size: 15, weight: .medium))
                .lineLimit(1)
                .minimumScaleFactor(0.65)
            Text(entry.examples(for: script))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.65)
        }
        .frame(maxWidth: .infinity, minHeight: 49)
        .background {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(CleanSurface.cardBackground)
                .shadow(color: .black.opacity(0.13), radius: 0, x: 0, y: 2)
        }
        .accessibilityElement(children: .combine)
    }
}

/// 設定頁的獨立參考表：重用引導頁內容，但不顯示進度或引導按鈕。
struct PhoneticReferenceScreen: View {
    let script: ScriptOutput
    let accentColor: Color

    var body: some View {
        ScrollView {
            PhoneticReferenceContent(script: script, accentColor: accentColor)
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .padding(.bottom, 24)
                .frame(maxWidth: 740)
                .frame(maxWidth: .infinity)
        }
        .background(CleanSurface.pageBackground)
        .navigationTitle("")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}

/// 將詞卡依可用寬度換行；兩段例句由上層分開，確保段落之間換行。
private struct OnboardingWordFlow: Layout {
    var spacing: CGFloat
    var rowSpacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        layout(subviews: subviews, width: proposal.width ?? .greatestFiniteMagnitude).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = layout(subviews: subviews, width: bounds.width)
        for (index, position) in result.positions.enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + position.x, y: bounds.minY + position.y), proposal: .unspecified)
        }
    }

    private func layout(subviews: Subviews, width: CGFloat) -> (size: CGSize, positions: [CGPoint]) {
        var positions: [CGPoint] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var usedWidth: CGFloat = 0
        let available = max(width, 1)
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > available {
                y += rowHeight + rowSpacing
                x = 0
                rowHeight = 0
            }
            positions.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            usedWidth = max(usedWidth, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return (CGSize(width: min(usedWidth, available), height: y + rowHeight), positions)
    }
}

// MARK: - Screen: 開啓增強語音輸入？

private struct EnhancedVoiceOnboardingContent: View {
    let script: ScriptOutput
    let accentColor: Color

    @AppStorage(NaviSettingsKey.voiceInputEnabled, store: NaviSettingsStore.defaults)
    private var voiceInputEnabled = false
    @State private var demoShowsMirrorPhase = false
    @State private var demoSelectedWord = "白相"
    @State private var demoThumbPulse = false

    private let demoVariantPool = ["白相", "薄相", "孛相"]
    private var modelManager: VoiceModelManager { VoiceModelManager.shared }

    private func t(_ key: String) -> String {
        NaviI18n.text(key, script: script)
    }

    var body: some View {
        VStack(spacing: 16) {
            VStack(spacing: 10) {
                ZStack {
                    #if canImport(UIKit)
                    OnboardingDrawOnSymbol(
                        symbolName: "waveform.badge.mic",
                        pointSize: 34,
                        weight: .semibold,
                        tintColor: accentColor,
                        byLayer: true,
                        waitsForNavigationTransition: true
                    )
                    #else
                    Image(systemName: "waveform.badge.mic")
                        .font(.system(size: 34, weight: .semibold))
                        .foregroundStyle(accentColor)
                    #endif
                }
                .frame(width: 72, height: 72)
                .background(CleanSurface.cardBackground, in: .circle)

                Text(t("開啓增強語音輸入？"))
                    .font(.title2.weight(.bold))
                    .multilineTextAlignment(.center)

                Text(t("大拇指指腹撳牢鍵盤就好開始聽寫；轉好仔之後好扗候選欄揀別它寫法。"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 6)
            }
            .padding(.top, 4)

            voiceInteractiveDemoCard

            VStack(alignment: .leading, spacing: 10) {
                VStack(spacing: 0) {
                    Toggle(t("增強語音輸入"), isOn: $voiceInputEnabled)
                        .frame(minHeight: 46)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 4)

                    if voiceInputEnabled {
                        Divider().padding(.horizontal, 16)
                        VStack(alignment: .leading, spacing: 10) {
                            VoiceModelDownloadRows(script: script)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                    }
                }
                .background(CleanSurface.cardBackground, in: .rect(cornerRadius: 24, style: .continuous))

                VStack(alignment: .leading, spacing: 6) {
                    Text(t("增強語音輸入由千問開源模型 Qwen3-ASR 提供，儂會得需要下載模型。"))
                    Text(t("假使弗去用增強語音輸入，儂好繼續使用 iOS 个上海閑話「聽寫」來語音輸入。"))
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8)
            }
        }
        .frame(maxWidth: .infinity)
        .animation(.easeInOut(duration: 0.2), value: voiceInputEnabled)
        .onAppear {
            modelManager.refreshState()
            withAnimation(.easeInOut(duration: 1.0).repeatForever(autoreverses: true)) {
                demoThumbPulse = true
            }
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(2600))
                guard !Task.isCancelled else { break }
                withAnimation(.easeInOut(duration: 0.25)) {
                    demoShowsMirrorPhase.toggle()
                }
            }
        }
        .onChange(of: voiceInputEnabled) { _, enabled in
            guard enabled else { return }
            #if canImport(AVFoundation) && os(iOS)
            if AVAudioApplication.shared.recordPermission == .undetermined {
                Task { @MainActor in
                    _ = await AVAudioApplication.requestRecordPermission()
                }
            }
            #endif
        }
    }

    private var voiceInteractiveDemoCard: some View {
        let prefixText = script == .simplified ? "侬今朝去" : "儂今朝去"
        let streamingText = script == .simplified ? "侬今朝去白相伐…" : "儂今朝去白相伐…"
        let demoAlternatives = demoVariantPool.filter { $0 != demoSelectedWord }

        return VStack(spacing: 8) {
            // 模擬頂欄：交替呈現「Intelligence Sweep 即時串流膠囊」與「藍線點選換字選單」
            ZStack {
                if !demoShowsMirrorPhase {
                    VoiceIntelligenceSweepCapsule(text: streamingText)
                        .transition(.opacity.combined(with: .scale(scale: 0.96)))
                } else {
                    HStack(spacing: 2) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.trailing, 6)

                        Text(prefixText)
                            .font(.system(size: 16.5))
                            .foregroundStyle(.primary.opacity(0.85))

                        Text(demoSelectedWord)
                            .font(.system(size: 16.5, weight: .medium))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 3)
                            .padding(.vertical, 2)
                            .background(accentColor.opacity(0.14), in: .rect(cornerRadius: 5, style: .continuous))
                            .overlay(alignment: .bottom) {
                                Capsule()
                                    .fill(accentColor)
                                    .frame(height: 2.2)
                                    .offset(y: 1)
                            }

                        Text("伐")
                            .font(.system(size: 16.5))
                            .foregroundStyle(.primary.opacity(0.85))

                        Spacer(minLength: 6)

                        Text(t("點藍線詞揀其他寫法"))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 10)
                    .transition(.opacity)
                }
            }
            .frame(height: 36)

            // 模擬鍵位區（收音期呈現 1.7pt 微模糊與指腹觸控圈，定稿期呈現無灰字乾淨選字膠囊）
            ZStack {
                VStack(spacing: 6) {
                    ForEach([["Q", "W", "E", "R", "T", "Y", "U", "I", "O", "P"],
                             ["A", "S", "D", "F", "G", "H", "J", "K", "L"]], id: \.self) { row in
                        HStack(spacing: 5) {
                            ForEach(row, id: \.self) { key in
                                Text(key)
                                    .font(.system(size: 13.5, weight: .regular))
                                    .foregroundStyle(.primary.opacity(0.8))
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 30)
                                    .background(CleanSurface.cardBackground, in: .rect(cornerRadius: 6.5, style: .continuous))
                            }
                        }
                    }
                }
                .padding(.horizontal, 6)
                .blur(radius: demoShowsMirrorPhase ? 0 : 1.7)

                if !demoShowsMirrorPhase {
                    HStack(spacing: 6) {
                        Image(systemName: "hand.tap.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(accentColor)
                            .scaleEffect(demoThumbPulse ? 1.08 : 0.94)
                        Text(t("大面積指腹撳牢講閑話"))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.primary.opacity(0.86))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.ultraThinMaterial, in: .capsule)
                    .transition(.opacity)
                } else {
                    HStack(spacing: 2) {
                        ForEach(Array(demoAlternatives.enumerated()), id: \.offset) { idx, alt in
                            if idx > 0 {
                                Rectangle()
                                    .fill(.separator)
                                    .frame(width: 1, height: 16)
                            }
                            Button {
                                withAnimation(.spring(response: 0.24, dampingFraction: 0.78)) {
                                    demoSelectedWord = alt
                                }
                            } label: {
                                Text(alt)
                                    .font(.system(size: 15.5, weight: .medium))
                                    .foregroundStyle(.primary)
                                    .padding(.horizontal, 12)
                                    .frame(height: 34)
                                    .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 4)
                    .background(.regularMaterial, in: .capsule)
                    .shadow(color: .black.opacity(0.10), radius: 8, y: 2)
                    .transition(.opacity.combined(with: .scale(scale: 0.86, anchor: .top)))
                }
            }
            .padding(.vertical, 4)
        }
        .padding(10)
        .background(CleanSurface.cardBackground, in: .rect(cornerRadius: 22, style: .continuous))
        .onTapGesture {
            withAnimation(.easeInOut(duration: 0.22)) {
                demoShowsMirrorPhase.toggle()
            }
        }
    }
}
