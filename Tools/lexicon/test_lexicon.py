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


class ReadingOverrideTests(unittest.TestCase):
    def test_drop_demote_prefer(self):
        import tempfile
        data = {
            "昨日": [{"pron": "zoq gniq", "weight": 100, "pct": True, "source": "extra"},
                     {"pron": "zoq zeq", "weight": 100, "pct": True, "source": "wuphin"}],
            "拖": [{"pron": "thu", "weight": 100, "pct": True, "source": "zaonhe"},
                   {"pron": "tha", "weight": 2, "pct": True, "source": "zaonhe"}],
            "孤": [{"pron": "ku", "weight": 100, "pct": True, "source": "zaonhe"}],
        }
        with tempfile.TemporaryDirectory() as d:
            with open(os.path.join(d, "reading_overrides.tsv"), "w", encoding="utf-8") as f:
                f.write("text\treading\taction\tweight\tnote\n昨日\tzoq zeq\tdrop\t\t\n拖\ttha\tprefer\t\t\n孤\tku\tdrop\t\t\n")
            old, B.EXTRA = B.EXTRA, d
            try:
                B.apply_reading_overrides(data)
            finally:
                B.EXTRA = old
        self.assertEqual([e["pron"] for e in data["昨日"]], ["zoq gniq"])
        self.assertEqual({e["pron"]: e["weight"] for e in data["拖"]}, {"thu": 90.0, "tha": 100.0})
        self.assertEqual(len(data["孤"]), 1)  # 唯一讀音不刪


class SourceNormalizationTests(unittest.TestCase):
    def test_simplified_preserves_go_inside_phrases(self):
        table, invariant = B.load_t2s()
        self.assertNotIn("箇", table)
        for original, expected in (("箇", "箇"), ("个", "个"), ("箇個", "箇个"),
                                   ("儂箇个", "侬箇个"), ("箇𡍲", "箇𡍲")):
            self.assertEqual(B.to_simplified(original, table, invariant, max(map(len, table))), expected)

    def test_zaonhe_normalization_is_syllable_scoped(self):
        # -ae 在源層保留（siaukasan 用），Navi 索引時才併入 -e
        self.assertEqual(B.normalize_source_reading(B.ZAONHE_SRC, "zhiun mhon ngae"), "ziun mhon ngae")
        self.assertEqual(W.index_reading("mhon ngae"), ["mon", "ngae"])  # 索引保留 -ae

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
                 "cie": "cie", "lae": "le", "taeh": "taeq", "tzyu": "tsy", "syu": "sy", "zia": "zia", "zhia": "zia",
                 "yuin": "yun", "ciuih": "ciuq"}
        for src, want in cases.items():
            self.assertEqual(R.rules(src), want, src)

    def test_tone1_digit_becomes_yinping(self):
        conv = R.RimeConverter({}, {})
        pron, bad = conv.reading("tzy1 lih")
        self.assertEqual(bad, [])
        self.assertEqual(pron, "tsý liq")
        self.assertEqual(W.yinping_mask(pron), 1)
        self.assertEqual(W.display_reading(pron), "tsy liq")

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

    def test_schema_v3_slimming_and_expression_index(self):
        entry_cols = {r[1] for r in self.db.execute("PRAGMA table_info(entry)")}
        self.assertFalse({"key", "era", "register"} & entry_cols)
        mandarin_cols = {r[1] for r in self.db.execute("PRAGMA table_info(mandarin)")}
        self.assertNotIn("key", mandarin_cols)
        plan = " ".join(
            str(x) for row in self.db.execute(
                "EXPLAIN QUERY PLAN SELECT text, COALESCE(simp, text), pinyin, score FROM mandarin WHERE replace(pinyin, ' ', '') = ? ORDER BY score DESC LIMIT 5",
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

        # 書面祈使「勿」（含並存「勿動／勿論」）、時間詞尾「昨日搭」、「𡢿指」、非方位「大衝浪」、專名譯名「以弗所／箇中／調撥」零誤傷
        for preserved in ("勿擾", "請勿", "切勿", "勿忘", "勿動", "勿論", "少安勿躁",
                          "昨日搭", "前日子搭", "𡢿指", "悲哀", "搭車", "瞎七搭八", "嘮叨", "調撥"):
            r = row_for(preserved)
            self.assertIsNotNone(r, preserved)
            self.assertIsNone(r[2], preserved)
        surf = row_for("大衝浪")
        self.assertIsNotNone(surf)
        self.assertIsNone(surf[2])
        ephesus = row_for("以弗所")
        self.assertIsNotNone(ephesus)
        self.assertIsNone(ephesus[2])
        self.assertIsNone(row_for("以勿所"))


if __name__ == "__main__":
    unittest.main()
