# TryInput MVP（新功能）

## 為什麼做

在 macOS 上從零驗證原生 `InputMethodKit`（IMK）輸入法的最小閉環，目標是做出一個命名為 `TryInput` 的實驗型輸入法，確認「打包 → 簽章 → 安裝／註冊 → 系統切換 → 大千注音組字 → 選字上字」這整條鏈路跑得通，為後續疊代整句自動選字、詞頻學習與智慧中英切換打基礎。

## 要改什麼

- 新增 macOS 原生 `InputMethodKit` 最小骨架
  - 顯示名稱：`TryInput`
  - Bundle ID：`local.lanss.inputmethod.TryInput`
  - Controller 類別：宣告 `@objc(TryInputController)`，與 `Info.plist` 的 `InputMethodServerControllerClass` 完全一致
  - 連線名稱：`IMKServer(name:bundleIdentifier:)` 直接從 Bundle 讀取 `InputMethodConnectionName`，並維持 `IMKServer` 與 `IMKCandidates` 強參照
  - 每個 client session 各自持有組字狀態，不使用全域變數
- 補齊 `Info.plist` 必要欄位：`CFBundleExecutable`、`CFBundlePackageType=APPL`、`LSBackgroundOnly=true`、`TISIntendedLanguage`、`tsInputMethodCharacterRepertoireKey`（含 `zh-Hant`）、`tsInputMethodIconFileKey`
- 採**垂直切片優先**：先驗證最小骨架能在系統啟用並收到按鍵 log，再接上注音解析、詞庫與候選窗
- **MVP 限定單音節單字**，並固定 `Resources/dict.json` Schema：
  - 格式：`[String: [String]]`（JSON object，key 為正規化單音節注音，value 為候選字陣列）
  - 聲調正規化：一聲不標調號；`ˊ ˇ ˋ ˙` 統一放在音節結尾（例：`"ㄅㄚ"`、`"ㄅㄚˊ"`、`"ㄋㄧˇ"`、`"ㄓㄨˋ"`、`"ㄇㄚ˙"`）
- 大千式（標準）注音鍵位與組字規則（`Sources/BopomofoParser.swift`）
  - 支援聲母、介音（`u=ㄧ`、`j=ㄨ`、`m=ㄩ`）、韻母、標點對應鍵（`,` `.` `/` `;` `-`）與聲調（`6=ˊ`、`3=ˇ`、`4=ˋ`、`7=˙`、`Space=一聲`）
  - 採槽位（聲母／介音／韻母／聲調）組字：同類符號後者覆蓋前者
  - Backspace 依 `聲調 → 韻母 → 介音 → 聲母` 順序刪除最後一個符號
- 採**三態按鍵行為表**（避免大千數字鍵與選字鍵衝突）：

| 按鍵 | 閒置（Idle） | 組字中（Composing） | 選字中（Selecting） |
|------|------|------|------|
| 注音／聲母介音韻母鍵 | 進入組字並顯示 Marked Text | 加入／覆蓋對應槽位 | 關閉候選窗並保留／開新組字 |
| 聲調鍵（`6=ˊ`、`3=ˇ`、`4=ˋ`、`7=˙`） | 放行或忽略（不組字） | 寫入聲調並**立即查詞** | 依數字鍵規則選字（若為有效候選索引） |
| `Space` | 放行給 App | 視為一聲並**立即查詞** | 確認目前高亮候選字並上字 |
| `Enter` | 放行給 App | 立即查詞（不加一聲以外符號；依當前槽位查詞） | 確認目前高亮候選字並上字 |
| 數字鍵（`1`–`9`） | 注音鍵（`1`=`ㄅ`、`5`=`ㄓ`…） | 注音或聲調鍵 | 選擇對應編號候選字並上字 |
| 方向鍵（上下） | 放行給 App | 消耗或放行（不 crash） | 在候選窗移動選取 |
| `Backspace` | 放行給 App | 刪除最後一個槽位；若全空則回 Idle | 關閉候選窗並回到組字中 |
| `Esc` | 放行給 App | 清空組字並回 Idle | 關閉候選窗、清空組字並回 Idle |
| `Cmd` / `Ctrl` / `Option` 組合鍵 | 放行（`return false`） | 放行（`return false`） | 放行（`return false`） |

- 查詞結果處理（採方案 A：按 `ˊ ˇ ˋ ˙` 或 `Space` 立即查詞）：
  - **0 筆**：保留當前組字並發出系統提示音（`NSSound.beep()`），可用 `Backspace` 修改或 `Esc` 清除
  - **1 筆**：直接上字並清空組字回到 Idle
  - **多筆**：開啟 `IMKCandidates` 候選窗進入 Selecting 狀態
- 事件與生命週期清理：切換 App、切換輸入法或失焦時清空組字並關閉候選窗，避免共用候選窗殘留前一個 session 的內容
- 新增 `build.sh`：固定流程為「編譯 → 組裝 `.app` → ad-hoc 簽章 → 結束舊 process → 安裝至 `~/Library/Input Methods/TryInput.app` → 觸發註冊提醒」，並內含 `plutil -lint` 與 `codesign --verify --strict`

### 本階段刻意不做

- 整句 Viterbi 自動選字與多音節詞庫
- 個人詞頻自動學習
- 智慧中英切換
- 常用範本展開與數字快打
- 自訂候選字視窗 UI

## 影響範圍

| 檔案 | 動作 | 說明 |
|------|------|------|
| `Info.plist` | 新增 | 完整 IMK 識別欄位、`TryInput` 顯示名稱、Bundle ID、`TryInputController` 與語系／圖示設定 |
| `Sources/main.swift` | 新增 | 從 Bundle 讀取連線名稱，強參照啟動 `IMKServer` 與 `IMKCandidates`，進入 `NSApplication.shared.run()` |
| `Sources/InputController.swift` | 新增 | `@objc(TryInputController)`，實作三態狀態機、Marked Text、按鍵放行、`IMKCandidates` 回呼與失焦清理 |
| `Sources/BopomofoParser.swift` | 新增 | 大千式鍵位對照、槽位組字、聲調正規化（一聲無調、`˙` 置尾）與退格邏輯 |
| `Sources/Dictionary.swift` | 新增 | 載入 `Resources/dict.json`（`[String: [String]]`）並提供單音節查詢 |
| `Resources/dict.json` | 新增 | 最小測試用單音節注音字庫 |
| `Resources/TryInput.icns`（或 `.png`） | 新增 | 最小輸入法圖示（配合 `tsInputMethodIconFileKey`） |
| `build.sh` | 新增 | 一鍵編譯、組裝、ad-hoc 簽章、驗證與安裝腳本 |
| `Tests/parser_test.swift` | 新增 | 脫離 IMK 的最小命令列驗證腳本，檢查大千組字、退格與查詞結果 |
