#!/usr/bin/env python3
"""
建 Navi 詞庫：Data/sources/** → Data/build/navi.sqlite（+ 可 diff 的 TSV）。

步驟 1–6 移植自 zaonheghaegho-siaukasan/build_dict.py（行為保持一致）：
  1. wugniu_zaonhe_dic.yaml（主源，人工校對的字/詞讀音＋權重）
  1.5 同源重複讀音合併（陰化寫法優先）
  2–3. wugniu_suwu.dict.yaml 補陰平標記與缺失讀音
  4. wuphin 詞/短語/地名表：用各字默認讀音拼合（合成讀音，權重 50）
  5. 人工條目
  6. ie → i 合併（保留「廿」）
Navi 新增：
  7. Data/extra/*.tsv：補充詞庫、虛詞異寫組
  8. 詞頻：essay.txt（Rime 語料）作為同音詞排序的代理詞頻
  9. 普通話：luna_pinyin + essay + 專業領域詞庫 → 混打/反查表
  10. wu_colloquial_boost.txt → 滬語常用口語詞加權
  11. OpenCC TS 表 + simp_trad_overrides.json → 繁→簡表
  12. 寫出 SQLite

用法：python3 Tools/lexicon/build_navi.py
"""
import itertools
import json
import math
import os
import re
import sqlite3
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import wugniu_core as W  # noqa: E402
import rime_convert as R  # noqa: E402
import collections  # noqa: E402

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
SRC = os.path.join(ROOT, "Data", "sources")
EXTRA = os.path.join(ROOT, "Data", "extra")
DOMAINS_DIR = os.path.join(ROOT, "Data", "domains")
OUT_DIR = os.path.join(ROOT, "Data", "build")
SQLITE_OUT = os.path.join(ROOT, "Sources", "NaviLexiconData", "Resources", "navi.sqlite")

DOMAIN_PACKS = ("religion", "names", "computing", "science_tech", "business", "law", "medicine")

ZAONHE_SRC = os.path.join(SRC, "wugniu", "wugniu_zaonhe_dic.yaml")
# 上海老派單字表（吳飛得，2019）：取 -ae 韻與噝音 -yu 韻，用來還原來蘭、司書之別
LAUPHA_SRC = os.path.join(SRC, "wugniu", "wugniu_zaonhe_laupha.dict.yaml")
# 先讀取熟語（phrases）與地名（map），再讀取一般詞表（word），確保熟語與地名不被一般詞表吃掉來源標記與文讀優先規則
WORD_SRCS = [os.path.join(SRC, "wugniu", n) for n in
             ("wuphin.phrases.dict.yaml", "wuphin.map.dict.yaml", "wuphin.word.dict.yaml")]
RIME_SRCS = [os.path.join(SRC, "rime", n) for n in ("wugniu_zaonhe.dict.yaml", "yahwe_zaonhe.dict.yaml")]
LUNA_SRC = os.path.join(SRC, "rime", "luna_pinyin.dict.yaml")
ESSAY_SRC = os.path.join(SRC, "rime", "essay.txt")
OVERRIDES = os.path.join(SRC, "siaukasan", "simp_trad_overrides.json")
OPENCC_DIR = os.path.join(SRC, "opencc")

NEW_WORD_WEIGHT = 50
MANUAL_ENTRIES = {
    '壗': [('he', 100)],
    '𡋤': [('he', 100)],
    '垃壗': [('laq he', 100)],
    '垃垓': [('laq ke', 100)],
    '𡍲': [('taq', 100)],
    '丄': [('laon', 100), ('zaon', 50)],
}


def log(*a):
    print(*a, file=sys.stderr)


# 詞表用字標準：傳承字「爲」「裏」（2026-11-08 用戶定）。上游源檔保持原樣，建庫時統一。
VARIANT_NORMALIZE = str.maketrans({"為": "爲", "裡": "裏"})

# 上游語料常見簡轉繁誤轉修正（恢復正確繁體正字）
OVERCONVERTED_WORD_FIXES = {
    "鹹卦": "咸卦",
    "郎鹹平": "郎咸平",
    "餘秋雨": "余秋雨",
    "天後": "天后",
    "後羿": "后羿",
    "老捨": "老舍",
    "丁醜": "丁丑",
    "周傑": "周杰",
    "有雲": "有云",
    "居裏": "居里",
    "克裏": "克里",
    "八裏": "八里",
    "巴釐": "巴厘",
    "般若波羅密": "般若波羅蜜",
    "唸佛": "念佛",
    "唸珠": "念珠",
    "上昇": "上升",
    "提昇": "提升",
    "回昇": "回升",
    "攀昇": "攀升",
    "急昇": "急升",
    "昇值": "升值",
    "昇降": "升降",
    "昇序": "升序",
    "昇高": "升高",
    "以勿所": "以弗所",
}

# 簡繁字形雖滿足 t2s(trad) == simp 但實際為不同詞義的獨立詞條，不可合併
KEEP_DISTINCT_SIMP_WORDS = {
    "下面", "光面", "水面", "生面", "面子",
    "一出", "不干", "相干", "四周", "回合", "制服",
    "天后", "后羿", "老舍", "丁丑", "周杰", "有云",
    "居里", "克里", "八里", "巴厘", "余秋雨", "郎咸平", "咸卦",
    "念佛", "念珠", "上升", "提升", "回升", "攀升", "急升", "升值", "升降", "升序", "升高",
}

NOISY_PREDICTED_SUBSTRS = ("也作", "又作", "亦作", "俗作", "回覆日期", "發表時間", "最後發表", "查看詳細")


def is_noisy_predicted_word(word):
    if word in ("回覆日期", "發表時間", "最後發表", "查看詳細", "樓主"):
        return True
    if len(word) >= 4 and any(m in word for m in NOISY_PREDICTED_SUBSTRS):
        return True
    return False


def normalize_variants(text):
    t = text.translate(VARIANT_NORMALIZE)
    if t.startswith("臺支"):
        t = "台" + t[1:]
    return OVERCONVERTED_WORD_FIXES.get(t, t)


def reading_tone_key(pron):
    return (reading_key(pron), W.yinping_mask(pron))


def load_dropped_words():
    path = os.path.join(EXTRA, "reading_overrides.tsv")
    return {
        normalize_variants(r["text"])
        for r in read_tsv(path)
        if r.get("action", "").strip() == "drop_word" and r.get("text", "").strip()
    }


def apply_reading_overrides(data, applied=None, warn_missing=True):
    """Data/extra/reading_overrides.tsv：人工審核過的讀音修正（drop／drop_word／demote／prefer）。
    讀音按索引形式比對（不分陰平標記、-ae／-e 等），找不到的條目會列出警告。"""
    path = os.path.join(EXTRA, "reading_overrides.tsv")
    done, missing = 0, []
    for idx_row, r in enumerate(read_tsv(path)):
        word, action = normalize_variants(r["text"]), r.get("action", "").strip()
        if action == "drop_word":
            if word in data:
                data.pop(word, None)
                done += 1
                if applied is not None:
                    applied.add(idx_row)
            elif warn_missing and (applied is None or idx_row not in applied):
                missing.append(f"{word}（drop_word 找不到詞條）")
            continue
        key = reading_key(r["reading"])
        entries = data.get(word, [])
        hit = [e for e in entries if reading_key(e["pron"]) == key]
        if not hit and entries:
            folded_key = " ".join(_cal_key(s) for s in r["reading"].split())
            folded_hits = [e for e in entries if " ".join(_cal_key(s) for s in e["pron"].split()) == folded_key]
            # 僅當折疊 -ae/-e、-yu/-y 後唯一命中（不會誤傷同詞內專門區分 -ae 與 -e 的條目）時套用
            if len(folded_hits) >= 1 and len({reading_key(e["pron"]) for e in folded_hits}) == 1:
                hit = folded_hits
        if not hit:
            if warn_missing and (applied is None or idx_row not in applied):
                missing.append(f"{word} {r['reading']}")
            continue
        if action == "drop":
            if len(hit) == len(entries):
                if warn_missing and (applied is None or idx_row not in applied):
                    missing.append(f"{word} {r['reading']}（唯一讀音，不刪）")
                continue
            data[word] = [e for e in entries if e not in hit]
        elif action == "demote":
            for e in hit:
                e["weight"] = float(r.get("weight") or 10)
                e["pct"] = True
        elif action == "prefer":
            for e in hit:
                e["weight"] = 100.0
                e["pct"] = True
            for e in entries:
                if e not in hit and e["weight"] >= 100:
                    e["weight"] = 90.0
        else:
            if warn_missing:
                missing.append(f"{word} {r['reading']}（未知 action {action}）")
            continue
        done += 1
        if applied is not None:
            applied.add(idx_row)
    log(f"[reading overrides] {done} applied" + (f", skipped: {'、'.join(missing)}" if missing else ""))


SYNTHETIC_SOURCES = {"wuphin", "wuphin-phrases", "wuphin-map", "rime-pred", "essay", "domain"}


def merge_variant_entries(data, meta):
    """把含「為」「裡」的詞併入「爲」「裏」寫法；同讀音同聲調保留較高權重，釋義等 meta 缺則補。"""
    merged = 0
    for word in [w for w in data if normalize_variants(w) != w]:
        target = normalize_variants(word)
        dst = data.setdefault(target, [])
        for e in data.pop(word):
            rk = reading_key(e["pron"])
            etk = reading_tone_key(e["pron"])
            ex = next((x for x in dst if reading_tone_key(x["pron"]) == etk), None)
            if ex is not None:
                ex["weight"] = max(ex["weight"], e["weight"])
                merged += 1
            elif e["source"] in SYNTHETIC_SOURCES and any(
                reading_key(x["pron"]) == rk and x["source"] not in SYNTHETIC_SOURCES for x in dst
            ):
                ex_curated = next(x for x in dst if reading_key(x["pron"]) == rk and x["source"] not in SYNTHETIC_SOURCES)
                ex_curated["weight"] = max(ex_curated["weight"], e["weight"])
                merged += 1
            else:
                dst.append(e)
        if word in meta:
            src = meta.pop(word)
            tm = meta.setdefault(target, {})
            for k, v in src.items():
                tm.setdefault(k, v)
    log(f"[variants] 為→爲 裡→裏 normalized, {merged} duplicate readings merged")


def normalize_source_reading(path, reading):
    """將已審核的上游拼寫正規化；不改動原始檔。"""
    if path == ZAONHE_SRC:
        # -ae 保留（siaukasan 區分來蘭）；次濁轉清 mh-/nh-/lh-/kn-/nk- 統一正規化為帶重音的 m-/n-/l-/gn-/ng-（自成音節 mh/nh/nk 保持原樣）
        out = []
        for syllable in reading.split(" "):
            s = re.sub(r"^zhi", "zi", syllable)
            s = W.normalize_sonorant_yinping(s)
            out.append(s)
        return " ".join(out)
    return reading


def read_rime_rows(path, has_frontmatter=True):
    past = not has_frontmatter
    with open(path, encoding="utf-8") as f:
        for line in f:
            line = line.rstrip("\r\n")
            if not past:
                if line == "...":
                    past = True
                continue
            if not line or line.startswith("#"):
                continue
            parts = line.split("\t")
            if len(parts) >= 2:
                parts[1] = normalize_source_reading(path, parts[1])
            yield parts


# ---------------------------------------------------------------- 1. zaonhe
def load_zaonhe():
    data = {}
    for parts in read_rime_rows(ZAONHE_SRC, has_frontmatter=False):
        if len(parts) < 2:
            continue
        word, pron = parts[0].strip(), parts[1].strip()
        if not word or not pron:
            continue
        weight, is_pct, explicit = 100.0, True, False
        if len(parts) >= 3 and parts[2].strip():
            ws = parts[2].strip()
            explicit = True
            is_pct = "%" in ws
            try:
                weight = float(ws.replace("%", ""))
            except ValueError:
                weight, is_pct, explicit = 100.0, True, False
        entries = data.setdefault(word, [])
        ex = next((e for e in entries if e["pron"] == pron), None)
        if ex is None:
            entries.append({"pron": pron, "weight": weight, "pct": is_pct, "explicit": explicit, "source": "zaonhe"})
        else:
            # 同一 (word, pron) 重複出現時（如 召/夏/魚 先出現 0%/5% 佔位行，後出現 100% 正式行），取較高權重
            if weight > ex["weight"] or (not is_pct and ex["pct"]):
                ex["weight"] = weight
                ex["pct"] = is_pct
                ex["explicit"] = ex["explicit"] or explicit
    # 若同字詞內含絕對頻次（pct=False，如 講 kaon 170166、不 peq 100000、弗 veq 590801），
    # 未填第三欄的次要讀音應視為絕對頻次 100（而非 100%），並以最大頻次歸一化為百分比
    for entries in data.values():
        if any(not e["pct"] for e in entries):
            for e in entries:
                if not e["explicit"]:
                    e["pct"] = False
            max_num = max((e["weight"] for e in entries if not e["pct"]), default=0.0)
            for e in entries:
                if not e["pct"]:
                    e["weight"] = max(1.0, float(round(e["weight"] / max_num * 100))) if max_num > 0 else 100.0
                    e["pct"] = True
        for e in entries:
            e.pop("explicit", None)
    log(f"[zaonhe] {len(data)} words")
    return data


