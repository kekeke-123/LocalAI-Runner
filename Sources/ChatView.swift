import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct ChatView: View {
    @EnvironmentObject private var store: ChatStore
    @State private var showModels = false
    @State private var showSettings = false
    @State private var showSandbox = false
    @State private var showConversations = false
    @State private var showImporter = false
    @State private var previewImage: ImagePreviewItem?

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
                        showConversations = true
                    } label: {
                        Image(systemName: "bubble.left.and.bubble.right")
                    }
                }
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button {
                        Haptics.tap()
                        store.newConversation()
                    } label: {
                        Image(systemName: "square.and.pencil")
                    }
                    .disabled(!store.canChat || store.isGenerating)
                    Button {
                        Haptics.tap()
                        showModels = true
                    } label: {
                        Image(systemName: "cpu")
                    }
                    Menu {
                        Button {
                            store.settings.agentMode = store.settings.agentMode == .work ? .chat : .work
                        } label: {
                            Label(store.settings.agentMode == .work ? "切到对话模式" : "切到工作模式",
                                  systemImage: store.settings.agentMode == .work ? "bubble.left" : "hammer")
                        }
                        Button { showSandbox = true } label: { Label("沙箱文件", systemImage: "folder") }
                        Button { showSettings = true } label: { Label("设置", systemImage: "slider.horizontal.3") }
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
            .sheet(isPresented: $showConversations) {
                ConversationListView().environmentObject(store)
            }
            .fileImporter(isPresented: Binding(
                get: { store.externalFilePrompt != nil },
                set: { if !$0 { store.resolveExternalFile(nil) } }),
                          allowedContentTypes: [.item]) { result in
                switch result {
                case .success(let url): store.resolveExternalFile(url)
                case .failure: store.resolveExternalFile(nil)
                }
            }
            .overlay { approvalOverlay }
            .sheet(isPresented: $showSandbox) {
                SandboxView().environmentObject(store)
            }
            .fileImporter(isPresented: $showImporter,
                          allowedContentTypes: [.item],
                          allowsMultipleSelection: true) { result in
                switch result {
                case .success(let urls):
                    store.attachFiles(urls)
                case .failure(let error):
                    store.errorMessage = "选择文件失败：\(error.localizedDescription)"
                }
            }
            .sheet(item: $previewImage) { item in
                ImagePreviewView(path: item.id)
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
                                   onRegenerate: store.canChat && !store.isGenerating ? { store.regenerate() } : nil,
                                   onContinue: { store.continueInNewConversation(from: message.id) },
                                   onImageTap: { previewImage = ImagePreviewItem(id: $0) })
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
                } else if store.isSummarizing {
                    summarizingCard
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
                     ? "全部推理由这台手机完成，不联网。可以发文件让它读，也能让它写文件、画图。"
                     : "导入一个 GGUF 文件，或直接用内置模型。")
                    .font(.system(size: 14))
                    .foregroundStyle(Palette.inkDim)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 10) {
                Button {
                    Haptics.tap()
                    showModels = true
                } label: {
                    Text(store.canChat ? "管理模型" : "导入模型")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(Palette.ink)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 11)
                }
                .glassSurface(Capsule(), tint: Palette.accent.opacity(0.28))

                if store.canChat {
                    Button {
                        Haptics.tap()
                        showImporter = true
                    } label: {
                        Text("发文件")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(Palette.ink)
                            .padding(.horizontal, 20)
                            .padding(.vertical, 11)
                    }
                    .glassSurface(Capsule())
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 56)
        .padding(.bottom, 20)
    }

    private var summarizingCard: some View {
        VStack(spacing: 12) {
            ProgressView()
            Text("正在把这段对话压成要点…")
                .font(.system(size: 13))
                .foregroundStyle(Palette.inkDim)
        }
        .padding(.horizontal, 26)
        .padding(.vertical, 20)
        .glassSurface(RoundedRectangle(cornerRadius: 24, style: .continuous))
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
        VStack(spacing: 8) {
            if !store.attachments.isEmpty {
                attachmentRow
            }
            modeBar
            if let info = store.loadedInfo {
                statusBar(info)
            }
            composerRow
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 4)
    }

    private var modeBar: some View {
        HStack(spacing: 6) {
            ForEach(AgentMode.allCases) { mode in
                Button {
                    Haptics.tap()
                    store.settings.agentMode = mode
                } label: {
                    Text(mode.title)
                        .font(.system(size: 11.5, weight: store.settings.agentMode == mode ? .semibold : .regular))
                        .foregroundStyle(store.settings.agentMode == mode ? Palette.ink : Palette.inkDim)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 5)
                }
                .buttonStyle(.plain)
                .glassSurface(Capsule(), tint: store.settings.agentMode == mode ? Palette.accent.opacity(0.26) : nil)
            }
            Spacer(minLength: 0)
            Text(store.settings.agentMode == .work
                 ? "权限：" + store.settings.permissionMode.title
                 : "不调用任何工具")
                .font(.system(size: 10.5))
                .foregroundStyle(Palette.inkDim.opacity(0.85))
        }
        .padding(.horizontal, 4)
    }

    @ViewBuilder
    private var approvalOverlay: some View {
        if let request = store.pendingApproval {
            ZStack {
                Color.black.opacity(0.5).ignoresSafeArea()
                VStack(alignment: .leading, spacing: 13) {
                    HStack(spacing: 8) {
                        Image(systemName: ToolRegistry.icon(for: request.tool))
                            .font(.system(size: 13))
                        Text(request.tool)
                            .font(.system(size: 14, weight: .semibold))
                        Spacer()
                        if request.risk == .high {
                            Text("高危")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(Color(red: 0.98, green: 0.72, blue: 0.56))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color(red: 0.95, green: 0.55, blue: 0.4).opacity(0.22), in: Capsule())
                        }
                    }
                    .foregroundStyle(Palette.ink)

                    Text(request.detail)
                        .font(.system(size: 12.5))
                        .foregroundStyle(Palette.inkDim)

                    if !request.summary.isEmpty {
                        Text(request.summary)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(Palette.inkDim.opacity(0.75))
                            .lineLimit(2)
                    }

                    HStack(spacing: 10) {
                        Button {
                            Haptics.tap()
                            store.denyPendingTool()
                        } label: {
                            Text("拒绝")
                                .font(.system(size: 14))
                                .foregroundStyle(Palette.inkDim)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                        }
                        .glassSurface(Capsule())

                        Button {
                            Haptics.tap()
                            store.approvePendingTool()
                        } label: {
                            Text("允许")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundStyle(Palette.ink)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                        }
                        .glassSurface(Capsule(), tint: Palette.accent.opacity(0.3))
                    }
                    .padding(.top, 2)
                }
                .padding(18)
                .glassSurface(RoundedRectangle(cornerRadius: 26, style: .continuous))
                .padding(.horizontal, 34)
            }
            .transition(.opacity)
        }
    }

    private var attachmentRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(store.attachments) { file in
                    HStack(spacing: 6) {
                        Image(systemName: "doc")
                            .font(.system(size: 10))
                        Text(file.name)
                            .font(.system(size: 11))
                            .lineLimit(1)
                        Button {
                            store.removeAttachment(file.id)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 9, weight: .bold))
                        }
                    }
                    .foregroundStyle(Palette.inkDim)
                    .padding(.leading, 10)
                    .padding(.trailing, 8)
                    .padding(.vertical, 6)
                    .glassSurface(Capsule())
                }
            }
            .padding(.horizontal, 4)
        }
    }

    private func statusBar(_ info: LoadedModelInfo) -> some View {
        HStack(spacing: 8) {
            Text(info.kvText)
            Text("·")
            Text(info.compute)
                .foregroundStyle(info.compute == "CPU" ? Color(red: 0.96, green: 0.62, blue: 0.4) : Palette.accent.opacity(0.85))
            Spacer(minLength: 0)
            if store.isGenerating {
                Circle()
                    .fill(Palette.accent)
                    .frame(width: 5, height: 5)
            }
            Text(store.statusText)
                .lineLimit(1)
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
            Button {
                Haptics.tap()
                showImporter = true
            } label: {
                Image(systemName: "paperclip")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Palette.inkDim)
                    .frame(width: 42, height: 42)
            }
            .glassSurface(Circle())
            .disabled(!store.canChat)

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
        store.canChat && (!store.input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !store.attachments.isEmpty)
    }
}

