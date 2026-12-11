import SwiftUI
import UIKit

struct ChatView: View {
    @EnvironmentObject private var store: ChatStore
    @State private var showModels = false
    @State private var showSettings = false

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground()
                transcript
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                composer
            }
            .navigationTitle(store.currentModel?.name ?? "本地推理")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        Haptics.tap()
                        store.clearConversation()
                    } label: {
                        Image(systemName: "square.and.pencil")
                    }
                    .disabled(!store.canChat)
                }
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button {
                        Haptics.tap()
                        showModels = true
                    } label: {
                        Image(systemName: "cpu")
                    }
                    Button {
                        Haptics.tap()
                        showSettings = true
                    } label: {
                        Image(systemName: "ellipsis.circle")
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
        .tint(Palette.accent)
    }

    // MARK: - 消息流

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 20) {
                    if store.messages.isEmpty {
                        emptyState
                    }
                    ForEach(store.messages) { message in
                        MessageRow(message: message,
                                   streaming: isStreaming(message),
                                   thinking: store.thinkingIDs.contains(message.id),
                                   isLast: message.id == store.messages.last?.id,
                                   onRegenerate: store.canChat && !store.isGenerating ? { store.regenerate() } : nil)
                            .id(message.id)
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 18)
            }
            .scrollDismissesKeyboard(.interactively)
            .overlay {
                if store.isLoadingModel {
                    loadingCard
                }
            }
            .onChange(of: store.pulse) { _ in
                proxy.scrollTo("bottom", anchor: .bottom)
            }
            .onChange(of: store.messages.count) { _ in
                withAnimation(.easeOut(duration: 0.18)) {
                    proxy.scrollTo("bottom", anchor: .bottom)
                }
            }
        }
    }

    private func isStreaming(_ message: ChatMessage) -> Bool {
        guard store.isGenerating, let last = store.messages.last else { return false }
        return last.id == message.id && message.role == .assistant
    }

    private var emptyState: some View {
        VStack(spacing: 18) {
            Image(systemName: store.canChat ? "checkmark.seal" : "shippingbox")
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(Palette.accent)
                .frame(width: 64, height: 64)
                .glassSurface(Circle())

            VStack(spacing: 8) {
                Text(store.canChat ? "准备就绪" : "还没有模型")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                Text(store.canChat
                     ? "全部推理由这台手机完成，不联网。直接提问。"
                     : "导入一个 GGUF 文件，或直接用内置模型。")
                    .font(.system(size: 14))
                    .foregroundStyle(Palette.inkDim)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button {
                Haptics.tap()
                showModels = true
            } label: {
                Text(store.canChat ? "管理模型" : "导入模型")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Palette.ink)
                    .padding(.horizontal, 22)
                    .padding(.vertical, 11)
            }
            .glassSurface(Capsule(), tint: Palette.accent.opacity(0.28))
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 60)
        .padding(.bottom, 20)
    }

    private var loadingCard: some View {
        VStack(spacing: 12) {
            ProgressView()
            Text("正在加载模型")
                .font(.system(size: 13))
                .foregroundStyle(Palette.inkDim)
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 22)
        .glassSurface(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    // MARK: - 输入区

    private var composer: some View {
        VStack(spacing: 10) {
            if let info = store.loadedInfo {
                statusBar(info)
            }
            composerRow
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 4)
    }

    private func statusBar(_ info: LoadedModelInfo) -> some View {
        HStack(spacing: 10) {
            Text(info.quantization)
            Text("·")
            Text("\(info.contextSize) ctx")
            if info.compute == "CPU" {
                Text("·")
                Text("CPU")
                    .foregroundStyle(Color(red: 0.96, green: 0.62, blue: 0.4))
            }
            Spacer(minLength: 0)
            if store.isGenerating, store.phase == .generating {
                Circle()
                    .fill(Palette.accent)
                    .frame(width: 5, height: 5)
            }
            Text(store.statusText)
                .monospacedDigit()
        }
        .font(.system(size: 11))
        .foregroundStyle(Palette.inkDim)
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .glassSurface(Capsule())
        .padding(.horizontal, 4)
    }

    @ViewBuilder
    private var composerRow: some View {
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: 14) {
                rowContent
            }
        } else {
            rowContent
        }
    }

    private var rowContent: some View {
        HStack(alignment: .bottom, spacing: 10) {
            TextField("问点什么", text: $store.input, axis: .vertical)
                .lineLimit(1...6)
                .font(.system(size: 15.5))
                .foregroundStyle(Palette.ink)
                .padding(.horizontal, 17)
                .padding(.vertical, 12)
                .glassSurface(Capsule())
                .disabled(!store.canChat)

            Button {
                Haptics.tap()
                if store.isGenerating {
                    store.stop()
                } else {
                    store.send()
                }
            } label: {
                Image(systemName: store.isGenerating ? "stop.fill" : "arrow.up")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(activeSend || store.isGenerating ? Palette.ink : Palette.inkDim)
                    .frame(width: 46, height: 46)
            }
            .glassSurface(Circle(), tint: activeSend || store.isGenerating ? Palette.accent.opacity(0.30) : nil)
            .disabled(!store.isGenerating && !activeSend)
        }
    }

    private var activeSend: Bool {
        store.canChat && !store.input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

struct MessageRow: View {
    let message: ChatMessage
    let streaming: Bool
    let thinking: Bool
    let isLast: Bool
    let onRegenerate: (() -> Void)?

    @State private var showReasoning = false

    private var isUser: Bool { message.role == .user }

    var body: some View {
        HStack {
            if isUser { Spacer(minLength: 46) }

            VStack(alignment: .leading, spacing: 9) {
                if let reasoning = message.reasoning, !reasoning.isEmpty {
                    reasoningBox(reasoning)
                }

                if !message.text.isEmpty {
                    Text(message.text)
                        .font(.system(size: 15.5))
                        .lineSpacing(5)
                        .textSelection(.enabled)
                        .foregroundStyle(isUser ? Palette.ink : Palette.ink.opacity(0.96))
                } else if thinking {
                    Text("思考中…")
                        .font(.system(size: 14))
                        .foregroundStyle(Palette.inkDim)
                } else if streaming {
                    TypingDots()
                }
            }
            .padding(.horizontal, isUser ? 16 : 0)
            .padding(.vertical, isUser ? 11 : 0)
            .background {
                if isUser {
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(Palette.accent.opacity(0.16))
                        .overlay {
                            RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .strokeBorder(Palette.accent.opacity(0.22), lineWidth: 0.8)
                        }
                }
            }
            .contextMenu {
                if !message.text.isEmpty {
                    Button {
                        UIPasteboard.general.string = message.text
                        Haptics.success()
                    } label: {
                        Label("复制", systemImage: "doc.on.doc")
                    }
                }
                if isLast, !isUser, let onRegenerate {
                    Button {
                        onRegenerate()
                    } label: {
                        Label("重新生成", systemImage: "arrow.clockwise")
                    }
                }
            }

            if !isUser { Spacer(minLength: 0) }
        }
    }

    private func reasoningBox(_ reasoning: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Button {
                withAnimation(.easeInOut(duration: 0.16)) {
                    showReasoning.toggle()
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .rotationEffect(.degrees(showReasoning ? 90 : 0))
                    Text(thinking ? "思考中 · \(reasoning.count) 字" : "思考过程 · \(reasoning.count) 字")
                        .font(.system(size: 11, weight: .medium))
                }
                .foregroundStyle(Palette.inkDim)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
            }
            .buttonStyle(.plain)
            .glassSurface(Capsule())

            if showReasoning {
                Text(reasoning)
                    .font(.system(size: 12.5))
                    .lineSpacing(3.5)
                    .foregroundStyle(Palette.inkDim)
                    .textSelection(.enabled)
                    .padding(.leading, 12)
                    .overlay(alignment: .leading) {
                        Capsule()
                            .fill(Palette.hairline)
                            .frame(width: 2)
                    }
            }
        }
    }
}

struct TypingDots: View {
    @State private var animate = false

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<3, id: \.self) { index in
                Circle()
                    .fill(Palette.inkDim)
                    .frame(width: 5, height: 5)
                    .opacity(animate ? 1 : 0.3)
                    .animation(.easeInOut(duration: 0.55).repeatForever().delay(Double(index) * 0.16),
                               value: animate)
            }
        }
        .frame(height: 18)
        .onAppear { animate = true }
    }
}
