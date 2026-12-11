import Foundation
import UIKit

struct ToolCall {
    var name: String
    var arguments: [String: Any]

    var summary: String {
        let keys = ["path", "pattern", "prompt", "name"]
        for key in keys {
            if let value = arguments[key] as? String, !value.isEmpty {
                let short = value.count > 42 ? String(value.prefix(42)) + "…" : value
                return short
            }
        }
        if arguments["width"] != nil || arguments["height"] != nil {
            return "生成图片"
        }
        return ""
    }
}

struct ToolResult {
    var output: String
    var ok: Bool = true
    var imagePath: String?
}

enum ToolCallParser {

    static func extract(from text: String) -> [ToolCall] {
        var calls: [ToolCall] = []
        for payload in payloads(in: text) {
            if let call = decode(payload) {
                calls.append(call)
            }
        }
        // 有的模型不带标签，直接吐一个 JSON 对象
        if calls.isEmpty {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.hasPrefix("{"),
               let start = trimmed.range(of: "{"),
               let end = trimmed.range(of: "}", options: .backwards),
               start.lowerBound < end.upperBound {
                if let call = decode(String(trimmed[start.lowerBound...end.upperBound])) {
                    calls.append(call)
                }
            }
        }
        return calls
    }

    private static func payloads(in text: String) -> [String] {
        var found: [String] = []
        let patterns = [
            "<tool_call>\\s*([\\s\\S]*?)\\s*</tool_call>",
            "```(?:json)?\\s*(\\{[\\s\\S]*?\\})\\s*```"
        ]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else { continue }
            let range = NSRange(text.startIndex..., in: text)
            for match in regex.matches(in: text, range: range) {
                guard match.numberOfRanges > 1,
                      let capture = Range(match.range(at: 1), in: text) else { continue }
                found.append(String(text[capture]))
            }
            if !found.isEmpty { break }
        }
        return found
    }

    private static func decode(_ json: String) -> ToolCall? {
        guard let data = json.data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return nil
        }
        guard let name = (object["name"] as? String)
                ?? (object["tool"] as? String)
                ?? (object["function"] as? String) else { return nil }

        var arguments: [String: Any] = [:]
        if let value = object["arguments"] as? [String: Any] {
            arguments = value
        } else if let value = object["parameters"] as? [String: Any] {
            arguments = value
        } else if let string = object["arguments"] as? String,
                  let data = string.data(using: .utf8),
                  let parsed = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            arguments = parsed
        }
        return ToolCall(name: name.lowercased().trimmingCharacters(in: .whitespaces), arguments: arguments)
    }
}

enum ToolRegistry {

    static var specs: String {
        """
        你有一个本地沙箱，可以用工具读写其中的文件。需要真实数据时必须先调用工具，不要凭空编造内容。
        调用方式：原样输出下面这一行（不要加解释、不要用代码块包起来）：
        <tool_call>{"name":"read_file","arguments":{"path":"inbox/note.txt"}}</tool_call>
        工具执行结果会以 <tool_result> 返回给你，然后你继续完成回答。

        可用工具：
        1. list_files {"path":".","recursive":false} 列出目录
        2. read_file {"path":"inbox/a.txt","start_line":1,"line_count":200} 按行读文本/代码/CSV/PDF
        3. write_file {"path":"notes/out.md","content":"...","mode":"overwrite"} 写文件，mode 可为 overwrite 或 append
        4. search_files {"pattern":"关键词","path":"."} 全沙箱搜索（支持正则）
        5. delete_file {"path":"tmp/x.txt"} 删除文件
        6. render_image {"svg":"<svg viewBox=\\"0 0 512 512\\">…</svg>","width":512,"height":512} 把 SVG 渲染成图片

        规则：可以一次输出多个 tool_call；不需要工具就直接回答；回答里不要重复工具返回的原始全文。
        """
    }

    static func icon(for name: String) -> String {
        switch name {
        case "list_files": return "folder"
        case "read_file": return "doc.text"
        case "write_file": return "square.and.pencil"
        case "search_files": return "magnifyingglass"
        case "delete_file": return "trash"
        case "render_image": return "photo"
        default: return "wrench.and.screwdriver"
        }
    }

