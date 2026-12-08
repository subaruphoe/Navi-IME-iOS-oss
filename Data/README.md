# Navi 詞庫源數據與建置說明（`Data/`）

本目錄存放編譯 26 鍵主詞庫 `navi.sqlite`（Schema v4）與獨立九鍵詞庫 `navi_t9.sqlite`（Schema v2）所需的上游語料與本專案人工校對補充表：

- `Data/sources/wugniu/`：吳語學堂上海話詞典源表、老派單字表（吳飛得，2019）與 `wuphin` 熟語／地名／詞表
- `Data/sources/rime/`：`NGLI/rime-wugniu_zaonhe`、`wugniu/rime-yahwe_zaonhe`、`rime/rime-luna-pinyin`、`rime/rime-essay` 與霧凇拼音 `iDvel/rime-ice`（`rime_ice_8105.dict.yaml`、`rime_ice_base.tsv`、`rime_ice_nouns.tsv`）
- `Data/sources/opencc/`：`BYVoid/OpenCC` 繁簡雙向字符與短語映射表（`TSCharacters.txt`、`TSPhrases.txt`、`STCharacters.txt`、`STPhrases.txt`）
- `Data/sources/english/`：AOSP LatinIME 前 15,000 高頻英文詞表（`en_us_freq.tsv`，`Apache-2.0`）
- `Data/sources/siaukasan/simp_trad_overrides.json`：滬語專用繁簡轉換例外（如區分「箇」與「个」、保留「睏」）
- `Data/extra/`：Navi 人工審核補充詞表（`lexicon.tsv`）、常用成語表（`idioms.tsv`）、實詞異寫組表（`lexical_variants.tsv`）、虛詞正字法異寫表（`function_words.tsv`）、讀音修正表（`reading_overrides.tsv`）、文白層次審核表（`strata.tsv`）與滬語常用口語詞加權表（`wu_colloquial_boost.txt`）
- `Data/domains/`：9 個可選專業領域詞庫源表（`medicine`、`religion`、`names`、`computing`、`science_tech`、`business`、`law`、`linguistics`、`slang`）

## 建置方式

請勿直接手改 `Data/sources/` 下的上游原始檔案；所有讀音修正與詞條補充均透過 `Data/extra/*.tsv` 與 `Tools/lexicon/build_navi.py` 在建庫期正規化：

```bash
python3 Tools/lexicon/build_navi.py
python3 Tools/lexicon/build_navi_t9.py
python3 -m unittest discover -s Tools/lexicon
```

## 授權與致謝

本目錄各子資料集依其對應上游專案授權釋出（詳見 [`Data/LICENSE`](LICENSE) 與倉庫根目錄 [`THIRD_PARTY_NOTICES.md`](../THIRD_PARTY_NOTICES.md)）。
