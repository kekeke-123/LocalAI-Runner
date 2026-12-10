import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var store: ChatStore
    @Environment(\.dismiss) private var dismiss
    @State private var needsReload = false

    private let contextOptions = [1024, 2048, 4096, 8192, 16384]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("上下文长度", selection: $store.settings.contextSize) {
                        ForEach(contextOptions, id: \.self) { value in
                            Text("\(value)").tag(value)
                        }
                    }
                    Toggle("全部层交给 GPU", isOn: Binding(
                        get: { store.settings.gpuLayers < 0 },
                        set: { store.settings.gpuLayers = $0 ? -1 : 0 }))
                    Toggle("关闭思考（Qwen3 系列）", isOn: $store.settings.disableThinking)
                    Stepper(value: $store.settings.threadCount, in: 2...8) {
                        Text("线程数 \(store.settings.threadCount)")
                    }
                    Stepper(value: $store.settings.maxTokens, in: 64...4096, step: 64) {
                        Text("单次最多输出 \(store.settings.maxTokens) token")
                    }
                } header: {
                    Text("推理")
                } footer: {
                    Text("上下文越长占用内存越多，4096 通常够用。上下文、GPU 层数、线程数改完需要重新加载模型。关闭思考后会往用户消息末尾加 /no_think，0.8B 这类小模型建议一直开着，否则一句“你好”都能自省上百行。A14 上线程数 4 一般比 6 快。")
                }

                Section {
                    valueSlider(title: "温度", value: $store.settings.temperature, range: 0...2, step: 0.05, format: "%.2f")
                    valueSlider(title: "Top-P", value: $store.settings.topP, range: 0.1...1, step: 0.01, format: "%.2f")
                    valueSlider(title: "Min-P", value: $store.settings.minP, range: 0...0.5, step: 0.01, format: "%.2f")
                    Stepper(value: $store.settings.topK, in: 0...200, step: 5) {
                        Text("Top-K \(store.settings.topK)")
                    }
                    Stepper(value: $store.settings.repeatPenalty, in: 1...1.6, step: 0.02) {
                        Text(String(format: "重复惩罚 %.2f", store.settings.repeatPenalty))
                    }
                } header: {
                    Text("采样")
                } footer: {
                    Text("温度调到 0 附近会更稳定，代码和事实类问题建议 0.2–0.5。")
                }

                Section("系统提示词") {
                    TextEditor(text: $store.settings.systemPrompt)
                        .frame(minHeight: 96)
                        .font(.system(size: 14))
                }

                Section {
                    Toggle("启动时自动加载上次的模型", isOn: $store.settings.autoLoadLastModel)
                }

                if let info = store.loadedInfo {
                    Section("运行状态") {
                        LabeledContent("模型", value: info.title)
                        LabeledContent("量化", value: info.quantization)
                        LabeledContent("上下文", value: "\(info.contextSize)")
                        LabeledContent("GPU 层数", value: info.gpuLayers < 0 ? "全部（\(info.compute)）" : "\(info.gpuLayers)（\(info.compute)）")
                        LabeledContent("线程数", value: "\(info.threads)")
                    }
                }

                Section {
                    if needsReload, let model = store.currentModel {
                        Button("重新加载模型使设置生效") {
                            store.loadModel(model)
                            needsReload = false
                        }
                    }
                    Button("卸载模型", role: .destructive) {
                        store.unload()
                        dismiss()
                    }
                    .disabled(store.loadedInfo == nil)
                }
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .onChange(of: store.settings.contextSize) { _ in needsReload = true }
            .onChange(of: store.settings.gpuLayers) { _ in needsReload = true }
        }
    }

    private func valueSlider(title: String,
                             value: Binding<Double>,
                             range: ClosedRange<Double>,
                             step: Double,
                             format: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                Spacer()
                Text(String(format: format, value.wrappedValue))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Slider(value: value, in: range, step: step)
        }
    }
}
