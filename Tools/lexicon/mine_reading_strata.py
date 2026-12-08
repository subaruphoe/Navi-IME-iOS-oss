#!/usr/bin/env python3
"""找出詞庫裏「只差一個字的文白讀」的重複讀音，產生修正候選，寫入 Data/extra/reading_candidates.tsv。

例：日鱟 有 gniq heu 與 zeq heu 兩讀，差在「日」的白讀 gniq／文讀 zeq。多半只有一個是真的搭配，
另一個是源頭（wuphin、rime-pred 等）按單字讀音自動拼出來的。

判斷依據（只產生候選，人工審核後才寫入 reading_overrides.tsv）：
- 文白對立規則：
  A 舌根／喉 vs 舌面（覺 koq／cioq、家 ka／cia、交 kau／ciau）：舌根、喉音、零聲母爲白，舌面＋i 爲文。
  B 鼻音 vs 濁阻塞（日 gniq／zeq、人 gnin／zen、物 meq／veq）：鼻音爲白，濁擦／濁塞爲文。
  韻母層次（大 du／da、拖 thu／tha）規則分不出，不列。
- 證據：讀音來源（人工校對的 zaonhe／extra 優於自動拼合的 wuphin／rime-pred）、分數差。
建議保留證據較強的一讀、刪去另一讀；兩讀證據相當時標爲「需判斷」。

  python3 Tools/lexicon/mine_reading_strata.py
  python3 Tools/lexicon/review_suggestions.py --readings
"""
import collections
import os
import sqlite3
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
DB = os.path.join(ROOT, "Sources/NaviLexiconData/Resources/navi.sqlite")
EXTRA = os.path.join(ROOT, "Data/extra")
CANDIDATES = os.path.join(EXTRA, "reading_candidates.tsv")
OVERRIDES = os.path.join(EXTRA, "reading_overrides.tsv")
REJECTED = os.path.join(EXTRA, "reading_rejected.tsv")
HEADER = ["text", "reading", "action", "weight", "note", "keep", "evidence"]

# 人工校對源 > 自動拼合源
SOURCE_RANK = {"extra": 5, "manual": 5, "fw": 5, "zaonhe": 4, "suwu": 4, "rime": 3,
               "wuphin-phrases": 2, "wuphin-map": 2, "wuphin": 2,
               "domain": 1, "rime-pred": 1, "essay": 1}
MIN_SCORE = 6000   # 只看較常用的詞，冷僻詞以後再處理

INITIALS = sorted(["tsh", "ts", "ch", "c", "j", "sh", "kh", "k", "g", "gh", "gn", "ng", "ph", "p", "b",
                   "m", "f", "v", "th", "t", "d", "n", "l", "s", "z", "h", "y", "w", "nh", "mh", "lh", "nk"],
                  key=len, reverse=True)
VELAR = {"k", "kh", "g", "h", "gh", ""}
PALATAL = {"c", "ch", "j", "sh", "gn", "y"}
NASAL = {"gn", "ng", "m", "n"}
OBSTRUENT = {"z", "v", "b", "d"}


def split(syl):
    for i in INITIALS:
        if syl.startswith(i):
            return i, syl[len(i):]
    return "", syl


def stratum_pair(a, b):
    """回傳 (規則, 白讀音節, 文讀音節)；不屬已知文白對立則回傳 None。"""
    (ia, fa), (ib, fb) = split(a), split(b)
    # 兒／耳／二：gn(i) 白、er 文
    if "er" in (a, b) and "gn" in (ia, ib):
        return ("C gn/er",) + ((b, a) if a == "er" else (a, b))
    # 只差入聲韻尾（易 i／yiq 等）多爲詞義分讀，不當文白
    if fa.rstrip("q") == fb.rstrip("q") and fa != fb:
        return None
    if ia in VELAR | PALATAL and ib in VELAR | PALATAL and (ia in VELAR) != (ib in VELAR):
        return ("A 舌根/舌面",) + ((a, b) if ia in VELAR else (b, a))
    if (ia in NASAL and ib in OBSTRUENT) or (ib in NASAL and ia in OBSTRUENT):
        return ("B 鼻音/濁阻塞",) + ((a, b) if ia in NASAL else (b, a))
    return None


STRATA = os.path.join(EXTRA, "strata.tsv")


def read_strata(path=STRATA):
    """人工確認的單字文白層：(字, 讀音) → 白／文。"""
    out = {}
    if not os.path.exists(path):
        return out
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
            row = dict(zip(header, cols))
            out[(row["text"], row["reading"])] = row["stratum"]
    return out


