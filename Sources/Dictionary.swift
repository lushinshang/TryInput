import Foundation

struct DictEntry: Equatable {
    let text: String
    let score: Double
}

final class TryInputDictionary {
    private let entries: [String: [DictEntry]]
    let maxPhraseLength: Int

    /// 個人學習記錄：key(注音) -> text(字詞) -> 被手動選擇的次數
    private var userFreq: [String: [String: Int]] = [:]
    /// 個人前後文學習（簡易 Bigram）："prevText\tkey" -> text -> 次數
    private var userBigram: [String: [String: Int]] = [:]
    private let userFreqURL: URL?
    private let userBigramURL: URL?
    private let saveQueue = DispatchQueue(label: "local.lanss.inputmethod.TryInput.save", qos: .utility)

    init(entries: [String: [DictEntry]], maxPhraseLength: Int = 6, userFreqURL: URL? = nil, userBigramURL: URL? = nil) {
        self.entries = entries
        self.maxPhraseLength = maxPhraseLength
        self.userFreqURL = userFreqURL
        self.userBigramURL = userBigramURL
        if let url = userFreqURL {
            self.userFreq = Self.loadNestedFreq(from: url)
        }
        if let url = userBigramURL {
            self.userBigram = Self.loadNestedFreq(from: url)
        }
    }

