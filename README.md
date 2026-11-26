ב״ה

# Navi IME for iOS (Open Edition)

**Navi 輸入法（iOS 開源版）** 是一款為上海話／吳語打造的原生 iOS / iPadOS 輸入法（支援吳語學堂拼音、吳語協會式、錢乃榮拼音，以及漢語拼音混打與反查）。

本開源倉庫完整公開了 Navi 輸入法的**核心工程架構、低延遲原生觸控手感、參數化原生皮膚渲染、從多源上游語料建置 SQLite v3 詞庫到 Viterbi 整句組詞的完整管線**，可直接編譯安裝至模擬器或真機使用。

- 官方網站：https://navi.noadiah.com
- 線上詞庫：https://kasan.noadiah.com
- Android 開源倉庫：https://github.com/subaruphoe/Navi-IME-Android-oss （與本倉庫共用完全一致的 SQLite schema v3 詞庫與雙端對齊音系／組字設計）

---

## 核心工程亮點

1. **極致原生鍵盤手感與零橋接延遲觸控（`KeyboardTouchSurface`）**
   - 鍵位區由單一原生 UIKit 多點觸控視圖接管硬體 `UITouch.timestamp`，按下即觸發 Taptic Engine 微動態震動與系統按鍵音，抬手才上屏。
   - 雙指重疊高速連打按硬體時間戳嚴格排序並合併為單次 `setMarkedText` 與單次查詞；單指按住支援滑指修正（Slide-to-Key）與滑出取消。
   - 移除按鍵縮放動畫與計幀器，正常按壓（`>= 18ms`）抬手 `0ms` 清脆回彈。
   - 兩層動態鄰鍵容錯：Layer 1 音節前綴交界動態吸附 + Layer 2 預算受控音節格鄰鍵／換位糾錯（支援 QWERTY 與 Dvorak）。
2. **原生毛玻璃與純向量皮膚架構（`NaviKeyboardTheme`）**
   - 內建「系統原生」與「塔納赫（羊皮紙搭朱砂印泥）」兩款純向量參數化皮膚，與 iOS 系統鍵盤底層毛玻璃平滑銜接，零點陣圖資源開銷。
   - 自適應 iPhone 緊湊 10 鍵、iPad 浮動小鍵盤，以及 iPad 全寬 `11.5` 單位原生 11 鍵佈局（含向下輕掃 Flick-Down 快捷輸入數字與符號）。
3. **從多源語料到 `navi.sqlite`（Schema v3）再到即時組字的完整鏈路**
   - `Tools/lexicon/build_navi.py` 將上游吳語詞表、老派單字表、異寫正字法規則、普通話混打詞表與 OpenCC 繁簡轉換編譯為單一 `navi.sqlite`。
   - iOS 主 App 與鍵盤擴展透過共享動態框架 `NaviLexicon.framework`（`embed: false`）零拷貝共用同一份 SQLite `mmap` 唯讀映射，嚴格守住 iOS 鍵盤擴展記憶體上限。
   - 引擎支援新派／中派／自訂 15 項口音合流、分尖團、三套正字法預設（「通用吳語」「上海話大詞典」「傳教士」）動態連動、聲調鍵（`´`）陰平過濾、自組詞記憶（LFU-Aging 水位線淘汰與退格反悔回滾）。

> **關於開源版範圍**：本開源版不包含商業版（App Store 版）中的地道滬語推薦欄算法、多維語義／神經網絡向量與 Emoji 推薦算法，亦移除所有內購與付費權限判斷邏輯，開箱即可直接完整編譯。

---

## 快速編譯指南