def dedup_intra(data):
    """合併同一字詞下完全同音且同陰平標記的重複項（保留多調字如 看 khoe / khóe、囡 noe / nhoe 雙讀）。"""
    merged = 0
    for word, entries in data.items():
        by_base = {}
        for e in entries:
            key = (
                (W.canonical_base(e["pron"]), W.is_tone1_spelling(e["pron"]))
                if " " not in e["pron"]
                else reading_tone_key(e["pron"])
            )
            by_base.setdefault(key, []).append(e)
        if all(len(g) == 1 for g in by_base.values()):
            continue
        new = []
        for group in by_base.values():
            if len(group) == 1:
                new.append(group[0])
                continue
            merged += len(group) - 1
            max_w = max(e["weight"] for e in group)
            winner = max(group, key=lambda e: (not e["pron"].endswith("1"), e["weight"]))
            winner["weight"] = max_w
            new.append(winner)
        data[word] = new
    log(f"[dedup] merged {merged}")


# 專有名詞（國名、地名、譯名）優先採用的文讀音節（當單字具備多個高權重文白讀音時，專有名詞優先排文讀）
LITERARY_CHAR_PRIMARY = {
    "亞": "ia", "大": "da", "多": "tu", "巴": "pa", "拿": "na",
    "加": "ka", "沙": "sa", "瓜": "kua", "馬": "mo", "耳": "er",
    "兒": "er", "人": "gnin", "日": "zeq", "生": "sen", "省": "sin",
    "物": "veq", "貴": "kue", "鬼": "kue", "塞": "seq", "別": "biq",
    "佛": "veq", "款": "khuoe", "會": "we", "光": "kuaon", "着": "zaq",
    "聲": "sen", "強": "jian", "查": "zo", "江": "kaon", "華": "gho",
    "校": "yau", "講": "kaon", "防": "vaon", "乾": "koe", "更": "ken",
    "被": "be", "聞": "ven", "肥": "vi", "鳥": "gniau", "薄": "boq",
    "盛": "zen", "監": "ke", "曾": "zen", "仍": "gnin", "黃": "waon",
    "仁": "gnin", "乎": "wu", "輔": "vu", "也": "ya", "檻": "khe",
}


def _cal_key(syl):
    """校準權重用的比對鍵：-ae 與 -e、-aeq 與 -aq、噝音 -yu 與 -y 視爲同一讀音（yahwe／rime 證據與老派還原對齊）。"""
    s = W.index_syllable(syl)
    s = re.sub(r"aeq$", "aq", s)
    s = re.sub(r"ae$", "e", s)
    return re.sub(r"^(tsh|ts|s|z)yu$", r"\1y", s)


def calibrate_char_weights(data, yahwe_syls):
    """從源頭校準單字讀音權重（陰平已直接整合於 wugniu_zaonhe_dic.yaml，不再依賴 suwu）：
    1. 補回 wugniu_zaonhe_dic.yaml 遺落 rime/wugniu_zaonhe.dict.yaml 前段（1/7 調 100% 區）而被誤置為 0% 的單字主讀音；
    2. 應用 yahwe_zaonhe.dict.yaml 顯式標註的 0% 罕用／古音降權（如 湯 saon 0%、校 ciau 0%、共 kon/ghon 0% 等）；
    3. 依據 zaonhe 與 yahwe 3萬餘條人工校對多字詞中的實證構詞頻次，將原按韻書並列 100% 的單字讀音區分為：
       - 首選主讀音（100）
       - 高產文白異讀（80–99，參與多字詞合成）
       - 特定構詞／訓讀／罕用讀音（15–45，僅保留單字與已收錄固定詞，不自由拼合生造詞）
       若各讀音在複合詞中均無出現（如 檻 le/khe 皆為 0），則保持並列 100。
    """
    # 1. 還原 rime/wugniu_zaonhe.dict.yaml 中 1/7 調（含 mh-/nh-/lh-/kn-/nk- 次濁清化）為 100% 但被 dic.yaml 截斷為 0% 的讀音
    t17_100 = collections.defaultdict(set)
    for p in read_rime_rows(RIME_SRCS[0]):
        if len(p) >= 2 and len(p[0]) == 1 and p[1].strip():
            if len(p) >= 3 and "0" in p[2] and "%" in p[2]:
                continue
            ch, r = p[0].strip(), p[1].strip()
            base, tone = R.split_tone(r)
            if base:
                ruled = R.rules(base)
                if tone in ("1", "7") or W.is_tone1_spelling(ruled):
                    syl = unmerge_char_syl(ch, ruled, yahwe_syls)
                    t17_100[ch].add(_cal_key(syl))

    restored_zero = 0
    for ch, syls in t17_100.items():
        for e in data.get(ch, []):
            if e["weight"] == 0 and _cal_key(e["pron"]) in syls:
                e["weight"] = 100.0
                restored_zero += 1

    # 2. 統計人工校對多字詞中各單字讀音的實證出現頻次，以及 yahwe 單字顯式百分比
    char_word_counts = collections.defaultdict(collections.Counter)
    for word, entries in data.items():
        if len(word) >= 2:
            for e in entries:
                if e["weight"] <= 0:
                    continue
                syls = e["pron"].split(" ")
                if len(syls) == len(word):
                    for ch, s in zip(word, syls):
                        char_word_counts[ch][_cal_key(s)] += 1

    yahwe_char_pct = collections.defaultdict(dict)
    for p in read_rime_rows(RIME_SRCS[1]):
        if len(p) < 2 or not p[0].strip() or not p[1].strip():
            continue
        w, r = p[0].strip(), p[1].strip()
        pct = 100.0
        if len(p) >= 3 and "%" in p[2]:
            try:
                pct = float(p[2].replace("%", "").strip())
            except ValueError:
                pct = 100.0
        if len(w) == 1 and " " not in r:
            base, _ = R.split_tone(r)
            if base:
                syl = _cal_key(R.rules(base))
                yahwe_char_pct[w][syl] = max(yahwe_char_pct[w].get(syl, -1.0), pct)
        elif len(w) >= 2 and w not in data and pct > 0:
            syls = r.split()
            if len(w) == len(syls):
                for ch, s in zip(w, syls):
                    base, _ = R.split_tone(s)
                    if base:
                        char_word_counts[ch][_cal_key(R.rules(base))] += 1

    # 應用 yahwe 顯式 0% 標註（當該字另有 100% 讀音且該 0% 讀音在複合詞中極少出現時）
    demoted_yahwe = 0
    for ch, pct_map in yahwe_char_pct.items():
        if not any(v >= 100 for v in pct_map.values()):
            continue
        for syl, pct in pct_map.items():
            if pct == 0 and char_word_counts[ch].get(syl, 0) <= 4:
                for e in data.get(ch, []):
                    if _cal_key(e["pron"]) == syl and e["weight"] >= 100:
                        e["weight"] = 60.0 if LITERARY_CHAR_PRIMARY.get(ch) == syl else 0.0
                        demoted_yahwe += 1

    # 3. 對單字並列 100% 的讀音按實證構詞頻次校準權重（同音異調如 看 khoe / khóe 只有單一音節鍵時不當作多音字拆權重）
    calibrated = 0
    for ch, entries in data.items():
        if len(ch) != 1 or len(entries) <= 1:
            continue
        r100 = [e for e in entries if e["weight"] >= 100]
        distinct_syls = {_cal_key(e["pron"]) for e in r100}
        if len(distinct_syls) > 1:
            counts = {s: char_word_counts[ch].get(s, 0) for s in distinct_syls}
            # 「拿 nhe（索引 ne）」為動詞短語（拿來/拿去）中借讀「捏 nhe」的訓讀，非「拿」字本音，不計入構詞主讀音
            if ch == "拿" and "ne" in counts and ("na" in counts or "no" in counts):
                counts["ne"] = 0
            max_cnt = max(counts.values())
            if max_cnt > 0:
                for e in r100:
                    syl = _cal_key(e["pron"])
                    cnt = counts[syl]
                    ratio = cnt / max_cnt
                    if cnt == max_cnt:
                        e["weight"] = 100.0
                    elif ratio >= 0.10:
                        e["weight"] = float(round(80 + 19 * ratio))
                    elif LITERARY_CHAR_PRIMARY.get(ch) == syl:
                        e["weight"] = 85.0
                    elif cnt > 0:
                        e["weight"] = float(max(20, round(50 * ratio)))
                    else:
                        e["weight"] = 40.0 if (ch == "拿" and syl == "ne") else 15.0
                calibrated += 1

        # 4. 復權上游單字被標為 0%、但在人工校對多字詞中實證高頻出現（>= 10 次）的常用構詞文白讀音
        #    （如 染 gnie/nyie 50 次、問 men 42 次、言 yie 141 次、壯 tsaon 37 次、呆 nge 31 次、望 waon 27 次、月 gnioq/gniuq 19 次、況 khuaon 14 次）；
        #    上限設為 75（低於 char_primary_readings 自由構詞閾值 80），既恢復單字查音與單字打字權重，又不影響既有合成詞默認音。
        max_word_cnt = max((char_word_counts[ch].get(_cal_key(e["pron"]), 0) for e in entries), default=0)
        for e in entries:
            if e["weight"] == 0:
                cnt = char_word_counts[ch].get(_cal_key(e["pron"]), 0)
                if cnt >= 10:
                    denom = max(max_word_cnt, cnt)
                    e["weight"] = float(min(75, max(35, round(75 * cnt / denom))))
        entries.sort(key=lambda e: -e["weight"])
    # 針對全 0% 單字（如「言」僅有一組條目或未進入多讀音 r100 分支）同樣按構詞實證復權
    for ch, entries in data.items():
        if len(ch) == 1 and entries and all(e["weight"] == 0 for e in entries):
            max_word_cnt = max((char_word_counts[ch].get(_cal_key(e["pron"]), 0) for e in entries), default=0)
            if max_word_cnt >= 5:
                for e in entries:
                    cnt = char_word_counts[ch].get(_cal_key(e["pron"]), 0)
                    if cnt >= 5:
                        e["weight"] = 100.0 if cnt == max_word_cnt else float(min(75, max(35, round(75 * cnt / max_word_cnt))))
                entries.sort(key=lambda e: -e["weight"])
    log(f"[calibrate] restored {restored_zero} stripped t1/t7 readings, demoted {demoted_yahwe} yahwe-0% readings, calibrated {calibrated} multi-reading chars")


def char_primary_readings(data, char, prefer_literary=False):
    """回傳單字所有主讀音與高產文白異讀（權重 >= 80，按音節去重，按權重降序排列）；專有名詞優先將文讀排在首位。"""
    entries = data.get(char)
    if not entries:
        return []
    primary = [e["pron"] for e in entries if e["weight"] >= 80]
    if not primary:
        max_w = max(e["weight"] for e in entries)
        primary = [e["pron"] for e in entries if e["weight"] >= max_w and e["weight"] > 0]
    if not primary:
        primary = [entries[0]["pron"]]
    seen = []
    seen_keys = set()
    for p in primary:
        idx = W.index_syllable(p)
        if idx not in seen_keys:
            seen_keys.add(idx)
            seen.append(p)
    if prefer_literary and len(seen) > 1:
        lit = LITERARY_CHAR_PRIMARY.get(char)
        if lit:
            seen.sort(key=lambda p: 0 if W.index_syllable(p) == lit else 1)
    return seen


def build_char_tone_maps(data):
    """建立單字無歧義陰平映射 pure_t1_map {(ch, idx): tone1_spelling} 與同音雙調字集 dual_char_set {(ch, idx)}。"""
    t1_by_key = {}
    nont1_keys = set()
    for ch, entries in data.items():
        if len(ch) != 1 or ch == "老":
            continue
        for e in entries:
            if e["weight"] <= 0 or " " in e["pron"]:
                continue
            idx = W.index_syllable(e["pron"])
            if len(idx) >= 2 and idx.endswith("q"):
                continue
            if W.is_tone1_spelling(e["pron"]):
                t1_by_key.setdefault((ch, idx), e["pron"])
            else:
                nont1_keys.add((ch, idx))
    pure_t1 = {k: v for k, v in t1_by_key.items() if k not in nont1_keys}
    dual_set = {k for k in t1_by_key if k in nont1_keys}
    return pure_t1, dual_set


