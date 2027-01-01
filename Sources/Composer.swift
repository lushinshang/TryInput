import Foundation

struct CandidateOption: Equatable {
    let key: String
    let text: String
    let startIndex: Int
    let length: Int
}

struct ComposedSegment: Equatable {
    let text: String
    let startIndex: Int
    let length: Int
}

/// 多音節連續組字與 Viterbi 自動選字引擎（支援句中游標改字與個人詞頻學習）
final class SentenceComposer {
    static let maxSyllables = 128
    private let dictionary: TryInputDictionary
    private(set) var completedSyllables: [String] = []
    private(set) var currentSyllable = BopomofoSyllable()

    /// 已完成音節游標位置（0 ... completedSyllables.count）
    private(set) var cursorIndex: Int = 0

    /// 使用者手動指定的覆蓋：key 為起始音節索引，value 為 (長度, 文字)
    private var overrides: [Int: (length: Int, text: String)] = [:]
    /// 快取 Viterbi 斷詞結果，避免打半截注音時重複計算整句
    private var cachedSegments: [ComposedSegment]?

    private func invalidateCache() {
        cachedSegments = nil
    }

    init(dictionary: TryInputDictionary) {
        self.dictionary = dictionary
    }

    var isEmpty: Bool {
        completedSyllables.isEmpty && currentSyllable.isEmpty
    }

    var hasCompletedSyllables: Bool {
        !completedSyllables.isEmpty
    }

    var isTypingSyllable: Bool {
        !currentSyllable.isEmpty
    }

    func appendPhonetic(_ ch: Character) {
        BopomofoParser.apply(ch, to: &currentSyllable)
    }

    /// 套用聲調並把當前音節插入到游標位置（支援在句子中間補字）
    @discardableResult
    func commitTone(_ ch: Character) -> Bool {
        guard !currentSyllable.isEmpty else { return false }
        BopomofoParser.apply(ch, to: &currentSyllable)
        insertSyllableAtCursor(currentSyllable.normalized)
        currentSyllable.clear()
        return true
    }

    /// 不改變調號直接完成當前音節
    @discardableResult
    func finalizeCurrentSyllableIfNeeded() -> Bool {
        guard !currentSyllable.isEmpty else { return false }
        insertSyllableAtCursor(currentSyllable.normalized)
        currentSyllable.clear()
        return true
    }

    private func insertSyllableAtCursor(_ syllable: String) {
        guard completedSyllables.count < Self.maxSyllables else { return }
        let pos = min(max(0, cursorIndex), completedSyllables.count)
        completedSyllables.insert(syllable, at: pos)
        // 平移或移除受影響的手動覆蓋
        var updated: [Int: (length: Int, text: String)] = [:]
        for (start, val) in overrides {
            let end = start + val.length
            if end <= pos {
                updated[start] = val
            } else if start >= pos {
                updated[start + 1] = val
            }
            // 跨過插入點的覆蓋直接清除讓 Viterbi 重算
        }
        overrides = updated
        cursorIndex = pos + 1
        invalidateCache()
    }

    @discardableResult
    func moveCursorLeft() -> Bool {
        guard !isTypingSyllable, cursorIndex > 0 else { return false }
        cursorIndex -= 1
        return true
    }

    @discardableResult
    func moveCursorRight() -> Bool {
        guard !isTypingSyllable, cursorIndex < completedSyllables.count else { return false }
        cursorIndex += 1
        return true
    }

    /// Backspace：先刪當前正在打的注音符號；若無，則刪游標前一個已完成音節
    @discardableResult
    func backspace() -> Bool {
        if !currentSyllable.isEmpty {
            _ = currentSyllable.removeLast()
            return true
        }
        guard cursorIndex > 0 && !completedSyllables.isEmpty else {
            return false
        }
        let removePos = cursorIndex - 1
        completedSyllables.remove(at: removePos)
        var updated: [Int: (length: Int, text: String)] = [:]
        for (start, val) in overrides {
            let end = start + val.length
            if end <= removePos {
                updated[start] = val
            } else if start > removePos {
                updated[start - 1] = val
            }
            // 包含被刪音節的覆蓋清除
        }
        overrides = updated
        cursorIndex = removePos
        invalidateCache()
        return true
    }

