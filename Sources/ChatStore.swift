import Foundation
import SwiftUI

struct ChatMessage: Identifiable, Codable, Equatable {
    enum Role: String, Codable {
        case system
        case user
        case assistant
    }

    var id = UUID()
    var role: Role
    /// 展示用的正文（思考块已经被切走）
    var text: String
    /// 模型吐出的思考过程
    var reasoning: String?
    /// 模型的原始输出，流式解析用
    var raw: String?
}

struct LocalModel: Identifiable, Hashable {
    let url: URL
    let isBundled: Bool
    let sizeBytes: Int64

    var id: String { url.path }
    var name: String { url.deletingPathExtension().lastPathComponent }
    var sizeText: String { ByteCountFormatter.string(fromByteCount: sizeBytes, countStyle: .file) }
}

struct AppSettings: Codable {
    var contextSize: Int = 4096
    var gpuLayers: Int = -1
    var temperature: Double = 0.7
    var topK: Int = 40
    var topP: Double = 0.95
    var minP: Double = 0.05
    var repeatPenalty: Double = 1.1
    var maxTokens: Int = 512
    var systemPrompt: String = "你是一个运行在手机本地的助手。回答准确、直接，不啰嗦。"
    var autoLoadLastModel: Bool = true
    var disableThinking: Bool = true
    var threadCount: Int = 4

    var sampling: SamplingSettings {
        var value = SamplingSettings()
        value.temperature = Float(temperature)
        value.topK = topK
        value.topP = Float(topP)
        value.minP = Float(minP)
        value.repeatPenalty = Float(repeatPenalty)
        value.maxTokens = maxTokens
        return value
    }

    static let storageKey = "app.settings.v1"

    static func load() -> AppSettings {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let value = try? JSONDecoder().decode(AppSettings.self, from: data) else {
            return AppSettings()
        }
        return value
    }

    func save() {
        guard let data = try? JSONEncoder().encode(self) else { return }
        UserDefaults.standard.set(data, forKey: AppSettings.storageKey)
    }
}

final class CancellationBox {
    private let lock = NSLock()
    private var flag = false

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return flag
    }

    func cancel() {
        lock.lock()
        flag = true
        lock.unlock()
    }

    func reset() {
        lock.lock()
        flag = false
        lock.unlock()
    }
}

struct LoadedModelInfo {
    var title: String
    var quantization: String
    var parameterCount: UInt64
    var contextSize: Int
    var gpuLayers: Int
    var threads: Int
    var compute: String
}

enum ChatPhase {
    case idle
    case prefill
    case generating
}

/// @Published 状态只在主线程改，推理全部在 queue 上串行执行。
final class ChatStore: ObservableObject {

    @Published private(set) var models: [LocalModel] = []
    @Published private(set) var currentModel: LocalModel?
    @Published var messages: [ChatMessage] = []
    @Published var isGenerating = false
    @Published var isLoadingModel = false
    @Published var isImporting = false
    @Published var importProgress: Double = 0
    @Published var prefillProgress: Double = 0
    @Published var phase: ChatPhase = .idle
    @Published var errorMessage: String?
    @Published var loadedInfo: LoadedModelInfo?
    @Published var lastStats: GenerationStats?
    @Published var input: String = ""
    @Published var pulse = 0
    @Published var thinkingIDs: Set<UUID> = []
    @Published var settings = AppSettings.load() {
        didSet { scheduleSettingsSave() }
    }

    private let engine = LlamaEngine()
    private let queue = DispatchQueue(label: "localai.inference", qos: .userInitiated)
    private let cancellation = CancellationBox()
    private var didBootstrap = false
    private var lastPulseTime: TimeInterval = 0
    private var saveWork: DispatchWorkItem?

    static let modelsDirectory: URL = {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return documents.appendingPathComponent("Models", isDirectory: true)
    }()

    private static var sessionFile: URL {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return documents.appendingPathComponent("session.json")
    }