def upgrade_word_pure_tone1(word, pron, pure_t1_map):
    if word == "老師":
        syls = pron.split(" ")
        if len(syls) == 2 and W.index_syllable(syls[0]) == "lau" and W.index_syllable(syls[1]) == "sy":
            return "láu sý"
    syls = pron.split(" ")
    if len(syls) != len(word):
        return pron
    out = []
    for ch, s in zip(word, syls):
        if W.is_tone1_spelling(s):
            out.append(s)
        else:
            idx = W.index_syllable(s)
            out.append(pure_t1_map.get((ch, idx), s))
    return " ".join(out)


# ---------------------------------------------------------------- 3.5 Rime 詞庫（舊拼式 → Wugniu）
def reading_key(pron):
    return " ".join(W.index_reading(pron))


def build_unmerge_pools():
    """從 yahwe_zaonhe 收集各字未合併的 -ie 音節，用於還原衣煙對立（來蘭 -ae、八百 -aeq、司書 -yu 一律以 laupha 為準，不使用 yahwe）。"""
    yahwe_syls = collections.defaultdict(set)
    for p in read_rime_rows(RIME_SRCS[1]):
        if len(p) >= 2 and p[1].strip():
            w = p[0].strip()
            syls = p[1].strip().split()
            if len(w) == len(syls):
                for ch, s in zip(w, syls):
                    base, _ = R.split_tone(s)
                    if base:
                        yahwe_syls[ch].add(W.index_syllable(R.rules(base)))
    return yahwe_syls


def load_laupha_syls():
    """老派表的單字讀音（無聲調，索引形式）：字 → {讀音}。取含 -ae、-aeq 或噝音 -yu 的字，用來還原來蘭、八百、司書之別。"""
    out = collections.defaultdict(set)
    for p in read_rime_rows(LAUPHA_SRC):
        if len(p) >= 2 and len(p[0].strip()) == 1 and p[1].strip():
            ch = p[0].strip()
            syl = W.index_syllable(p[1].strip().lower())
            out[ch].add(syl)
            if ch == "髪":
                out["髮"].add(syl)
    # 傳教士處所詞尾異寫「墶」與老派表「𡍲／搭」同屬 {taeq} 詞素，同步歸入 taeq 以免與 zaonhe 產生 taq/taeq 重複
    out["墶"].add("taeq")
    return {ch: syls for ch, syls in out.items()
            if any(re.fullmatch(r"[a-z]*aeq?|(?:tsh|ts|s|z)yu", x) for x in syls)}


LAUPHA_SYLS = None


def collapse_aeq_to_aq(syl):
    """將 yahwe 等外部來源可能誤標的 -aeq 先壓回 -aq，以便統一交由 laupha 權威表還原。"""
    has_t1_digit = syl.endswith("1") and len(syl) >= 2
    core = syl[:-1] if has_t1_digit else syl
    if core.endswith("áeq"):
        res = core[:-3] + "áq"
    elif core.endswith("aeq"):
        res = core[:-3] + "aq"
    else:
        return syl
    return (res + "1") if has_t1_digit else res


def unmerge_ae(ch, syl):
    """老派表記該字爲 -ae、-aeq 或噝音 -yu，且沒有同時記對應的 -e／-aq／-y 時，還原爲 -ae／-aeq／-yu（蘭 le → lae、八 paq → paeq、書 sy → syu）；其餘照舊。"""
    global LAUPHA_SYLS
    if LAUPHA_SYLS is None:
        LAUPHA_SYLS = load_laupha_syls()
    pool = LAUPHA_SYLS.get(ch)
    if not pool:
        return syl
    plain = W.index_syllable(syl)
    if plain.endswith("e") and not plain.endswith("ae"):
        target = plain[:-1] + "ae"
        if target in pool and plain not in pool:
            for forced in ("nh", "mh", "lh", "nk"):
                if syl.startswith(forced):
                    return syl[:-1] + "ae"
            if W.is_tone1_spelling(syl):
                return W.apply_tone1_accent(target)
            return target
    if plain.endswith("aq") and not plain.endswith("aeq"):
        target = plain[:-2] + "aeq"
        if target in pool and plain not in pool:
            has_t1_digit = syl.endswith("1") and len(syl) >= 2
            core = syl[:-1] if has_t1_digit else syl
            for forced in ("nh", "mh", "lh", "nk"):
                if core.startswith(forced):
                    res = core[:-2] + "aeq"
                    return (res + "1") if has_t1_digit else res
            if core.endswith("áq"):
                res = core[:-2] + "áeq"
            elif W.is_tone1_spelling(core):
                res = W.apply_tone1_accent(target)
            else:
                res = target
            return (res + "1") if (has_t1_digit and not W.is_tone1_spelling(res)) else res
    if plain in ("tsy", "tshy", "sy", "zy"):
        target = plain + "u"
        if target in pool and plain not in pool:
            if W.is_tone1_spelling(syl):
                return W.apply_tone1_accent(target)
            return target
    return syl


def unmerge_char_syl(ch, syl, yahwe_syls, _unused=None):
    syl = unmerge_ae(ch, syl)
    plain = W.index_syllable(syl)
    ys = yahwe_syls.get(ch, set())
    for merged_suf, unmerged_suf, pool in [("i", "ie", ys)]:
        if plain.endswith(merged_suf) and not plain.endswith(unmerged_suf):
            target = plain[:-len(merged_suf)] + unmerged_suf
            targets = {target}
            if plain == "yi" and unmerged_suf == "ie":
                targets.add("yie")
            matched = next((t for t in targets if t in pool and plain not in pool), None)
            if matched:
                has_t1_digit = syl.endswith("1") and len(syl) >= 2
                core = syl[:-1] if has_t1_digit else syl
                if matched == "yie":
                    res = "yié" if "í" in core else "yie"
                elif core.endswith("í"):
                    res = core[:-1] + "ié"
                else:
                    res = core[:-len(merged_suf)] + unmerged_suf
                return (res + "1") if (has_t1_digit and not W.is_tone1_spelling(res)) else res
    return syl


def unmerge_pron(word, pron, yahwe_syls, _unused=None):
    syls = pron.split(" ")
    if len(syls) != len(word):
        return pron
    return " ".join(unmerge_char_syl(ch, s, yahwe_syls) for ch, s in zip(word, syls))


def restore_unmerged_finals(data, yahwe_syls):
    """將 zaonhe 中已被合併為 -i/-e/-aq 的讀音還原為 -ie/-ae/-aeq/-yu（保留同音異調雙讀，口音合併交由運行時引擎控制）。"""
    restored = 0
    for word, entries in data.items():
        changed = False
        for e in entries:
            np = unmerge_pron(word, e["pron"], yahwe_syls)
            if np != e["pron"]:
                e["pron"] = np
                changed = True
                restored += 1
        if changed:
            seen = {}
            for e in entries:
                k = reading_tone_key(e["pron"])
                if k in seen:
                    seen[k]["weight"] = max(seen[k]["weight"], e["weight"])
                else:
                    seen[k] = e
            data[word] = list(seen.values())
    log(f"[unmerge] restored -ie/-ae/-aeq/-yu on {restored} readings (laupha chars: {len(LAUPHA_SYLS or {})})")


def wuphin_source_label(path):
    base = os.path.basename(path)
    if "phrases" in base:
        return "wuphin-phrases"
    if "map" in base:
        return "wuphin-map"
    return "wuphin"


def absorb_wuphin_words(data):
    """用各字高權重讀音拼合 wuphin 熟語／地名／詞表（wuphin.map 優先文讀，phrases 與 map 獨立來源標記不扣分）。"""
    added = alt_added = skipped = 0
    seen = set()
    for src in WORD_SRCS:
        src_label = wuphin_source_label(src)
        is_map = src_label == "wuphin-map"
        for parts in read_rime_rows(src):
            word = parts[0].strip()
            if len(word) < 2 or word in seen:
                continue
            seen.add(word)
            preds = predict_readings(data, word, prefer_literary=is_map)
            if not preds:
                skipped += 1
                continue
            if word not in data:
                data[word] = [{"pron": pron, "weight": max(5, round(NEW_WORD_WEIGHT * w)), "pct": True, "source": src_label}
                              for pron, w in preds]
                added += 1
                alt_added += len(preds) - 1
            else:
                existing_keys = {reading_key(e["pron"]) for e in data[word]}
                for pron, w in preds:
                    rk = reading_key(pron)
                    if rk not in existing_keys:
                        data[word].append({"pron": pron, "weight": max(5, round(NEW_WORD_WEIGHT * w)), "pct": True, "source": src_label})
                        existing_keys.add(rk)
                        alt_added += 1
    log(f"[wuphin] new words {added}, alt readings {alt_added}, skipped {skipped}")


def merge_rime(data, yahwe_syls, curated_words=(), pure_t1_map=None):
    """併入 rime-wugniu_zaonhe / rime-yahwe_zaonhe 中不在 siaukasan 詞表的補充詞；回傳無讀音的詞與不合法讀音。"""
    wug = {ch: {W.index_syllable(e["pron"]) for e in es if " " not in e["pron"]}
           for ch, es in data.items() if len(ch) == 1}
    pure_t1_map = pure_t1_map or {}
    unread, invalid = [], []
    # 先併入 yahwe_zaonhe（保留完整 -ie/-ae/-aeq），再併入 wugniu_zaonhe
    for src in reversed(RIME_SRCS):
        name = os.path.basename(src).split(".")[0]
        rows = list(read_rime_rows(src))
        rime_chars = collections.defaultdict(set)
        for p in rows:
            if len(p) >= 2 and len(p[0]) == 1 and p[1].strip() and " " not in p[1].strip():
                base, _ = R.split_tone(p[1].strip())
                if base:
                    if name == "wugniu_zaonhe":
                        base = unmerge_char_syl(p[0], R.rules(base), yahwe_syls)
                    rime_chars[p[0]].add(base)
        conv = R.RimeConverter(wug, rime_chars)
        agree, total = conv.rule_agreement
        added_chars = added_words = upgraded = 0
        for p in rows:
            word = p[0].strip()
            reading = p[1].strip() if len(p) >= 2 else ""
            if not word:
                continue
            if not reading:
                if 2 <= len(word) <= 7 and not is_noisy_predicted_word(word):
                    unread.append(word)
                continue
            pron, bad = conv.reading(reading)
            if bad or not pron:
                invalid.append((word, f"{name}:{reading}", bad))
                continue
            if name == "wugniu_zaonhe":
                pron = unmerge_pron(word, pron, yahwe_syls)
            syls_ = pron.split(" ")
            if len(syls_) == len(word):
                pron = " ".join(unmerge_ae(c, collapse_aeq_to_aq(x)) for c, x in zip(word, syls_))
            if word == "老" and W.is_tone1_spelling(pron):
                # 「老 lhau」僅見於「老師 lhau sý」，絕不擴散至單字「老」
                continue
            if len(word) >= 2:
                pron = upgrade_word_pure_tone1(word, pron, pure_t1_map)
            pct = None
            if len(p) >= 3 and p[2].strip().endswith("%"):
                try:
                    pct = float(p[2].strip().rstrip("%").strip())
                except ValueError:
                    pass
            entries = data.get(word, [])
            key = reading_key(pron)
            ex_list = [e for e in entries if reading_key(e["pron"]) == key]
            if ex_list:
                # 僅在單一無分歧條目且上游非 0% 罕用標註時補陰平（若該字詞已顯式區分同音雙調則不覆蓋）
                if (pct is None or pct > 0) and len(ex_list) == 1 and W.yinping_mask(pron) and not W.yinping_mask(ex_list[0]["pron"]) and word != "老":
                    if len(word) >= 2 or (word, key) not in {("看", "khoe"), ("空", "khon"), ("當", "taon")}:
                        ex_list[0]["pron"] = pron
                        upgraded += 1
                continue
            # 已存在於 siaukasan（zaonhe + wuphin）的字詞絕不混入 Rime 訓讀或異讀（如 在=le、現在=yie le）
            if word in curated_words or entries:
                continue
            syls = pron.split(" ")
            if len(word) >= 2:
                if len(syls) != len(word):
                    continue
                if any(W.index_syllable(s) not in wug.get(ch, set()) for ch, s in zip(word, syls)):
                    continue
            entries = data.setdefault(word, [])
            weight = pct if pct is not None else 100
            entries.append({"pron": pron, "weight": weight, "pct": True, "source": "rime"})
            if len(word) == 1:
                added_chars += 1
            else:
                added_words += 1
        log(f"[rime:{name}] rules agree with learned table {agree}/{total}; "
            f"added {added_chars} char readings, {added_words} word readings, yinping upgraded {upgraded}")
    log(f"[rime] {len(unread)} words without reading, {len(invalid)} invalid readings")
    return unread, invalid