    static func defaultUserFreqURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return appSupport.appendingPathComponent("TryInput/user_freq.json")
    }

    static func defaultUserBigramURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return appSupport.appendingPathComponent("TryInput/user_bigram.json")
    }

    static func loadFromBundle(_ bundle: Bundle = .main) -> TryInputDictionary {
        let userURL = defaultUserFreqURL()
        let bigramURL = defaultUserBigramURL()
        if let tsvURL = bundle.url(forResource: "phrases", withExtension: "tsv") {
            let dict = loadTSV(from: tsvURL, userFreqURL: userURL, userBigramURL: bigramURL)
            if !dict.entries.isEmpty {
                return dict
            }
        }
        if let jsonURL = bundle.url(forResource: "dict", withExtension: "json") {
            return loadJSON(from: jsonURL, userFreqURL: userURL, userBigramURL: bigramURL)
        }
        return TryInputDictionary(entries: [:], userFreqURL: userURL, userBigramURL: bigramURL)
    }

    static func loadTSV(from url: URL, userFreqURL: URL? = nil, userBigramURL: URL? = nil) -> TryInputDictionary {
        guard let content = try? String(contentsOf: url, encoding: .utf8) else {
            return TryInputDictionary(entries: [:], userFreqURL: userFreqURL, userBigramURL: userBigramURL)
        }
        var map: [String: [DictEntry]] = [:]
        map.reserveCapacity(120_000)

        var maxLen = 1
        content.enumerateLines { line, _ in
            if line.isEmpty { return }
            let parts = line.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
            guard parts.count >= 2 else { return }
            let key = String(parts[0])
            let text = String(parts[1])
            let score = parts.count >= 3 ? (Double(parts[2]) ?? -20.0) : -20.0

            let syllableCount = key.reduce(1) { $0 + ($1 == "-" ? 1 : 0) }
            if syllableCount > maxLen {
                maxLen = syllableCount
            }
            map[key, default: []].append(DictEntry(text: text, score: score))
        }

        return TryInputDictionary(entries: map, maxPhraseLength: min(maxLen, 6), userFreqURL: userFreqURL, userBigramURL: userBigramURL)
    }

    static func loadJSON(from url: URL, userFreqURL: URL? = nil, userBigramURL: URL? = nil) -> TryInputDictionary {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([String: [String]].self, from: data) else {
            return TryInputDictionary(entries: [:], userFreqURL: userFreqURL, userBigramURL: userBigramURL)
        }
        var map: [String: [DictEntry]] = [:]
        for (key, words) in decoded {
            map[key] = words.enumerated().map { idx, word in
                DictEntry(text: word, score: -Double(idx))
            }
        }
        return TryInputDictionary(entries: map, maxPhraseLength: 1, userFreqURL: userFreqURL, userBigramURL: userBigramURL)
    }

    private static let maxBigramKeys = 2_000
    private static let maxFreqCount = 1_000_000

    private static func loadNestedFreq(from url: URL) -> [String: [String: Int]] {
        guard let data = SecureFileStore.readData(from: url),
              let decoded = try? JSONDecoder().decode([String: [String: Int]].self, from: data) else {
            return [:]
        }
        var sanitized: [String: [String: Int]] = [:]
        for (key, inner) in decoded {
            var cleanInner: [String: Int] = [:]
            for (word, count) in inner where count > 0 {
                cleanInner[word] = min(count, maxFreqCount)
            }
            if !cleanInner.isEmpty {
                sanitized[key] = cleanInner
            }
        }
        return sanitized
    }

    private func saveNestedFreq(_ dict: [String: [String: Int]], to url: URL?) {
        guard let url = url else { return }
        let snapshot = dict
        saveQueue.async {
            if let data = try? JSONEncoder().encode(snapshot) {
                _ = SecureFileStore.writeAtomically(data, to: url)
            }
        }
    }

    /// 立即清除記憶體與磁碟上的所有個人詞頻與上下文學習資料
    func clearLearnedData() {
        userFreq.removeAll()
        userBigram.removeAll()
        let freqURL = userFreqURL
        let biURL = userBigramURL
        saveQueue.async {
            if let u = freqURL {
                SecureFileStore.removeFile(at: u)
                SecureFileStore.removeStaleTempFiles(in: u.deletingLastPathComponent())
            }
            if let b = biURL {
                SecureFileStore.removeFile(at: b)
                SecureFileStore.removeStaleTempFiles(in: b.deletingLastPathComponent())
            }
        }
    }

    private func pruneBigramIfNeeded() {
        guard userBigram.count > Self.maxBigramKeys else { return }
        let scored = userBigram.map { (key: $0.key, total: $0.value.values.reduce(0, +)) }
            .sorted { $0.total > $1.total }
            .prefix(Self.maxBigramKeys - 400)
        let keep = Set(scored.map(\.key))
        userBigram = userBigram.filter { keep.contains($0.key) }
    }

    /// 等待所有背景寫檔完成（程式結束前呼叫，避免遺失最新學習記錄）
    func flush() {
        saveQueue.sync {}
    }

    /// 記錄使用者手動選字（權重預設 +2，飽和加法防溢位），並視情況同時記錄前一個詞的上下文（Bigram）
    func recordSelection(key: String, text: String, previousText: String? = nil, weight: Int = 2) {
        guard !key.isEmpty, !text.isEmpty, weight > 0 else { return }
        if let prev = previousText, !prev.isEmpty {
            let biKey = "\(prev)\t\(key)"
            var biInner = userBigram[biKey] ?? [:]
            biInner[text] = SecureFileStore.saturatingAdd(biInner[text] ?? 0, weight, cap: Self.maxFreqCount)
            userBigram[biKey] = biInner
            pruneBigramIfNeeded()
            saveNestedFreq(userBigram, to: userBigramURL)
        }
        var inner = userFreq[key] ?? [:]
        inner[text] = SecureFileStore.saturatingAdd(inner[text] ?? 0, weight, cap: Self.maxFreqCount)
        userFreq[key] = inner
        saveNestedFreq(userFreq, to: userFreqURL)
    }

    /// 批次累計整句送出時的字詞（權重 +1，飽和加法防溢位，整句只觸發一次背景寫檔）
    func recordBatch(_ items: [(key: String, text: String, previousText: String?)]) {
        guard !items.isEmpty else { return }
        var touchedUni = false
        var touchedBi = false

        for item in items {
            guard !item.key.isEmpty, !item.text.isEmpty else { continue }
            var inner = userFreq[item.key] ?? [:]
            inner[item.text] = SecureFileStore.saturatingAdd(inner[item.text] ?? 0, 1, cap: Self.maxFreqCount)
            userFreq[item.key] = inner
            touchedUni = true

            if let prev = item.previousText, !prev.isEmpty {
                let biKey = "\(prev)\t\(item.key)"
                var biInner = userBigram[biKey] ?? [:]
                biInner[item.text] = SecureFileStore.saturatingAdd(biInner[item.text] ?? 0, 1, cap: Self.maxFreqCount)
                userBigram[biKey] = biInner
                touchedBi = true
            }
        }

        if touchedUni {
            saveNestedFreq(userFreq, to: userFreqURL)
        }
        if touchedBi {
            pruneBigramIfNeeded()
            saveNestedFreq(userBigram, to: userBigramURL)
        }
    }

    private func boost(for key: String, text: String, previousText: String?) -> Double {
        var totalBoost = 0.0
        if let prev = previousText, !prev.isEmpty {
            let biKey = "\(prev)\t\(key)"
            let biCount = userBigram[biKey]?[text] ?? 0
            if biCount > 0 {
                totalBoost += 3.5 + 2.0 * log(1.0 + Double(biCount))
            }
        }
        let count = userFreq[key]?[text] ?? 0
        if count > 0 {
            totalBoost += 2.5 + 1.5 * log(1.0 + Double(count))
        }
        return totalBoost
    }

    func lookupEntries(_ key: String, previousText: String? = nil) -> [DictEntry] {
        guard !key.isEmpty, let list = entries[key] else { return [] }
        let hasUnigram = !(userFreq[key]?.isEmpty ?? true)
        let hasBigram = previousText.map { !($0.isEmpty || (userBigram["\($0)\t\(key)"]?.isEmpty ?? true)) } ?? false
        guard hasUnigram || hasBigram else {
            return list
        }
        return list.map { entry in
            DictEntry(text: entry.text, score: entry.score + boost(for: key, text: entry.text, previousText: previousText))
        }.sorted { $0.score > $1.score }
    }

    func bestEntry(_ key: String, previousText: String? = nil) -> DictEntry? {
        guard !key.isEmpty, let list = entries[key], !list.isEmpty else { return nil }
        let unigramMap = userFreq[key]
        let bigramMap = previousText.flatMap { $0.isEmpty ? nil : userBigram["\($0)\t\(key)"] }

        // 快速路徑：無個人學習紀錄時直接回傳預排序第一筆（O(1)、零配置）
        if unigramMap == nil && bigramMap == nil {
            return list[0]
        }

        // 單趟線性掃描找最高分（零陣列配置、零排序）
        var best = list[0]
        var bestScore = best.score + boostFast(text: best.text, unigramMap: unigramMap, bigramMap: bigramMap)
        for i in 1..<list.count {
            let item = list[i]
            let s = item.score + boostFast(text: item.text, unigramMap: unigramMap, bigramMap: bigramMap)
            if s > bestScore {
                bestScore = s
                best = item
            }
        }
        return DictEntry(text: best.text, score: bestScore)
    }

    private func boostFast(text: String, unigramMap: [String: Int]?, bigramMap: [String: Int]?) -> Double {
        var total = 0.0
        if let bi = bigramMap?[text], bi > 0 {
            total += 3.5 + 2.0 * log(1.0 + Double(bi))
        }
        if let uni = unigramMap?[text], uni > 0 {
            total += 2.5 + 1.5 * log(1.0 + Double(uni))
        }
        return total
    }

    func lookup(_ key: String) -> [String] {
        return lookupEntries(key).map(\.text)
    }
}
