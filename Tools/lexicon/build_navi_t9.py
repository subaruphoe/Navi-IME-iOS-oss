#!/usr/bin/env python3
"""
建立 Navi 九鍵（T9）專用精簡詞庫：
  Sources/NaviLexiconData/Resources/navi.sqlite → Sources/NaviLexiconData/Resources/navi_t9.sqlite

設計原則：
  1. 與 26 鍵主詞庫 `navi.sqlite` 100% 獨立隔離（主詞庫語料權重零改動）；
  2. 剔除普通話 13 萬條大表、`t2s`、`suggestion`、`function_word` 等已在主引擎常駐的數據，
     以 2-byte 音節字典 BLOB + 64-bit 無損整數 T9 鍵 `k_wugniu`（三套方案統一經執行期 `acceptableInputs` 映射至底層粗桶）
     + 2–5 字首字母簡拼 Partial Index（`k_init` / `k_init_qian`），將體積控制在 ~12MB；
  3. 完整支援三套拼音方案（吳語學堂、吳語協會式、錢乃榮方案）、自訂入聲韻尾、簡打與尖團／口音合流；
  4. 針對九鍵高重碼環境執行單字口語度校準（壓制書面文言虛字與非吳語核心官話單字動詞，護航高頻滬語口語單字）。

用法：python3 Tools/lexicon/build_navi_t9.py
"""
from __future__ import annotations

import hashlib
import os
import sqlite3
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import wugniu_core as W  # noqa: E402

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
_ANDROID_ASSETS = os.path.join(ROOT, "app", "src", "main", "assets")
MAIN_DB = (
    os.path.join(_ANDROID_ASSETS, "navi.sqlite")
    if os.path.isdir(_ANDROID_ASSETS)
    else os.path.join(ROOT, "Sources", "NaviLexiconData", "Resources", "navi.sqlite")
)
T9_DB_OUT = (
    os.path.join(_ANDROID_ASSETS, "navi_t9.sqlite")
    if os.path.isdir(_ANDROID_ASSETS)
    else os.path.join(ROOT, "Sources", "NaviLexiconData", "Resources", "navi_t9.sqlite")
)

T9_TRANS = str.maketrans("abcdefghijklmnopqrstuvwxyz", "22233344455566677778889999")

# 九鍵單字口語度校準（僅作用於獨立的 navi_t9.sqlite，不影響 26 鍵主詞庫）：
# 1. 純文言虛字在九鍵單音節桶中極易藉書面語頻率霸佔榜首（如 yu「與/於」壓「雨/魚」），溫和降權
LITERARY_SINGLE_CHAR_PENALTIES = {
    "與": -2600, "於": -2500, "之": -2600, "其": -2200, "乃": -2400,
    "亦": -2600, "焉": -2800, "矣": -2800, "爾": -2600, "汝": -2800,
    "吾": -2600, "予": -2400, "豈": -2400, "遂": -2500, "輒": -2600,
    "頗": -2000, "甚": -2000, "皆": -2200, "悉": -2400, "俱": -2200,
}

# 2. 官話專屬高頻單字動詞在九鍵同音/同碼競爭中易截胡滬語核心字（如「找 tsau」截胡「早 tsau」），溫和降權
MANDARIN_COLLIDING_SINGLE_CHAR_PENALTIES = {
    "找": -1800,
    "吃": -1400,
    "喝": -1500,
    "藏": -1200,
}

# 3. 滬語日常高頻單字微幅護航（嚴格保證調整後遠低於 segment_penalty ≈ 19000，不破壞多字成詞）
WU_COLLOQUIAL_SINGLE_CHAR_BOOSTS = {
    "飯": 950,
    "麵": 900,
    "喫": 900,
    "冷": 850,
    "熱": 750,
    "好": 700,
    "早": 700,
    "雨": 900,
    "記": 750,
    "得": 750,
    "轉": 600,
    "尋": 800,
    "汏": 800,
    "囥": 800,
    "睏": 800,
}

WU_CORE_MULTI_CHAR_BOOSTS = {
    "上海": 1900,
    "上海閒話": 1500,
}

TSIEDOE_RULES = [("tshi", "chi"), ("tsi", "ci"), ("si", "shi"), ("zi", "zhi")]


def to_t9_digits(alpha_str: str) -> str:
    return "".join(ch.translate(T9_TRANS) for ch in alpha_str.lower() if "a" <= ch <= "z")


