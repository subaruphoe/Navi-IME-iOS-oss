# Third-Party Notices & Upstream Credits

Navi IME incorporates and builds upon lexical datasets, phonetic schemas, open-source dictionaries, and subsetted font resources from the Wu Chinese (Shanghainese) and Rime communities. We gratefully acknowledge all upstream authors and contributors.

## Architecture & Licensing Boundary

- **Input Engine & Application Source Code** (Swift on iOS/macOS, Kotlin/Compose on Android): Copyright © 2026 Noadiah. In the Open Source Edition, the engine and UI source code are licensed under the **Apache License, Version 2.0** (`Apache-2.0`).
- **Lexicon Data & Dictionary Pipeline** (`Data/` and compiled read-only `navi.sqlite`): Loaded dynamically as an independent read-only SQLite database at runtime (mere aggregation of lexical data). Each upstream dictionary and corpus retains its respective license as documented below.

---

## 1. Core Shanghainese & Wu Chinese Lexicons

### 1.1 上海吳語拼音輸入方案 (`NGLI/rime-wugniu_zaonhe`)
- **Repository**: https://github.com/NGLI/rime-wugniu_zaonhe
- **Website**: https://www.wugniu.com/
- **Authors & Contributors**:
  - 吳語學堂 (Wugniu)
  - 吳飛得 Federico Demarco (`<fededemarco@gmail.com>`) — including `wugniu_zaonhe_laupha.dict.yaml` (Old-style Shanghainese)
  - Shin Zoqchiuq (`<shinzoqchiuq@outlook.com>`)
  - 神死慟瞑 (`<411325365@qq.com>`)
  - 滬語角 (`<930702500@qq.com>`)
- **License**: Derived from `rime/rime-wugniu` (**GPL-3.0**) and `Shanghainese Word Frequency` (**CC0-1.0**).
- **Usage in Navi IME**: Primary curated character and word readings, reading weights, tone-1 (陰平) cross-validation, and Old-style Shanghainese (`-ae` / sibilant `-yu`) phonological distinctions (`Data/sources/wugniu/wugniu_zaonhe_dic.yaml`, `Data/sources/rime/wugniu_zaonhe.dict.yaml`, `Data/sources/wugniu/wugniu_zaonhe_laupha.dict.yaml`).

### 1.2 吳語協會式上海話輸入法 (`wugniu/rime-yahwe_zaonhe`)
- **Repository**: https://github.com/wugniu/rime-yahwe_zaonhe
- **Authors & Contributors**:
  - Localization & curation: Yuanhao 'yoeghau' Chen (`<nyoeghau@nyoeghau.com>`)
  - Upstream table contributors: 上海閒話abc (`<tzyyiggnih@yahoo.com.cn>`), 吳語越音 (`<zhufya@mail.ustc.edu.cn>`), 神死慟瞑 (`<411325365@qq.com>`)
- **License**: **CC0-1.0** (Creative Commons Zero v1.0 Universal — Public Domain Dedication)
- **Usage in Navi IME**: Supplementary Shanghainese lexical entries, Wu Association romanization (`yahwe`) conversion rules, and tone-1 (`mh-/nh-/lh-`) cross-validation (`Data/sources/rime/yahwe_zaonhe.dict.yaml`).

### 1.3 Rime 吳語·上海話輸入方案 (`rime/rime-wugniu`)
- **Repository**: https://github.com/rime/rime-wugniu
- **Authors**: 上海閒話abc (`<tzyyiggnih@yahoo.com.cn>`), 吳語越音 (`<zhufya@mail.ustc.edu.cn>`), and Rime contributors.
- **License**: **GNU General Public License v3.0 (`GPL-3.0`)** — https://www.gnu.org/licenses/gpl-3.0.html
- **Usage in Navi IME**: Foundational Rime Shanghainese dictionary tables inherited by upstream Wu input schemas. The complete lexicon build scripts (`Tools/lexicon/build_navi.py`) and dictionary sources (`Data/`) are published in source form in accordance with GPL-3.0 terms for the dictionary data.

