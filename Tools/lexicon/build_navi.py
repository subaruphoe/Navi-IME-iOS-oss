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
  9. 普通話：luna_pinyin + essay → 混打/反查表
  10. translate.js 的 WU_LEX → 普→滬對照與「地道推薦」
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
import mandarin_haipai as MH  # noqa: E402
import collections  # noqa: E402

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
SRC = os.path.join(ROOT, "Data", "sources")
EXTRA = os.path.join(ROOT, "Data", "extra")
DOMAINS_DIR = os.path.join(ROOT, "Data", "domains")
OUT_DIR = os.path.join(ROOT, "Data", "build")
SQLITE_OUT = os.path.join(ROOT, "Sources", "NaviLexiconData", "Resources", "navi.sqlite")

DOMAIN_PACKS = ("religion", "names", "computing", "science_tech", "business", "law", "medicine", "linguistics", "slang")

ZAONHE_SRC = os.path.join(SRC, "wugniu", "wugniu_zaonhe_dic.yaml")
SUWU_SRC = os.path.join(SRC, "wugniu", "wugniu_suwu.dict.yaml")
# 上海老派單字表（吳飛得，2019）：取 -ae 韻與噝音 -yu 韻，用來還原來蘭、司書之別
LAUPHA_SRC = os.path.join(SRC, "wugniu", "wugniu_zaonhe_laupha.dict.yaml")
# 先讀取熟語（phrases）與地名（map），再讀取一般詞表（word），確保熟語與地名不被一般詞表吃掉來源標記與文讀優先規則
WORD_SRCS = [os.path.join(SRC, "wugniu", n) for n in
             ("wuphin.phrases.dict.yaml", "wuphin.map.dict.yaml", "wuphin.word.dict.yaml")]
RIME_SRCS = [os.path.join(SRC, "rime", n) for n in ("wugniu_zaonhe.dict.yaml", "yahwe_zaonhe.dict.yaml")]
LUNA_SRC = os.path.join(SRC, "rime", "luna_pinyin.dict.yaml")
ESSAY_SRC = os.path.join(SRC, "rime", "essay.txt")
TRANSLATE_JS = os.path.join(SRC, "siaukasan", "translate.js")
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


# 詞表用字標準：傳承字「爲」「裏」與統一異體字「麵」（2026-11-08/29 用戶定）。上游源檔保持原樣，建庫時統一。
VARIANT_NORMALIZE = str.maketrans({"為": "爲", "裡": "裏", "麪": "麵"})

# 上游語料常見簡轉繁誤轉修正（恢復正確繁體正字；保留「纔行」作吳語區分）
OVERCONVERTED_WORD_FIXES = {
    "鹹卦": "咸卦",
    "郎鹹平": "郎咸平",
    "餘秋雨": "余秋雨",
    "天後": "天后",
    "後羿": "后羿",
    "后妃": "后妃",
    "後妃": "后妃",
    "歌後": "歌后",
    "武後": "武后",
    "影後": "影后",
    "王後": "王后",
    "皇後": "皇后",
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
    "昇旗": "升旗",
    "昇空": "升空",
    "直昇": "直升",
    "昇官": "升官",
    "昇任": "升任",
    "昇格": "升格",
    "高昇": "高升",
    "爬昇": "爬升",
    "擢昇": "擢升",
    "昇幅": "升幅",
    "昇力": "升力",
    "纔能": "才能",
    "纔子": "才子",
    "纔幹": "才幹",
    "纔華": "才華",
    "纔智": "才智",
    "矇牛": "蒙牛",
    "矇特卡洛法": "蒙特卡洛法",
    "穀底": "谷底",
    "山穀": "山谷",
    "矽穀": "矽谷",
    "天乾": "天干",
    "以勿所": "以弗所",
}

# 簡繁字形雖滿足 t2s(trad) == simp 但實際為不同詞義或標準詞形的獨立詞條，不可合併
KEEP_DISTINCT_SIMP_WORDS = {
    "下面", "光面", "水面", "生面", "面子", "面板", "面盆",
    "不出", "一出", "不干", "相干", "四周", "回合", "制服", "自制",
    "不准", "准尉", "卷子", "才行",
    "才能", "才子", "才幹", "才華", "才智",
    "天后", "后羿", "后妃", "歌后", "武后", "影后", "王后", "皇后",
    "老舍", "丁丑", "周杰", "有云",
    "居里", "克里", "八里", "巴厘", "海里", "里根", "里氏", "里加",
    "余秋雨", "郎咸平", "咸卦",
    "蒙牛", "蒙特卡洛法", "谷底", "山谷", "矽谷", "天干",
    "念佛", "念珠",
    "上升", "提升", "回升", "攀升", "急升", "升值", "升降", "升序", "升高",
    "升旗", "升空", "直升", "升官", "升任", "升格", "高升", "爬升", "擢升", "升幅", "升力",
    "彩排", "搜集", "家私", "粽子", "席子", "厚朴", "抱朴",
    "台山", "跟斗", "阿呆", "心酸", "注音",
}

NOISY_PREDICTED_SUBSTRS = ("也作", "又作", "亦作", "俗作", "回覆日期", "發表時間", "最後發表", "查看詳細")

DECOMPOSABLE_COMPOUND_DROP = {
    "香港支畜", "港支畜", "臺灣支畜", "台灣支畜", "台支畜",
    "香港支那人", "香港支那豚", "香港支那族",
    "臺灣支那人", "臺灣支那豚", "臺灣支那族",
    "台灣支那人", "台灣支那豚", "台灣支那族",
    "港支那", "台支那",
}

# essay 保留整條四字詞的成語／專名／固定制度詞白名單（即使兩半雙字詞存在亦不拆解）
FIXED_4_ESSAY_KEEP = {
    "有限公司", "中華民族", "中華人民", "人民銀行", "人民政府", "人民法院",
    "改革開放", "社會主義", "資本主義", "共產主義", "中國特色", "一國兩制",
    "高速公路", "知識產權", "人工智能", "虛擬現實", "電子商務", "搜索引擎",
    "奧林匹克", "諾貝爾獎", "師範大學", "自由女神", "不好意思", "好不容易",
    "無論如何", "與此同時", "總而言之", "換句話說", "不可思議", "莫名其妙",
    "理所當然", "前所未有", "越來越多", "怎麼回事", "版權所有", "變形金剛",
    "澳大利亞", "巴基斯坦", "摩托羅拉", "卡巴斯基",
}

ALLOWED_ESSAY_PARTICLE_WORDS = {
    "目的", "標的", "有的", "是的", "真的", "好的", "對的", "別的",
    "除了", "爲了", "為了", "算了", "好了", "對了", "來了", "有了", "出了", "看了", "完了", "罷了", "夠了", "錯了", "懂了", "醉了", "累了", "餓了",
}

BROKEN_ESSAY_EXACT = {
    "但在", "但他", "但我", "但這", "但卻", "但由於", "而在", "並在", "並不是", "而不是", "不是很",
    "這是一個", "不是一個", "又是一個", "這是一種", "每一個人", "有一個人", "愛一個人", "另一個人", "創建一個",
    "這個人", "那個人", "幾個人", "兩個人", "每個人都", "很多人都", "世界上最",
    "的基礎上", "的幫助下", "並不知道", "並不代表", "並不一定", "或者其他", "兩個方面", "三個方面", "三個代表",
    "不會吧", "是呀", "時間到了", "是怎麼了", "找不到了", "又回來了", "想你了", "我哭了", "我走了", "我錯了",
    "錢飛走了", "敗給你了", "死我了", "不用了謝謝", "侵犯了您", "打了個",
}


def is_broken_essay_phrase(word):
    w = word.replace("為", "爲").replace("裡", "裏")
    if len(w) >= 3 and len(set(w)) == 1:
        return True
    if w in BROKEN_ESSAY_EXACT:
        return True
    if w[0] in "的了着嗎呢吧呀哦喔嘞":
        return True
    if w[-1] in "的嗎呢吧呀哦喔嘞" and w not in ALLOWED_ESSAY_PARTICLE_WORDS:
        return True
    if len(w) == 4 and any(sub in w for sub in ("的是", "上的", "中的", "下的", "裏的", "到的", "出的", "來的", "去的")):
        return True
    return False


def is_verbose_emoji_description(kw, essay):
    """過濾 UnicodeEmojiCatalog 中純 CLDR 描述性短語（如『運球的男性』『氣餒的表情』『中白正方形』），保留真實詞彙。"""
    norm = kw.replace("為", "爲").replace("裡", "裏")
    if essay.get(kw, 0) > 0 or essay.get(norm, 0) > 0:
        return False
    if "的" in norm:
        return True
    if len(norm) >= 4 and norm.endswith(("標誌", "符號", "手勢", "表情", "箭嘴", "箭頭", "正方形", "三角形", "圓形", "音符", "胸像", "男性", "女性", "成人", "小孩")):
        return True
    if len(norm) >= 4 and norm.startswith(("向上", "向下", "向左", "向右", "中白", "中黑", "兩個", "三個", "白色", "紅色", "黑色", "藍色", "黃色", "綠色", "紫色", "橙色", "棕色")):
        return True
    return False


def is_noisy_predicted_word(word):
    if word in (
        "回覆日期", "發表時間", "最後發表", "查看詳細", "樓主",
        "小小輸入法", "行列輸入法", "測試和材料協會", "照相打字", "照相打字機",
        "下載地址", "百度貼吧", "請點擊", "發帖子", "發帖量",
        "轉載自", "轉載稿", "點擊數", "點擊率",
    ):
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
                e["weight"] = max(2.0, float(round(e["weight"] / max_num * 100))) if max_num > 0 else 100.0
                e["pct"] = True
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
            if any(e.get("explicit") for e in group):
                winner["explicit"] = True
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

        # 4. 復權上游單字低權重（0/1%）、但在人工校對多字詞中實證出現的構詞讀音：
        #    - 高頻構詞音（>= 10 次，如 染 gnie/nyie、問 men、言 yie、壯 tsaon）：復權至 35–75（低於自由構詞閾值 80）；
        #    - 中低頻構詞音（1–9 次，如 會 kue、單 zoe、若 gnia、假 cia、母 m）：至少給 5（5–28），確保候選可見。
        max_word_cnt = max((char_word_counts[ch].get(_cal_key(e["pron"]), 0) for e in entries), default=0)
        positive_idx = {W.index_syllable(e["pron"]) for e in entries if e["weight"] > 1}
        for e in entries:
            if e["weight"] < 5:
                if e["weight"] == 0 and W.index_syllable(e["pron"]) in positive_idx:
                    continue
                cnt = char_word_counts[ch].get(_cal_key(e["pron"]), 0)
                if cnt >= 10:
                    denom = max(max_word_cnt, cnt)
                    e["weight"] = max(e["weight"], float(min(75, max(35, round(75 * cnt / denom)))))
                elif cnt >= 5:
                    e["weight"] = max(e["weight"], float(min(30, 10 + 2 * cnt)))
                elif cnt >= 1:
                    e["weight"] = max(e["weight"], float(min(12, 3 + 2 * cnt)))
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
                    elif cnt >= 1:
                        e["weight"] = float(max(5, 3 + 2 * cnt))
                entries.sort(key=lambda e: -e["weight"])
            elif max_word_cnt >= 1:
                for e in entries:
                    cnt = char_word_counts[ch].get(_cal_key(e["pron"]), 0)
                    if cnt >= 1:
                        e["weight"] = 100.0 if cnt == max_word_cnt else 5.0
                entries.sort(key=lambda e: -e["weight"])
    log(f"[calibrate] restored {restored_zero} stripped t1/t7 readings, demoted {demoted_yahwe} yahwe-0% readings, calibrated {calibrated} multi-reading chars")


