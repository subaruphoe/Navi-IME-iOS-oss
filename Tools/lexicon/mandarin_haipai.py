"""F6 / F7 / F9 輔助模組：日常普通話多音字消歧、海派滬語實詞雙軌導入與輕量英語詞表載入。"""
from __future__ import annotations

import itertools
import os
import re

# luna_pinyin 中未標記權重或 100% 並列之高頻多音單字首選現代通用讀音
MANDARIN_CHAR_PREFERRED = {
    # 原專業領域用字
    "佗": "tuo", "匏": "pao", "吲": "yin", "呋": "fu", "啉": "lin", "嘌": "piao",
    "宓": "mi", "峴": "xian", "崢": "zheng", "巰": "qiu", "巽": "xun", "廄": "jiu",
    "披": "pi", "撞": "zhuang", "擷": "xie", "攜": "xie", "攣": "luan", "晟": "sheng",
    "朊": "ruan", "柵": "zha", "氯": "lv", "汀": "ting", "溴": "xiu", "燾": "tao",
    "爻": "yao", "皰": "pao", "睽": "kui", "祕": "mi", "禺": "yu", "筠": "jun",
    "箴": "zhen", "簿": "bu", "羥": "qiang", "肋": "lei", "胍": "gua", "膦": "lin",
    "裴": "pei", "觽": "xi", "躍": "yue", "遜": "xun", "鈐": "qian", "鉉": "xuan",
    "阜": "fu", "隅": "yu", "韜": "tao", "驍": "xiao",
    # F6 日常高頻 100% 並列／多音字修正
    "圳": "zhen", "垃": "la", "圾": "ji", "癌": "ai", "驟": "zhou", "酵": "jiao",
    "械": "xie", "誰": "shei", "軸": "zhou", "揭": "jie", "幀": "zhen", "塑": "su",
    "攪": "jiao", "液": "ye", "聘": "pin", "剋": "ke", "拎": "lin", "嗯": "en",
    "嫩": "nen", "榜": "bang", "馨": "xin", "牠": "ta", "陷": "xian", "弦": "xian",
    "崖": "ya", "勺": "shao", "泄": "xie", "乾": "gan", "仔": "zi", "粘": "zhan",
    "曝": "pu", "藉": "jie", "顫": "chan", "澄": "cheng", "麼": "me", "嫑": "biao",
    "角": "jiao", "著": "zhe", "個": "ge", "个": "ge", "㑚": "na", "𡍲": "ta",
    "𠲎": "ba", "𡢿": "nong",
}

