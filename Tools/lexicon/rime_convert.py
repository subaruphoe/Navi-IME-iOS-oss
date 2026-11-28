"""
Rime 舊拼式（rime-wugniu_zaonhe / rime-yahwe_zaonhe）→ Wugniu。

兩份 Rime 詞庫的拼寫與 Wugniu 有系統性差異（以 500+ 個兩邊都只有單一讀音的字對齊驗證）：
  tz → ts、ts → tsh、入聲韻尾 h → q、ie → i、ae → e（aeh → aq）、ny → gn(i)、
  噝音後 yu → y、iui/yui → iu/yu、音節末數字 1 = 陰平、7 = 陰入。
轉換策略：
  1. 先查「對齊學得的音節表」（同一音節 ≥80% 對應同一 Wugniu 音節，且至少出現 2 次）；
  2. 表中沒有的音節用 `rules()` 規則轉換；
  3. 結果仍不合法的，回報給調用方（寫入 invalid_readings.tsv 待審）。
`rules()` 與學得表的一致率會在建庫時打印，作為規則正確性的檢查。
"""
import collections
import re

import wugniu_core as W


def split_tone(syl):
    """'tzy1' → ('tzy', '1')"""
    m = re.fullmatch(r"([a-z]+)([0-9]?)", syl)
    if not m:
        return None, ""
    return m.group(1), m.group(2)


def rules(s):
    """Rime 舊拼式／吳語協會式單音節（無調號）→ Wugniu（IME 形式，濁音保持 zi-、清洗 -ae→-e／-aeq→-aq／噝音 -yu→-y，保留 -ie）。"""
    # 聲母：舊式 tz/ts → ts/tsh；協會式次濁轉清 nhg- → nk-、細音 nhi- → kni-（唯單音節 nhi「你」保持 nhi）；ny → gni、r → er
    if s.startswith("tz"):
        s = "ts" + s[2:]
    elif s.startswith("ts") and not s.startswith("tsh"):
        s = "tsh" + s[2:]
    if s.startswith("zhi"):
        s = "zi" + s[3:]
    if s == "nhg" or s.startswith("nhg"):
        s = "nk" + s[3:]
    elif s == "nhii":
        s = "kni"
    elif s == "nhiie":
        s = "knie"
    elif s.startswith("nhi") and len(s) > 3:
        s = "kni" + s[3:]
    elif s.startswith("ny"):
        rest = s[2:]
        s = "gn" + (rest if rest.startswith("i") else "i" + rest)
    if s == "r":
        s = "er"
    # 韻母：協會式 ui(n/h) → u(n/q)、入聲韻尾 -h → -q、清洗 -aeq → -aq、-ae → -e 與噝音 -yu → -y（統一交由 laupha 還原）
    s = re.sub(r"(?<=[iy])ui", "u", s)
    s = re.sub(r"([aeiouy])h$", r"\1q", s)
    s = re.sub(r"aeq$", "aq", s)
    s = re.sub(r"ae$", "e", s)
    s = re.sub(r"^(tsh|ts|s|z)yu$", r"\1y", s)
    s = s.replace("ii", "i")
    if s.startswith("kni") and s.endswith("q"):
        s = "gni" + s[3:]
    s = W.normalize_final_ime(s)
    return s


class RimeConverter:
    def __init__(self, wugniu_char_readings, rime_char_readings):
        """兩個參數都是 {字: set(音節)}，前者為 Wugniu IME 形式，後者為去調號的 Rime 拼式。"""
        votes = collections.defaultdict(collections.Counter)
        for ch in rime_char_readings.keys() & wugniu_char_readings.keys():
            a, b = rime_char_readings[ch], wugniu_char_readings[ch]
            if len(a) == 1 and len(b) == 1:
                votes[next(iter(a))][next(iter(b))] += 1
        self.table = {}
        for syl, c in votes.items():
            best, n = c.most_common(1)[0]
            if n >= 2 and n / sum(c.values()) >= 0.8:
                self.table[syl] = best
        agree = sum(1 for k, v in self.table.items() if W.index_syllable(rules(k)) == v)
        self.rule_agreement = (agree, len(self.table))
        self.disagreements = sorted((k, v, rules(k)) for k, v in self.table.items() if W.index_syllable(rules(k)) != v)

    def syllable(self, syl):
        """→ (wugniu_ime_syllable, is_yinping)。不合法時 wugniu 為 None。"""
        base, tone = split_tone(syl.strip())
        if base is None:
            return None, False
        ruled = rules(base)
        learned = self.table.get(base)
        # 規則結果與學得表在去調後等價時用規則結果（保留 nh/mh/lh/kn/nk 的陰平信息）
        out = ruled if learned is None or W.index_syllable(ruled) == W.index_syllable(learned) else learned
        yinping = (tone == "1" and not out.endswith("q")) or W.is_tone1_spelling(out)
        norm = W.normalize_sonorant_yinping(out)
        return (norm if W.is_valid_syllable(norm) else None), yinping

    def reading(self, reading):
        """→ (wugniu 讀音（陰平以元音重音標記，自成音節 mh/nh/nk 保持原樣）, 不合法音節列表)"""
        out, bad = [], []
        for syl in reading.split():
            w, yin = self.syllable(syl)
            if w is None:
                bad.append(syl)
                continue
            out.append(W.apply_tone1_accent(w) if yin else w)
        return " ".join(out), bad