    static func execute(_ call: ToolCall) -> ToolResult {
        let sandbox = Sandbox.shared
        do {
            switch call.name {
            case "list_files":
                let path = string(call, "path") ?? "."
                let recursive = bool(call, "recursive") ?? false
                return ToolResult(output: clip(try sandbox.list(path: path, recursive: recursive)))

            case "read_file":
                let path = string(call, "path") ?? string(call, "file") ?? ""
                guard !path.isEmpty else { return ToolResult(output: "缺少 path 参数", ok: false) }
                let start = int(call, "start_line") ?? int(call, "offset") ?? 1
                let count = int(call, "line_count") ?? int(call, "limit") ?? 200
                return ToolResult(output: clip(try sandbox.read(path: path, startLine: start, lineCount: count)))

            case "write_file":
                let path = string(call, "path") ?? string(call, "file") ?? ""
                guard !path.isEmpty else { return ToolResult(output: "缺少 path 参数", ok: false) }
                let content = string(call, "content") ?? string(call, "text") ?? ""
                let append = (string(call, "mode") ?? "").lowercased().contains("append")
                return ToolResult(output: try sandbox.write(path: path, content: content, append: append))

            case "search_files":
                let pattern = string(call, "pattern") ?? string(call, "query") ?? ""
                let path = string(call, "path") ?? "."
                let limit = int(call, "max_hits") ?? 40
                return ToolResult(output: clip(try sandbox.search(pattern: pattern, path: path, maxHits: limit)))

            case "delete_file":
                let path = string(call, "path") ?? string(call, "file") ?? ""
                guard !path.isEmpty else { return ToolResult(output: "缺少 path 参数", ok: false) }
                return ToolResult(output: try sandbox.delete(path: path))

            case "render_image":
                return renderImage(call)

            default:
                return ToolResult(output: "未知工具 \(call.name)。可用：list_files / read_file / write_file / search_files / delete_file / render_image",
                                  ok: false)
            }
        } catch {
            return ToolResult(output: error.localizedDescription, ok: false)
        }
    }

    private static func renderImage(_ call: ToolCall) -> ToolResult {
        let svg = string(call, "svg") ?? string(call, "code") ?? ""
        let html = string(call, "html") ?? ""
        let source = svg.isEmpty ? html : svg
        guard !source.isEmpty else {
            return ToolResult(output: "缺少 svg 参数（要传完整 <svg> 代码）", ok: false)
        }

        let width = min(1600, max(128, int(call, "width") ?? 768))
        let height = min(1600, max(128, int(call, "height") ?? width))
        let page = ImageRender.wrap(source: source, width: width, height: height)
        guard let image = ImageRender.snapshot(html: page, size: CGSize(width: width, height: height)),
              let data = image.pngData() else {
            return ToolResult(output: "渲染失败，可能是 SVG 语法有误（检查标签是否闭合）", ok: false)
        }

        let name = "gen-\(Int(Date().timeIntervalSince1970)).png"
        do {
            let url = try Sandbox.shared.storePNG(data, name: name)
            let relative = Sandbox.shared.relativePath(of: url)
            return ToolResult(output: "图片已生成：\(relative)（\(width)×\(height)）",
                              imagePath: relative)
        } catch {
            return ToolResult(output: "图片保存失败：\(error.localizedDescription)", ok: false)
        }
    }

    // MARK: - 参数取值

    private static func string(_ call: ToolCall, _ key: String) -> String? {
        if let value = call.arguments[key] as? String { return value }
        if let value = call.arguments[key] as? NSNumber { return value.stringValue }
        return nil
    }

    private static func int(_ call: ToolCall, _ key: String) -> Int? {
        if let value = call.arguments[key] as? Int { return value }
        if let value = call.arguments[key] as? Double { return Int(value) }
        if let value = call.arguments[key] as? String { return Int(value) }
        return nil
    }

    private static func bool(_ call: ToolCall, _ key: String) -> Bool? {
        if let value = call.arguments[key] as? Bool { return value }
        if let value = call.arguments[key] as? String {
            return ["true", "1", "yes"].contains(value.lowercased())
        }
        if let value = call.arguments[key] as? Int { return value != 0 }
        return nil
    }

    private static func clip(_ text: String, limit: Int = 3600) -> String {
        guard text.count > limit else { return text }
        return String(text.prefix(limit)) + "\n……（结果过长已截断，共 \(text.count) 字符，可缩小范围再查）"
    }
}