def enforce_minimum_reading_weights(data):
    """避免詞庫出現 0/1 權重：
    1. 只要某單字讀音在全庫任一多字詞（含 zaonhe/rime/wuphin/extra）中出現過，權重至少為 5；
    2. 其餘獨立保留的罕用／古音異讀權重保底為 2（同音異調的 0% 影子行不抬升，以免干擾陰平純度判定）。"""
    word_char_counts = collections.Counter()
    for word, entries in data.items():
        if len(word) >= 2:
            for e in entries:
                if e["weight"] <= 0:
                    continue
                syls = e["pron"].split(" ")
                if len(syls) == len(word):
                    for ch, s in zip(word, syls):
                        word_char_counts[(ch, _cal_key(s))] += 1

    boosted_word_attested = 0
    floored_rare = 0
    for word, entries in data.items():
        if len(word) == 1:
            pos_idx = {W.index_syllable(e["pron"]) for e in entries if e["weight"] >= 2}
            for e in entries:
                idx = W.index_syllable(e["pron"])
                if e["weight"] == 0 and idx in pos_idx:
                    continue
                cnt = word_char_counts[(word, _cal_key(e["pron"]))]
                if cnt >= 1 and e["weight"] < 5:
                    e["weight"] = 5.0
                    pos_idx.add(idx)
                    boosted_word_attested += 1
                elif e["weight"] < 2:
                    e["weight"] = 2.0
                    pos_idx.add(idx)
                    floored_rare += 1
        else:
            for e in entries:
                if 0 < e["weight"] < 2:
                    e["weight"] = 2.0
                    floored_rare += 1
    log(f"[weight-floor] word-attested >=5: {boosted_word_attested}, rare >=2: {floored_rare}")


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
        # 句末疑問助詞「否 = va」僅見於 {va} 語法助詞，不參與多字實詞與成語拼合
        if char == "否" and idx == "va":
            continue
        if idx not in seen_keys:
            seen_keys.add(idx)
            seen.append(p)
    # 「系」在組詞時（如音系、語系、音系學、魂系）兼收 yi 與 shi 雙音
    if char == "系" and "shi" not in seen_keys:
        seen_keys.add("shi")
        seen.append("shi")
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

# 簡體獨立單字對應到繁體字以同步套用 -aeq 規則（如「呐／哒／刹／跶」）
AEQ_SIMP_ALIAS = {"刹": "剎", "呐": "吶", "哒": "噠", "跶": "躂"}

# 經人工審核確認一律保持 -aq（不轉 -aeq）的字：
# - 「拉」非入聲字（laq 僅見於「阿拉」）
# - 「劃、柵、劇、虢、溼、叉、㿭、拺、𤖼」依 laupha／中古音韻維持 -aq
AEQ_KEEP_AQ_CHARS = {"拉", "劃", "柵", "劇", "虢", "溼", "叉", "㿭", "拺", "𤖼"}

# 規則 1（單字雙留 -aq 與 -aeq，不盲擴至多字詞）：「煞」(saq/saeq)、「阿」(aq/aeq)、「甲」(ciaq/ciaeq)
AEQ_DUAL_SINGLE_CHARS = {
    "煞": {"saq"},
    "阿": {"aq"},
    "甲": {"ciaq"},
}

# 老派聲母錯位／多音同字異讀覆蓋（經審核定案，僅針對既有 -aq/-iaq/-uaq 讀音改韻尾，不憑空添音）：
# - v/w、f/hu 由 unmerge_ae 自動以老派字池對齊（「滑／猾」waeq、「豁／奯／轄」huaeq）
# - 以下為同字多音／送氣異讀連帶轉入 -aeq 者（「甲」只另轉 kaeq/khaeq，ciaq 由上表在單字雙留）
AEQ_MULTI_READING_TARGETS = {
    "溻": {"thaq"},
    "夾": {"ciaq", "ghaq"},
    "峽": {"yaq", "kaq", "ghaq"},
    "轄": {"ghaq", "yaq", "haq", "shiaq"},
    "洽": {"chiaq"},
    "剎": {"tshaq"},
    "沓": {"taq", "thaq"},
    "嗒": {"taq", "thaq"},
    "溚": {"taq", "thaq"},
    "甲": {"kaq", "khaq"},
}

# 規則 3＋4：laupha 漏收或記為別音，經 yahwe ∩ soutseu 驗證（外加「砸」）確定為山／咸攝 -aeq/-iaeq/-uaeq 之字表
# 對部分多音字僅轉指定 -aq 音（例如「拓」只轉 thaq→thaeq，thoq/tsaq 不動；「㿯」只轉 taq→taeq）
YAHWE_SOUTSEU_AEQ_SPECS = {
    "拓": {"thaq"},
    "㿯": {"taq"},
    **{
        ch: None
        for ch in (
            "㖏", "㿴", "匝", "卅", "吶", "咂", "唊", "喢", "嘎", "噠", "嚓", "妲",
            "岬", "戛", "掝", "搳", "撻", "攔", "歃", "澾", "琺", "甩", "眓", "眨",
            "砝", "硤", "箑", "耷", "茷", "跋", "蹋", "郟", "鈉", "鉀", "鎝", "鑔",
            "閥", "雜", "霎", "韃", "魃", "鴰", "黠", "𠞈", "𧼰", "𨅞", "𨐶", "砸",
        )
    },
}


def _rewrite_aq_to_aeq(syl, target):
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


def _should_unmerge_aeq(ch, plain, pool):
    ch_norm = AEQ_SIMP_ALIAS.get(ch, ch)
    if ch_norm in AEQ_KEEP_AQ_CHARS:
        return False
    # 規則 1 雙留字在單字由 expand_dual_aeq_single_chars 處理；此處僅處理明確轉 -aeq 的其他音（如「甲」kaq/khaq）
    if ch_norm in AEQ_DUAL_SINGLE_CHARS and plain in AEQ_DUAL_SINGLE_CHARS[ch_norm]:
        return False
    target = plain[:-2] + "aeq"
    if pool:
        if target in pool and plain not in pool:
            return True
        # 大前提：老派 v- 對應現代 w-（滑／猾 vaeq→waeq），老派 f- 對應現代 hu-（豁／奯／轄 faeq→huaeq）
        if plain.startswith("w") and ("v" + target[1:]) in pool:
            return True
        if plain.startswith("hu") and ("f" + target[2:]) in pool:
            return True
    if ch_norm in AEQ_MULTI_READING_TARGETS and plain in AEQ_MULTI_READING_TARGETS[ch_norm]:
        return True
    if ch_norm in YAHWE_SOUTSEU_AEQ_SPECS:
        allowed = YAHWE_SOUTSEU_AEQ_SPECS[ch_norm]
        return allowed is None or plain in allowed
    return False


def collapse_aeq_to_aq(syl):
    """將 yahwe 等外部來源可能誤標的 -aeq 先壓回 -aq，以便統一交由審定規則還原。"""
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
    """依老派表（含 v/w、f/hu 聲母對齊與多音聯動）及 yahwe∩soutseu 驗證表，將 -e／-aq／-y 還原為 -ae／-aeq／-yu；其餘照舊。"""
    global LAUPHA_SYLS
    if LAUPHA_SYLS is None:
        LAUPHA_SYLS = load_laupha_syls()
    pool = LAUPHA_SYLS.get(AEQ_SIMP_ALIAS.get(ch, ch))
    plain = W.index_syllable(syl)
    if pool and plain.endswith("e") and not plain.endswith("ae"):
        target = plain[:-1] + "ae"
        if target in pool and plain not in pool:
            for forced in ("nh", "mh", "lh", "nk"):
                if syl.startswith(forced):
                    return syl[:-1] + "ae"
            if W.is_tone1_spelling(syl):
                return W.apply_tone1_accent(target)
            return target
    if plain.endswith("aq") and not plain.endswith("aeq"):
        if _should_unmerge_aeq(ch, plain, pool):
            return _rewrite_aq_to_aeq(syl, plain[:-2] + "aeq")
    if pool and plain in ("tsy", "tshy", "sy", "zy"):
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


def expand_dual_aeq_single_chars(data):
    """對老派兼記 -aq 與 -aeq 且屬真入聲之單字（「煞」「阿」「甲」ciaq/ciaeq），於單字條目保留雙讀，避免多字詞笛卡兒積膨脹。"""
    added = 0
    for ch, plains in AEQ_DUAL_SINGLE_CHARS.items():
        entries = data.get(ch)
        if not entries:
            continue
        existing = {reading_tone_key(e["pron"]) for e in entries}
        new_entries = []
        for e in entries:
            plain = W.index_syllable(e["pron"])
            if plain in plains:
                aeq_pron = _rewrite_aq_to_aeq(e["pron"], plain[:-2] + "aeq")
                tk = reading_tone_key(aeq_pron)
                if tk not in existing:
                    existing.add(tk)
                    clone = dict(e)
                    clone["pron"] = aeq_pron
                    new_entries.append(clone)
                    added += 1
        if new_entries:
            entries.extend(new_entries)
    return added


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
                    if e.get("explicit"):
                        seen[k]["explicit"] = True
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


MANDARIN_TO_WU_DISAMBIG: dict[tuple[str, str], set[str]] = collections.defaultdict(set)
for (_wch, _wsyl), _mpy in MH.WU_TO_MANDARIN_DISAMBIG.items():
    MANDARIN_TO_WU_DISAMBIG[(_wch, _mpy)].add(_wsyl)
MANDARIN_TO_WU_DISAMBIG[("數", "shu")].add("syu")
MANDARIN_TO_WU_DISAMBIG[("重", "zhong")].add("dzon")
MANDARIN_TO_WU_DISAMBIG[("重", "chong")].add("zon")


def predict_readings(data, word, prefer_literary=False, max_combos=6, mandarin_py=None):
    """用各字所有 100 權重（或最高權重）讀音拼合多字詞；若有普通話拼音提示則自動消歧多義異音字（長/行/重/覺/樂/校/傳/數/降/參/彈/差），同時保留真文白雙讀。"""
    char_lists = [char_primary_readings(data, c, prefer_literary=prefer_literary) for c in word]
    if not all(char_lists):
        return []
    if mandarin_py:
        m_syls = mandarin_py.split()
        if len(m_syls) == len(word):
            filtered_lists = []
            for ch, m_syl, opts in zip(word, m_syls, char_lists):
                allowed = MANDARIN_TO_WU_DISAMBIG.get((ch, m_syl))
                if allowed:
                    narrowed = [r for r in opts if W.index_syllable(r) in allowed]
                    filtered_lists.append(narrowed if narrowed else opts)
                else:
                    filtered_lists.append(opts)
            char_lists = filtered_lists
    out = []
    for i, combo in enumerate(itertools.islice(itertools.product(*char_lists), max_combos)):
        w = 1.0 if (i == 0 or not prefer_literary) else 0.9
        out.append((" ".join(combo), w))
    return out


