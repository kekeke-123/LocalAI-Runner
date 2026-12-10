import SwiftUI

struct ChatView: View {
    @EnvironmentObject private var store: ChatStore
    @State private var showModels = false
    @State private var showSettings = false

    private let accent = Color(red: 0.49, green: 0.83, blue: 0.63)
    private let canvas = Color(white: 0.07)

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                transcript
                Divider().overlay(Color(white: 0.16))
                composer
            }
            .background(canvas)
            .navigationTitle(store.currentModel?.name ?? "本地推理")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        store.clearConversation()
                    } label: {
                        Image(systemName: "square.and.pencil")
                    }
                    .disabled(!store.canChat)
                }
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button {
                        showModels = true
                    } label: {
                        Image(systemName: "cpu")
                    }
                    Button {
                        showSettings = true
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                    }
                }
            }
            .sheet(isPresented: $showModels) {
                ModelListView().environmentObject(store)
            }
            .sheet(isPresented: $showSettings) {
                SettingsView().environmentObject(store)
            }
            .alert("出错了", isPresented: Binding(
                get: { store.errorMessage != nil },
                set: { if !$0 { store.errorMessage = nil } })) {
                Button("知道了") { store.errorMessage = nil }
            } message: {
                Text(store.errorMessage ?? "")
            }
        }
        .tint(accent)
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if store.messages.isEmpty {
                        emptyState
                    }
                    ForEach(store.messages) { message in
                        MessageRow(message: message,
                                   streaming: isStreaming(message),
                                   thinking: store.thinkingIDs.contains(message.id))
                            .id(message.id)
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
            }
            .scrollDismissesKeyboard(.interactively)
            .overlay {
                if store.isLoadingModel {
                    loadingOverlay
                }
            }
            .onChange(of: store.pulse) { _ in
                proxy.scrollTo("bottom", anchor: .bottom)
            }
        }
    }

    private func isStreaming(_ message: ChatMessage) -> Bool {
        guard store.isGenerating, let last = store.messages.last else { return false }
        return last.id == message.id && message.role == .assistant
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(store.canChat ? "模型已加载" : "还没有模型")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(.white)
            Text(store.canChat
                 ? "全部推理由本机完成，不会联网。直接提问即可。"
                 : "导入一个 GGUF 模型文件后即可离线对话，模型只在设备上运行。")
                .font(.system(size: 14))
                .foregroundStyle(Color(white: 0.62))
                .fixedSize(horizontal: false, vertical: true)
            Button {
                showModels = true
            } label: {
                Text(store.canChat ? "管理模型" : "导入模型")
                    .font(.system(size: 14, weight: .medium))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .background(accent.opacity(0.16), in: Capsule())
                    .foregroundStyle(accent)
            }
            .padding(.top, 4)
        }
        .padding(.top, 40)
        .padding(.bottom, 10)
    }

    private var loadingOverlay: some View {
        VStack(spacing: 10) {
            ProgressView()
            Text("正在加载模型")
                .font(.system(size: 13))
                .foregroundStyle(Color(white: 0.7))
        }
        .padding(24)
        .background(Color(white: 0.12), in: RoundedRectangle(cornerRadius: 16))
    }

    private var composer: some View {
        VStack(spacing: 8) {
            if let info = store.loadedInfo {
                HStack(spacing: 8) {
                    Text(info.quantization)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color(white: 0.16), in: RoundedRectangle(cornerRadius: 4))
                    Text("\(info.contextSize) ctx")
                    Spacer()
                    Text(store.statusText)
                }
                .font(.system(size: 11))
                .foregroundStyle(Color(white: 0.55))
                .padding(.horizontal, 16)
                .padding(.top, 8)
            }

            HStack(alignment: .bottom, spacing: 10) {
                TextField("输入消息", text: $store.input, axis: .vertical)
                    .lineLimit(1...6)
                    .font(.system(size: 15))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(Color(white: 0.14), in: RoundedRectangle(cornerRadius: 18))
                    .disabled(!store.canChat)
                    .submitLabel(.return)

                Button {
                    if store.isGenerating {
                        store.stop()
                    } else {
                        store.send()
                    }
                } label: {
                    Image(systemName: store.isGenerating ? "stop.fill" : "arrow.up")
                        .font(.system(size: 15, weight: .bold))
                        .frame(width: 38, height: 38)
                        .background(canSend || store.isGenerating ? accent : Color(white: 0.2), in: Circle())
                        .foregroundStyle(canSend || store.isGenerating ? Color.black : Color(white: 0.45))
                }
                .disabled(!store.isGenerating && !canSend)
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 10)
            .padding(.top, store.loadedInfo == nil ? 10 : 0)
        }
        .background(canvas)
    }

    private var canSend: Bool {
        store.canChat && !store.input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

struct MessageRow: View {
    let message: ChatMessage
    let streaming: Bool
    let thinking: Bool

    @State private var showReasoning = false

    private var isUser: Bool { message.role == .user }

    var body: some View {
        HStack {
            if isUser { Spacer(minLength: 44) }

            VStack(alignment: .leading, spacing: 8) {
                if let reasoning = message.reasoning, !reasoning.isEmpty {
                    reasoningBox(reasoning)
                }

                if !message.text.isEmpty {
                    Text(message.text)
                        .font(.system(size: 15))
                        .lineSpacing(4)
                        .textSelection(.enabled)
                        .foregroundStyle(isUser ? Color.black : Color(white: 0.93))
                } else if thinking {
                    Text("思考中…")
                        .font(.system(size: 14))
                        .foregroundStyle(Color(white: 0.5))
                } else if streaming {
                    Text("…")
                        .font(.system(size: 15))
                        .foregroundStyle(Color(white: 0.5))
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(
                RoundedRectangle(cornerRadius: 16)
                    .fill(isUser
                          ? Color(red: 0.49, green: 0.83, blue: 0.63)
                          : Color(white: 0.13))
            )

            if !isUser { Spacer(minLength: 24) }
        }
    }

    private func reasoningBox(_ reasoning: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                showReasoning.toggle()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: showReasoning ? "chevron.down" : "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                    Text(thinking ? "思考中 · \(reasoning.count) 字" : "思考过程 · \(reasoning.count) 字")
                        .font(.system(size: 11, weight: .medium))
                }
                .foregroundStyle(Color(white: 0.55))
            }
            .buttonStyle(.plain)

            if showReasoning {
                Text(reasoning)
                    .font(.system(size: 12))
                    .lineSpacing(3)
                    .foregroundStyle(Color(white: 0.55))
                    .textSelection(.enabled)
                    .padding(.leading, 14)
                    .overlay(alignment: .leading) {
                        Rectangle()
                            .fill(Color(white: 0.22))
                            .frame(width: 2)
                    }
            }
        }
    }
}
