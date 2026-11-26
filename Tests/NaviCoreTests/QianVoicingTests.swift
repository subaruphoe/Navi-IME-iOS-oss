import Testing
import NaviCore
import NaviLexiconData

struct QianVoicingTests {
    @Test func zeroInitialClearAndVoicedFormsStayDistinct() {
        for (clear, voiced, clearInput, voicedInput) in [
            ("i", "yi", "yi", "yhi"), ("ia", "ya", "ya", "yha"),
            ("ue", "wue", "we", "whe"),
            ("iau", "yau", "yao", "yhao"), ("u", "wu", "wu", "whu"),
            ("uaon", "waon", "wang", "whang"), ("iu", "yu", "yu", "yhu"),
            ("ioe", "yoe", "yuoe", "yhuoe"),
        ] {
            for accent in [AccentOptions.middleStyle, .newStyle] {
                for distinguishes in [false, true] {
                    let clean = Wugniu.acceptableInputs(for: clear, distinguishesTsiedoe: distinguishes, accent: accent, scheme: .qianNairong)
                    let voicedForms = Wugniu.acceptableInputs(for: voiced, distinguishesTsiedoe: distinguishes, accent: accent, scheme: .qianNairong)
                    #expect(clean.contains(clearInput), "\(clear) 清音應接受 \(clearInput): \(clean)")
                    #expect(!clean.contains(voicedInput), "\(clear) 不應接受濁音 \(voicedInput)")
                    #expect(voicedForms.contains(voicedInput), "\(voiced) 濁音應接受 \(voicedInput): \(voicedForms)")
                    #expect(!voicedForms.contains(clearInput), "\(voiced) 不應接受清音 \(clearInput)")
                }
            }
        }
    }

    @Test func existingOtherSchemeGlideAliasesRemainAvailable() {
        for scheme in [RomanizationScheme.wugniu, .yahwe] {
            let forms = Wugniu.acceptableInputs(for: "ia", distinguishesTsiedoe: true, accent: .middleStyle, scheme: scheme)
            #expect(forms.contains("ia") && forms.contains("ya"))
        }
    }

    @Test func accentMergersDoNotMixQianClearAndVoicedZeroInitials() {
        var options = AccentOptions.newStyle
        options.mergesUeqOq = true
        for (clear, voiced) in [("oe", "woe"), ("ueq", "wueq")] {
            let clean = Wugniu.acceptableInputs(for: clear, distinguishesTsiedoe: false, accent: options, scheme: .qianNairong)
            let voicedForms = Wugniu.acceptableInputs(for: voiced, distinguishesTsiedoe: false, accent: options, scheme: .qianNairong)
            #expect(clean.isDisjoint(with: voicedForms), "\(clear): \(clean), \(voiced): \(voicedForms)")
        }
    }

    @Test func abbreviatesMedialsAfterConsonantsButNotZeroInitial() throws {
        #expect(Wugniu.qianVariants(for: "jiou").contains("jiu"))
        #expect(Wugniu.qianVariants(for: "huen").contains("hun"))
        #expect(!Wugniu.qianVariants(for: "you").contains("yu"))
        #expect(!Wugniu.qianVariants(for: "when").contains("whun"))
        #expect(Wugniu.toQian("khuen") == "kun")
        #expect(Wugniu.toQian("uen") == "wen")
        #expect(Wugniu.toQian("wue") == "whe")
        let converter = try RomanizationScheme.qianNairong.converterFromWugniu()
        #expect(converter.convert(syllable: "wue") == Wugniu.toQian("wue"))
        #expect(converter.convert(syllable: "khuen") == Wugniu.toQian("khuen"))
        for syllable in ["i", "yi", "ia", "ya", "iau", "yau", "u", "wu", "iu", "yu", "ioe", "yoe"] {
            #expect(converter.convert(syllable: syllable) == Wugniu.toQian(syllable), "\(syllable)")
        }
        #expect(Wugniu.qianVariants(for: "byun").contains("bun"))
        #expect(!Wugniu.qianVariants(for: "nyun").contains("nun"))
        #expect(!Wugniu.qianVariants(for: "lyun").contains("lun"))
        #expect(Wugniu.toQian("ciun") == "jun")
        #expect(Wugniu.toQian("gniun") == "nyun")
    }

    @Test func keyboardAndLexiconLookupRespectVoicing() throws {
        let url = try #require(NaviLexiconData.databaseURL)
        var options = EngineOptions()
        options.scheme = .qianNairong
        options.allowsMandarinPinyin = false
        options.accent = .middleStyle
        let engine = try NaviLexiconEngine(databaseURL: url, options: options)
        func whole(_ input: String) -> Set<String> {
            Set(engine.candidates(for: input, limit: 300).filter { $0.matchedInput == input }.map(\.text))
        }
        #expect(whole("yi").contains("衣"))
        #expect(!whole("yi").contains("移"))
        #expect(whole("yhi").contains("移"))
        #expect(!whole("yhi").contains("衣"))
        #expect(whole("wu").contains("烏"))
        #expect(!whole("wu").contains("吳"))
        #expect(whole("whu").contains("吳"))
        #expect(!whole("whu").contains("烏"))
        #expect(whole("ya").contains("亞"))
        #expect(!whole("ya").contains("牙"))
        #expect(whole("yha").contains("牙"))
        #expect(!whole("yha").contains("亞"))
        // 「伊」詞庫同時有 i、yi 兩個獨立讀音，不因清濁分離而刪除其合法異讀。
        #expect(whole("yi").contains("伊"))
        #expect(whole("yhi").contains("伊"))
        #expect(whole("hun").contains("昏"))
        #expect(whole("jiu").contains("救"))
        #expect(whole("jun").contains("君"))
        #expect(whole("yajun").contains("亞軍"))
        #expect(engine.searchLexicon("衣").contains { $0.text == "衣" && $0.reading == "yi" })
        #expect(engine.searchLexicon("移").contains { $0.text == "移" && $0.reading == "yhi" })
    }