struct ImagePreviewItem: Identifiable {
    let id: String
}

struct ImagePreviewView: View {
    let path: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let image = UIImage(contentsOfFile: Sandbox.shared.url(forRelative: path).path) {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .padding(12)
            } else {
                Text("图片读取失败")
                    .foregroundStyle(Palette.inkDim)
            }
            VStack {
                HStack {
                    Spacer()
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(Palette.ink)
                            .frame(width: 38, height: 38)
                            .glassSurface(Circle())
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
                Spacer()
            }
        }
    }
}

struct MessageRow: View {
    let message: ChatMessage
    let streaming: Bool
    let thinking: Bool
    let isLast: Bool
    let onRegenerate: (() -> Void)?
    let onContinue: () -> Void
    let onImageTap: (String) -> Void

    @State private var showReasoning = false

    private var isUser: Bool { message.role == .user }

    var body: some View {
        HStack {
            if isUser { Spacer(minLength: 46) }

            VStack(alignment: .leading, spacing: 9) {
                if let reasoning = message.reasoning, !reasoning.isEmpty {
                    reasoningBox(reasoning)
                }

                if !message.toolRuns.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(message.toolRuns) { run in
                            ToolChip(run: run)
                        }
                    }
                }

                if !message.imagePaths.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(message.imagePaths, id: \.self) { path in
                            if let image = UIImage(contentsOfFile: Sandbox.shared.url(forRelative: path).path) {
                                Image(uiImage: image)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(maxWidth: 230, maxHeight: 230)
                                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .strokeBorder(Palette.hairline, lineWidth: 0.7)
                                    }
                                    .onTapGesture { onImageTap(path) }
                            }
                        }
                    }
                }

                if !message.text.isEmpty {
                    if isUser {
                        Text(message.text)
                            .font(.system(size: 15.5))
                            .lineSpacing(5)
                            .textSelection(.enabled)
                            .foregroundStyle(Palette.ink)
                    } else {
                        MarkdownView(text: message.text, size: 15.5, light: streaming)
                            .foregroundStyle(Palette.ink.opacity(0.96))
                    }
                } else if thinking {
                    Text("思考中…")
                        .font(.system(size: 14))
                        .foregroundStyle(Palette.inkDim)
                } else if streaming {
                    TypingDots()
                }

                if !message.attachments.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(message.attachments, id: \.self) { name in
                            HStack(spacing: 4) {
                                Image(systemName: "doc.fill")
                                    .font(.system(size: 9))
                                Text(name)
                                    .font(.system(size: 11))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(Palette.inkDim)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Palette.ink.opacity(0.06), in: Capsule())
                        }
                    }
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
                if !isUser {
                    Button {
                        onContinue()
                    } label: {
                        Label("在新对话继续", systemImage: "arrow.triangle.branch")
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

struct ToolChip: View {
    let run: ToolRun
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeInOut(duration: 0.16)) {
                    expanded.toggle()
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: ToolRegistry.icon(for: run.name))
                        .font(.system(size: 10, weight: .medium))
                    Text(run.name)
                        .font(.system(size: 11, weight: .medium))
                    if !run.summary.isEmpty {
                        Text(run.summary)
                            .font(.system(size: 11))
                            .lineLimit(1)
                            .foregroundStyle(Palette.inkDim.opacity(0.8))
                    }
                    Spacer(minLength: 6)
                    if run.auto {
                        Text("自动")
                            .font(.system(size: 8.5))
                            .foregroundStyle(Palette.inkDim.opacity(0.6))
                    }
                    Text(String(format: "%.1fs", run.seconds))
                        .font(.system(size: 9))
                        .monospacedDigit()
                        .foregroundStyle(Palette.inkDim.opacity(0.7))
                    Image(systemName: run.ok ? "checkmark.circle" : "exclamationmark.circle")
                        .font(.system(size: 10))
                }
                .foregroundStyle(run.ok ? Palette.inkDim : Color(red: 0.95, green: 0.62, blue: 0.45))
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
            }
            .buttonStyle(.plain)
            .glassSurface(Capsule())

            if expanded {
                ScrollView(.vertical, showsIndicators: false) {
                    Text(run.output)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Palette.inkDim)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                }
                .frame(maxHeight: 200)
                .background(Palette.ink.opacity(0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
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
