import Carbon
import Cocoa
import InputMethodKit
import os

private let inputLogger = Logger(subsystem: "local.lanss.inputmethod.TryInput", category: "Controller")

private enum InputState {
    case idle
    case composing
    case selecting
    case command // ` 開頭的常用範本 / 數字快打模式
}

private enum KeyCode {
    static let enter: UInt16 = 36
    static let tab: UInt16 = 48
    static let keypadEnter: UInt16 = 76
    static let backspace: UInt16 = 51
    static let escape: UInt16 = 53
    static let leftArrow: UInt16 = 123
    static let rightArrow: UInt16 = 124
    static let downArrow: UInt16 = 125
    static let upArrow: UInt16 = 126
}

@objc(TryInputController)
final class TryInputController: IMKInputController {
    private let composer = SentenceComposer(dictionary: AppContext.shared.dictionary)
    private var state: InputState = .idle
    private var commandBuffer: String = ""
    private var pendingSuggestion: String?
    private var isProofreading: Bool = false
    private var proofreadRequestID: Int = 0
    private var candidateOptions: [CandidateOption] = []
    private var candidateStrings: [String] = []
    private var selectedIndex: Int = 0
    private weak var lastClient: IMKTextInput?

    private var isEnglishMode: Bool = false
    private var shiftPressedAlone: Bool = false
    private var lastShiftDown: Bool = false
    private var sawSecureInputDuringComposition: Bool = false

    private static let ctrlPunctuationMap: [String: String] = [
        ",": "，",
        ".": "。",
        "/": "？",
        "'": "、",
        ";": "；",
        "1": "！",
        "[": "「",
        "]": "」"
    ]

    /// 實體 keyCode 備援（避免部分 App 在 Ctrl 組合鍵下改變 charactersIgnoringModifiers）
    private static let ctrlPunctuationKeyCodes: [UInt16: String] = [
        43: "，", // ,
        47: "。", // .
        44: "？", // /
        39: "、", // '
        41: "；", // ;
        18: "！", // 1
        33: "「", // [
        30: "」"  // ]
    ]

    private static let shiftPunctuationMap: [String: String] = [
        "<": "，",
        ">": "。",
        "?": "？",
        "\"": "、",
        ":": "：",
        "!": "！",
        "{": "「",
        "}": "」",
        "(": "（",
        ")": "）"
    ]

    private var candidatePanel: CandidatePanel {
        AppContext.shared.candidatePanel
    }

    private var modeIndicator: ModeIndicator {
        AppContext.shared.modeIndicator
    }

    private var smartFeatures: SmartFeatures {
        AppContext.shared.smartFeatures
    }

    private var aiProofreader: AIProofreader {
        AppContext.shared.aiProofreader
    }

    override func recognizedEvents(_ sender: Any!) -> Int {
        let mask: NSEvent.EventTypeMask = [.keyDown, .flagsChanged]
        return Int(mask.rawValue)
    }

    override func handle(_ event: NSEvent!, client sender: Any!) -> Bool {
        guard let event = event else {
            return false
        }
        return dispatchEvent(event, client: sender)
    }

