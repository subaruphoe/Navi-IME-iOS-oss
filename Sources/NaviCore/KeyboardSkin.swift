import Foundation

/// 開源版內建鍵盤皮膚識別碼（`system` 系統原生 Liquid Glass 皮膚與 `tanakh` 塔納赫代表皮膚）。
public enum KeyboardSkinID: String, CaseIterable, Identifiable, Sendable {
    case system
    case tanakh

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .system: "系統原生"
        case .tanakh: "塔納赫"
        }
    }

    public func title(for script: ScriptOutput) -> String {
        NaviI18n.text(title, script: script)
    }

    public var subtitle: String {
        switch self {
        case .system: "跟牢 iOS Liquid Glass，乾淨清爽。"
        case .tanakh: "素雅古卷羊皮紙，配書卷襯線搭朱砂印章。"
        }
    }

    public func subtitle(for script: ScriptOutput) -> String {
        NaviI18n.text(subtitle, script: script)
    }
}

/// 鍵盤皮膚偏好與專案公開連結（開源版無任何內購或付費限制）。
public enum KeyboardSkinPreferences {
    public static let officialWebsiteURL = URL(string: "https://navi.noadiah.com")!
    public static let privacyPolicyURL = URL(string: "https://navi.noadiah.com/privacy")!
    public static let termsOfUseURL = URL(string: "https://navi.noadiah.com/terms")!

    public static func activeSkin(
        from defaults: UserDefaults = NaviSettingsStore.defaults
    ) -> KeyboardSkinID {
        guard let raw = defaults.string(forKey: NaviSettingsKey.keyboardSkin),
              let skin = KeyboardSkinID(rawValue: raw) else {
            return .system
        }
        return skin
    }
}