    init() {
        try? FileManager.default.createDirectory(at: Self.modelsDirectory, withIntermediateDirectories: true)
    }

    // MARK: - 启动

    func bootstrap() {
        guard !didBootstrap else { return }
        didBootstrap = true
        refreshModels()
        loadSession()

        if settings.autoLoadLastModel,
           let saved = UserDefaults.standard.string(forKey: "lastModelPath"),
           let model = models.first(where: { $0.url.path == saved }) {
            loadModel(model)
            return
        }
        // 没有历史选择时，优先用内置模型，省得用户还要手动点一次
        if let bundled = models.first(where: { $0.isBundled }) {
            loadModel(bundled)
        }
    }

    // MARK: - 模型文件

    func refreshModels() {
        var found: [LocalModel] = []
        let manager = FileManager.default

        if let items = try? manager.contentsOfDirectory(at: Self.modelsDirectory,
                                                        includingPropertiesForKeys: [.fileSizeKey],
                                                        options: [.skipsHiddenFiles]) {
            for item in items where item.pathExtension.lowercased() == "gguf" {
                let size = (try? item.resourceValues(forKeys: [.fileSizeKey]).fileSize).flatMap { Int64($0) } ?? 0
                found.append(LocalModel(url: item, isBundled: false, sizeBytes: size))
            }
        }

        for directory in [nil, "Models"] as [String?] {
            if let bundled = Bundle.main.urls(forResourcesWithExtension: "gguf", subdirectory: directory) {
                for item in bundled where !found.contains(where: { $0.url.path == item.path }) {
                    let size = (try? item.resourceValues(forKeys: [.fileSizeKey]).fileSize).flatMap { Int64($0) } ?? 0
                    found.append(LocalModel(url: item, isBundled: true, sizeBytes: size))
                }
            }
        }

        // 兜底：直接扫 .app/Models，避免 urls(forResourcesWithExtension:) 在某些打包方式下漏掉内置模型
        let bundleModels = Bundle.main.bundleURL.appendingPathComponent("Models", isDirectory: true)
        if let items = try? manager.contentsOfDirectory(at: bundleModels,
                                                        includingPropertiesForKeys: [.fileSizeKey],
                                                        options: [.skipsHiddenFiles]) {
            for item in items where item.pathExtension.lowercased() == "gguf"
                && !found.contains(where: { $0.url.path == item.path }) {
                let size = (try? item.resourceValues(forKeys: [.fileSizeKey]).fileSize).flatMap { Int64($0) } ?? 0
                found.append(LocalModel(url: item, isBundled: true, sizeBytes: size))
            }
        }

        models = found.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// 拷贝在后台队列做，避免大文件导入时卡住界面
    func importModels(_ urls: [URL], autoLoad: Bool = true) {
        guard !isImporting else { return }
        let candidates = urls.filter { $0.pathExtension.lowercased() == "gguf" }
        guard !candidates.isEmpty else {
            errorMessage = "只支持 .gguf 格式的模型文件"
            return
        }

        isImporting = true
        importProgress = 0
        let total = Double(candidates.count)

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var imported: [URL] = []
            for (index, url) in candidates.enumerated() {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }

                var destination = Self.modelsDirectory.appendingPathComponent(url.lastPathComponent)
                var counter = 2
                while FileManager.default.fileExists(atPath: destination.path) {
                    let base = url.deletingPathExtension().lastPathComponent
                    destination = Self.modelsDirectory.appendingPathComponent("\(base) \(counter).gguf")
                    counter += 1
                }

                do {
                    try FileManager.default.copyItem(at: url, to: destination)
                    imported.append(destination)
                } catch {
                    let message = error.localizedDescription
                    DispatchQueue.main.async { self?.errorMessage = "导入失败：\(message)" }
                }

                let progress = Double(index + 1) / total
                DispatchQueue.main.async { self?.importProgress = progress }
            }

            DispatchQueue.main.async {
                guard let self else { return }
                self.isImporting = false
                self.importProgress = 0
                self.refreshModels()
                if autoLoad, !self.canChat,
                   let firstURL = imported.first,
                   let model = self.models.first(where: { $0.url.path == firstURL.path }) {
                    self.loadModel(model)
                }
            }
        }
    }

    func delete(_ model: LocalModel) {
        guard !model.isBundled, !isGenerating else { return }
        if currentModel?.id == model.id {
            unload()
        }
        try? FileManager.default.removeItem(at: model.url)
        if UserDefaults.standard.string(forKey: "lastModelPath") == model.url.path {
            UserDefaults.standard.removeObject(forKey: "lastModelPath")
        }
        refreshModels()
    }

    static func freeSpaceText() -> String {
        let values = try? URL(fileURLWithPath: NSHomeDirectory())
            .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        guard let bytes = values?.volumeAvailableCapacityForImportantUsage else { return "未知" }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    // MARK: - 加载与卸载

    func loadModel(_ model: LocalModel) {
        guard !isLoadingModel, !isGenerating else { return }
        isLoadingModel = true
        errorMessage = nil
        currentModel = model
        let context = settings.contextSize
        let layers = Int32(settings.gpuLayers)
        let threads = settings.threadCount
        let path = model.url.path
        let engine = self.engine

        queue.async { [weak self] in
            do {
                try engine.load(path: path, requestedContext: context, gpuLayers: layers, threads: threads)
                let info = LoadedModelInfo(title: engine.modelTitle,
                                           quantization: engine.quantization,
                                           parameterCount: engine.parameterCount,
                                           contextSize: engine.contextSize,
                                           gpuLayers: Int(engine.offloadedLayers),
                                           threads: engine.threadCount,
                                           compute: engine.supportsGPU && layers != 0 ? "Metal" : "CPU")
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.loadedInfo = info
                    self.isLoadingModel = false
                    self.lastStats = nil
                    self.phase = .idle
                    // 换模型后旧对话的上下文已经作废，一起清掉
                    self.messages = []
                    self.saveSession()
                    UserDefaults.standard.set(path, forKey: "lastModelPath")
                }
            } catch {
                let message = error.localizedDescription
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.isLoadingModel = false
                    self.loadedInfo = nil
                    self.currentModel = nil
                    self.errorMessage = message
                }
            }
        }
    }

    func unload() {
        cancellation.cancel()
        let engine = self.engine
        queue.async { [weak self] in
            engine.shutdown()
            DispatchQueue.main.async {
                self?.loadedInfo = nil
                self?.currentModel = nil
                self?.isGenerating = false
                self?.phase = .idle
            }
        }
    }

    var canChat: Bool { loadedInfo != nil }

    // MARK: - 对话

    func send() {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isGenerating, canChat else { return }
        input = ""

        messages.append(ChatMessage(role: .user, text: text))
        let placeholder = ChatMessage(role: .assistant, text: "")
        messages.append(placeholder)
        let assistantID = placeholder.id
        let history = Array(messages.dropLast())
        let system = settings.systemPrompt
        let sampling = settings.sampling
        let disableThinking = settings.disableThinking
        let engine = self.engine
        let cancellation = self.cancellation

        isGenerating = true
        phase = .prefill
        prefillProgress = 0
        lastStats = nil
        cancellation.reset()

        queue.async { [weak self] in
            do {
                let (stats, finalText) = try engine.generate(
                    messages: history,
                    systemPrompt: system,
                    settings: sampling,
                    disableThinking: disableThinking,
                    onText: { chunk in
                        DispatchQueue.main.async {
                            self?.append(chunk, to: assistantID)
                        }
                    },
                    onPrefill: { done, total in
                        DispatchQueue.main.async {
                            self?.prefillProgress = total > 0 ? Double(done) / Double(total) : 1
                        }
                    },
                    onStarted: {
                        DispatchQueue.main.async {
                            self?.phase = .generating
                        }
                    },
                    isCancelled: { cancellation.isCancelled })

                DispatchQueue.main.async {
                    self?.finish(assistantID: assistantID, text: finalText, stats: stats)
                }
            } catch {
                let message = error.localizedDescription
                DispatchQueue.main.async {
                    self?.fail(assistantID: assistantID, message: message)
                }
            }
        }
    }

    func stop() {
        cancellation.cancel()
    }

    /// 丢掉最后一条回答，把上一句用户消息重发一遍
    func regenerate() {
        guard !isGenerating, canChat else { return }
        guard let lastUser = messages.lastIndex(where: { $0.role == .user }) else { return }
        let text = messages[lastUser].text
        messages.removeSubrange(lastUser..<messages.count)
        thinkingIDs = []
        input = text
        send()
    }

    func clearConversation() {
        guard !isGenerating else { return }
        messages = []
        thinkingIDs = []
        saveSession()
        let engine = self.engine
        queue.async {
            engine.resetContext()
        }
    }

    private func append(_ chunk: String, to id: UUID) {
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
        var message = messages[index]
        var buffer = message.raw ?? ""
        buffer += chunk
        message.raw = buffer

        let parsed = ReasoningParser.parse(buffer)
        message.text = parsed.answer
        message.reasoning = parsed.reasoning.isEmpty ? nil : parsed.reasoning
        if parsed.isThinking {
            thinkingIDs.insert(id)
        } else {
            thinkingIDs.remove(id)
        }
        messages[index] = message
        // 滚动节流，别每个 token 都触发一次布局
        let now = Date().timeIntervalSince1970
        if now - lastPulseTime > 0.09 {
            pulse &+= 1
            lastPulseTime = now
        }
    }

    private func finish(assistantID: UUID, text: String, stats: GenerationStats) {
        if let index = messages.firstIndex(where: { $0.id == assistantID }) {
            let parsed = ReasoningParser.parse(text)
            var value = parsed.answer.trimmingCharacters(in: .whitespacesAndNewlines)
            if value.isEmpty { value = "（没有生成内容）" }
            messages[index].text = value
            messages[index].raw = text
            messages[index].reasoning = parsed.reasoning.isEmpty ? nil : parsed.reasoning
        }
        thinkingIDs.remove(assistantID)
        lastStats = stats
        isGenerating = false
        phase = .idle
        prefillProgress = 0
        pulse &+= 1
        saveSession()
    }

    private func fail(assistantID: UUID, message: String) {
        if let index = messages.firstIndex(where: { $0.id == assistantID }) {
            messages[index].text = "生成失败：\(message)"
        }
        errorMessage = message
        isGenerating = false
        phase = .idle
        prefillProgress = 0
        pulse &+= 1
    }

    // MARK: - 设置与存档

    private func scheduleSettingsSave() {
        saveWork?.cancel()
        let snapshot = settings
        let work = DispatchWorkItem { snapshot.save() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    private func saveSession() {
        guard let data = try? JSONEncoder().encode(messages) else { return }
        try? data.write(to: Self.sessionFile, options: .atomic)
    }

    private func loadSession() {
        guard let data = try? Data(contentsOf: Self.sessionFile),
              let saved = try? JSONDecoder().decode([ChatMessage].self, from: data) else { return }
        messages = saved
    }

    var statusText: String {
        switch phase {
        case .prefill:
            return "读取提示 \(Int(prefillProgress * 100))%"
        case .generating:
            return "生成中 · 上下文 \(loadedInfo?.contextSize ?? 0)"
        case .idle:
            guard let stats = lastStats else { return "" }
            return String(format: "%.1f tok/s", stats.tokensPerSecond) + " · 上下文 \(stats.contextTokens)"
        }
    }
}
