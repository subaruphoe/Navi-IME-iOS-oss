import NaviCore
import NaviKeyboardUI
import NaviLexiconData
import SwiftUI

#if canImport(UIKit)
import UIKit
#endif

/// 容器 App 根視圖。App 介面字形（`NaviSettingsKey.appScript`）置於「設定 → App」底部並與系統語言連動，與鍵盤打字「輸出字形」（`NaviSettingsKey.script`）完全脫鉤。
public struct NaviAppRootView: View {
    @AppStorage(NaviSettingsKey.script, store: NaviSettingsStore.defaults)
    private var outputScript: ScriptOutput = NaviI18n.currentAppScript()
    @AppStorage(NaviSettingsKey.appScript, store: NaviSettingsStore.defaults)
    private var uiScript: ScriptOutput = NaviI18n.loadAppScript()
    @AppStorage(NaviSettingsKey.onboardingCompletedVersion, store: NaviSettingsStore.defaults)
    private var onboardingCompletedVersion: Int = 0
    @AppStorage(NaviSettingsKey.hasCompletedOnboarding, store: NaviSettingsStore.defaults)
    private var legacyOnboardingCompleted = false
    @AppStorage(NaviSettingsKey.romanizationIntroCompletedVersion, store: NaviSettingsStore.defaults)
    private var romanizationIntroCompletedVersion = 0
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    @State private var selectedTab = 3
    @State private var onboardingSessionID = UUID()
    @State private var forceFullOnboarding = false
    @State private var hasPreviouslyUsedApp = OnboardingPreferences.hasPreviouslyUsedApp(defaults: NaviSettingsStore.defaults)

    private var onboardingRoute: OnboardingRoute {
        OnboardingRoute.resolve(
            completedVersion: onboardingCompletedVersion,
            legacyCompleted: legacyOnboardingCompleted,
            romanizationVersion: romanizationIntroCompletedVersion,
            forceFull: forceFullOnboarding
        )
    }

    private var appAccentColor: Color {
        colorScheme == .dark
            ? Color(red: 0.839, green: 0.306, blue: 0.243)
            : Color(red: 0.604, green: 0.173, blue: 0.125)
    }

    public init() {}

    private func t(_ key: String) -> String {
        NaviI18n.text(key, script: uiScript)
    }

    private func consumePendingSettingsNavigation() {
        let defaults = NaviSettingsStore.defaults
        if defaults.bool(forKey: "navi.openSystemSettingsRequested") {
            defaults.set(false, forKey: "navi.openSystemSettingsRequested")
            defaults.set(false, forKey: "navi.openSettingsRequested")
            #if canImport(UIKit)
            if let url = URL(string: UIApplication.openSettingsURLString) {
                UIApplication.shared.open(url, options: [:], completionHandler: nil)
                return
            }
            #endif
        }
        if defaults.bool(forKey: "navi.openSettingsRequested") {
            defaults.set(false, forKey: "navi.openSettingsRequested")
            onboardingCompletedVersion = NaviSettingsKey.currentOnboardingVersion
            selectedTab = 3
        }
    }

    public var body: some View {
        Group {
            if onboardingRoute != .main {
                SetupGuideView(
                    uiScript: $uiScript,
                    outputScript: $outputScript,
                    initialStep: onboardingRoute == .romanizationUpdate ? .romanization : .addKeyboard,
                    hasPreviouslyUsedApp: hasPreviouslyUsedApp
                ) {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.86)) {
                        onboardingCompletedVersion = NaviSettingsKey.currentOnboardingVersion
                        romanizationIntroCompletedVersion = NaviSettingsKey.currentRomanizationIntroVersion
                        hasPreviouslyUsedApp = true
                        forceFullOnboarding = false
                        selectedTab = 3
                    }
                }
                .id(onboardingSessionID)
            } else {
                TabView(selection: $selectedTab) {
                    Tab(t("設定"), systemImage: "gearshape", value: 3) {
                        SettingsView(uiScript: $uiScript, outputScript: $outputScript) {
                            withAnimation(.spring(response: 0.35, dampingFraction: 0.86)) {
                                onboardingSessionID = UUID()
                                forceFullOnboarding = true
                                hasPreviouslyUsedApp = true
                                legacyOnboardingCompleted = false
                                onboardingCompletedVersion = 0
                            }
                        }
                    }
                    Tab(t("詞庫"), systemImage: "character.book.closed.zh", value: 2) {
                        LexiconBrowserView(script: uiScript)
                    }
                }
                #if os(iOS)
                .tabBarMinimizeBehavior(.onScrollDown)
                #endif
            }
        }
        .tint(appAccentColor)
        .environment(\.locale, Locale(identifier: uiScript.localeIdentifier))
        .onAppear {
            let synced = NaviI18n.loadAppScript()
            if uiScript != synced {
                uiScript = synced
            }
            ClipboardHistoryStore.shared.startMonitoring()
            consumePendingSettingsNavigation()
            Task.detached(priority: .utility) {
                _ = NaviLexiconData.migrateMemoryIfNeeded()
            }
            Task {
                await DomainPackManager.shared.migrateInstalledPacksIfNeeded(databaseURL: NaviLexiconData.databaseURL)
            }
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                let synced = NaviI18n.loadAppScript()
                if uiScript != synced {
                    uiScript = synced
                }
                ClipboardHistoryStore.shared.startMonitoring()
                consumePendingSettingsNavigation()
            } else {
                ClipboardHistoryStore.shared.stopMonitoring()
            }
        }
        .onOpenURL { url in
            if url.scheme == "navi" {
                consumePendingSettingsNavigation()
                if url.host != "system-settings" {
                    onboardingCompletedVersion = NaviSettingsKey.currentOnboardingVersion
                    selectedTab = 3
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: Notification.Name("NaviOpenSettingsTab"))) { _ in
            NaviSettingsStore.defaults.set(false, forKey: "navi.openSettingsRequested")
            onboardingCompletedVersion = NaviSettingsKey.currentOnboardingVersion
            selectedTab = 3
        }
    }
}

#Preview {
    NaviAppRootView()
}
