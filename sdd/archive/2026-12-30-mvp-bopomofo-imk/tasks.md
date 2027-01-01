## 任務清單

- [x] 建立垂直切片骨架：`Info.plist`（補齊 `CFBundleExecutable`、`CFBundlePackageType`、`LSBackgroundOnly`、`TISIntendedLanguage`、`tsInputMethodCharacterRepertoireKey`、`tsInputMethodIconFileKey`、`InputMethodConnectionName`、`InputMethodServerControllerClass=TryInputController`）、最小圖示資源、`Sources/main.swift`（強參照 `IMKServer` 與 `IMKCandidates`）與最小 `@objc(TryInputController)`
- [x] 撰寫 `build.sh`，固定順序為「編譯 → 組裝 `.app` → ad-hoc 簽章 → `plutil -lint` / `codesign --verify --strict` → 結束舊 process → 安裝至 `~/Library/Input Methods/TryInput.app`」；完成第一次實機載入驗證（系統切換得到且按鍵有 log）
- [x] 建立 `Resources/dict.json`（schema：`[String: [String]]`，一聲無調、輕聲 `˙` 放結尾），涵蓋固定測試音節與同音多字／單字／無結果案例
- [x] 實作 `Sources/BopomofoParser.swift`，完成大千式完整鍵位表（含 `u=ㄧ`、`j=ㄨ`、`m=ㄩ` 與 `, . / ; -` 韻母）、槽位覆蓋規則、正規化鍵值輸出與依「聲調→韻母→介音→聲母」退格
- [x] 實作 `Sources/Dictionary.swift`，讀取 app bundle 內的 `dict.json` 並提供單音節查詢介面
- [x] 新增 `Tests/parser_test.swift` 並以 `swiftc` 執行，驗證大千組字、退格、聲調正規化與查詞結果（脫離 IMK 可獨立測試）
- [x] 擴充 `Sources/InputController.swift`，實作 `Idle / Composing / Selecting` 三態狀態機：按 `ˊ ˇ ˋ ˙` 或 `Space` 立即查詞（0 筆保留＋提示音、1 筆直接上字、多筆開 `IMKCandidates`）、數字鍵／方向鍵／Enter 選字、`Backspace`／`Esc`、`Cmd/Ctrl/Option` 放行與失焦清理
- [x] 執行 `./build.sh` 更新安裝版本，並在 TextEdit 與瀏覽器輸入框完成端到端驗收（含固定鍵序、快捷鍵放行、切換 App／切換輸入法無殘留）

## 驗收條件

- 情境：當執行 `./build.sh` 時，就成功編譯並通過 `plutil -lint` 與 `codesign --verify --strict`，產出包含可執行檔、`Info.plist`、圖示與 `Contents/Resources/dict.json` 的 `~/Library/Input Methods/TryInput.app`
- 情境：當執行 `Tests/parser_test.swift` 時，以下固定測試案全部通過：`1 8 Space`→`ㄅㄚ`、`1 8 6`→`ㄅㄚˊ`、`s u 3`→`ㄋㄧˇ`、`5 j 4`→`ㄓㄨˋ`、`a 8 7`→`ㄇㄚ˙`
- 情境：當在 macOS「系統設定 → 鍵盤 → 輸入方式」切換到 `TryInput` 並於 TextEdit 按鍵時，`InputController` 確實被載入且能接收到按鍵事件（無閃退、無「選得到但沒反應」）
- 情境：當組字中依序輸入大千注音鍵，編輯區就顯示對應的帶底線注音 Marked Text
- 情境：當組字中按下 `6`/`3`/`4`/`7`（`ˊ ˇ ˋ ˙`）或 `Space`（一聲）立即查詞時：
  - 詞庫僅 1 筆候選，就直接上字並清空組字回到 Idle
  - 詞庫有多筆候選（如 `5 j 4`），就開啟 `IMKCandidates` 候選窗進入 Selecting，可用數字鍵或方向鍵＋`Enter`／`Space` 選出中文字上字，且不會重複上字
  - 詞庫查無結果，就保留組字並發出提示音，可用 `Backspace` 修改或 `Esc` 清除
- 情境：當處於組字中按下 `Backspace` 時，就依「聲調→韻母→介音→聲母」刪除最後一個符號；當組字中或選字中按下 `Esc` 時，就清空組字並關閉候選窗
- 情境：當組字緩衝為空時按下 `Enter`、`Space`、`Backspace`、`Esc` 或方向鍵，以及在任何狀態按下 `Cmd+C`/`Cmd+V` 等組合快捷鍵時，就全部放行給前景 App 處理
- 情境：當組字尚未送出時切換 App、切換輸入法或失焦，就清空當前組字並關閉候選窗，不在其他視窗殘留內容