# ---------------------------------------------------------------- 4. 無讀音詞：用各字 100 權重讀音拼合
PROPER_NOUN_MARKERS = (
    "共和國", "聯邦", "王國", "公國", "群島", "半島", "大陸", "大洋", "大學",
    "利亞", "尼亞", "西亞", "比亞", "維亞", "地亞", "斯坦", "斯科", "斯頓",
    "斯基", "拉夫", "洛夫", "諾夫", "列夫", "內亞", "圭亞", "馬拉", "加拉",
    "黎加", "多爾", "厄瓜", "巴拿", "加拿", "百慕", "大溪",
)


def is_proper_noun_word(word, word_domains=None, proper_places=()):
    if word in proper_places:
        return True
    if word_domains and "names" in word_domains.get(word, ""):
        return True
    if any(m in word for m in PROPER_NOUN_MARKERS):
        return True
    if len(word) >= 3 and ("·" in word or "爾" in word or "亞" in word or "斯" in word):
        return True
    return False


def predict_readings(data, word, prefer_literary=False, max_combos=6):
    """用各字所有 100 權重（或最高權重）讀音拼合多字詞；專有名詞優先文讀（首選 1.0、白讀異讀 0.9），一般詞各 100% 讀音組合皆為 1.0。"""
    char_lists = [char_primary_readings(data, c, prefer_literary=prefer_literary) for c in word]
    if not all(char_lists):
        return []
    out = []
    for i, combo in enumerate(itertools.islice(itertools.product(*char_lists), max_combos)):
        w = 1.0 if (i == 0 or not prefer_literary) else 0.9
        out.append((" ".join(combo), w))
    return out


def preset_vocabulary_words(essay):
    """對應 Rime 的 use_preset_vocabulary: true：從 essay.txt 提取所有通用普通話與書面語詞彙，
    確保用滬語輸入法也能完整打出所有普通話文本（如「你在做什麼」「什麼」「為什麼」「我們」「沒有」等）。"""
    num_chars = set("〇一二三四五六七八九十百千萬億零")
    out = []
    seen = set()

    def add_word(w, min_default_freq=None):
        w = w.replace("爲", "為")
        if len(w) < 2 or len(w) > 5 or "〇" in w or is_noisy_predicted_word(w):
            return
        if all(c in num_chars for c in w):
            return
        if min_default_freq is not None:
            essay.setdefault(w, min_default_freq)
        if w not in seen:
            seen.add(w)
            out.append(w)

    # 1. 納入高頻普通話構句詞（代詞、疑問詞、常用動詞短語）
    core_mandarin_words = [
        ("什麼", 295927), ("為什麼", 51755), ("做什麼", 18000), ("幹什麼", 18000),
        ("沒什麼", 25000), ("有什麼", 28000), ("怎麼", 173763), ("怎麼樣", 35000),
        ("怎麼辦", 25000), ("我們", 322844), ("你們", 96181), ("他們", 157005),
        ("她們", 25000), ("它們", 20000), ("沒有", 326050), ("不要", 85000),
        ("這個", 254002), ("那個", 118070), ("哪個", 35000), ("這裡", 58154),
        ("這裏", 58154), ("那裡", 34029), ("那裏", 34029), ("哪裡", 38748),
        ("哪裏", 38748), ("這兒", 12000), ("那兒", 12000), ("哪兒", 12000),
        ("這麼", 45000), ("那麼", 55000), ("因為", 122134), ("所以", 96797),
        ("但是", 106453), ("可是", 45000), ("如果", 155831), ("雖然", 44009),
        ("已經", 130561), ("現在", 246842), ("時候", 144150), ("東西", 77909),
        ("喜歡", 73564), ("知道", 145224), ("覺得", 84729), ("可以", 304894),
        ("應該", 98472), ("需要", 83596), ("告訴", 34519), ("不是", 120000),
    ]
    for w, f in core_mandarin_words:
        if essay.get(w, 0) < f:
            essay[w] = f
        add_word(w)

    # 3. 從 essay.txt 提取通用詞彙
    for w, f in list(essay.items()):
        n = len(w)
        if n < 2 or n > 4:
            continue
        min_f = 600 if n == 2 else 800
        if f < min_f:
            continue
        add_word(w)
    # 納入全部 258 個 Unicode RGI 國家與地區旗幟的繁體名稱（含陸港澳台譯名），確保所有國旗皆可直接輸入觸發
    unicode_flag_places = [
        "阿森松島", "安道爾", "阿聯酋", "阿拉伯聯合酋長國", "阿富汗", "安提瓜和巴布達", "安提瓜", "安地卡及巴布達",
        "安圭拉", "阿爾巴尼亞", "亞美尼亞", "安哥拉", "南極洲", "南極", "阿根廷", "美屬薩摩亞", "奧地利",
        "澳大利亞", "澳洲", "阿魯巴", "奧蘭群島", "阿塞拜疆", "亞塞拜然", "波黑", "波斯尼亞", "巴巴多斯", "巴貝多",
        "孟加拉", "孟加拉國", "比利時", "布基納法索", "布吉納法索", "保加利亞", "巴林", "布隆迪", "蒲隆地",
        "貝寧", "貝南", "聖巴泰勒米", "百慕大", "百慕達", "文萊", "汶萊", "玻利維亞", "荷蘭加勒比區", "博奈爾",
        "巴西", "巴哈馬", "不丹", "布韋島", "博茨瓦納", "波札那", "白俄羅斯", "伯利茲", "貝里斯", "加拿大",
        "科科斯群島", "剛果金", "民主剛果", "中非", "中非共和國", "剛果", "剛果布", "瑞士", "科特迪瓦", "象牙海岸",
        "庫克群島", "智利", "喀麥隆", "中國", "哥倫比亞", "克利珀頓島", "哥斯達黎加", "哥斯大黎加", "古巴",
        "佛得角", "維德角", "庫拉索", "聖誕島", "塞浦路斯", "賽普勒斯", "捷克", "德國", "迪戈加西亞島", "迪戈加西亞",
        "吉布提", "吉布地", "丹麥", "多米尼克", "多米尼加", "多明尼加", "阿爾及利亞", "休達和梅利利亞", "休達", "梅利利亞",
        "厄瓜多爾", "厄瓜多", "愛沙尼亞", "埃及", "西撒哈拉", "厄立特里亞", "厄利垂亞", "西班牙", "埃塞俄比亞", "衣索比亞",
        "歐盟", "歐洲聯盟", "芬蘭", "斐濟", "福克蘭群島", "馬爾維納斯群島", "密克羅尼西亞", "法羅群島", "法國", "加蓬", "加彭",
        "英國", "英格蘭", "蘇格蘭", "威爾士", "格林納達", "格瑞那達", "格魯吉亞", "喬治亞", "法屬圭亞那", "根西島",
        "加納", "迦納", "直布羅陀", "格陵蘭", "岡比亞", "甘比亞", "幾內亞", "瓜德羅普", "赤道幾內亞", "希臘",
        "南喬治亞", "危地馬拉", "瓜地馬拉", "關島", "幾內亞比紹", "幾內亞比索", "圭亞那", "蓋亞那", "香港", "赫德島",
        "洪都拉斯", "宏都拉斯", "克羅地亞", "克羅埃西亞", "海地", "匈牙利", "加那利群島", "印尼", "印度尼西亞",
        "愛爾蘭", "以色列", "馬恩島", "曼島", "印度", "英屬印度洋領地", "伊拉克", "伊朗", "冰島", "意大利", "義大利",
        "澤西島", "牙買加", "約旦", "日本", "肯尼亞", "肯亞", "吉爾吉斯", "吉爾吉斯斯坦", "柬埔寨", "基里巴斯", "吉里巴斯",
        "科摩羅", "葛摩", "聖基茨和尼維斯", "聖基茨", "朝鮮", "北韓", "韓國", "南韓", "科威特", "開曼群島", "哈薩克", "哈薩克斯坦",
        "老撾", "寮國", "黎巴嫩", "聖盧西亞", "聖露西亞", "列支敦士登", "列支敦斯登", "斯里蘭卡", "利比里亞", "賴比瑞亞",
        "萊索托", "賴索托", "立陶宛", "盧森堡", "拉脫維亞", "利比亞", "摩洛哥", "摩納哥", "摩爾多瓦", "黑山", "蒙特內哥羅",
        "法屬聖馬丁", "馬達加斯加", "馬紹爾群島", "北馬其頓", "馬其頓", "馬里", "馬利", "緬甸", "蒙古", "澳門",
        "北馬里亞納群島", "塞班島", "馬提尼克", "毛里塔尼亞", "茅利塔尼亞", "蒙特塞拉特", "馬耳他", "馬爾他",
        "毛里求斯", "模里西斯", "馬爾代夫", "馬爾地夫", "馬拉維", "馬拉威", "墨西哥", "馬來西亞", "莫桑比克", "莫三比克",
        "納米比亞", "新喀里多尼亞", "尼日爾", "尼日", "諾福克島", "尼日利亞", "奈及利亞", "尼加拉瓜", "荷蘭", "挪威",
        "尼泊爾", "瑙魯", "諾魯", "紐埃", "新西蘭", "紐西蘭", "阿曼", "巴拿馬", "秘魯", "法屬波利尼西亞", "大溪地",
        "巴布亞新幾內亞", "巴布亞紐幾內亞", "菲律賓", "巴基斯坦", "波蘭", "聖皮埃爾和密克隆", "皮特凱恩群島", "波多黎各",
        "巴勒斯坦", "葡萄牙", "帕勞", "帛琉", "巴拉圭", "卡塔爾", "卡達", "留尼汪", "留尼旺", "羅馬尼亞", "塞爾維亞",
        "俄羅斯", "俄國", "羅宋", "盧旺達", "盧安達", "沙特", "沙特阿拉伯", "沙烏地阿拉伯", "所羅門群島", "索羅門群島",
        "塞舌爾", "塞席爾", "蘇丹", "瑞典", "新加坡", "聖赫勒拿", "斯洛文尼亞", "斯洛維尼亞", "斯瓦爾巴", "斯洛伐克",
        "塞拉利昂", "獅子山", "聖馬力諾", "塞內加爾", "索馬里", "索馬利亞", "蘇里南", "蘇利南", "南蘇丹",
        "聖多美和普林西比", "聖多美", "薩爾瓦多", "荷屬聖馬丁", "敘利亞", "斯威士蘭", "史瓦帝尼", "特里斯坦達庫尼亞",
        "特克斯和凱科斯群島", "乍得", "查德", "法屬南部領地", "多哥", "泰國", "塔吉克", "塔吉克斯坦", "托克勞", "東帝汶",
        "土庫曼", "土庫曼斯坦", "突尼斯", "突尼西亞", "湯加", "東加", "土耳其", "特立尼達和多巴哥", "千里達",
        "圖瓦盧", "吐瓦魯", "臺灣", "坦桑尼亞", "坦尚尼亞", "烏克蘭", "烏干達", "美屬本土外小島嶼", "中途島", "聯合國",
        "美國", "烏拉圭", "烏茲別克", "烏茲別克斯坦", "梵蒂岡", "聖文森特和格林納丁斯", "聖文森", "委內瑞拉",
        "英屬維爾京群島", "美屬維爾京群島", "越南", "瓦努阿圖", "萬那杜", "瓦利斯和富圖納", "薩摩亞", "科索沃",
        "也門", "葉門", "馬約特", "南非", "贊比亞", "尚比亞", "津巴布韋", "辛巴威"
    ]
    for place in unicode_flag_places:
        essay.setdefault(place, 1800)
        out.append(place)

    return out, set(unicode_flag_places)


def load_domains():
    """讀取 Data/domains/*.tsv，回傳 (word_domains: {word: 'd1,d2'}, domain_freqs: {word: int})。"""
    domains_by_word = collections.defaultdict(list)
    domain_freqs = {}
    for domain in DOMAIN_PACKS:
        path = os.path.join(DOMAINS_DIR, f"{domain}.tsv")
        for r in read_tsv(path):
            w = r.get("text", "").strip()
            if not w or len(w) < 2:
                continue
            if domain not in domains_by_word[w]:
                domains_by_word[w].append(domain)
            try:
                freq = int(r.get("freq") or 500)
            except ValueError:
                freq = 500
            domain_freqs[w] = max(domain_freqs.get(w, 0), freq)
    word_domains = {w: ",".join(ds) for w, ds in domains_by_word.items()}
    log(f"[domains] {len(word_domains)} unique words across {len(DOMAIN_PACKS)} domain packs")
    return word_domains, domain_freqs


