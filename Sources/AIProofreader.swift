import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// 使用「台灣高頻混淆詞規則 + macOS 內建 Apple Foundation Models」進行整句同音錯字校正。
/// 完全本機離線、零外網、零額外常駐模型。
final class AIProofreader {
    private static let instructions = "你是台灣繁體中文輸入法校字助手。請修正同音錯字與「在／再、的／得／地、作／做、已／以」等常見誤用，保持原意與語氣。不要解釋、不要新增句號，直接輸出修正後的句子。"

    /// 零延遲、零誤攔、低歧義的台灣常見同音錯字快修表
    private static let commonReplacements: [(String, String)] = [
        ("在一次", "再一次"),
        ("在加上", "再加上"),
        ("在這樣", "再這樣"),
        ("在見", "再見"),
        ("已後", "以後"),
        ("覺的", "覺得"),
        ("作錯", "做錯"),
        ("音該", "應該"),
        ("因該", "應該"),
        ("應改", "應該"),
        ("必需要", "必須要"),
        ("部用", "不用"),
        ("可已", "可以")
    ]

    static func quickFix(_ text: String) -> String {
        var result = text
        for (wrong, right) in commonReplacements {
            if result.contains(wrong) {
                result = result.replacingOccurrences(of: wrong, with: right)
            }
        }
        return result
    }

    var isAvailable: Bool {
        #if canImport(FoundationModels)
        if #available(macOS 26.0, *) {
            if case .available = SystemLanguageModel.default.availability {
                return true
            }
        }
        #endif
        return true // 即使系統模型暫時不可用，仍可使用 quickFix 規則快修
    }

    func proofread(_ text: String, completion: @escaping (String?) -> Void) {
        let cleanedInput = SecureFileStore.sanitizeOutput(text, maxLength: 200)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedInput.isEmpty else {
            completion(nil)
            return
        }

        let ruleFixed = Self.quickFix(cleanedInput)

        #if canImport(FoundationModels)
        if #available(macOS 26.0, *),
           case .available = SystemLanguageModel.default.availability {
            Task.detached(priority: .userInitiated) {
                var finalOutput = ruleFixed
                do {
                    let session = LanguageModelSession(instructions: Self.instructions)
                    let response = try await session.respond(to: ruleFixed)
                    var modelResult = SecureFileStore.sanitizeOutput(response.content, maxLength: 300)
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    // 若原文結尾沒有標點，移除模型多補的句號
                    if !ruleFixed.hasSuffix("。") && modelResult.hasSuffix("。") {
                        modelResult.removeLast()
                    }
                    if !modelResult.isEmpty {
                        // 再跑一次規則快修，確保模型不會把已修對的詞改回去
                        finalOutput = Self.quickFix(modelResult)
                    }
                } catch {
                    // 若被系統安全護欄誤攔，回退使用規則快修結果
                    finalOutput = ruleFixed
                }

                DispatchQueue.main.async {
                    if finalOutput.isEmpty || finalOutput == cleanedInput {
                        completion(nil)
                    } else {
                        completion(finalOutput)
                    }
                }
            }
            return
        }
        #endif

        DispatchQueue.main.async {
            if ruleFixed == cleanedInput {
                completion(nil)
            } else {
                completion(ruleFixed)
            }
        }
    }
}
