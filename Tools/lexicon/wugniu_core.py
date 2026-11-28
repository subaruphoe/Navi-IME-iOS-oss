"""
Wugniu（吳語學堂拼音）正規化核心。

移植自 zaonheghaegho-siaukasan/build_dict.py（見 Data/sources/siaukasan/），保持行為一致：
- 陰平以元音重音（tsý）或陰化聲母 nh/mh/lh/nk 標記；
- 零聲母簡寫 yi/y/w ⇄ ghi/ghu；
- 弗分尖團 si/shi、zi/zhi、tsi/ci、tshi/chi（詞庫一律存尖音寫法 zi-，不分尖團時由執行期轉成 zhi-）。

IME 不考慮聲調，因此索引鍵用 `index_syllable()`：去重音 + 陰化聲母還原為普通聲母。
Swift 端（Sources/NaviCore/Wugniu.swift）有等價實作，兩邊用 Tests/NaviCoreTests/Resources/wugniu_vectors.json 交叉驗證。
"""
import re

INITIALS = ["ph", "p", "b", "m", "f", "v", "mh", "th", "t", "d", "n", "l",
            "nh", "nk", "kn", "lh", "tsh", "ts", "s", "z", "ch", "c", "j", "gn", "sh",
            "kh", "k", "g", "gh", "ng", "h"]
INITIALS_LONGEST_FIRST = sorted(INITIALS, key=len, reverse=True)

FINALS = {"a", "o", "au", "eu", "e", "oe", "i", "ia", "io", "iau", "ieu",
          "ie", "u", "ua", "ue", "uoe", "iu", "ioe", "an", "aon", "en", "on", "aq", "aeq", "oq", "eq",
          "ian", "iaon", "in", "ion", "iaq", "iaeq", "ioq", "iq", "uan", "uaon", "uen", "uaq", "uaeq", "ueq",
          "iun", "iuq", "er", "y",
          # 老派 -ae（來蘭有別）、噝音 -yu（司書有別），由 wugniu_zaonhe_laupha 還原；索引保留，輸入是否合併由「來蘭弗分」「司書弗分」控制
          "ae", "iae", "uae", "yu"}

YANG_INITIALS = {"b", "d", "v", "z", "j", "g", "gh", "gn", "m", "n", "l", "ng"}
YIN_FORCE_MAP = {"m": "mh", "n": "nh", "l": "lh", "gn": "kn", "ng": "nk"}
FORCE_TO_PLAIN = {v: k for k, v in YIN_FORCE_MAP.items()}
ACCENT_MAP = {"a": "á", "e": "é", "i": "í", "o": "ó", "u": "ú", "y": "ý"}
SONORANT_ACCENT_MAP = {"m": "ḿ", "n": "ń", "r": "ŕ"}
DEACCENT_MAP = {
    **{v: k for k, v in ACCENT_MAP.items()},
    **{v: k for k, v in SONORANT_ACCENT_MAP.items()},
}

# 成音節鼻音：m / ng 及其陰化寫法單獨成音節（嘸 m、五 ng）
SYLLABIC = {"m", "ng", "mh", "nk", "n"}


def unsimplify_glides(rom):
    if rom == "yie":
        return "ghie"
    if rom.startswith("yi"):
        suf = rom[2:]
        if suf == "" or suf.startswith("n") or suf.startswith("q"):
            return "ghi" + suf
        return rom
    if rom.startswith("y"):
        return "ghi" + rom[1:]
    if rom == "wu":
        return "ghu"
    if rom.startswith("wue"):
        return "gh" + rom[1:]
    if rom.startswith("w"):
        return "ghu" + rom[1:]
    return rom


def split_init_final(rom):
    for init in INITIALS_LONGEST_FIRST:
        if rom.startswith(init):
            return init, rom[len(init):]
    return "", rom


def normalize_final(rest):
    rest = re.sub(r'iaen$', 'ian', rest)
    return rest


def strip_tone1_digit(pron):
    return pron[:-1] if len(pron) >= 2 and pron.endswith("1") else pron


