import Foundation

@main
enum ParserTestRunner {
    static func expect(_ condition: @autoclosure () -> Bool, _ message: String) {
        if !condition() {
            fputs("FAIL: \(message)\n", stderr)
            exit(1)
        }
    }

    static func composeSyllable(_ keys: String) -> BopomofoSyllable {
        var syllable = BopomofoSyllable()
        for ch in keys {
            BopomofoParser.apply(ch, to: &syllable)
        }
        return syllable
    }

    static func typeSentence(_ keys: String, composer: SentenceComposer) {
        for ch in keys {
            if BopomofoParser.isToneTrigger(ch) {
                composer.commitTone(ch)
            } else if BopomofoParser.isPhoneticKey(ch) {
                composer.appendPhonetic(ch)
            }
        }
    }

    static func main() {
        // 1. 單音節固定測試案
        expect(composeSyllable("18 ").normalized == "ㄅㄚ", "1 8 Space 應為 ㄅㄚ")
        expect(composeSyllable("186").normalized == "ㄅㄚˊ", "1 8 6 應為 ㄅㄚˊ")
        expect(composeSyllable("su3").normalized == "ㄋㄧˇ", "s u 3 應為 ㄋㄧˇ")
        expect(composeSyllable("5j4").normalized == "ㄓㄨˋ", "5 j 4 應為 ㄓㄨˋ")
        expect(composeSyllable("a87").normalized == "ㄇㄚ˙", "a 8 7 應為 ㄇㄚ˙")
        expect(composeSyllable("vu;3").normalized == "ㄒㄧㄤˇ", "v u ; 3 應為 ㄒㄧㄤˇ")
        expect(composeSyllable("5j/ ").normalized == "ㄓㄨㄥ", "5 j / Space 應為 ㄓㄨㄥ")
        expect(composeSyllable("2k7").normalized == "ㄉㄜ˙", "2 k 7 應為 ㄉㄜ˙")
        expect(composeSyllable("518").normalized == "ㄅㄚ", "同槽位聲母應由後者覆蓋")

        // 2. 載入大型 TSV 詞庫（使用獨立暫存子目錄，不污染真實使用者資料）
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("tryinput_test_\(UUID().uuidString)")
        try! FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        let tempFreqURL = tmpDir.appendingPathComponent("freq.json")
        let tempBigramURL = tmpDir.appendingPathComponent("bi.json")
        let tempTplURL = tmpDir.appendingPathComponent("tpl.json")
        let tempSentURL = tmpDir.appendingPathComponent("sent.json")
        let tempCfgURL = tmpDir.appendingPathComponent("cfg.json")
        defer {
            try? FileManager.default.removeItem(at: tmpDir)
        }

        let tsvURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("Resources/phrases.tsv")
        let dict = TryInputDictionary.loadTSV(from: tsvURL, userFreqURL: tempFreqURL, userBigramURL: tempBigramURL)

        // 3. 連續整句輸入測試
        let composer = SentenceComposer(dictionary: dict)
        typeSentence("rup wu0 wu0 fu4 cp3 cl3", composer: composer)
        let sentence = composer.composedText()
        print("Test sentence output: \(sentence)")
        expect(sentence == "今天天氣很好", "期望「今天天氣很好」，實際「\(sentence)」")

        // 4. 句中游標改字與高亮區間測試
        expect(composer.moveCursorLeft(), "游標應可左移")
        expect(composer.moveCursorLeft(), "游標應可再左移")
        let hi = composer.composedTextWithHighlight()
        expect(hi.highlightRange != nil, "游標所在處應有高亮區間")

        let midCandidates = composer.candidatesAtCursor()
        expect(!midCandidates.isEmpty, "句中候選不應為空")
        if let alt = midCandidates.first(where: { $0.length == 1 && $0.text != "氣" }) {
            composer.applyCandidate(alt, learn: false)
            let modified = composer.composedText()
            print("After mid-sentence edit: \(modified)")
            expect(modified.contains(alt.text), "句中改字後應包含 \(alt.text)")
            expect(modified.hasSuffix("很好"), "句中改字不應影響句尾「很好」")
        }

        // 5. 個人詞頻 + Bigram 自動學習測試
        composer.clear()
        typeSentence("su3", composer: composer)
        expect(composer.composedText() == "你", "預設 ㄋㄧˇ 應為「你」，實際「\(composer.composedText())」")
        let niCandidates = composer.candidatesAtCursor()
        if let her = niCandidates.first(where: { $0.text == "妳" }) {
            composer.applyCandidate(her, learn: true)
        } else {
            expect(false, "候選清單應包含「妳」")
        }
        composer.clear()
        typeSentence("su3", composer: composer)
        expect(composer.composedText() == "妳", "學習後再打 ㄋㄧˇ 應優先選「妳」，實際「\(composer.composedText())」")

        // Bigram 驗證：記錄前詞「今天」接 ㄊㄧㄢ -> 「天」，不應異常
        dict.recordSelection(key: "ㄋㄧˇ", text: "擬", previousText: "我")
        expect(dict.bestEntry("ㄋㄧˇ", previousText: "我")?.text == "擬", "Bigram 加權後「我」+ㄋㄧˇ應優先選「擬」")

        // 6. SmartFeatures 範本 / 數字快打 / 長句聯想測試（預設關閉長句記錄）
        let smartDefault = SmartFeatures(templatesURL: tempTplURL, sentencesURL: tempSentURL, configURL: tempCfgURL)
        smartDefault.recordSentence("這句不應該被預設記錄下來")
        expect(smartDefault.suggestSentence(forPrefix: "這句不應") == nil, "預設應關閉長句記錄")

        let smart = SmartFeatures(templatesURL: tempTplURL, sentencesURL: tempSentURL, configURL: tempCfgURL, saveSentencesEnabled: true)
        expect(smart.expandCommand("`num:12345") == "壹萬貳仟參佰肆拾伍元整", "大寫金額轉換錯誤: \(smart.expandCommand("`num:12345") ?? "nil")")
        expect(smart.expandCommand("`num:1005") == "壹仟零伍元整", "1005 轉換錯誤: \(smart.expandCommand("`num:1005") ?? "nil")")
        expect(smart.expandCommand("`num:10005") == "壹萬零伍元整", "10005 轉換錯誤: \(smart.expandCommand("`num:10005") ?? "nil")")
        expect(smart.expandCommand("`num:0") == "零元整", "0 元轉換錯誤")
        expect(smart.expandCommand("`num:10000000000000000") == nil, "超過上限金額應回傳 nil 而非越界崩潰")
        expect(smart.expandCommand("`num:1,,2") == nil, "非法千分位 1,,2 應回傳 nil")
        expect(smart.expandCommand("`num:1,234") == "壹仟貳佰參拾肆元整", "標準千分位 1,234 應正常轉換")
        expect(!SmartFeatures.toTraditionalAmount(Int64.min).isEmpty, "Int64.min 不應溢位崩潰")
        expect(smart.expandCommand("`fw:") == nil, "空 fw: 參數應回傳 nil")
        expect(smart.expandCommand("`fw:123ABC") == "１２３ＡＢＣ", "全形轉換錯誤")

        // 安全防護驗證：飽和加法與控制字元過濾（含 C1 / 行段分隔 / 全部 bidi / scalar 上限）
        expect(SecureFileStore.saturatingAdd(Int.max, 1) == 1_000_000, "飽和加法應防止 Int.max 溢位")
        expect(SecureFileStore.sanitizeOutput("hello\nrm -rf /\r\u{0007}\u{009B}\u{061C}\u{200E}\u{200F}\u{2028}\u{202E}!") == "hellorm -rf /!", "控制字元、C1 與全部 bidi 應被過濾")
        expect(SecureFileStore.sanitizeOutput(String(repeating: "A", count: 3_000)).unicodeScalars.count == 2_000, "輸出應限制於 2,000 scalar")
        expect(SecureFileStore.sanitizeOutput("a" + String(repeating: "\u{0301}", count: 2_500)).unicodeScalars.count == 2_000, "大量組合附加符號不應繞過 2,000 scalar 上限")

        // 持久化重載驗證（flush 後新實例應讀回先前學習資料）
        dict.flush()
        let reloaded = TryInputDictionary.loadTSV(from: tsvURL, userFreqURL: tempFreqURL, userBigramURL: tempBigramURL)
        expect(reloaded.bestEntry("ㄋㄧˇ")?.text == "妳", "重載後 ㄋㄧˇ 應仍優先選「妳」")
        expect(reloaded.bestEntry("ㄋㄧˇ", previousText: "我")?.text == "擬", "重載後 Bigram 「我」+ㄋㄧˇ應仍優先選「擬」")
        expect(smart.expandCommand("`sig") != nil, "預設 sig 範本應存在")
        expect(smart.expandCommand("`date")?.count == 10, "date 應為 yyyy-MM-dd")
        expect(smart.expandCommand("`time")?.count == 5, "time 應為 HH:mm")

        smart.recordSentence("今天天氣很好適合出去走走")
        expect(smart.suggestSentence(forPrefix: "今天天氣") == nil, "只出現 1 次的長句不應觸發聯想")
        smart.recordSentence("今天天氣很好適合出去走走")
        expect(smart.suggestSentence(forPrefix: "今天天氣") == "今天天氣很好適合出去走走", "出現 >=2 次的長句應觸發聯想")

        // 7. 詞內游標穩定度回歸測試（今天 -> 左移至「今│天」 -> 輸入 su -> 完成 3）
        composer.clear()
        typeSentence("rup wu0 ", composer: composer) // 今天
        expect(composer.composedText() == "今天", "前置應為「今天」")
        expect(composer.moveCursorLeft(), "應可左移到「今│天」")
        composer.appendPhonetic("s")
        composer.appendPhonetic("u")
        let typingMid = composer.composedTextWithHighlight()
        expect(typingMid.text == "今ㄋㄧ天" && typingMid.cursorUTF16 == 3, "詞內輸入 su 應為「今ㄋㄧ│天」且 cursorUTF16=3，實際「\(typingMid.text)」cursor=\(typingMid.cursorUTF16)")
        composer.commitTone("3")
        let afterMid = composer.composedTextWithHighlight()
        expect(afterMid.cursorUTF16 == 2, "詞內完成 3 後 cursorUTF16 應為 2，實際 \(afterMid.cursorUTF16)")

        // 8. 逐層 Backspace
        composer.clear()
        typeSentence("su3cl", composer: composer)
        expect(composer.backspace() && composer.composedText() == "妳ㄏ", "刪韻母後應為「妳ㄏ」")
        expect(composer.backspace() && composer.composedText() == "妳", "刪聲母後應為「妳」")
        expect(composer.backspace() && composer.isEmpty, "再刪一次應清空整句")

        print("ALL TESTS PASSED")
    }
}