# 高頻日常多音詞明確覆蓋（Stage 1）：(詞條) -> [(拼音, 百分比權重), ...]
MANDARIN_POLYPHONE_WORDS: dict[str, list[tuple[str, float]]] = {
    "什麼": [("shen me", 100.0), ("she me", 35.0)],
    "睡覺": [("shui jiao", 100.0)],
    "睡著": [("shui zhao", 100.0)],
    "長大": [("zhang da", 100.0)],
    "成長": [("cheng zhang", 100.0)],
    "部長": [("bu zhang", 100.0)],
    "局長": [("ju zhang", 100.0)],
    "市長": [("shi zhang", 100.0)],
    "校長": [("xiao zhang", 100.0)],
    "社長": [("she zhang", 100.0)],
    "家長": [("jia zhang", 100.0)],
    "院長": [("yuan zhang", 100.0)],
    "隊長": [("dui zhang", 100.0)],
    "船長": [("chuan zhang", 100.0)],
    "長輩": [("zhang bei", 100.0)],
    "行業": [("hang ye", 100.0)],
    "銀行": [("yin hang", 100.0)],
    "同行": [("tong hang", 100.0)],
    "內行": [("nei hang", 100.0)],
    "外行": [("wai hang", 100.0)],
    "各行": [("ge hang", 100.0)],
    "在行": [("zai hang", 100.0)],
    "差頭": [("chai tou", 100.0), ("cha tou", 60.0)],
    "出差": [("chu chai", 100.0)],
    "差事": [("chai shi", 100.0)],
    "差遣": [("chai qian", 100.0)],
    "角色": [("jue se", 100.0)],
    "主角": [("zhu jue", 100.0)],
    "配角": [("pei jue", 100.0)],
    "角逐": [("jue zhu", 100.0)],
    "子彈": [("zi dan", 100.0)],
    "導彈": [("dao dan", 100.0)],
    "炸彈": [("zha dan", 100.0)],
    "核彈": [("he dan", 100.0)],
    "手榴彈": [("shou liu dan", 100.0)],
    "彈簧": [("tan huang", 100.0)],
    "反彈": [("fan tan", 100.0)],
    "彈琴": [("tan qin", 100.0)],
    "彈奏": [("tan zou", 100.0)],
    "成都": [("cheng du", 100.0)],
    "首都": [("shou du", 100.0)],
    "都市": [("du shi", 100.0)],
    "大都市": [("da du shi", 100.0)],
    "重慶": [("chong qing", 100.0)],
    "重複": [("chong fu", 100.0)],
    "重新": [("chong xin", 100.0)],
    "重建": [("chong jian", 100.0)],
    "重逢": [("chong feng", 100.0)],
    "重疊": [("chong die", 100.0)],
    "重要": [("zhong yao", 100.0)],
    "重量": [("zhong liang", 100.0)],
    "嚴重": [("yan zhong", 100.0)],
    "重視": [("zhong shi", 100.0)],
    "調整": [("tiao zheng", 100.0)],
    "協調": [("xie tiao", 100.0)],
    "空調": [("kong tiao", 100.0)],
    "調皮": [("tiao pi", 100.0)],
    "調味": [("tiao wei", 100.0)],
    "低調": [("di diao", 100.0)],
    "高調": [("gao diao", 100.0)],
    "調查": [("diao cha", 100.0)],
    "調動": [("diao dong", 100.0)],
    "朝陽": [("zhao yang", 100.0)],
    "朝氣": [("zhao qi", 100.0)],
    "朝鮮": [("chao xian", 100.0)],
    "朝代": [("chao dai", 100.0)],
    "便宜": [("pian yi", 100.0), ("bian yi", 40.0)],
    "關卡": [("guan qia", 100.0)],
    "卡車": [("ka che", 100.0)],
    "了解": [("liao jie", 100.0)],
    "瞭解": [("liao jie", 100.0)],
    "不了解": [("bu liao jie", 100.0)],
    "了結": [("liao jie", 100.0)],
    "了不起": [("liao bu qi", 100.0)],
    "了不得": [("liao bu de", 100.0)],
    "音樂": [("yin yue", 100.0)],
    "樂器": [("yue qi", 100.0)],
    "樂隊": [("yue dui", 100.0)],
    "交響樂": [("jiao xiang yue", 100.0)],
    "快樂": [("kuai le", 100.0)],
    "樂觀": [("le guan", 100.0)],
    "樂趣": [("le qu", 100.0)],
    "可樂": [("ke le", 100.0)],
    "學校": [("xue xiao", 100.0)],
    "校園": [("xiao yuan", 100.0)],
    "校對": [("jiao dui", 100.0)],
    "校正": [("jiao zheng", 100.0)],
    "覺得": [("jue de", 100.0)],
    "發覺": [("fa jue", 100.0)],
    "覺悟": [("jue wu", 100.0)],
    "感覺": [("gan jue", 100.0)],
    "視覺": [("shi jue", 100.0)],
    "聽覺": [("ting jue", 100.0)],
    "人參": [("ren shen", 100.0)],
    "參加": [("can jia", 100.0)],
    "參與": [("can yu", 100.0)],
    "參考": [("can kao", 100.0)],
    "看著": [("kan zhe", 100.0)],
    "拿著": [("na zhe", 100.0)],
    "想著": [("xiang zhe", 100.0)],
    "笑著": [("xiao zhe", 100.0)],
    "走著": [("zou zhe", 100.0)],
    "坐著": [("zuo zhe", 100.0)],
    "等著": [("deng zhe", 100.0)],
    "著急": [("zhao ji", 100.0)],
    "著名": [("zhu ming", 100.0)],
    "乾脆": [("gan cui", 100.0)],
    "乾淨": [("gan jing", 100.0)],
    "乾燥": [("gan zao", 100.0)],
    "餅乾": [("bing gan", 100.0)],
    "乾杯": [("gan bei", 100.0)],
    "乾爹": [("gan die", 100.0)],
    "大夫": [("dai fu", 100.0)],
    "好啊": [("hao a", 100.0)],
    "妻子": [("qi zi", 100.0)],
    "會計": [("kuai ji", 100.0)],
    "處理": [("chu li", 100.0)],
    "到處": [("dao chu", 100.0)],
    "相處": [("xiang chu", 100.0)],
    "處罰": [("chu fa", 100.0)],
    "好處": [("hao chu", 100.0)],
    "難處": [("nan chu", 100.0)],
    "秘書": [("mi shu", 100.0)],
    "秘訣": [("mi jue", 100.0)],
    "秘密": [("mi mi", 100.0)],
    "神秘": [("shen mi", 100.0)],
    "說服": [("shuo fu", 100.0)],
    "下載": [("xia zai", 100.0)],
    "記載": [("ji zai", 100.0)],
    "模型": [("mo xing", 100.0)],
    "模糊": [("mo hu", 100.0)],
    "模仿": [("mo fang", 100.0)],
    "模樣": [("mu yang", 100.0)],
    "一模一樣": [("yi mu yi yang", 100.0)],
    "幾乎": [("ji hu", 100.0)],
    "茶几": [("cha ji", 100.0)],
    "發卡": [("fa qia", 100.0)],
    "髮夾": [("fa jia", 100.0)],
    "盡量": [("jin liang", 100.0)],
    "儘量": [("jin liang", 100.0)],
    "儘管": [("jin guan", 100.0)],
    "提供": [("ti gong", 100.0)],
    "供養": [("gong yang", 100.0)],
    "供應": [("gong ying", 100.0)],
    "露面": [("lou mian", 100.0)],
    "露出": [("lu chu", 100.0)],
    "暴露": [("bao lu", 100.0)],
    "血壓": [("xue ya", 100.0)],
    "流血": [("liu xue", 100.0)],
    "鮮血": [("xian xue", 100.0)],
    "骨頭": [("gu tou", 100.0)],
    "給與": [("ji yu", 100.0)],
    "給予": [("ji yu", 100.0)],
    "發給": [("fa gei", 100.0)],
    "送給": [("song gei", 100.0)],
    "交給": [("jiao gei", 100.0)],
    "借給": [("jie gei", 100.0)],
    "還給": [("huan gei", 100.0)],
    "留給": [("liu gei", 100.0)],
    "帶給": [("dai gei", 100.0)],
    "賣給": [("mai gei", 100.0)],
    "嫁給": [("jia gei", 100.0)],
    "輸給": [("shu gei", 100.0)],
    "傳給": [("chuan gei", 100.0)],
    "讓給": [("rang gei", 100.0)],
}

# 確保即使 essay 缺詞也保留的高頻詞條代理頻次
MANDARIN_ESSAY_PROXIES: dict[str, int] = {
    "了解": 28000,
    "差頭": 12000,
    "个": 12000,
    "㑚": 8000,
    "𡍲": 8000,
    "𠲎": 7000,
    "嫑": 7000,
    "𡢿": 200,
}