def preset_vocabulary_words(essay, wu_lex):
    """對應 Rime 的 use_preset_vocabulary: true：從 essay.txt、WU_LEX 與 suggestions.tsv 提取所有通用普通話與書面語詞彙，
    確保用滬語輸入法也能完整打出所有普通話文本（如「你在做什麼」「什麼」「為什麼」「我們」「沒有」等），並在頂欄推薦對應滬語講法。"""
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

    # 1. 優先納入所有 WU_LEX 與 suggestions.tsv 中的普通話觸發詞（確保每個有滬語推薦的普通話詞都能用滬拼直接打出）
    for _tag, mw, _wu in wu_lex:
        add_word(mw, min_default_freq=12000)
    sug_path = os.path.join(EXTRA, "suggestions.tsv")
    if os.path.exists(sug_path):
        for r in read_tsv(sug_path):
            trig = r.get("trigger", "").strip()
            if trig:
                add_word(trig, min_default_freq=12000)

    # 2. 納入高頻普通話構句詞（代詞、疑問詞、常用動詞短語；北方兒化『這兒／那兒／哪兒』僅保留於 mandarin 反查推薦表，不混入吳語 entry）
    core_mandarin_words = [
        ("什麼", 295927), ("為什麼", 51755), ("做什麼", 18000), ("幹什麼", 18000),
        ("沒什麼", 25000), ("有什麼", 28000), ("怎麼", 173763), ("怎麼樣", 35000),
        ("怎麼辦", 25000), ("我們", 322844), ("你們", 96181), ("他們", 157005),
        ("她們", 25000), ("它們", 20000), ("沒有", 326050), ("不要", 85000),
        ("這個", 254002), ("那個", 118070), ("哪個", 35000), ("這裡", 58154),
        ("這裏", 58154), ("那裡", 34029), ("那裏", 34029), ("哪裡", 38748),
        ("哪裏", 38748),
        ("這麼", 45000), ("那麼", 55000), ("因為", 122134), ("所以", 96797),
        ("但是", 106453), ("可是", 45000), ("如果", 155831), ("雖然", 44009),
        ("已經", 130561), ("現在", 246842), ("時候", 144150), ("東西", 77909),
        ("喜歡", 73564), ("知道", 145224), ("覺得", 84729), ("可以", 304894),
        ("應該", 98472), ("需要", 83596), ("告訴", 34519), ("不是", 120000),
    ]
    for er_trig in ("這兒", "那兒", "哪兒"):
        essay.setdefault(er_trig, 12000)
    for w, f in core_mandarin_words:
        if essay.get(w, 0) < f:
            essay[w] = f
        add_word(w)

    # 2.5 納入常駐基礎語言學核心詞（免開領域包即可在吳拼與普通話下直出）與常駐常用成語表（Data/extra/idioms.tsv）
    for core_ling in ("音系", "音素", "音位", "語素", "元音", "輔音", "聲母", "韻母", "清音", "濁音", "陰平", "陽平"):
        essay[core_ling] = max(essay.get(core_ling, 0), 1500)
        add_word(core_ling)

    protected_idioms = set()
    idioms_path = os.path.join(EXTRA, "idioms.tsv")
    if os.path.exists(idioms_path):
        for r in read_tsv(idioms_path):
            iw = (r.get("text") or "").strip()
            if not iw:
                continue
            try:
                ifreq = int(r.get("freq") or 800)
            except ValueError:
                ifreq = 800
            norm_iw = normalize_variants(iw)
            essay[norm_iw] = max(essay.get(norm_iw, 0), ifreq)
            sw_iw = iw.replace("爲", "為")
            essay[sw_iw] = max(essay.get(sw_iw, 0), ifreq)
            protected_idioms.add(norm_iw)
            protected_idioms.add(sw_iw)
            add_word(iw)

    # 3. 從 essay.txt 提取通用詞彙（過濾跨界碎裂 n-gram，四字雙詞組合於 absorb_words 階段按既有雙字詞拆解）
    for w, f in list(essay.items()):
        n = len(w)
        if n < 2 or n > 4:
            continue
        min_f = 600 if n == 2 else 800
        if f < min_f or is_broken_essay_phrase(w):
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

    # 自動納入 UnicodeEmojiCatalog.swift 中每個 Emoji 的真實名詞關鍵詞（跳過『運球的男性』『中白正方形』等冗長 CLDR 圖標描述短語）
    emoji_catalog_path = os.path.join(ROOT, "Sources", "NaviCore", "UnicodeEmojiCatalog.swift")
    if os.path.exists(emoji_catalog_path):
        with open(emoji_catalog_path, encoding="utf-8") as f:
            cat_src = f.read()
        for m in re.finditer(r'keywords:\s*\[([^\]]+)\]', cat_src):
            kws = re.findall(r'"([^"]+)"', m.group(1))
            for kw in kws[:3]:
                if 2 <= len(kw) <= 5 and all('\u4e00' <= c <= '\u9fff' for c in kw):
                    if is_verbose_emoji_description(kw, essay):
                        continue
                    essay.setdefault(kw, 1200)
                    out.append(kw)

    # 4. 納入自霧凇拼音提取之現代常用名詞（rime_ice_nouns.tsv：支付寶/充電寶/二維碼/朋友圈/小程序/電商/無人機/大數據/機器人 等）
    mandarin_py_hints = {}
    nouns_path = os.path.join(SRC, "rime", "rime_ice_nouns.tsv")
    if os.path.exists(nouns_path):
        for r in read_tsv(nouns_path):
            nw = (r.get("text") or "").strip()
            npy = (r.get("pinyin") or "").strip()
            try:
                nwt = int(r.get("weight") or 8000)
            except ValueError:
                nwt = 8000
            if not nw or len(nw) < 2 or len(nw) > 4:
                continue
            proxy_f = max(900, min(45000, int(round((nwt / 80.0) ** 1.35))))
            sw_nw = nw.replace("爲", "為")
            essay[nw] = max(essay.get(nw, 0), proxy_f)
            essay[sw_nw] = max(essay.get(sw_nw, 0), proxy_f)
            if npy:
                mandarin_py_hints[nw] = npy
                mandarin_py_hints[sw_nw] = npy
            add_word(nw, min_default_freq=proxy_f)

    return out, set(unicode_flag_places), protected_idioms, mandarin_py_hints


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


def _has_known_word(data, w):
    return bool(data.get(w) or data.get(normalize_variants(w)) or data.get(w.replace("爲", "為").replace("裏", "裡")))


def _essay_word_freq(essay, w):
    nw = normalize_variants(w)
    sw = nw.replace("爲", "為").replace("裏", "裡")
    return max(essay.get(w, 0), essay.get(nw, 0), essay.get(sw, 0))


def absorb_words(data, extra_words, preset_words=(), domain_words=(), word_domains=None, proper_places=(), protected_idioms=(), essay=None, mandarin_py_hints=None):
    added = alts = skipped = decomposed_4 = 0
    seen = set()
    essay = essay or {}
    mandarin_py_hints = mandarin_py_hints or {}
    # 先吸收 rime-pred 與 2–3 字 essay 詞，使全部雙字基礎詞先行就位，再判定非專名 4 字 essay 詞是否可由 2+2 語義引擎組合；
    # domain_words 必須維持在最後，避免同時見於基礎 essay 的常用詞（如「方案」「部門」「時間」「觀音」「太極」「十字架」）被標為僅開啟領域才顯示的 domain 來源
    preset_short = [w for w in preset_words if len(w.replace("爲", "為")) != 4]
    preset_four = [w for w in preset_words if len(w.replace("爲", "為")) == 4]
    words = []
    words += [(w, "rime-pred") for w in extra_words]
    words += [(w, "essay") for w in preset_short]
    words += [(w, "essay") for w in preset_four]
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
        norm_w = normalize_variants(word)
        if (label == "essay" and len(norm_w) == 4 and not prefer_lit
                and norm_w not in FIXED_4_ESSAY_KEEP
                and word not in protected_idioms and norm_w not in protected_idioms
                and word not in proper_places and norm_w not in proper_places
                and (not word_domains or (word not in word_domains and norm_w not in word_domains))):
            p1, p2 = norm_w[:2], norm_w[2:]
            if (_has_known_word(data, p1) and _has_known_word(data, p2)
                    and _essay_word_freq(essay, p1) >= 1200 and _essay_word_freq(essay, p2) >= 1200):
                decomposed_4 += 1
                continue
        preds = predict_readings(data, word, prefer_literary=prefer_lit, mandarin_py=mandarin_py_hints.get(word) or mandarin_py_hints.get(norm_w))
        if not preds:
            skipped += 1
            continue
        data[word] = [{"pron": pron, "weight": max(5, round(NEW_WORD_WEIGHT * w)), "pct": True, "source": label}
                      for pron, w in preds]
        added += 1
        alts += len(preds) - 1
    log(f"[predict] {added} words got predicted readings ({alts} 文白 alternates), decomposed_4={decomposed_4}, skipped {skipped}")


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
        # 語助詞「了 (leh/leq)」保留主讀音 liau = 100，leq 設為 45（高於構詞保底 5、低於自由拼合閾值 80）
        target_weight = 45.0 if (base_tag == "{leq}" and text == "了") else 100.0
        for rd in readings:
            key = reading_key(rd)
            ex = next((e for e in entries if reading_key(e["pron"]) == key), None)
            if not ex:
                entries.append({"pron": rd, "weight": target_weight, "pct": True, "source": "fw"})
                synthesized += 1
            elif base_tag == "{leq}" and text == "了":
                ex["weight"] = target_weight
            else:
                ex["weight"] = max(ex["weight"], target_weight)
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


def apply_lexical_variants(data, meta, pure_t1_map=None):
    """讀 Data/extra/lexical_variants.tsv：為非助詞滬語實詞異寫組（如 [keq_soe] 合算|佮算|格算）
    補齊共用讀音或關聯既有近音（如 鬧忙 nau maon 與 鬧猛 nau man）並寫入 [...] 分組標記，不寫入 function_word 虛詞表。"""
    pure_t1_map = pure_t1_map or {}
    path = os.path.join(EXTRA, "lexical_variants.tsv")
    if not os.path.exists(path):
        return {}
    rows = read_tsv(path)
    lex_tagged = {}
    synthesized = 0
    for r in rows:
        tag = normalize_variants((r.get("tag") or "").strip())
        if not (tag.startswith("[") and tag.endswith("]")):
            continue
        variants = [normalize_variants(v.split("=", 1)[0].strip()) for v in (r.get("variants") or "").split("|") if v.strip()]
        group_readings = [rd.strip() for rd in (r.get("readings") or "").split("|") if rd.strip()]
        if not variants or not group_readings:
            continue
        variants = variants[:3]
        for rank_idx, word in enumerate(variants):
            if not word:
                continue
            entries = data.setdefault(word, [])
            target_weight = 100.0 if rank_idx == 0 else max(90.0, 96.0 - rank_idx)
            if len(group_readings) == 1:
                rd = upgrade_word_pure_tone1(word, group_readings[0], pure_t1_map)
                key = reading_key(rd)
                target_fuzzy = "".join(W.fuzzy_syllable(s) for s in W.index_reading(rd))
                ex_exact = next((e for e in entries if reading_key(e["pron"]) == key), None)
                if ex_exact is not None:
                    ex_exact["weight"] = max(ex_exact["weight"], target_weight)
                    if W.yinping_mask(rd) and (ex_exact["source"] in SYNTHETIC_SOURCES or not W.yinping_mask(ex_exact["pron"])):
                        ex_exact["pron"] = rd
                        ex_exact["source"] = "extra"
                    lex_tagged[(word, key.replace(" ", ""))] = (tag, rank_idx)
                else:
                    ex_fuzzy = next(
                        (e for e in entries if "".join(W.fuzzy_syllable(s) for s in W.index_reading(e["pron"])) == target_fuzzy),
                        None,
                    )
                    if ex_fuzzy is not None:
                        ex_fuzzy["weight"] = max(ex_fuzzy["weight"], target_weight)
                        fk_flat = reading_key(ex_fuzzy["pron"]).replace(" ", "")
                        lex_tagged[(word, fk_flat)] = (tag, rank_idx)
                    else:
                        entries.append({"pron": rd, "weight": target_weight, "pct": True, "source": "extra"})
                        synthesized += 1
                        lex_tagged[(word, key.replace(" ", ""))] = (tag, rank_idx)
            else:
                for raw_rd in group_readings:
                    rd = upgrade_word_pure_tone1(word, raw_rd, pure_t1_map)
                    key = reading_key(rd)
                    ex = next((e for e in entries if reading_key(e["pron"]) == key), None)
                    if not ex:
                        entries.append({"pron": rd, "weight": target_weight, "pct": True, "source": "extra"})
                        synthesized += 1
                    else:
                        ex["weight"] = max(ex["weight"], target_weight)
                        if W.yinping_mask(rd) and (ex["source"] in SYNTHETIC_SOURCES or not W.yinping_mask(ex["pron"])):
                            ex["pron"] = rd
                            ex["source"] = "extra"
                    lex_tagged[(word, key.replace(" ", ""))] = (tag, rank_idx)
    log(f"[lexical variants] {len({v[0] for v in lex_tagged.values()})} groups, {len(lex_tagged)} tagged entries, {synthesized} readings synthesized")
    return lex_tagged


