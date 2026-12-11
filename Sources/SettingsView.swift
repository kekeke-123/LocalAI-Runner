import SwiftUI
import UIKit

struct SettingsView: View {
    @EnvironmentObject private var store: ChatStore
    @Environment(\.dismiss) private var dismiss
    @State private var needsReload = false
    @State private var showSandbox = false
    @State private var sandboxSummary = "—"
    @State private var dataPermissionSummary = "查看"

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
                    Stepper(value: $store.settings.batchSize, in: 128...2048, step: 128) {
                        Text("批大小 \(store.settings.batchSize)")
                    }
                    Toggle("KV cache 量化（q8_0）", isOn: $store.settings.kvQuantized)
                    Toggle("Flash Attention", isOn: $store.settings.flashAttention)
                } header: {
                    Text("速度")
                } footer: {
                    Text("KV 量化把注意力缓存压成 8 位，内存带宽省一半，A14 上解码通常快一截；它依赖 Flash Attention，关掉 FA 会自动退回 f16。批大小只影响长提示的预填充速度。这几项改完都要重新加载模型。")
                }

                Section {
                    Picker("工作模式", selection: $store.settings.agentMode) {
                        ForEach(AgentMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)

                    Picker("授权方式", selection: $store.settings.permissionMode) {
                        ForEach(PermissionMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }

                    Text(store.settings.permissionMode.detail)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                } header: {
                    Text("模式")
                } footer: {
                    Text("对话模式：只聊天，不读文件、不碰手机数据、不调用任何工具。工作模式：可以调用工具。授权方式决定工具调用前要不要问你——「完全允许」也会在对话里留一行调用记录。")
                }

                Section {
                    Toggle("允许模型调用工具", isOn: $store.settings.enableTools)
                    Stepper(value: $store.settings.maxToolRounds, in: 0...8) {
                        Text("最多工具轮次 \(store.settings.maxToolRounds)")
                    }
                    Button {
                        showSandbox = true
                    } label: {
                        LabeledContent("沙箱文件", value: sandboxSummary)
                    }
                    Button("清空沙箱", role: .destructive) {
                        try? Sandbox.shared.clearAll()
                        refreshSandbox()
                    }
                } header: {
                    Text("工具与沙箱")
                } footer: {
                    Text("开启后模型可以列目录、按行读文件（文本/代码/CSV/PDF）、写文件、正则搜索、删除文件，以及把 SVG 渲染成图片。全部在 App 沙箱内完成，不联网。小模型偶尔会无视格式，这时把轮次调低一点更省时间。")
                }

                Section {
                    LabeledContent("定位", value: "按需询问")
                    LabeledContent("通讯录", value: "按需询问")
                    LabeledContent("照片", value: "按需询问")
                    LabeledContent("蓝牙", value: "按需询问")
                    Button("打开系统设置里本 App 的权限") {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                } header: {
                    Text("手机数据权限")
                } footer: {
                    Text("首次读取某一类数据时系统会弹授权框，拒绝后只能去系统设置里改。iOS 不允许 App 扫描「附近 Wi-Fi 列表」，所以这项只能拿到当前网络和 Wi-Fi 名称。")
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
                        LabeledContent("后端", value: info.backend.isEmpty ? info.compute : info.backend)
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
            .onChange(of: store.settings.batchSize) { _ in needsReload = true }
            .onChange(of: store.settings.kvQuantized) { _ in needsReload = true }
            .onChange(of: store.settings.flashAttention) { _ in needsReload = true }
            .onAppear(perform: refreshSandbox)
            .sheet(isPresented: $showSandbox) {
                SandboxView().environmentObject(store).onDisappear(perform: refreshSandbox)
            }
        }
    }

    private func refreshSandbox() {
        let stats = Sandbox.shared.stats()
        sandboxSummary = "\(stats.count) 个 · " + ByteCountFormatter.string(fromByteCount: stats.bytes, countStyle: .file)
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