# 補充吳語核心單字之規範漢語拼音與常用滬普近似音（僅納入有效標準漢語拼音音節，絕不污染 pinyin_syllable）
EXTRA_WU_SINGLE_CHARS: dict[str, list[tuple[str, float]]] = {
    "个": [("ge", 100.0)],
    "㑚": [("na", 100.0), ("nuo", 40.0)],
    "𡍲": [("ta", 100.0), ("da", 40.0)],
    "𠲎": [("ba", 100.0), ("fa", 40.0), ("wa", 40.0)],
    "嫑": [("biao", 100.0), ("bao", 40.0)],
    "覅": [("fiao", 90.0), ("biao", 80.0)],
    "朆": [("fen", 90.0), ("feng", 50.0)],
    "𡢿": [("nong", 100.0)],
    "儂": [("nong", 100.0)],
    "啥": [("sha", 100.0), ("sa", 75.0)],
}

# Stage 2: 跨方言（吳語讀音 → 普通話拼音）無歧義多音消歧對照
WU_TO_MANDARIN_DISAMBIG: dict[tuple[str, str], str] = {
    ("行", "ghaon"): "hang", ("行", "ghan"): "hang", ("行", "yin"): "xing",
    ("長", "tsan"): "zhang", ("長", "zan"): "chang",
    ("覺", "kau"): "jiao", ("覺", "cioq"): "jue", ("覺", "ciuq"): "jue", ("覺", "koq"): "jue",
    ("樂", "yaq"): "yue", ("樂", "loq"): "le",
    ("校", "yau"): "xiao", ("校", "kau"): "jiao",
    ("朝", "tsau"): "zhao", ("朝", "zau"): "chao",
    ("參", "tshoe"): "can", ("參", "sen"): "shen",
    ("乾", "koe"): "gan", ("乾", "jie"): "qian",
    ("彈", "dae"): "dan", ("彈", "thae"): "tan",
    ("軋", "gaeq"): "ga", ("軋", "tsaq"): "zha", ("軋", "yaq"): "ya",
    ("差", "tsha"): "chai", ("差", "tsho"): "cha",
    ("降", "kaon"): "jiang", ("降", "ghaon"): "xiang",
    ("藏", "zaon"): "cang",
    ("數", "su"): "shu", ("數", "soq"): "shuo",
    ("切", "tshiq"): "qie",
    ("落", "loq"): "luo", ("落", "laq"): "la",
    ("省", "san"): "sheng", ("省", "sin"): "xing",
    ("傳", "zoe"): "chuan", ("傳", "dzoe"): "zhuan",
    ("宿", "soq"): "su", ("宿", "sieu"): "xiu",
    ("奇", "ji"): "qi", ("奇", "ci"): "ji",
    ("處", "tshyu"): "chu",
    ("着", "zaq"): "zhao", ("着", "tsaq"): "zhe",
    ("著", "zaq"): "zhao", ("著", "tsaq"): "zhe",
}

WU_CHARACTERISTIC_CHARS = set("儂啥睏汏囥覅嘸衖癟戇殟囡囝鈿軋䢢䶕")