### 1.4 Shanghainese Word Frequency (v1.0)
- **Dataset URL**: https://figshare.com/articles/dataset/Shanghainese_Word_Frequency_v1_0_a_spoken-weighted_frequency_list_with_rank_uncertainty/34001649?file=69360885
- **DOI**: https://doi.org/10.6084/m9.figshare.34001649.v1
- **Author**: Verbavia (https://verbavia.com/)
- **Citation**: Verbavia (2026). *Shanghainese Word Frequency (v1.0): a spoken-weighted frequency list with rank uncertainty*. figshare. Dataset. https://doi.org/10.6084/m9.figshare.34001649.v1
- **License**: **CC0-1.0** (Creative Commons Zero v1.0 Universal)
- **Usage in Navi IME**: Spoken-weighted Shanghainese lexical frequency foundations inherited via upstream `NGLI/rime-wugniu_zaonhe`, further fine-tuned in Navi IME's lexicon scoring pipeline.

### 1.5 吳拼詞庫與蘇州吳語詞表 (`wuphin` / `SiqYin/wugniu_suwu`)
- **Repository**: https://github.com/SiqYin/wugniu_suwu
- **Authors**: 予安 (`<181065229@qq.com>`), 雪螢 SiqYin (`<siqyin@qq.com>`), and Wuphin contributors.
- **Usage in Navi IME**: Idiomatic Wu phrases (`wuphin.phrases.dict.yaml`), Shanghai place names (`wuphin.map.dict.yaml`), general vocabulary (`wuphin.word.dict.yaml`), and the 80 sibilant `oe–e` Suzhou–Shanghai lexical gate characters.

---

## 2. Mandarin Pinyin, Frequency Corpus, Script Conversion & Domain Lexicons

### 2.1 Rime Luna Pinyin 明月拼音 (`rime/rime-luna-pinyin`) & Rime Essay 八股文 (`rime/rime-essay`)
- **Repositories**:
  - https://github.com/rime/rime-luna-pinyin
  - https://github.com/rime/rime-essay
- **Authors**: Rime Developers (`<rime-devel@googlegroups.com>`) — acknowledging CC-CEDICT (`CC BY-SA 4.0`), Android Open Source Project PinyinIME (`Apache-2.0`), Chewing 新酷音, OpenCC, and Moedict 萌典.
- **License**: **GNU Lesser General Public License v3.0 (`LGPL-3.0`)** — https://www.gnu.org/licenses/lgpl-3.0.html
- **Usage in Navi IME**: Mixed Mandarin Pinyin input, Mandarin-to-Shanghainese reverse lookup (`luna_pinyin.dict.yaml`), and baseline proxy word frequencies (`essay.txt`).

### 2.2 OpenCC 開放中文轉換 (`BYVoid/OpenCC`)
- **Repository**: https://github.com/BYVoid/OpenCC
- **Author**: Carbo Kuo (BYVoid) and OpenCC contributors.
- **License**: **Apache License 2.0 (`Apache-2.0`)** — https://www.apache.org/licenses/LICENSE-2.0
- **Usage in Navi IME**: Traditional-to-Simplified and Simplified-to-Traditional Chinese character and phrase conversion tables (`Data/sources/opencc/TSCharacters.txt`, `TSPhrases.txt`, `STCharacters.txt`, `STPhrases.txt`).

### 2.3 THUOCL 清華大學開放中文詞庫 & Rime `shushu_mysticism`
- **Website**: http://thuocl.thunlp.org/
- **Authors**: 清華大學自然語言處理與社會人文計算實驗室 (THUNLP — Tsinghua University Natural Language Processing and Computational Social Science Lab).
- **Citation**: Han, S., Zhang, Y., Ma, Y., Tu, C., Guo, Z., Liu, Z., & Sun, M. (2016). *THUOCL: Tsinghua Open Chinese Lexicon*.
- **Usage in Navi IME**: Optional downloadable domain vocabulary packs (`Data/domains/*.tsv`: IT/computing, business, law, medicine, science & technology, historical/public figures, and religion).

### 2.4 Rime Ice 霧凇拼音 (`iDvel/rime-ice`) & Wiktionary 維基詞典
- **Repositories & Sources**:
  - https://github.com/iDvel/rime-ice (**GPL-3.0**) — Author: iDvel and contributors
  - https://en.wiktionary.org/ (**CC BY-SA 4.0**) — Wikimedia Foundation and Wiktionary contributors
- **Usage in Navi IME**: Primary modern Mandarin character frequencies and conversational/written vocabulary weights (`Data/sources/rime/rime_ice_8105.dict.yaml`, `rime_ice_base.tsv`, `rime_ice_nouns.tsv`), reference word lists for common Chinese four-character idioms (`Data/extra/idioms.tsv`), internet slang (`Data/domains/slang.tsv`), linguistics terminology (`Data/domains/linguistics.tsv`), and Wu Chinese alternative character spellings (`Data/extra/lexical_variants.tsv`), phonologically mapped and verified against Shanghainese readings.

### 2.5 AOSP LatinIME English Wordlist (`platform/packages/inputmethods/LatinIME`)
- **Repository**: https://android.googlesource.com/platform/packages/inputmethods/LatinIME/+/main/dictionaries/en_US_wordlist.combined.gz
- **Authors**: The Android Open Source Project (AOSP) contributors.
- **License**: **Apache License 2.0 (`Apache-2.0`)** — https://www.apache.org/licenses/LICENSE-2.0
- **Usage in Navi IME**: Top-15,000 frequency-ranked English vocabulary subset (`Data/sources/english/en_us_freq.tsv`) powering lightweight conflict-safe English word recognition (`english` table in `navi.sqlite`).

---

## 3. Phonological & Academic References

- **吳語學堂式拼音** (Wugniu Romanization): https://www.wugniu.com/
- **吳語協會式拼音** (Wu Association Romanization): http://wu-chinese.com/romanization/
- **錢乃榮上海話拼音方案** (Prof. Qian Nairong's Shanghainese Romanization)
- 許寶華、湯珍珠：《上海市區方言志》，上海教育出版社，1988
- 陶寰、高昕：《上海老派方言同音字匯》，《吳語研究——第九屆國際吳方言學術研討會論文集》，上海教育出版社，2018

---

## 4. Bundled CJK Extension Font Subset (Android Only)

- **File**: `app/src/main/res/font/navi_cjk_ext.ttf` (1,568-glyph CJK Unified Ideographs Extension B+ subset for rare Wu Chinese characters such as `𡍲`, `𠲎`, `𣿂`)
- **Upstream Project**: **Plangothic (遍黑體)** — https://github.com/Fitzgerald-Porthmouth-Koenigsegg/Plangothic-Project
- **Copyright**: Copyright (c) 2024 by Fitzgerald P. Köeingsegg.
- **License**: **SIL Open Font License, Version 1.1 (`OFL-1.1`)** (full license text included in `app/src/main/assets/OFL.txt` on Android and reproduced below).

```text
Copyright (c) 2024 by Fitzgerald P. Köeingsegg.

This Font Software is licensed under the SIL Open Font License, Version 1.1.
This license is copied below, and is also available with a FAQ at:
https://openfontlicense.org

-----------------------------------------------------------
SIL OPEN FONT LICENSE Version 1.1 - 26 February 2007
-----------------------------------------------------------

PREAMBLE
The goals of the Open Font License (OFL) are to stimulate worldwide
development of collaborative font projects, to support the font creation
efforts of academic and linguistic communities, and to provide a free and
open framework in which fonts may be shared and improved in partnership
with others.

The OFL allows the licensed fonts to be used, studied, modified and
redistributed freely as long as they are not sold by themselves. The
fonts, including any derivative works, can be bundled, embedded,
redistributed and/or sold with any software provided that any reserved
names are not used by derivative works. The fonts and derivatives,
however, cannot be released under any other type of license. The
requirement for fonts to remain under this license does not apply
to any document created using the fonts or their derivatives.

DEFINITIONS
"Font Software" refers to the set of files released by the Copyright
Holder(s) under this license and clearly marked as such. This may
include source files, build scripts and documentation.

"Reserved Font Name" refers to any names specified as such after the
copyright statement(s).

"Original Version" refers to the collection of Font Software components as
distributed by the Copyright Holder(s).

"Modified Version" refers to any derivative made by adding to, deleting,
or substituting -- in part or in whole -- any of the components of the
Original Version, by changing formats or by porting the Font Software to a
new environment.

"Author" refers to any designer, engineer, programmer, technical
writer or other person who contributed to the Font Software.

PERMISSION & CONDITIONS
Permission is hereby granted, free of charge, to any person obtaining
a copy of the Font Software, to use, study, copy, merge, embed, modify,
redistribute, and sell modified and unmodified copies of the Font
Software, subject to the following conditions:

1) Neither the Font Software nor any of its individual components,
in Original or Modified Versions, may be sold by itself.

2) Original or Modified Versions of the Font Software may be bundled,
redistributed and/or sold with any software, provided that each copy
contains the above copyright notice and this license. These can be
included either as stand-alone text files, human-readable headers or
in the appropriate machine-readable metadata fields within text or
binary files as long as those fields can be easily viewed by the user.

3) No Modified Version of the Font Software may use the Reserved Font
Name(s) unless explicit written permission is granted by the corresponding
Copyright Holder. This restriction only applies to the primary font name as
presented to the users.

4) The name(s) of the Copyright Holder(s) or the Author(s) of the Font
Software shall not be used to promote, endorse or advertise any
Modified Version, except to acknowledge the contribution(s) of the
Copyright Holder(s) and the Author(s) or with their explicit written
permission.

5) The Font Software, modified or unmodified, in part or in whole,
must be distributed entirely under this license, and must not be
distributed under any other license. The requirement for fonts to
remain under this license does not apply to any document created
using the Font Software.

TERMINATION
This license becomes null and void if any of the above conditions are
not met.

DISCLAIMER
THE FONT SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND,
EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO ANY WARRANTIES OF
MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT
OF COPYRIGHT, PATENT, TRADEMARK, OR OTHER RIGHT. IN NO EVENT SHALL THE
COPYRIGHT HOLDER BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY,
INCLUDING ANY GENERAL, SPECIAL, INDIRECT, INCIDENTAL, OR CONSEQUENTIAL
DAMAGES, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING
FROM, OUT OF THE USE OR INABILITY TO USE THE FONT SOFTWARE OR FROM
OTHER DEALINGS IN THE FONT SOFTWARE.
```
