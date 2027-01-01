# TryInput

以 Swift + `InputMethodKit` 原生打造的輕量 macOS 大千注音輸入法，支援連續整句組字、句中改字、個人詞頻／前後文學習、常用範本與數字快打、以及 macOS 內建 `FoundationModels` 離線 AI 整句校字。

## 功能特色

- **連續打整句＋Viterbi 自動斷詞**：內建 10 萬筆台灣繁中詞庫（`Resources/phrases.tsv`，轉換自 [McBopomofo](https://github.com/openvanilla/McBopomofo)，MIT License）。
- **句中游標改字＋浮動候選窗**：`← / →` 移至句中（詞內插字不跳游標）、`↓` 開窗、`1–9` 直選、`↑/↓` 翻頁、支援滑鼠點擊。
- **常用字與前後文學習**：手動改字 `+2`、整句送出 `+1`（對數成長）；`IsSecureEventInputEnabled()` 密碼欄自動停學；檔案採 `0700` 目錄／`0600` 原子寫入與 `O_NOFOLLOW | O_NONBLOCK` 防護。
- **中／英切換與標點**：單按左右 `Shift` 切換（游標旁短暫顯示 `中`／`英`）；中文模式下支援 `Ctrl`／`Shift` 常用全形標點。
- **常用範本與數字快打（反引號 `` ` `` 開頭）**：
  - `` `date ``：西元日期（`yyyy-MM-dd`）
  - `` `twd ``：民國日期（`YYY/MM/DD`）
  - `` `time ``：目前時間（`HH:mm`）
  - `` `num:12345 ``：中文大寫金額（含千分位驗證與防溢位）
  - `` `fw:123ABC ``：全形字元轉換
  - `` `sig ``／`` `thx ``／`` `ok ``：預設範本（可編輯 `~/Library/Application Support/TryInput/templates.json`）
  - `` `senton ``／`` `sentoff ``：開關長句聯想（預設關閉；≥ 2 次才聯想、`Tab` 虛線預覽不盲送）
  - `` `clearhistory ``：一次清除記憶體與磁碟上的詞頻、上下文與長句記錄
- **AI 整句校字熱鍵（`Option + Enter`）**：結合台灣高頻混淆詞快修規則與 macOS 26+ 內建 `FoundationModels`（weak link，100% 本機離線），結果以虛線預覽、`Enter` 確認送出、`Esc` 取消。

## 安裝方式（另一部 Mac）

需求：Apple Silicon Mac、已安裝 Command Line Tools（`xcode-select --install`）。

```bash
git clone https://github.com/lushinshang/TryInput.git
cd TryInput
./build.sh
```

安裝完成後：
1. 開啟 **系統設定 → 鍵盤 → 輸入方式 → 編輯 → `+`**，加入 **TryInput**（若清單未出現，登出再登入一次）。
2. 即可直接切換使用。

### 單獨執行回歸測試

```bash
swiftc -O -module-cache-path build/swift-cache \
  Sources/SecureFileStore.swift \
  Sources/BopomofoParser.swift \
  Sources/Dictionary.swift \
  Sources/Composer.swift \
  Sources/SmartFeatures.swift \
  Tests/parser_test.swift \
  -o /tmp/tryinput_parser_test && /tmp/tryinput_parser_test
```

## 常用按鍵速查

| 按鍵 | 功用 |
|---|---|
| `Shift`（單按） | 切換中文／英文模式 |
| `← / →` | 移動組字游標至句中 |
| `↓` | 叫出浮動候選窗 |
| `1–9`／`↑/↓`／`Enter` | 選字與翻頁 |
| `Enter` | 送出整句 |
| `Backspace` | 刪除注音符號或前一個音節 |
| `Esc` | 清空組字／取消預覽 |
| `Option + Enter` | 本機 AI 整句校字（虛線預覽） |
| `Tab` | 長句聯想預覽（需先 `` `senton ``） |
| `Ctrl + ;`／`Option + ;` | 全形分號 `；` |
| `Shift + ;`／`Ctrl + Shift + ;`／`Option + Shift + ;` | 全形冒號 `：` |
| `Ctrl`／`Shift` + `, . / ' 1 [ ]` | 全形標點 `，。？！、「」` |

## 授權與致謝

- 詞庫資料轉換自 [openvanilla/McBopomofo](https://github.com/openvanilla/McBopomofo)，遵循 MIT License（見 [McBopomofo-LICENSE.txt](Resources/McBopomofo-LICENSE.txt)）。