    private func dispatchEvent(_ event: NSEvent, client sender: Any!) -> Bool {
        if IsSecureEventInputEnabled() {
            sawSecureInputDuringComposition = true
        }
        if event.type == .flagsChanged {
            return handleFlagsChanged(event, client: sender as? IMKTextInput)
        }

        guard event.type == .keyDown else {
            return false
        }

        if event.modifierFlags.contains(.shift) {
            shiftPressedAlone = false
        }

        guard let textClient = sender as? IMKTextInput else {
            return false
        }
        lastClient = textClient

        let chars = event.charactersIgnoringModifiers ?? ""
        let rawChars = event.characters ?? ""
        let flags = event.modifierFlags
        let keyCode = event.keyCode
        let bypassFlags: NSEvent.ModifierFlags = [.command, .control, .option]

        // 範本 / 數字快打命令模式（快捷鍵優先放行，不吞 Cmd+C / Cmd+V）
        if state == .command {
            if !flags.intersection(bypassFlags).isEmpty {
                return false
            }
            return handleCommand(keyCode: keyCode, rawChars: rawChars, client: textClient)
        }

        // 英文模式：仍允許 ` 觸發範本與數字快打，其餘直接放行
        if isEnglishMode {
            if flags.intersection(bypassFlags).isEmpty && rawChars == "`" {
                enterCommandMode(client: textClient)
                return true
            }
            return false
        }

        // 中文模式下：Ctrl + 標點 → 全形標點（優先比對字元，備援比對實體 keyCode）
        if flags.contains(.control) && !flags.contains(.command) && !flags.contains(.option) {
            if flags.contains(.shift), chars == ";" || rawChars == ":" || keyCode == 41 {
                commitTextWithPunctuation("：", client: textClient)
                return true
            }
            if let punct = Self.ctrlPunctuationMap[chars] ?? Self.ctrlPunctuationKeyCodes[keyCode] {
                commitTextWithPunctuation(punct, client: textClient)
                return true
            }
            return false
        }

        // 中文模式下：Option + ; → 全形分號 ；（避免部分終端機攔截 Ctrl + ;）
        if flags.contains(.option) && !flags.contains(.command) && !flags.contains(.control) {
            if keyCode == 41 || chars == ";" {
                let punct = flags.contains(.shift) ? "：" : "；"
                commitTextWithPunctuation(punct, client: textClient)
                return true
            }
        }

        // 中文組字模式下：Option + Enter → macOS 內建 FoundationModels 本機整句校字
        if state == .composing
            && flags.contains(.option)
            && !flags.contains(.command)
            && !flags.contains(.control)
            && (keyCode == KeyCode.enter || keyCode == KeyCode.keypadEnter) {
            triggerAIProofread(client: textClient)
            return true
        }

        // Cmd / Ctrl / Option 組合快捷鍵一律放行給前景 App
        if !flags.intersection(bypassFlags).isEmpty {
            return false
        }

        // 反引號 ` 進入常用範本 / 數字快打模式
        if rawChars == "`" && state == .idle {
            enterCommandMode(client: textClient)
            return true
        }

        // 中文模式下：Shift + 標點 → 全形標點
        if flags.contains(.shift) {
            if let punct = Self.shiftPunctuationMap[rawChars] {
                commitTextWithPunctuation(punct, client: textClient)
                return true
            }
        }

        let firstChar = chars.first

        switch state {
        case .idle:
            return handleIdle(firstChar: firstChar, client: textClient)
        case .composing:
            return handleComposing(keyCode: keyCode, firstChar: firstChar, client: textClient)
        case .selecting:
            return handleSelecting(keyCode: keyCode, firstChar: firstChar, client: textClient)
        case .command:
            return true
        }
    }

    // MARK: - Mode Switching & Command Mode

    private func handleFlagsChanged(_ event: NSEvent, client: IMKTextInput?) -> Bool {
        let keyCode = event.keyCode
        let isShiftKey = (keyCode == 56 || keyCode == 60)
        guard isShiftKey else { return false }

        let shiftNowDown = event.modifierFlags.contains(.shift)
        if shiftNowDown && !lastShiftDown {
            lastShiftDown = true
            shiftPressedAlone = true
        } else if !shiftNowDown && lastShiftDown {
            lastShiftDown = false
            if shiftPressedAlone {
                shiftPressedAlone = false
                toggleEnglishMode(client: client ?? lastClient)
            }
        }
        return false
    }

    private func toggleEnglishMode(client: IMKTextInput?) {
        if !isEnglishMode, let client = client, !composer.isEmpty {
            composer.finalizeCurrentSyllableIfNeeded()
            commitSentence(composer.composedText(), client: client)
        }
        if state == .command {
            resetState(client: client)
        }
        isEnglishMode.toggle()
        let charIdx = composer.composedTextWithHighlight().cursorUTF16
        modeIndicator.show(isEnglish: isEnglishMode, near: client, characterIndex: charIdx)
        inputLogger.info("TryInput mode switched: isEnglishMode=\(self.isEnglishMode, privacy: .public)")
    }

    private func enterCommandMode(client: IMKTextInput) {
        commandBuffer = "`"
        state = .command
        updateCommandMarkedText(client: client)
    }