def deaccent(pron):
    s = strip_tone1_digit(pron)
    return "".join(DEACCENT_MAP.get(ch, ch) for ch in s)


def is_tone1_spelling(pron):
    p = pron.strip().lower()
    if not p:
        return False
    base = strip_tone1_digit(p)
    # 入聲（-q）音節屬陰入／陽入（7/8 調），如 mhoq/nheq/lheq 為陰入，絕非陰平 1 調
    plain_check = "".join(DEACCENT_MAP.get(ch, ch) for ch in base)
    if len(plain_check) >= 2 and plain_check.endswith("q"):
        return False
    if p.endswith("1") and len(p) >= 2:
        return True
    if deaccent(p) != base:
        return True
    if p.startswith("kn"):
        return True
    init, _ = split_init_final(base)
    return init in FORCE_TO_PLAIN


def canonical_base(pron):
    """單音節：去重音／尾標 1 並把陰化聲母還原（ní / ni / nhi / ni1 → ni）。"""
    plain = deaccent(pron)
    init, rest = split_init_final(plain)
    if init in FORCE_TO_PLAIN:
        return FORCE_TO_PLAIN[init] + rest
    return plain


def apply_tone1_accent(plain_syl):
    plain_syl = strip_tone1_digit(plain_syl)
    if deaccent(plain_syl) != plain_syl:
        return plain_syl
    init, rest = split_init_final(plain_syl)
    if init in FORCE_TO_PLAIN:
        return plain_syl
    start = 1 if len(rest) >= 2 and rest[0] in ("i", "u") and rest[1] in ACCENT_MAP else 0
    for i in range(start, len(rest)):
        if rest[i] in ACCENT_MAP:
            return init + rest[:i] + ACCENT_MAP[rest[i]] + rest[i + 1:]
    for i, ch in enumerate(rest):
        if ch in ACCENT_MAP:
            return init + rest[:i] + ACCENT_MAP[ch] + rest[i + 1:]
    for i, ch in enumerate(plain_syl):
        if ch in SONORANT_ACCENT_MAP:
            return plain_syl[:i] + SONORANT_ACCENT_MAP[ch] + plain_syl[i + 1:]
    return plain_syl


def normalize_sonorant_yinping(syl):
    """將帶韻母的次濁轉清拼寫正規化為詞庫 Wugniu 形式：
    - 自成音節鼻音 mh / nh / nk 保持原樣（保留各自聲調狀態）；
    - 入聲音節（-q，如 lheq / nheq / mhaq）屬陰入 7 調而非陰平 1 調，還原為普通濁聲母（leq / neq / maq）；
    - 其餘 mh- / nh- / lh- / kn- / nk- 轉為對應 m- / n- / l- / gn- / ng- 並標上陰平重音（如 mhiau → miáu、knie → gnié、nku → ngú）。
    """
    p = syl.strip()
    if not p:
        return p
    low = p.lower()
    if low in ("mh", "nh", "nk", "m", "n", "ng"):
        return low
    has_digit1 = len(low) >= 2 and low.endswith("1")
    base = strip_tone1_digit(low)
    plain_no_acc = deaccent(base)
    init, rest = split_init_final(plain_no_acc)
    if init in FORCE_TO_PLAIN and rest:
        rebuilt = FORCE_TO_PLAIN[init] + rest
        if len(rebuilt) >= 2 and rebuilt.endswith("q"):
            return rebuilt
        return apply_tone1_accent(rebuilt)
    if has_digit1 and init in ("m", "n", "l", "gn", "ng") and rest and not plain_no_acc.endswith("q"):
        return apply_tone1_accent(plain_no_acc)
    return p


# ---------- IME 專用 ----------

IME_EXTRA_FORCE_TO_PLAIN = {"gnh": "gn", "ngh": "ng"}


def simplify_glides(rom):
    """unsimplify_glides 的逆運算：ghi… → yi…/y…、ghu… → wu/w…（用戶實際打的寫法）。"""
    if rom == "ghie":
        return "yie"
    if rom.startswith("ghi"):
        suf = rom[3:]
        return ("yi" + suf) if (suf == "" or suf.startswith("n") or suf.startswith("q")) else ("y" + suf)
    if rom.startswith("ghu"):
        suf = rom[3:]
        return "wu" if suf == "" else "w" + suf
    return rom


