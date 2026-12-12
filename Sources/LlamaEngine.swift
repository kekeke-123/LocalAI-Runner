import Foundation

enum LlamaError: LocalizedError {
    case modelLoadFailed(String)
    case contextCreateFailed
    case decodeFailed(Int32)
    case tokenizeFailed
    case notLoaded

    var errorDescription: String? {
        switch self {
        case .modelLoadFailed: return "模型文件无法加载，可能不是有效的 GGUF 或已损坏"
        case .contextCreateFailed: return "上下文创建失败，请降低上下文长度或换更小的模型"
        case .decodeFailed(let code): return "推理中断（错误码 \(code)）"
        case .tokenizeFailed: return "文本分词失败"
        case .notLoaded: return "尚未加载模型"
        }
    }
}

struct SamplingSettings {
    var temperature: Float = 0.7
    var topK: Int = 40
    var topP: Float = 0.95
    var minP: Float = 0.05
    var repeatPenalty: Float = 1.1
    var penaltyLastN: Int = 256
    var maxTokens: Int = 512
    var stopSequences: [String] = ["<|im_end|>", "<|im_start|>", "<|endoftext|>", "<|eot_id|>", "<|start_header_id|>"]
}

struct GenerationStats {
    var contextTokens = 0
    var promptTokens = 0
    var generatedTokens = 0
    var prefillSeconds: Double = 0
    var decodeSeconds: Double = 0

    var tokensPerSecond: Double {
        decodeSeconds > 0.05 ? Double(generatedTokens) / decodeSeconds : 0
    }
}

/// llama.cpp 的薄封装。所有方法必须在同一个串行队列调用。
final class LlamaEngine {

    private var model: OpaquePointer?
    private var ctx: OpaquePointer?
    private var vocab: OpaquePointer?
    private var chatTemplate: String?
    private var kvTokens: [llama_token] = []
    private var backendReady = false

    private(set) var contextSize = 0
    private(set) var trainContextSize = 0
    private(set) var modelTitle = ""
    private(set) var quantization = ""
    private(set) var parameterCount: UInt64 = 0
    private(set) var supportsGPU = false
    private(set) var offloadedLayers: Int32 = 0
    private(set) var threadCount = 4
    private(set) var supportsThinkingSwitch = false
    private(set) var kvCacheText = "KV f16"
    private(set) var backendSummary = "CPU"

    var isLoaded: Bool { ctx != nil }

    deinit {
        shutdown()
    }

    /// 真正注册上的推理后端，用来确认 Metal 到底有没有生效
    static func detectBackends() -> String {
        let count = ggml_backend_dev_count()
        guard count > 0 else { return "无" }
        var names: [String] = []
        var index = 0
        while index < count {
            if let device = ggml_backend_dev_get(index), let name = ggml_backend_dev_name(device) {
                names.append(String(cString: name))
            }
            index += 1
        }
        return names.isEmpty ? "无" : names.joined(separator: " + ")
    }

    func shutdown() {
        if let ctx {
            llama_free(ctx)
        }
        ctx = nil
        if let model {
            llama_model_free(model)
        }
        model = nil
        vocab = nil
        kvTokens = []
        chatTemplate = nil
        contextSize = 0
        trainContextSize = 0
        modelTitle = ""
        quantization = ""
        parameterCount = 0
        offloadedLayers = 0
        kvCacheText = "KV f16"
    }

