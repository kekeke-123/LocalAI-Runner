import Foundation
import SwiftUI

struct ToolRun: Identifiable, Codable, Equatable {
    var id = UUID()
    var name: String
    var summary: String
    var output: String
    var ok: Bool
    var imagePath: String?
    var seconds: Double = 0
}

struct ChatMessage: Identifiable, Codable, Equatable {
    enum Role: String, Codable {
        case system
        case user
        case assistant
    }

    var id = UUID()
    var role: Role
    /// 展示用正文（思考块、tool_call 已经切走）
    var text: String
    /// 模型吐出的思考过程
    var reasoning: String?
    /// 模型原始输出，流式解析用
    var raw: String?
    /// 真正发给模型的内容（带附件时比 text 长很多）
    var promptText: String?
    /// 附件文件名，仅用于展示
    var attachments: [String] = []
    /// 这一轮里模型调用过的工具
    var toolRuns: [ToolRun] = []
    /// 生成出来的图片（沙箱内相对路径）
    var imagePaths: [String] = []

    var contentForPrompt: String { promptText ?? text }

    init(id: UUID = UUID(), role: Role, text: String) {
        self.id = id
        self.role = role
        self.text = text
    }

    enum CodingKeys: String, CodingKey {
        case id, role, text, reasoning, raw, promptText, attachments, toolRuns, imagePaths
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? container.decode(UUID.self, forKey: .id)) ?? UUID()
        role = (try? container.decode(Role.self, forKey: .role)) ?? .assistant
        text = (try? container.decode(String.self, forKey: .text)) ?? ""
        reasoning = try? container.decodeIfPresent(String.self, forKey: .reasoning)
        raw = try? container.decodeIfPresent(String.self, forKey: .raw)
        promptText = try? container.decodeIfPresent(String.self, forKey: .promptText)
        attachments = (try? container.decodeIfPresent([String].self, forKey: .attachments)) ?? []
        toolRuns = (try? container.decodeIfPresent([ToolRun].self, forKey: .toolRuns)) ?? []
        imagePaths = (try? container.decodeIfPresent([String].self, forKey: .imagePaths)) ?? []
    }
}

struct PendingAttachment: Identifiable, Equatable {
    var id = UUID()
    var name: String
    var relativePath: String
    var sizeText: String
    var preview: String?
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
    var contextSize: Int = 3072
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
    var batchSize: Int = 1024
    var kvQuantized: Bool = true
    var flashAttention: Bool = true
    var enableTools: Bool = true
    var maxToolRounds: Int = 4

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

    init() {}

    enum CodingKeys: String, CodingKey {
        case contextSize, gpuLayers, temperature, topK, topP, minP, repeatPenalty, maxTokens
        case systemPrompt, autoLoadLastModel, disableThinking, threadCount
        case batchSize, kvQuantized, flashAttention, enableTools, maxToolRounds
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let fallback = AppSettings()
        contextSize = (try? container.decodeIfPresent(Int.self, forKey: .contextSize)) ?? fallback.contextSize
        gpuLayers = (try? container.decodeIfPresent(Int.self, forKey: .gpuLayers)) ?? fallback.gpuLayers
        temperature = (try? container.decodeIfPresent(Double.self, forKey: .temperature)) ?? fallback.temperature
        topK = (try? container.decodeIfPresent(Int.self, forKey: .topK)) ?? fallback.topK
        topP = (try? container.decodeIfPresent(Double.self, forKey: .topP)) ?? fallback.topP
        minP = (try? container.decodeIfPresent(Double.self, forKey: .minP)) ?? fallback.minP
        repeatPenalty = (try? container.decodeIfPresent(Double.self, forKey: .repeatPenalty)) ?? fallback.repeatPenalty
        maxTokens = (try? container.decodeIfPresent(Int.self, forKey: .maxTokens)) ?? fallback.maxTokens
        systemPrompt = (try? container.decodeIfPresent(String.self, forKey: .systemPrompt)) ?? fallback.systemPrompt
        autoLoadLastModel = (try? container.decodeIfPresent(Bool.self, forKey: .autoLoadLastModel)) ?? fallback.autoLoadLastModel
        disableThinking = (try? container.decodeIfPresent(Bool.self, forKey: .disableThinking)) ?? fallback.disableThinking
        threadCount = (try? container.decodeIfPresent(Int.self, forKey: .threadCount)) ?? fallback.threadCount
        batchSize = (try? container.decodeIfPresent(Int.self, forKey: .batchSize)) ?? fallback.batchSize
        kvQuantized = (try? container.decodeIfPresent(Bool.self, forKey: .kvQuantized)) ?? fallback.kvQuantized
        flashAttention = (try? container.decodeIfPresent(Bool.self, forKey: .flashAttention)) ?? fallback.flashAttention
        enableTools = (try? container.decodeIfPresent(Bool.self, forKey: .enableTools)) ?? fallback.enableTools
        maxToolRounds = (try? container.decodeIfPresent(Int.self, forKey: .maxToolRounds)) ?? fallback.maxToolRounds
    }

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
    var kvText: String
    var backend: String = ""
}