def apply_manual(data):
    for key, rs in MANUAL_ENTRIES.items():
        data[key] = [{"pron": p, "weight": w, "pct": True, "source": "manual"} for p, w in rs]


def normalize_weights(data):
    """把非百分比權重（絕對頻次）按同詞內最高頻次歸一化為百分比（最高者為 100，次要讀音最低保底為 2）。"""
    for entries in data.values():
        max_num = max((e["weight"] for e in entries if not e["pct"]), default=0)
        for e in entries:
            if not e["pct"]:
                e["weight"] = max(2, round(e["weight"] / max_num * 100)) if max_num > 0 else 100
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


def apply_extra(data, meta, wu_lex=(), yahwe_syls=None, pure_t1_map=None):
    pure_t1_map = pure_t1_map or {}
    # 先從 translate.js 的 WU_LEX 自動補齊滬語詞的普通話釋義（若無手工釋義）
    gloss_by_wu = collections.defaultdict(list)
    for _tag, mw, wu_list in wu_lex:
        for wu in wu_list:
            if wu != mw and mw not in gloss_by_wu[wu]:
                gloss_by_wu[wu].append(mw)
    for wu, mws in gloss_by_wu.items():
        m = meta.setdefault(wu, {})
        if not m.get("gloss"):
            m["gloss"] = "／".join(mws[:2])

    n = 0
    replaced_synthetic = set()
    demote_unratioed_words = set()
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
            replaced_synthetic.add(word)
        elif word in data and pron:
            synthetic_only = all(
                e["source"] in ("wuphin", "wuphin-phrases", "wuphin-map", "rime-pred", "essay", "domain")
                for e in data[word]
            )
            rk = reading_key(pron)
            ex = next((e for e in data[word] if reading_key(e["pron"]) == rk), None)
            if r.get("add_reading") != "1" and synthetic_only and word not in replaced_synthetic:
                # 非 add_reading 的人工精校首條直接取代純合成預測讀音（如「耳濡目染」僅留 er zy moq zoe），同詞在 lexicon.tsv 的後續行照常追加
                data[word] = [{"pron": pron, "weight": weight, "pct": True, "source": "extra"}]
                replaced_synthetic.add(word)
                if weight >= 100:
                    demote_unratioed_words.add(word)
            elif ex:
                ex["weight"] = max(ex["weight"], weight)
                if len(word) >= 2 and ex["source"] in ("zaonhe", "rime", "wuphin", "wuphin-phrases", "wuphin-map", "rime-pred", "essay", "domain"):
                    ex["source"] = "extra"
                elif len(word) < 2 and ex["source"] in ("rime", "wuphin", "wuphin-phrases", "wuphin-map", "rime-pred", "essay", "domain"):
                    ex["source"] = "extra"
                if len(word) >= 2 and r.get("add_reading") != "1" and weight >= 100:
                    demote_unratioed_words.add(word)
            elif r.get("add_reading") == "1" or word in replaced_synthetic:
                # 明確指定保留該人工讀音，或同詞在 lexicon.tsv 多行並列定義（如「門檻精」雙讀）時，追加而非丟棄
                data[word].append({"pron": pron, "weight": weight, "pct": True, "source": "extra"})
        m = meta.setdefault(word, {})
        for k in ("era", "register", "gloss"):
            if r.get(k):
                m[k] = r[k]
        if r.get("boost"):
            m["boost"] = float(r["boost"])
        n += 1
    demoted_zaonhe = 0
    for word in demote_unratioed_words:
        for e in data.get(word, ()):
            if e["source"] == "zaonhe" and not e.get("explicit", False) and e["weight"] >= 100:
                e["weight"] = 50.0
                demoted_zaonhe += 1
    log(f"[extra] {n} entries (demoted {demoted_zaonhe} unratioed zaonhe siblings)")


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


# ---------------------------------------------------------------- 10. translate.js
WL_RE = re.compile(r'_wl\(\s*"(\w+)"\s*,\s*(\[[^\]]*\])\s*(?:,\s*(\[[^\]]*\]|"[^"]*"))?\s*\)')


def load_wu_lex(oss_mode=False):
    """回傳 [(tag, mandarin_word, [wu_primary, *alts])]（wu 為空表示兩邊同形）。"""
    if oss_mode or not os.path.exists(TRANSLATE_JS):
        return []
    out = []
    with open(TRANSLATE_JS, encoding="utf-8") as f:
        src = f.read()
    for m in WL_RE.finditer(src):
        tag = m.group(1)
        words = json.loads(m.group(2))
        wu = json.loads(m.group(3)) if m.group(3) else []
        if isinstance(wu, str):
            wu = [wu]
        for w in words:
            out.append((tag, w, wu))
    log(f"[wu_lex] {len(out)} mappings")
    return out


def load_wu_boost_forms(wu_lex):
    forms = {f for _, _, wu in wu_lex for f in wu if f}
    boost_path = os.path.join(EXTRA, "wu_colloquial_boost.txt")
    if not forms and os.path.exists(boost_path):
        with open(boost_path, encoding="utf-8") as f:
            forms = {line.strip() for line in f if line.strip() and not line.startswith("#")}
    return forms


# ---------------------------------------------------------------- 9. mandarin
# luna_pinyin 中未標記權重的常見多音單字，為專業領域與日常詞組拼合普通話讀音時指定現代通用讀音
MANDARIN_CHAR_PREFERRED = MH.MANDARIN_CHAR_PREFERRED


def _compose_with_subwords(word, subword_map, char_top, wu_disambig_chars=None):
    """最長子詞匹配拼合普通話拼音（優先用詞庫詞與已消歧雙字詞，再退回單字首選音）。"""
    parts = []
    i, n = 0, len(word)
    while i < n:
        matched = False
        for L in range(min(4, n - i), 1, -1):
            sub = word[i:i + L]
            if sub in subword_map:
                parts.append(subword_map[sub][0])
                i += L
                matched = True
                break
        if not matched:
            c = word[i]
            if wu_disambig_chars and i in wu_disambig_chars:
                parts.append(wu_disambig_chars[i])
            elif c in char_top:
                parts.append(char_top[c][0])
            else:
                return None
            i += 1
    return " ".join(parts)