    private func handleCommand(keyCode: UInt16, rawChars: String, client: IMKTextInput) -> Bool {
        if keyCode == KeyCode.escape {
            proofreadRequestID += 1
            isProofreading = false
            resetState(client: client)
            return true
        }
        if keyCode == KeyCode.backspace {
            _ = commandBuffer.popLast()
            if commandBuffer.isEmpty {
                resetState(client: client)
            } else {
                updateCommandMarkedText(client: client)
            }
            return true
        }
        if keyCode == KeyCode.enter || keyCode == KeyCode.keypadEnter || rawChars == " " {
            let lower = commandBuffer.lowercased()
            if lower == "`clearhistory" {
                AppContext.shared.dictionary.clearLearnedData()
                smartFeatures.clearSentences()
                resetState(client: client)
                return true
            }
            if lower == "`senton" {
                smartFeatures.setSaveSentencesEnabled(true)
                resetState(client: client)
                modeIndicator.show(isEnglish: isEnglishMode, near: client)
                return true
            }
            if lower == "`sentoff" {
                smartFeatures.setSaveSentencesEnabled(false)
                resetState(client: client)
                return true
            }
            if let expanded = smartFeatures.expandCommand(commandBuffer) {
                commitRawText(expanded, client: client)
            } else if commandBuffer == "`" {
                commitRawText("`", client: client)
            } else {
                commitRawText(commandBuffer, client: client)
            }
            return true
        }
        // 只接受可列印 ASCII 字元，並限制指令緩衝上限 64 字元
        if commandBuffer.count < 64,
           let scalar = rawChars.unicodeScalars.first,
           rawChars.count == 1,
           scalar.value >= 0x21 && scalar.value <= 0x7E {
            commandBuffer += rawChars
            updateCommandMarkedText(client: client)
            return true
        }
        return true
    }

    private func updateCommandMarkedText(client: IMKTextInput) {
        let attr = NSAttributedString(
            string: commandBuffer,
            attributes: [.underlineStyle: NSUnderlineStyle.thick.rawValue]
        )
        let cursor = NSRange(location: commandBuffer.utf16.count, length: 0)
        client.setMarkedText(attr, selectionRange: cursor, replacementRange: NSRange(location: NSNotFound, length: NSNotFound))
    }

    private func commitTextWithPunctuation(_ punctuation: String, client: IMKTextInput) {
        if !composer.isEmpty {
            composer.finalizeCurrentSyllableIfNeeded()
            let combined = composer.composedText() + punctuation
            commitSentence(combined, client: client)
        } else {
            client.insertText(punctuation, replacementRange: NSRange(location: NSNotFound, length: NSNotFound))
        }
    }

    // MARK: - State Handlers

    private func handleIdle(firstChar: Character?, client: IMKTextInput) -> Bool {
        guard let ch = firstChar, BopomofoParser.isPhoneticKey(ch) else {
            return false
        }
        composer.appendPhonetic(ch)
        state = .composing
        updateMarkedText(client: client)
        return true
    }

