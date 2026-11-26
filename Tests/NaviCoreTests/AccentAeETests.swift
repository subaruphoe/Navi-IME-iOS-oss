import Testing
@testable import NaviCore
import NaviLexiconData

@MainActor
struct AccentAeETests {
    @Test func syllableRuleIsOneWay() {
        var accent = AccentOptions.middleStyle
        #expect(accent.mergesAeE && AccentOptions.newStyle.mergesAeE)
        func inputs(_ s: String) -> Set<String> {
            Wugniu.acceptableInputs(for: s, distinguishesTsiedoe: false, accent: accent, scheme: .wugniu)
        }
        #expect(inputs("lae").contains("le") && inputs("lae").contains("lae"))
        #expect(!inputs("le").contains("lae"))
        accent.mergesAeE = false
        #expect(inputs("lae") == ["lae"])
    }

    @Test func laiAndLanDistinguishedOnlyWhenOff() throws {
        let url = try #require(NaviLexiconData.databaseURL)
        var o = EngineOptions(); o.allowsMandarinPinyin = false
        let e = try NaviLexiconEngine(databaseURL: url, options: o)
        // 合流（預設）：le 兼出來、蘭；三十照舊 seseq
        #expect(e.candidates(for: "le", limit: 60).contains { $0.text == "蘭" })
        #expect(e.candidates(for: "le", limit: 60).contains { $0.text == "來" })
        #expect(e.candidates(for: "seseq", limit: 10).contains { $0.text == "三十" })
        #expect(e.candidates(for: "lae", limit: 30).contains { $0.text == "蘭" })
        // 顯示讀音合流爲 -e
        #expect(e.candidates(for: "le", limit: 60).first { $0.text == "蘭" }?.reading == "le")
        o.accent.mergesAeE = false
        e.options = o
        #expect(!e.candidates(for: "le", limit: 60).contains { $0.text == "蘭" })
        #expect(e.candidates(for: "le", limit: 60).contains { $0.text == "來" })
        #expect(e.candidates(for: "lae", limit: 30).contains { $0.text == "蘭" })
        #expect(!e.candidates(for: "lae", limit: 30).contains { $0.text == "來" })
        #expect(e.candidates(for: "saeseq", limit: 10).contains { $0.text == "三十" })
        #expect(e.candidates(for: "lae", limit: 30).first { $0.text == "蘭" }?.reading == "lae")
    }
}