    func load(path: String,
              requestedContext: Int,
              gpuLayers: Int32,
              threads: Int,
              batchSize: Int = 1024,
              kvQuantized: Bool = true,
              flashAttention: Bool = true) throws {
        shutdown()

        if !backendReady {
            llama_backend_init()
            backendReady = true
        }
        supportsGPU = llama_supports_gpu_offload()
        backendSummary = LlamaEngine.detectBackends()

        var mparams = llama_model_default_params()
        mparams.n_gpu_layers = gpuLayers <= 0 ? 999 : gpuLayers
        mparams.load_mode = LLAMA_LOAD_MODE_MMAP
        mparams.use_extra_bufts = false

        guard let loaded = llama_model_load_from_file(path, mparams) else {
            throw LlamaError.modelLoadFailed(path)
        }
        model = loaded
        offloadedLayers = min(Int(mparams.n_gpu_layers), Int(llama_model_n_layer(loaded)))

        guard let vocabPtr = llama_model_get_vocab(loaded) else {
            shutdown()
            throw LlamaError.modelLoadFailed(path)
        }
        vocab = vocabPtr

        parameterCount = llama_model_n_params(loaded)
        trainContextSize = Int(llama_model_n_ctx_train(loaded))

        var descBuffer = [CChar](repeating: 0, count: 512)
        llama_model_desc(loaded, &descBuffer, 512)
        modelTitle = String(cString: descBuffer)

        if let ftypeName = llama_ftype_name(llama_model_ftype(loaded)) {
            quantization = String(cString: ftypeName)
        }
        if let tmpl = llama_model_chat_template(loaded, nil) {
            chatTemplate = String(cString: tmpl)
        }

        var cparams = llama_context_default_params()
        let ceiling = trainContextSize > 0 ? trainContextSize : requestedContext
        let target = max(512, min(requestedContext, ceiling))
        let batch = Int32(max(64, min(batchSize, 2048)))
        cparams.n_ctx = UInt32(target)
        cparams.n_batch = UInt32(batch)
        cparams.n_ubatch = UInt32(batch)
        cparams.n_seq_max = 1
        let workerCount = Int32(max(1, min(8, threads)))
        threadCount = Int(workerCount)
        cparams.n_threads = workerCount
        cparams.n_threads_batch = workerCount
        cparams.flash_attn_type = flashAttention ? LLAMA_FLASH_ATTN_TYPE_ENABLED : LLAMA_FLASH_ATTN_TYPE_DISABLED
        cparams.offload_kqv = true
        // Q8_0 的 KV cache 把注意力的内存带宽砍一半，A14 这种带宽吃紧的机器提升明显
        let quantizedKV = kvQuantized && flashAttention
        cparams.type_k = quantizedKV ? GGML_TYPE_Q8_0 : GGML_TYPE_F16
        cparams.type_v = quantizedKV ? GGML_TYPE_Q8_0 : GGML_TYPE_F16
        cparams.no_perf = false
        kvCacheText = quantizedKV ? "KV q8_0" : "KV f16"

        guard let created = llama_init_from_model(loaded, cparams) else {
            shutdown()
            throw LlamaError.contextCreateFailed
        }
        ctx = created
        contextSize = Int(llama_n_ctx(created))
        kvTokens = []

        let templateLower = (chatTemplate ?? "").lowercased()
        let titleLower = modelTitle.lowercased()
        supportsThinkingSwitch = templateLower.contains("think") || titleLower.contains("qwen3")

        // 预热：先把 Metal shader 编译和第一张计算图建好，别让用户的第一句话等这个
        warmup()
    }

    // MARK: - 生成

