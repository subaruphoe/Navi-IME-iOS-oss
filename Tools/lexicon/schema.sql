-- Navi 詞庫 schema v4（開源版）。設備端只讀（相容 SQLite 3.9+ / Android API 24+）。
CREATE TABLE entry (
  id INTEGER PRIMARY KEY,
  text TEXT NOT NULL,             -- 繁體
  simp TEXT,                      -- 簡體（與繁體相同時存 NULL，讀取時 COALESCE(simp, text)）
  reading TEXT NOT NULL,          -- 顯示用 Wugniu 讀音（不帶陰平標記），空格分音節
  reading_weight INTEGER NOT NULL,-- 該詞內此讀音的百分比
  score INTEGER NOT NULL,         -- 排序分數（越大越前）
  source TEXT NOT NULL,           -- zaonhe / wuphin / wuphin-phrases / wuphin-map / rime / manual / extra / fw
  gloss TEXT,                     -- 普通話釋義
  initials TEXT NOT NULL,         -- 首字母粗分桶，例如 "nh"
  fuzzy_key TEXT NOT NULL,        -- 口音／尖團折疊後的模糊索引鍵
  syllable_count INTEGER NOT NULL,
  yinping INTEGER NOT NULL DEFAULT 0, -- 低 16 位：可讀陰平遮罩；高 16 位：兼有非陰平之同音雙調遮罩
  fw_tag TEXT,                    -- 虛詞標記，例如 {leq he}
  domain TEXT                     -- 專業領域詞庫標籤（religion/names/computing/science_tech/business/law/medicine/linguistics/slang）
);
CREATE INDEX entry_initials ON entry(initials, score DESC);
CREATE INDEX entry_fuzzy ON entry(fuzzy_key, score DESC);
CREATE INDEX entry_text ON entry(text);

-- 詞庫中實際出現的音節（IME 索引形式），供切分器使用
CREATE TABLE syllable (text TEXT PRIMARY KEY, count INTEGER NOT NULL) WITHOUT ROWID;

-- 普通話混打／反查（無空格鍵改用表達式索引，不重複佔用資料表本體空間）
CREATE TABLE mandarin (
  id INTEGER PRIMARY KEY,
  text TEXT NOT NULL,
  simp TEXT,                      -- 與 text 相同時存 NULL
  pinyin TEXT NOT NULL,
  initials TEXT NOT NULL,
  score INTEGER NOT NULL,
  domain TEXT                     -- 專業領域詞庫標籤（常規詞為 NULL）
);
CREATE INDEX mandarin_key ON mandarin(replace(pinyin, ' ', ''), score DESC);
CREATE INDEX mandarin_initials ON mandarin(initials, score DESC);
CREATE INDEX mandarin_text ON mandarin(text);

-- 輕量高置信英語識別表（Apache-2.0 AOSP 15,000 詞頻表；text 僅在大小寫異於 key 時非 NULL）
CREATE TABLE english (
  key TEXT PRIMARY KEY,
  text TEXT,
  rank INTEGER NOT NULL,
  t9_key TEXT NOT NULL
) WITHOUT ROWID;
CREATE INDEX english_t9 ON english(t9_key, rank ASC);

-- 虛詞：tag（規範讀音標記）→ 各寫法
CREATE TABLE function_word (
  tag TEXT NOT NULL,
  category TEXT NOT NULL,
  text TEXT NOT NULL,
  rank INTEGER NOT NULL,
  ord INTEGER NOT NULL,
  source TEXT NOT NULL,
  PRIMARY KEY (tag, text)
) WITHOUT ROWID;

-- 漢語拼音音節表（判斷是否為「全拼」輸入）
CREATE TABLE pinyin_syllable (text TEXT PRIMARY KEY) WITHOUT ROWID;

-- 繁→簡（OpenCC TSCharacters + TSPhrases + overrides）
CREATE TABLE t2s (k TEXT PRIMARY KEY, v TEXT NOT NULL) WITHOUT ROWID;

CREATE TABLE meta (k TEXT PRIMARY KEY, v TEXT NOT NULL) WITHOUT ROWID;
