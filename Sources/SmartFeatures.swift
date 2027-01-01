import Foundation

/// 常用範本展開、數字快打（全形／大寫金額／日期時間）與長句聯想記憶
/// 隱私預設：saveSentencesEnabled 預設為 false，避免明文長期保存使用者輸入的完整句子。
final class SmartFeatures {
    private let templatesURL: URL?
    private let sentencesURL: URL?
    private let configURL: URL?
    private var templates: [String: String] = [:]
    private var sentences: [String: Int] = [:]
    private let saveQueue = DispatchQueue(label: "local.lanss.inputmethod.TryInput.smartSave", qos: .utility)

    var saveSentencesEnabled: Bool

    private struct Config: Codable {
        var saveSentencesEnabled: Bool
    }

    private static let defaultTemplates: [String: String] = [
        "sig": "以上請參閱，謝謝！",
        "thx": "非常感謝您的協助！",
        "ok": "收到，我這邊馬上處理。"
    ]

    init(templatesURL: URL? = SmartFeatures.defaultTemplatesURL(),
         sentencesURL: URL? = SmartFeatures.defaultSentencesURL(),
         configURL: URL? = SmartFeatures.defaultConfigURL(),
         saveSentencesEnabled: Bool? = nil) {
        self.templatesURL = templatesURL
        self.sentencesURL = sentencesURL
        self.configURL = configURL
        if let explicit = saveSentencesEnabled {
            self.saveSentencesEnabled = explicit
        } else if let url = configURL,
                  let data = SecureFileStore.readData(from: url),
                  let cfg = try? JSONDecoder().decode(Config.self, from: data) {
            self.saveSentencesEnabled = cfg.saveSentencesEnabled
        } else {
            self.saveSentencesEnabled = false
        }
        loadTemplates()
        if self.saveSentencesEnabled {
            loadSentences()
        }
    }

    static func defaultConfigURL() -> URL {
        baseDir().appendingPathComponent("config.json")
    }

    func setSaveSentencesEnabled(_ enabled: Bool) {
        saveSentencesEnabled = enabled
        if enabled {
            loadSentences()
        } else {
            clearSentences()
        }
        if let url = configURL, let data = try? JSONEncoder().encode(Config(saveSentencesEnabled: enabled)) {
            saveQueue.async {
                _ = SecureFileStore.writeAtomically(data, to: url)
            }
        }
    }

    static func defaultTemplatesURL() -> URL {
        baseDir().appendingPathComponent("templates.json")
    }

    static func defaultSentencesURL() -> URL {
        baseDir().appendingPathComponent("sentences.json")
    }