# 精選海派／滬語基礎詞條：同時收錄規範普通話字面音＋去捲舌、全濁歸不送氣塞音／塞擦音（b/d/g/j/z）之正宗滬普讀音
CURATED_HAIPAI_SPECIALTY_READINGS: dict[str, list[tuple[str, int]]] = {
    "殟塞": [("wo se", 7800), ("wu se", 6600)],
    "軋鬧猛": [("ga nao meng", 7600), ("ga nao mang", 7000)],
    "白相": [("bai xiang", 7400), ("ba xiang", 7000), ("bo xiang", 6700)],
    "小囝": [("xiao nan", 7450)],
    "小囡": [("xiao nan", 7350), ("xiao nuan", 6400)],
    "弄堂": [("nong tang", 8200), ("long dang", 7600)],
    "衖堂": [("nong tang", 6600), ("long dang", 6400)],
    "差頭": [("chai tou", 7600), ("ca dou", 7200), ("cai dou", 6800)],
    "老克勒": [("lao ke le", 7400)],
    "拎不清": [("lin bu qing", 7400)],
    "拎得清": [("lin de qing", 7200)],
    "搗漿糊": [("dao jiang hu", 7200)],
    "癟三": [("bie san", 7200), ("bi san", 6700)],
    "十三點": [("shi san dian", 7000), ("ze san di", 7000), ("se san di", 6700)],
    "結棍": [("jie gun", 7000), ("ji gun", 6700)],
    "篤定": [("du ding", 6900)],
    "嘸沒": [("wu mei", 6800), ("mu me", 6500), ("mo mo", 6200)],
    "儂好": [("nong hao", 7400)],
    "謝謝儂": [("xie xie nong", 7200), ("jia jia nong", 6600)],
    "物事": [("me si", 7600), ("wu shi", 8600)],
    "辰光": [("chen guang", 7800), ("zen guang", 7600)],
    "事體": [("shi ti", 7800), ("zi ti", 7400), ("si ti", 7200)],
    "銅鈿": [("tong dian", 7600), ("dong di", 7600), ("dong dian", 6800)],
    "衣裳": [("yi shang", 7600), ("yi zang", 7000), ("yi sang", 6800)],
    "屋裏": [("wu li", 7800), ("wo li", 7000)],
    "屋裏向": [("wu li xiang", 7200), ("wo li xiang", 6800)],
    "曉得": [("xiao de", 7600)],
    "歡喜": [("huan xi", 7600)],
    "認得": [("ren de", 6800), ("nin de", 6600), ("ning de", 6400)],
    "今朝": [("jin zhao", 6700), ("jin zao", 6700)],
    "明朝": [("ming zhao", 6700), ("ming zao", 6700)],
    "夜裏": [("ye li", 6700), ("ya li", 6500)],
    "夜裏向": [("ye li xiang", 6700), ("ya li xiang", 6500)],
    "夜快頭": [("ye kuai tou", 6700), ("ya kua dou", 6600), ("ya kuai dou", 6500)],
    "適意": [("shi yi", 6600), ("se yi", 6800)],
    "光火": [("guang huo", 6700), ("guang hu", 6400)],
    "齷齪": [("wo chuo", 7000), ("o cu", 6700), ("wu cuo", 6600)],
    "邋遢": [("la ta", 7000)],
    "推板": [("tui ban", 7000), ("tei ban", 6700), ("tai ban", 6500)],
    "蹩腳": [("bie jiao", 7000), ("bi jia", 6700)],
    "冊那": [("ca na", 7200), ("ce na", 7000)],
    "老卵": [("lao luan", 7000)],
    "哪能": [("na neng", 7200)],
    "幾化": [("ji hua", 6800), ("ji huo", 6600)],
    "爲啥": [("wei sha", 7400), ("wei sa", 7000)],
    "做啥": [("zuo sha", 7200), ("zu sa", 7000), ("zuo sa", 6800)],
    "啥人": [("sha ren", 7000), ("sa nin", 7000), ("sa ning", 6700)],
    "啥物事": [("sha wu shi", 6600), ("sa me si", 7200)],
    "啥辰光": [("sha chen guang", 6600), ("sa zen guang", 7000)],
    "扗許": [("la hai", 6700), ("le hai", 6700)],
    "勒海": [("le hai", 7000), ("la hai", 6800)],
    "箇個": [("ge ge", 6500)],
    "搿個": [("ge ge", 6700)],
    "毛估估": [("mao gu gu", 7000)],
    "觸霉頭": [("chu mei tou", 7000), ("cu mei dou", 7000), ("cuo mei dou", 6600)],
    "出洋相": [("chu yang xiang", 7000), ("ce yang xiang", 6800)],
    "難爲情": [("nan wei qing", 7000), ("nan wei jing", 7400), ("ne wei jing", 6600)],
    "軋山河": [("ga shan he", 7200), ("ga san hu", 7000)],
    "嘎山胡": [("ga shan hu", 7200), ("ga san hu", 7000)],
    "番斯": [("fan si", 7000)],
    "洋傘": [("yang san", 6700)],
    "洋火": [("yang huo", 6700), ("yang hu", 6400)],
    "面孔": [("mian kong", 6800), ("mi kong", 6500)],
    "腳骨": [("jiao gu", 6700), ("jia gu", 6500)],
    "手骨": [("shou gu", 6600), ("sou gu", 6500)],
    "汏浴": [("da yu", 7000), ("da yo", 6400)],
    "揩面": [("kai mian", 6800), ("ka mi", 6700), ("kai mi", 6500)],
    "睏覺": [("kun jiao", 7000), ("kun gao", 6700)],
}

# OpenCC STCharacters 中偏古康熙字形覆寫為現代通用繁體普通話正字（對齊 suggestion 表觸發詞如「吃飯」「剛才」「起床」）
MODERN_MANDARIN_S2T_CHAR_OVERRIDES: dict[str, str] = {
    "吃": "吃",
    "才": "才",
    "升": "升",
    "床": "床",
    "湿": "濕",
    "群": "群",
    "晒": "曬",
    "线": "線",
}


def load_opencc_s2t(opencc_dir: str) -> tuple[dict[str, str], int]:
    """載入 OpenCC 簡轉繁詞表（STCharacters + STPhrases），並修正現代普通話通用繁體字形。"""
    s2t: dict[str, str] = {}
    for fn in ("STCharacters.txt", "STPhrases.txt"):
        p = os.path.join(opencc_dir, fn)
        if not os.path.exists(p):
            continue
        with open(p, encoding="utf-8") as f:
            for line in f:
                if not line or line.startswith("#") or "\t" not in line:
                    continue
                k, v = line.rstrip("\r\n").split("\t", 1)
                s2t[k] = v.split(" ")[0]
    for k, v in MODERN_MANDARIN_S2T_CHAR_OVERRIDES.items():
        s2t[k] = v
    # 同步修正 STPhrases 中帶「喫／纔／昇／牀」之常見短語
    phrase_char_fix = str.maketrans({"喫": "吃", "牀": "床", "羣": "群", "溼": "濕"})
    for k, v in list(s2t.items()):
        if len(k) >= 2:
            s2t[k] = v.translate(phrase_char_fix)
    max_len = max((len(k) for k in s2t), default=1)
    return s2t, max_len


def to_traditional_mandarin(simp_text: str, s2t: dict[str, str], s2t_max: int) -> str:
    """以最長前綴匹配將簡體普通話詞條轉為繁體正字。"""
    if not s2t:
        return simp_text
    out: list[str] = []
    i, n = 0, len(simp_text)
    while i < n:
        for L in range(min(s2t_max, n - i), 0, -1):
            sub = simp_text[i:i + L]
            if sub in s2t:
                out.append(s2t[sub])
                i += L
                break
        else:
            out.append(simp_text[i])
            i += 1
    return "".join(out)


def load_rime_ice_chars(rime_dir: str, valid_pinyin: set[str]) -> list[tuple[str, str, int]]:
    """載入霧凇拼音 8105 字表（單字、拼音、25 億語料字頻）。"""
    path = os.path.join(rime_dir, "rime_ice_8105.dict.yaml")
    if not os.path.exists(path):
        return []
    out: list[tuple[str, str, int]] = []
    past = False
    with open(path, encoding="utf-8") as f:
        for line in f:
            line = line.rstrip("\r\n")
            if not past:
                if line == "...":
                    past = True
                continue
            if not line or line.startswith("#") or "\t" not in line:
                continue
            parts = line.split("\t")
            if len(parts) < 3:
                continue
            ch, py, wt_s = parts[0].strip(), parts[1].strip(), parts[2].strip()
            if len(ch) != 1 or py not in valid_pinyin or not wt_s.isdigit():
                continue
            out.append((ch, py, int(wt_s)))
    return out


