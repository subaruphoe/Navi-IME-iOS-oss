import Foundation
import Testing
@testable import NaviCore
@testable import NaviAppUI
import NaviLexiconData

@MainActor
struct AccentYuYTests {
    @Test func syllableRuleIsOneWayAndPreservesZeroInitialYu() {
        var accent = AccentOptions.middleStyle
        #expect(accent.mergesYuY && AccentOptions.newStyle.mergesYuY)
        func inputs(_ s: String, scheme: RomanizationScheme = .wugniu) -> Set<String> {
            Wugniu.acceptableInputs(for: s, distinguishesTsiedoe: false, accent: accent, scheme: scheme)
        }
        #expect(inputs("syu") == ["syu", "sy"])
        #expect(inputs("tsyu") == ["tsyu", "tsy"])
        #expect(inputs("tshyu") == ["tshyu", "tshy"])
        #expect(inputs("zyu") == ["zyu", "zy"])
        #expect(!inputs("sy").contains("syu"))
        #expect(inputs("yu") == ["yu"])

        accent.mergesYuY = false
        #expect(inputs("syu") == ["syu"])
        #expect(inputs("tsyu") == ["tsyu"])
        #expect(inputs("tshyu") == ["tshyu"])
        #expect(inputs("zyu") == ["zyu"])
        #expect(inputs("syu", scheme: .yahwe) == ["syu"])
        // 錢拼無噝音 -yu（zyu/cyu/syu/shyu 為尖音撮口呼），一律轉寫為 zy/cy/sy/shy
        #expect(inputs("syu", scheme: .qianNairong) == ["sy"])
        #expect(inputs("tsyu", scheme: .qianNairong) == ["zy"])
        #expect(inputs("tshyu", scheme: .qianNairong) == ["cy"])
        #expect(inputs("zyu", scheme: .qianNairong) == ["shy"])
    }

    @Test func siAndShuDistinguishedOnlyWhenOff() throws {
        let url = try #require(NaviLexiconData.databaseURL)
        var o = EngineOptions(); o.allowsMandarinPinyin = false
        let e = try NaviLexiconEngine(databaseURL: url, options: o)

        // 合流（預設）：sy 兼出司、書；讀書、如果照舊 doqsy、zyku，亦接受 doqsyu、zyuku
        #expect(e.candidates(for: "sy", limit: 60).contains { $0.text == "書" })
        #expect(e.candidates(for: "sy", limit: 60).contains { $0.text == "司" })
        #expect(e.candidates(for: "syu", limit: 30).contains { $0.text == "書" })
        #expect(!e.candidates(for: "syu", limit: 30).contains { $0.text == "司" })
        #expect(e.candidates(for: "doqsy", limit: 10).contains { $0.text == "讀書" })
        #expect(e.candidates(for: "zyku", limit: 10).contains { $0.text == "如果" })
        // 顯示讀音合流爲 -y，零聲母 yu（雨）不受影響
        #expect(e.candidates(for: "sy", limit: 60).first { $0.text == "書" }?.reading == "sy")
        #expect(e.candidates(for: "yu", limit: 30).first { $0.text == "雨" }?.reading == "yu")

        // 關閉司書弗分：兩者分立
        o.accent.mergesYuY = false
        e.options = o
        #expect(!e.candidates(for: "sy", limit: 60).contains { $0.text == "書" })
        #expect(e.candidates(for: "sy", limit: 60).contains { $0.text == "司" })
        #expect(e.candidates(for: "syu", limit: 30).contains { $0.text == "書" })
        #expect(!e.candidates(for: "syu", limit: 30).contains { $0.text == "司" })
        #expect(e.candidates(for: "tsyu", limit: 30).contains { $0.text == "主" })
        #expect(!e.candidates(for: "tsy", limit: 60).contains { $0.text == "主" })
        #expect(e.candidates(for: "tsy", limit: 60).contains { $0.text == "豬" })
        #expect(e.candidates(for: "tshyu", limit: 20).contains { $0.text == "處" })
        #expect(e.candidates(for: "zyu", limit: 30).contains { $0.text == "樹" })
        #expect(e.candidates(for: "doqsyu", limit: 10).contains { $0.text == "讀書" })
        #expect(e.candidates(for: "zyuku", limit: 10).contains { $0.text == "如果" })
        #expect(e.candidates(for: "syu", limit: 30).first { $0.text == "書" }?.reading == "syu")
    }

    @Test func qianLocksToggleOnWithoutOverwritingStoredPreference() throws {
        let suite = "navi.qian.yu_y.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        defaults.set(false, forKey: NaviSettingsKey.accentYuY)
        let stored = AccentOptions.load(from: defaults)
        #expect(!stored.mergesYuY)
        #expect(stored.preset == .custom)

        #expect(!AccentOptionPresentation.canEditYuY(scheme: .qianNairong))
        #expect(AccentOptionPresentation.effectiveYuY(scheme: .qianNairong, stored: stored.mergesYuY))
        #expect(AccentOptionPresentation.effectiveOptions(stored, scheme: .qianNairong).preset == .newStyle)

        for scheme in [RomanizationScheme.wugniu, .yahwe] {
            #expect(AccentOptionPresentation.canEditYuY(scheme: scheme))
            #expect(!AccentOptionPresentation.effectiveYuY(scheme: scheme, stored: stored.mergesYuY))
            #expect(AccentOptionPresentation.effectiveYuY(scheme: scheme, stored: true))
            #expect(AccentOptionPresentation.effectiveOptions(stored, scheme: scheme).preset == .custom)
        }
        #expect(!defaults.bool(forKey: NaviSettingsKey.accentYuY))
    }
}
