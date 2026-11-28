import Foundation
import NaviCore

/// 離線提取自 iOS 系統原生 Emoji 分類、排列次序與膚色變體的靜態目錄（零私有 API 調用）。
public enum EmojiCategoryID: String, CaseIterable, Identifiable, Sendable {
    case recents = "recents"
    case people = "people"
    case nature = "nature"
    case foodAndDrink = "foodanddrink"
    case activity = "activity"
    case travelAndPlaces = "travelandplaces"
    case objects = "objects"
    case symbols = "symbols"
    case flags = "flags"

    public var id: String { rawValue }

    public var titleKey: String {
        switch self {
        case .recents: "常用"
        case .people: "笑面孔搭人"
        case .nature: "動物搭自然"
        case .foodAndDrink: "喫食搭茶水"
        case .activity: "活動"
        case .travelAndPlaces: "出行搭地方"
        case .objects: "物事"
        case .symbols: "符號"
        case .flags: "旗幟"
        }
    }

    public var symbolName: String {
        switch self {
        case .recents: "clock"
        case .people: "face.smiling"
        case .nature: "teddybear"
        case .foodAndDrink: "fork.knife"
        case .activity: "soccerball"
        case .travelAndPlaces: "car"
        case .objects: "lightbulb"
        case .symbols: "number.circle"
        case .flags: "flag"
        }
    }
}

public final class EmojiCatalog: @unchecked Sendable {
    public static let shared = EmojiCatalog()

    private struct RawCatalog: Decodable {
        struct RawCategory: Decodable {
            let id: String
            let emojis: [String]
        }
        let prepopulated: [String]
        let categories: [RawCategory]
        let skinTones: [String: [String]]
    }

    private static let recentsDefaultsKey = "navi.emoji.recents.v1"
    private static let skinToneDefaultsKey = "navi.emoji.skinTones.v1"
    private static let maxRecentCount = 30

    public let prepopulated: [String]
    private let emojisByCategory: [EmojiCategoryID: [String]]
    private let skinToneVariantsByBase: [String: [String]]
    private let lock = NSLock()
    private var cachedRecents: [String]
    private var cachedSkinPreferences: [String: String]

    private init() {
        var loadedPrepopulated: [String] = ["😂", "❤️", "😍", "👍", "😊", "😭", "🙏", "🎉", "🔥", "🥰"]
        var loadedCategories: [EmojiCategoryID: [String]] = [:]
        var loadedSkinTones: [String: [String]] = [:]

        if let url = Bundle.module.url(forResource: "emoji_catalog", withExtension: "json"),
           let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode(RawCatalog.self, from: data) {
            if !decoded.prepopulated.isEmpty {
                loadedPrepopulated = decoded.prepopulated
            }
            for cat in decoded.categories {
                if let catID = EmojiCategoryID(rawValue: cat.id) {
                    loadedCategories[catID] = cat.emojis
                }
            }
            loadedSkinTones = decoded.skinTones
        }

        self.prepopulated = loadedPrepopulated
        self.emojisByCategory = loadedCategories
        self.skinToneVariantsByBase = loadedSkinTones

        let defaults = NaviSettingsStore.defaults
        if let saved = defaults.stringArray(forKey: Self.recentsDefaultsKey), !saved.isEmpty {
            self.cachedRecents = Array(saved.prefix(Self.maxRecentCount))
        } else {
            self.cachedRecents = Array(loadedPrepopulated.prefix(Self.maxRecentCount))
        }
        if let skinDict = defaults.dictionary(forKey: Self.skinToneDefaultsKey) as? [String: String] {
            self.cachedSkinPreferences = skinDict
        } else {
            self.cachedSkinPreferences = [:]
        }
    }

    public func emojis(for category: EmojiCategoryID) -> [String] {
        if category == .recents {
            return lock.withLock { cachedRecents }
        }
        return emojisByCategory[category] ?? []
    }

    /// 回傳指定基礎 Emoji 應顯示的字形（若用戶曾長按揀過膚色則回傳記憶膚色）。
    public func resolvedEmoji(for base: String) -> String {
        lock.withLock {
            cachedSkinPreferences[base] ?? base
        }
    }

    /// 若該基礎 Emoji 支援膚色選擇，回傳 `[黃色預設] + 5 種膚色`；否則回傳空陣列。
    public func skinToneChoices(for base: String) -> [String] {
        guard let variants = skinToneVariantsByBase[base], !variants.isEmpty else { return [] }
        return [base] + variants
    }

    public func recordUsedEmoji(_ emoji: String, base: String? = nil) {
        guard !emoji.isEmpty else { return }
        let snapshot: (recents: [String], skins: [String: String]?) = lock.withLock {
            var next = cachedRecents.filter { $0 != emoji }
            next.insert(emoji, at: 0)
            if next.count > Self.maxRecentCount {
                next = Array(next.prefix(Self.maxRecentCount))
            }
            cachedRecents = next

            var updatedSkins: [String: String]?
            if let base, skinToneVariantsByBase[base] != nil {
                if emoji == base {
                    if cachedSkinPreferences.removeValue(forKey: base) != nil {
                        updatedSkins = cachedSkinPreferences
                    }
                } else if cachedSkinPreferences[base] != emoji {
                    cachedSkinPreferences[base] = emoji
                    updatedSkins = cachedSkinPreferences
                }
            }
            return (next, updatedSkins)
        }

        let defaults = NaviSettingsStore.defaults
        defaults.set(snapshot.recents, forKey: Self.recentsDefaultsKey)
        if let skins = snapshot.skins {
            defaults.set(skins, forKey: Self.skinToneDefaultsKey)
        }
    }
}
