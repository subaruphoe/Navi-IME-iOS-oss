import Testing
import NaviCore
import NaviLexiconData

/// 擦音簡打：學堂／協會下整套重新映射 ts→tz、tsh→ts、zhi-→zi-，原寫法不再接受。
struct AffricateShorthandTests {
    private func engine(scheme: RomanizationScheme, shorthand: Bool) throws -> NaviLexiconEngine {
        let url = try #require(NaviLexiconData.databaseURL)
        var o = EngineOptions()
        o.scheme = scheme
        o.affricateShorthand = shorthand
        return try NaviLexiconEngine(databaseURL: url, options: o)
    }

    private func texts(_ e: NaviLexiconEngine, _ input: String) -> [String] {
        e.candidates(for: input, limit: 20).filter { $0.matchedInput == input }.map(\.text)
    }

    @Test func offByDefaultKeepsStandardSpelling() throws {
        let e = try engine(scheme: .wugniu, shorthand: false)
        #expect(texts(e, "tsau").contains("早"))
        #expect(texts(e, "tshau").contains("草"))
        #expect(!texts(e, "tzau").contains("早"))
    }

    @Test func wugniuShorthand() throws {
        let e = try engine(scheme: .wugniu, shorthand: true)
        #expect(texts(e, "tzau").contains("早"))
        #expect(texts(e, "tsau").contains("草"))
        #expect(!texts(e, "tsau").contains("早"))
        // 整套重新映射：完整的 tsh、zh 寫法不再接受
        #expect(!texts(e, "tshau").contains("草"))
        #expect(!texts(e, "tsau").contains("早"))
        // 多音節：早浪 tsau laon → tzaulaon
        #expect(texts(e, "tzaulaon").contains { $0.hasPrefix("早") })
    }

    @Test func shorthandZiStandsForZhiWithoutTsiedoe() throws {
        // 不分尖團（預設）：尋 zhin 打 zin，zhin 不再出字
        let e = try engine(scheme: .wugniu, shorthand: true)
        #expect(texts(e, "zin").contains("尋"))
        #expect(!texts(e, "zhin").contains("尋"))
        #expect(e.candidates(for: "ziazia", limit: 10).first?.text == "謝謝")
        // 沒開簡打時 zin 屬尖音寫法，不分尖團下不接受
        let plain = try engine(scheme: .wugniu, shorthand: false)
        #expect(!texts(plain, "zin").contains("尋"))
        #expect(texts(plain, "zhin").contains("尋"))
    }

    @Test func shorthandLeavesZiUnchangedWithTsiedoe() throws {
        let url = try #require(NaviLexiconData.databaseURL)
        var o = EngineOptions()
        o.affricateShorthand = true
        o.distinguishesTsiedoe = true
        let e = try NaviLexiconEngine(databaseURL: url, options: o)
        #expect(texts(e, "zin").contains("尋"))
        #expect(e.candidates(for: "ziazia", limit: 10).first?.text == "謝謝")
    }

    @Test func yahweShorthand() throws {
        let e = try engine(scheme: .yahwe, shorthand: true)
        #expect(texts(e, "tzau").contains("早"))
        #expect(texts(e, "tsau").contains("草"))
    }

    @Test func qianIgnoresShorthand() throws {
        var o = EngineOptions()
        o.scheme = .qianNairong
        o.affricateShorthand = true
        #expect(!o.usesAffricateShorthand)
    }

    @Test func nasalMedialShorthandAcrossAllThreeSchemes() throws {
        let url = try #require(NaviLexiconData.databaseURL)

        // 1. 學堂（預設開啟鼻介音簡打）：gnan 與全拼 gnian 皆出「讓／娘」，gnu 與 gniu 皆出「女」；核元音 gni、gnin、gniq 不受影響
        var wugniuOpts = EngineOptions()
        wugniuOpts.allowsMandarinPinyin = false
        let wugniuEngine = try NaviLexiconEngine(databaseURL: url, options: wugniuOpts)
        #expect(wugniuOpts.nasalMedialShorthand == true)
        #expect(texts(wugniuEngine, "gnan").contains("讓"))
        #expect(texts(wugniuEngine, "gnian").contains("讓"))
        #expect(texts(wugniuEngine, "gnoe").contains("元"))
        #expect(texts(wugniuEngine, "gnioe").contains("元"))
        #expect(texts(wugniuEngine, "gnu").contains("女"))
        #expect(texts(wugniuEngine, "gniu").contains("女"))
        #expect(texts(wugniuEngine, "gni").contains("呢"))
        #expect(texts(wugniuEngine, "gnin").contains("人"))
        #expect(texts(wugniuEngine, "gniq").contains("日"))

        // 關閉鼻介音簡打：gnan 不再出「讓」，全拼 gnian 照常
        wugniuOpts.nasalMedialShorthand = false
        wugniuEngine.options = wugniuOpts
        #expect(!texts(wugniuEngine, "gnan").contains("讓"))
        #expect(texts(wugniuEngine, "gnian").contains("讓"))
        #expect(texts(wugniuEngine, "gni").contains("呢"))
        #expect(texts(wugniuEngine, "gnin").contains("人"))

        // 2. 協會式：預設同時接受 nyan 與全拼 nyian，核元音 nyi、nyin、nyih 正常；關閉後僅接受全拼 nyian
        var yahweOpts = EngineOptions()
        yahweOpts.scheme = .yahwe
        yahweOpts.allowsMandarinPinyin = false
        let yahweEngine = try NaviLexiconEngine(databaseURL: url, options: yahweOpts)
        #expect(texts(yahweEngine, "nyan").contains("讓"))
        #expect(texts(yahweEngine, "nyian").contains("讓"))
        #expect(texts(yahweEngine, "nyi").contains("呢"))
        #expect(texts(yahweEngine, "nyin").contains("人"))
        #expect(texts(yahweEngine, "nyih").contains("日"))

        yahweOpts.nasalMedialShorthand = false
        yahweEngine.options = yahweOpts
        #expect(!texts(yahweEngine, "nyan").contains("讓"))
        #expect(texts(yahweEngine, "nyian").contains("讓"))
        #expect(texts(yahweEngine, "nyi").contains("呢"))
        #expect(texts(yahweEngine, "nyin").contains("人"))

        // 3. 錢乃榮方案：預設開啟鼻介音簡打，nyuoe 允許省略 -u- 打 nyoe 直接出「元」（同時保留 nyuoe 與 nyu）
        var qianOpts = EngineOptions()
        qianOpts.scheme = .qianNairong
        qianOpts.allowsMandarinPinyin = false
        qianOpts.accent = .middleStyle
        let qianEngine = try NaviLexiconEngine(databaseURL: url, options: qianOpts)
        #expect(texts(qianEngine, "nyoe").contains("元"))
        #expect(texts(qianEngine, "nyuoe").contains("元"))
        #expect(texts(qianEngine, "nyu").contains("元"))

        qianOpts.nasalMedialShorthand = false
        qianEngine.options = qianOpts
        #expect(!texts(qianEngine, "nyoe").contains("元"))
        #expect(texts(qianEngine, "nyuoe").contains("元"))
        #expect(texts(qianEngine, "nyu").contains("元"))
    }

