import Foundation
import Testing
@testable import NaviCore
import NaviLexiconData

@MainActor
struct NingboAccentTests {
    @Test func aliasesAreRestrictedToRequestedInitialsAndDirectional() {
        for scheme in RomanizationScheme.allCases {
            for distinguishes in [false, true] {
                var accent = AccentOptions.middleStyle
                for initial in ["tsh", "ts", "s", "z"] {
                    let base = initial + "oe"
                    let alias = initial + "e"
                    let canonical = Wugniu.displayReading(base, distinguishesTsiedoe: distinguishes, accent: accent, scheme: scheme)
                    let convertedAlias = Wugniu.displayReading(alias, distinguishesTsiedoe: distinguishes, accent: accent, scheme: scheme)
                    let without = Wugniu.acceptableInputs(for: base, distinguishesTsiedoe: distinguishes, accent: accent, scheme: scheme)
                    #expect(without.contains(canonical), "\(scheme) \(base)")
                    #expect(!without.contains(convertedAlias), "\(scheme) \(base) \(without)")
                    accent.suzhouOeE = true
                    let with = Wugniu.acceptableInputs(for: base, distinguishesTsiedoe: distinguishes, accent: accent, scheme: scheme)
                    #expect(with.contains(canonical) && with.contains(convertedAlias), "\(scheme) \(base) \(with)")
                    let reversed = Wugniu.acceptableInputs(for: alias, distinguishesTsiedoe: distinguishes, accent: accent, scheme: scheme)
                    #expect(!reversed.contains(canonical), "\(scheme) \(alias) \(reversed)")
                    accent.suzhouOeE = false
                }
                accent.suzhouOeE = true
                for base in ["koe", "khoe", "goe", "loe", "oe", "uoe", "tshuoe", "soen"] {
                    let input = Wugniu.displayReading(base, distinguishesTsiedoe: distinguishes, accent: accent, scheme: scheme)
                    let forms = Wugniu.acceptableInputs(for: base, distinguishesTsiedoe: distinguishes, accent: accent, scheme: scheme)
                    #expect(forms.contains(input), "\(scheme) \(base)")
                    let rawAlias = base.hasSuffix("oe") ? String(base.dropLast(2)) + "e" : base.replacingOccurrences(of: "oe", with: "e")
                    let convertedAlias = Wugniu.displayReading(rawAlias, distinguishesTsiedoe: distinguishes, accent: accent, scheme: scheme)
                    #expect(!forms.contains(convertedAlias), "\(scheme) \(base) \(forms)")
                }
            }
        }
    }

    @Test func suzhouOeEGatesStrictlyToSuwuDivergentCharactersAndRemovesSuwuPollution() throws {
        let url = try #require(NaviLexiconData.databaseURL)
        var options = EngineOptions()
        options.allowsMandarinPinyin = false
        options.enhancedTypoCorrection = false
        options.accent = .middleStyle
        let engine = try NaviLexiconEngine(databaseURL: url, options: options)

        // 移除 suwu 後，「居」不再有蘇州讀音 ke；關閉蘇州口音時，「歲」「最」「脆」不接受 -e
        #expect(!engine.candidates(for: "ke", limit: 300).contains { $0.text == "居" })
        #expect(!engine.candidates(for: "se", limit: 300).contains { $0.text == "歲" })
        #expect(!engine.candidates(for: "tse", limit: 300).contains { $0.text == "最" })
        #expect(!engine.candidates(for: "tshe", limit: 300).contains { $0.text == "脆" })

        for scheme in RomanizationScheme.allCases {
            options.scheme = scheme
            for distinguishes in [false, true] {
                options.distinguishesTsiedoe = distinguishes
                let seInput = Wugniu.displayReading("se", distinguishesTsiedoe: distinguishes, accent: options.accent, scheme: scheme)
                let tseInput = Wugniu.displayReading("tse", distinguishesTsiedoe: distinguishes, accent: options.accent, scheme: scheme)
                let tsheInput = Wugniu.displayReading("tshe", distinguishesTsiedoe: distinguishes, accent: options.accent, scheme: scheme)

                options.accent.suzhouOeE = false
                engine.options = options
                #expect(!engine.candidates(for: seInput, limit: 300).contains { $0.text == "歲" })
                #expect(!engine.candidates(for: tseInput, limit: 300).contains { $0.text == "最" })

                options.accent.suzhouOeE = true
                engine.options = options
                // 具蘇滬 oe-e 分歧的字（「歲」「最」「脆」「幾歲」）在開啟蘇州口音時允許用 -e 輸入
                #expect(engine.candidates(for: seInput, limit: 300).contains { $0.text == "歲" && $0.matchedInput == seInput }, "\(scheme) \(seInput)")
                #expect(engine.candidates(for: tseInput, limit: 300).contains { $0.text == "最" && $0.matchedInput == tseInput }, "\(scheme) \(tseInput)")
                #expect(engine.candidates(for: tsheInput, limit: 300).contains { $0.text == "脆" && $0.matchedInput == tsheInput }, "\(scheme) \(tsheInput)")

                // 山攝等無蘇滬 oe-e 分歧的字（「算」「酸」「鑽」）絕不誤併入 -e
                #expect(!engine.candidates(for: seInput, limit: 300).contains { $0.text == "算" || $0.text == "酸" }, "\(scheme) \(seInput)")
                #expect(!engine.candidates(for: tseInput, limit: 300).contains { $0.text == "鑽" }, "\(scheme) \(tseInput)")
            }
        }
        options.scheme = .wugniu
        options.distinguishesTsiedoe = false
        options.accent.suzhouOeE = true
        engine.options = options
        #expect(engine.candidates(for: "cise", limit: 120).contains { $0.text == "幾歲" })
    }

    @Test func defaultsAndPresetsPreserveSuzhouOptionAndMigrateLegacyKey() throws {
        let suite = "navi.suzhou.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(!AccentOptions.load(from: defaults).suzhouOeE)

        // 舊寧波口音鍵自動遷移至蘇州口音
        defaults.set(true, forKey: NaviSettingsKey.accentNingboOeE)
        var migrated = AccentOptions.load(from: defaults)
        #expect(migrated.suzhouOeE && migrated.preset == .newStyle)
        migrated.apply(.middleStyle)
        #expect(migrated.suzhouOeE && migrated.preset == .middleStyle)

        // 新鍵優先於舊鍵
        defaults.set(false, forKey: NaviSettingsKey.accentSuzhouOeE)
        #expect(!AccentOptions.load(from: defaults).suzhouOeE)
    }
}