def index_syllable(syl):
    """IME 索引用的單音節形式：小寫、去聲調標記（含 kn→gn）、舊寫法 zhi-→zi-、零聲母用簡寫（ghi→yi）、韻母正規化（iaen→ian）。-ae 與噝音 -yu 保留。"""
    s = canonical_base(syl.lower())
    for forced, plain in IME_EXTRA_FORCE_TO_PLAIN.items():
        if s.startswith(forced):
            s = plain + s[len(forced):]
            break
    if s.startswith("zhi"):
        s = "zi" + s[3:]
    s = simplify_glides(s)
    return normalize_final_ime(s)


def index_reading(reading):
    return [index_syllable(s) for s in reading.split() if s]


TSIEDOE_RULES = [("tshi", "chi"), ("tsi", "ci"), ("si", "shi"), ("zi", "zhi")]  # 詞庫存 zi-，不分尖團時寫 zhi-


def from_yahwe(syl):
    """吳語協會式音節 → 吳語學堂式音節（r→er、nyi/ny→gni、ui(n/h)→u(n/q)、-h→-q、-ae→-e）。"""
    if syl == "r":
        return "er"
    if syl.startswith("nyi"):
        syl = "gni" + syl[3:]
    elif syl.startswith("ny") and len(syl) > 2 and syl[2] in "aeou":
        syl = "gni" + syl[2:]
    syl = re.sub(r"(?<=[iy])ui(?=[nhq]$)", "u", syl)
    syl = re.sub(r"(?<=[aeiouy])h$", "q", syl)
    return normalize_final_ime(syl)


def fuzzy_syllable(syl):
    """粗粒度口音折疊鍵（用於 SQLite fuzzy_key 索引）：合併尖團、zi/ji、ie/i、aeq/aq/eq、ioq/iuq、aon/an、蘇州 ieu/eu。"""
    s = from_yahwe(index_syllable(syl))
    for a, b in [("tshi", "chi"), ("tsi", "ci"), ("si", "shi"), ("zi", "ji")]:
        if s.startswith(a):
            s = b + s[len(a):]
            break
    s = re.sub(r"ae$", "e", s)
    s = re.sub(r"^(tsh|ts|s|z)yu$", r"\1y", s)
    s = re.sub(r"^(ts|tsh|c|ch|sh|j|s|z|l)ieu$", r"\1eu", s)
    if s in ("yie", "ye", "yi"):
        return "yi"
    if s in ("ie", "i"):
        return "i"
    s = re.sub(r"ie$", "i", s)
    s = re.sub(r"aeq$", "aq", s)
    s = re.sub(r"eq$", "aq", s)
    s = re.sub(r"ioq$", "iuq", s)
    if s == "yoq":
        s = "yuq"
    s = re.sub(r"aon$", "an", s)
    return s


def is_valid_syllable(syl):
    """以 IME 索引形式判斷音節是否合法。"""
    s = index_syllable(syl)
    if s in SYLLABIC:
        return True
    rom = unsimplify_glides(s)
    init, rest = split_init_final(rom)
    rest = normalize_final(rest)
    if rest == "" and init in ("m", "ng", "n"):
        return True
    return rest in FINALS


def normalize_final_ime(syl):
    """IME 形式的韻母正規化：有聲母時 iaen → ian（零聲母 yu、老派 -ae 及噝音 -yu 保持不變）。"""
    init, rest = split_init_final(syl)
    if not init:
        return syl
    return init + normalize_final(rest)


def display_reading(reading):
    """顯示用讀音：去掉陰平標記（重音、nh/mh/lh/nk、kn），與 IME 索引形式一致。"""
    return " ".join(index_syllable(s) for s in reading.split())


def yinping_mask(reading):
    """各音節是否陰平（bit i = 第 i 個音節）。"""
    mask = 0
    for i, s in enumerate(reading.split()):
        if is_tone1_spelling(s.lower()):
            mask |= 1 << i
    return mask