enum ChatPhase {
    case idle
    case prefill
    case generating
}

/// 把 tool_call 与思考块从可见文本里剥掉
enum MessageText {
    static func clean(_ raw: String) -> (text: String, reasoning: String?) {
        let withoutTools = stripToolCalls(raw)
        let parsed = ReasoningParser.parse(withoutTools)
        let answer = parsed.answer.trimmingCharacters(in: .whitespacesAndNewlines)
        return (answer, parsed.reasoning.isEmpty ? nil : parsed.reasoning)
    }

    static func stripToolCalls(_ text: String) -> String {
        var out = text
        while let start = out.range(of: "<tool_call>"),
              let end = out.range(of: "</tool_call>", range: start.upperBound..<out.endIndex) {
            out.removeSubrange(start.lowerBound..<end.upperBound)
        }
        // 流式过程中尚未闭合的 tool_call 先别显示
        if let start = out.range(of: "<tool_call>") {
            out = String(out[..<start.lowerBound])
        }
        return out
    }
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
    @Published var attachments: [PendingAttachment] = []
    @Published var pulse = 0
    @Published var thinkingIDs: Set<UUID> = []
    @Published var toolStatus: String?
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
        let batch = settings.batchSize
        let kvQuantized = settings.kvQuantized
        let flashAttention = settings.flashAttention
        let path = model.url.path
        let engine = self.engine

