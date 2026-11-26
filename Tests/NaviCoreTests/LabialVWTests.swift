import Testing
@testable import NaviCore
import NaviLexiconData

@MainActor
struct LabialVWTests {
    @Test func syllableRulesAreConditionalAndOneWayForVi() {
        var accent = AccentOptions.middleStyle
        func inputs(_ s: String) -> Set<String> {
            Wugniu.acceptableInputs(for: s, distinguishesTsiedoe: false, accent: accent, scheme: .wugniu)
        }
        // 關閉時互不相通
        #expect(!inputs("vu").contains("wu") && !inputs("wu").contains("vu") && !inputs("vi").contains("we"))
        accent.labialVW = true
        #expect(inputs("vu").contains("wu"))
        #expect(inputs("wu").contains("vu"))
        #expect(inputs("vi").contains("we"))
        // we 詞條不反向接受 vi；其他 v-／w- 音節不變
        #expect(!inputs("we").contains("vi"))
        for (src, other) in [("ve", "we"), ("van", "wan"), ("vaon", "waon"), ("wa", "va"), ("wan", "van")] {
            #expect(!inputs(src).contains(other), "\(src)")
        }
    }

    @Test func keyboardFindsWordsAndKeepsWiBehaviour() throws {
        let url = try #require(NaviLexiconData.databaseURL)
        var options = EngineOptions()
        options.allowsMandarinPinyin = false
        let engine = try NaviLexiconEngine(databaseURL: url, options: options)
        let wiBefore = engine.candidates(for: "wi", limit: 20).map(\.text)
        #expect(!engine.candidates(for: "we", limit: 60).contains { $0.text == "維" })
        options.accent.labialVW = true
        engine.options = options
        #expect(engine.candidates(for: "wu", limit: 60).contains { $0.text == "舞" })
        #expect(engine.candidates(for: "vu", limit: 60).contains { $0.text == "吳" })
        #expect(engine.candidates(for: "we", limit: 60).contains { $0.text == "維" })
        #expect(engine.candidates(for: "wi", limit: 20).map(\.text) == wiBefore)
    }

    @Test func optionIsIndependentOfPresets() {
        var accent = AccentOptions.newStyle
        accent.labialVW = true
        #expect(accent.preset == .newStyle)
        accent.apply(.middleStyle)
        #expect(accent.labialVW)
    }
}
