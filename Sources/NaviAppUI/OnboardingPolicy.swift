import Foundation
import NaviCore

/// 將既有安裝引導與此版拼音介紹分開版本化，避免更新時重做安裝步驟。
enum OnboardingRoute: Equatable {
    case full
    case romanizationUpdate
    case main

    static func resolve(completedVersion: Int, legacyCompleted: Bool, romanizationVersion: Int, forceFull: Bool = false) -> Self {
        if forceFull { return .full }
        let completed = completedVersion >= NaviSettingsKey.currentOnboardingVersion || legacyCompleted
        guard completed else { return .full }
        return romanizationVersion >= NaviSettingsKey.currentRomanizationIntroVersion ? .main : .romanizationUpdate
    }
}

enum OnboardingPreferences {
    private static let accentKeys = [
        NaviSettingsKey.accentIeI, NaviSettingsKey.accentAehAh, NaviSettingsKey.accentAonAn,
        NaviSettingsKey.accentIuhIoh, NaviSettingsKey.accentIaqIq, NaviSettingsKey.accentAhEh, NaviSettingsKey.accentZhiJi,
        NaviSettingsKey.accentUoeOe, NaviSettingsKey.accentUeqOq, NaviSettingsKey.accentZaonLaon,
        NaviSettingsKey.accentZiaYa, NaviSettingsKey.accentSuzhouOeE, NaviSettingsKey.accentNingboOeE, NaviSettingsKey.accentLabialVW,
        NaviSettingsKey.accentAeE, NaviSettingsKey.accentYuY,
    ]

    static func hasPreviouslyUsedApp(defaults: UserDefaults) -> Bool {
        defaults.integer(forKey: NaviSettingsKey.onboardingCompletedVersion) > 0
            || defaults.bool(forKey: NaviSettingsKey.hasCompletedOnboarding)
            || defaults.bool(forKey: "navi.keyboardHasAppeared")
            || defaults.integer(forKey: NaviSettingsKey.romanizationIntroCompletedVersion) > 0
            || [NaviSettingsKey.scheme, NaviSettingsKey.distinguishesTsiedoe, NaviSettingsKey.fuzzyMatching]
                .contains(where: { defaults.object(forKey: $0) != nil })
            || accentKeys.contains(where: { defaults.object(forKey: $0) != nil })
    }

    /// 僅新用戶且完全未設定口音時初始化中派；舊用戶的隱式新派預設也不覆寫。
    static func prepare(defaults: UserDefaults, hasPreviouslyUsedApp: Bool) {
        if defaults.object(forKey: NaviSettingsKey.distinguishesTsiedoe) == nil,
           defaults.object(forKey: NaviSettingsKey.fuzzyMatching) != nil {
            defaults.set(!defaults.bool(forKey: NaviSettingsKey.fuzzyMatching), forKey: NaviSettingsKey.distinguishesTsiedoe)
        }
        guard !hasPreviouslyUsedApp, !accentKeys.contains(where: { defaults.object(forKey: $0) != nil }) else { return }
        _ = applyPreset(.middleStyle, defaults: defaults)
    }

    /// 與設定頁相同：只更新口音預設欄位，保留連讀與蘇州口音等獨立選項。
    @discardableResult
    static func applyPreset(_ preset: AccentPreset, defaults: UserDefaults) -> AccentOptions {
        var options = AccentOptions.load(from: defaults)
        guard preset != .custom else { return options }
        options.apply(preset)
        for (key, value) in [
            (NaviSettingsKey.accentIeI, options.mergesIeI),
            (NaviSettingsKey.accentAehAh, options.mergesAehAh),
            (NaviSettingsKey.accentAonAn, options.mergesAonAn),
            (NaviSettingsKey.accentIuhIoh, options.mergesIuhIoh),
            (NaviSettingsKey.accentIaqIq, options.mergesIaqIq),
            (NaviSettingsKey.accentAhEh, options.mergesAhEh),
            (NaviSettingsKey.accentZhiJi, options.mergesZhiJi),
            (NaviSettingsKey.accentUoeOe, options.mergesUoeOe),
            (NaviSettingsKey.accentAeE, options.mergesAeE),
            (NaviSettingsKey.accentYuY, options.mergesYuY),
        ] { defaults.set(value, forKey: key) }
        return options
    }
}