        queue.async { [weak self] in
            do {
                try engine.load(path: path,
                                requestedContext: context,
                                gpuLayers: layers,
                                threads: threads,
                                batchSize: batch,
                                kvQuantized: kvQuantized,
                                flashAttention: flashAttention)
                let info = LoadedModelInfo(title: engine.modelTitle,
                                           quantization: engine.quantization,
                                           parameterCount: engine.parameterCount,
                                           contextSize: engine.contextSize,
                                           gpuLayers: Int(engine.offloadedLayers),
                                           threads: engine.threadCount,
                                           compute: engine.supportsGPU && layers != 0 ? "Metal" : "CPU",
                                           kvText: engine.kvCacheText,
                                           backend: engine.backendSummary)
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.loadedInfo = info
                    self.isLoadingModel = false
                    self.lastStats = nil
                    self.phase = .idle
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

    // MARK: - 附件

    func attachFiles(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var added: [PendingAttachment] = []
            for url in urls {
                do {
                    let destination = try Sandbox.shared.importFile(from: url)
                    let relative = Sandbox.shared.relativePath(of: destination)
                    let size = Sandbox.shared.sizeText(of: destination)
                    let preview = Self.previewText(of: destination)
                    added.append(PendingAttachment(name: destination.lastPathComponent,
                                                   relativePath: relative,
                                                   sizeText: size,
                                                   preview: preview))
                } catch {
                    let message = error.localizedDescription
                    DispatchQueue.main.async { self?.errorMessage = "导入失败：\(message)" }
                }
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.attachments.append(contentsOf: added)
                if !added.isEmpty { Haptics.success() }
            }
        }
    }

    func removeAttachment(_ id: UUID) {
        attachments.removeAll { $0.id == id }
    }

    private static func previewText(of url: URL) -> String? {
        guard let text = try? Sandbox.shared.textContent(of: url) else { return nil }
        let limit = 6000
        guard text.count > limit else { return text }
        return String(text.prefix(limit)) + "\n……（文件较长，已截取前 \(limit) 字符，完整内容请用 read_file 分页读取）"
    }

    // MARK: - 对话

    func send() {
        let typed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isGenerating, canChat else { return }
        guard !typed.isEmpty || !attachments.isEmpty else { return }

        let files = attachments
        attachments = []
        input = ""

        var promptText = typed
        if !files.isEmpty {
            var block = ""
            for file in files {
                if let preview = file.preview, !preview.isEmpty {
                    block += "\n\n<file name=\"\(file.name)\">\n\(preview)\n</file>"
                } else {
                    block += "\n\n<file name=\"\(file.name)\" path=\"\(file.relativePath)\" note=\"二进制或过大，请用 read_file 读取\"/>"
                }
            }
            if promptText.isEmpty {
                promptText = "我发了这些文件：\(files.map(\.name).joined(separator: "、"))"
            }
            promptText += block
        }

        var user = ChatMessage(role: .user, text: typed.isEmpty ? "（已发送 \(files.count) 个文件）" : typed)
        if !files.isEmpty {
            user.promptText = promptText
            user.attachments = files.map(\.name)
        }
        messages.append(user)

        let placeholder = ChatMessage(role: .assistant, text: "")
        messages.append(placeholder)

        isGenerating = true
        phase = .prefill
        prefillProgress = 0
        lastStats = nil
        toolStatus = nil
        cancellation.reset()

        runRound(assistantID: placeholder.id, conversation: Array(messages.dropLast()), round: 0)
    }

    func stop() {
        cancellation.cancel()
    }

    func regenerate() {
        guard !isGenerating, canChat else { return }
        guard let lastUser = messages.lastIndex(where: { $0.role == .user }) else { return }
        let target = messages[lastUser]
        messages.removeSubrange(lastUser..<messages.count)
        thinkingIDs = []
        input = target.text
        attachments = []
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

    // MARK: - 生成（含工具循环）

    private func runRound(assistantID: UUID, conversation: [ChatMessage], round: Int) {
        let engine = self.engine
        let system = systemPromptWithTools()
        let sampling = settings.sampling
        let disableThinking = settings.disableThinking
        let toolsEnabled = settings.enableTools
        let maxRounds = settings.maxToolRounds
        let cancellation = self.cancellation

        queue.async { [weak self] in
            guard let self else { return }
            do {
                let (stats, raw) = try engine.generate(
                    messages: conversation,
                    systemPrompt: system,
                    settings: sampling,
                    disableThinking: disableThinking,
                    onText: { chunk in
                        DispatchQueue.main.async { self.append(chunk, to: assistantID) }
                    },
                    onPrefill: { done, total in
                        DispatchQueue.main.async {
                            self.prefillProgress = total > 0 ? Double(done) / Double(total) : 1
                        }
                    },
                    onStarted: {
                        DispatchQueue.main.async { self.phase = .generating }
                    },
                    isCancelled: { cancellation.isCancelled })

                let calls = toolsEnabled ? ToolCallParser.extract(from: raw) : []
                guard !calls.isEmpty, round < maxRounds, !cancellation.isCancelled else {
                    DispatchQueue.main.async { self.finish(assistantID: assistantID, stats: stats) }
                    return
                }

                var next = conversation
                next.append(ChatMessage(role: .assistant, text: raw))

                var results = ""
                for call in calls {
                    if cancellation.isCancelled { break }
                    DispatchQueue.main.async { self.toolStatus = "\(call.name) \(call.summary)" }
                    let started = Date()
                    let result = ToolRegistry.execute(call)
                    let seconds = Date().timeIntervalSince(started)
                    DispatchQueue.main.async {
                        self.recordTool(call: call, result: result, seconds: seconds, on: assistantID)
                    }
                    results += "<tool_result name=\"\(call.name)\">\n\(result.output)\n</tool_result>\n"
                }

                DispatchQueue.main.async {
                    self.toolStatus = nil
                    self.beginToolRound(on: assistantID)
                }

                if cancellation.isCancelled {
                    DispatchQueue.main.async { self.finish(assistantID: assistantID, stats: stats) }
                    return
                }

                next.append(ChatMessage(role: .user, text: results))
                self.runRound(assistantID: assistantID, conversation: next, round: round + 1)
            } catch {
                let message = error.localizedDescription
                DispatchQueue.main.async {
                    self.fail(assistantID: assistantID, message: message)
                }
            }
        }
    }

    private func systemPromptWithTools() -> String {
        var prompt = settings.systemPrompt
        if settings.enableTools {
            prompt += "\n\n" + ToolRegistry.specs
        }
        return prompt
    }

    private func beginToolRound(on id: UUID) {
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
        var message = messages[index]
        var buffer = message.raw ?? ""
        if !buffer.isEmpty { buffer += "\n\n" }
        message.raw = buffer
        messages[index] = message
        pulse &+= 1
    }

    private func recordTool(call: ToolCall, result: ToolResult, seconds: Double, on id: UUID) {
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
        var message = messages[index]
        let run = ToolRun(name: call.name,
                          summary: call.summary,
                          output: result.output,
                          ok: result.ok,
                          imagePath: result.imagePath,
                          seconds: seconds)
        message.toolRuns.append(run)
        if let path = result.imagePath, !message.imagePaths.contains(path) {
            message.imagePaths.append(path)
        }
        messages[index] = message
        pulse &+= 1
    }

    private func append(_ chunk: String, to id: UUID) {
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
        var message = messages[index]
        var buffer = message.raw ?? ""
        buffer += chunk
        message.raw = buffer

        let cleaned = MessageText.clean(buffer)
        message.text = cleaned.text
        message.reasoning = cleaned.reasoning
        if cleaned.text.isEmpty, cleaned.reasoning == nil {
            thinkingIDs.insert(id)
        } else {
            thinkingIDs.remove(id)
        }
        messages[index] = message
        let now = Date().timeIntervalSince1970
        if now - lastPulseTime > 0.09 {
            pulse &+= 1
            lastPulseTime = now
        }
    }

    private func finish(assistantID: UUID, stats: GenerationStats) {
        if let index = messages.firstIndex(where: { $0.id == assistantID }) {
            let raw = messages[index].raw ?? messages[index].text
            let cleaned = MessageText.clean(raw)
            var value = cleaned.text
            if value.isEmpty, messages[index].toolRuns.isEmpty { value = "（没有生成内容）" }
            messages[index].text = value
            messages[index].raw = raw
            messages[index].reasoning = cleaned.reasoning
            // 让下一轮对话知道这一轮查过什么，追问时不用重复翻工具
            let runs = messages[index].toolRuns
            if !runs.isEmpty {
                let names = runs.map { "\($0.name)(\($0.summary))" }.joined(separator: "、")
                messages[index].promptText = value + "\n（本轮调用了工具：\(names)）"
            }
        }
        thinkingIDs.remove(assistantID)
        lastStats = stats
        isGenerating = false
        phase = .idle
        prefillProgress = 0
        toolStatus = nil
        pulse &+= 1
        saveSession()
        Haptics.success()
    }

    private func fail(assistantID: UUID, message: String) {
        if let index = messages.firstIndex(where: { $0.id == assistantID }) {
            messages[index].text = "生成失败：\(message)"
        }
        errorMessage = message
        isGenerating = false
        phase = .idle
        prefillProgress = 0
        toolStatus = nil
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
        if let toolStatus { return "工具 · \(toolStatus)" }
        switch phase {
        case .prefill:
            return "读取提示 \(Int(prefillProgress * 100))%"
        case .generating:
            return "生成中 · 上下文 \(loadedInfo?.contextSize ?? 0)"
        case .idle:
            guard let stats = lastStats else {
                guard let info = loadedInfo else { return "" }
                return "\(info.kvText) · 上下文 \(info.contextSize)"
            }
            return String(format: "%.1f tok/s · 上下文 %d", stats.tokensPerSecond, stats.contextTokens)
        }
    }
}
