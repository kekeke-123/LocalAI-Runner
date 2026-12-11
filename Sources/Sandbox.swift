import Foundation
import PDFKit

enum SandboxError: LocalizedError {
    case outsideRoot
    case notFound(String)
    case isDirectory(String)
    case notText(String)
    case tooLarge(String)

    var errorDescription: String? {
        switch self {
        case .outsideRoot: return "路径越界，只能访问沙箱目录内的文件"
        case .notFound(let name): return "找不到 \(name)"
        case .isDirectory(let name): return "\(name) 是目录，不是文件"
        case .notText(let name): return "\(name) 不是可直接读取的文本（可试试 preview）"
        case .tooLarge(let name): return "\(name) 太大了，单次最多读 8MB"
        }
    }
}

/// App 内的本地工作区：模型能读写的唯一一块地
final class Sandbox {
    static let shared = Sandbox()

    let root: URL
    let imagesDirectory: URL
    private let manager = FileManager.default

    private static let binaryExtensions: Set<String> = [
        "gguf", "bin", "zip", "gz", "tar", "7z", "png", "jpg", "jpeg", "heic",
        "gif", "webp", "mp4", "mov", "m4a", "mp3", "wav", "pdf_font", "ttf", "otf"
    ]

    init() {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        root = documents.appendingPathComponent("Sandbox", isDirectory: true)
        imagesDirectory = root.appendingPathComponent("images", isDirectory: true)
        try? manager.createDirectory(at: imagesDirectory, withIntermediateDirectories: true)
        try? manager.createDirectory(at: root.appendingPathComponent("inbox", isDirectory: true),
                                     withIntermediateDirectories: true)
        try? manager.createDirectory(at: root.appendingPathComponent("notes", isDirectory: true),
                                     withIntermediateDirectories: true)
    }

    // MARK: - 路径

    func resolve(_ relative: String) throws -> URL {
        var trimmed = relative.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "/" { trimmed = "." }
        trimmed = trimmed.replacingOccurrences(of: "\\", with: "/")
        // 模型经常吐绝对路径，统一按沙箱内相对路径处理
        while trimmed.hasPrefix("/") { trimmed.removeFirst() }
        if trimmed.hasPrefix("~") { trimmed.removeFirst() }
        while trimmed.hasPrefix("./") { trimmed.removeFirst(2) }
        if trimmed.isEmpty { trimmed = "." }

        let candidate = root.appendingPathComponent(trimmed).standardizedFileURL
        let base = root.standardizedFileURL.path
        guard candidate.path == base || candidate.path.hasPrefix(base + "/") else {
            throw SandboxError.outsideRoot
        }
        return candidate
    }

    func relativePath(of url: URL) -> String {
        let base = root.standardizedFileURL.path
        let path = url.standardizedFileURL.path
        guard path.hasPrefix(base) else { return url.lastPathComponent }
        var tail = String(path.dropFirst(base.count))
        if tail.hasPrefix("/") { tail.removeFirst() }
        return tail.isEmpty ? "." : tail
    }

    func url(forRelative relative: String) -> URL {
        (try? resolve(relative)) ?? root
    }

    // MARK: - 列目录

    func list(path: String, recursive: Bool) throws -> String {
        let url = try resolve(path)
        var isDirectory: ObjCBool = false
        guard manager.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            throw SandboxError.notFound(relativePath(of: url))
        }
        let shown = relativePath(of: url)

        guard isDirectory.boolValue else {
            return "\(shown)  \(sizeText(of: url))"
        }