def load_mandarin(essay, max_words=115000, word_domains=None, wu_data=None, extra_single_chars=(), t2s=None, invariant=None, t2s_max=1):
    """以霧凇拼音（rime-ice 8105 + base）為主幹現代普通話詞庫與權重，結合 luna_pinyin 補齊繁體分立字詞與領域詞包。"""
    for pw, pf in MH.MANDARIN_ESSAY_PROXIES.items():
        essay[pw] = max(essay.get(pw, 0), pf)

    entries = {}
    luna_words = {}
    luna_chars = collections.defaultdict(list)
    domain_char_top = {}
    valid_pinyin = set()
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
        for syl in py.split():
            valid_pinyin.add(syl)
        if len(text) == 1:
            if py not in luna_chars[text]:
                luna_chars[text].append(py)
            if pct > domain_char_top.get(text, ("", -1))[1]:
                domain_char_top[text] = (py, pct)
        else:
            nt = normalize_variants(text)
            if pct > luna_words.get(nt, ("", -1))[1]:
                luna_words[nt] = (py, pct)

    for ch, plist in MH.EXTRA_WU_SINGLE_CHARS.items():
        has_pref = any(pct >= 99.0 for _, pct in plist)
        if has_pref:
            for (et, ep), epct in list(entries.items()):
                if et == ch and epct >= 95.0:
                    entries[(et, ep)] = 45.0
        for py, pct in plist:
            if py in valid_pinyin:
                entries[(ch, py)] = max(entries.get((ch, py), 0.0), pct)
                if py not in luna_chars[ch]:
                    luna_chars[ch].append(py)

    for ch, py in MANDARIN_CHAR_PREFERRED.items():
        if py in valid_pinyin:
            domain_char_top[ch] = (py, 100.0)
            for (et, ep), epct in list(entries.items()):
                if et == ch and ep != py and epct >= 95.0:
                    entries[(et, ep)] = 85.0
            if (ch, py) in entries or ch in luna_chars:
                entries[(ch, py)] = 100.0

    # Stage 1: 高頻多音詞覆蓋（如 睡覺 shui jiao、長大 zhang da、行業 hang ye、差頭 chai tou、什麼 shen me）
    for pw, plist in MH.MANDARIN_POLYPHONE_WORDS.items():
        norm_pw = normalize_variants(pw)
        specified = {py for py, _ in plist}
        for (et, ep) in list(entries.keys()):
            if et == pw and ep not in specified:
                entries[(et, ep)] = min(entries[(et, ep)], 35.0)
        for py, pct in plist:
            if all(s in valid_pinyin for s in py.split()):
                entries[(pw, py)] = pct
                if pct >= 99.0:
                    luna_words[norm_pw] = (py, pct)
                    luna_words[pw] = (py, pct)

    bad_mandarin_words = (
        BROKEN_ESSAY_EXACT
        | BROKEN_BIGRAM_EXACT
        | BROKEN_DE_EXACT
        | BROKEN_LIAO_DROP
        | DECOMPOSABLE_COMPOUND_DROP
        | {"樓主"}
    )
    core_wu_chars = set(MH.EXTRA_WU_SINGLE_CHARS.keys()) | set(extra_single_chars)

    top_reading = {}
    for (t, p), pct in entries.items():
        if len(t) == 1 and pct > top_reading.get(t, ("", -1))[1]:
            top_reading[t] = (p, pct)
    for ch, py in MANDARIN_CHAR_PREFERRED.items():
        if py in valid_pinyin:
            top_reading[ch] = (py, 100.0)

    opencc_dir = os.path.join(SRC, "opencc")
    rime_dir = os.path.join(SRC, "rime")
    s2t, s2t_max = MH.load_opencc_s2t(opencc_dir)

    def convert_s2t(simp_str: str) -> str:
        raw_t = MH.to_traditional_mandarin(simp_str, s2t, s2t_max)
        fixed_t = OVERCONVERTED_WORD_FIXES.get(raw_t, raw_t)
        return normalize_variants(fixed_t)

    # 建立簡體單字 → 繁體分立字對照（如 发 -> [發, 髮]、后 -> [後, 后]、干 -> [乾, 幹]、你 -> [你, 妳]）
    trad_chars_by_simp_py: dict[tuple[str, str], list[str]] = collections.defaultdict(list)
    if t2s is not None:
        for (tc, py), _pct in entries.items():
            if len(tc) != 1:
                continue
            ntc = normalize_variants(tc)
            sc_c = to_simplified(ntc, t2s, invariant or set(), t2s_max)
            if ntc not in trad_chars_by_simp_py[(sc_c, py)]:
                trad_chars_by_simp_py[(sc_c, py)].append(ntc)

    # 1. 單字層：以 rime-ice 8105（25 億字頻）為主力，並保留繁體分立字與滬語核心字
    char_best: dict[tuple[str, str], tuple[int, str | None]] = {}  # (trad_ch, py) -> (score, explicit_simp)
    rime_ice_chars = MH.load_rime_ice_chars(rime_dir, valid_pinyin)
    for sc_ch, py, wt8105 in rime_ice_chars:
        prim_tc = convert_s2t(sc_ch)
        f_prim = max(1.0, wt8105 / 120.0)
        pref_py = MANDARIN_CHAR_PREFERRED.get(prim_tc)
        pct_factor = 0.35 if (pref_py and pref_py in valid_pinyin and py != pref_py) else 1.0
        sc_val = int(round((math.log(1.0 + f_prim) + math.log(pct_factor) * 2.0) * 1000))
        prev = char_best.get((prim_tc, py))
        if prev is None or sc_val > prev[0]:
            char_best[(prim_tc, py)] = (sc_val, sc_ch if sc_ch != prim_tc else None)

        prim_essay = max(10, essay.get(prim_tc, 100))
        for alt_tc in trad_chars_by_simp_py.get((sc_ch, py), ()):
            if alt_tc == prim_tc:
                continue
            alt_essay = max(5, essay.get(alt_tc, 20))
            ratio = min(0.78, max(0.08, alt_essay / prim_essay))
            alt_pref = MANDARIN_CHAR_PREFERRED.get(alt_tc)
            alt_pct = 0.35 if (alt_pref and alt_pref in valid_pinyin and py != alt_pref) else 1.0
            alt_sc = int(round((math.log(1.0 + f_prim * ratio) + math.log(alt_pct) * 2.0) * 1000))
            prev_alt = char_best.get((alt_tc, py))
            if prev_alt is None or alt_sc > prev_alt[0]:
                char_best[(alt_tc, py)] = (alt_sc, sc_ch if sc_ch != alt_tc else None)

    for (tc, py), pct in entries.items():
        if len(tc) != 1:
            continue
        ntc = normalize_variants(tc)
        if (ntc, py) in char_best:
            continue
        f_essay = essay.get(ntc, 0)
        if f_essay <= 0 and ntc not in core_wu_chars:
            continue
        # 若為未入 8105 之生僻／異體字（且非滬語核心單字），限制最高頻次避免壓過常用字
        capped_f = float(f_essay) if ntc in MH.MANDARIN_ESSAY_PROXIES else min(2800.0, float(max(f_essay, 25)))
        sc_val = int(round((math.log(1.0 + capped_f) + math.log(max(pct, 1.0) / 100.0) * 2.0) * 1000))
        char_best[(ntc, py)] = (sc_val, None)

    # 確保 MANDARIN_CHAR_PREFERRED 指定首選音在該字所有讀音中嚴格居首
    by_char_max: dict[str, int] = {}
    for (tc, _py), (sc_val, _s) in char_best.items():
        by_char_max[tc] = max(by_char_max.get(tc, -99999), sc_val)
    for ch, pref_py in MANDARIN_CHAR_PREFERRED.items():
        nch = normalize_variants(ch)
        if pref_py not in valid_pinyin:
            continue
        top_sc = by_char_max.get(nch)
        if top_sc is None:
            continue
        cur = char_best.get((nch, pref_py))
        if cur is None or cur[0] <= top_sc:
            char_best[(nch, pref_py)] = (top_sc + 250, cur[1] if cur else None)

    norm_domains = collections.defaultdict(list)
    if word_domains:
        for w, dom_str in word_domains.items():
            nw = normalize_variants(w)
            if len(nw) < 2:
                continue
            for d in dom_str.split(","):
                if d and d not in norm_domains[nw]:
                    norm_domains[nw].append(d)

    # 2. 多字詞層：以 rime-ice base.dict.yaml（現代口語＋書面調頻詞）為主力
    word_best: dict[tuple[str, str], tuple[int, str | None]] = {}  # (trad_w, py) -> (score, explicit_simp)
    rime_ice_words = MH.load_rime_ice_words(rime_dir, valid_pinyin)
    for simp_w, py, wt in rime_ice_words:
        trad_w = convert_s2t(simp_w)
        if (
            trad_w in bad_mandarin_words
            or simp_w in bad_mandarin_words
            or is_noisy_predicted_word(trad_w)
        ):
            continue
        luna_words.setdefault(trad_w, (py, 100.0))
        # 專業領域專屬詞（essay == 0 且屬於領域詞庫包，如 對乙酰氨基酚/區塊鏈/量子計算/父類）交由 domain_rows 掛載對應 domain 標籤
        if trad_w in norm_domains and essay.get(trad_w, 0) == 0 and wt < 250000:
            continue
        f_word = max(2.0, (wt / 80.0) ** 1.35)
        sc_val = int(round(math.log(1.0 + f_word) * 1000))
        prev = word_best.get((trad_w, py))
        if prev is None or sc_val > prev[0]:
            word_best[(trad_w, py)] = (sc_val, simp_w if simp_w != trad_w else None)

    # Stage 1 明確多音詞校準（確保 睡覺/長大/行業/差頭/什麼/角色/重慶/調整/了解 等首選讀音權威一致）
    for pw, plist in MH.MANDARIN_POLYPHONE_WORDS.items():
        norm_pw = normalize_variants(pw)
        specified = {py for py, _ in plist}
        existing_max = max(
            (sc_v for (tw, _p), (sc_v, _s) in word_best.items() if tw == norm_pw),
            default=int(round(math.log(1.0 + max(essay.get(norm_pw, 1500), 1500)) * 1000)),
        )
        for (tw, ep) in list(word_best.keys()):
            if tw == norm_pw and ep not in specified:
                old_sc, old_s = word_best[(tw, ep)]
                word_best[(tw, ep)] = (min(old_sc, existing_max - 2600), old_s)
        for py, pct in plist:
            if not all(s in valid_pinyin for s in py.split()):
                continue
            target_sc = existing_max if pct >= 99.0 else max(4500, existing_max - 1800)
            cur = word_best.get((norm_pw, py))
            if cur is None or target_sc > cur[0]:
                word_best[(norm_pw, py)] = (target_sc, cur[1] if cur else None)

    # 補充 luna_pinyin 中未見於 rime-ice 之常用繁體詞彙（如 妳好、臺灣、軟體 等）
    have_trad_words = {tw for (tw, _py) in word_best}
    luna_supplement_count = 0
    for (t, p), pct in entries.items():
        if len(t) < 2:
            continue
        nt = normalize_variants(t)
        if nt in have_trad_words or nt in bad_mandarin_words or t in bad_mandarin_words:
            continue
        if is_noisy_predicted_word(nt) or is_noisy_predicted_word(t):
            continue
        f_e = essay.get(nt, essay.get(t, 0))
        if f_e < 120 and nt not in MH.MANDARIN_ESSAY_PROXIES:
            continue
        f_supp = float(f_e) if nt in MH.MANDARIN_ESSAY_PROXIES else min(2400.0, f_e * 0.45)
        sc_val = int(round((math.log(1.0 + f_supp) + math.log(max(pct, 1.0) / 100.0) * 2.0) * 1000))
        prev = word_best.get((nt, p))
        if prev is None or sc_val > prev[0]:
            word_best[(nt, p)] = (sc_val, None)
            luna_supplement_count += 1

    word_items = sorted(word_best.items(), key=lambda kv: -kv[1][0])[:max_words]
    base_rows = (
        [(tc, py, sc_v, None, ex_simp) for (tc, py), (sc_v, ex_simp) in char_best.items()]
        + [(tw, py, sc_v, None, ex_simp) for (tw, py), (sc_v, ex_simp) in word_items]
    )

    domain_rows = []
    if norm_domains:
        base_texts = {t for t, _, _, _, _ in base_rows}
        for nw, ds in norm_domains.items():
            if nw in base_texts:
                continue
            if nw in luna_words:
                py = luna_words[nw][0]
            else:
                comp_py = _compose_with_subwords(nw, luna_words, domain_char_top)
                if not comp_py:
                    continue
                py = comp_py
            dom_f = max(essay.get(nw, 0), min(1000, 2500))
            dom_sc = int(round((math.log(1.0 + dom_f) - 0.4) * 1000))
            domain_rows.append((nw, py, dom_sc, ",".join(ds), None))

    log(
        f"[mandarin] chars {len(char_best)} (8105={len(rime_ice_chars)}), "
        f"words {len(word_items)} (rime-ice={len(rime_ice_words)}, luna-supp={luna_supplement_count}), "
        f"domain {len(domain_rows)}"
    )
    return base_rows + domain_rows, {
        "entries": entries,
        "luna_chars": luna_chars,
        "top_reading": top_reading,
        "valid_pinyin": valid_pinyin,
    }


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


# ---------------------------------------------------------------- 語料精調：語助詞「了」、非吳語兒化與碎裂語料清理
# 實詞／可能補語／狀態疊字中真讀 liau 的「了」白名單
LIAU_LEXICAL_EXACT = {
    "了解", "不了解", "了結", "沒了結處", "了得", "還了得", "這還了得",
    "了弗起", "了不起", "了弗得", "了不得", "可了不得", "了不成",
    "了了", "不甚了了", "小時了了", "白了了", "面白了了", "光了了",
    "了斷", "了事", "敷衍了事", "草草了事", "大不了事", "了事帕", "了事環",
    "了當", "了當弗得", "了當不得", "沒了當", "脆快了當",
    "直截了當", "直接了當", "直捷了當", "簡截了當",
    "了卻", "了卻此生", "了清", "了案", "了願", "一了心願",
    "了賬", "了帳", "了債", "了償", "了局", "弗了局", "不了之局",
    "了無", "了無牽掛", "了無生趣", "了無新意", "了無生機", "了無罣礙", "無了無休",
    "了悟", "了然", "一目了然", "了然不惑", "了手", "了收", "了畢", "了決", "了訖",
    "了身達命", "了家了命", "了落", "沒了落", "了食肚",
    "了方弗得", "了反弗得", "了番弗得", "了泛弗得",
    "未了", "未了情", "未了因", "未了公案", "前緣未了",
    "終了", "實行終了未遂", "公了", "私了", "官了", "自了",
    "知了", "胡知了", "秦吉了", "明了", "明瞭", "末了", "臨了", "末末了", "好了歌",
    "不了", "弗了", "大不了", "不了了之", "不了了當", "不了情", "不了漢",
    "沒完沒了", "一了百了", "一了百當", "千了百當", "七了八當", "百了千當",
    "一走了之", "一笑了之", "不是了處", "沒了期", "嘸了日",
}

BROKEN_LIAO_DROP = {
    "了個", "了這", "了而", "了又", "了呀", "了它", "了嗎", "了錢", "了家",
    "了些", "了兩", "了戲", "了游", "了吧", "了的", "了如", "了之",
    "了一", "了新的", "了一場", "了去", "很了", "最了", "那了", "個了",
    "哪了", "子了", "仔了", "我了", "他了", "一了", "死我了", "敗給你了", "錢飛走了",
    "了緊", "了亮", "了勁", "了話", "了鳥", "了納", "了語", "了劣",
    "不了了", "了得了", "學了個不留", "嚴了眼兒", "褶子了", "看終了",
    "爲舍了", "爲奢了", "舍了", "奢了", "蘭了",
}

# wuphin 吳語小稱詞「兒」（原無注音被 LITERARY_CHAR_PRIMARY["兒"]="er" 誤拼為北方 er，修正為地道吳語小稱音 ng / gni）
WU_DIMINUTIVE_ER_REWRITES = {
    "小囡兒": "siau noe ng",
    "外甥囡兒": "nga san noe ng",
    "侄囡兒": "zeq noe ng",
    "寄囡兒": "ci noe ng",
    "娘囡兒": "gnian noe ng",
    "小囝兒": "siau noe ng",
    "小囝兒家": "siau noe ng ka",
    "碎囝兒": "se noe ng",
    "囝兒": "noe ng",
    "兒子囡兒": "gni tsy noe ng",
    "耳朵兒熱": "gni tu ng gniq",
    "貓兒頭": "mau gni deu",
    "貓兒頭生活": "mau gni deu sen weq",
    "貓兒口中挖食": "mau gni kheu tson uaeq zeq",
    "三腳貓兒": "sae ciaq mau gni",
    "初出貓兒": "tshu tsheq mau gni",
    "貓兒戲": "mau gni shi",
    "髦兒戲": "mau gni shi",
    "毛兒戲": "mau gni shi",
    "長線放遠鷂兒": "zan sie faon yoe yau gni",
    "磚兒能厚瓦兒能薄": "tsoe ng nen gheu ngo ng nen boq",
    "隔鑊頭飯兒": "kaq ghoq deu vae ng",
    "秤鉤兒打釘": "tshen keu ng tan tin",
    "硫黃髮焠兒": "lieu waon faeq tshoe ng",
    "扒兒手": "bo ng seu",
    "茭兒菜": "kau ng tshe",
    "帽兒光光": "mau ng kuaon kuaon",
    "鞋兒腳手": "gha ng ciaq seu",
    "兔兒不喫窠邊草": "thu gni peq chiq khu pie tshau",
    "咬人狗兒不露齒": "ngau gnin keu gni peq lu tshy",
}