    @Test func palatalNasalShorthandAllowsNiAndSplitsGnNyAsNormalConsonants() throws {
        let url = try #require(NaviLexiconData.databaseURL)
        var o = EngineOptions()
        o.allowsMandarinPinyin = false
        o.palatalNasalShorthand = false
        let e = try NaviLexiconEngine(databaseURL: url, options: o)

        // 預設鼻介音簡打開啟時，鼻音省略鎖定且關閉：nin 不出「人」，gn 視為單一顎化鼻音聲母
        #expect(o.nasalMedialShorthand == true)
        #expect(o.palatalNasalShorthand == false)
        #expect(!NasalShorthandPolicy.canEditPalatalNasal(scheme: .wugniu, storedNasalMedial: true, storedPalatalNasal: false))
        #expect(NasalShorthandPolicy.canEditNasalMedial(scheme: .wugniu, storedNasalMedial: true, storedPalatalNasal: false))
        #expect(!texts(e, "nin").contains("人"))
        #expect(e.fastPreeditDisplay(for: "gn") == "gn")

        // 關閉鼻介音簡打後兩項皆可編輯；再開啟鼻音省略（學堂）則自動互斥關閉並鎖定鼻介音簡打
        #expect(NasalShorthandPolicy.canEditPalatalNasal(scheme: .wugniu, storedNasalMedial: false, storedPalatalNasal: false))
        o.palatalNasalShorthand = true
        #expect(o.nasalMedialShorthand == false)
        #expect(!NasalShorthandPolicy.canEditNasalMedial(scheme: .wugniu, storedNasalMedial: false, storedPalatalNasal: true))
        #expect(NasalShorthandPolicy.canEditPalatalNasal(scheme: .wugniu, storedNasalMedial: false, storedPalatalNasal: true))
        // 錢拼無鼻音省略，不鎖定鼻介音簡打
        #expect(NasalShorthandPolicy.canEditNasalMedial(scheme: .qianNairong, storedNasalMedial: false, storedPalatalNasal: true))
        e.options = o
        #expect(!texts(e, "gnan").contains("讓")) // 鼻介音簡打已互斥關閉
        #expect(texts(e, "ni").contains("呢"))
        #expect(texts(e, "ni").contains("你"))
        #expect(texts(e, "nin").contains("人"))
        #expect(e.candidates(for: "niq", limit: 5).first?.text == "日")
        #expect(texts(e, "nian").contains("讓"))
        #expect(texts(e, "nioe").contains("元"))
        #expect(texts(e, "niu").contains("女"))
        #expect(!texts(e, "nan").contains("讓")) // 不與舌尖鼻音 nan 混淆
        #expect(e.fastPreeditDisplay(for: "gn") == "g n")

        // 開啟鼻音省略（協會）：nyi- 可簡打為 ni-，nyan（鼻介音簡打）互斥停用，且 ny 拆為 n y（如「儂要」）
        o.scheme = .yahwe
        e.options = o
        #expect(!texts(e, "nyan").contains("讓"))
        #expect(texts(e, "nyian").contains("讓"))
        #expect(texts(e, "ni").contains("呢"))
        #expect(texts(e, "nin").contains("人"))
        #expect(texts(e, "nih").contains("日"))
        #expect(texts(e, "nian").contains("讓"))
        #expect(texts(e, "ny") != ["女"])
        #expect(e.fastPreeditDisplay(for: "ny") == "n y")
    }
}