    private func handleComposing(keyCode: UInt16, firstChar: Character?, client: IMKTextInput) -> Bool {
        // 若正在預覽長句聯想：Enter/Tab 確認送出，Esc/Backspace 取消預覽回到原組字
        if let suggestion = pendingSuggestion {
            if keyCode == KeyCode.enter || keyCode == KeyCode.keypadEnter || keyCode == KeyCode.tab {
                pendingSuggestion = nil
                commitSentence(suggestion, client: client)
                return true
            }
            if keyCode == KeyCode.escape || keyCode == KeyCode.backspace {
                pendingSuggestion = nil
                updateMarkedText(client: client)
                return true
            }
            // 其他按鍵先取消預覽，再正常處理該按鍵
            pendingSuggestion = nil
        }

        if keyCode == KeyCode.escape {
            proofreadRequestID += 1
            isProofreading = false
            resetState(client: client)
            return true
        }

        if keyCode == KeyCode.backspace {
            _ = composer.backspace()
            if composer.isEmpty {
                resetState(client: client)
            } else {
                updateMarkedText(client: client)
            }
            return true
        }

        // Tab：長句聯想「先預覽、再確認」，不盲送進前景 App
        if keyCode == KeyCode.tab {
            if composer.isTypingSyllable {
                NSSound.beep()
                return true
            }
            let currentText = composer.bestSentence()
            if let suggested = smartFeatures.suggestSentence(forPrefix: currentText) {
                pendingSuggestion = suggested
                let attr = NSMutableAttributedString(
                    string: suggested,
                    attributes: [
                        .underlineStyle: NSUnderlineStyle.patternDash.rawValue | NSUnderlineStyle.single.rawValue,
                        .backgroundColor: NSColor.selectedTextBackgroundColor.withAlphaComponent(0.22)
                    ]
                )
                client.setMarkedText(attr, selectionRange: NSRange(location: suggested.utf16.count, length: 0), replacementRange: NSRange(location: NSNotFound, length: NSNotFound))
                return true
            }
            NSSound.beep()
            return true
        }

        if keyCode == KeyCode.leftArrow {
            if composer.moveCursorLeft() {
                updateMarkedText(client: client)
            }
            return true
        }

        if keyCode == KeyCode.rightArrow {
            if composer.moveCursorRight() {
                updateMarkedText(client: client)
            }
            return true
        }

        if keyCode == KeyCode.enter || keyCode == KeyCode.keypadEnter {
            composer.finalizeCurrentSyllableIfNeeded()
            commitSentence(composer.composedText(), client: client)
            return true
        }

        if keyCode == KeyCode.downArrow {
            if composer.isTypingSyllable {
                return true
            }
            if composer.hasCompletedSyllables {
                openCandidates(client: client)
                return true
            }
            return false
        }

        guard let ch = firstChar else {
            return false
        }

        if BopomofoParser.isToneTrigger(ch) {
            if composer.completedSyllables.count >= SentenceComposer.maxSyllables {
                NSSound.beep()
                return true
            }
            if composer.commitTone(ch) {
                updateMarkedText(client: client)
                return true
            }
            return false
        }

        if BopomofoParser.isPhoneticKey(ch) {
            composer.appendPhonetic(ch)
            updateMarkedText(client: client)
            return true
        }

        if !composer.isEmpty {
            composer.finalizeCurrentSyllableIfNeeded()
            commitSentence(composer.composedText(), client: client)
        }
        return false
    }

    private func handleSelecting(keyCode: UInt16, firstChar: Character?, client: IMKTextInput) -> Bool {
        if keyCode == KeyCode.escape || keyCode == KeyCode.backspace {
            closeCandidatesToComposing(client: client)
            return true
        }

        if keyCode == KeyCode.downArrow {
            if !candidateOptions.isEmpty {
                selectedIndex = (selectedIndex + 1) % candidateOptions.count
                let charIdx = composer.composedTextWithHighlight().cursorUTF16
                candidatePanel.show(candidates: candidateStrings, selectedIndex: selectedIndex, near: client, characterIndex: charIdx)
            }
            return true
        }

        if keyCode == KeyCode.upArrow {
            if !candidateOptions.isEmpty {
                selectedIndex = (selectedIndex - 1 + candidateOptions.count) % candidateOptions.count
                let charIdx = composer.composedTextWithHighlight().cursorUTF16
                candidatePanel.show(candidates: candidateStrings, selectedIndex: selectedIndex, near: client, characterIndex: charIdx)
            }
            return true
        }

        if keyCode == KeyCode.leftArrow {
            // 先完成狀態切換，最後只呼叫一次 updateMarkedText + show，避免重複 IMK 通訊
            candidatePanel.hide()
            candidateOptions = []
            candidateStrings = []
            selectedIndex = 0
            state = .composing
            _ = composer.moveCursorLeft()
            openCandidates(client: client)
            return true
        }

        if keyCode == KeyCode.rightArrow {
            candidatePanel.hide()
            candidateOptions = []
            candidateStrings = []
            selectedIndex = 0
            state = .composing
            _ = composer.moveCursorRight()
            openCandidates(client: client)
            return true
        }

        if keyCode == KeyCode.enter || keyCode == KeyCode.keypadEnter || firstChar == " " {
            applySelectedCandidate(client: client)
            return true
        }

        if let ch = firstChar, let digit = Int(String(ch)), digit >= 1 && digit <= 9 {
            let pageStart = (selectedIndex / CandidatePanel.pageSize) * CandidatePanel.pageSize
            let targetIndex = pageStart + (digit - 1)
            if targetIndex < candidateOptions.count {
                applyCandidate(candidateOptions[targetIndex], client: client)
                return true
            }
            NSSound.beep()
            return true
        }

        if let ch = firstChar, BopomofoParser.isPhoneticKey(ch) {
            closeCandidatesToComposing(client: client)
            composer.appendPhonetic(ch)
            updateMarkedText(client: client)
            return true
        }

        // 其他按鍵（如 Tab、非注音鍵）：先關閉候選窗回到組字並放行，不吞事件
        closeCandidatesToComposing(client: client)
        return false
    }