def pack_t9_int64(digits: str) -> int:
    """將 '2'..'9' 組成的 T9 數字串編碼為正 64-bit 整數（與 Swift Wugniu.packT9Key 嚴格一致）：
    - 長度 1..19：無損編碼 `(length << (3 * length)) | oct_digits`（最高佔 4 + 57 = 61 bits，零碰撞）；
    - 長度 >= 20：置 bit 61 並使用 61-bit FNV-1a 雜湊。"""
    n = len(digits)
    if n == 0:
        return 0
    if n <= 19:
        val = n
        for ch in digits:
            val = (val << 3) | (ord(ch) - 50)
        return val
    h = 14695981039346656037
    for ch in digits:
        h ^= ord(ch)
        h = (h * 1099511628211) & 0x1FFFFFFFFFFFFFFF
    return (1 << 61) | h


def qian_first_letter(raw_syl: str) -> str:
    """推導單音節在錢乃榮方案（新派團音基準）下的首字母，供九鍵 2–5 字錢拼首字母簡拼索引使用。"""
    s = W.index_syllable(raw_syl)
    if s.startswith("wue"):
        s = "we" + s[3:]
    for jian, tuan in TSIEDOE_RULES:
        if s.startswith(jian):
            s = tuan + s[len(jian):]
            break
    if s.startswith(("gn", "kn")):
        return "n"
    if s.startswith("gh"):
        return "h"
    if s.startswith("ch"):
        return "q"
    if s.startswith("c"):
        return "j"
    if s.startswith("sh"):
        return "x"
    if s.startswith("zh"):
        return "x"
    if s.startswith("z"):
        return "s"
    if s.startswith("tsh"):
        return "c"
    if s.startswith("ts"):
        return "z"
    if s.startswith("ph"):
        return "p"
    if s.startswith("th"):
        return "t"
    if s.startswith("kh"):
        return "k"
    if s.startswith("p"):
        return "b"
    if s.startswith("t"):
        return "d"
    if s.startswith("k"):
        return "g"
    if s.startswith("v"):
        return "f"
    if s.startswith("i"):
        return "y"
    if s.startswith("u"):
        return "w"
    return s[0] if s else ""


def adjust_t9_score(text: str, score: int, scount: int, fw_tag: str | None) -> int:
    if fw_tag is not None:
        return score
    if scount >= 2:
        multi_boost = WU_CORE_MULTI_CHAR_BOOSTS.get(text, 0)
        return score + multi_boost if multi_boost else score
    delta = LITERARY_SINGLE_CHAR_PENALTIES.get(text, 0)
    delta += MANDARIN_COLLIDING_SINGLE_CHAR_PENALTIES.get(text, 0)
    delta += WU_COLLOQUIAL_SINGLE_CHAR_BOOSTS.get(text, 0)
    if delta == 0:
        return score
    # 單字分數上限嚴格鎖定在 17800 (< segment_penalty 19000)，確保絕不拆碎正常雙字詞
    return min(17800, max(500, score + delta))


