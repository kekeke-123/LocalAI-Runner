import Foundation

/// 把模型输出里的思考块和正文分开
enum ReasoningParser {

    struct Result {
        var reasoning: String
        var answer: String
        var isThinking: Bool
    }

    private static let startMarkers = ["<think>", "<|think|>", "<thinking>", "<|channel>thought"]
    private static let endMarkers = ["</think>", "</thinking>", "<|channel>final", "<|end_of_thinking|>"]

    static func parse(_ raw: String) -> Result {
        let leadingTrimmed = raw.drop { $0 == "\n" || $0 == "\r" || $0 == " " || $0 == "\t" }

        for start in startMarkers where leadingTrimmed.hasPrefix(start) {
            let body = String(leadingTrimmed.dropFirst(start.count))
            for end in endMarkers {
                if let range = body.range(of: end) {
                    let reasoning = body[..<range.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
                    let answer = body[range.upperBound...].trimmingCharacters(in: .whitespacesAndNewlines)
                    return Result(reasoning: reasoning, answer: answer, isThinking: false)
                }
            }
            return Result(reasoning: body.trimmingCharacters(in: .whitespacesAndNewlines),
                          answer: "",
                          isThinking: true)
        }

        // 开头可能是半截标记，先按住不显示，等后续字节
        if isPartialStartMarker(leadingTrimmed) {
            return Result(reasoning: "", answer: "", isThinking: true)
        }

        return Result(reasoning: "",
                      answer: raw.trimmingCharacters(in: .whitespacesAndNewlines),
                      isThinking: false)
    }

    private static func isPartialStartMarker(_ text: Substring) -> Bool {
        guard !text.isEmpty, text.count < 20 else { return false }
        return startMarkers.contains { $0.hasPrefix(String(text)) }
    }
}
