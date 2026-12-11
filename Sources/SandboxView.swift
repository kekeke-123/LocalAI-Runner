import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct SandboxEntry: Identifiable, Hashable {
    let url: URL
    let relative: String

    var id: String { relative }
    var name: String { url.lastPathComponent }
    var isDirectory: Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false
    }
    var sizeText: String {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file)
    }
}

struct SandboxPreviewItem: Identifiable {
    let id: String
    let title: String
}

struct SandboxView: View {
    @EnvironmentObject private var store: ChatStore
    @Environment(\.dismiss) private var dismiss

    @State private var entries: [SandboxEntry] = []
    @State private var showImporter = false
    @State private var preview: SandboxPreviewItem?
    @State private var summary = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("位置", value: "Documents/Sandbox")
                    LabeledContent("占用", value: summary)
                } footer: {
                    Text("模型只能读写这个目录。你在对话里发的附件也会被拷进 inbox/，之后可以直接让它整理、检索、改写。")
                }

                Section("文件") {
                    if entries.isEmpty {
                        Text("空的。点右上角 + 从文件 App 导入，或者在对话里用回形针发文件。")
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                    }
                    ForEach(entries) { entry in
                        Button {
                            guard !entry.isDirectory else { return }
                            preview = SandboxPreviewItem(id: entry.relative, title: entry.name)
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: entry.isDirectory ? "folder" : iconName(for: entry.url))
                                    .foregroundStyle(entry.isDirectory ? Palette.accent : .secondary)
                                    .frame(width: 18)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(entry.name)
                                        .font(.system(size: 14))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Text(entry.relative)
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                if !entry.isDirectory {
                                    Text(entry.sizeText)
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .swipeActions {
                            Button(role: .destructive) {
                                try? Sandbox.shared.delete(path: entry.relative)
                                refresh()
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                }
            }
            .navigationTitle("沙箱")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("完成") { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showImporter = true
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
            .fileImporter(isPresented: $showImporter,
                          allowedContentTypes: [.item],
                          allowsMultipleSelection: true) { result in
                switch result {
                case .success(let urls):
                    store.attachFiles(urls)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { refresh() }
                case .failure(let error):
                    store.errorMessage = error.localizedDescription
                }
            }
            .sheet(item: $preview) { item in
                SandboxFilePreview(path: item.id, title: item.title)
            }
            .onAppear(perform: refresh)
            .refreshable { refresh() }
        }
    }

    private func refresh() {
        let root = Sandbox.shared.root
        var found: [SandboxEntry] = []
        if let enumerator = FileManager.default.enumerator(at: root,
                                                          includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey],
                                                          options: [.skipsHiddenFiles]) {
            while let url = enumerator.nextObject() as? URL {
                let relative = Sandbox.shared.relativePath(of: url)
                found.append(SandboxEntry(url: url, relative: relative))
            }
        }
        entries = found.sorted { $0.relative.localizedStandardCompare($1.relative) == .orderedAscending }
        let stats = Sandbox.shared.stats()
        summary = "\(stats.count) 个文件 · \(ByteCountFormatter.string(fromByteCount: stats.bytes, countStyle: .file))"
    }

    private func iconName(for url: URL) -> String {
        switch url.pathExtension.lowercased() {
        case "md", "txt": return "doc.text"
        case "csv", "json": return "tablecells"
        case "png", "jpg", "jpeg", "heic": return "photo"
        case "pdf": return "doc.richtext"
        case "swift", "py", "c", "cpp", "js", "h": return "chevron.left.forwardslash.chevron.right"
        default: return "doc"
        }
    }
}

struct SandboxFilePreview: View {
    let path: String
    let title: String
    @Environment(\.dismiss) private var dismiss
    @State private var text: String = "读取中…"

    var body: some View {
        NavigationStack {
            ScrollView {
                Text(text)
                    .font(.system(size: 12, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .onAppear {
                DispatchQueue.global(qos: .userInitiated).async {
                    let content: String
                    if let image = UIImage(contentsOfFile: Sandbox.shared.url(forRelative: path).path),
                       let data = image.pngData() {
                        content = "［图片］\(Int(image.size.width))×\(Int(image.size.height))，\(ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file))"
                    } else {
                        content = (try? Sandbox.shared.read(path: path, startLine: 1, lineCount: 400))
                            ?? "无法预览这个文件（可能是二进制）"
                    }
                    DispatchQueue.main.async { text = content }
                }
            }
        }
    }
}
