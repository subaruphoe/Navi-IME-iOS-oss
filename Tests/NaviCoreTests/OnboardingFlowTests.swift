import Foundation
import Testing
import NaviCore
import NaviKeyboardUI
@testable import NaviAppUI

struct OnboardingFlowTests {
    @Test func readyIsAlwaysLast() {
        #expect(OnboardingStep.allCases == [.addKeyboard, .permissions, .romanization, .phoneticReference, .enhancedVoice, .ready])
        #expect(OnboardingStep.addKeyboard.actionTitleKey == "接落來")
        #expect(OnboardingStep.permissions.actionTitleKey == "接落來")
        #expect(OnboardingStep.romanization.actionTitleKey == "繼續")
        #expect(OnboardingStep.phoneticReference.actionTitleKey == "接落來")
        #expect(OnboardingStep.addKeyboard.next == .permissions)
        #expect(OnboardingStep.permissions.next == .romanization)
        #expect(OnboardingStep.romanization.next == .phoneticReference)
        #expect(OnboardingStep.phoneticReference.next == .enhancedVoice)
        #expect(OnboardingStep.enhancedVoice.next == .ready)
        #expect(OnboardingStep.enhancedVoice.actionTitleKey == "接落來")
        #expect(OnboardingStep.enhancedVoice.skipTarget == nil)
        #expect(OnboardingStep.romanization.skipTarget == .enhancedVoice)
        #expect(OnboardingStep.phoneticReference.skipTarget == nil)
        #expect(OnboardingStep.ready.next == nil)
    }

    @Test func backNavigationKeepsStepTextAndSchemeName() {
        var path: [OnboardingStep] = [.permissions, .romanization, .phoneticReference, .enhancedVoice, .ready]
        #expect(path.last?.actionTitleKey == "開始使用")
        path.removeLast()
        #expect(path.last?.actionTitleKey == "接落來")
        path.removeLast()
        #expect(path.last?.actionTitleKey == "接落來")
        #expect(path.last?.navigationTitle(scheme: .qianNairong, script: .traditional) == "錢乃榮方案")
        path.removeLast()
        #expect(path.last?.navigationTitle(scheme: .wugniu, script: .traditional) == "認得認得儂个拼音")
        #expect(path.last?.actionTitleKey == "繼續")
        path.removeLast()
        #expect(path.last?.actionTitleKey == "接落來")

        // 跳過後返回應回到拼音介紹，而不是被跳過的參考表。
        var skipped: [OnboardingStep] = [.permissions, .romanization, .enhancedVoice]
        skipped.removeLast()
        #expect(skipped.last == .romanization)
    }

    @Test func punctuationJoinsPreviousWordWithoutChangingItsReading() {
        let paragraphs = OnboardingRomanizationExample.paragraphs.map(OnboardingWordGrouping.make)
        #expect(paragraphs[0].last?.token.traditional == "方案")
        #expect(paragraphs[0].last?.punctuation == "。")
        #expect(paragraphs[0].last?.token.reading == "faon oe")
        #expect(paragraphs[1].first(where: { $0.token.traditional == "篤定" })?.punctuation == "？")
        #expect(paragraphs[1].first(where: { $0.token.traditional == "看" })?.punctuation == "，")
        #expect(paragraphs[1].last?.token.traditional == "清爽")
        #expect(paragraphs[1].last?.punctuation == "。")
        #expect(paragraphs.flatMap { $0 }.allSatisfy { $0.token.reading != nil })
    }

    @Test func newUpgradeAndCompletedUsersTakeCorrectRoute() {
        #expect(OnboardingRoute.resolve(completedVersion: 0, legacyCompleted: false, romanizationVersion: 0) == .full)
        #expect(OnboardingRoute.resolve(completedVersion: 2, legacyCompleted: false, romanizationVersion: 0) == .romanizationUpdate)
        #expect(OnboardingRoute.resolve(completedVersion: 0, legacyCompleted: true, romanizationVersion: 0) == .romanizationUpdate)
        #expect(OnboardingRoute.resolve(completedVersion: 2, legacyCompleted: false, romanizationVersion: 1) == .romanizationUpdate)
        #expect(OnboardingRoute.resolve(completedVersion: 2, legacyCompleted: false, romanizationVersion: 2) == .main)
        #expect(OnboardingRoute.resolve(completedVersion: 2, legacyCompleted: false, romanizationVersion: 2, forceFull: true) == .full)
    }