### 環境需求
- macOS + Xcode 26 或更新版本
- Swift 6.2+
- Python 3.10+（僅重建 `navi.sqlite` 時需要）
- [XcodeGen](https://github.com/yonaskolb/XcodeGen)（`brew install xcodegen`）

### 1. 重建詞庫（若尚未生成 `navi.sqlite`）
```bash
python3 Tools/lexicon/build_navi.py
python3 -m unittest discover -s Tools/lexicon
```
產物將輸出至 `Sources/NaviLexiconData/Resources/navi.sqlite`。

### 2. 執行單元測試與終端機試打
```bash
swift test
swift run navi-cli nonhau
swift run navi-cli zaonheghegho
```

### 3. 生成 Xcode 專案並編譯安裝
```bash
xcodegen generate
open NaviIME.xcodeproj
```
在 Xcode 中選擇 `NaviApp` Target，於 **Signing & Capabilities** 選擇你自己的 Apple Developer Team（個人免費 Apple ID 亦可直接編譯），若需要自訂 App Group 名稱，同步修改 `project.yml` 與 `Sources/NaviCore/NaviSettings.swift` 中的 `appGroupIdentifier` 即可。

---

## 專案結構

```text
Sources/
  NaviCore/            核心引擎、音系轉換、Viterbi 組字、狀態機、記憶、設定、i18n
  NaviLexiconData/     詞庫定位層與 Resources/navi.sqlite
  NaviKeyboardUI/      鍵盤 SwiftUI / UIKit 視圖、原生多點觸控表面、候選列與速查詞典
  NaviKeyboardHost/    UIInputViewController 基底類與原子上屏代理
  NaviAppUI/           主 App 引導頁、設定、正字法、口音、詞庫檢索、皮膚展廳
  navi-cli/            終端機試打與分詞驗證工具
Framework/NaviLexicon/ iOS 主 App 與鍵盤擴展共用詞庫動態框架殼層
Tools/lexicon/         SQLite v3 詞庫建置管線（build_navi.py）與驗證測試
Data/                  上游開源語料與 Navi 補充校對詞表
Tests/NaviCoreTests/   Swift Testing 單元測試套件
project.yml            XcodeGen 專案定義
```

---

## 授權條款（License）

本專案採用**程式碼與詞庫資料分層授權**：

1. **引擎與應用程式原始碼**（`Sources/`、`App/`、`KeyboardExtension/`、`Framework/`、`Tests/` 及建庫腳本）：以 **[Apache License 2.0](LICENSE)** 授權釋出。
2. **詞庫源數據與編譯產物**（`Data/` 及由其生成的 `navi.sqlite`）：作為獨立唯讀資料檔由引擎在執行期透過 SQLite 標準查詢介面讀取，依各上游專案之原始授權條款（`GPL-3.0`、`LGPL-3.0`、`CC0-1.0`、`Apache-2.0` 等）釋出。詳見 [Data/LICENSE](Data/LICENSE) 與 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。

---

## 上游開源專案與詞庫致謝（Credits）

Navi 輸入法的音系規則、基礎字詞讀音、口語詞頻與混打語料站在眾多優秀吳語及中文開源專案的肩膀上（詞頻與正字法經本專案進一步校對與微調），謹致謝忱：

- **[NGLI/rime-wugniu_zaonhe](https://github.com/NGLI/rime-wugniu_zaonhe)** — 上海吳語拼音輸入方案（吳語學堂式上海話詞庫與讀音校對）
- **[wugniu/rime-yahwe_zaonhe](https://github.com/wugniu/rime-yahwe_zaonhe)** — 吳語協會式上海話輸入法詞庫（`CC0-1.0`）
- **[rime/rime-wugniu](https://github.com/rime/rime-wugniu)** — Rime 吳語·上海話輸入方案（`GPL-3.0`）
- **[Shanghainese Word Frequency v1.0](https://figshare.com/articles/dataset/Shanghainese_Word_Frequency_v1_0_a_spoken-weighted_frequency_list_with_rank_uncertainty/34001649?file=69360885)** — Verbavia，《上海話口語加權詞頻表》（DOI: [`10.6084/m9.figshare.34001649.v1`](https://doi.org/10.6084/m9.figshare.34001649.v1)，`CC0-1.0`，經上游 `NGLI/rime-wugniu_zaonhe` 繼承並由本專案微調詞頻）
- **[SiqYin/wugniu_suwu](https://github.com/SiqYin/wugniu_suwu)** — 吳拼詞庫與蘇滬詞表／地名／熟語表（`wuphin`）及吳飛得（Federico Demarco）上海老派單字表
- **[rime/rime-luna-pinyin](https://github.com/rime/rime-luna-pinyin)** & **[rime/rime-essay](https://github.com/rime/rime-essay)** — Rime 明月拼音與八股文基礎語料（`LGPL-3.0`）
- **[BYVoid/OpenCC](https://github.com/BYVoid/OpenCC)** — 開放中文繁簡轉換詞表（`Apache-2.0`）
- **[THUOCL 清華大學開放中文詞庫](http://thuocl.thunlp.org/)** — 專業領域拓展詞庫基礎詞表（清華大學自然語言處理與社會人文計算實驗室）

完整授權聲明與條款請參閱 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