    // MARK: - Candidates & Commit

    private func openCandidates(client: IMKTextInput) {
        let options = composer.candidatesAtCursor()
        guard !options.isEmpty else {
            NSSound.beep()
            return
        }
        candidateOptions = options
        candidateStrings = options.map(\.text)
        selectedIndex = 0
        state = .selecting

        candidatePanel.onSelectIndex = { [weak self] idx in
            guard let self = self, let activeClient = self.lastClient else { return }
            if idx >= 0 && idx < self.candidateOptions.count {
                self.applyCandidate(self.candidateOptions[idx], client: activeClient)
            }
        }

        updateMarkedText(client: client)
        let charIdx = composer.composedTextWithHighlight().cursorUTF16
        candidatePanel.show(candidates: candidateStrings, selectedIndex: selectedIndex, near: client, characterIndex: charIdx)
    }

    private func applySelectedCandidate(client: IMKTextInput) {
        guard state == .selecting, !candidateOptions.isEmpty else {
            closeCandidatesToComposing(client: client)
            return
        }
        let safeIndex = min(max(0, selectedIndex), candidateOptions.count - 1)
        applyCandidate(candidateOptions[safeIndex], client: client)
    }

    private func applyCandidate(_ option: CandidateOption, client: IMKTextInput) {
        let canLearn = !IsSecureEventInputEnabled() && !sawSecureInputDuringComposition
        composer.applyCandidate(option, learn: canLearn)
        closeCandidatesToComposing(client: client)
    }

    private func closeCandidatesToComposing(client: IMKTextInput) {
        candidatePanel.hide()
        candidateOptions = []
        candidateStrings = []
        selectedIndex = 0
        state = composer.isEmpty ? .idle : .composing
        updateMarkedText(client: client)
    }

    private func commitSentence(_ text: String, client: IMKTextInput) {
        let canLearn = !IsSecureEventInputEnabled() && !sawSecureInputDuringComposition
        if canLearn {
            composer.learnCurrentSentence()
        }
        commitRawText(text, client: client)
        if canLearn && !text.isEmpty {
            smartFeatures.recordSentence(text)
        }
    }

    private func commitRawText(_ text: String, client: IMKTextInput) {
        candidatePanel.hide()
        if !text.isEmpty {
            client.insertText(text, replacementRange: NSRange(location: NSNotFound, length: NSNotFound))
        }
        composer.clear()
        commandBuffer = ""
        pendingSuggestion = nil
        isProofreading = false
        proofreadRequestID += 1
        candidateOptions = []
        candidateStrings = []
        selectedIndex = 0
        sawSecureInputDuringComposition = false
        state = .idle
    }

