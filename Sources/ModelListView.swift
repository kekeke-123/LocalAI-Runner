import SwiftUI
import UniformTypeIdentifiers

struct ModelListView: View {
    @EnvironmentObject private var store: ChatStore
    @Environment(\.dismiss) private var dismiss
    @State private var importing = false

    private var allowedTypes: [UTType] {
        if let type = UTType(filenameExtension: "gguf") {
            return [type, .data]
        }
        return [.data]
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if store.models.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("还没有模型文件")
                                .font(.system(size: 15, weight: .medium))
                            Text("点右上角加号从“文件”里挑一个 .gguf 文件，或用数据线在访达 / iTunes 的“文件共享”里把模型拖进“本地推理 / Models”。")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    } else {
                        ForEach(store.models) { model in
                            row(for: model)
                        }
                    }
                } header: {
                    Text("模型")
                } footer: {
                    Text("支持 GGUF 格式的 Qwen、Llama、Gemma 等架构。iPhone 上建议用 Q4_K_M 之类的 4 bit 量化，参数量 0.3B–4B 比较合适。")
                }

                if store.isImporting {
                    Section {
                        HStack(spacing: 10) {
                            ProgressView(value: store.importProgress)
                            Text("\(Int(store.importProgress * 100))%")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    } header: {
                        Text("正在导入")
                    }
                }

                if let info = store.loadedInfo {
                    Section("当前加载") {
                        LabeledContent("模型", value: info.title)
                        LabeledContent("量化", value: info.quantization)
                        LabeledContent("参数量", value: Self.params(info.parameterCount))
                        LabeledContent("上下文", value: "\(info.contextSize)")
                        LabeledContent("GPU 层数", value: info.gpuLayers < 0 ? "全部（\(info.compute)）" : "\(info.gpuLayers)（\(info.compute)）")
                        LabeledContent("线程数", value: "\(info.threads)")
                    }
                }

                Section("存储") {
                    LabeledContent("可用空间", value: ChatStore.freeSpaceText())
                    LabeledContent("模型目录", value: "文件 App / 本地推理 / Models")
                }
            }
            .navigationTitle("模型")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        importing = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .disabled(store.isImporting)
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .fileImporter(isPresented: $importing,
                          allowedContentTypes: allowedTypes,
                          allowsMultipleSelection: true) { result in
                handle(result)
            }
        }
    }

    private func row(for model: LocalModel) -> some View {
        Button {
            store.loadModel(model)
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(model.name)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(.primary)
                        if model.isBundled {
                            Text("内置")
                                .font(.system(size: 10, weight: .medium))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color.secondary.opacity(0.18), in: RoundedRectangle(cornerRadius: 4))
                        }
                    }
                    Text(model.sizeText)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if store.currentModel?.id == model.id, store.loadedInfo != nil {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Color(red: 0.49, green: 0.83, blue: 0.63))
                }
            }
        }
        .swipeActions(edge: .trailing) {
            if !model.isBundled {
                Button(role: .destructive) {
                    store.delete(model)
                } label: {
                    Text("删除")
                }
            }
        }
    }

    private func handle(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            store.importModels(urls)
        case .failure(let error):
            store.errorMessage = error.localizedDescription
        }
    }

    private static func params(_ count: UInt64) -> String {
        let billions = Double(count) / 1_000_000_000
        if billions >= 0.01 {
            return String(format: "%.2fB", billions)
        }
        return String(format: "%.0fM", Double(count) / 1_000_000)
    }
}