def absorb_words(data, extra_words, preset_words=(), domain_words=(), word_domains=None, proper_places=()):
    added = alts = skipped = 0
    seen = set()
    words = []
    words += [(w, "rime-pred") for w in extra_words]
    words += [(w, "essay") for w in preset_words]
    words += [(w, "domain") for w in domain_words]
    multi_pron_mandarin_chars = set("什麼怎這那哪個們沒")
    for word, label in words:
        word = word.replace("爲", "為")
        if len(word) < 2 or word in seen:
            continue
        seen.add(word)
        prefer_lit = is_proper_noun_word(word, word_domains=word_domains, proper_places=proper_places)
        if data.get(word):
            # 若為含「什／麼／怎／這／那／哪／個／們／沒」等文白多音字的普通話詞（如「什麼」在 rime 僅收 seq moq，缺 zeq meq），補齊其主讀音組合
            if any(c in multi_pron_mandarin_chars for c in word):
                existing_keys = {reading_key(e["pron"]) for e in data[word]}
                max_w = max((e["weight"] for e in data[word]), default=100)
                src = data[word][0]["source"]
                for pron, w in predict_readings(data, word, prefer_literary=prefer_lit):
                    rk = reading_key(pron)
                    if rk not in existing_keys:
                        data[word].append({"pron": pron, "weight": max(50, round(max_w * w)), "pct": True, "source": src})
                        existing_keys.add(rk)
                        alts += 1
            continue
        preds = predict_readings(data, word, prefer_literary=prefer_lit)
        if not preds:
            skipped += 1
            continue
        data[word] = [{"pron": pron, "weight": max(5, round(NEW_WORD_WEIGHT * w)), "pct": True, "source": label}
                      for pron, w in preds]
        added += 1
        alts += len(preds) - 1
    log(f"[predict] {added} words got predicted readings ({alts} 文白 alternates), skipped {skipped}")


# ---------------------------------------------------------------- 4.8 虛詞
def apply_function_words(data, pure_t1_map=None):
    """讀 extra/function_words.tsv：為每個寫法補上 tag 讀音與 alt 讀音，回傳 (rows, {(text, key): tag})。"""
    pure_t1_map = pure_t1_map or {}
    rows = read_tsv(os.path.join(EXTRA, "function_words.tsv"))
    tagged = {}
    synthesized = 0
    for r in rows:
        tag, text = r["tag"], r["text"]
        fw_rank = int(r.get("rank") or 0)
        base_tag = re.sub(r"（.*?）", "", tag)
        tag_readings = [x.strip() for x in base_tag.strip("{} ").split("/") if x.strip()]
        readings = tag_readings + [x for x in (r.get("alt_readings") or "").split("|") if x]
        # 虛詞讀音同樣按老派表還原 -ae（埃 ae、壗 hae）並補上無歧義陰平（如 伊 yi → yí / yi1），否則與詞源讀音並存成重複
        readings = [
            upgrade_word_pure_tone1(
                text,
                " ".join(unmerge_ae(c, x) for c, x in zip(text, rd.split())) if len(rd.split()) == len(text) else rd,
                pure_t1_map,
            )
            for rd in readings
        ]
        entries = data.setdefault(text, [])
        for rd in readings:
            key = reading_key(rd)
            ex = next((e for e in entries if reading_key(e["pron"]) == key), None)
            if not ex:
                entries.append({"pron": rd, "weight": 100, "pct": True, "source": "fw"})
                synthesized += 1
            else:
                ex["weight"] = max(ex["weight"], 100)
            tagged[(text, key.replace(" ", ""))] = (base_tag, fw_rank)
        # 多字虛詞只表示這個虛詞：去掉預測出來的其他讀音（如 扗許 leq shiu），保留的人工讀音也一併標記
        if len(text) >= 2:
            keys = {reading_key(rd) for rd in readings}
            data[text] = [e for e in entries
                          if reading_key(e["pron"]) in keys or e["source"] not in ("wuphin", "wuphin-phrases", "wuphin-map", "rime-pred")]
            for e in data[text]:
                tagged[(text, reading_key(e["pron"]).replace(" ", ""))] = (base_tag, fw_rank)
    ui_rows = [r for r in rows if r.get("category")]
    log(f"[function words] {len({r['tag'] for r in ui_rows})} UI tags ({len({r['tag'] for r in rows})} total), {len(rows)} writings, {synthesized} readings synthesized")
    return ui_rows, tagged


def apply_manual(data):
    for key, rs in MANUAL_ENTRIES.items():
        data[key] = [{"pron": p, "weight": w, "pct": True, "source": "manual"} for p, w in rs]


def normalize_weights(data):
    """把非百分比權重（絕對頻次）按同詞內最高頻次歸一化為百分比（最高者為 100）。"""
    for entries in data.values():
        max_num = max((e["weight"] for e in entries if not e["pct"]), default=0)
        for e in entries:
            if not e["pct"]:
                e["weight"] = max(1, round(e["weight"] / max_num * 100)) if max_num > 0 else 100
                e["pct"] = True


# ---------------------------------------------------------------- 7. extra
def read_tsv(path):
    if not os.path.exists(path):
        return []
    rows = []
    with open(path, encoding="utf-8") as f:
        header = None
        for line in f:
            line = line.rstrip("\r\n")
            if not line or line.startswith("#"):
                continue
            cols = line.split("\t")
            if header is None:
                header = cols
                continue
            rows.append(dict(zip(header, cols + [""] * (len(header) - len(cols)))))
    return rows


def apply_extra(data, meta, yahwe_syls=None, pure_t1_map=None):
    pure_t1_map = pure_t1_map or {}
    n = 0
    for r in read_tsv(os.path.join(EXTRA, "lexicon.tsv")):
        word, pron = r["text"], r["reading"]
        if not word:
            continue
        if pron and yahwe_syls is not None:
            pron = unmerge_pron(word, pron, yahwe_syls)
            pron = upgrade_word_pure_tone1(word, pron, pure_t1_map)
        weight = float(r.get("weight") or 100)
        if word not in data and pron:
            data[word] = [{"pron": pron, "weight": weight, "pct": True, "source": "extra"}]
        elif word in data and pron:
            rk = reading_key(pron)
            ex = next((e for e in data[word] if reading_key(e["pron"]) == rk), None)
            if ex:
                ex["weight"] = max(ex["weight"], weight)
                if ex["source"] in ("wuphin", "wuphin-phrases", "wuphin-map", "rime-pred", "essay", "domain"):
                    ex["source"] = "extra"
            elif r.get("add_reading") == "1":
                # 明確指定保留該人工讀音時，追加而非取代現有字詞的其他讀音。
                data[word].append({"pron": pron, "weight": weight, "pct": True, "source": "extra"})
            elif all(e["source"] in ("wuphin", "wuphin-phrases", "wuphin-map", "rime-pred", "essay", "domain") for e in data[word]):
                data[word] = [{"pron": pron, "weight": weight, "pct": True, "source": "extra"}]
        m = meta.setdefault(word, {})
        for k in ("era", "register", "gloss"):
            if r.get(k):
                m[k] = r[k]
        if r.get("boost"):
            m["boost"] = float(r["boost"])
        n += 1
    log(f"[extra] {n} entries")


# ---------------------------------------------------------------- 8. frequency
def load_essay():
    freq = {}
    with open(ESSAY_SRC, encoding="utf-8") as f:
        for line in f:
            parts = line.rstrip("\r\n").split("\t")
            if len(parts) == 2:
                try:
                    w = parts[0]
                    v = int(parts[1])
                    freq[w] = max(freq.get(w, 0), v)
                    # 同步異體字（爲→為、裏↔裡）詞頻，使「為什麼」「因為」「這裡」「那裡」「哪裡」具備完整語料詞頻
                    norm_w = w.replace("爲", "為")
                    if norm_w != w:
                        freq[norm_w] = max(freq.get(norm_w, 0), v)
                    if "裏" in norm_w:
                        li_w = norm_w.replace("裏", "裡")
                        freq[li_w] = max(freq.get(li_w, 0), v)
                except ValueError:
                    pass
    log(f"[essay] {len(freq)} items")
    return freq


# ---------------------------------------------------------------- 10. 口語常用詞加權
def load_wu_boost_forms():
    boost_path = os.path.join(EXTRA, "wu_colloquial_boost.txt")
    if not os.path.exists(boost_path):
        return set()
    with open(boost_path, encoding="utf-8") as f:
        return {line.strip() for line in f if line.strip() and not line.startswith("#")}


# ---------------------------------------------------------------- 9. mandarin
# luna_pinyin 中未標記權重的常見多音單字，為專業領域詞組拼合普通話讀音時指定現代通用讀音
MANDARIN_CHAR_PREFERRED = {
    "佗": "tuo", "匏": "pao", "吲": "yin", "呋": "fu", "啉": "lin", "嘌": "piao",
    "宓": "mi", "峴": "xian", "崢": "zheng", "巰": "qiu", "巽": "xun", "廄": "jiu",
    "披": "pi", "撞": "zhuang", "擷": "xie", "攜": "xie", "攣": "luan", "晟": "sheng",
    "朊": "ruan", "柵": "zha", "氯": "lv", "汀": "ting", "溴": "xiu", "燾": "tao",
    "爻": "yao", "皰": "pao", "睽": "kui", "祕": "mi", "禺": "yu", "筠": "jun",
    "箴": "zhen", "簿": "bu", "羥": "qiang", "肋": "lei", "胍": "gua", "膦": "lin",
    "裴": "pei", "觽": "xi", "躍": "yue", "遜": "xun", "鈐": "qian", "鉉": "xuan",
    "阜": "fu", "隅": "yu", "韜": "tao", "驍": "xiao",
}


def load_mandarin(essay, max_words=90000, word_domains=None):
    """luna_pinyin：字取全部讀音；詞取有語料頻次者，按頻次截斷；另為專業領域詞補齊普通話拼音與 domain 標籤。"""
    entries = {}
    luna_words = {}
    domain_char_top = {}
    for parts in read_rime_rows(LUNA_SRC):
        if len(parts) < 2:
            continue
        text, py = parts[0], parts[1].strip()
        if not re.fullmatch(r"[a-z ]+", py):
            continue
        pct = 100.0
        if len(parts) >= 3 and parts[2].strip().endswith("%"):
            try:
                pct = float(parts[2].strip()[:-1])
            except ValueError:
                pass
        key = (text, py)
        entries[key] = max(entries.get(key, 0), pct)
        if len(text) == 1:
            if pct > domain_char_top.get(text, ("", -1))[1]:
                domain_char_top[text] = (py, pct)
        else:
            nt = normalize_variants(text)
            if pct > luna_words.get(nt, ("", -1))[1]:
                luna_words[nt] = (py, pct)
    for ch, py in MANDARIN_CHAR_PREFERRED.items():
        domain_char_top[ch] = (py, 100.0)

    chars = [(t, p, pct) for (t, p), pct in entries.items() if len(t) == 1 and essay.get(t, 0) > 0]
    words = [(t, p, pct) for (t, p), pct in entries.items() if len(t) >= 2 and essay.get(t, 0) > 0]
    # luna_pinyin 本身只收少量詞；essay 語料中的常用詞用各字的首選讀音拼合
    top_reading = {}
    for (t, p), pct in entries.items():
        if len(t) == 1 and pct >= top_reading.get(t, ("", -1))[1]:
            top_reading[t] = (p, pct)
    have = {t for t, _, _ in words}
    composed = 0
    for w, f in essay.items():
        if 2 <= len(w) <= 4 and f >= 30 and w not in have and all(c in top_reading for c in w):
            words.append((w, " ".join(top_reading[c][0] for c in w), 100.0))
            composed += 1
    words.sort(key=lambda x: -essay.get(x[0], 0))
    words = words[:max_words]
    base_rows = [(t, p, pct, None) for t, p, pct in chars + words]

    domain_rows = []
    if word_domains:
        base_texts = {normalize_variants(t) for t, _, _, _ in base_rows}
        norm_domains = collections.defaultdict(list)
        for w, dom_str in word_domains.items():
            nw = normalize_variants(w)
            if len(nw) < 2 or nw in base_texts:
                continue
            for d in dom_str.split(","):
                if d and d not in norm_domains[nw]:
                    norm_domains[nw].append(d)
        for nw, ds in norm_domains.items():
            if nw in luna_words:
                py = luna_words[nw][0]
            else:
                parts = []
                i, n = 0, len(nw)
                ok = True
                while i < n:
                    matched = False
                    for L in range(min(4, n - i), 1, -1):
                        sub = nw[i:i + L]
                        if sub in luna_words:
                            parts.append(luna_words[sub][0])
                            i += L
                            matched = True
                            break
                    if not matched:
                        c = nw[i]
                        if c not in domain_char_top:
                            ok = False
                            break
                        parts.append(domain_char_top[c][0])
                        i += 1
                if not ok:
                    continue
                py = " ".join(parts)
            domain_rows.append((nw, py, 100.0, ",".join(ds)))

    log(f"[mandarin] chars {len(chars)}, words {len(words)} (composed {composed}), domain {len(domain_rows)}")
    return base_rows + domain_rows