    func generate(messages: [ChatMessage],
                  systemPrompt: String,
                  settings: SamplingSettings,
                  disableThinking: Bool,
                  onText: @escaping (String) -> Void,
                  onPrefill: @escaping (Int, Int) -> Void,
                  onStarted: @escaping () -> Void,
                  isCancelled: () -> Bool) throws -> (GenerationStats, String) {

        guard let ctx, let vocab else { throw LlamaError.notLoaded }

        var stats = GenerationStats()
        stats.contextTokens = contextSize

        let system = systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        var turns: [(role: String, content: String)] = []
        if !system.isEmpty { turns.append(("system", system)) }
        for message in messages {
            let content = message.contentForPrompt
            guard !content.isEmpty else { continue }
            turns.append((message.role.rawValue, content))
        }
        guard !turns.isEmpty else { return (stats, "") }

        // Qwen3 系列的软开关：在最后一条用户消息后加 /no_think，让它直接给结论
        if disableThinking, supportsThinkingSwitch,
           let lastUser = turns.lastIndex(where: {
               $0.role == "user" && !$0.content.hasPrefix("<tool_result")
           }) {
            turns[lastUser].content += " /no_think"
        }

        // 上下文预算：给输出留空间，超了就丢掉最早的一轮对话
        let budget = max(256, contextSize - max(64, settings.maxTokens))
        var promptTokens: [llama_token] = []
        var rounds = 0
        while true {
            let prompt = applyTemplate(turns, addAssistant: true)
            promptTokens = try tokenize(prompt)
            if promptTokens.count <= budget { break }
            let keepSystem = !system.isEmpty
            if turns.count <= (keepSystem ? 2 : 1) || rounds > 32 { break }
            let start = keepSystem ? 1 : 0
            let removeCount = min(2, turns.count - start - 1)
            if removeCount <= 0 { turns.remove(at: start) } else { turns.removeSubrange(start..<(start + removeCount)) }
            rounds += 1
        }

        if promptTokens.count > budget {
            // 极端情况：只保留末尾能放下的部分，并彻底清空 KV
            if let memory = llama_get_memory(ctx) {
                llama_memory_clear(memory, false)
            }
            kvTokens = []
            promptTokens = Array(promptTokens.suffix(budget))
        }

        // KV 前缀复用：只解码新增的 token
        var common = 0
        let shared = min(kvTokens.count, promptTokens.count)
        while common < shared, kvTokens[common] == promptTokens[common] {
            common += 1
        }
        // 前缀恰好覆盖整个提示词时，退一格重算最后一个 token，
        // 否则采样会用到上一轮遗留的 logits
        if common == promptTokens.count, common > 0 {
            common -= 1
        }
        if common < kvTokens.count {
            if let memory = llama_get_memory(ctx) {
                _ = llama_memory_seq_rm(memory, 0, llama_pos(common), -1)
            }
            kvTokens.removeSubrange(common..<kvTokens.count)
        }

        // 预填充
        let prefillStart = Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000
        var aborted = false
        let batchLimit = max(1, Int(llama_n_batch(ctx)))
        var index = common
        while index < promptTokens.count {
            if isCancelled() {
                aborted = true
                break
            }
            let chunk = min(batchLimit, promptTokens.count - index)
            var result: Int32 = 0
            promptTokens.withUnsafeMutableBufferPointer { buffer in
                guard let base = buffer.baseAddress else { return }
                result = llama_decode(ctx, llama_batch_get_one(base + index, Int32(chunk)))
            }
            if result != 0 {
                throw LlamaError.decodeFailed(result)
            }
            kvTokens.append(contentsOf: promptTokens[index..<(index + chunk)])
            index += chunk
            onPrefill(index, promptTokens.count)
        }
        stats.promptTokens = kvTokens.count
        stats.prefillSeconds = Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000 - prefillStart
        if aborted {
            return (stats, "")
        }
        onStarted()

        let chain = llama_sampler_chain_init(llama_sampler_chain_default_params())
        defer { llama_sampler_free(chain) }

        let nVocab = llama_vocab_n_tokens(vocab)
        if settings.repeatPenalty > 1.0001, settings.penaltyLastN > 0 {
            llama_sampler_chain_add(chain, llama_sampler_init_penalties(
                nVocab,
                Int32(settings.penaltyLastN),
                settings.repeatPenalty,
                0,
                0))
        }
        if settings.topK > 0 {
            llama_sampler_chain_add(chain, llama_sampler_init_top_k(Int32(settings.topK)))
        }
        if settings.topP < 0.999 {
            llama_sampler_chain_add(chain, llama_sampler_init_top_p(settings.topP, 1))
        }
        if settings.minP > 0.0001 {
            llama_sampler_chain_add(chain, llama_sampler_init_min_p(settings.minP, 1))
        }
        if settings.temperature > 0.01 {
            llama_sampler_chain_add(chain, llama_sampler_init_temp(settings.temperature))
            llama_sampler_chain_add(chain, llama_sampler_init_dist(UInt32.random(in: 0..<UInt32.max)))
        } else {
            llama_sampler_chain_add(chain, llama_sampler_init_greedy())
        }

        let genStart = DispatchTime.now().uptimeNanoseconds
        var pieceBuffer = [CChar](repeating: 0, count: 256)
        var pendingBytes: [UInt8] = []
        var visible = ""
        var generated = 0
        var lastFlush = Double(genStart) / 1_000_000_000
        let stops = settings.stopSequences.filter { !$0.isEmpty }

        while generated < settings.maxTokens {
            if isCancelled() { break }
            if kvTokens.count >= contextSize - 1 { break }

            let id = llama_sampler_sample(chain, ctx, -1)
            llama_sampler_accept(chain, id)
            if llama_vocab_is_eog(vocab, id) { break }

            let pieceLength = llama_token_to_piece(vocab, id, &pieceBuffer, 256, 0, false)
            if pieceLength > 0 {
                for i in 0..<Int(pieceLength) {
                    pendingBytes.append(UInt8(bitPattern: pieceBuffer[i]))
                }
            }

            var next = id
            let result = llama_decode(ctx, llama_batch_get_one(&next, 1))
            if result != 0 {
                throw LlamaError.decodeFailed(result)
            }
            kvTokens.append(id)
            generated += 1

            let now = Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000
            if now - lastFlush >= 0.03 {
                let text = Self.drainUTF8(&pendingBytes)
                if !text.isEmpty {
                    visible += text
                    onText(text)
                }
                lastFlush = now
                if !stops.isEmpty {
                    let window = visible.count > 96 ? String(visible.suffix(96)) : visible
                    if stops.contains(where: { window.contains($0) }) { break }
                }
            }
        }

        let tail = Self.drainUTF8(&pendingBytes, force: true)
        if !tail.isEmpty {
            visible += tail
            onText(tail)
        }

        for stop in stops {
            if let range = visible.range(of: stop) {
                visible = String(visible[..<range.lowerBound])
                break
            }
        }

        stats.generatedTokens = generated
        stats.decodeSeconds = Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000 - Double(genStart) / 1_000_000_000
        return (stats, visible)
    }

