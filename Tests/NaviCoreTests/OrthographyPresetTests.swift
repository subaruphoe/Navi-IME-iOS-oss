import Testing
@testable import NaviCore
import NaviLexiconData

struct OrthographyPresetTests {
    let groups = NaviLexiconData.databaseURL.map(FunctionWordGroup.load(databaseURL:)) ?? []

    @Test func presetValuesExistInLexicon() {
        #expect(!groups.isEmpty)
        let ids = Set(groups.map(\.id))
        for preset in [OrthographyPreset.common, .dictionary, .missionary] {
            for (tag, value) in preset.overrides {
                #expect(ids.contains(tag), "\(preset) \(tag)")
                #expect(groups.first { $0.id == tag }?.variants.contains(value) == true, "\(preset) \(tag)=\(value)")
            }
        }
    }

    @Test func dictionaryUsesLaeqSeriesAndRestMatchesDefaults() {
        let dict = OrthographyPreset.dictionary.selections(for: groups)
        #expect(dict["{leq/laq}"] == "辣" && dict["{leq he}"] == "辣海" && dict["{leq ke}"] == "辣蓋")
        #expect(dict["{leq laq}"] == "辣辣" && dict["{leq laon}"] == "辣浪")
        #expect(dict["{laon}（上面）"] == "浪" && dict["{geq}"] == "搿" && dict["{e}"] == "哀" && dict["{gha li}"] == "阿里" && dict["{taeq}"] == "搭")
        #expect(dict["{veq}"] == "勿" && dict["{yi}"] == "伊" && dict["{peq}"] == "撥")
        let common = OrthographyPreset.common.selections(for: groups)
        #expect(common["{gha li}"] == "何裏")
        for g in groups where OrthographyPreset.dictionary.overrides[g.id] == nil && OrthographyPreset.common.overrides[g.id] == nil {
            #expect(dict[g.id] == common[g.id], "\(g.id)")
        }
    }

    @Test func missionaryUsesLaqAndLaonSeries() {
        let m = OrthographyPreset.missionary.selections(for: groups)
        #expect(m["{leq/laq}"] == "垃" && m["{leq he}"] == "垃壗" && m["{leq ke}"] == "垃垓")
        #expect(m["{leq laq}"] == "垃拉" && m["{leq laon}"] == "垃埌")
        #expect(m["{laon}（上面）"] == "埌" && m["{geq}"] == "搿" && m["{e}"] == "哀" && m["{gha li}"] == "阿里" && m["{taeq}"] == "墶")
        #expect(m["{va}"] == "否" && m["{veq}"] == "勿" && m["{yi}"] == "伊" && m["{peq}"] == "撥")
        #expect(OrthographyPreset.missionary.title(for: .traditional) == "傳教士")
        #expect(OrthographyPreset.missionary.title(for: .simplified) == "传教士")
    }

    @Test func matchingDetectsPresetsAndCustom() {
        #expect(OrthographyPreset.matching(OrthographyPreset.common.overrides, groups: groups) == .common)
        #expect(OrthographyPreset.matching(OrthographyPreset.dictionary.selections(for: groups), groups: groups) == .dictionary)
        #expect(OrthographyPreset.matching(OrthographyPreset.missionary.selections(for: groups), groups: groups) == .missionary)
        var tweaked = OrthographyPreset.common.overrides
        tweaked["{veq}"] = "勿"
        #expect(OrthographyPreset.matching(tweaked, groups: groups) == .custom)
        #expect(OrthographyPreset.matching([:], groups: groups) == .custom)
    }
}

struct RenamedTagLabelTests {
    @Test func taeqShowsAsTaqWhenAehAhMerged() {
        var accent = AccentOptions.middleStyle
        #expect(Wugniu.displayReading("taeq", distinguishesTsiedoe: false, accent: accent, scheme: .wugniu) == "taq")
        accent.mergesAehAh = false
        #expect(Wugniu.displayReading("taeq", distinguishesTsiedoe: false, accent: accent, scheme: .wugniu) == "taeq")
        #expect(FunctionWordGroup.renamedTags == ["{taq}": "{taeq}", "{vaq}": "{va}"])
    }
}