LEXICAL_ER_SUBSTRS = (
    "兒童", "嬰兒", "幼兒", "胎兒", "小兒", "少兒", "新生兒", "早產兒", "低體重兒", "雙生兒",
    "孤兒", "棄兒", "患兒", "病兒", "產兒", "育兒", "託兒", "托兒",
    "兒子", "女兒", "兒女", "兒孫", "兒媳", "妻兒", "愛兒", "嬌兒", "寵兒",
    "健兒", "男兒", "乞兒", "義兒", "侄兒", "姪兒", "孫兒", "麟兒", "佳兒", "癡兒", "痴兒",
    "兒科", "兒歌", "兒戲", "兒時", "兒郎", "兒茶", "兒化", "兒馬", "兒臣", "兒皇帝",
    "弄潮兒", "混血兒", "幸運兒", "模特兒", "正兒八經", "正兒巴緊", "吊兒郎當", "忒兒郎當",
    "倒繃孩兒", "紅孩兒", "婉兒", "容祖兒", "艾薇兒", "香奈兒",
    "伊兒汗", "塔塔兒", "奴兒干", "帖木兒", "莫臥兒", "蒙兀兒", "笛卡兒",
)

LEXICAL_ER_EXACT = {
    "孩兒", "各兒各女", "生兒育女", "生兒", "養兒", "養兒防老", "養兒待老", "護兒窮",
    "賣兒鬻女", "鬻兒賣女", "賣了兒子招女婿", "兒寬", "兒息", "和尚無兒孝子多", "黃髮兒齒",
    "挖兒思", "豁兒思", "把都兒", "巴都兒", "八都兒",
    "雪兒", "靈兒", "寶兒", "菲兒", "飛兒", "泳兒", "可兒",
}

BROKEN_BIGRAM_EXACT = {
    "這說", "這晚", "那番", "於於", "於在", "是於", "間都", "窮又", "黨又", "特又", "現又", "纔又",
    "時又", "上又", "下又", "們又", "又都", "又最", "又未", "解剛", "反更", "看更", "上更", "都更",
    "能更", "更給", "更飯", "個很", "個最", "個不", "事不", "很不", "最不", "後不", "時不", "出不",
    "萬不", "便不", "道不", "不阿", "風不", "素不", "慘不", "頗不", "會就", "能和", "說沒", "下就",
    "能就", "沒個", "說與", "就大", "在無", "也找", "也及", "人或", "之也", "跟個", "人最", "其對",
    "也搞", "會及", "但被", "將再", "們會", "下或", "也聽", "大但", "也分", "將讓", "也早", "家給",
    "只到", "又發", "化和", "及大", "但比", "法也", "而叫", "從開", "長沒", "長對", "也受", "加被",
    "日或", "並着", "都曾", "也變", "強對", "未對", "與女", "說誰", "將無", "也指", "也仍", "未與",
    "未給", "前於", "也唱", "因被", "讓車", "將因", "或分", "還草", "曾把", "難被", "被稱", "把信",
    "更老", "放於", "也必", "又象", "單被", "越將", "麼喝", "所無", "被佔", "從盤", "更見", "系於",
    "又懂", "從南", "被調", "化及", "橫對", "被派", "對校", "催還", "屬和", "凡被", "而望", "往家",
    "雖大", "影從", "又兼", "須於", "所教", "又訊", "於田", "於思", "也妨", "所惡", "也懈", "更綠",
    "且因", "被訪", "更純", "肯於", "橫於", "更弱", "被阻", "更穩", "又燃", "越壞", "更嚴", "被噓",
    "棄於", "雖長", "頻於", "因防", "賦於", "更移", "只搜", "慎於", "向豎", "越慘", "更醜", "越盛",
    "更臻", "雖屬", "對弗", "而弗", "從弗", "但弗", "並弗", "雖弗", "弗的", "呢有", "有呢",
    "呢呢", "呢衣", "呢料", "呢介", "嗎呼", "呀然", "吧吧", "曉得呢",
    "個以", "個分", "個多", "個字", "個弗", "個是", "個有", "個系", "個網", "個錢", "個沒", "個嘿",
}

BROKEN_DE_EXACT = {
    "人的", "說的", "南的", "般的", "大的", "長的", "下的", "間的", "夾的", "住的", "講的", "乾的",
    "去的", "喝的", "斷的", "假的", "壞的", "紅的", "問的", "樂的", "叫的", "胖的", "破的", "肥的",
    "剩的", "戴的", "查的", "圍的", "射的", "橫的", "玩的", "不的", "內的", "呆的", "夢的", "惡的",
    "戲的", "淺的", "負的",
    "中的", "要不的", "落不的", "最重要的", "最美的", "地下的", "倒水的", "手長的", "倒頭的", "什麼的", "肯分的", "呆呆的",
}


def is_lexical_liau_word(word):
    if word == "了介":
        return False
    if word in LIAU_LEXICAL_EXACT:
        return True
    if "不了" in word or "得了" in word or "弗了" in word or "勿了" in word:
        return True
    return False


def is_lexical_or_proper_er_word(word):
    if word in ("女孩兒", "男孩兒", "小孩兒"):
        return False
    if word in LEXICAL_ER_EXACT:
        return True
    return any(sub in word for sub in LEXICAL_ER_SUBSTRS)


def is_broken_corpus_ngram(word, essay):
    if word in BROKEN_BIGRAM_EXACT or word in BROKEN_DE_EXACT or word in BROKEN_ESSAY_EXACT or word in DECOMPOSABLE_COMPOUND_DROP:
        return True
    if is_noisy_predicted_word(word):
        return True
    if len(word) == 2:
        c0, c1 = word[0], word[1]
        if c1 in "他她它你" and word not in {
            "其他", "其它", "無他", "排他", "利他", "他媽", "迷你",
            "愛你", "想你", "謝你", "請你", "幫你", "給你", "找你", "看你", "問你",
        }:
            return True
        if c0 in "他她它" and _essay_word_freq(essay, word) == 0 and word not in {
            "他們", "她們", "它們", "他人", "他鄉", "他日", "他國", "他處", "他山", "他年", "他姓", "他事",
        }:
            return True
        if c1 == "這" and word not in {"在這"}:
            return True
        if word in {"下那", "無那", "說那", "從那"}:
            return True
        if c1 in "嗎呢" and word not in {
            "幹嗎", "好嗎", "是嗎", "對嗎", "行嗎", "喇嘛", "嗎啡", "嗎哪",
            "毛呢", "線呢", "花呢", "呢喃", "呢絨",
        }:
            return True
        if c0 == "的" and word not in {"的確", "的當", "的士", "的哥", "的盧", "的皪"}:
            return True
        if c1 == "的" and _essay_word_freq(essay, word) <= 1 and word not in {
            "目的", "標的", "有的", "是的", "真的", "好的", "對的", "別的",
            "女的", "男的", "吃的", "穿的", "用的", "打的", "摩的", "兀的",
        }:
            return True
    return False


def is_strict_literary_ku_position(word, idx):
    """『個』必讀文讀 ku 的書面詞素位置（如『個人／個別／個性／個體／個案／個股／非居民個人』）。"""
    pair = word[idx:idx + 2]
    if pair in {
        "個別", "個性", "個體", "個案", "個例", "個股", "個稅",
        "個展", "個唱", "個數", "個位", "個中", "個舊",
    }:
        return True
    if pair == "個人":
        if idx == 0:
            return True
        if word in {"非居民個人", "修行在個人", "獨自個人"} or word.endswith("居民個人"):
            return True
    return False


def is_allowed_ku_position(word, idx):
    """允許『個』保留 ku 讀音的位置；量詞（如所有『{數字}個』『{指示詞}個』『{動詞}個』）與領屬助詞一律禁止 ku。"""
    if is_strict_literary_ku_position(word, idx):
        return True
    if word in {"個子", "個頭", "高個子", "矮個子", "大個子", "小個子", "各個", "逐個", "單個"}:
        return True
    if word.startswith("個個") and idx in (0, 1):
        return True
    return False


def clean_and_normalize_corpus(data, meta, essay, word_domains):
    """統一處理：
    1. 上游所有語助詞／體助詞『了』標為 leq（協會式 leh），嚴格保留實詞／可能補語／狀態疊字之真 liau，並清除碎裂『了*』殘片；
    2. 修正 wuphin 吳語小稱『兒』誤拼 er → ng/gni，並移除全部非吳語北方兒化詞（兒=er）；
    3. 校準『個』文白讀音：清除『一個／七個／這個／喫個』等量詞／助詞誤標的 ku，並確保『個人／個體』等書面詞讀 ku；
    4. 清除上游滑動視窗誤入的跨界碎裂語料與測試殘留詞。"""
    liao_converted = liao_dropped = erhua_dropped = wu_er_rewritten = broken_dropped = ge_ku_fixed = 0

    for word in list(data.keys()):
        if len(word) < 2:
            continue
        in_domain = word in word_domains
        if not in_domain:
            if word in BROKEN_LIAO_DROP:
                data.pop(word, None)
                meta.pop(word, None)
                liao_dropped += 1
                continue
            if is_broken_corpus_ngram(word, essay):
                data.pop(word, None)
                meta.pop(word, None)
                broken_dropped += 1
                continue

        entries = data[word]

        # 1. 吳語小稱詞「兒」修正與北方兒化（兒=er）過濾
        if "兒" in word and not in_domain:
            if word in WU_DIMINUTIVE_ER_REWRITES:
                target_pron = WU_DIMINUTIVE_ER_REWRITES[word]
                kept_non_er = [
                    e for e in entries
                    if not (len(e["pron"].split()) == len(word) and any(
                        W.index_syllable(s) == "er" for ch, s in zip(word, e["pron"].split()) if ch == "兒"
                    ))
                ]
                max_w = max((e["weight"] for e in entries), default=50.0)
                src = entries[0]["source"] if entries else "wuphin"
                _merge_normalized_entry(kept_non_er, {"pron": target_pron, "weight": max_w, "pct": True, "source": src})
                data[word] = kept_non_er
                entries = kept_non_er
                wu_er_rewritten += 1
            elif not is_lexical_or_proper_er_word(word):
                filtered = []
                for e in entries:
                    syls = e["pron"].split(" ")
                    if len(syls) == len(word) and any(
                        W.index_syllable(s) == "er" for ch, s in zip(word, syls) if ch == "兒"
                    ):
                        continue
                    filtered.append(e)
                if len(filtered) != len(entries):
                    if not filtered:
                        data.pop(word, None)
                        meta.pop(word, None)
                        erhua_dropped += 1
                        continue
                    data[word] = filtered
                    entries = filtered
                    erhua_dropped += 1

        # 2. 語助詞／體助詞「了」統一改標 leq（協會式 leh）
        if "了" in word and not is_lexical_liau_word(word):
            changed = False
            merged = []
            for e in entries:
                syls = e["pron"].split(" ")
                if len(syls) == len(word):
                    new_syls = [
                        "leq" if (ch == "了" and W.index_syllable(s) == "liau") else s
                        for ch, s in zip(word, syls)
                    ]
                    if new_syls != syls:
                        updated = dict(e)
                        updated["pron"] = " ".join(new_syls)
                        _merge_normalized_entry(merged, updated)
                        changed = True
                        continue
                _merge_normalized_entry(merged, e)
            if changed:
                data[word] = merged
                entries = merged
                liao_converted += 1

        # 3. 「個」文白讀音校準（量詞／助詞嚴禁讀 ku；書面「個人／個別／個性／個體／個案」強制讀 ku）
        if "個" in word:
            ge_changed = False
            ge_merged = []
            for e in entries:
                syls = e["pron"].split(" ")
                if len(syls) == len(word):
                    new_syls = list(syls)
                    for pos, (ch, s) in enumerate(zip(word, syls)):
                        if ch != "個":
                            continue
                        idx_s = W.index_syllable(s)
                        if is_strict_literary_ku_position(word, pos):
                            if idx_s == "gheq":
                                new_syls[pos] = "ku"
                        elif not is_allowed_ku_position(word, pos):
                            if idx_s == "ku":
                                new_syls[pos] = "gheq"
                    if new_syls != syls:
                        updated = dict(e)
                        updated["pron"] = " ".join(new_syls)
                        _merge_normalized_entry(ge_merged, updated)
                        ge_changed = True
                        continue
                _merge_normalized_entry(ge_merged, e)
            if ge_changed:
                data[word] = ge_merged
                ge_ku_fixed += 1

    log(f"[corpus-clean] 了->leq={liao_converted}, broken_liao_dropped={liao_dropped}, "
        f"wu_er_rewritten={wu_er_rewritten}, non_wu_erhua_dropped={erhua_dropped}, "
        f"ge_ku_fixed={ge_ku_fixed}, broken_ngram_dropped={broken_dropped}")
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