    /// 空跑一次 decode，把 Metal 库编译、graph reserve 这些一次性开销挪到加载阶段
    func warmup() {
        guard let ctx, let vocab else { return }
        var token = llama_vocab_bos(vocab)
        if token < 0 { token = llama_vocab_nl(vocab) }
        if token < 0 { return }
        var single = token
        _ = llama_decode(ctx, llama_batch_get_one(&single, 1))
        if let memory = llama_get_memory(ctx) {
            llama_memory_clear(memory, false)
        }
        kvTokens = []
    }

    func resetContext() {
        guard let ctx else { return }
        if let memory = llama_get_memory(ctx) {
            llama_memory_clear(memory, false)
        }
        kvTokens = []
    }

    // MARK: - 模板与分词

    private func applyTemplate(_ turns: [(role: String, content: String)], addAssistant: Bool) -> String {
        guard let chatTemplate, !chatTemplate.isEmpty else {
            return fallbackPrompt(turns, addAssistant: addAssistant)
        }
        var roles: [UnsafeMutablePointer<CChar>] = []
        var contents: [UnsafeMutablePointer<CChar>] = []
        var raw: [llama_chat_message] = []
        defer {
            for pointer in roles { free(pointer) }
            for pointer in contents { free(pointer) }
        }

        for turn in turns {
            guard let rolePtr = strdup(turn.role), let contentPtr = strdup(turn.content) else { continue }
            roles.append(rolePtr)
            contents.append(contentPtr)
            raw.append(llama_chat_message(role: UnsafePointer(rolePtr),
                                          content: UnsafePointer(contentPtr)))
        }
        guard !raw.isEmpty else {
            return fallbackPrompt(turns, addAssistant: addAssistant)
        }

        var capacity = 4096
        while capacity <= 8 << 20 {
            var buffer = [CChar](repeating: 0, count: capacity)
            let written = raw.withUnsafeBufferPointer { pointer in
                llama_chat_apply_template(chatTemplate,
                                          pointer.baseAddress,
                                          pointer.count,
                                          addAssistant,
                                          &buffer,
                                          Int32(capacity))
            }
            if written < 0 { break }
            if Int(written) < capacity {
                return String(cString: buffer)
            }
            capacity = Int(written) * 2
        }
        return fallbackPrompt(turns, addAssistant: addAssistant)
    }

    private func fallbackPrompt(_ turns: [(role: String, content: String)], addAssistant: Bool) -> String {
        var text = ""
        for turn in turns {
            text += "<|im_start|>\(turn.role)\n\(turn.content)<|im_end|>\n"
        }
        if addAssistant {
            text += "<|im_start|>assistant\n"
        }
        return text
    }

    private func tokenize(_ text: String) throws -> [llama_token] {
        var bytes = Array(text.utf8)
        guard !bytes.isEmpty else { return [] }

        var result: [llama_token] = []
        var failed = false

        bytes.withUnsafeMutableBufferPointer { buffer in
            guard let base = buffer.baseAddress else {
                failed = true
                return
            }
            let byteCount = Int32(buffer.count)
            let textPointer = UnsafeRawPointer(base).assumingMemoryBound(to: CChar.self)

            let probe = llama_tokenize(vocab, textPointer, byteCount, nil, 0, false, true)
            if probe == 0 { return }
            // 负数表示“需要这么多 token”，正数表示装得下
            let needed = probe < 0 ? Int(-probe) : Int(probe)
            if needed <= 0 || needed > 1_000_000 {
                failed = true
                return
            }

            var tokens = [llama_token](repeating: 0, count: needed)
            let capacity = Int32(needed)
            let written = tokens.withUnsafeMutableBufferPointer { out -> Int32 in
                llama_tokenize(vocab, textPointer, byteCount, out.baseAddress, capacity, false, true)
            }
            if written <= 0 {
                failed = true
                return
            }
            if Int(written) < tokens.count {
                tokens.removeSubrange(Int(written)..<tokens.count)
            }
            result = tokens
        }

        if failed { throw LlamaError.tokenizeFailed }
        return result
    }

    /// 逐字节累积，只输出完整可解码的 UTF-8 片段
    private static func drainUTF8(_ bytes: inout [UInt8], force: Bool = false) -> String {
        var text = ""
        var index = 0
        while index < bytes.count {
            let byte = bytes[index]
            let need: Int
            switch byte {
            case 0x00..<0x80: need = 1
            case 0xC0..<0xE0: need = 2
            case 0xE0..<0xF0: need = 3
            case 0xF0..<0xF8: need = 4
            default: need = 1
            }
            if index + need > bytes.count {
                if force {
                    index += 1
                    continue
                }
                break
            }
            if let piece = String(bytes: bytes[index..<(index + need)], encoding: .utf8) {
                text += piece
            }
            index += need
        }
        if index > 0 {
            bytes.removeFirst(index)
        }
        return text
    }
}