    private func triggerAIProofread(client: IMKTextInput) {
        // 安全輸入或組字期間曾啟用 Secure Input 時，絕對不送出給 AI
        guard !IsSecureEventInputEnabled() && !sawSecureInputDuringComposition else {
            NSSound.beep()
            return
        }
        guard !composer.isTypingSyllable, composer.hasCompletedSyllables else {
            NSSound.beep()
            return
        }
        guard aiProofreader.isAvailable else {
            NSSound.beep()
            return
        }

        let sourceText = composer.bestSentence()
        guard !sourceText.isEmpty else { return }

        proofreadRequestID += 1
        let reqID = proofreadRequestID
        isProofreading = true
        pendingSuggestion = nil
        updateMarkedText(client: client)

        aiProofreader.proofread(sourceText) { [weak self] corrected in
            guard let self = self,
                  self.proofreadRequestID == reqID,
                  self.state == .composing,
                  let activeClient = self.lastClient else {
                return
            }
            self.isProofreading = false
            guard let corrected = corrected, !corrected.isEmpty else {
                NSSound.beep()
                self.updateMarkedText(client: activeClient)
                return
            }
            self.pendingSuggestion = corrected
            let attr = NSMutableAttributedString(
                string: corrected,
                attributes: [
                    .underlineStyle: NSUnderlineStyle.patternDash.rawValue | NSUnderlineStyle.single.rawValue,
                    .backgroundColor: NSColor.selectedTextBackgroundColor.withAlphaComponent(0.22)
                ]
            )
            activeClient.setMarkedText(
                attr,
                selectionRange: NSRange(location: corrected.utf16.count, length: 0),
                replacementRange: NSRange(location: NSNotFound, length: NSNotFound)
            )
        }
    }

    private func updateMarkedText(client: IMKTextInput) {
        let (rawText, cursorUTF16, highlightRange) = composer.composedTextWithHighlight()
        let text = isProofreading ? (rawText + " ⋯") : rawText
        let attr = NSMutableAttributedString(
            string: text,
            attributes: [.underlineStyle: NSUnderlineStyle.single.rawValue]
        )
        // 只在「選字中」或「游標明確停在句中」時高亮目標區間，避免一般打字視覺跳動
        let isEditingMiddle = composer.cursorIndex < composer.completedSyllables.count
        if (state == .selecting || isEditingMiddle),
           let hi = highlightRange,
           hi.location + hi.length <= text.utf16.count {
            attr.addAttributes([
                .underlineStyle: NSUnderlineStyle.thick.rawValue,
                .backgroundColor: NSColor.selectedTextBackgroundColor.withAlphaComponent(0.35)
            ], range: hi)
        }
        let cursor = NSRange(location: cursorUTF16, length: 0)
        client.setMarkedText(attr, selectionRange: cursor, replacementRange: NSRange(location: NSNotFound, length: NSNotFound))
    }

    private func resetState(client: IMKTextInput?) {
        let hadComposition = !composer.isEmpty || !commandBuffer.isEmpty || state != .idle
        candidatePanel.hide()
        composer.clear()
        commandBuffer = ""
        pendingSuggestion = nil
        isProofreading = false
        proofreadRequestID += 1
        candidateOptions = []
        candidateStrings = []
        selectedIndex = 0
        sawSecureInputDuringComposition = false
        state = .idle
        // 只有在確實有未送出組字時才清空 Marked Text，避免干擾 LINE/Qt 等非原生 App 的焦點與滑鼠點擊
        if hadComposition, let client = client {
            client.setMarkedText("", selectionRange: NSRange(location: 0, length: 0), replacementRange: NSRange(location: NSNotFound, length: NSNotFound))
        }
    }

    // MARK: - Lifecycle Cleanup

    override func activateServer(_ sender: Any!) {
        super.activateServer(sender)
        lastShiftDown = false
        shiftPressedAlone = false
        lastClient = sender as? IMKTextInput
    }

    override func commitComposition(_ sender: Any!) {
        let client = (sender as? IMKTextInput) ?? lastClient
        if let client = client, !composer.isEmpty {
            composer.finalizeCurrentSyllableIfNeeded()
            commitSentence(composer.composedText(), client: client)
        } else {
            candidatePanel.hide()
            commandBuffer = ""
            candidateOptions = []
            candidateStrings = []
            selectedIndex = 0
            state = .idle
        }
    }

    override func deactivateServer(_ sender: Any!) {
        // 滑鼠點擊其他視窗／按鈕時絕不對舊 client 做阻塞性 insertText，
        // 立即隱藏所有浮動視窗並清空狀態，避免吃掉滑鼠點擊事件。
        candidatePanel.hide()
        modeIndicator.hide()
        composer.clear()
        commandBuffer = ""
        pendingSuggestion = nil
        isProofreading = false
        proofreadRequestID += 1
        candidateOptions = []
        candidateStrings = []
        selectedIndex = 0
        sawSecureInputDuringComposition = false
        state = .idle
        lastClient = nil
        super.deactivateServer(sender)
    }
}