    private static func baseDir() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return appSupport.appendingPathComponent("TryInput")
    }

    private func loadTemplates() {
        guard let url = templatesURL else {
            templates = Self.defaultTemplates
            return
        }
        if !FileManager.default.fileExists(atPath: url.path) {
            templates = Self.defaultTemplates
            if let data = try? JSONEncoder().encode(templates) {
                _ = SecureFileStore.writeAtomically(data, to: url)
            }
            return
        }
        if let data = SecureFileStore.readData(from: url),
           let decoded = try? JSONDecoder().decode([String: String].self, from: data) {
            var clean: [String: String] = [:]
            for (k, v) in decoded {
                clean[k] = SecureFileStore.sanitizeOutput(v)
            }
            templates = clean
        } else {
            templates = Self.defaultTemplates
        }
    }

    private func loadSentences() {
        guard let url = sentencesURL,
              let data = SecureFileStore.readData(from: url),
              let decoded = try? JSONDecoder().decode([String: Int].self, from: data) else {
            return
        }
        var clean: [String: Int] = [:]
        for (k, v) in decoded where v > 0 {
            let safeKey = SecureFileStore.sanitizeOutput(k)
            if safeKey.count >= 5 && safeKey.count <= 80 {
                clean[safeKey] = min(v, 1_000_000)
            }
        }
        sentences = clean
    }

    private func saveSentences() {
        guard saveSentencesEnabled, let url = sentencesURL else { return }
        let snapshot = sentences
        saveQueue.async {
            if let data = try? JSONEncoder().encode(snapshot) {
                _ = SecureFileStore.writeAtomically(data, to: url)
            }
        }
    }

    func flush() {
        saveQueue.sync {}
    }

    /// 立即清除記憶體與磁碟上的長句歷史
    func clearSentences() {
        sentences.removeAll()
        let url = sentencesURL
        saveQueue.async {
            if let u = url { SecureFileStore.removeFile(at: u) }
        }
    }

    /// 記錄使用者送出的長句（僅在 saveSentencesEnabled == true 時啟用）
    func recordSentence(_ text: String) {
        guard saveSentencesEnabled else { return }
        let trimmed = SecureFileStore.sanitizeOutput(text).trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 5 && trimmed.count <= 80 else { return }
        sentences[trimmed] = SecureFileStore.saturatingAdd(sentences[trimmed] ?? 0, 1)

        if sentences.count > 500 {
            let sorted = sentences.sorted { $0.value > $1.value }.prefix(400)
            sentences = Dictionary(uniqueKeysWithValues: sorted.map { ($0.key, $0.value) })
        }
        saveSentences()
    }

    /// 依目前組字前綴找出最常用的歷史長句（前綴至少 3 字且至少出現 2 次，過濾一次性私密對話）
    func suggestSentence(forPrefix prefix: String) -> String? {
        guard saveSentencesEnabled, prefix.count >= 3 else { return nil }
        return sentences
            .filter { $0.value >= 2 && $0.key.hasPrefix(prefix) && $0.key != prefix }
            .max { $0.value < $1.value }?
            .key
    }

    /// 解析以反引號 ` 開頭的快捷指令（範本與數字快打）
    func expandCommand(_ raw: String) -> String? {
        guard raw.hasPrefix("`") else { return nil }
        let cmd = String(raw.dropFirst()).trimmingCharacters(in: .whitespaces)
        guard !cmd.isEmpty else { return nil }

        let now = Date()
        switch cmd.lowercased() {
        case "date":
            let fmt = DateFormatter()
            fmt.dateFormat = "yyyy-MM-dd"
            return fmt.string(from: now)
        case "twd":
            let cal = Calendar(identifier: .gregorian)
            let y = cal.component(.year, from: now) - 1911
            let m = cal.component(.month, from: now)
            let d = cal.component(.day, from: now)
            return String(format: "%d/%02d/%02d", y, m, d)
        case "time":
            let fmt = DateFormatter()
            fmt.dateFormat = "HH:mm"
            return fmt.string(from: now)
        default:
            break
        }

        if cmd.lowercased().hasPrefix("fw:") {
            let arg = String(cmd.dropFirst(3))
            guard !arg.isEmpty else { return nil }
            return Self.toFullWidth(arg)
        }

        if cmd.lowercased().hasPrefix("num:") {
            let rawArg = String(cmd.dropFirst(4))
            let validPattern = "^-?(\\d+|\\d{1,3}(,\\d{3})+)$"
            guard rawArg.range(of: validPattern, options: .regularExpression) != nil else {
                return nil
            }
            let arg = rawArg.replacingOccurrences(of: ",", with: "")
            if let value = Int64(arg), value > -1_000_000_000_000_000 && value < 1_000_000_000_000_000 {
                return Self.toTraditionalAmount(value)
            }
            return nil
        }

        return templates[cmd].map { SecureFileStore.sanitizeOutput($0) }
    }

    static func toFullWidth(_ input: String) -> String {
        var result = ""
        for scalar in input.unicodeScalars {
            if scalar.value == 0x20 {
                result.append("\u{3000}")
            } else if scalar.value >= 0x21 && scalar.value <= 0x7E {
                if let fw = UnicodeScalar(scalar.value + 0xFEE0) {
                    result.append(Character(fw))
                }
            } else {
                result.append(Character(scalar))
            }
        }
        return result
    }

    static func toTraditionalAmount(_ number: Int64) -> String {
        if number == 0 { return "零元整" }
        let isNegative = number < 0
        var n: UInt64 = number.magnitude
        guard n < 10_000_000_000_000_000 else {
            return "\(number)元"
        }

        let digits = ["零", "壹", "貳", "參", "肆", "伍", "陸", "柒", "捌", "玖"]
        let units = ["", "拾", "佰", "仟"]
        let sections = ["", "萬", "億", "兆"]

        var parts: [String] = []
        var sectionIndex = 0
        var needZero = false

        while n > 0 && sectionIndex < sections.count {
            let section = Int(n % 10000)
            if section != 0 {
                var secStr = ""
                var localZero = false
                var temp = section
                for unitIdx in 0..<4 {
                    if temp == 0 { break }
                    let d = temp % 10
                    if d == 0 {
                        if !secStr.isEmpty && !localZero {
                            secStr = "零" + secStr
                            localZero = true
                        }
                    } else {
                        secStr = digits[d] + units[unitIdx] + secStr
                        localZero = false
                    }
                    temp /= 10
                }
                if needZero && !parts.isEmpty {
                    parts.append("零")
                }
                parts.append(secStr + sections[sectionIndex])
                needZero = (section < 1000)
            } else if !parts.isEmpty {
                needZero = true
            }
            n /= 10000
            sectionIndex += 1
        }

        let body = parts.reversed().joined()
        return (isNegative ? "負" : "") + body + "元整"
    }
}