WU_CHAR_FREQ_PROXY = {
    "个": "個", "𡍲": "搭", "㑚": "那", "弗": "不", "嘸": "無",
    "覅": "不要", "汏": "洗", "囥": "藏", "咾": "老", "𠲎": "吧", "扗": "在", "丄": "上",
}


def score(word, reading_weight, source, essay, meta, wu_forms, domain_freqs=None):
    """排序分數（越大越前）。v0 啟發式，之後由 AI 管線／用戶詞頻修正。"""
    f = essay.get(word, 0)
    if f == 0 and domain_freqs and word in domain_freqs:
        f = min(domain_freqs[word], 5000)
    if f == 0 and len(word) >= 2:
        # 語料沒有的詞：用各字頻次的幾何平均打折估計（吳語專用字先以常用字頻代理，避免全詞掉到 0）
        cf = [
            essay.get(c, 0) or max((essay.get(p, 0) for p in WU_CHAR_FREQ_PROXY.get(c, "")), default=0)
            for c in word
        ]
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


def merge_simplified_duplicates(data, meta, t2s, invariant, t2s_max, fw_tagged, essay=None):
    """全庫合併同音純簡體重複詞條為繁體（保留 {gheq} 的『个』系正字法、『下面／面板／不准／克制』等真異義與標準繁體詞）。"""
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
        if essay is not None and essay.get(simp_word, 0) > essay.get(target, 0):
            essay[target] = essay[simp_word]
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
# siaukasan 網站（上海閑話小家生）的字典：只取精選源，不收語料預測詞（rime-pred／essay／domain）。
SIAUKASAN_SOURCES = {"zaonhe", "wuphin", "wuphin-phrases", "wuphin-map", "rime", "extra", "fw", "manual"}
SIAUKASAN_OUT = os.environ.get("SIAUKASAN_DICT", os.path.join(OUT_DIR, "siaukasan", "dict.js"))


def export_siaukasan_dict(data, t2s, invariant, t2s_max):
    """輸出 siaukasan 的 dict.js（`WUGNIU_PRON_DICT`：讀音 → [{c, s, w}]）。
    與 Navi 詞庫共用正規化、爲／裏合併與人工修正；讀音保留 -ae（網站區分來蘭，Navi 只在索引時合併），
    陰平按 siaukasan 慣例寫在拼寫裏（重音或陰化聲母，濁陰平尾標 1 還原為不帶數字的拼寫）。"""
    pron_dict = {}
    for word, entries in data.items():
        picked = [e for e in entries if e["source"] in SIAUKASAN_SOURCES]
        if not picked:
            continue
        picked.sort(key=lambda e: e["weight"], reverse=True)
        simp = to_simplified(word, t2s, invariant, t2s_max)
        seen = set()
        for e in picked:
            pron = " ".join(W.strip_tone1_digit(s) for s in e["pron"].split())
            if pron in seen:
                continue
            seen.add(pron)
            row = {"c": word, "s": simp, "w": int(round(e["weight"]))}
            pron_dict.setdefault(pron, []).append(row)
            # 網站按字面查字：保留「為」「裡」寫法作別名，用戶輸入舊字形也查得到
            alias = word.replace("爲", "為").replace("裏", "裡")
            if alias != word:
                pron_dict[pron].append({"c": alias, "s": simp, "w": row["w"]})
    for pron in pron_dict:
        pron_dict[pron].sort(key=lambda x: x["w"], reverse=True)
    os.makedirs(os.path.dirname(SIAUKASAN_OUT), exist_ok=True)
    with open(SIAUKASAN_OUT, "w", encoding="utf-8") as f:
        f.write("// 由 Navi IME 的 Tools/lexicon/build_navi.py 生成，勿手改。\n")
        f.write("const WUGNIU_PRON_DICT = " + json.dumps(pron_dict, ensure_ascii=False) + ";\n")
    n = sum(len(v) for v in pron_dict.values())
    log(f"[siaukasan] {n} entries, {len(pron_dict)} pronunciations -> {SIAUKASAN_OUT}")