    func clear() {
        completedSyllables.removeAll()
        currentSyllable.clear()
        overrides.removeAll()
        cursorIndex = 0
        invalidateCache()
    }

    func composedText() -> String {
        return composedTextWithHighlight().text
    }

    /// 回傳整句文字與游標（UTF-16 offset），與 composedTextWithHighlight 共用單一來源
    func composedTextWithCursor() -> (text: String, cursorUTF16: Int) {
        let info = composedTextWithHighlight()
        return (info.text, info.cursorUTF16)
    }

    func bestSentence() -> String {
        return bestSegments().map(\.text).joined()
    }

    func bestSegments() -> [ComposedSegment] {
        if let cached = cachedSegments {
            return cached
        }
        let n = completedSyllables.count
        if n == 0 {
            cachedSegments = []
            return []
        }

        let negInf = -1e18
        var dp = Array(repeating: negInf, count: n + 1)
        var back = Array(repeating: (prev: 0, text: ""), count: n + 1)
        dp[0] = 0.0

        let maxLen = dictionary.maxPhraseLength

        for i in 0..<n {
            guard dp[i] > negInf / 2 else { continue }

            if let ov = overrides[i], i + ov.length <= n {
                let end = i + ov.length
                let score = dp[i] + 100.0
                if score > dp[end] {
                    dp[end] = score
                    back[end] = (i, ov.text)
                }
                continue
            }

            var matchedAny = false
            let upper = min(n, i + maxLen)
            for j in (i + 1)...upper {
                if j > i + 1 && overrides[j - 1] != nil {
                    break
                }
                let key = completedSyllables[i..<j].joined(separator: "-")
                let prevText = i > 0 ? back[i].text : nil
                if let entry = dictionary.bestEntry(key, previousText: prevText) {
                    matchedAny = true
                    let candidateScore = dp[i] + entry.score
                    if candidateScore > dp[j] {
                        dp[j] = candidateScore
                        back[j] = (i, entry.text)
                    }
                }
            }

            if !matchedAny {
                let fallbackScore = dp[i] - 30.0
                if fallbackScore > dp[i + 1] {
                    dp[i + 1] = fallbackScore
                    back[i + 1] = (i, completedSyllables[i])
                }
            }
        }

        var segments: [ComposedSegment] = []
        var cursor = n
        while cursor > 0 {
            let step = back[cursor]
            segments.append(ComposedSegment(text: step.text, startIndex: step.prev, length: cursor - step.prev))
            cursor = step.prev
        }
        let result = Array(segments.reversed())
        cachedSegments = result
        return result
    }

    /// 計算目前整句、游標位置與「游標當下對應文字區間」（供粗底線視覺提示）
    /// 若游標落在多字詞內部，依音節位置切割該詞再插入注音，避免游標先跳詞尾再跳回詞中
    func composedTextWithHighlight() -> (text: String, cursorUTF16: Int, highlightRange: NSRange?) {
        let segments = bestSegments()
        var text = ""
        var cursorUTF16 = 0
        var highlightRange: NSRange?
        var insertedCurrent = false
        let anchorEnd = cursorIndex > 0 ? cursorIndex : 1
        let typing = currentSyllable.normalized

        for seg in segments {
            let segEnd = seg.startIndex + seg.length
            if !insertedCurrent && cursorIndex <= seg.startIndex {
                text += typing
                cursorUTF16 = text.utf16.count
                insertedCurrent = true
            }

            let wordStartUTF16 = text.utf16.count

            if !insertedCurrent && cursorIndex > seg.startIndex && cursorIndex < segEnd {
                let offsetInSeg = cursorIndex - seg.startIndex
                let chars = Array(seg.text)
                let splitPos = min(max(0, offsetInSeg), chars.count)
                text += String(chars[0..<splitPos])
                text += typing
                cursorUTF16 = text.utf16.count
                text += String(chars[splitPos..<chars.count])
                insertedCurrent = true
                if typing.isEmpty && anchorEnd > seg.startIndex && anchorEnd <= segEnd {
                    highlightRange = NSRange(location: wordStartUTF16, length: seg.text.utf16.count)
                }
            } else {
                text += seg.text
                let wordLenUTF16 = seg.text.utf16.count
                if anchorEnd > seg.startIndex && anchorEnd <= segEnd && typing.isEmpty {
                    highlightRange = NSRange(location: wordStartUTF16, length: wordLenUTF16)
                }
                if !insertedCurrent && cursorIndex == segEnd {
                    text += typing
                    cursorUTF16 = text.utf16.count
                    insertedCurrent = true
                }
            }
        }

        if !insertedCurrent {
            text += typing
            cursorUTF16 = text.utf16.count
        }
        return (text, cursorUTF16, highlightRange)
    }