# ---------------------------------------------------------------- 11. T→S
def load_t2s():
    with open(OVERRIDES, encoding="utf-8") as f:
        ov = json.load(f)
    invariant = set(ov.get("invariant", []))
    table = {}
    for name in ("TSCharacters.txt", "TSPhrases.txt"):
        with open(os.path.join(OPENCC_DIR, name), encoding="utf-8") as f:
            for line in f:
                line = line.rstrip("\r\n")
                if "\t" not in line:
                    continue
                k, v = line.split("\t", 1)
                if name == "TSPhrases.txt":
                    table[k] = v.split(" ")[0]
                else:
                    table.setdefault(k, v.split(" ")[0])
    table.update(ov.get("t2s", {}))
    table.pop("箇", None)  # 專案例外：「箇」與「个」須區分，簡體保留「箇」
    for ch in invariant:
        table.pop(ch, None)
    log(f"[t2s] {len(table)} entries, invariant {sorted(invariant)}")
    return table, invariant


def to_simplified(text, table, invariant, max_len):
    out, i, n = [], 0, len(text)
    while i < n:
        if text[i] in invariant:
            out.append(text[i]); i += 1; continue
        for L in range(min(max_len, n - i), 0, -1):
            seg = text[i:i + L]
            if seg in table:
                out.append(table[seg]); i += L; break
        else:
            out.append(text[i]); i += 1
    return "".join(out)


# ---------------------------------------------------------------- scoring
NON_LOCATIVE_LAON_SUBSTRS = (
    "浪費", "浪漫", "大浪", "破浪", "聲浪", "新浪", "衝浪", "波浪", "流浪",
    "浪潮", "海浪", "風浪", "浪花", "熱浪", "巨浪", "滄浪", "浪尖", "駭浪", "浪跡",
    "浪湧", "浪濤", "作浪", "浪得", "浪卡", "惡浪", "白浪", "樂浪", "浪當",
    "浪裏", "起浪", "浪蕩", "淋浪", "浪吼", "激浪", "雪浪", "浪木", "馬浪", "浪形",
    "浪川", "浪峯", "浪峰", "播浪", "輕浪", "鼓浪", "碧浪", "浪痕", "浪泊", "浪遏",
    "搨浪", "逐浪", "擺浪", "浪子", "後浪", "一浪", "光頭浪湯", "班浪錢", "網浪油",
    "單浪", "收曬浪", "曬浪", "灑浪", "響浪浪", "浪浪", "健浪", "豁浪", "連浪",
    "萬里浪", "博浪", "趕浪頭", "摜浪頭", "滑浪",
)


def is_locative_laon_entry(word, idx, tag, dom):
    """識別詞庫中代表方位詞「上面」（{laon}）的「浪／丄／埌」複合詞，標記為 {laon_loc}。"""
    if tag is not None or dom is not None or len(word) < 2 or len(word) != len(idx):
        return False
    if word in ("登勒浪", "登扗丄", "浪人", "浪頭", "面子浪人", "第浪", "何浪", "利浪", "浪搭", "府浪", "迭浪"):
        return False
    if not any((ch in ("浪", "丄", "埌")) and syl == "laon" for ch, syl in zip(word, idx)):
        return False
    if any(sub in word for sub in NON_LOCATIVE_LAON_SUBSTRS):
        return False
    return True


# ---------------------------------------------------------------- 吳語口語正字法正規化
# 祈使／文言／成語／標語中的真「勿」（wù），以及文白邊界雙字詞與疑義詞頭（保留不動，避免誤傷）
PRESERVED_VEQ_WORDS = {
    "勿擾", "勿忘", "勿丟垃圾", "勿喝", "勿入", "勿悲", "勿濫",
    "莫若勿爲", "早占勿藥", "少安勿躁", "厥疾勿瘳",
    # 文白邊界雙字詞與疑義詞頭（依保守原則保留原貌）
    "勿動", "勿送", "勿遠送", "勿許", "勿論", "勿必", "勿經", "勿喜", "勿消", "勿止",
    "分勿", "挨勿", "得勿", "一顏勿", "勿在乎此", "勿操至於", "勿造至於", "勿糙至於",
}

PRESERVED_VEQ_PREFIXES = ("請勿", "切勿", "非禮勿", "勿以", "勿庸")

# 動詞「搿／軋」（拾／握／結交）或待確認異形詞，不可正規化為近指代詞「箇」
PRESERVED_GEQ_WORDS = {
    "丟了黃金搿綠磚", "道搿", "搿五搿六", "搿姘頭", "搿腰", "搿叻", "搿總", "嗰總",
}

# 特定口語代詞／連詞異形整詞正規化（word → (canonical_word, required_reading_key_or_None)）
SPECIAL_ORTHO_MAP = {
    "嗰恁": ("箇能", "geq nen"),
    "嗰恁個": ("箇能个", "geq nen gheq"),
    "嗰恁介": ("箇能介", "geq nen ka"),
    "搿麼叫": ("箇末叫", "geq meq ciau"),
    "搿麼教": ("箇末叫", "geq meq ciau"),
    "搿末教": ("箇末叫", "geq meq ciau"),
    "箇麼": ("箇末", "geq meq"),
    "箇麼叫": ("箇末叫", "geq meq ciau"),
    "箇麼教": ("箇末叫", "geq meq ciau"),
    "箇末教": ("箇末叫", "geq meq ciau"),
    "勿然麼": ("弗然末", "veq zoe meq"),
    "弗然麼": ("弗然末", "veq zoe meq"),
    "哪恁想個": ("哪能想个", "na nen sian gheq"),
    "阿裏": ("阿里", None),
}

# 第三人稱／遠指「咿…」異寫 → 「伊…」（首音節 i 同步升級為陰平 yí，保留擬聲詞「咿呀／咿唔／咿啞／咿哩呱喇」）
YI_PRONOUN_MAP = {
    "咿墶": "伊𡍲",
    "咿墶裏": "伊𡍲裏",
    "咿𡍲": "伊𡍲",
    "咿𡍲裏": "伊𡍲裏",
    "咿個": "伊個",
    "咿頭": "伊頭",
    "咿歇": "伊歇",
    "咿歇裏": "伊歇裏",
    "咿歇辰光": "伊歇辰光",
    "咿面": "伊面",
    "咿隻": "伊隻",
}

# 遠指代詞「埃」（e/ae）明確白名單（排除全部 54 條「悲哀／哀樂／哀求」等書面詞）
E_DEMONSTRATIVE_WORDS = {
    "哀個辰光", "哀歇辰光", "哀個能", "哀點點", "哀能樣子", "哀能介", "哀樣",
    "哀個戶蕩", "哀搭裏", "哀𡍲裏", "哀搭塊", "哀眼眼", "哀面搭", "哀面𡍲",
}

# 處所詞尾「𡍲」（taeq/taq）明確白名單（排除動詞「搭車／搭配」、連詞「搭仔」、熟語「瞎七搭八」與時間詞尾「昨日搭／前日子搭」）
TAEQ_LOCATIVE_WORDS = {
    "阿里搭", "何裏搭", "何裏墶", "嚡裏搭", "鞋裏搭", "落裏搭", "陸裏搭", "洛裏搭", "己裏搭",
    "箇墶裏", "箇搭裏", "搿搭裏", "嗰搭裏", "迭墶裏", "迭搭裏", "埃搭裏", "哀搭裏",
    "箇搭塊", "搿搭塊", "迭搭塊", "埃搭塊", "哀搭塊", "迭搭場化", "迭搭戶蕩",
    "箇面墶", "箇面搭", "搿面搭", "嗰面搭", "埃面搭", "哀面搭", "特面搭",
    "別搭", "別搭裏", "別搭塊", "別搭地方", "別搭場化", "別搭戶蕩",
    "各搭", "各搭地方",
}

# 句尾體／事態助詞「勒／垃」→「了」（保留吳語讀音 leq，不隨處所介詞 {leq/laq} 改寫為「在」）
SENTENCE_FINAL_LEQ_WORDS = {
    "嘸沒勒", "好勒", "勿好勒", "弗好勒", "乃末好勒", "忘記脫垃",
    "講勒", "讀勒", "費勒", "要勒", "快勒", "用勒", "得勒", "發勒",
    "倒勒", "開展勒", "強勒", "併勒", "蓋勒", "謝勒", "丟勒", "夾勒",
    "逼勒", "磨勒",
}

# 處所介詞／進行體「勒／垃」→ 基準字「在」（隨 {leq/laq} 正字法預設動態連動為 在／扗／勒／垃／辣）
LOCATIVE_LEQ_WORDS = {
    "還勒", "住勒", "蹲勒", "塞勒", "放勒", "登勒",
    "立垃", "正立垃", "正垃", "垃做", "垃想", "我勒想", "垃陌生頭",
    "記垃心裏", "好雨落勒荒田裏", "打蛇打垃七寸裏", "好戲有垃後頭",
    "冷勒風裏窮勒債裏", "歲數活垃狗身路", "大鑊移垃小鑊裏",
    "肉酥垃汁裏", "田雞捉垃簏裏",
    "擺明垃個", "擺明扗個", "明擺垃個", "明擺扗個",
    "有垃起", "有垃", "有垃沿咾",
}

# 領屬／形容詞名物化／句尾結構助詞「個（gheq）」→「个」（排除數量詞「一個／三個／箇個／埃個／何裏個」與動賓省「一」結構）
POSSESSIVE_CLAUSE_GHEQ_WORDS = {
    "我個", "儂個", "儂用儂個", "阿拉個", "伊拉個", "㑚個", "是㑚個", "我㑚個",
    "伲個", "我伲個", "我裏個", "我奴個", "是奴個", "是渠個", "是渠拉個",
    "自家個", "人家個", "別人家個", "啥人個", "屋裏個", "後頭個", "地方個", "他個", "你個",
    "終歸是勿錯個", "終歸是弗錯個", "搿能個", "箇能個", "嗰恁個", "能個",
    "勿一樣個", "弗一樣個", "一樣個", "勿是個", "弗是個",
    "勿好算個", "弗好算個", "勿算個", "弗算個", "勿識字個", "弗識字個", "識字個",
    "老好個", "滿好個", "好個", "新個", "老個", "小個", "大個", "真個", "假個",
    "對個", "靈個", "貴個", "近個", "夠個", "要緊個", "男個", "女個", "老明個",
    "獨有個", "一道個", "生成個", "習慣個", "曉得個", "儕有個", "講好個",
    "哪能想個", "哪恁想個", "剛剛來個", "要搬個", "講講個", "扣脫個", "受傷個",
    "擺明垃個", "擺明扗個", "擺明在個", "明擺垃個", "明擺扗個", "明擺在個",
    "有眼數個", "小蟹頭爿嘸得個", "搭鑊子個", "辣塊裏個",
    "做生活個", "開車子個", "做小生意個", "當兵個", "送信個", "掃地皮個",
    "種田個", "做衣裳個", "淨衣裳個", "汏衣裳個", "掃街路個", "殺豬玀個",
    "擺攤頭個", "斫黑柴個",
}

# 給予／被動虛詞 {peq} 複合詞（收斂「畀」→ 基準字「撥」，並在執行期隨 {peq} 預設動態改寫為 畀／撥；排除動詞「調撥／撩撥／挑撥／撥弗倒」）
DATIVE_PEQ_WORDS = {
    "買撥", "送撥", "先撥", "併撥", "再撥儂", "傳撥儂", "傳撥我",
    "弗撥", "撥了", "撥人家", "也撥", "是撥", "就撥", "沒撥", "撥拉篤",
}

NON_FW_PHRASE_WORDS = {
    "箇中", "以弗所", "弗特", "土拉弗氏菌", "弗洛勒斯島", "弗落德",
    "弗里德里希", "阿弗洛狄忒", "阿拉弗拉海", "弗基本", "弗成文",
    "調撥", "撩撥", "下撥", "分撥",
}

TRANSLITERATION_CHARS = set("斯爾克洛德吉尼亞蘭特曼納伯格夫斯基姆斯頓")

SOURCE_PRIORITY = {
    "manual": 6, "extra": 6, "fw": 5, "zaonhe": 4, "rime": 3,
    "wuphin-phrases": 2, "wuphin-map": 2, "wuphin": 1, "essay": 1,
    "rime-pred": 0, "domain": 0,
}


def is_preserved_literary_veq(word):
    if word in PRESERVED_VEQ_WORDS or word.startswith(PRESERVED_VEQ_PREFIXES):
        return True
    if len(word) == 4 and word[0] == "寧" and word[2] == "勿":
        return True
    return False