    @Test func freshUserGetsMiddleStyleWithoutChangingOtherDefaults() throws {
        let suite = "navi.onboarding.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(!OnboardingPreferences.hasPreviouslyUsedApp(defaults: defaults))
        OnboardingPreferences.prepare(defaults: defaults, hasPreviouslyUsedApp: false)
        let options = EngineOptions.load(from: defaults)
        #expect(options.scheme == .wugniu)
        #expect(!options.distinguishesTsiedoe)
        #expect(options.accent == .middleStyle)
    }

    @Test func existingPreferencesAndImplicitDefaultsAreNotOverwritten() throws {
        let suite = "navi.onboarding.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(2, forKey: NaviSettingsKey.onboardingCompletedVersion)
        #expect(OnboardingPreferences.hasPreviouslyUsedApp(defaults: defaults))
        let implicit = EngineOptions.load(from: defaults)
        OnboardingPreferences.prepare(defaults: defaults, hasPreviouslyUsedApp: true)
        #expect(EngineOptions.load(from: defaults) == implicit)
        #expect(defaults.object(forKey: NaviSettingsKey.accentIuhIoh) == nil)

        defaults.set(RomanizationScheme.qianNairong.rawValue, forKey: NaviSettingsKey.scheme)
        defaults.set(true, forKey: NaviSettingsKey.distinguishesTsiedoe)
        defaults.set(false, forKey: NaviSettingsKey.accentIeI)
        defaults.set(true, forKey: NaviSettingsKey.accentSuzhouOeE)
        let custom = EngineOptions.load(from: defaults)
        OnboardingPreferences.prepare(defaults: defaults, hasPreviouslyUsedApp: true)
        #expect(EngineOptions.load(from: defaults) == custom)
        #expect(custom.accent.preset == .custom)
    }

    @Test func partiallyConfiguredNewUserAndLegacySharpSettingArePreserved() throws {
        let suite = "navi.onboarding.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(false, forKey: NaviSettingsKey.accentIeI)
        defaults.set(false, forKey: NaviSettingsKey.fuzzyMatching)
        let before = EngineOptions.load(from: defaults)
        OnboardingPreferences.prepare(defaults: defaults, hasPreviouslyUsedApp: false)
        #expect(EngineOptions.load(from: defaults) == before)
        #expect(defaults.bool(forKey: NaviSettingsKey.distinguishesTsiedoe))
        #expect(defaults.object(forKey: NaviSettingsKey.accentIuhIoh) == nil)
    }

    @Test func changingAccentPreservesIndependentDialectOptions() throws {
        let suite = "navi.onboarding.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: NaviSettingsKey.accentUeqOq)
        defaults.set(true, forKey: NaviSettingsKey.accentSuzhouOeE)
        let middle = OnboardingPreferences.applyPreset(.middleStyle, defaults: defaults)
        #expect(middle.preset == .middleStyle)
        #expect(middle.mergesUeqOq && middle.suzhouOeE)
        let new = OnboardingPreferences.applyPreset(.newStyle, defaults: defaults)
        #expect(new.preset == .newStyle)
        #expect(new.mergesUeqOq && new.suzhouOeE)
        #expect(AccentOptions.load(from: defaults) == new)
    }