def main():
    oss_mode = "--oss" in sys.argv[1:]
    os.makedirs(OUT_DIR, exist_ok=True)
    os.makedirs(os.path.dirname(SQLITE_OUT), exist_ok=True)

    essay = load_essay()
    wu_lex = load_wu_lex(oss_mode=oss_mode)
    wu_forms = load_wu_boost_forms(wu_lex)
    word_domains, domain_freqs = load_domains()
    preset_words, proper_places, protected_idioms, mandarin_py_hints = preset_vocabulary_words(essay, wu_lex)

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
                 word_domains=word_domains, proper_places=proper_places, protected_idioms=protected_idioms, essay=essay,
                 mandarin_py_hints=mandarin_py_hints)
    meta = {}
    apply_extra(data, meta, wu_lex=wu_lex, yahwe_syls=yahwe_syls, pure_t1_map=pure_t1_map)
    fw_rows, fw_tagged = apply_function_words(data, pure_t1_map=pure_t1_map)
    lex_tagged = apply_lexical_variants(data, meta, pure_t1_map=pure_t1_map)
    all_tagged = dict(fw_tagged)
    all_tagged.update(lex_tagged)
    normalize_weights(data)
    merge_variant_entries(data, meta)
    apply_reading_overrides(data, applied=applied_overrides, warn_missing=True)
    clean_and_normalize_corpus(data, meta, essay, word_domains)
    dual_added = expand_dual_aeq_single_chars(data)
    if dual_added:
        log(f"[unmerge] expanded {dual_added} dual -aeq single-char entries")
    enforce_minimum_reading_weights(data)

    t2s, invariant = load_t2s()
    t2s_max = max(len(k) for k in t2s)
    normalized_fw_targets = normalize_wu_orthography_entries(data, meta, essay, wu_forms, fw_tagged, word_domains)
    merge_simplified_duplicates(data, meta, t2s, invariant, t2s_max, all_tagged, essay=essay)
    if not oss_mode:
        export_siaukasan_dict(data, t2s, invariant, t2s_max)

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
            tag_info = all_tagged.get((word, key))
            tag = tag_info[0] if tag_info else None
            if tag is None and is_locative_laon_entry(word, idx, tag, dom):
                tag = "{laon_loc}"
            elif tag is None and is_fw_phrase_entry(word, idx, tag, dom, e["source"], normalized_fw_targets):
                tag = "{fw_phrase}"
            sc = score(word, e["weight"], e["source"], essay, meta, wu_forms, domain_freqs)
            if tag_info and tag.startswith("{"):
                if tag == "{leq}" and word == "了":
                    # 語助詞「了 (leh/leq)」錨定於 {leq/laq} 首選 (14500) 之下、生僻字 (8354) 之上，保證單打絕不搶 {leq/laq} 首位
                    sc = 12900
                else:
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
    # 讓實詞異寫組（fw_tag 以 [...] 開頭）共用該組最高分 group_max 作為錨點，同組生僻本字異寫不被語料詞頻壓死
    lex_group_max = {}
    for row in best.values():
        tg = row[11]
        if tg and tg.startswith("["):
            lex_group_max[tg] = max(lex_group_max.get(tg, -999999), row[4])
    for tk, row in best.items():
        tg = row[11]
        if tg and tg.startswith("["):
            info = lex_tagged.get(tk)
            rank_idx = info[1] if info else 1
            floor = lex_group_max[tg] - rank_idx * 300
            if row[4] < floor:
                row[4] = floor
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

    # 普通話（含專業領域詞庫包、海派滬語實詞雙軌導入，附帶 domain 標籤供開啟領域時啟用）
    mrows = []
    wu_by_mandarin = {}
    for tag, mw, wu in wu_lex:
        if wu:
            wu_by_mandarin.setdefault(normalize_variants(mw), normalize_variants(wu[0]))
    for wu_ch in MH.EXTRA_WU_SINGLE_CHARS:
        wu_by_mandarin.setdefault(wu_ch, wu_ch)
    domain_freqs_norm = {}
    for w, freq in domain_freqs.items():
        nw = normalize_variants(w)
        domain_freqs_norm[nw] = max(domain_freqs_norm.get(nw, 0), freq)
    pinyin_syllables = set()
    seen_mandarin = set()
    high_score_wu_chars = [
        r[0] for r in rows
        if len(r[0]) == 1 and r[5] in ("extra", "manual", "fw", "zaonhe") and (r[4] >= 8500 or r[11] is not None)
    ]
    md_items, md_ctx = load_mandarin(
        essay,
        word_domains=word_domains,
        wu_data=data,
        extra_single_chars=high_score_wu_chars,
        t2s=t2s,
        invariant=invariant,
        t2s_max=t2s_max,
    )
    standard_mandarin_texts = set()
    for text, py, sc, dom, explicit_simp in md_items:
        text = normalize_variants(text)
        if (text, py) in seen_mandarin:
            continue
        seen_mandarin.add((text, py))
        if dom is None:
            standard_mandarin_texts.add(text)
        syls = py.split()
        pinyin_syllables.update(syls)
        if dom:
            dom_f = max(essay.get(text, 0), min(domain_freqs_norm.get(text, 1000), 2500))
            sc = int(round((math.log(1.0 + dom_f) - 0.4) * 1000))
        msimp = explicit_simp if explicit_simp is not None else to_simplified(text, t2s, invariant, t2s_max)
        mrows.append((text, None if msimp == text else msimp, py,
                      "".join(s[0] for s in syls), sc, wu_by_mandarin.get(text), dom))

    # F7 海派滬語特色詞導入（嚴格克制，僅收真正海派／滬語特色詞，絕不為普通話日常詞製造滬普諧音侵佔打字體驗）
    extra_lex_words = set()
    for r_ex in read_tsv(os.path.join(EXTRA, "lexicon.tsv")):
        wt = normalize_variants((r_ex.get("text") or "").strip())
        if 2 <= len(wt) <= 4:
            extra_lex_words.add(wt)
    lex_var_groups = collections.defaultdict(list)
    lex_var_words = set()
    for r_lv in read_tsv(os.path.join(EXTRA, "lexical_variants.tsv")):
        tg = normalize_variants((r_lv.get("tag") or "").strip())
        if not (tg.startswith("[") and tg.endswith("]")):
            continue
        for v_item in (r_lv.get("variants") or "").split("|"):
            vw = normalize_variants(v_item.split("=", 1)[0].strip())
            if 2 <= len(vw) <= 4:
                lex_var_words.add(vw)
                lex_var_groups[tg].append(vw)

    # 收集所有地道滬語目標詞（suggestions.tsv + WU_LEX 目標詞、lexical_variants.tsv、lexicon.tsv 滬語實詞）
    def expand_wu_placeholder_forms(w):
        w = normalize_variants(w)
        if "{" not in w:
            return [w]
        choices = [
            ("{veq}", ["弗", "勿"]),
            ("{geq}", ["箇", "搿"]),
            ("{e}", ["埃", "哀"]),
            ("{taeq}", ["𡍲", "搭"]),
            ("{laon}", ["丄", "浪"]),
            ("{gheq}（量詞）", ["個"]),
            ("{gha li}", ["何裏", "阿里"]),
        ]
        forms = [w]
        for pat, reps in choices:
            if any(pat in f for f in forms):
                nxt = []
                for f in forms:
                    if pat in f:
                        for rep in reps:
                            nxt.append(f.replace(pat, rep))
                    else:
                        nxt.append(f)
                forms = nxt
        return [f for f in forms if "{" not in f and "}" not in f]

    wu_idiom_targets = set()
    for _tag, mw, wu_forms in wu_lex:
        for wf in wu_forms:
            if wf != mw:
                for ef in expand_wu_placeholder_forms(wf):
                    if 2 <= len(ef) <= 5:
                        wu_idiom_targets.add(ef)
    sug_extra_path = os.path.join(EXTRA, "suggestions.tsv")
    if os.path.exists(sug_extra_path):
        for r_s in read_tsv(sug_extra_path):
            trig_s = normalize_variants((r_s.get("trigger") or "").strip())
            txt_s = (r_s.get("text") or "").strip()
            for ef in expand_wu_placeholder_forms(txt_s):
                if ef != trig_s and 2 <= len(ef) <= 5:
                    wu_idiom_targets.add(ef)

    fw_words = {w for (w, _k) in fw_tagged}
    fw_words.update(r[0] for r in rows if r[11] and r[11].startswith("{"))
    wu_entry_texts = set()
    specialty_candidates = {}  # text -> [best_wu_score, [(wu_rdg, rdg_weight), ...], fw_tag]
    for r in rows:
        txt, _simp, wu_rdg, rdg_w, wu_sc, r_src, _gloss, _ini, _fk, scnt, _yp, fw_tag, r_dom = r
        if not (2 <= len(txt) <= 5) or r_dom is not None:
            continue
        if is_broken_corpus_ngram(txt, essay) or is_broken_essay_phrase(txt):
            continue
        if r_src in ("extra", "manual", "zaonhe", "fw"):
            wu_entry_texts.add(txt)
        if txt in MH.CURATED_HAIPAI_SPECIALTY_READINGS:
            continue
        is_target_or_var = (txt in wu_idiom_targets) or (txt in lex_var_words)
        if not is_target_or_var and (txt in fw_words or (fw_tag and fw_tag.startswith("{"))):
            continue
        has_wu_char = any(ch in MH.WU_CHARACTERISTIC_CHARS for ch in txt)
        # 若為標準普通話高頻日常詞且非滬語推薦目標詞／異寫詞／特色字詞（如 今天/問題/大家/先生/時代），絕不另造滬普諧音
        if txt in standard_mandarin_texts and not is_target_or_var and not has_wu_char:
            continue
        is_specialty = (
            is_target_or_var
            or (has_wu_char and r_src in ("extra", "manual", "zaonhe") and len(txt) <= 4)
            or (txt in extra_lex_words and essay.get(txt, 0) < 2000)
        )
        if not is_specialty:
            continue
        rec = specialty_candidates.get(txt)
        if rec is None:
            specialty_candidates[txt] = [wu_sc, [(wu_rdg, rdg_w)], fw_tag]
        else:
            rec[0] = max(rec[0], wu_sc)
            if all(existing_r != wu_rdg for existing_r, _ in rec[1]):
                rec[1].append((wu_rdg, rdg_w))
            if fw_tag and not rec[2]:
                rec[2] = fw_tag

    # 為已存在於 standard mandarin 表的滬語同形詞回填 wu_text
    for idx_m, mrow in enumerate(mrows):
        if mrow[0] in wu_entry_texts and mrow[5] is None:
            mrows[idx_m] = (mrow[0], mrow[1], mrow[2], mrow[3], mrow[4], mrow[0], mrow[6])

    luna_chars = md_ctx["luna_chars"]
    top_reading = md_ctx["top_reading"]
    valid_pinyin = md_ctx["valid_pinyin"]

    haipai_added = 0
    # 1. 明確精選海派與基礎滬語詞（含字面普通話讀音與自然滬普近似音）
    for raw_txt, py_list in MH.CURATED_HAIPAI_SPECIALTY_READINGS.items():
        txt = normalize_variants(raw_txt)
        msimp = to_simplified(txt, t2s, invariant, t2s_max)
        simp_col = None if msimp == txt else msimp
        for py, sc in py_list:
            if not all(s in valid_pinyin for s in py.split()):
                continue
            if (txt, py) in seen_mandarin:
                for idx_m, mrow in enumerate(mrows):
                    if mrow[0] == txt and mrow[2] == py and mrow[6] is None:
                        mrows[idx_m] = (mrow[0], mrow[1], mrow[2], mrow[3], max(mrow[4], sc), txt, None)
                continue
            seen_mandarin.add((txt, py))
            syls = py.split()
            pinyin_syllables.update(syls)
            mrows.append((txt, simp_col, py, "".join(s[0] for s in syls), sc, txt, None))
            haipai_added += 1

    # 2. 其餘滬語地道基礎詞與特色詞：同時補入規範字面普通話讀音（6000..6500）與至多 2 組自然滬普近似音（5750..6250），
    #    分數溫和低於日常高頻普通話首選（如 是的 11500、無事 8400），確保不搶日常首選但必定出現在候選欄
    variant_group_mandarin = collections.defaultdict(list)
    for tg, members in lex_var_groups.items():
        for mw in members:
            rec = specialty_candidates.get(mw)
            if not rec:
                continue
            for wr, _ in sorted(rec[1], key=lambda x: -x[1])[:1]:
                hanzi_py = MH.disambiguate_mandarin_for_wu_word(mw, wr, luna_chars, top_reading, W.index_syllable)
                if hanzi_py and all(s in valid_pinyin for s in hanzi_py.split()):
                    if hanzi_py not in variant_group_mandarin[tg]:
                        variant_group_mandarin[tg].append(hanzi_py)

    for txt, (wu_sc, rdgs, fw_tag) in specialty_candidates.items():
        hanzi_sc = min(6500, max(5950, wu_sc - 5000))
        haipai_sc = min(6250, max(5700, hanzi_sc - 250))
        msimp = to_simplified(txt, t2s, invariant, t2s_max)
        simp_col = None if msimp == txt else msimp
        readings_to_emit = []
        top_wr = sorted(rdgs, key=lambda x: -x[1])[0][0]
        hpy = MH.disambiguate_mandarin_for_wu_word(txt, top_wr, luna_chars, top_reading, W.index_syllable)
        if hpy and all(s in valid_pinyin for s in hpy.split()):
            readings_to_emit.append((hpy, hanzi_sc))
        if (txt in wu_idiom_targets or txt in lex_var_words or txt in extra_lex_words) and len(txt) <= 4:
            for idx_hp, hp_py in enumerate(MH.wu_word_to_haipai_mandarin(top_wr, valid_pinyin, W.index_syllable, max_variants=2)):
                if all(s in valid_pinyin for s in hp_py.split()):
                    readings_to_emit.append((hp_py, haipai_sc - idx_hp * 200))
        if fw_tag and fw_tag.startswith("["):
            for shared_py in variant_group_mandarin.get(fw_tag, ()):
                readings_to_emit.append((shared_py, hanzi_sc - 100))
        for py, sc in readings_to_emit:
            if (txt, py) in seen_mandarin:
                for idx_m, mrow in enumerate(mrows):
                    if mrow[0] == txt and mrow[2] == py and mrow[6] is None and mrow[4] < sc:
                        mrows[idx_m] = (mrow[0], mrow[1], mrow[2], mrow[3], sc, txt, None)
                continue
            seen_mandarin.add((txt, py))
            syls = py.split()
            pinyin_syllables.update(syls)
            mrows.append((txt, simp_col, py, "".join(s[0] for s in syls), sc, txt, None))
            haipai_added += 1

    log(f"[haipai] imported {len(MH.CURATED_HAIPAI_SPECIALTY_READINGS) + len(specialty_candidates)} specialty Wu words -> +{haipai_added} mandarin rows")
    mandarin_cols = {r[1] for r in db.execute("PRAGMA table_info(mandarin)")}
    if "wu_text" in mandarin_cols:
        db.executemany("INSERT INTO mandarin(text, simp, pinyin, initials, score, wu_text, domain) VALUES (?,?,?,?,?,?,?)", mrows)
    else:
        db.executemany(
            "INSERT INTO mandarin(text, simp, pinyin, initials, score, domain) VALUES (?,?,?,?,?,?)",
            [(r[0], r[1], r[2], r[3], r[4], r[6]) for r in mrows],
        )
    db.executemany("INSERT INTO pinyin_syllable(text) VALUES (?)", [(x,) for x in sorted(pinyin_syllables)])

    if db.execute("SELECT 1 FROM sqlite_master WHERE type='table' AND name='english'").fetchone():
        english_rows = MH.load_english_rows(SRC)
        db.executemany("INSERT INTO english(key, text, rank, t9_key) VALUES (?,?,?,?)", english_rows)
        log(f"[english] {len(english_rows)} rows")

    # 地道推薦：WU_LEX（普通話詞 → 滬語首選 + 備選）＋ extra/suggestions.tsv（開源版 --oss 不寫入推薦表）
    srows = []
    sug_path = os.path.join(EXTRA, "suggestions.tsv")
    has_suggestion_table = db.execute("SELECT 1 FROM sqlite_master WHERE type='table' AND name='suggestion'").fetchone() is not None
    if not oss_mode and has_suggestion_table and os.path.exists(sug_path):
        # 手工表優先：同一 trigger 在 suggestions.tsv 有條目時，WU_LEX 的同 trigger 條目排在其後
        extra_rows = read_tsv(sug_path)
        extra_triggers = {r["trigger"] for r in extra_rows}
        N = normalize_variants
        extra_triggers = {N(t) for t in extra_triggers}
        non_rhotic_er_nouns = {"嬰兒", "女兒", "孤兒", "兒童", "兒子", "幼兒", "胎兒", "新生兒", "健兒", "寵兒", "混血兒"}
        def is_rhotic_trigger(t):
            return len(t) >= 2 and t.endswith("兒") and t not in non_rhotic_er_nouns

        for r in extra_rows:
            trig_norm = N(r["trigger"])
            if is_rhotic_trigger(trig_norm):
                continue
            srows.append((trig_norm, N(r["text"]), r.get("reason") or None, int(r.get("rank") or 0), "extra",
                          N((r.get("context") or "").strip())))
        for tag, mw, wu in wu_lex:
            mw_norm = N(mw)
            if is_rhotic_trigger(mw_norm):
                continue
            for rank, form in enumerate(wu):
                if form != mw:
                    srows.append((mw_norm, N(form), "滬語" if rank == 0 else "備選",
                                  rank + (100 if mw_norm in extra_triggers else 0), "wu_lex", ""))
        db.executemany("INSERT OR IGNORE INTO suggestion(trigger, text, reason, rank, source, context) VALUES (?,?,?,?,?,?)", srows)
    log(f"[suggestion] {len(srows)} rows, mandarin {len(mrows)} rows")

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
    pack_version = 3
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
