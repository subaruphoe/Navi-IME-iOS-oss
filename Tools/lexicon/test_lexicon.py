"""python3 -m unittest discover Tools/lexicon"""
import os
import sqlite3
import unittest

import wugniu_core as W
import rime_convert as R
import build_navi as B

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
DB = os.path.join(ROOT, "Sources", "NaviLexiconData", "Resources", "navi.sqlite")


class WugniuCoreTests(unittest.TestCase):
    def test_tone1_encodings_collapse(self):
        for s in ("ní", "ni", "nhi"):
            self.assertEqual(W.index_syllable(s), "ni")
        self.assertEqual(W.index_syllable("kniau"), "gniau")
        self.assertEqual(W.index_syllable("sý"), "sy")

    def test_tsiedoe(self):
        self.assertEqual(W.fuzzy_syllable("siau"), "shiau")
        self.assertEqual(W.fuzzy_syllable("tshin"), "chin")
        self.assertEqual(W.fuzzy_syllable("shiau"), "shiau")

    def test_valid_syllables(self):
        for s in ("non", "hau", "zaon", "yi", "wu", "m", "ng", "ghe", "kniau"):
            self.assertTrue(W.is_valid_syllable(s), s)
        self.assertFalse(W.is_valid_syllable("xi"))

    def test_apply_tone1_accent_matches_siaukasan(self):
        self.assertEqual(W.apply_tone1_accent("tsy"), "tsý")
        self.assertEqual(W.apply_tone1_accent("kuaon"), "kuáon")
        self.assertEqual(W.apply_tone1_accent("nhi"), "nhi")

    def test_sonorant_yinping_normalization(self):
        self.assertEqual(W.normalize_sonorant_yinping("mhiau"), "miáu")
        self.assertEqual(W.normalize_sonorant_yinping("knie"), "gnié")
        self.assertEqual(W.normalize_sonorant_yinping("nku"), "ngú")
        self.assertEqual(W.normalize_sonorant_yinping("lhau"), "láu")
        self.assertEqual(W.normalize_sonorant_yinping("lheq"), "leq")
        self.assertEqual(W.normalize_sonorant_yinping("mhoq"), "moq")
        for standalone in ("mh", "nh", "nk", "m", "n", "ng"):
            self.assertEqual(W.normalize_sonorant_yinping(standalone), standalone)


class ReadingOverrideTests(unittest.TestCase):
    def test_drop_demote_prefer(self):
        import tempfile
        data = {
            "昨日": [{"pron": "zoq gniq", "weight": 100, "pct": True, "source": "extra"},
                     {"pron": "zoq zeq", "weight": 100, "pct": True, "source": "wuphin"}],
            "拖": [{"pron": "thu", "weight": 100, "pct": True, "source": "zaonhe"},
                   {"pron": "tha", "weight": 2, "pct": True, "source": "zaonhe"}],
            "孤": [{"pron": "ku", "weight": 100, "pct": True, "source": "zaonhe"}],
            "染發": [{"pron": "gnie faeq", "weight": 100, "pct": True, "source": "zaonhe"}],
        }
        with tempfile.TemporaryDirectory() as d:
            with open(os.path.join(d, "reading_overrides.tsv"), "w", encoding="utf-8") as f:
                f.write("text\treading\taction\tweight\tnote\n昨日\tzoq zeq\tdrop\t\t\n拖\ttha\tprefer\t\t\n孤\tku\tdrop\t\t\n染發\t\tdrop_word\t\t\n")
            old, B.EXTRA = B.EXTRA, d
            try:
                B.apply_reading_overrides(data)
            finally:
                B.EXTRA = old
        self.assertEqual([e["pron"] for e in data["昨日"]], ["zoq gniq"])
        self.assertEqual({e["pron"]: e["weight"] for e in data["拖"]}, {"thu": 90.0, "tha": 100.0})
        self.assertEqual(len(data["孤"]), 1)  # 唯一讀音不刪
        self.assertNotIn("染發", data)


class SourceNormalizationTests(unittest.TestCase):
    def test_simplified_preserves_go_inside_phrases(self):
        table, invariant = B.load_t2s()
        self.assertNotIn("箇", table)
        for original, expected in (("箇", "箇"), ("个", "个"), ("箇個", "箇个"),
                                   ("儂箇个", "侬箇个"), ("箇𡍲", "箇𡍲")):
            self.assertEqual(B.to_simplified(original, table, invariant, max(map(len, table))), expected)

    def test_zaonhe_normalization_is_syllable_scoped(self):
        # -ae 在源層保留（siaukasan 用），次濁轉清 mhon 正規化為陰平 món，Navi 索引時去調號保留 -ae
        self.assertEqual(B.normalize_source_reading(B.ZAONHE_SRC, "zhiun mhon ngae"), "ziun món ngae")
        self.assertEqual(W.index_reading("món ngae"), ["mon", "ngae"])  # 索引保留 -ae

    def test_voiced_tone1_digit_and_sonorant_yinping(self):
        # 允許濁音尾標 1（如 旛 ve1、囡 noe1）與陰化聲母（lh/mh/nh）同視為 1 調，且入聲（mhoq/lheq）不誤算為陰平
        self.assertTrue(W.is_tone1_spelling("ve1"))
        self.assertEqual(W.index_syllable("ve1"), "ve")
        self.assertEqual(W.yinping_mask("ve1"), 1)
        self.assertEqual(W.yinping_mask("lhau sý"), 3)
        self.assertFalse(W.is_tone1_spelling("mhoq"))
        self.assertEqual(W.yinping_mask("mhoq"), 0)