def load_rime_ice_words(rime_dir: str, valid_pinyin: set[str]) -> list[tuple[str, str, int]]:
    """載入霧凇拼音基礎詞庫精選集（rime_ice_base.tsv：詞條、拼音、調優權重）。"""
    path = os.path.join(rime_dir, "rime_ice_base.tsv")
    if not os.path.exists(path):
        return []
    out: list[tuple[str, str, int]] = []
    with open(path, encoding="utf-8") as f:
        for line in f:
            if not line or line.startswith("#") or line.startswith("text\t"):
                continue
            parts = line.rstrip("\r\n").split("\t")
            if len(parts) < 3:
                continue
            w, py, wt_s = parts[0].strip(), parts[1].strip(), parts[2].strip()
            if not (2 <= len(w) <= 8) or not wt_s.isdigit():
                continue
            syls = py.split(" ")
            if len(syls) != len(w) or not all(s in valid_pinyin for s in syls):
                continue
            out.append((w, py, int(wt_s)))
    return out

def is_non_retroflex_hupu_syllable(py: str, valid_pinyin: set[str]) -> bool:
    """滬普音節約束：必須為合法漢語拼音音節，且嚴禁出現任何捲舌聲母（zh/ch/sh/r）或兒化韻（er）。"""
    return (
        py in valid_pinyin
        and not py.startswith(("zh", "ch", "sh", "r"))
        and py != "er"
    )