    @Test func qianTypingTolerancesAndCheckedToneCodaSelection() throws {
        // 1. 入聲韻尾自選動態選項與歸一化
        #expect(CheckedToneCoda.availableOptions(for: .wugniu) == [.followScheme, .h, .k])
        #expect(CheckedToneCoda.availableOptions(for: .yahwe) == [.followScheme, .q, .k])
        #expect(CheckedToneCoda.availableOptions(for: .qianNairong) == [.followScheme, .q, .h])
        #expect(CheckedToneCoda.q.normalizedSelection(for: .wugniu) == .followScheme)
        #expect(CheckedToneCoda.h.normalizedSelection(for: .yahwe) == .followScheme)
        #expect(CheckedToneCoda.k.normalizedSelection(for: .qianNairong) == .followScheme)
        #expect(CheckedToneCoda.k.normalizedSelection(for: .wugniu) == .k)

        // 2. 入聲韻尾轉換（打字與顯示）
        let baseAccent = AccentOptions.middleStyle
        for scheme in RomanizationScheme.allCases {
            for targetCoda in [CheckedToneCoda.q, .h, .k] {
                let char = String(targetCoda.codaLetter!)
                let accepted = Wugniu.acceptableInputs(
                    for: "paq",
                    distinguishesTsiedoe: false,
                    accent: baseAccent,
                    scheme: scheme,
                    checkedToneCoda: targetCoda
                )
                let expectedPrefix = (scheme == .qianNairong) ? "ba" : "pa"
                #expect(accepted.contains(expectedPrefix + char))
                let displayed = Wugniu.displayReading(
                    "paq",
                    distinguishesTsiedoe: false,
                    accent: baseAccent,
                    scheme: scheme,
                    checkedToneCoda: targetCoda
                )
                #expect(displayed == expectedPrefix + char)
            }
        }

        // 3. 錢拼容錯：fh-v（預設開啟）、ou-au、sh-z
        var qianAccent = AccentOptions.newStyle
        #expect(qianAccent.qianVFh == true)
        #expect(qianAccent.qianOuAu == false)
        #expect(qianAccent.qianShZ == false)

        // 預設 fh-v 開啟：veq -> fhek / vek
        let defaultVFh = Wugniu.acceptableInputs(for: "veq", distinguishesTsiedoe: false, accent: qianAccent, scheme: .qianNairong)
        #expect(defaultVFh.contains("fhek") && defaultVFh.contains("vek"))

        // 關閉 fh-v：僅接受 fhek，不接受 vek
        qianAccent.qianVFh = false
        let disabledVFh = Wugniu.acceptableInputs(for: "veq", distinguishesTsiedoe: false, accent: qianAccent, scheme: .qianNairong)
        #expect(disabledVFh.contains("fhek") && !disabledVFh.contains("vek"))

        // 開啟 ou-au：錢拼 -ou（學堂 keu -> gou）可打 gau，且 -ao / -iao（學堂 pau -> bao、siau -> xiao）可打 bau / xiau
        qianAccent.qianOuAu = true
        let gouForms = Wugniu.acceptableInputs(for: "keu", distinguishesTsiedoe: false, accent: qianAccent, scheme: .qianNairong)
        #expect(gouForms.contains("gou") && gouForms.contains("gau"))
        let baoForms = Wugniu.acceptableInputs(for: "pau", distinguishesTsiedoe: false, accent: qianAccent, scheme: .qianNairong)
        #expect(baoForms.contains("bao") && baoForms.contains("bau"))
        let xiaoForms = Wugniu.acceptableInputs(for: "shiau", distinguishesTsiedoe: false, accent: qianAccent, scheme: .qianNairong)
        #expect(xiaoForms.contains("xiao") && xiaoForms.contains("xiau"))
        // 學堂方案下 keu 不受錢拼 ou-au 影響
        let wugniuKeu = Wugniu.acceptableInputs(for: "keu", distinguishesTsiedoe: false, accent: qianAccent, scheme: .wugniu)
        #expect(wugniuKeu.contains("keu") && !wugniuKeu.contains("kau"))

        // 開啟 sh-z：錢拼 sh-（學堂 zo -> sho、zeq -> shek）可打 zo / zek
        qianAccent.qianShZ = true
        let shoForms = Wugniu.acceptableInputs(for: "zo", distinguishesTsiedoe: false, accent: qianAccent, scheme: .qianNairong)
        #expect(shoForms.contains("sho") && shoForms.contains("zo"))
        let shekForms = Wugniu.acceptableInputs(for: "zeq", distinguishesTsiedoe: false, accent: qianAccent, scheme: .qianNairong)
        #expect(shekForms.contains("shek") && shekForms.contains("zek"))
    }
}