class RimeConvertTests(unittest.TestCase):
    def test_rules(self):
        cases = {"tzy": "tsy", "tsy": "tshy", "lih": "liq", "tzeh": "tseq", "nyi": "gni", "nyoe": "gnioe",
                 "cie": "cie", "lae": "le", "taeh": "taq", "tzyu": "tsy", "syu": "sy", "zia": "zia", "zhia": "zia",
                 "yuin": "yun", "ciuih": "ciuq",
                 "nhiie": "knie", "nhii": "kni", "nhiau": "kniau", "nhian": "knian",
                 "nhg": "nk", "nhgu": "nku", "nhi": "nhi", "nhiih": "gniq", "lheh": "lheq"}
        for src, want in cases.items():
            self.assertEqual(R.rules(src), want, src)

    def test_tone1_digit_becomes_yinping(self):
        conv = R.RimeConverter({}, {})
        pron, bad = conv.reading("tzy1 lih")
        self.assertEqual(bad, [])
        self.assertEqual(pron, "tsý liq")
        self.assertEqual(W.yinping_mask(pron), 1)
        self.assertEqual(W.display_reading(pron), "tsy liq")
        pron2, bad2 = conv.reading("nhiie cieu")
        self.assertEqual(bad2, [])
        self.assertEqual(pron2, "gnié cieu")
        self.assertEqual(W.yinping_mask(pron2), 1)
        self.assertEqual(W.display_reading(pron2), "gnie cieu")
        pron3, bad3 = conv.reading("lheh")
        self.assertEqual(bad3, [])
        self.assertEqual(pron3, "leq")
        self.assertEqual(W.yinping_mask(pron3), 0)

    def test_glides_simplified_in_index(self):
        self.assertEqual(W.index_syllable("ghi"), "yi")
        self.assertEqual(W.index_syllable("ghiau"), "yau")
        self.assertEqual(W.index_syllable("ghu"), "wu")


