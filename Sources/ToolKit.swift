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

enum ToolRisk: String, Codable {
    case normal
    case high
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
        var object = parseObject(json)
        if object == nil { object = parseObject(repair(json)) }
        guard let object else { return nil }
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

    private static func parseObject(_ json: String) -> [String: Any]? {
        var body = json.trimmingCharacters(in: .whitespacesAndNewlines)
        // 只取最外层大括号，避免前后夹带解释文字
        if let start = body.firstIndex(of: "{"), let end = body.lastIndex(of: "}"), start < end {
            body = String(body[start...end])
        }
        guard let data = body.data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return nil
        }
        return object
    }

    /// 小模型经常多写逗号或者用单引号，尽量救一下
    private static func repair(_ json: String) -> String {
        var text = json
        text = text.replacingOccurrences(of: ",}", with: "}")
        text = text.replacingOccurrences(of: ",]", with: "]")
        text = text.replacingOccurrences(of: "，", with: ",")
        text = text.replacingOccurrences(of: "：", with: ":")
        text = text.replacingOccurrences(of: "“", with: "\"")
        text = text.replacingOccurrences(of: "”", with: "\"")
        text = text.replacingOccurrences(of: "‘", with: "'")
        text = text.replacingOccurrences(of: "’", with: "'")
        return text
    }
}

enum ToolRegistry {

    static var specs: String {
        """
        你有一个本地沙箱和一组手机数据工具。需要真实数据时必须先调用工具，绝不能编造。
        调用方式：原样输出下面这一行（不要加解释、不要用代码块包起来）：
        <tool_call>{"name":"read_file","arguments":{"path":"inbox/note.txt"}}</tool_call>
        工具结果会以 <tool_result> 返回给你，然后你继续回答。一次可以输出多个 tool_call。

        文件工具（沙箱内）：
        1. list_files {"path":".","recursive":false}
        2. read_file {"path":"inbox/a.txt","start_line":1,"line_count":200} 文本/代码/CSV/PDF
        3. write_file {"path":"notes/out.md","content":"...","mode":"overwrite"}
        4. search_files {"pattern":"关键词","path":"."}
        5. delete_file {"path":"tmp/x.txt"}
        6. render_image {"svg":"<svg viewBox=\\"0 0 512 512\\">…</svg>","width":512,"height":512}

        手机数据（多数会先弹权限确认，被拒就别重试）：
        7. device_status {} 电量、是否充电、是否插卡、机型、系统、网络、音频输出、空间、时间
        8. get_location {} 经纬度 + 反查到的地址
        9. read_contacts {"query":"张三","limit":20} 通讯录（query 空则按顺序列）
        10. scan_bluetooth {} 扫周边蓝牙设备
        11. read_photos {"limit":10,"export":false} 最近的照片和视频清单；export=true 会把缩略图存进沙箱，再用 ocr_image 看图里文字
        12. read_wifi {} 当前网络类型和 Wi-Fi 名称
        15. read_calendar {"days":7} 接下来的日程
        16. read_clipboard {} 剪贴板文字
        13. ocr_image {"path":"images/gen-1.png"} 识别图片里的文字
        14. request_external_file {"hint":"想读什么文件"} 请用户手动挑一个沙箱外的文件

        规则：不需要工具就直接回答；回答里不要重复工具返回的原始全文。
        """
    }

    /// 读取沙箱外文件需要用户亲手选，由 ChatStore 注入
    static var externalFileRequester: ((String) -> URL?)?

    static func risk(of name: String) -> ToolRisk {
        switch name {
        case "get_location", "read_contacts", "scan_bluetooth", "read_photos",
             "read_wifi", "read_calendar", "request_external_file":
            return .high
        default:
            return .normal
        }
    }

    static func description(of name: String) -> String {
        switch name {
        case "get_location": return "读取你的定位和地址（需要定位权限）"
        case "read_contacts": return "读取通讯录条目（需要通讯录权限）"
        case "scan_bluetooth": return "扫描周边蓝牙设备（需要蓝牙权限）"
        case "read_photos": return "读取相册里的照片和视频信息（需要相册权限）"
        case "read_wifi": return "读取当前网络和 Wi-Fi 名称"
        case "read_calendar": return "读取接下来的日程（需要日历权限）"
        case "read_clipboard": return "读取剪贴板里的文字"
        case "request_external_file": return "打开文件选择器，让你手动挑一个沙箱外的文件"
        case "ocr_image": return "识别图片中的文字"
        default: return "读取或写入沙箱内的文件"
        }
    }

    static func icon(for name: String) -> String {
        switch name {
        case "list_files": return "folder"
        case "read_file": return "doc.text"
        case "write_file": return "square.and.pencil"
        case "search_files": return "magnifyingglass"
        case "delete_file": return "trash"
        case "render_image": return "photo"
        case "device_status": return "iphone"
        case "get_location": return "location"
        case "read_contacts": return "person.crop.circle"
        case "scan_bluetooth": return "dot.radiowaves.left.and.right"
        case "read_photos": return "photo.on.rectangle"
        case "read_wifi": return "wifi"
        case "ocr_image": return "text.viewfinder"
        case "read_calendar": return "calendar"
        case "read_clipboard": return "doc.on.clipboard"
        case "request_external_file": return "folder.badge.questionmark"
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

            case "device_status":
                return ToolResult(output: clip(DeviceData.status()))

            case "get_location":
                return ToolResult(output: clip(DeviceData.location()))

            case "read_contacts":
                let query = string(call, "query") ?? string(call, "name") ?? ""
                let limit = min(60, max(1, int(call, "limit") ?? 20))
                return ToolResult(output: clip(DeviceData.contacts(query: query, limit: limit)))

            case "scan_bluetooth":
                return ToolResult(output: clip(DeviceData.bluetoothScan(seconds: 5)))

            case "read_photos":
                let limit = min(60, max(1, int(call, "limit") ?? 20))
                let export = bool(call, "export") ?? false
                let result = DeviceData.photos(limit: limit, export: export)
                return ToolResult(output: clip(result.text), imagePath: result.paths.first)

            case "read_wifi":
                return ToolResult(output: clip(DeviceData.wifi()))

            case "read_clipboard":
                return ToolResult(output: clip(DeviceData.clipboard()))

            case "read_calendar":
                let days = min(60, max(1, int(call, "days") ?? 7))
                return ToolResult(output: clip(DeviceData.calendar(days: days)))

            case "ocr_image":
                let path = string(call, "path") ?? ""
                guard !path.isEmpty else { return ToolResult(output: "缺少 path 参数", ok: false) }
                return ToolResult(output: clip(DeviceData.ocr(imagePath: path)))

            case "request_external_file":
                return requestExternalFile(call)

            default:
                return ToolResult(output: "未知工具 \(call.name)。可用：list_files / read_file / write_file / search_files / delete_file / render_image",
                                  ok: false)
            }
        } catch {
            return ToolResult(output: error.localizedDescription, ok: false)
        }
    }

    private static func requestExternalFile(_ call: ToolCall) -> ToolResult {
        guard let requester = externalFileRequester else {
            return ToolResult(output: "文件选择器不可用", ok: false)
        }
        let hint = string(call, "hint") ?? string(call, "reason") ?? ""
        guard let url = requester(hint) else {
            return ToolResult(output: "用户取消了文件选择", ok: false)
        }
        do {
            let destination = try Sandbox.shared.importFile(from: url)
            let relative = Sandbox.shared.relativePath(of: destination)
            let text = try Sandbox.shared.read(path: relative, startLine: 1, lineCount: 200)
            return ToolResult(output: clip("已导入到 \(relative)\n" + text))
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