    /// 產生當前游標處的候選清單（若游標在句中，改游標前那個音節／詞；若在索引 0，改第一個）
    func candidatesAtCursor() -> [CandidateOption] {
        let n = completedSyllables.count
        guard n > 0 else { return [] }

        let anchorEnd = cursorIndex > 0 ? cursorIndex : 1
        let segments = bestSegments()
        var options: [CandidateOption] = []
        var seen = Set<String>()
        let maxLen = min(dictionary.maxPhraseLength, anchorEnd)

        for len in stride(from: maxLen, through: 1, by: -1) {
            let start = anchorEnd - len
            let key = completedSyllables[start..<anchorEnd].joined(separator: "-")
            let prevText = segments.last(where: { $0.startIndex + $0.length <= start })?.text
            let entries = dictionary.lookupEntries(key, previousText: prevText)
            for entry in entries {
                let sig = "\(len):\(entry.text)"
                if !seen.contains(sig) {
                    seen.insert(sig)
                    options.append(CandidateOption(key: key, text: entry.text, startIndex: start, length: len))
                }
            }
        }
        return options
    }

    /// 向後相容的句尾候選查詢
    func candidatesAtEnd() -> [CandidateOption] {
        let saved = cursorIndex
        cursorIndex = completedSyllables.count
        let result = candidatesAtCursor()
        cursorIndex = saved
        return result
    }

    /// 套用使用者從候選窗選擇的字／詞，並寫入個人學習記錄（手動改字權重 +2，含 Bigram 上下文）
    func applyCandidate(_ option: CandidateOption, learn: Bool = true) {
        let optEnd = option.startIndex + option.length
        overrides = overrides.filter { start, value in
            let end = start + value.length
            return end <= option.startIndex || start >= optEnd
        }
        overrides[option.startIndex] = (length: option.length, text: option.text)
        invalidateCache()
        if learn {
            // 先重算斷詞後再抓緊鄰前詞，避免拆開多字詞選字時 Bigram 前詞錯置
            let prevText = bestSegments().last(where: { $0.startIndex + $0.length <= option.startIndex })?.text
            dictionary.recordSelection(key: option.key, text: option.text, previousText: prevText, weight: 2)
        }
    }

    /// 整句送出時，自動把本次組出的字詞批次累計頻率（+1），越常打的詞越穩
    func learnCurrentSentence() {
        let segments = bestSegments()
        guard !segments.isEmpty else { return }
        var batch: [(key: String, text: String, previousText: String?)] = []
        batch.reserveCapacity(segments.count)

        var prevText: String?
        for seg in segments {
            let end = seg.startIndex + seg.length
            guard end <= completedSyllables.count else { continue }
            let key = completedSyllables[seg.startIndex..<end].joined(separator: "-")
            // 跳過未匹配而原樣保留的純注音 fallback
            if seg.length == 1 && seg.text == key {
                prevText = nil
                continue
            }
            batch.append((key: key, text: seg.text, previousText: prevText))
            prevText = seg.text
        }
        dictionary.recordBatch(batch)
    }
}
