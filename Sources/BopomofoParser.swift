import Foundation

struct BopomofoSyllable: Equatable {
    var initial: String?
    var medial: String?
    var final: String?
    var tone: String?

    var isEmpty: Bool {
        initial == nil && medial == nil && final == nil && tone == nil
    }

    /// 顯示與查詢統一採正規化單音節格式：聲母 + 介音 + 韻母 + 聲調（一聲不標調，輕聲 ˙ 置尾）
    var normalized: String {
        var result = ""
        if let initial { result += initial }
        if let medial { result += medial }
        if let final { result += final }
        if let tone, !tone.isEmpty { result += tone }
        return result
    }

    mutating func removeLast() -> Bool {
        if tone != nil {
            tone = nil
            return true
        }
        if final != nil {
            final = nil
            return true
        }
        if medial != nil {
            medial = nil
            return true
        }
        if initial != nil {
            initial = nil
            return true
        }
        return false
    }

    mutating func clear() {
        initial = nil
        medial = nil
        final = nil
        tone = nil
    }
}

enum BopomofoToken: Equatable {
    case initial(String)
    case medial(String)
    case final(String)
    case tone(String) // 一聲為 ""（空白鍵）；二三四輕聲為 "ˊ" "ˇ" "ˋ" "˙"
}

enum BopomofoParser {
    static let initials: [Character: String] = [
        "1": "ㄅ", "q": "ㄆ", "a": "ㄇ", "z": "ㄈ",
        "2": "ㄉ", "w": "ㄊ", "s": "ㄋ", "x": "ㄌ",
        "e": "ㄍ", "d": "ㄎ", "c": "ㄏ",
        "r": "ㄐ", "f": "ㄑ", "v": "ㄒ",
        "5": "ㄓ", "t": "ㄔ", "g": "ㄕ", "b": "ㄖ",
        "y": "ㄗ", "h": "ㄘ", "n": "ㄙ"
    ]

    static let medials: [Character: String] = [
        "u": "ㄧ", "j": "ㄨ", "m": "ㄩ"
    ]

    static let finals: [Character: String] = [
        "8": "ㄚ", "i": "ㄛ", "k": "ㄜ", ",": "ㄝ",
        "9": "ㄞ", "o": "ㄟ", "l": "ㄠ", ".": "ㄡ",
        "0": "ㄢ", "p": "ㄣ", ";": "ㄤ", "/": "ㄥ",
        "-": "ㄦ"
    ]

    static let tones: [Character: String] = [
        " ": "",
        "6": "ˊ",
        "3": "ˇ",
        "4": "ˋ",
        "7": "˙"
    ]

    static func token(for character: Character) -> BopomofoToken? {
        let lower = Character(character.lowercased())
        if let value = initials[lower] { return .initial(value) }
        if let value = medials[lower] { return .medial(value) }
        if let value = finals[lower] { return .final(value) }
        if let value = tones[lower] { return .tone(value) }
        return nil
    }

    static func isToneTrigger(_ character: Character) -> Bool {
        if case .tone = token(for: character) {
            return true
        }
        return false
    }

    static func isPhoneticKey(_ character: Character) -> Bool {
        switch token(for: character) {
        case .initial, .medial, .final:
            return true
        case .tone, .none:
            return false
        }
    }

    @discardableResult
    static func apply(_ character: Character, to syllable: inout BopomofoSyllable) -> BopomofoToken? {
        guard let token = token(for: character) else {
            return nil
        }
        switch token {
        case .initial(let value):
            syllable.initial = value
        case .medial(let value):
            syllable.medial = value
        case .final(let value):
            syllable.final = value
        case .tone(let value):
            // 一聲（""）不標調號，將既有調號清除
            syllable.tone = value.isEmpty ? nil : value
        }
        return token
    }
}
