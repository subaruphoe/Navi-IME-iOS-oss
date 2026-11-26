import Foundation
import Testing
@testable import NaviCore
import NaviLexiconData

@MainActor
struct AccentIaqIqTests {
    @Test func iaqCanBeTypedAsIqOnlyWhenEnabled() throws {
        for distinguishes in [false, true] {
            for scheme in RomanizationScheme.allCases {
                var accent = AccentOptions.middleStyle
                let original = Wugniu.acceptableInputs(for: "ciaq", distinguishesTsiedoe: distinguishes, accent: accent, scheme: scheme)
                let canonical = switch scheme {
                case .wugniu: "ciaq"
                case .yahwe: "ciah"
                case .qianNairong: "jiak"
                }
                let alias = switch scheme {
                case .wugniu: "ciq"
                case .yahwe: "cih"
                case .qianNairong: "jik"
                }
                #expect(original.contains(canonical))
                // 錢拼亦區分約一：關閉時 -iak 不接受 -ik
                #expect(!original.contains(alias), "\(scheme) \(original)")
                accent.mergesIaqIq = true
                let merged = Wugniu.acceptableInputs(for: "ciaq", distinguishesTsiedoe: distinguishes, accent: accent, scheme: scheme)
                #expect(merged.contains(canonical) && merged.contains(alias), "\(scheme) \(merged)")
                let reverse = Wugniu.acceptableInputs(for: "ciq", distinguishesTsiedoe: distinguishes, accent: accent, scheme: scheme)
                #expect(!reverse.contains(canonical), "不應反向將 -iq 增加 -iaq 輸入")
            }
        }
    }

    @Test func keyboardFindsJiaoWithIqWhenEnabled() throws {
        let url = try #require(NaviLexiconData.databaseURL)
        var options = EngineOptions()
        options.allowsMandarinPinyin = false
        options.accent = .middleStyle
        let engine = try NaviLexiconEngine(databaseURL: url, options: options)
        for scheme in RomanizationScheme.allCases {
            options.scheme = scheme
            for separates in [false, true] {
                options.distinguishesTsiedoe = separates
                let alias = switch scheme { case .wugniu: "ciq"; case .yahwe: "cih"; case .qianNairong: "jik" }
                let canonical = switch scheme { case .wugniu: "ciaq"; case .yahwe: "ciah"; case .qianNairong: "jiak" }
                options.accent.mergesIaqIq = false
                engine.options = options
                #expect(!engine.candidates(for: alias, limit: 300).contains { $0.text == "腳" && $0.matchedInput == alias }, "\(scheme) 關閉時不應以 \(alias) 出腳")
                #expect(engine.candidates(for: canonical, limit: 300).contains { $0.text == "腳" }, "\(scheme) \(canonical)")
                #expect(engine.candidates(for: alias, limit: 300).contains { $0.text == "急" || $0.text == "級" }, "\(scheme) \(alias) 仍出 -iq 本字")
                options.accent.mergesIaqIq = true
                engine.options = options
                #expect(engine.candidates(for: alias, limit: 300).contains { $0.text == "腳" && $0.matchedInput == alias }, "\(scheme) \(alias)")
            }
        }
    }

    @Test func presetsAndExistingValuesArePreserved() throws {
        #expect(AccentOptions.newStyle.mergesIaqIq && AccentOptions.newStyle.mergesAonAn)
        #expect(!AccentOptions.middleStyle.mergesIaqIq && !AccentOptions.middleStyle.mergesAonAn)
        let suite = "navi.accent.iaq.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(AccentOptions.load(from: defaults).mergesIaqIq)
        for key in [NaviSettingsKey.accentIuhIoh, NaviSettingsKey.accentAhEh, NaviSettingsKey.accentZhiJi, NaviSettingsKey.accentUoeOe] {
            defaults.set(false, forKey: key)
        }
        defaults.set(true, forKey: NaviSettingsKey.accentAonAn)
        let oldMiddle = AccentOptions.load(from: defaults)
        #expect(!oldMiddle.mergesIaqIq)
        #expect(oldMiddle.mergesAonAn) // 保留舊用戶的明確設定，不偷改。
        #expect(oldMiddle.preset == .custom)
        defaults.set(true, forKey: NaviSettingsKey.accentIaqIq)
        #expect(AccentOptions.load(from: defaults).mergesIaqIq)
        var middle = oldMiddle
        middle.apply(.middleStyle)
        #expect(!middle.mergesAonAn && !middle.mergesIaqIq && middle.preset == .middleStyle)
    }
}