def build_t9_sqlite(src_path: str = MAIN_DB, out_path: str = T9_DB_OUT) -> None:
    if not os.path.exists(src_path):
        raise FileNotFoundError(f"找不到主詞庫 {src_path}，請先確認 navi.sqlite 存在。")

    tmp_path = out_path + ".tmp"
    if os.path.exists(tmp_path):
        os.remove(tmp_path)

    src = sqlite3.connect(f"file:{src_path}?mode=ro", uri=True)
    rows = src.execute(
        "SELECT text, reading, score, syllable_count, yinping, fw_tag, source, domain, fuzzy_key, initials FROM entry"
    ).fetchall()
    has_wu_text = "wu_text" in {r[1] for r in src.execute("PRAGMA table_info(mandarin)")}
    if has_wu_text:
        md_rows = src.execute(
            "SELECT text, pinyin, wu_text, score, domain, initials FROM mandarin ORDER BY score DESC"
        ).fetchall()
    else:
        wu_entry_texts = {r[0] for r in rows if r[6] in ("extra", "manual", "zaonhe", "fw")}
        raw_md_rows = src.execute(
            "SELECT text, pinyin, score, domain, initials FROM mandarin ORDER BY score DESC"
        ).fetchall()
        md_rows = [(r[0], r[1], r[0] if r[0] in wu_entry_texts else None, r[2], r[3], r[4]) for r in raw_md_rows]
    py_syl_rows = src.execute("SELECT text FROM pinyin_syllable ORDER BY text").fetchall()
    log_total_row = src.execute("SELECT v FROM meta WHERE k = 'log_total'").fetchone()
    log_total = log_total_row[0] if log_total_row else "19000"
    src.close()

    syl_vocab: dict[str, int] = {}
    py_vocab: dict[str, int] = {r[0]: idx for idx, r in enumerate(py_syl_rows)}
    fw_vocab: dict[str, int] = {}
    dom_vocab: dict[str, int] = {}

    for r in rows:
        for s in r[1].split(" "):
            if s not in syl_vocab:
                syl_vocab[s] = len(syl_vocab)
        if r[5] and r[5] not in fw_vocab:
            fw_vocab[r[5]] = len(fw_vocab) + 1
        if r[7] and r[7] not in dom_vocab:
            dom_vocab[r[7]] = len(dom_vocab) + 1

    for _, py_str, _, _, dom, _ in md_rows:
        for ps in py_str.split(" "):
            if ps and ps not in py_vocab:
                py_vocab[ps] = len(py_vocab)
        if dom and dom not in dom_vocab:
            dom_vocab[dom] = len(dom_vocab) + 1

    dst = sqlite3.connect(tmp_path)
    dst.executescript(
        """
        PRAGMA page_size = 4096;
        PRAGMA journal_mode = OFF;
        PRAGMA synchronous = OFF;

        CREATE TABLE meta (k TEXT PRIMARY KEY, v TEXT NOT NULL) WITHOUT ROWID;
        CREATE TABLE t9_syllable (id INTEGER PRIMARY KEY, text TEXT NOT NULL) WITHOUT ROWID;
        CREATE TABLE t9_py_syllable (id INTEGER PRIMARY KEY, text TEXT NOT NULL) WITHOUT ROWID;
        CREATE TABLE t9_fw_tag (id INTEGER PRIMARY KEY, tag TEXT NOT NULL) WITHOUT ROWID;
        CREATE TABLE t9_domain (id INTEGER PRIMARY KEY, name TEXT NOT NULL) WITHOUT ROWID;

        CREATE TABLE t9_entry (
          id INTEGER PRIMARY KEY,
          text TEXT NOT NULL,
          rdg BLOB NOT NULL,
          score INTEGER NOT NULL,
          yinping INTEGER,
          fw_id INTEGER,
          dom_id INTEGER,
          curated INTEGER,
          k_wugniu INTEGER NOT NULL,
          k_init INTEGER,
          k_init_qian INTEGER
        );

        CREATE INDEX idx_t9_wugniu ON t9_entry(k_wugniu, score DESC);
        CREATE INDEX idx_t9_init ON t9_entry(k_init, score DESC) WHERE k_init IS NOT NULL;
        CREATE INDEX idx_t9_init_qian ON t9_entry(k_init_qian, score DESC) WHERE k_init_qian IS NOT NULL;

        CREATE TABLE t9_mandarin (
          id INTEGER PRIMARY KEY,
          text TEXT NOT NULL,
          py BLOB NOT NULL,
          score INTEGER NOT NULL,
          dom_id INTEGER,
          k_py INTEGER NOT NULL,
          k_init INTEGER
        );

        CREATE INDEX idx_t9_md_py ON t9_mandarin(k_py, score DESC);
        CREATE INDEX idx_t9_md_init ON t9_mandarin(k_init, score DESC) WHERE k_init IS NOT NULL;
        """
    )

    dst.execute("INSERT INTO meta VALUES ('schema_version', '2')")
    dst.execute("INSERT INTO meta VALUES ('log_total', ?)", (str(log_total),))
    dst.executemany("INSERT INTO t9_syllable VALUES (?, ?)", [(idx, s) for s, idx in syl_vocab.items()])
    dst.executemany("INSERT INTO t9_py_syllable VALUES (?, ?)", [(idx, s) for s, idx in py_vocab.items()])
    dst.executemany("INSERT INTO t9_fw_tag VALUES (?, ?)", [(idx, t) for t, idx in fw_vocab.items()])
    dst.executemany("INSERT INTO t9_domain VALUES (?, ?)", [(idx, d) for d, idx in dom_vocab.items()])

    curated_set = {"zaonhe", "suwu", "extra", "fw", "manual", "rime"}
    batch = []
    for txt, rdg, sc, scnt, yp, tag, src_name, dom, fk, ini in rows:
        adj_sc = adjust_t9_score(txt, sc, scnt, tag)
        rdg_bytes = bytearray()
        syls = rdg.split(" ")
        for s in syls:
            idx = syl_vocab[s]
            rdg_bytes.append((idx >> 8) & 0xFF)
            rdg_bytes.append(idx & 0xFF)

        kw = pack_t9_int64(to_t9_digits(fk))

        # 僅為 2~5 字常用多音節詞建立九鍵首字母簡拼索引（大幅瘦身索引體積並避免低頻合成詞噪音）
        k_init = None
        k_init_qian = None
        if 2 <= scnt <= 5 and adj_sc >= 6500 and len(ini) == scnt:
            k_init = pack_t9_int64(to_t9_digits(ini))
            qian_ini = "".join(qian_first_letter(s) for s in syls)
            if len(qian_ini) == scnt:
                kq_ini = pack_t9_int64(to_t9_digits(qian_ini))
                if kq_ini != k_init:
                    k_init_qian = kq_ini

        batch.append(
            (
                txt,
                bytes(rdg_bytes),
                adj_sc,
                yp if yp != 0 else None,
                fw_vocab[tag] if tag else None,
                dom_vocab[dom] if dom else None,
                1 if src_name in curated_set else None,
                kw,
                k_init,
                k_init_qian,
            )
        )

    dst.executemany(
        """INSERT INTO t9_entry(
             text, rdg, score, yinping, fw_id, dom_id, curated, k_wugniu, k_init, k_init_qian
           ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)""",
        batch,
    )

    # 建立普通話反查九鍵表（單字每音節取前 28 個常用字剔除罕用擴展字，多音節保留常用詞與全部帶滬語推薦映射詞，體積緊湊 <16MB）
    md_single_per_py: dict[str, int] = {}
    md_batch = []
    for txt, py_str, wu_hint, sc, dom, ini in md_rows:
        py_syls = [s for s in py_str.split(" ") if s]
        scnt = len(py_syls)
        if scnt == 0 or scnt > 6:
            continue
        if scnt == 1:
            if dom is not None:
                continue
            cur_cnt = md_single_per_py.get(py_syls[0], 0)
            if cur_cnt >= 28 and sc < 8500 and not wu_hint:
                continue
            md_single_per_py[py_syls[0]] = cur_cnt + 1
        else:
            if dom is None:
                if wu_hint:
                    if sc < 5800:
                        continue
                elif sc < 7600:
                    continue

        joined_py = "".join(py_syls)
        t9_digits = to_t9_digits(joined_py)
        if not t9_digits:
            continue
        k_py = pack_t9_int64(t9_digits)

        py_bytes = bytearray()
        for ps in py_syls:
            pidx = py_vocab[ps]
            py_bytes.append((pidx >> 8) & 0xFF)
            py_bytes.append(pidx & 0xFF)

        k_md_init = None
        if 2 <= scnt <= 5 and (sc >= 7200 or wu_hint) and ini and len(ini) == scnt:
            ini_digits = to_t9_digits(ini)
            if len(ini_digits) == scnt:
                k_md_init = pack_t9_int64(ini_digits)

        md_batch.append(
            (
                txt,
                bytes(py_bytes),
                sc,
                dom_vocab[dom] if dom else None,
                k_py,
                k_md_init,
            )
        )

    dst.executemany(
        """INSERT INTO t9_mandarin(
             text, py, score, dom_id, k_py, k_init
           ) VALUES (?, ?, ?, ?, ?, ?)""",
        md_batch,
    )
    dst.commit()
    dst.execute("ANALYZE")
    dst.commit()
    dst.execute("VACUUM")
    dst.close()

    os.replace(tmp_path, out_path)
    size_mb = os.path.getsize(out_path) / (1024 * 1024)
    with open(out_path, "rb") as f:
        md5 = hashlib.md5(f.read()).hexdigest()
    print(
        f"[build_navi_t9] wrote {out_path} ({len(batch)} wu + {len(md_batch)} mandarin entries, {size_mb:.2f} MB, md5={md5})",
        file=sys.stderr,
    )


if __name__ == "__main__":
    build_t9_sqlite()