# 滬普音譯單音節高置信對照（吳語學堂索引音節 → 去捲舌、全濁歸不送氣 b/d/g/j/z 之滬普拼音列表）
WU_SYL_HAIPAI_OVERRIDES: dict[str, list[str]] = {
    "ueq": ["wo", "wen"],
    "seq": ["se", "si"],
    "se": ["se", "sai"],
    "gaeq": ["ga"],
    "kaeq": ["ga", "jia"],
    "nau": ["nao"],
    "man": ["mang", "meng"],
    "baq": ["ba", "bo"],
    "sian": ["xiang"],
    "shian": ["xiang"],
    "noe": ["nan", "ne"],
    "lon": ["long", "nong"],
    "daon": ["dang"],
    "don": ["dong"],
    "tsha": ["ca", "cai"],
    "tsho": ["ca", "cuo"],
    "deu": ["dou"],
    "theu": ["tou"],
    "gnin": ["nin", "ning"],
    "non": ["nong"],
    "gheq": ["ge", "e"],
    "meq": ["me", "mo"],
    "zy": ["zi", "si"],
    "sy": ["si"],
    "sa": ["sa"],
    "saq": ["sa", "se"],
    "saeq": ["sa", "se"],
    "khuen": ["kun"],
    "kau": ["gao", "jiao"],
    "tshoq": ["cu", "cuo"],
    "tshaq": ["ca", "ce"],
    "na": ["na"],
    "taeq": ["da"],
    "taq": ["da"],
    "va": ["ba", "wa", "fa"],
    "veq": ["fu", "wu"],
    "viau": ["biao"],
    "pieq": ["bi", "bie"],
    "sae": ["san", "sai"],
    "gha": ["ha", "ga", "xia"],
    "gho": ["hu", "he"],
    "ghu": ["hu", "wu"],
    "ghoq": ["hu", "huo"],
    "gheu": ["hou", "gou"],
    "ghae": ["hai", "xian"],
    "ghoe": ["han", "huan"],
    "ghaon": ["hang"],
    "aon": ["ang"],
    "zaon": ["zang", "sang"],
    "laon": ["lang", "long"],
    "kaon": ["gang", "jiang"],
    "khaon": ["kang", "qiang"],
    "paon": ["bang"],
    "baon": ["bang"],
    "phaon": ["pang"],
    "maon": ["mang"],
    "faon": ["fang"],
    "vaon": ["wang", "fang"],
    "tsaon": ["zang"],
    "tshaon": ["cang"],
    "saon": ["sang"],
    "oe": ["an", "wan"],
    "koe": ["gan", "guan"],
    "khoe": ["kan", "kuan"],
    "goe": ["gan", "guan"],
    "zoe": ["zuan", "zan"],
    "tsoe": ["zuan", "zan"],
    "tshoe": ["cuan", "can"],
    "soe": ["suan", "san"],
    "yoe": ["yuan", "xuan"],
    # 新派 -ie 合流為 -i（如 銅鈿 don die -> dong di、十三點 zeq sae tie -> ze san di、揩面 kha mie -> ka mi）
    "gnie": ["ni", "nian"],
    "cie": ["ji", "jian"],
    "chie": ["qi", "qian"],
    "jie": ["ji", "jian"],
    "shie": ["xi", "xian"],
    "sie": ["xi", "xian"],
    "zie": ["ji", "jian"],
    "tsie": ["ji", "jian"],
    "tshie": ["qi", "qian"],
    "pie": ["bi", "bian"],
    "phie": ["pi", "pian"],
    "bie": ["bi", "bian"],
    "mie": ["mi", "mian"],
    "tie": ["di", "dian"],
    "thie": ["ti", "tian"],
    "die": ["di", "dian"],
    "lie": ["li", "lian"],
    "nie": ["ni", "nian"],
    # 全濁從／邪／群細音 zi-/ji- 尖團合流歸不送氣 j-（如 難爲情 nae we zin -> nan wei jing）
    "zi": ["ji", "xi"],
    "zia": ["jia", "xie"],
    "zian": ["jiang", "xiang"],
    "ziau": ["jiao", "xiao"],
    "zin": ["jing", "jin"],
    "jin": ["jing", "jin"],
    "cin": ["jing", "jin"],
    "chin": ["qing", "qin"],
    "sin": ["xin", "xing"],
    "shin": ["xin", "xing"],
    "zyu": ["ju", "xu"],
    "jyu": ["ju"],
    "cyu": ["ju"],
    "chyu": ["qu"],
    "syu": ["xu"],
    "shyu": ["xu"],
    "gni": ["ni"],
    "nyi": ["ni", "yi"],
    "gniau": ["niao"],
    "niau": ["niao"],
    "gnioq": ["niu", "nu"],
    "yoq": ["yu", "yue"],
    "yaq": ["ya", "yue"],
    "loq": ["luo", "le"],
    "moq": ["mo", "mu"],
    "poq": ["bo", "bu"],
    "boq": ["bo", "bu"],
    "phoq": ["po", "pu"],
    "foq": ["fu"],
    "voq": ["fu", "wu"],
    "toq": ["du", "duo"],
    "thoq": ["tu", "tuo"],
    "doq": ["du", "duo"],
    "zoq": ["zu", "zuo"],
    "tsoq": ["zu", "zuo"],
    "soq": ["su", "suo"],
    "koq": ["gu", "guo"],
    "khoq": ["ku", "kuo"],
    "goq": ["gu", "guo"],
    "oq": ["wo", "wu"],
    "iuq": ["yu", "yue"],
    "cioq": ["ju", "jue"],
    "chioq": ["qu", "que"],
    "jioq": ["ju", "jue"],
    "shioq": ["xu", "xue"],
    "sioq": ["xu", "su"],
    "zioq": ["ju", "xu"],
    "tsioq": ["ju", "zu"],
    "tshioq": ["qu", "cu"],
    "iq": ["yi"],
    "yiq": ["yi"],
    "ciq": ["ji", "jie"],
    "chiq": ["qi", "qie"],
    "jiq": ["ji", "jie"],
    "shiq": ["xi", "xie"],
    "siq": ["xi", "si"],
    "ziq": ["ji", "xi"],
    "tsiq": ["ji", "zi"],
    "tshiq": ["qi", "ci"],
    "piq": ["bi", "bie"],
    "phiq": ["pi", "pie"],
    "biq": ["bi", "bie"],
    "miq": ["mi", "mie"],
    "tiq": ["di", "die"],
    "thiq": ["ti", "tie"],
    "diq": ["di", "die"],
    "liq": ["li", "lie"],
    "gniq": ["ni", "nie"],
    "peq": ["bo", "bu"],
    "pheq": ["po", "pu"],
    "beq": ["bo", "ba"],
    "feq": ["fu", "fa"],
    "teq": ["de"],
    "theq": ["te", "ta"],
    "deq": ["de"],
    "leq": ["le", "la"],
    "neq": ["ne", "na"],
    "keq": ["ge"],
    "kheq": ["ke"],
    "geq": ["ge", "ga"],
    "heq": ["he"],
    "zeq": ["ze", "se"],
    "tseq": ["ze"],
    "tsheq": ["ce"],
    "yeq": ["ye", "yi"],
    "waeq": ["wa", "hua"],
    "uaeq": ["wa", "hua"],
    "kuaeq": ["gua"],
    "khuaeq": ["kua"],
    "guaeq": ["gua"],
    "huaeq": ["hua"],
    "faeq": ["fa"],
    "paeq": ["ba"],
    "phaeq": ["pa"],
    "baeq": ["ba"],
    "maeq": ["ma"],
    "laeq": ["la", "le"],
    "naeq": ["na"],
    "tsaeq": ["za"],
    "tshaeq": ["ca"],
    "zaeq": ["za"],
    "aeq": ["a", "ya"],
    "kaq": ["ga", "ge"],
    "khaq": ["ka", "ke"],
    "gaq": ["ga", "ge"],
    "haq": ["ha", "he"],
    "paq": ["ba", "bo"],
    "phaq": ["pa", "po"],
    "maq": ["ma", "mo"],
    "laq": ["la", "le"],
    "naq": ["na"],
    "tsaq": ["za", "ze"],
    "zaq": ["za", "ze"],
    "aq": ["a"],
    "kuaq": ["gua", "guo"],
    "kueq": ["gu", "guo"],
    "khueq": ["ku", "kuo"],
    "gueq": ["gu", "guo"],
    "hueq": ["hu", "huo"],
    "hoq": ["hu", "huo"],
    "noq": ["nu", "nuo"],
    "ciun": ["jun"],
    "chiun": ["qun"],
    "shiun": ["xun"],
    "jiun": ["jun"],
    "ziun": ["jun", "xun"],
    "tsiun": ["jun", "zun"],
    "gniun": ["nin", "ning"],
    "cioe": ["juan"],
    "chioe": ["quan"],
    "shioe": ["xuan"],
    "jioe": ["juan"],
    "gnioe": ["nian", "nuan"],
    "ciae": ["jie", "jia"],
    "gniae": ["nian"],
    "yae": ["yan", "ye"],
    "ngae": ["ai", "an"],
    "fae": ["fan"],
    "vae": ["wan", "fan"],
    "vau": ["mao", "bao"],
    "vi": ["wei", "fei"],
    "fi": ["fei"],
    "fie": ["fei"],
    "guae": ["guan", "guai"],
    "tsua": ["za", "zuo"],
    "chio": ["qia", "qu"],
    "shio": ["xia", "xu"],
    "ciaeq": ["jia"],
    "chiaeq": ["qia"],
    "shiaeq": ["xia"],
    "gniaeq": ["nie", "ni"],
    "i": ["yi"],
    "ia": ["ya", "ye"],
    "ian": ["yang"],
    "iaon": ["yang"],
    "iaq": ["ya", "ye"],
    "iau": ["yao"],
    "ie": ["yi", "yan"],
    "in": ["yin", "ying"],
    "io": ["yo", "ya"],
    "ioe": ["yuan", "yan"],
    "ion": ["yong"],
    "ioq": ["yu", "yue"],
    "iu": ["yu"],
    "iun": ["yun"],
    "ua": ["wa", "hua"],
    "uan": ["wang", "huang"],
    "uaon": ["wang", "huang"],
    "uaq": ["wa", "hua"],
    "m": ["mu"],
    "n": ["en"],
    "er": ["e", "ni"],
    "jiaq": ["jia", "jue"],
    "ciaq": ["jia", "jiao"],
    "chiaq": ["qia", "que"],
    "shiaq": ["xia", "xue"],
    "ae": ["ai", "an"],
    "kae": ["gan", "gai"],
    "khae": ["kan", "kai"],
    "gae": ["gan", "gai"],
    "hae": ["hai", "han"],
    "pae": ["ban", "bai"],
    "phae": ["pan", "pai"],
    "bae": ["ban", "bai"],
    "mae": ["man", "mai"],
    "tae": ["dan", "dai"],
    "thae": ["tan", "tai"],
    "dae": ["dan", "dai"],
    "lae": ["lan", "lai"],
    "nae": ["nan", "nai"],
    "tsae": ["zan", "zai"],
    "tshae": ["can", "cai"],
    "zae": ["zan", "zai"],
    "uae": ["wan", "wai"],
    "kuae": ["guan", "guai"],
    "khuae": ["kuan", "kuai"],
    "huae": ["huan", "huai"],
    "wae": ["wan", "wai"],
    "ieu": ["you"],
    "yeu": ["you"],
    "cieu": ["jiu"],
    "chieu": ["qiu"],
    "jieu": ["jiu"],
    "shieu": ["xiu"],
    "sieu": ["xiu", "sou"],
    "zieu": ["jiu", "xiu"],
    "tsieu": ["jiu", "zou"],
    "tshieu": ["qiu", "cou"],
    "keu": ["gou"],
    "kheu": ["kou"],
    "geu": ["gou"],
    "heu": ["hou"],
    "peu": ["bu"],
    "pheu": ["pou"],
    "beu": ["bu"],
    "meu": ["mou"],
    "feu": ["fou", "fu"],
    "veu": ["fu", "fou"],
    "teu": ["dou"],
    "leu": ["lou"],
    "neu": ["nou"],
    "tseu": ["zou"],
    "tsheu": ["cou"],
    "zeu": ["zou", "sou"],
    "seu": ["sou"],
    "eu": ["ou"],
}


