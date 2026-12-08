import os
import sqlite3
import unittest

from build_navi_t9 import (
    T9_DB_OUT,
    adjust_t9_score,
    pack_t9_int64,
    qian_first_letter,
    to_t9_digits,
)


class BuildNaviT9Tests(unittest.TestCase):
    def test_to_t9_digits_and_packing(self):
        self.assertEqual(to_t9_digits("non hau"), "666428")
        self.assertEqual(to_t9_digits("zaon he"), "926643")
        k1 = pack_t9_int64("64")
        k2 = pack_t9_int64("642")
        self.assertGreater(k1, 0)
        self.assertNotEqual(k1, k2)
        # 同長度保持嚴格單調遞增（支援前綴閉區間查詢）
        self.assertLess(pack_t9_int64("666422"), pack_t9_int64("666428"))
        self.assertLess(pack_t9_int64("666428"), pack_t9_int64("666499"))
        # 超長 >= 20 位走 61-bit FNV-1a 雜湊且置 bit 61
        long_key = pack_t9_int64("2" * 22)
        self.assertTrue((long_key & (1 << 61)) != 0)

    def test_colloquial_score_calibration(self):
        self.assertLess(adjust_t9_score("與", 13000, 1, None), 11000)
        self.assertGreater(adjust_t9_score("雨", 11500, 1, None), 12000)
        self.assertLessEqual(adjust_t9_score("飯", 17600, 1, None), 17800)
        # 多字詞與帶虛詞標籤詞條保持原分不動
        self.assertEqual(adjust_t9_score("與共", 9000, 2, None), 9000)
        self.assertEqual(adjust_t9_score("弗", 15000, 1, "{veq}"), 15000)

    def test_qian_first_letter(self):
        self.assertEqual(qian_first_letter("zaon"), "s")
        self.assertEqual(qian_first_letter("he"), "h")
        self.assertEqual(qian_first_letter("gnin"), "n")
        self.assertEqual(qian_first_letter("chiq"), "q")

    def test_generated_t9_sqlite_integrity(self):
        self.assertTrue(os.path.exists(T9_DB_OUT), f"Missing {T9_DB_OUT}")
        size_mb = os.path.getsize(T9_DB_OUT) / (1024 * 1024)
        self.assertLess(size_mb, 17.0)

        conn = sqlite3.connect(f"file:{T9_DB_OUT}?mode=ro", uri=True)
        try:
            cnt = conn.execute("SELECT COUNT(*) FROM t9_entry").fetchone()[0]
            self.assertGreater(cnt, 200_000)
            syl_cnt = conn.execute("SELECT COUNT(*) FROM t9_syllable").fetchone()[0]
            self.assertGreater(syl_cnt, 450)
            md_cnt = conn.execute("SELECT COUNT(*) FROM t9_mandarin").fetchone()[0]
            self.assertGreater(md_cnt, 50_000)

            non_hau_key = pack_t9_int64(to_t9_digits("nonhau"))
            rows = conn.execute(
                "SELECT text FROM t9_entry WHERE k_wugniu = ? ORDER BY score DESC LIMIT 5",
                (non_hau_key,),
            ).fetchall()
            texts = [r[0] for r in rows]
            self.assertIn("儂好", texts)

            dong_xi_key = pack_t9_int64(to_t9_digits("dongxi"))
            md_rows = conn.execute(
                "SELECT text FROM t9_mandarin WHERE k_py = ? ORDER BY score DESC LIMIT 5",
                (dong_xi_key,),
            ).fetchall()
            self.assertIn("東西", [r[0] for r in md_rows])

            # 錢拼首字母簡拼索引（上海 shang he → sh → 74）
            sh_qian_init = pack_t9_int64("74")
            qian_rows = conn.execute(
                "SELECT text FROM t9_entry WHERE k_init_qian = ? ORDER BY score DESC LIMIT 32",
                (sh_qian_init,),
            ).fetchall()
            self.assertIn("上海", [r[0] for r in qian_rows])

            # R1 / R2 同步驗證：好耶已移除、好 (428) 與 呀 (42) 保留、自家僅存 zy ka (9952) 無 zy cia (99242)、大家 da ka 分數高於 da cia
            self.assertIsNone(conn.execute("SELECT 1 FROM t9_entry WHERE text = '好耶'").fetchone())
            self.assertIsNotNone(
                conn.execute(
                    "SELECT 1 FROM t9_entry WHERE k_wugniu = ? AND text = '好'",
                    (pack_t9_int64("428"),),
                ).fetchone()
            )
            self.assertIsNotNone(
                conn.execute(
                    "SELECT 1 FROM t9_entry WHERE k_wugniu = ? AND text = '呀'",
                    (pack_t9_int64("42"),),
                ).fetchone()
            )
            zijia_rows = conn.execute(
                "SELECT k_wugniu, score FROM t9_entry WHERE text = '自家'"
            ).fetchall()
            self.assertEqual([r[0] for r in zijia_rows], [pack_t9_int64("9952")])
            self.assertIsNone(
                conn.execute(
                    "SELECT 1 FROM t9_entry WHERE k_wugniu = ? AND text = '自家'",
                    (pack_t9_int64("99242"),),
                ).fetchone()
            )
            da_ka_score = conn.execute(
                "SELECT score FROM t9_entry WHERE k_wugniu = ? AND text = '大家'",
                (pack_t9_int64("3252"),),
            ).fetchone()
            da_cia_score = conn.execute(
                "SELECT score FROM t9_entry WHERE k_wugniu = ? AND text = '大家'",
                (pack_t9_int64("32242"),),
            ).fetchone()
            self.assertIsNotNone(da_ka_score)
            self.assertIsNotNone(da_cia_score)
            self.assertGreater(da_ka_score[0], da_cia_score[0])

            # F6 / F7 九鍵同步驗證：單字（个、㑚、𡍲、𠲎、嫑、𡢿）、多音詞、海派詞條（殟塞、軋鬧猛）均進入 t9_mandarin
            for ch in ("个", "㑚", "𡍲", "𠲎", "嫑", "𡢿"):
                self.assertIsNotNone(
                    conn.execute("SELECT 1 FROM t9_mandarin WHERE text = ? LIMIT 1", (ch,)).fetchone(),
                    f"Missing single char {ch} in t9_mandarin",
                )
            for py, expected_word in [
                ("shuijiao", "睡覺"),
                ("shenme", "什麼"),
                ("juese", "角色"),
                ("wose", "殟塞"),
                ("ganaomeng", "軋鬧猛"),
                ("chaitou", "差頭"),
            ]:
                k = pack_t9_int64(to_t9_digits(py))
                rows = [
                    r[0]
                    for r in conn.execute(
                        "SELECT text FROM t9_mandarin WHERE k_py = ? ORDER BY score DESC LIMIT 10",
                        (k,),
                    ).fetchall()
                ]
                self.assertIn(expected_word, rows, f"Missing {expected_word} in t9_mandarin for {py}")

            for blocked in ("伊面", "了去", "了話", "但在", "回覆日期"):
                self.assertIsNone(
                    conn.execute("SELECT 1 FROM t9_mandarin WHERE text = ? LIMIT 1", (blocked,)).fetchone(),
                    f"Blocked item {blocked} leaked into t9_mandarin",
                )
            self.assertIsNone(
                conn.execute("SELECT 1 FROM t9_mandarin WHERE text = '樓主' AND dom_id IS NULL LIMIT 1").fetchone(),
                "Forum noise 樓主 leaked into default (non-domain) t9_mandarin",
            )
        finally:
            conn.close()


if __name__ == "__main__":
    unittest.main()