    @Test func localizedAppDisplayNameMatchesBundleAndPreferredLanguages() {
        #expect(NaviI18n.currentAppScript(preferredLanguages: ["zh-Hans-CN"]) == .simplified)
        #expect(NaviI18n.currentAppScript(preferredLanguages: ["wuu-Hans-CN"]) == .simplified)
        #expect(NaviI18n.currentAppScript(preferredLanguages: ["zh-Hant-TW"]) == .traditional)
        #expect(NaviI18n.currentAppScript(preferredLanguages: ["en-US"]) == .traditional)

        #expect(NaviI18n.appDisplayName(script: .traditional, bundleDisplayName: "Navi 輸入法") == "Navi 輸入法")
        #expect(NaviI18n.appDisplayName(script: .simplified, bundleDisplayName: "Navi 輸入法") == "Navi 输入法")
        #expect(NaviI18n.appDisplayName(script: .traditional, bundleDisplayName: "Navi IME") == "Navi IME")
        #expect(NaviI18n.appDisplayName(script: .simplified, bundleDisplayName: "Navi IME") == "Navi IME")

        #expect(NaviI18n.text("介面字形", script: .simplified) == "界面字形")
        #expect(NaviI18n.text("揀「Navi 輸入法」", script: .simplified) == "拣「Navi 输入法」")
        #expect(NaviI18n.text("轉到 Navi 輸入法", script: .simplified) == "转到 Navi 输入法")
        #expect(NaviI18n.text(" 揀 Navi 輸入法", script: .simplified) == " 拣 Navi 输入法")
    }

    @MainActor
    @Test func keyboardScriptToggleIsDecoupledFromAppUILanguage() {
        let model = KeyboardViewModel(session: InputSession(output: BufferTextOutput()))
        model.uiScript = .traditional
        model.script = .traditional

        model.toggleScript()
        #expect(model.script == .simplified)
        #expect(model.uiScript == .traditional)

        model.toggleScript()
        #expect(model.isEnglish)
        #expect(model.uiScript == .traditional)

        model.toggleScript()
        #expect(!model.isEnglish && model.script == .traditional)
        #expect(model.uiScript == .traditional)
    }

    @Test func inAppInterfaceScriptPersistsIndependentlyOfTypingOutputScript() throws {
        let suite = "navi.appscript.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        #expect(NaviI18n.loadAppScript(from: defaults, preferredLanguages: ["en-US"]) == .traditional)
        #expect(NaviI18n.loadAppScript(from: defaults, preferredLanguages: ["zh-Hans-CN"]) == .simplified)

        NaviI18n.setAppScript(.simplified, in: defaults)
        defaults.set(ScriptOutput.traditional.rawValue, forKey: NaviSettingsKey.script)

        #expect(NaviI18n.loadAppScript(from: defaults, preferredLanguages: ["en-US"]) == .simplified)
        #expect(defaults.string(forKey: NaviSettingsKey.script) == ScriptOutput.traditional.rawValue)
    }

    @Test func appIconModelAndLocalization() throws {
        let suite = "navi.appicon.tests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        #expect(NaviAppIcon.allCases == [.genesis, .seigaiha])
        #expect(NaviAppIcon.load(from: defaults) == .genesis)
        #expect(NaviAppIcon.genesis.alternateIconName == nil)
        #expect(NaviAppIcon.seigaiha.alternateIconName == "AppIconSeigaiha")
        #expect(NaviAppIcon.genesis.previewImageName == "OnboardingAppIcon")
        #expect(NaviAppIcon.seigaiha.previewImageName == "SeigaihaAppIcon")
        #expect(NaviAppIcon(alternateIconName: nil) == .genesis)
        #expect(NaviAppIcon(alternateIconName: "AppIconSeigaiha") == .seigaiha)

        defaults.set(NaviAppIcon.seigaiha.rawValue, forKey: NaviSettingsKey.appIcon)
        #expect(NaviAppIcon.load(from: defaults) == .seigaiha)

        #expect(NaviI18n.text("圖標", script: .traditional) == "圖標")
        #expect(NaviI18n.text("圖標", script: .simplified) == "图标")
        #expect(NaviAppIcon.genesis.title(for: .traditional) == "創世記")
        #expect(NaviAppIcon.genesis.title(for: .simplified) == "创世记")
        #expect(NaviAppIcon.seigaiha.title(for: .traditional) == "青海波")
        #expect(NaviAppIcon.seigaiha.title(for: .simplified) == "青海波")
    }
}