def wu_syllable_to_haipai_mandarin(
    wu_syl: str,
    valid_pinyin: set[str],
    index_syl_fn,
) -> list[str]:
    """將單個吳語音節映射為正宗滬普拼音音節（至多 2 個）：一律無捲舌音（zh/ch/sh/r/er），且全濁塞音／塞擦音歸不送氣（b/d/g/j/z）。"""
    s = index_syl_fn(wu_syl)
    out: list[str] = []
    if s in WU_SYL_HAIPAI_OVERRIDES:
        for py in WU_SYL_HAIPAI_OVERRIDES[s]:
            if is_non_retroflex_hupu_syllable(py, valid_pinyin) and py not in out:
                out.append(py)
                if len(out) >= 2:
                    return out
    if is_non_retroflex_hupu_syllable(s, valid_pinyin) and s not in out:
        # 排除與漢語拼音清濁定義相反的裸拼（如吳拼 ph/th/kh/p/t/k/c/j 或細音 z-）：僅對聲母音值一致的 m/n/l/f/h/s/w/y 零歧義放行
        if s.startswith(("m", "n", "l", "f", "h", "w", "y")) or (s.startswith("s") and not s.startswith(("si", "sy"))):
            out.append(s)
    # 系統音系規則兜底（全清／全濁歸不送氣 b/d/g/j/z，次清歸送氣 p/t/k/q/c，無任何 zh/ch/sh/r）
    is_palatal_vowel = False
    onset_map = [
        ("tsh", ["q", "c"] if len(s) > 3 and s[3] in ("i", "y") else ["c"]),
        ("ts", ["j", "z"] if len(s) > 2 and s[2] in ("i", "y") else ["z"]),
        ("sh", ["x"]),
        ("ch", ["q"]),
        ("gn", ["n"]),
        ("ny", ["n", "y"]),
        ("ng", ["", "e", "w"]),
        ("gh", ["h", "w", "y", ""]),
        ("ph", ["p"]),
        ("th", ["t"]),
        ("kh", ["k"]),
        ("p", ["b"]),
        ("t", ["d"]),
        ("k", ["g"]),
        ("b", ["b"]),
        ("d", ["d"]),
        ("g", ["g"]),
        ("z", ["j", "x"] if len(s) > 1 and s[1] in ("i", "y") and s != "zy" else ["z", "s"]),
        ("j", ["j"]),
        ("c", ["j"]),
        ("v", ["w", "f"]),
        ("f", ["f"]),
        ("m", ["m"]),
        ("n", ["n"]),
        ("l", ["l"]),
        ("s", ["x", "s"] if len(s) > 1 and s[1] in ("i", "y") and s != "sy" else ["s"]),
        ("h", ["h"]),
        ("y", ["y"]),
        ("w", ["w", "h"]),
    ]
    _ = is_palatal_vowel
    rhyme_map = {
        "aon": ["ang", "uang"],
        "uaon": ["uang", "ang"],
        "iaon": ["iang"],
        "iaq": ["ia", "ie", "ue"],
        "ioq": ["u", "ue"],
        "aeq": ["a", "e"],
        "oe": ["an", "uan"],
        "uoe": ["uan", "an"],
        "ie": ["i", "ian"],
        "au": ["ao"],
        "iau": ["iao"],
        "eu": ["ou"],
        "ieu": ["iu", "ou"],
        "en": ["en", "eng"],
        "on": ["ong", "eng"],
        "ion": ["iong", "ong"],
        "an": ["ang", "eng"],
        "ian": ["iang"],
        "uan": ["uang"],
        "in": ["ing", "in"],
        "uen": ["un", "en"],
        "ue": ["ei", "ui", "ai"],
        "e": ["ei", "ai", "e"],
        "u": ["u", "o"],
        "y": ["i", "u"],
        "yu": ["u", "yu"],
        "a": ["a"],
        "ia": ["ia"],
        "ua": ["ua"],
        "i": ["i"],
        "o": ["u", "o", "uo"],
    }
    rest = s
    for w_on, m_ons in onset_map:
        if s.startswith(w_on):
            rest = s[len(w_on):]
            cand_ons = m_ons
            break
    else:
        cand_ons = [""]
    cand_rhymes = rhyme_map.get(rest, [rest.rstrip("q")])
    for mo in cand_ons:
        for mr in cand_rhymes:
            cand = mo + mr
            if is_non_retroflex_hupu_syllable(cand, valid_pinyin) and cand not in out:
                out.append(cand)
                if len(out) >= 2:
                    return out
    return out