def rewrite_wu_orthography_entry(word, pron):
    """將無歧義的口語虛詞複合詞／短語正規化為 Navi 基準表記，回傳 (new_word, new_pron) 或 None（表示丟棄該誤讀）。"""
    idx = W.index_reading(pron)
    if len(word) < 2 or len(word) != len(idx):
        return word, pron

    # 修正「何裏*」複合詞在合成源中被誤用文讀 wu li 的情況（統一為口語 gha li）
    if word.startswith("何裏") and len(word) >= 3 and idx[0] == "wu" and idx[1] == "li":
        syls = pron.split(" ")
        syls[0] = "gha"
        pron = " ".join(syls)
        idx = W.index_reading(pron)

    if word in SPECIAL_ORTHO_MAP:
        target_word, req_rk = SPECIAL_ORTHO_MAP[word]
        rk = " ".join(idx)
        if req_rk is not None:
            if rk != req_rk:
                return None
            return target_word, pron
        if word == "阿裏" and idx[0] in ("a", "aeq", "aq") and idx[1] == "li":
            if idx[0] in ("aeq", "aq"):
                return None
            return "阿里", "a li"

    if word in YI_PRONOUN_MAP and idx[0] in ("i", "yi"):
        syls = pron.split(" ")
        if idx[0] == "i":
            syls[0] = "yí"
        return YI_PRONOUN_MAP[word], " ".join(syls)

    if word == "擺煞垃壗" and idx[2] in ("laq", "leq", "laeq") and idx[3] in ("he", "hae"):
        return "擺煞扗許", pron
    if word == "囥勒該" and idx[1] in ("leq", "laq", "laeq") and idx[2] == "ke":
        return "囥扗居", pron
    if word == "登勒浪" and idx[1] in ("leq", "laq", "laeq") and idx[2] == "laon":
        return "登扗丄", pron

    chars = list(word)
    syls = pron.split(" ")

    # 疑問代詞「嚡裏／鞋裏／阿裏」長短語 → 「何裏…」
    if len(chars) >= 3 and "".join(chars[:2]) in ("嚡裏", "鞋裏", "阿裏") and idx[0] in ("gha", "ha", "a", "aeq", "aq") and idx[1] == "li":
        chars[0], chars[1] = "何", "裏"
        syls[0] = "gha"
        idx[0] = "gha"

    if word in E_DEMONSTRATIVE_WORDS and idx[0] in ("e", "ae") and chars[0] == "哀":
        chars[0] = "埃"
    if word in TAEQ_LOCATIVE_WORDS:
        for i, (ch, syl) in enumerate(zip(chars, idx)):
            if ch in ("搭", "墶") and syl in ("taeq", "taq"):
                chars[i] = "𡍲"
    if word not in PRESERVED_GEQ_WORDS:
        for i, (ch, syl) in enumerate(zip(chars, idx)):
            if ch in ("搿", "嗰") and syl == "geq":
                chars[i] = "箇"
    if is_locative_laon_entry("".join(chars), idx, None, None):
        for i, (ch, syl) in enumerate(zip(chars, idx)):
            if ch in ("浪", "埌") and syl == "laon":
                if i > 0 and chars[i - 1] in ("勒", "拉", "來", "辣", "垃", "扗"):
                    continue
                chars[i] = "丄"
    if "勿" in chars and not is_preserved_literary_veq(word):
        for i, (ch, syl) in enumerate(zip(chars, idx)):
            if ch == "勿" and syl == "veq":
                chars[i] = "弗"

    # 句尾「勒／垃」→「了」；處所／進行「勒／垃」→「在」
    cur_word = "".join(chars)
    if word in SENTENCE_FINAL_LEQ_WORDS or cur_word in SENTENCE_FINAL_LEQ_WORDS:
        if chars[-1] in ("勒", "垃") and idx[-1] in ("leq", "laq", "laeq", "la"):
            chars[-1] = "了"
            syls[-1] = "leq"
            idx[-1] = "leq"
    elif word in LOCATIVE_LEQ_WORDS or cur_word in LOCATIVE_LEQ_WORDS:
        for i, (ch, syl) in enumerate(zip(chars, idx)):
            if ch in ("勒", "垃", "扗") and syl in ("leq", "laq", "laeq", "la"):
                chars[i] = "在"

    for i, (ch, syl) in enumerate(zip(chars, idx)):
        if ch == "𠲎" and syl in ("va", "vaq"):
            chars[i] = "伐"
    if word in ("爲啥嘮", "爲啥佬") and idx[-1] == "lau":
        chars[-1] = "咾"
    if "𡢿" in chars and word != "𡢿指":
        for i, (ch, syl) in enumerate(zip(chars, idx)):
            if ch == "𡢿" and syl == "non":
                chars[i] = "儂"

    # 收斂「畀（peq）」→ 基準字「撥」
    if "畀" in chars:
        for i, (ch, syl) in enumerate(zip(chars, idx)):
            if ch == "畀" and syl == "peq":
                chars[i] = "撥"

    # 領屬／形容詞／句尾結構助詞「個（gheq）」→「个」
    cur_word = "".join(chars)
    if (word in POSSESSIVE_CLAUSE_GHEQ_WORDS or cur_word in POSSESSIVE_CLAUSE_GHEQ_WORDS) and chars[-1] == "個":
        if idx[-1] == "gheq":
            chars[-1] = "个"
        elif idx[-1] == "ku":
            return None

    return "".join(chars), " ".join(syls)


def _merge_normalized_entry(dst, e):
    rk = reading_key(e["pron"])
    rtk = reading_tone_key(e["pron"])
    ex = next((x for x in dst if reading_tone_key(x["pron"]) == rtk), None)
    if ex is None:
        ex = next((x for x in dst if reading_key(x["pron"]) == rk), None)
    if ex is None:
        dst.append(dict(e))
        return
    ex["weight"] = max(ex["weight"], e["weight"])
    if SOURCE_PRIORITY.get(e["source"], 0) > SOURCE_PRIORITY.get(ex["source"], 0):
        ex["source"] = e["source"]
    if W.yinping_mask(e["pron"]) and not W.yinping_mask(ex["pron"]) and e["source"] not in SYNTHETIC_SOURCES:
        ex["pron"] = e["pron"]


def normalize_wu_orthography_entries(data, meta, essay, wu_forms, fw_tagged, word_domains):
    """正規化上游口語虛詞短語並合併異寫重複項，同時保留正字法連動標籤所需元數據。"""
    fw_words = {w for (w, _k) in fw_tagged}
    normalized_targets = set()
    normalized_count = 0

    for word in list(data.keys()):
        if len(word) < 2 or word in fw_words or word in word_domains:
            continue
        entries = data[word]
        kept = []
        moved_targets = set()
        dropped_any = False
        for e in entries:
            res = rewrite_wu_orthography_entry(word, e["pron"])
            if res is None:
                dropped_any = True
                continue
            target, new_pron = res
            if target != word or new_pron != e["pron"]:
                updated = dict(e)
                updated["pron"] = new_pron
                _merge_normalized_entry(data.setdefault(target, []), updated)
                if target != word:
                    moved_targets.add(target)
                    if target not in fw_words and target not in NON_FW_PHRASE_WORDS:
                        normalized_targets.add(target)
                else:
                    if word not in NON_FW_PHRASE_WORDS:
                        normalized_targets.add(word)
            else:
                kept.append(e)
        if moved_targets or dropped_any or len(kept) != len(entries):
            if moved_targets:
                normalized_count += 1
            if kept:
                existing_self = data.get(word, []) if word in moved_targets else []
                for k_e in kept:
                    _merge_normalized_entry(existing_self, k_e)
                data[word] = existing_self
            elif word not in moved_targets:
                data.pop(word, None)
            old_freq = essay.get(word, 0)
            old_in_wu = word in wu_forms
            old_meta = meta.get(word)
            for target in moved_targets:
                if old_freq > essay.get(target, 0):
                    essay[target] = old_freq
                if old_in_wu:
                    wu_forms.add(target)
                if old_meta:
                    tm = meta.setdefault(target, {})
                    for k, v in old_meta.items():
                        tm.setdefault(k, v)
            if word not in data and word in meta:
                meta.pop(word, None)

    log(f"[wu-ortho] normalized {normalized_count} non-canonical function-word phrases into {len(normalized_targets)} canonical entries")
    return normalized_targets


def is_fw_phrase_entry(word, idx, tag, dom, source, normalized_targets):
    """識別應隨用戶正字法預設（如『上海話大詞典』『傳教士』）動態連動的多字口語虛詞短語（標記為 {fw_phrase}）。"""
    if tag is not None or dom is not None or len(word) < 2 or len(word) != len(idx):
        return False
    if word in NON_FW_PHRASE_WORDS:
        return False
    if word in DATIVE_PEQ_WORDS:
        return True
    if word in normalized_targets:
        # 純句尾「…了」（無其他可變正字法詞素如「弗」）無需標記 {fw_phrase}
        if word.endswith("了") and not any(c in word for c in "弗箇埃𡍲丄伐咾儂扗在个"):
            return False
        return True
    if source in ("essay", "wuphin-map", "domain"):
        return False
    if any(ch in TRANSLITERATION_CHARS for ch in word):
        return False
    if word in ("儂好", "謝謝儂", "正好垃拉", "擺煞扗許", "囥扗居", "登扗丄"):
        return True
    if word.startswith("何裏") and idx[0] == "gha" and idx[1] == "li":
        return True
    if word.startswith(("伊𡍲", "伊歇", "伊頭", "伊隻")) and idx[0] == "yi":
        return True
    for ch, syl in zip(word, idx):
        if ch == "弗" and syl == "veq":
            return True
        if ch == "箇" and syl == "geq":
            return True
        if ch == "𡍲" and syl in ("taeq", "taq"):
            return True
        if ch == "伐" and syl in ("va", "vaq"):
            return True
        if ch == "在" and syl in ("leq", "laq", "laeq", "la", "le"):
            return True
        if ch == "个" and syl == "gheq":
            return True
    if word.startswith(("埃個", "埃歇", "埃能", "埃點", "埃眼", "埃𡍲", "埃面", "埃樣")) and idx[0] in ("e", "ae"):
        return True
    return False


def score(word, reading_weight, source, essay, meta, wu_forms, domain_freqs=None):
    """排序分數（越大越前）。v0 啟發式，之後由 AI 管線／用戶詞頻修正。"""
    f = essay.get(word, 0)
    if f == 0 and domain_freqs and word in domain_freqs:
        f = min(domain_freqs[word], 5000)
    if f == 0 and len(word) >= 2:
        # 語料沒有的詞：用各字頻次的幾何平均打折估計
        cf = [essay.get(c, 0) for c in word]
        f = math.exp(sum(math.log(1 + x) for x in cf) / len(cf)) * 0.02 if all(cf) else 0
    s = math.log(1 + f)
    s += math.log(max(reading_weight, 1) / 100.0) * 2.0  # 非默認讀音明顯降權
    s += {"zaonhe": 1.0, "manual": 1.5, "extra": 1.5, "suwu": 0.0, "rime": 0.3, "fw": 0.5,
          "wuphin-phrases": 0.0, "wuphin-map": 0.0,
          "wuphin": -0.5, "essay": -0.6, "rime-pred": -0.8, "domain": -0.4}.get(source, 0)
    if word in wu_forms:
        s += 4.0  # 上海話特有說法（來自 WU_LEX 的滬語形式）
    s += meta.get(word, {}).get("boost", 0)
    return int(round(s * 1000))


def merge_simplified_duplicates(data, meta, t2s, invariant, t2s_max, fw_tagged):
    """全庫合併同音純簡體重複詞條為繁體（保留 {gheq} 的『个』系正字法與『下面／下麵』等真異義詞）。"""
    fw_words = {w for (w, _k) in fw_tagged}
    by_simp = collections.defaultdict(list)
    for w in list(data.keys()):
        if len(w) < 2:
            continue
        s = to_simplified(w, t2s, invariant, t2s_max)
        if s != w:
            by_simp[s].append(w)

    merged_words = 0
    for simp_word, trad_candidates in by_simp.items():
        if simp_word not in data:
            continue
        if simp_word in fw_words or "个" in simp_word or simp_word in KEEP_DISTINCT_SIMP_WORDS:
            continue
        if simp_word.startswith("台支"):
            continue
        simp_entries = data[simp_word]
        simp_keys = {reading_key(e["pron"]) for e in simp_entries}
        matching_trads = [
            tw for tw in trad_candidates
            if tw in data and ({reading_key(e["pron"]) for e in data[tw]} & simp_keys)
        ]
        if not matching_trads:
            continue
        # 若有多個繁體候選（如 冷麵 / 冷麪），優先選常用規範字（麵 > 麪）或現有條目權重較高者
        matching_trads.sort(key=lambda tw: ("麪" not in tw, len(data[tw]), tw), reverse=True)
        target = matching_trads[0]
        dst = data[target]
        for e in data.pop(simp_word):
            rtk = reading_tone_key(e["pron"])
            ex = next((x for x in dst if reading_tone_key(x["pron"]) == rtk), None)
            if ex is None:
                # 若繁體目標詞已有同音讀音（僅簡體缺調標），不追加多餘無調重複項
                ex_plain = next((x for x in dst if reading_key(x["pron"]) == rtk[0]), None)
                if ex_plain is not None:
                    ex_plain["weight"] = max(ex_plain["weight"], e["weight"])
                else:
                    dst.append(e)
            else:
                ex["weight"] = max(ex["weight"], e["weight"])
        if simp_word in meta:
            sm = meta.pop(simp_word)
            tm = meta.setdefault(target, {})
            for k, v in sm.items():
                tm.setdefault(k, v)
        merged_words += 1
    log(f"[simp-dedup] merged {merged_words} simplified duplicate words into traditional")