@unittest.skipUnless(os.path.exists(DB), "run build_navi.py first")
class BuiltDatabaseTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.db = sqlite3.connect(DB)

    def top(self, key):
        f_key = "".join(W.fuzzy_syllable(s) for s in W.index_reading(key)) if " " in key else key
        return [r[0] for r in self.db.execute(
            "SELECT text FROM entry WHERE fuzzy_key=? AND replace(reading, ' ', '')=? ORDER BY score DESC LIMIT 5",
            (f_key, key.replace(" ", "")))]

    def top_fuzzy(self, key):
        return [r[0] for r in self.db.execute(
            "SELECT text FROM entry WHERE fuzzy_key=? ORDER BY score DESC LIMIT 5", (key,))]

    def test_core_words_present(self):
        self.assertIn("生氣", self.top("san chi"))
        self.assertIn("曉得", self.top("shiau teq"))
        self.assertIn("喫飯", self.top("chiq vae"))   # 老派 -ae：飯 vae
        self.assertIn("喫飯", self.top_fuzzy("chiqve"))
        self.assertIn("如果", self.top("zyu ku"))     # 老派 -yu：如 zyu
        self.assertIn("如果", self.top_fuzzy("zyku"))
        # 「現在」與 kasan.noadiah.com 一致，僅有單一讀音 yie ze（不可混入 yie le）
        xianzai = [r[0] for r in self.db.execute("SELECT reading FROM entry WHERE text='現在'").fetchall()]
        self.assertEqual(xianzai, ["yie ze"])
        # 「在」本讀 ze 排首；虛詞讀音 leq/laq/le/la 是合法異讀
        zai = [r[0] for r in self.db.execute(
            "SELECT reading FROM entry WHERE text='在' ORDER BY score DESC").fetchall()]
        self.assertEqual(zai[0], "ze")
        self.assertEqual(set(zai), {"ze", "leq", "laq", "le", "la"})

    def test_vaq_variants_include_user_requested_fou(self):
        rows = self.db.execute(
            "SELECT text FROM function_word WHERE tag = ? ORDER BY rank", ("{va}",)
        ).fetchall()
        self.assertEqual([row[0] for row in rows], ["伐", "𠲎", "否"])
        self.assertEqual(self.db.execute(
            "SELECT fw_tag FROM entry WHERE text = ? AND replace(reading, ' ', '') = ?", ("否", "va")
        ).fetchone(), ("{va}",))

    def test_leq_laon_default_and_wah_independent_readings(self):
        rows = self.db.execute(
            "SELECT text FROM function_word WHERE tag = ? ORDER BY rank", ("{leq laon}",)
        ).fetchall()
        self.assertEqual([row[0] for row in rows], ["扗丄", "勒浪", "拉浪", "來浪", "辣浪", "垃埌"])
        laon_rows = self.db.execute(
            "SELECT text FROM function_word WHERE tag = ? ORDER BY rank", ("{laon}（上面）",)
        ).fetchall()
        self.assertEqual([row[0] for row in laon_rows], ["丄", "浪", "埌"])
        entries = self.db.execute(
            "SELECT replace(reading, ' ', ''), fw_tag FROM entry WHERE text = ?", ("扗丄",)
        ).fetchall()
        self.assertEqual({key for key, tag in entries if tag == "{leq laon}"}, {"leqlaon", "laqlaon", "lelaon"})
        la_entries = self.db.execute(
            "SELECT replace(reading, ' ', ''), fw_tag FROM entry WHERE text = ?", ("垃埌",)
        ).fetchall()
        self.assertEqual({key for key, tag in la_entries if tag == "{leq laon}"}, {"leqlaon", "laqlaon", "lelaon"})
        wah = dict(self.db.execute("SELECT replace(reading, ' ', ''), fw_tag FROM entry WHERE text = ?", ("哇",)))
        self.assertIn("ua", wah)
        self.assertIn("vaq", wah)
        self.assertIsNone(wah["vaq"])

    def test_domain_packs_present(self):
        for dom in ("religion", "names", "computing", "science_tech", "business", "law", "medicine"):
            n = self.db.execute("SELECT COUNT(*) FROM entry WHERE domain LIKE ?", (f"%{dom}%",)).fetchone()[0]
            self.assertGreater(n, 800, dom)
            mn = self.db.execute("SELECT COUNT(*) FROM mandarin WHERE domain LIKE ?", (f"%{dom}%",)).fetchone()[0]
            self.assertGreater(mn, 400, f"mandarin:{dom}")
        # 驗證各領域代表詞已收錄至 mandarin 表且拼音與 domain 標籤正確
        samples = [
            ("右美沙芬", "you mei sha fen", "medicine"),
            ("二甲雙胍", "er jia shuang gua", "medicine"),
            ("對乙酰氨基酚", "dui yi xian an ji fen", "medicine"),
            ("三界唯心", "san jie wei xin", "religion"),
            ("父類", "fu lei", "computing"),
            ("區塊鏈", "qu kuai lian", "computing"),
            ("量子計算", "liang zi ji suan", "science_tech"),
        ]
        for text, expected_py, expected_dom in samples:
            row = self.db.execute(
                "SELECT pinyin, domain FROM mandarin WHERE text = ? LIMIT 1", (text,)
            ).fetchone()
            self.assertIsNotNone(row, text)
            self.assertEqual(row[0], expected_py, text)
            self.assertIn(expected_dom, (row[1] or "").split(","), text)

    def test_no_zh_syllables_and_only_laupha_sibilant_yu(self):
        sibilant_yu = sorted(r[0] for r in self.db.execute(
            "SELECT text FROM syllable WHERE text LIKE '%yu' AND text <> 'yu'"))
        bad_zi = [r[0] for r in self.db.execute(
            "SELECT text FROM syllable WHERE text GLOB 'zh*'")]  # 濁音一律寫 zi-
        self.assertEqual(sibilant_yu, ["syu", "tshyu", "tsyu", "zyu"])
        self.assertEqual(bad_zi, [])

    def test_laupha_yu_restored_and_si_shu_distinct(self):
        r = lambda t: {x[0] for x in self.db.execute("SELECT reading FROM entry WHERE text=?", (t,))}
        self.assertIn("syu", r("書"))
        self.assertIn("sy", r("司"))
        self.assertNotIn("syu", r("司"))
        self.assertIn("tsyu", r("主"))
        self.assertIn("tsy", r("豬"))
        self.assertNotIn("tsyu", r("豬"))
        self.assertIn("tshyu", r("處"))
        self.assertIn("zyu", r("樹"))
        self.assertIn("doq syu", r("讀書"))
        # 老派表同字兼記 -y 與 -yu 時不改（柱／箸／乳 zy），零聲母 yu 保持 yu
        self.assertIn("zy", r("柱"))
        self.assertNotIn("zyu", r("柱"))
        self.assertIn("yu", r("魚"))
        # 褚：tsy 還原爲 tsyu，tshy 保持 tshy
        self.assertIn("tsyu", r("褚"))
        self.assertIn("tshy", r("褚"))
        # 只差噝音 -yu／-y 的重複讀音不應出現
        n = self.db.execute(
            "SELECT COUNT(*) FROM entry a JOIN entry b ON a.text=b.text AND a.fuzzy_key=b.fuzzy_key "
            "AND a.reading<>b.reading WHERE replace(replace(replace(replace(replace(a.reading,' ',''),'tshyu','tshy'),'tsyu','tsy'),'syu','sy'),'zyu','zy')="
            "replace(replace(replace(replace(replace(b.reading,' ',''),'tshyu','tshy'),'tsyu','tsy'),'syu','sy'),'zyu','zy')"
        ).fetchone()[0]
        self.assertEqual(n, 0)

    def test_laupha_ae_restored_and_lai_lan_distinct(self):
        r = lambda t: {x[0] for x in self.db.execute("SELECT reading FROM entry WHERE text=?", (t,))}
        self.assertIn("lae", r("蘭"))
        self.assertIn("le", r("來"))
        self.assertNotIn("lae", r("來"))
        self.assertIn("sae seq", r("三十"))
        # 老派表同字兼記 -e 與 -ae 時不改（鑑 cie）
        self.assertIn("cie", r("鑑"))
        # 只差 -ae／-e 的重複讀音不應出現
        n = self.db.execute("SELECT COUNT(*) FROM entry a JOIN entry b ON a.text=b.text AND a.fuzzy_key=b.fuzzy_key "
                            "AND a.reading<>b.reading WHERE replace(replace(a.reading,' ',''),'ae','e')=replace(replace(b.reading,' ',''),'ae','e') "
                            "AND a.reading NOT LIKE '%aeq%' AND b.reading NOT LIKE '%aeq%'").fetchone()[0]
        self.assertEqual(n, 0)

    def test_laupha_aeq_restored_and_yahwe_false_aeq_corrected(self):
        r = lambda t: {x[0] for x in self.db.execute("SELECT reading FROM entry WHERE text=?", (t,))}
        # 老派表純 -aeq 字還原（八 paeq、搭 taeq、發/髮 faeq、辣 laeq、鴨 aeq、刮 kuaeq、挖 uaeq）
        self.assertIn("paeq", r("八"))
        self.assertNotIn("paq", r("八"))
        self.assertIn("taeq", r("搭"))
        self.assertIn("faeq", r("發"))
        self.assertIn("faeq", r("髮"))
        self.assertIn("laeq", r("辣"))
        self.assertIn("aeq", r("鴨"))
        self.assertIn("kuaeq", r("刮"))
        self.assertIn("uaeq", r("挖"))
        # 老派聲母錯位（v↔w、f↔hu）與同字多音聯動還原
        self.assertEqual(r("滑"), {"waeq"})
        self.assertEqual(r("滑稽"), {"waeq ci"})
        self.assertEqual(r("豁"), {"huaeq"})
        self.assertEqual(r("豁達"), {"huaeq daeq"})
        self.assertEqual(r("雜"), {"zaeq", "zeq"})
        self.assertEqual(r("嘎"), {"kaeq", "ga"})
        self.assertEqual(r("拓"), {"thoq", "thaeq", "tsaq"})
        self.assertEqual(r("攔"), {"lae", "laeq"})
        self.assertEqual(r("砸"), {"zaeq"})
        # 老派表 -aq 字（含 yahwe 誤標為 -aeh 的 劃、劇、虢、柵、溼、赫、革 等）一律保持 -aq，不混入 -aeq
        self.assertIn("paq", r("百"))
        self.assertNotIn("paeq", r("百"))
        self.assertEqual(r("劃"), {"waq", "gho"}) if "gho" in r("劃") else self.assertEqual(r("劃"), {"waq"})
        self.assertNotIn("waeq", r("劃"))
        self.assertEqual(r("計劃"), {"ci waq"})
        self.assertEqual(r("劃分"), {"waq fen"})
        self.assertIn("jiaq", r("劇"))
        self.assertNotIn("jiaeq", r("劇"))
        self.assertIn("kuaq", r("虢"))
        self.assertNotIn("kuaeq", r("虢"))
        self.assertIn("kuaq", r("呱"))
        self.assertEqual(r("蟈蟈"), {"kuaq kuaq"})
        self.assertEqual(r("柵"), {"saq", "tshaq"})
        self.assertEqual(r("柵欄"), {"saq lae"})
        self.assertNotIn("haeq", r("赫"))
        self.assertNotIn("kaeq", r("革"))
        # 規則 1 雙留：煞 (saq/saeq)、阿 (aq/aeq)、甲 (ciaq/ciaeq + kaeq/khaeq)；拉非入聲保持 la/laq
        self.assertTrue({"ciaq", "ciaeq", "kaeq", "khaeq"}.issubset(r("甲")))
        self.assertIn("mo kaeq", r("馬甲"))
        self.assertTrue({"saq", "saeq"}.issubset(r("煞")))
        self.assertTrue({"aq", "aeq"}.issubset(r("阿")))
        self.assertEqual(r("拉"), {"la", "laq"})
        self.assertNotIn("laeq", r("拉"))
        # 全庫除規則 1 顯式雙留單字（煞、阿、甲）外，不應出現只差 -aeq／-aq 的重複讀音
        dup = self.db.execute(
            "SELECT COUNT(*) FROM entry a JOIN entry b ON a.text=b.text AND a.fuzzy_key=b.fuzzy_key "
            "AND a.reading<>b.reading AND a.text NOT IN ('煞','阿','甲') "
            "WHERE replace(replace(a.reading,' ',''),'aeq','aq')=replace(replace(b.reading,' ',''),'aeq','aq')"
        ).fetchone()[0]
        self.assertEqual(dup, 0)

    def test_no_duplicate_text_key(self):
        n = self.db.execute("SELECT COUNT(*) FROM (SELECT text, replace(reading, ' ', '') FROM entry GROUP BY 1, 2 HAVING COUNT(*) > 1)").fetchone()[0]
        self.assertEqual(n, 0)

    def test_simplified_column(self):
        simp = self.db.execute("SELECT COALESCE(simp, text) FROM entry WHERE text='上海閑話' LIMIT 1").fetchone()
        self.assertEqual(simp, ("上海闲话",))
        # 繁簡同形時 simp 存 NULL 以節省資料表空間
        same = self.db.execute("SELECT simp FROM entry WHERE text='上海' LIMIT 1").fetchone()
        self.assertEqual(same, (None,))

    def test_shui_invariant(self):
        # 睏 不應被轉成 困（simp_trad_overrides.json）
        row = self.db.execute("SELECT COALESCE(simp, text) FROM entry WHERE text LIKE '%睏%' LIMIT 1").fetchone()
        if row:
            self.assertIn("睏", row[0])

    def test_go_is_distinct_in_simplified_database(self):
        for word, expected in (("箇", "箇"), ("个", "个"), ("箇個", "箇个"), ("箇𡍲", "箇𡍲")):
            rows = self.db.execute("SELECT DISTINCT COALESCE(simp, text) FROM entry WHERE text = ?", (word,)).fetchall()
            self.assertEqual(rows, [(expected,)], word)
        self.assertIsNone(self.db.execute("SELECT v FROM t2s WHERE k = '箇'").fetchone())

    def test_function_word_tags(self):
        rows = self.db.execute("SELECT DISTINCT fw_tag FROM entry WHERE text='扗許'").fetchall()
        self.assertEqual(rows, [("{leq he}",)])
        keys = {r[0] for r in self.db.execute("SELECT replace(reading, ' ', '') FROM entry WHERE text='勒海'")}
        self.assertTrue({"leqhe", "laqhe", "lehe"} <= keys)

    def test_schema_v4_oss_clean_and_expression_index(self):
        tables = {r[0] for r in self.db.execute("SELECT name FROM sqlite_master WHERE type='table'")}
        self.assertNotIn("suggestion", tables)
        entry_cols = {r[1] for r in self.db.execute("PRAGMA table_info(entry)")}
        self.assertFalse({"key", "era", "register"} & entry_cols)
        mandarin_cols = {r[1] for r in self.db.execute("PRAGMA table_info(mandarin)")}
        self.assertNotIn("key", mandarin_cols)
        self.assertNotIn("wu_text", mandarin_cols)
        self.assertIn("domain", mandarin_cols)
        ver = self.db.execute("SELECT v FROM meta WHERE k = 'schema_version'").fetchone()
        self.assertEqual(ver, ("4",))
        plan = " ".join(
            str(x) for row in self.db.execute(
                "EXPLAIN QUERY PLAN SELECT text, COALESCE(simp, text), pinyin, score, domain FROM mandarin WHERE replace(pinyin, ' ', '') = ? AND domain IS NULL ORDER BY score DESC LIMIT 5",
                ("ruguo",)
            ) for x in row
        )
        self.assertIn("mandarin_key", plan)

    def test_display_readings_plain(self):
        n = self.db.execute("SELECT COUNT(*) FROM entry WHERE reading GLOB '*[áéíóúý]*'").fetchone()[0]
        self.assertEqual(n, 0)
        self.assertGreater(self.db.execute("SELECT COUNT(*) FROM entry WHERE yinping > 0").fetchone()[0], 1000)

    def test_rime_sources_merged(self):
        self.assertGreater(self.db.execute("SELECT COUNT(*) FROM entry WHERE source='rime'").fetchone()[0], 1000)
        self.assertGreater(self.db.execute("SELECT COUNT(*) FROM entry WHERE source='rime-pred'").fetchone()[0], 10000)


    def test_wuphin_phrases_and_map_are_not_penalized(self):
        # 相同詞頻與讀音權重下，wuphin-phrases / wuphin-map 不減分（0.0），高於一般 wuphin（-0.5 -> -500）
        s_word = B.score("測試詞", 50, "wuphin", {"測試詞": 1000}, {}, set())
        s_phrase = B.score("測試詞", 50, "wuphin-phrases", {"測試詞": 1000}, {}, set())
        s_map = B.score("測試詞", 50, "wuphin-map", {"測試詞": 1000}, {}, set())
        self.assertEqual(s_phrase - s_word, 500)
        self.assertEqual(s_map - s_word, 500)
        self.assertGreater(self.db.execute("SELECT COUNT(*) FROM entry WHERE source='wuphin-phrases'").fetchone()[0], 400)
        self.assertGreater(self.db.execute("SELECT COUNT(*) FROM entry WHERE source='wuphin-map'").fetchone()[0], 1000)

    def test_upstream_wu_orthography_normalized_without_false_positives(self):
        def row_for(word):
            return self.db.execute(
                "SELECT text, reading, fw_tag FROM entry WHERE text = ? ORDER BY score DESC LIMIT 1", (word,)
            ).fetchone()

        # 口語虛詞複合短語已正規化為基準正字並附帶正字法連動標記
        for canonical in ("弗曉得", "對弗起", "是弗是", "差弗多", "怪弗得", "拎弗清",
                          "箇辰光", "箇能介", "箇能个", "箇末叫", "埃個辰光", "埃樣", "伊𡍲裏",
                          "好伐", "爲啥咾", "記在心裏", "終歸是弗錯个", "傳撥儂", "撥人家",
                          "擺煞扗許", "登扗丄", "囥扗居"):
            r = row_for(canonical)
            self.assertIsNotNone(r, canonical)
            self.assertEqual(r[2], "{fw_phrase}", canonical)

        # {gha li} 正字法組與複合連動標記
        ghali_rows = self.db.execute(
            "SELECT text FROM function_word WHERE tag = ? ORDER BY rank", ("{gha li}",)
        ).fetchall()
        self.assertEqual([x[0] for x in ghali_rows], ["何裏", "阿里", "嚡裏"])
        self.assertEqual(row_for("何裏𡍲")[2], "{gha li taeq}")
        self.assertEqual(row_for("阿里𡍲")[2], "{gha li taeq}")
        self.assertEqual(row_for("嚡裏𡍲")[2], "{gha li taeq}")

        # 句尾「勒／垃」轉「了」
        for final_liao in ("嘸沒了", "乃末好了", "忘記脫了"):
            self.assertIsNotNone(row_for(final_liao), final_liao)

        for locative in ("邊丄向", "早丄向", "檯子丄向", "場角丄"):
            r = row_for(locative)
            self.assertIsNotNone(r, locative)
            self.assertEqual(r[2], "{laon_loc}", locative)

        # 上游非規範重複項已併入基準正字
        for obsolete in ("勿曉得", "對勿起", "是勿是", "差勿多", "怪勿得", "拎勿清",
                         "邊浪向", "早浪向", "搿辰光", "嗰辰光", "嗰恁", "嗰恁介", "搿麼叫",
                         "哀個辰光", "哀樣", "咿墶", "咿墶裏", "阿裏", "爲啥佬", "爲啥嘮",
                         "嘸沒勒", "記垃心裏", "傳畀儂", "畀人家", "好𠲎"):
            self.assertIsNone(row_for(obsolete), obsolete)

        # 書面祈使「勿」（含並存「勿動／勿論」）、時間詞尾「昨日搭」、「𡢿指」、非方位「衝浪」、專名譯名「以弗所／箇中／調撥」零誤傷
        for preserved in ("勿擾", "請勿", "切勿", "勿忘", "勿動", "勿論", "少安勿躁",
                          "昨日搭", "前日子搭", "𡢿指", "悲哀", "搭車", "瞎七搭八", "嘮叨", "調撥"):
            r = row_for(preserved)
            self.assertIsNotNone(r, preserved)
            self.assertIsNone(r[2], preserved)
        surf = row_for("衝浪")
        self.assertIsNotNone(surf)
        self.assertIsNone(surf[2])
        ephesus = row_for("以弗所")
        self.assertIsNotNone(ephesus)
        self.assertIsNone(ephesus[2])
        self.assertIsNone(row_for("以勿所"))

    def test_ran_literary_colloquial_audit(self):
        def readings_for(word):
            return [r[0] for r in self.db.execute(
                "SELECT reading FROM entry WHERE text = ? ORDER BY score DESC", (word,)
            ).fetchall()]

        # 單字與新增常用詞
        self.assertEqual(readings_for("染"), ["zoe", "gnie"])
        self.assertEqual(readings_for("染布"), ["gnie pu"])
        self.assertEqual(readings_for("一塵不染"), ["iq zen peq zoe"])
        self.assertEqual(readings_for("耳濡目染"), ["er zy moq zoe"])

        # 1A 純文讀（刪誤標 gnie）
        pure_literary = {
            "感染": ["koe zoe"],
            "傳染": ["zoe zoe"],
            "渲染": ["sie zoe"],
            "染色體": ["zoe seq thi"],
            "有染": ["yeu zoe"],
            "染指": ["zoe tsy"],
            "染病": ["zoe bin"],
            "染患": ["zoe we"],
            "染毒": ["zoe doq"],
            "浸染": ["tsin zoe"],
            "盡染": ["zin zoe"],
            "略染": ["liaq zoe"],
        }
        for w, want in pure_literary.items():
            self.assertEqual(readings_for(w), want, w)

        # 1A 文白兩讀保留（文讀在前）
        for w, lit, col in (
            ("沾染", "tsoe zoe", "tsoe gnie"),
            ("染有", "zoe yeu", "gnie yeu"),
            ("身染", "sen zoe", "sen gnie"),
            ("習染", "ziq zoe", "ziq gnie"),
            ("點染", "tie zoe", "tie gnie"),
            ("愛染", "e zoe", "e gnie"),
        ):
            self.assertEqual(readings_for(w), [lit, col], w)
        self.assertEqual(set(readings_for("血染")), {"shiuq zoe", "shioq zoe", "shiuq gnie", "shioq gnie"})
        self.assertEqual(set(readings_for("薰染")), {"shiun zoe", "shion zoe", "shiun gnie", "shion gnie"})
        self.assertEqual(set(readings_for("熏染")), {"shiun zoe", "shion zoe", "shiun gnie", "shion gnie"})

        # 1B 純白讀與雙讀、1C 工藝詞全部雙讀（白讀在前）
        self.assertEqual(readings_for("染坊"), ["gnie faon"])
        self.assertEqual(readings_for("染髮"), ["gnie faeq"])
        for w, col, lit in (
            ("染色", "gnie seq", "zoe seq"),
            ("染上", "gnie zaon", "zoe zaon"),
            ("印染", "in gnie", "in zoe"),
            ("洗染", "si gnie", "si zoe"),
            ("漂染", "phiau gnie", "phiau zoe"),
            ("染織", "gnie tseq", "zoe tseq"),
            ("染整", "gnie tsen", "zoe tsen"),
            ("蠟染", "laeq gnie", "laeq zoe"),
            ("紮染", "tsaeq gnie", "tsaeq zoe"),
            ("軋染", "gaeq gnie", "gaeq zoe"),
            ("烘染", "hon gnie", "hon zoe"),
            ("軋染機", "gaeq gnie ci", "gaeq zoe ci"),
        ):
            self.assertEqual(readings_for(w), [col, lit], w)
        self.assertEqual(set(readings_for("勻染")), {"yun gnie", "yon gnie", "yun zoe", "yon zoe"})

        # 2A 俗諺與具體染色改白讀、錯字雜訊整詞刪除
        self.assertEqual(readings_for("染坊裏烏出白布"), ["gnie faon li u tsheq baq pu"])
        self.assertEqual(readings_for("染缸裏弗出白布"), ["gnie kaon li veq tsheq baq pu"])
        self.assertEqual(readings_for("染紅"), ["gnie ghon"])
        self.assertEqual(readings_for("染紗"), ["gnie so"])
        self.assertEqual(readings_for("挑染"), ["thiau gnie"])
        self.assertEqual(readings_for("面染"), ["mie zoe"])
        for dropped in ("染發", "染不着顏色", "染干"):
            self.assertEqual(readings_for(dropped), [], dropped)

    def test_wanxiao_equal_weights_gepindao_dropped_and_no_zero_one_weights(self):
        # 1. 「玩笑」woe siau 與 we siau 權重與分數完全一致；「開玩笑」同步一致
        wx = self.db.execute(
            "SELECT reading, reading_weight, score FROM entry WHERE text = '玩笑' ORDER BY reading"
        ).fetchall()
        self.assertEqual([r[0] for r in wx], ["we siau", "woe siau"])
        self.assertEqual(wx[0][1], 100)
        self.assertEqual(wx[1][1], 100)
        self.assertEqual(wx[0][2], wx[1][2])

        kwx = self.db.execute(
            "SELECT reading, reading_weight, score FROM entry WHERE text = '開玩笑' ORDER BY reading"
        ).fetchall()
        self.assertEqual([r[0] for r in kwx], ["khe we siau", "khe woe siau"])
        self.assertEqual(kwx[0][1], 100)
        self.assertEqual(kwx[1][1], 100)
        self.assertEqual(kwx[0][2], kwx[1][2])

        # 2. 「革頻道」已從詞庫刪除
        self.assertIsNone(self.db.execute("SELECT 1 FROM entry WHERE text = '革頻道'").fetchone())

        # 3. 詞庫無任何 0 或 1 權重；凡在多字詞出現過的單字讀音權重 >= 5
        zero_or_one = self.db.execute("SELECT COUNT(*) FROM entry WHERE reading_weight <= 1").fetchone()[0]
        self.assertEqual(zero_or_one, 0)
        for ch, rdg in (("會", "kue"), ("單", "zoe"), ("若", "gnia"), ("假", "cia"), ("拉", "laq"), ("去", "chiu")):
            row = self.db.execute(
                "SELECT reading_weight FROM entry WHERE text = ? AND reading = ?", (ch, rdg)
            ).fetchone()
            self.assertIsNotNone(row, f"{ch} {rdg}")
            self.assertGreaterEqual(row[0], 5, f"{ch} {rdg}")

    def test_particle_leh_normalized_erhua_and_corpus_cleaned_and_essay_decomposed(self):
        # 1. 單字「了」：liau 維持 100 主讀音，語助詞 leq (leh) 標記 fw_tag='{leq}' 且分數低於 {leq/laq} 首選 (14500)
        liao_char = {
            r[0]: (r[1], r[2], r[3])
            for r in self.db.execute(
                "SELECT reading, reading_weight, score, fw_tag FROM entry WHERE text = '了'"
            ).fetchall()
        }
        self.assertIn("liau", liao_char)
        self.assertIn("leq", liao_char)
        self.assertEqual(liao_char["liau"][0], 100)
        self.assertEqual(liao_char["leq"][2], "{leq}")
        self.assertLess(liao_char["leq"][1], 14500)
        self.assertGreater(liao_char["leq"][1], 12000)

        guo_row = self.db.execute(
            "SELECT reading_weight, score, fw_tag FROM entry WHERE text = '過' AND reading = 'ku'"
        ).fetchone()
        self.assertIsNotNone(guo_row)
        self.assertEqual(guo_row[0], 100)
        self.assertEqual(guo_row[2], "{ku}")
        self.assertGreaterEqual(guo_row[1], 14500)

        # 「個」單字 ku 降權至 15%，且所有「{數字}個／{指示詞}個／{動詞}個」絕不含 ku 讀音，僅「個人／個別／個性／個體」等保留 ku
        ge_ku_char = self.db.execute(
            "SELECT reading_weight FROM entry WHERE text = '個' AND reading = 'ku'"
        ).fetchone()
        self.assertEqual(ge_ku_char, (15,))
        for clf_word in (
            "一個", "二個", "兩個", "三個", "四個", "五個", "六個", "七個", "八個", "九個", "十個",
            "半個", "幾個", "這個", "那個", "每個", "整個", "喫個", "去個", "買個", "做個", "每個人",
        ):
            rdgs = [r[0] for r in self.db.execute("SELECT reading FROM entry WHERE text = ?", (clf_word,)).fetchall()]
            self.assertTrue(all("ku" not in r.split() for r in rdgs), f"{clf_word}: {rdgs}")
        for lit_word, expected_rdg in (
            ("個人", "ku gnin"),
            ("個別", "ku biq"),
            ("個性", "ku sin"),
            ("個體", "ku thi"),
            ("非居民個人", "fi ciu min ku gnin"),
        ):
            rdgs = [r[0] for r in self.db.execute("SELECT reading FROM entry WHERE text = ?", (lit_word,)).fetchall()]
            self.assertIn(expected_rdg, rdgs, lit_word)

        # {gha li gheq} 僅收量詞「個」（何裏個／阿里個／嚡裏個），不收助詞「个」系
        ghali_gheq_forms = {
            r[0]
            for r in self.db.execute(
                "SELECT DISTINCT text FROM entry WHERE fw_tag = '{gha li gheq}'"
            ).fetchall()
        }
        self.assertEqual(ghali_gheq_forms, {"何裏個", "阿里個", "嚡裏個"})
        for dropped_fw in ("何裏个", "阿里个", "嚡裏个"):
            self.assertIsNone(
                self.db.execute("SELECT 1 FROM entry WHERE text = ?", (dropped_fw,)).fetchone(),
                dropped_fw,
            )

        # 2. 上游語助詞「了」全部改標 leq（協會式 leh），實詞／可能補語／狀態疊字嚴格保留 liau
        for w, expected_rdg in (
            ("到了", "tau leq"),
            ("買了", "ma leq"),
            ("做了", "tsu leq"),
            ("好了", "hau leq"),
            ("來了", "le leq"),
            ("算了", "soe leq"),
            ("爲了", "we leq"),
            ("除了", "zyu leq"),
        ):
            rdgs = [r[0] for r in self.db.execute("SELECT reading FROM entry WHERE text = ?", (w,)).fetchall()]
            self.assertIn(expected_rdg, rdgs, w)
            self.assertTrue(all("liau" not in r.split() for r in rdgs), f"{w}: {rdgs}")

        for w, expected_rdg in (
            ("瞭解", "liau cia"),
            ("不了解", "peq liau cia"),
            ("了結", "liau ciq"),
            ("未了", "vi liau"),
            ("終了", "tson liau"),
            ("知了", "tsy liau"),
            ("秦吉了", "zin ciq liau"),
            ("白了了", "baq liau liau"),
            ("受不了", "zeu peq liau"),
            ("用弗了", "yon veq liau"),
        ):
            rdgs = [r[0] for r in self.db.execute("SELECT reading FROM entry WHERE text = ?", (w,)).fetchall()]
            self.assertIn(expected_rdg, rdgs, w)

        # 3. 非吳語北方兒化（兒=er）與上游碎裂語料已剔除，吳語小稱（ng/gni）與詞彙 er 保留
        for dropped in (
            "事兒", "沒事兒", "點兒", "一點兒", "玩兒", "玩意兒", "一會兒", "蹦兒", "女孩兒", "這兒",
            "整句輸入了", "淮語吧", "呢稱", "生光的滑", "懷疑伊呢", "電腦個問題",
            "了游", "了戲", "很了", "最了", "日她", "一他", "句你", "說這", "的基礎上",
        ):
            self.assertIsNone(
                self.db.execute("SELECT 1 FROM entry WHERE text = ?", (dropped,)).fetchone(),
                dropped,
            )
        # 這兒 仍保留於 mandarin 反查與 suggestion 地道推薦觸發
        self.assertIsNotNone(self.db.execute("SELECT 1 FROM mandarin WHERE text = '這兒'").fetchone())

        for wu_dim, expected_rdg in (
            ("小囡兒", "siau noe ng"),
            ("貓兒頭生活", "mau gni deu sen weq"),
            ("隔鑊頭飯兒", "kaq ghoq deu vae ng"),
            ("扒兒手", "bo ng seu"),
        ):
            rdgs = [r[0] for r in self.db.execute("SELECT reading FROM entry WHERE text = ?", (wu_dim,)).fetchall()]
            self.assertIn(expected_rdg, rdgs, wu_dim)
            self.assertTrue(all("er" not in r.split() for r in rdgs), f"{wu_dim}: {rdgs}")

        for kept_er in ("兒子", "女兒", "兒童", "嬰兒", "幼兒園", "兒科", "正兒八經"):
            self.assertIsNotNone(
                self.db.execute("SELECT 1 FROM entry WHERE text = ?", (kept_er,)).fetchone(),
                kept_er,
            )

        # 4. 可拆解 2+2 essay 四字詞（如「一定程度」「一段時間」「有關部門」「這個問題」「工作人員」「主要原因」「生活水平」）不再冗餘佔用 entry；
        #    而帶專業領域標籤者（如「解決方案」屬 computing,business）保留以完整匯出領域詞包
        for decomposed in ("一定程度", "一段時間", "有關部門", "這個問題", "工作人員", "主要原因", "生活水平"):
            self.assertIsNone(
                self.db.execute("SELECT 1 FROM entry WHERE text = ?", (decomposed,)).fetchone(),
                decomposed,
            )
        self.assertEqual(
            self.db.execute("SELECT domain FROM entry WHERE text = '解決方案'").fetchone()[0],
            "computing,business",
        )
        for fixed_kept in ("有限公司", "中華民族", "改革開放", "不可思議"):
            self.assertIsNotNone(
                self.db.execute("SELECT 1 FROM entry WHERE text = ?", (fixed_kept,)).fetchone(),
                fixed_kept,
            )

    def test_sonorant_devoicing_and_gnie_restored(self):
        # 全庫不應再殘留 yahwe 誤轉的 nie 音節
        bad_nie = self.db.execute(
            "SELECT COUNT(*) FROM entry WHERE ' ' || reading || ' ' LIKE '% nie %'"
        ).fetchone()[0]
        self.assertEqual(bad_nie, 0)

        def rows_for(word):
            return {
                r[0]: r[1]
                for r in self.db.execute("SELECT reading, yinping FROM entry WHERE text = ?", (word,)).fetchall()
            }

        for ch in ("捻", "拈", "妍", "撚", "攆", "碾", "蹍", "蹨"):
            rs = rows_for(ch)
            self.assertIn("gnie", rs, ch)
            self.assertNotIn("nie", rs, ch)
        for t1_ch in ("捻", "拈", "妍"):
            self.assertEqual(rows_for(t1_ch)["gnie"] & 1, 1, t1_ch)

        # 粘（gní / gni + tsóe）、黏（gní / gni）、研（gní / gni）、研究（gní cieu）、瞄（miáu / miau）
        self.assertEqual(rows_for("粘"), {"gnie": 65537, "tsoe": 1})
        self.assertEqual(rows_for("黏"), {"gnie": 65537})
        self.assertEqual(rows_for("研"), {"gnie": 65537})
        self.assertEqual(rows_for("研究"), {"gnie cieu": 1})
        self.assertEqual(rows_for("瞄")["miau"], 65537)
        self.assertEqual(rows_for("苗")["miau"], 0)

        # 成音節鼻音保留各自陰平／陽調狀態
        self.assertEqual(rows_for("嗯")["n"], 1)
        self.assertEqual(rows_for("嗯")["ng"], 1)
        self.assertEqual(rows_for("唔"), {"ng": 0, "n": 1})
        self.assertEqual(rows_for("俉"), {"n": 0})
        self.assertEqual(rows_for("爾")["n"], 0)
        self.assertEqual(rows_for("姆")["m"], 65537)
        self.assertEqual(rows_for("嘸")["m"], 0)

    def test_mianban_st_preservation_and_non_censoring_cleanup(self):
        # 1. 「麪」已全部正規化為「麵」，且「面板」未被吞併，與「麵板」皆可用 miepae / mipe 查得；
        #    「冷面」已併入「冷麵」，「克制」已併入「剋制」，「不准／不準」與「卷子／捲子」各留獨立詞條
        self.assertEqual(self.db.execute("SELECT COUNT(*) FROM entry WHERE text LIKE '%麪%'").fetchone()[0], 0)
        for w in ("面板", "麵板", "冷麵", "剋制", "不准", "不準", "卷子", "捲子", "歌后", "才能"):
            self.assertIsNotNone(self.db.execute("SELECT 1 FROM entry WHERE text = ?", (w,)).fetchone(), w)
        for merged_simp in ("冷面", "克制", "蛋卷"):
            self.assertIsNone(self.db.execute("SELECT 1 FROM entry WHERE text = ?", (merged_simp,)).fetchone(), merged_simp)
        mianban_r = [r[0] for r in self.db.execute("SELECT reading FROM entry WHERE text = '面板'").fetchall()]
        self.assertIn("mie pae", mianban_r)

        # 2. 實詞異寫組（[keq_soe] 合算/佮算/格算）帶 [...] fw_tag 且只含正確讀音、同時不寫入 function_word 虛詞表
        for w in ("合算", "佮算", "格算"):
            tags = {r[0] for r in self.db.execute("SELECT fw_tag FROM entry WHERE text = ?", (w,)).fetchall()}
            self.assertIn("[keq_soe]", tags, w)
            rdgs = {r[0] for r in self.db.execute("SELECT reading FROM entry WHERE text = ?", (w,)).fetchall()}
            self.assertEqual(rdgs, {"keq soe", "kaq soe"}, f"{w}: {rdgs}")
        for w in ("戇大", "戇度", "戇徒"):
            rdgs = {r[0] for r in self.db.execute("SELECT reading FROM entry WHERE text = ?", (w,)).fetchall()}
            self.assertEqual(rdgs, {"gaon du"}, f"{w}: {rdgs}")
        self.assertEqual(
            {r[0] for r in self.db.execute("SELECT reading FROM entry WHERE text = '鬧猛'").fetchall()},
            {"nau man"},
        )
        self.assertEqual(
            {r[0] for r in self.db.execute("SELECT reading FROM entry WHERE text = '鬧忙'").fetchall()},
            {"nau maon"},
        )
        self.assertIsNone(self.db.execute("SELECT 1 FROM function_word WHERE tag = '[keq_soe]'").fetchone())

        # 3. 不做道德審查：保留基礎詞「支畜」「支那」，僅移除可拆組合、碎裂 *的 及論壇複合詞
        for kept in ("支畜", "支那", "下載", "地址", "百度", "貼吧", "一的的"):
            self.assertIsNotNone(self.db.execute("SELECT 1 FROM entry WHERE text = ?", (kept,)).fetchone(), kept)
        for dropped in ("香港支畜", "台灣支畜", "中的", "最重要的", "要不的", "下載地址", "百度貼吧", "點擊率"):
            self.assertIsNone(self.db.execute("SELECT 1 FROM entry WHERE text = ?", (dropped,)).fetchone(), dropped)

    def test_mandarin_haipai_and_english_tables(self):
        for word, expected_py in [
            ("殟塞", "wo se"),
            ("軋鬧猛", "ga nao meng"),
            ("弄堂", "long dang"),
            ("銅鈿", "dong di"),
            ("難爲情", "nan wei jing"),
            ("物事", "me si"),
            ("物事", "wu shi"),
            ("辰光", "zen guang"),
            ("十三點", "ze san di"),
        ]:
            row = self.db.execute(
                "SELECT score FROM mandarin WHERE text = ? AND pinyin = ?",
                (word, expected_py),
            ).fetchone()
            self.assertIsNotNone(row, f"Missing Haipai {word} ({expected_py})")
        for word, forbidden_py in [("物事", "me shi"), ("冊那", "che na"), ("十三點", "shi san di")]:
            self.assertIsNone(
                self.db.execute("SELECT 1 FROM mandarin WHERE text = ? AND pinyin = ?", (word, forbidden_py)).fetchone()
            )
        self.assertGreaterEqual(self.db.execute("SELECT COUNT(*) FROM english").fetchone()[0], 10_000)
        self.assertEqual(
            self.db.execute("SELECT COALESCE(text, key) FROM english WHERE key = 'iphone'").fetchone(),
            ("iPhone",),
        )


if __name__ == "__main__":
    unittest.main()