def wu_word_to_haipai_mandarin(
    wu_reading: str,
    valid_pinyin: set[str],
    index_syl_fn,
    max_variants: int = 2,
) -> list[str]:
    """將多字吳語讀音生成至多 `max_variants` 組自然海派普通話近似拼音。"""
    syls = wu_reading.split()
    if not (2 <= len(syls) <= 5):
        return []
    per_pos = [wu_syllable_to_haipai_mandarin(s, valid_pinyin, index_syl_fn) for s in syls]
    if not all(per_pos):
        return []
    # 限制組合數，按位置次序自然產生主要近似讀音
    per_pos_capped = [opts[:2] for opts in per_pos]
    out: list[str] = []
    seen = set()
    for combo in itertools.islice(itertools.product(*per_pos_capped), 16):
        joined = " ".join(combo)
        if joined not in seen:
            seen.add(joined)
            out.append(joined)
            if len(out) >= max_variants:
                break
    return out


def disambiguate_mandarin_for_wu_word(
    word: str,
    wu_reading: str,
    luna_chars: dict[str, list[str]],
    top_reading: dict[str, tuple[str, float]],
    index_syl_fn,
) -> str | None:
    """利用詞語的吳語讀音為多音漢字消歧出正確普通話漢字讀音（如 軋鬧猛 -> ga nao meng）。"""
    syls = wu_reading.split()
    if len(syls) != len(word):
        return None
    parts: list[str] = []
    for ch, ws in zip(word, syls):
        idx_s = index_syl_fn(ws)
        cand_pys = luna_chars.get(ch, [])
        mapped = WU_TO_MANDARIN_DISAMBIG.get((ch, idx_s))
        if mapped and mapped in cand_pys:
            parts.append(mapped)
        elif ch in MANDARIN_CHAR_PREFERRED and MANDARIN_CHAR_PREFERRED[ch] in cand_pys:
            parts.append(MANDARIN_CHAR_PREFERRED[ch])
        elif ch in top_reading:
            parts.append(top_reading[ch][0])
        elif ch in EXTRA_WU_SINGLE_CHARS:
            parts.append(EXTRA_WU_SINGLE_CHARS[ch][0][0])
        else:
            return None
    return " ".join(parts)


def load_wuphin_word_set(src_dir: str) -> set[str]:
    path = os.path.join(src_dir, "wugniu", "wuphin.word.dict.yaml")
    out: set[str] = set()
    if not os.path.exists(path):
        return out
    past = False
    with open(path, encoding="utf-8") as f:
        for line in f:
            line = line.rstrip("\r\n")
            if not past:
                if line == "...":
                    past = True
                continue
            if not line or line.startswith("#"):
                continue
            w = line.split("\t")[0].strip()
            if w:
                out.add(w)
    return out


def load_english_rows(src_dir: str) -> list[tuple[str, str | None, int, str]]:
    """載入 Apache-2.0 AOSP 英語詞頻表（15,000 詞），回傳 (key, text_or_None, rank, t9_key)。"""
    path = os.path.join(src_dir, "english", "en_us_freq.tsv")
    if not os.path.exists(path):
        return []
    t9_trans = str.maketrans("abcdefghijklmnopqrstuvwxyz", "22233344455566677778889999")
    rows: list[tuple[str, str | None, int, str]] = []
    seen = set()
    with open(path, encoding="utf-8") as f:
        header_seen = False
        for line in f:
            line = line.rstrip("\r\n")
            if not line or line.startswith("#"):
                continue
            if not header_seen and line.startswith("key\t"):
                header_seen = True
                continue
            parts = line.split("\t")
            if len(parts) < 3:
                continue
            k = parts[0].strip().lower()
            disp = parts[1].strip()
            try:
                rank = int(parts[2].strip())
            except ValueError:
                continue
            if not re.fullmatch(r"[a-z]{2,24}", k) or k in seen:
                continue
            seen.add(k)
            text_col = None if disp == k else disp
            rows.append((k, text_col, rank, k.translate(t9_trans)))
    return rows