# ---------------------------------------------------------------- main
def main():
    os.makedirs(OUT_DIR, exist_ok=True)
    os.makedirs(os.path.dirname(SQLITE_OUT), exist_ok=True)

    essay = load_essay()
    wu_forms = load_wu_boost_forms()
    word_domains, domain_freqs = load_domains()
    preset_words, proper_places = preset_vocabulary_words(essay)

    yahwe_syls = build_unmerge_pools()
    dropped_words = load_dropped_words()
    applied_overrides = set()
    data = load_zaonhe()
    dedup_intra(data)
    restore_unmerged_finals(data, yahwe_syls)
    calibrate_char_weights(data, yahwe_syls)
    apply_reading_overrides(data, applied=applied_overrides, warn_missing=False)
    pure_t1_map, dual_char_set = build_char_tone_maps(data)
    absorb_wuphin_words(data)
    apply_manual(data)
    restore_unmerged_finals(data, yahwe_syls)
    normalize_weights(data)
    curated_words = set(data.keys()) | dropped_words
    rime_unread, rime_invalid = merge_rime(data, yahwe_syls, curated_words=curated_words, pure_t1_map=pure_t1_map)
    absorb_words(data, rime_unread, preset_words=preset_words, domain_words=list(word_domains.keys()),
                 word_domains=word_domains, proper_places=proper_places)
    meta = {}
    apply_extra(data, meta, yahwe_syls=yahwe_syls, pure_t1_map=pure_t1_map)
    fw_rows, fw_tagged = apply_function_words(data, pure_t1_map=pure_t1_map)
    normalize_weights(data)
    merge_variant_entries(data, meta)
    apply_reading_overrides(data, applied=applied_overrides, warn_missing=True)

    t2s, invariant = load_t2s()
    t2s_max = max(len(k) for k in t2s)
    normalized_fw_targets = normalize_wu_orthography_entries(data, meta, essay, wu_forms, fw_tagged, word_domains)
    merge_simplified_duplicates(data, meta, t2s, invariant, t2s_max, fw_tagged)

    if os.path.exists(SQLITE_OUT):
        os.remove(SQLITE_OUT)
    db = sqlite3.connect(SQLITE_OUT)
    db.executescript(open(os.path.join(os.path.dirname(__file__), "schema.sql"), encoding="utf-8").read())

    syllables = {}
    invalid = list(rime_invalid)
    raw_syllables = set()
    best = {}  # (text, key) → row；同音異調雙讀編碼於 yinping 低 16 位（可讀陰平）與高 16 位（兼有非陰平）
    tone_acc = {}  # (text, key) → [curated_t1, curated_nont1, has_curated, word, idx, zero_t1, zero_nont1, has_zero_cur]
    for word, entries in data.items():
        simp = to_simplified(word, t2s, invariant, t2s_max)
        simp_col = None if simp == word else simp
        m = meta.get(word, {})
        dom = word_domains.get(word)
        for e in entries:
            idx = W.index_reading(e["pron"])
            if not idx:
                continue
            bad = [s for s in idx if not W.is_valid_syllable(s)]
            if bad:
                invalid.append((word, e["pron"], bad))
                continue
            raw_syllables.update(e["pron"].split())
            key = "".join(idx)
            tag_info = fw_tagged.get((word, key))
            tag = tag_info[0] if tag_info else None
            if tag is None and is_locative_laon_entry(word, idx, tag, dom):
                tag = "{laon_loc}"
            elif tag is None and is_fw_phrase_entry(word, idx, tag, dom, e["source"], normalized_fw_targets):
                tag = "{fw_phrase}"
            sc = score(word, e["weight"], e["source"], essay, meta, wu_forms, domain_freqs)
            if tag_info:
                sc = max(sc, 14500 - tag_info[1] * 300)  # 虛詞是高頻詞，語料（普通話）頻次不可靠，並按預設 rank 保底排序
            ymask = W.yinping_mask(e["pron"]) & 0x7FFF
            span_mask = (1 << min(len(idx), 15)) - 1
            tk = (word, key)
            acc = tone_acc.get(tk)
            if acc is None:
                acc = [0, 0, False, word, idx, 0, 0, False]
                tone_acc[tk] = acc
            if e["source"] not in SYNTHETIC_SOURCES:
                if e["weight"] > 0:
                    acc[0] |= ymask
                    acc[1] |= (span_mask & ~ymask)
                    acc[2] = True
                else:
                    acc[5] |= ymask
                    acc[6] |= (span_mask & ~ymask)
                    acc[7] = True
            row = [
                word, simp_col, " ".join(idx), int(round(e["weight"])), sc,
                e["source"], m.get("gloss"),
                "".join(s[0] for s in idx),
                "".join(W.fuzzy_syllable(s) for s in idx), len(idx),
                ymask, tag, dom,
            ]
            if tk not in best or row[4] > best[tk][4]:
                best[tk] = row
    rows = []
    for tk, row in best.items():
        cur_t1, cur_nont1, has_cur, w_str, idx_list, zero_t1, zero_nont1, has_zero = tone_acc[tk]
        if has_cur:
            t1_mask = cur_t1
            dual_mask = cur_t1 & cur_nont1
        elif has_zero:
            t1_mask = zero_t1
            dual_mask = zero_t1 & zero_nont1
        else:
            t1_mask = 0
            dual_mask = 0
            if len(w_str) == len(idx_list):
                for i, (ch, syl) in enumerate(zip(w_str, idx_list)):
                    if i >= 15:
                        break
                    if (ch, syl) in pure_t1_map:
                        t1_mask |= (1 << i)
                    elif (ch, syl) in dual_char_set:
                        t1_mask |= (1 << i)
                        dual_mask |= (1 << i)
            else:
                t1_mask = row[10]
        row[10] = t1_mask | (dual_mask << 16)
        rows.append(tuple(row))
    for r in rows:
        for s in W.index_reading(r[2]):
            syllables[s] = syllables.get(s, 0) + 1
    db.executemany(
        "INSERT INTO entry(text, simp, reading, reading_weight, score, source, gloss,"
        " initials, fuzzy_key, syllable_count, yinping, fw_tag, domain) VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?)", rows)
    db.executemany("INSERT INTO syllable(text, count) VALUES (?,?)", sorted(syllables.items()))
    log(f"[entry] {len(rows)} rows, {len(syllables)} syllables, {len(invalid)} invalid readings skipped")

    # 普通話（含專業領域詞庫包，附帶 domain 標籤供開啟領域時啟用）
    mrows = []
    domain_freqs_norm = {}
    for w, freq in domain_freqs.items():
        nw = normalize_variants(w)
        domain_freqs_norm[nw] = max(domain_freqs_norm.get(nw, 0), freq)
    pinyin_syllables = set()
    seen_mandarin = set()
    for text, py, pct, dom in load_mandarin(essay, word_domains=word_domains):
        text = normalize_variants(text)
        if (text, py) in seen_mandarin:
            continue
        seen_mandarin.add((text, py))
        syls = py.split()
        pinyin_syllables.update(syls)
        f = essay.get(text, 0)
        if dom:
            f = max(f, min(domain_freqs_norm.get(text, 1000), 2500))
        sc = int(round((math.log(1 + f) + math.log(max(pct, 1) / 100.0) * 2.0 + (-0.4 if dom else 0.0)) * 1000))
        msimp = to_simplified(text, t2s, invariant, t2s_max)
        mrows.append((text, None if msimp == text else msimp, py,
                      "".join(s[0] for s in syls), sc, dom))
    db.executemany("INSERT INTO mandarin(text, simp, pinyin, initials, score, domain) VALUES (?,?,?,?,?,?)", mrows)
    db.executemany("INSERT INTO pinyin_syllable(text) VALUES (?)", [(x,) for x in sorted(pinyin_syllables)])
    log(f"[mandarin] {len(mrows)} rows")

    db.executemany("INSERT INTO function_word(tag, category, text, rank, ord, source) VALUES (?,?,?,?,?,?)",
                   [(r["tag"], r["category"], r["text"], int(r["rank"]), i, r.get("source") or "")
                    for i, r in enumerate(fw_rows)])
    db.executemany("INSERT INTO t2s(k, v) VALUES (?,?)", sorted(t2s.items()))
    db.executemany("INSERT INTO meta(k, v) VALUES (?,?)", [
        ("schema_version", "4"),
        ("t2s_max", str(t2s_max)),
        # 語料總頻次的自然對數 ×1000：score − log_total ≈ 1000 × ln P(word)，整句組詞時每詞扣除
        ("log_total", str(int(round(math.log(sum(essay.values())) * 1000)))),
        ("t2s_invariant", "".join(sorted(invariant))),
    ])
    db.commit()
    db.execute("VACUUM")
    db.close()

    # 可 diff 的 TSV（code review 詞庫變更用）
    with open(os.path.join(OUT_DIR, "lexicon.tsv"), "w", encoding="utf-8") as f:
        f.write("text\treading\treading_weight\tscore\tsource\n")
        for r in sorted(rows, key=lambda r: (r[2].replace(" ", ""), -r[4])):
            f.write(f"{r[0]}\t{r[2]}\t{r[3]}\t{r[4]}\t{r[5]}\n")
    with open(os.path.join(OUT_DIR, "invalid_readings.tsv"), "w", encoding="utf-8") as f:
        for w, p, bad in invalid:
            f.write(f"{w}\t{p}\t{' '.join(bad)}\n")
    # 導出可獨立託管下載的領域詞庫包（Data/build/packs/<domain>.json + manifest.json）
    packs_dir = os.path.join(OUT_DIR, "packs")
    os.makedirs(packs_dir, exist_ok=True)
    by_domain = collections.defaultdict(list)
    for r in rows:
        dom_str = r[12]
        if not dom_str:
            continue
        r_key = r[2].replace(" ", "")
        r_simp = r[1] if r[1] is not None else r[0]
        for d in dom_str.split(","):
            by_domain[d].append({
                "text": r[0],
                "simp": r_simp,
                "reading": r[2],
                "score": r[4],
                "key": r_key,
                "initials": r[7],
                "fuzzy_key": r[8],
                "syllable_count": r[9],
            })
    remote_base = "https://kasan.noadiah.com/packs"
    pack_version = 2
    manifest = {"version": pack_version, "base_url": remote_base, "packs": {}}
    for d in DOMAIN_PACKS:
        items = sorted(by_domain.get(d, []), key=lambda x: (-x["score"], x["text"]))
        pack_path = os.path.join(packs_dir, f"{d}.json")
        payload = {"domain": d, "version": pack_version, "count": len(items), "entries": items}
        with open(pack_path, "w", encoding="utf-8") as f:
            json.dump(payload, f, ensure_ascii=False, separators=(",", ":"))
        manifest["packs"][d] = {
            "file": f"{d}.json",
            "url": f"{remote_base}/{d}.json",
            "count": len(items),
            "bytes": os.path.getsize(pack_path),
        }
    with open(os.path.join(packs_dir, "manifest.json"), "w", encoding="utf-8") as f:
        json.dump(manifest, f, ensure_ascii=False, indent=2)
    log(f"[packs] exported {len(DOMAIN_PACKS)} downloadable domain packs to {packs_dir}")

    # Python ⇄ Swift 正規化一致性測試向量
    samples = sorted(raw_syllables)
    vectors = [{"in": s, "index": W.index_syllable(s), "fuzzy": W.fuzzy_syllable(W.index_syllable(s))}
               for s in samples]
    with open(os.path.join(ROOT, "Tests", "NaviCoreTests", "Resources", "wugniu_vectors.json"), "w",
              encoding="utf-8") as f:
        json.dump(vectors, f, ensure_ascii=False, indent=0)
    # 陰平字表（審閱用）
    with open(os.path.join(OUT_DIR, "yinping_chars.tsv"), "w", encoding="utf-8") as f:
        for r in sorted(rows, key=lambda r: r[2].replace(" ", "")):
            if r[10] and len(r[0]) == 1:
                f.write(f"{r[0]}\t{r[2]}\n")
    log(f"[yinping] {sum(1 for r in rows if r[10])} entries carry 陰平 syllables")
    log(f"[done] {SQLITE_OUT} ({os.path.getsize(SQLITE_OUT) // 1024} KB)")


if __name__ == "__main__":
    main()