def read_review_state(path):
    """回傳 (keys_set, dropped_words_set)。"""
    keys = set()
    dropped_words = set()
    if not os.path.exists(path):
        return keys, dropped_words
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
            row = dict(zip(header, cols + [""] * (len(header) - len(cols))))
            text = row.get("text", "")
            reading = row.get("reading", "")
            action = row.get("action", "")
            if action == "drop_word" and text:
                dropped_words.add(text)
            keys.add((text, reading))
    return keys, dropped_words


def read_keys(path):
    keys, _ = read_review_state(path)
    return keys


def mine_candidates(db_path=DB, overrides_path=OVERRIDES, rejected_path=REJECTED, strata_path=STRATA, min_score=MIN_SCORE):
    db = sqlite3.connect(db_path)
    try:
        override_keys, dropped_words = read_review_state(overrides_path)
        rejected_keys, _ = read_review_state(rejected_path)
        reviewed = override_keys | rejected_keys
        strata = read_strata(strata_path)
        words = collections.defaultdict(list)
        for text, reading, score, source in db.execute(
                "SELECT text, reading, score, source FROM entry WHERE syllable_count >= 2"):
            words[text].append((reading, score, source))
    finally:
        db.close()

    out = []
    for text, readings in words.items():
        if text in dropped_words:
            continue
        if max(s for _, s, _ in readings) < min_score:
            continue
        for i in range(len(readings)):
            for j in range(i + 1, len(readings)):
                (ra, sa, srca), (rb, sb, srcb) = readings[i], readings[j]
                if (text, ra) in reviewed or (text, rb) in reviewed:
                    continue
                a, b = ra.split(), rb.split()
                if len(a) != len(b):
                    continue
                diff = [k for k in range(len(a)) if a[k] != b[k]]
                if len(diff) != 1:
                    continue
                k = diff[0]
                char = text[k] if len(text) == len(a) else None
                confirmed = {strata.get((char, a[k])), strata.get((char, b[k]))} if char else set()
                if confirmed == {"白", "文"}:
                    # 人工確認過的文白層優先於規則
                    white = a[k] if strata[(char, a[k])] == "白" else b[k]
                    literary = b[k] if white == a[k] else a[k]
                    rule = "已確認"
                else:
                    pair = stratum_pair(a[k], b[k])
                    if not pair:
                        continue
                    rule, white, literary = pair
                strength = lambda r, s, src: (SOURCE_RANK.get(src, 0), s)
                ka, kb = strength(ra, sa, srca), strength(rb, sb, srcb)
                if ka == kb:
                    # 同源同分文白對：預設把白讀排為 keep、文讀排為 drop，並標記「同源同分（需判斷）」交由人工審核
                    keep, drop = ((ra, sa, srca), (rb, sb, srcb)) if a[k] == white else ((rb, sb, srcb), (ra, sa, srca))
                    clear = False
                    note = f"{rule}：「{char or '?'}」{white} 白／{literary} 文；同源同分（需判斷）"
                else:
                    keep, drop = ((ra, sa, srca), (rb, sb, srcb)) if ka > kb else ((rb, sb, srcb), (ra, sa, srca))
                    clear = SOURCE_RANK.get(keep[2], 0) > SOURCE_RANK.get(drop[2], 0) or keep[1] - drop[1] > 1500
                    layer = lambda r: "白" if r.split()[k] == white else "文"
                    note = (f"{rule}：「{char or '?'}」{white} 白／{literary} 文；"
                            f"建議留{layer(keep[0])}讀" + ("" if clear else "（需判斷）"))
                evidence = f"留 {keep[0]}[{keep[2]} {keep[1]}]　刪 {drop[0]}[{drop[2]} {drop[1]}]"
                out.append((0 if clear else 1, -max(sa, sb), text,
                            [text, drop[0], "drop", "", note, keep[0], evidence]))

    out.sort()
    return out


def main():
    out = mine_candidates()
    with open(CANDIDATES, "w", encoding="utf-8") as f:
        f.write("# 讀音修正候選（mine_reading_strata.py 產生，勿手改）。用 review_suggestions.py --readings 審核。\n")
        f.write("\t".join(HEADER) + "\n")
        for *_, row in out:
            f.write("\t".join(row) + "\n")
    clear = sum(1 for c, *_ in out if c == 0)
    print(f"[strata] {len(out)} candidates ({clear} clear, {len(out) - clear} need judgement) -> "
          f"{os.path.relpath(CANDIDATES, ROOT)}", file=sys.stderr)


if __name__ == "__main__":
    main()