        var lines: [String] = ["\(shown)/"]
        if recursive {
            var count = 0
            if let enumerator = manager.enumerator(at: url,
                                                   includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey],
                                                   options: [.skipsHiddenFiles]) {
                while let item = enumerator.nextObject() as? URL {
                    if count >= 240 {
                        lines.append("……（条目过多，已截断，请指定更小的 path）")
                        break
                    }
                    let isDir = (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                    let indent = String(repeating: "  ", count: max(0, relativePath(of: item).split(separator: "/").count - 1))
                    lines.append("\(indent)\(item.lastPathComponent)\(isDir ? "/" : "  \(sizeText(of: item))")")
                    count += 1
                }
            }
        } else {
            let items = (try? manager.contentsOfDirectory(at: url,
                                                          includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey],
                                                          options: [.skipsHiddenFiles])) ?? []
            for item in items.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }).prefix(200) {
                let isDir = (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                lines.append(isDir ? "\(item.lastPathComponent)/" : "\(item.lastPathComponent)  \(sizeText(of: item))")
            }
        }
        if lines.count == 1 { lines.append("（空目录）") }
        return lines.joined(separator: "\n")
    }

    // MARK: - 读

    func read(path: String, startLine: Int, lineCount: Int) throws -> String {
        let url = try resolve(path)
        var isDirectory: ObjCBool = false
        guard manager.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            throw SandboxError.notFound(relativePath(of: url))
        }
        if isDirectory.boolValue { throw SandboxError.isDirectory(relativePath(of: url)) }

        let text = try textContent(of: url)
        var lines = text.components(separatedBy: "\n")
        if lines.count == 1, lines[0].isEmpty { lines = [] }
        let total = lines.count
        guard total > 0 else { return "\(relativePath(of: url)) 是空文件" }

        let start = max(1, min(startLine, total))
        let window = max(1, min(lineCount, 400))
        let end = min(total, start + window - 1)

        var body = lines[(start - 1)...(end - 1)]
            .enumerated()
            .map { "\(start + $0.offset)| \($0.element)" }
            .joined(separator: "\n")
        if body.count > 12000 {
            body = String(body.prefix(12000)) + "\n……（本次输出达到上限）"
        }

        var header = "文件：\(relativePath(of: url))（共 \(total) 行，\(sizeText(of: url))）\n"
        header += "第 \(start)–\(end) 行：\n"
        var footer = ""
        if end < total {
            footer = "\n\n（还没读完，用 start_line=\(end + 1) 继续）"
        }
        return header + body + footer
    }

    func textContent(of url: URL) throws -> String {
        let attrs = try? manager.attributesOfItem(atPath: url.path)
        let size = (attrs?[.size] as? NSNumber)?.intValue ?? 0
        guard size <= 8 * 1024 * 1024 else { throw SandboxError.tooLarge(url.lastPathComponent) }

        let ext = url.pathExtension.lowercased()
        if ext == "pdf", let document = PDFDocument(url: url) {
            return document.string ?? ""
        }
        if Self.binaryExtensions.contains(ext) { throw SandboxError.notText(url.lastPathComponent) }
        guard let data = try? Data(contentsOf: url) else {
            throw SandboxError.notText(url.lastPathComponent)
        }
        if let text = String(data: data, encoding: .utf8) { return text }
        if let text = String(data: data, encoding: .isoLatin1) { return text }
        throw SandboxError.notText(url.lastPathComponent)
    }

    // MARK: - 写

    @discardableResult
    func write(path: String, content: String, append: Bool) throws -> String {
        let url = try resolve(path)
        try manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if append, manager.fileExists(atPath: url.path) {
            let handle = try FileHandle(forWritingTo: url)
            handle.seekToEndOfFile()
            handle.write(Data(content.utf8))
            try handle.close()
        } else {
            try content.write(to: url, atomically: true, encoding: .utf8)
        }
        return "已写入 \(relativePath(of: url))（\(sizeText(of: url))）"
    }

    // MARK: - 搜索

    func search(pattern: String, path: String, maxHits: Int) throws -> String {
        guard !pattern.isEmpty else { return "pattern 不能为空" }
        let base = try resolve(path)
        let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
        var hits: [String] = []
        var scanned = 0

        var files: [URL] = []
        var isDirectory: ObjCBool = false
        if manager.fileExists(atPath: base.path, isDirectory: &isDirectory), isDirectory.boolValue {
            if let enumerator = manager.enumerator(at: base,
                                                   includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey],
                                                   options: [.skipsHiddenFiles]) {
                while let item = enumerator.nextObject() as? URL {
                    let isDir = (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                    if isDir { continue }
                    if Self.binaryExtensions.contains(item.pathExtension.lowercased()) { continue }
                    let size = (try? item.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                    if size > 2 * 1024 * 1024 { continue }
                    files.append(item)
                    if files.count >= 400 { break }
                }
            }
        } else {
            files = [base]
        }

        for file in files {
            guard let text = try? textContent(of: file) else { continue }
            scanned += 1
            let lines = text.components(separatedBy: "\n")
            for (index, line) in lines.enumerated() {
                guard hits.count < maxHits else { break }
                let matched: Bool
                if let regex {
                    matched = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil
                } else {
                    matched = line.localizedCaseInsensitiveContains(pattern)
                }
                if matched {
                    let snippet = line.count > 180 ? String(line.prefix(180)) + "…" : line
                    hits.append("\(relativePath(of: file)):\(index + 1): \(snippet)")
                }
            }
            if hits.count >= maxHits { break }
        }

        if hits.isEmpty {
            return "在 \(relativePath(of: base)) 的 \(scanned) 个文本文件里没有匹配「\(pattern)」"
        }
        return "命中 \(hits.count) 处（扫描 \(scanned) 个文件）：\n" + hits.joined(separator: "\n")
    }

    // MARK: - 删除与导入

    @discardableResult
    func delete(path: String) throws -> String {
        let url = try resolve(path)
        guard url.standardizedFileURL.path != root.standardizedFileURL.path else {
            return "不能删除沙箱根目录"
        }
        guard manager.fileExists(atPath: url.path) else {
            throw SandboxError.notFound(relativePath(of: url))
        }
        try manager.removeItem(at: url)
        return "已删除 \(relativePath(of: url))"
    }

    /// 外部文件（文件 App / 其他 App / 分享）拷进沙箱
    func importFile(from source: URL) throws -> URL {
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }

        let inbox = root.appendingPathComponent("inbox", isDirectory: true)
        try? manager.createDirectory(at: inbox, withIntermediateDirectories: true)

        let baseName = source.deletingPathExtension().lastPathComponent
        let ext = source.pathExtension
        var destination = inbox.appendingPathComponent(source.lastPathComponent)
        var counter = 2
        while manager.fileExists(atPath: destination.path) {
            let name = ext.isEmpty ? "\(baseName) \(counter)" : "\(baseName) \(counter).\(ext)"
            destination = inbox.appendingPathComponent(name)
            counter += 1
        }
        try manager.copyItem(at: source, to: destination)
        return destination
    }

    func storePNG(_ data: Data, name: String) throws -> URL {
        try manager.createDirectory(at: imagesDirectory, withIntermediateDirectories: true)
        let url = imagesDirectory.appendingPathComponent(name)
        try data.write(to: url, options: .atomic)
        return url
    }

    // MARK: - 统计

    func sizeText(of url: URL) -> String {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
    }

    func stats() -> (count: Int, bytes: Int64) {
        var count = 0
        var bytes: Int64 = 0
        if let enumerator = manager.enumerator(at: root,
                                               includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey],
                                               options: [.skipsHiddenFiles]) {
            while let item = enumerator.nextObject() as? URL {
                let isDir = (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
                if isDir { continue }
                count += 1
                bytes += Int64((try? item.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
            }
        }
        return (count, bytes)
    }

    func clearAll() throws {
        let items = (try? manager.contentsOfDirectory(at: root,
                                                      includingPropertiesForKeys: nil,
                                                      options: [.skipsHiddenFiles])) ?? []
        for item in items {
            try? manager.removeItem(at: item)
        }
        try? manager.createDirectory(at: imagesDirectory, withIntermediateDirectories: true)
        try? manager.createDirectory(at: root.appendingPathComponent("inbox", isDirectory: true),
                                     withIntermediateDirectories: true)
    }
}
