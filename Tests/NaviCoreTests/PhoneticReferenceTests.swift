import Testing
import NaviCore
@testable import NaviAppUI

struct PhoneticReferenceTests {
    @Test func baseTablesPreserveOrderWithoutLegacyOu() throws {
        let consonants = PhoneticReference.consonants
        #expect(consonants.count == 28)
        #expect(consonants.map(\.wugniu) == ["p", "ph", "b", "m", "f", "v", "t", "th", "d", "n", "gn", "l", "lh", "ts", "tsh", "s", "z", "c", "ch", "j", "sh", "zh", "k", "kh", "g", "ng", "h", "gh / w / y"])
        #expect(consonants[10].spelling(for: .yahwe) == "ny")
        #expect(consonants[10].spelling(for: .qianNairong) == "nh")
        #expect(consonants[12].wugniu == "lh")
        #expect(consonants[12].spelling(for: .yahwe) == "lh")
        #expect(consonants[12].examples(for: .traditional) == "了拉")
        #expect(consonants[12].examples(for: .simplified) == "了拉")
        #expect(consonants[21].spelling(for: .qianNairong) == "xh")
        #expect(consonants[21].examples(for: .traditional) == "謝牆")
        #expect(consonants[21].examples(for: .simplified) == "谢墙")
        #expect(consonants.last?.spelling(for: .qianNairong) == "hh / wh / yh")

        let vowels = PhoneticReference.vowels
        #expect(vowels.count == 53)
        #expect(!vowels.contains { $0.wugniu == "ou" })
        #expect(vowels.map(\.wugniu) == [
            "a", "ua", "ia", "o", "io", "y", "yu", "i", "u", "iu",
            "e", "ue", "ae", "uae", "iae",
            "au", "iau", "eu", "ieu", "ie", "oe", "uoe", "ioe",
            "an", "uan", "ian", "aon", "uaon", "iaon", "on", "ion",
            "en", "uen", "in", "iun",
            "aeq", "uaeq", "iaeq", "aq", "uaq", "iaq", "eq", "ueq", "iq", "iuq", "oq", "ioq",
            "er", "m", "mh", "n", "nh", "ng",
        ])
        let mh = try #require(vowels.first { $0.wugniu == "mh" })
        #expect(mh.spelling(for: .yahwe) == "mh")
        #expect(mh.examples(for: .traditional) == "姆")
        #expect(mh.examples(for: .simplified) == "姆")
        let nh = try #require(vowels.first { $0.wugniu == "nh" })
        #expect(nh.spelling(for: .yahwe) == "nh")
        #expect(nh.examples(for: .traditional) == "嗯")
        #expect(nh.examples(for: .simplified) == "嗯")
        let ie = try #require(vowels.first { $0.wugniu == "ie" })
        #expect(ie.spelling(for: .qianNairong) == "ie")
        let iun = try #require(vowels.first { $0.wugniu == "iun" })
        #expect(iun.spelling(for: .yahwe) == "iu(i)n")
        #expect(iun.spelling(for: .qianNairong) == "(y)un")
        let iuq = try #require(vowels.first { $0.wugniu == "iuq" })
        #expect(iuq.spelling(for: .qianNairong) == "yuik")
        let uaq = try #require(vowels.first { $0.wugniu == "uaq" })
        #expect(uaq.examples(for: .traditional) == "呱")
        #expect(uaq.examples(for: .simplified) == "呱")
    }

    @Test func consonantsFollowTsiedoeZhiJiAndAffricateShorthand() throws {
        // 中派、不分尖團、無簡打：學堂／協會保留 lh 與 zh（28 條），例字維持「居尖」「曲青」；錢拼隱藏 lh（27 條）
        let middle = PhoneticReference.consonants(
            scheme: .wugniu, distinguishesTsiedoe: false, affricateShorthand: false, accent: .middleStyle
        )
        #expect(middle.count == 28)
        #expect(middle.contains { $0.wugniu == "lh" && $0.examples(for: .traditional) == "了拉" })
        #expect(middle.contains { $0.wugniu == "zh" })
        #expect(middle.first { $0.wugniu == "c" }?.examples(for: .traditional) == "居尖")
        #expect(middle.first { $0.wugniu == "ch" }?.examples(for: .traditional) == "曲青")

        let middleQian = PhoneticReference.consonants(
            scheme: .qianNairong, distinguishesTsiedoe: false, affricateShorthand: false, accent: .middleStyle
        )
        #expect(middleQian.count == 27)
        #expect(!middleQian.contains { $0.wugniu == "lh" })
        #expect(middleQian.contains { $0.spelling(for: .qianNairong) == "xh" })

        // 開分尖團：隱藏 zh／xh，c／ch 例字換為純團音字
        for scheme in RomanizationScheme.allCases {
            let sharp = PhoneticReference.consonants(
                scheme: scheme, distinguishesTsiedoe: true, affricateShorthand: false, accent: .middleStyle
            )
            #expect(sharp.count == (scheme == .qianNairong ? 26 : 27))
            #expect(!sharp.contains { $0.wugniu == "zh" })
            #expect(sharp.contains { $0.wugniu == "lh" } == (scheme != .qianNairong))
            #expect(sharp.first { $0.wugniu == "c" }?.examples(for: .traditional) == "居雞")
            #expect(sharp.first { $0.wugniu == "c" }?.examples(for: .simplified) == "居鸡")
            #expect(sharp.first { $0.wugniu == "ch" }?.examples(for: .traditional) == "曲氣")
            #expect(sharp.first { $0.wugniu == "ch" }?.examples(for: .simplified) == "曲气")
        }

        // 新派（齊其弗分開）：即使未開分尖團亦隱藏 zh／xh
        let newStyle = PhoneticReference.consonants(
            scheme: .wugniu, distinguishesTsiedoe: false, affricateShorthand: false, accent: .newStyle
        )
        #expect(newStyle.count == 27)
        #expect(!newStyle.contains { $0.wugniu == "zh" })

        // 擦音簡打（學堂／協會）：ts -> tz、tsh -> ts、隱藏 zh；錢拼不受簡打影響且隱藏 lh
        for scheme in [RomanizationScheme.wugniu, .yahwe] {
            let shorthand = PhoneticReference.consonants(
                scheme: scheme, distinguishesTsiedoe: false, affricateShorthand: true, accent: .middleStyle
            )
            #expect(shorthand.count == 27)
            #expect(!shorthand.contains { $0.wugniu == "zh" })
            #expect(shorthand.contains { $0.wugniu == "lh" })
            let spellings = shorthand.map { $0.spelling(for: scheme) }
            #expect(spellings.contains("tz"))
            #expect(spellings.contains("ts"))
            #expect(!spellings.contains("tsh"))
        }
        let qianWithShorthandFlag = PhoneticReference.consonants(
            scheme: .qianNairong, distinguishesTsiedoe: false, affricateShorthand: true, accent: .middleStyle
        )
        #expect(qianWithShorthandFlag.count == 27)
        #expect(!qianWithShorthandFlag.contains { $0.wugniu == "lh" })
        #expect(qianWithShorthandFlag.contains { $0.spelling(for: .qianNairong) == "xh" })
        #expect(qianWithShorthandFlag.contains { $0.spelling(for: .qianNairong) == "z" })
        #expect(qianWithShorthandFlag.contains { $0.spelling(for: .qianNairong) == "c" })
    }

    @Test func vowelsFollowAccentMergersAndScheme() {
        let allUnmerged = AccentOptions(
            mergesIeI: false,
            mergesAehAh: false,
            mergesAonAn: false,
            mergesIuhIoh: false,
            mergesIaqIq: false,
            mergesAhEh: false,
            mergesZhiJi: false,
            mergesUoeOe: false,
            mergesAeE: false,
            mergesYuY: false,
            mergesUeqOq: false
        )

        // 全區分：學堂／協會 53 條全顯（含 mh 姆、nh 嗯）；錢拼隱藏 yu、aeq/uaeq/iaeq、mh/nh 共 47 條，且 ie 顯示為 ie
        let fullWugniu = PhoneticReference.vowels(scheme: .wugniu, accent: allUnmerged)
        #expect(fullWugniu.count == 53)
        #expect(fullWugniu.contains { $0.wugniu == "mh" && $0.examples(for: .traditional) == "姆" })
        #expect(fullWugniu.contains { $0.wugniu == "nh" && $0.examples(for: .traditional) == "嗯" })
        let fullYahwe = PhoneticReference.vowels(scheme: .yahwe, accent: allUnmerged)
        #expect(fullYahwe.count == 53)
        #expect(fullYahwe.contains { $0.spelling(for: .yahwe) == "mh" })
        #expect(fullYahwe.contains { $0.spelling(for: .yahwe) == "nh" })
        let fullQian = PhoneticReference.vowels(scheme: .qianNairong, accent: allUnmerged)
        #expect(fullQian.count == 47)
        #expect(!fullQian.contains { ["yu", "aeq", "uaeq", "iaeq", "mh", "nh"].contains($0.wugniu) })
        #expect(fullQian.contains { $0.wugniu == "ie" && $0.spelling(for: .qianNairong) == "ie" })

        // 中派預設（衣煙、八百、來蘭、司書合流）：隱藏 ie, yu, ae/uae/iae, aeq/uaeq/iaeq -> 45 條
        let middleVowels = PhoneticReference.vowels(scheme: .wugniu, accent: .middleStyle).map(\.wugniu)
        #expect(middleVowels.count == 45)
        #expect(!middleVowels.contains("ie") && !middleVowels.contains("yu"))
        #expect(!middleVowels.contains("ae") && !middleVowels.contains("uae") && !middleVowels.contains("iae"))
        #expect(!middleVowels.contains("aeq") && !middleVowels.contains("uaeq") && !middleVowels.contains("iaeq"))
        #expect(middleVowels.contains("mh") && middleVowels.contains("nh"))
        #expect(middleVowels.contains("uoe"))
        #expect(middleVowels.contains("an") && middleVowels.contains("aon"))
        #expect(middleVowels.contains("iaq") && middleVowels.contains("iq"))
        #expect(middleVowels.contains("aq") && middleVowels.contains("uaq") && middleVowels.contains("eq") && middleVowels.contains("ueq"))
        #expect(middleVowels.contains("iuq") && middleVowels.contains("ioq"))

        // 新派預設：留 aon/uaon/iaon、ioq、aq/uaq、oe、iq；隱藏 an/uan/ian、iuq、eq/ueq、uoe、iaq -> 37 條
        let newVowels = PhoneticReference.vowels(scheme: .wugniu, accent: .newStyle).map(\.wugniu)
        #expect(newVowels.count == 37)
        #expect(newVowels.contains("aon") && newVowels.contains("uaon") && newVowels.contains("iaon"))
        #expect(!newVowels.contains("an") && !newVowels.contains("uan") && !newVowels.contains("ian"))
        #expect(newVowels.contains("ioq") && !newVowels.contains("iuq"))
        #expect(newVowels.contains("aq") && newVowels.contains("uaq"))
        #expect(!newVowels.contains("eq") && !newVowels.contains("ueq"))
        #expect(newVowels.contains("oe") && !newVowels.contains("uoe"))
        #expect(newVowels.contains("iq") && !newVowels.contains("iaq"))

        // 單獨開啟國骨弗分（未開格割弗分）：只隱藏 ueq，保留 eq 與 oq
        var ueqMerged = AccentOptions.middleStyle
        ueqMerged.mergesUeqOq = true
        let ueqVowels = PhoneticReference.vowels(scheme: .wugniu, accent: ueqMerged).map(\.wugniu)
        #expect(!ueqVowels.contains("ueq"))
        #expect(ueqVowels.contains("eq") && ueqVowels.contains("oq"))

        // 局部條件音變與容錯不刪減元音表
        var dialectExpanded = AccentOptions.middleStyle
        dialectExpanded.suzhouOeE = true
        dialectExpanded.mergesZaonLaon = true
        dialectExpanded.mergesZiaYa = true
        dialectExpanded.labialVW = true
        #expect(PhoneticReference.vowels(scheme: .wugniu, accent: dialectExpanded) == PhoneticReference.vowels(scheme: .wugniu, accent: .middleStyle))
    }

    @Test func rowsUseSixAndFiveColumnsAcrossFilteredPresets() {
        for scheme in RomanizationScheme.allCases {
            for accent in [AccentOptions.newStyle, .middleStyle] {
                let cEntries = PhoneticReference.consonants(scheme: scheme, distinguishesTsiedoe: false, affricateShorthand: false, accent: accent)
                let consonants = PhoneticReferenceRows.make(cEntries, scheme: scheme, columns: 6)
                #expect(consonants.prefix(4).allSatisfy { $0.count == 6 })
                #expect(consonants.allSatisfy { $0.map(\.span).reduce(0, +) <= 6 })
                #expect(consonants.flatMap { $0.map(\.index) } == Array(0..<cEntries.count))
                #expect(consonants.last?.last?.span == 2)

                let vEntries = PhoneticReference.vowels(scheme: scheme, accent: accent)
                let vowels = PhoneticReferenceRows.make(vEntries, scheme: scheme, columns: 5)
                #expect(vowels.allSatisfy { $0.count <= 5 })
                #expect(vowels.flatMap { $0.map(\.index) } == Array(0..<vEntries.count))
            }
        }
    }
}
