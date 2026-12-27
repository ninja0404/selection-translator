import Foundation
import NaturalLanguage
import llama

enum Weights {
    static let bytes = 1_348_432_160
    static let sha256 = "bae6e591103654ff43ef0de7d1492f6e6df1f955505f6bb2cc52e86fc399a942"
    static let name = "Hy-MT3-1.8B-Q4_K_M.gguf"
    static let source = URL(string: "https://huggingface.co/tencent/Hy-MT3-1.8B-GGUF/resolve/02969629feae5b30a9c084179517a5de188f8862/\(name)")!
    static let file = URL.applicationSupportDirectory.appending(path: "SelectionTranslator").appending(path: name)
    static var installed: Bool { (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) == bytes }
}

actor LocalTranslator {
    struct IncompleteOutput: LocalizedError {
        let errorDescription: String?
    }

    private var session: Session?
    private var eviction: Task<Void, Never>?

    private func activeSession() throws -> Session {
        try Task.checkCancellation()
        if session == nil { session = try Session() }
        eviction?.cancel()
        eviction = Task { [weak self] in
            try? await Task.sleep(for: .seconds(180))
            if !Task.isCancelled { await self?.unload() }
        }
        guard let session else { throw TranslationError("模型未就绪") }
        return session
    }

    func alignmentTerm(_ prompt: String) throws -> String {
        try activeSession().generate(prompt, limit: 20)
    }

    func boundaryScores(prompt: String, reference: String, byteOffsets: [Int], closing: Bool) throws -> [Float]? {
        guard (1...64).contains(byteOffsets.count) else { return nil }
        return try activeSession().boundaryScores(prompt: prompt, reference: reference, byteOffsets: byteOffsets, closing: closing)
    }

    func translate(_ input: Passage) throws -> String {
        try Task.checkCancellation()
        let source = input.selection
        let length = source.utf16.count
        let terms = TranslationTerm.selected(in: input)
        if let exact = terms.first(where: { $0.source == source }) { return exact.target }
        let session = try activeSession()
        let guided = TranslationTerm.guide(source, with: terms)
        if length >= 2, length <= 80, input.marked.utf16.count <= 360,
           input.before.localizedCaseInsensitiveContains(source) || input.after.localizedCaseInsensitiveContains(source) {
            let escape = { (s: String) in s.replacingOccurrences(of: "<", with: "＜").replacingOccurrences(of: ">", with: "＞") }
            let tagged = escape(input.before) + "<t>" + escape(guided.text) + "</t>" + escape(input.after)
            let full = try session.generate(guided.glossary + "将以下文本翻译成简体中文，保留 HTML 标签，不要解释。\n\n" + tagged, limit: 600)
            let parts = full.components(separatedBy: "<t>")
            guard parts.count == 2, let end = parts[1].range(of: "</t>"),
                  !parts[1][..<end.lowerBound].isEmpty else { throw IncompleteOutput(errorDescription: "无法定位重复词的译文，请选中完整短语") }
            return String(parts[1][..<end.lowerBound])
        }
        let prompt: String
        if !terms.isEmpty {
            let context = input.hasContext ? "【背景信息】\n上文：\(input.before)\n下文：\(input.after)\n" : ""
            prompt = context + guided.glossary + "将以下文本翻译为简体中文，注意只需要输出翻译后的结果，不要额外解释：\n\n" + guided.text
        } else if !input.hasContext {
            prompt = "将以下文本翻译成简体中文，只输出译文，不要解释。\n\n\(source)"
        } else if length <= 48 && isVerb(input) {
            prompt = "请根据语境「\(input.marked)」将下列动词翻译成简体中文，只输出动词的译文，不要解释：\n\n\(source)"
        } else if length <= 48 && !source.contains(where: \.isWhitespace) {
            prompt = "请根据语境「\(input.marked)」将下列词语翻译成中文，只输出词语的译文，不要解释：\n\n\(source)"
        } else {
            let background = "上文：\(input.before)\n下文：\(input.after)"
            prompt = "【背景信息】\n\(background)\n\n请结合背景信息将以下文本翻译为简体中文。\n【待翻译文本】\n\(source)"
        }
        return try session.generate(prompt, limit: min(1536, max(40, length * 3 + 20)))
    }

    private func isVerb(_ input: Passage) -> Bool {
        guard input.selection.range(of: #"^[A-Za-z]+$"#, options: .regularExpression) != nil else { return false }
        let sentence = input.before + input.selection + input.after
        let tagger = NLTagger(tagSchemes: [.lexicalClass])
        tagger.string = sentence
        let position = String.Index(utf16Offset: input.before.utf16.count, in: sentence)
        return tagger.tag(at: position, unit: .word, scheme: .lexicalClass).0 == .verb
    }

    func unload() {
        eviction?.cancel()
        eviction = nil
        session = nil
    }
}

private final class Session {
    private static let initialize: Void = {
        llama_log_set({ _, _, _ in }, nil)
        llama_backend_init()
    }()
    let model: OpaquePointer
    let context: OpaquePointer
    let vocabulary: OpaquePointer

    init() throws {
        guard Weights.installed else { throw TranslationError("请在设置里下载本地模型") }
        _ = Self.initialize
        var options = llama_model_default_params()
        options.n_gpu_layers = 99
        guard let m = llama_model_load_from_file(Weights.file.path, options) else {
            throw TranslationError("无法载入本地模型，请检查文件")
        }
        var config = llama_context_default_params()
        config.n_ctx = 4096
        config.n_batch = 512
        config.n_ubatch = 512
        guard let context = llama_init_from_model(m, config) else {
            llama_model_free(m)
            throw TranslationError("无法创建本地推理会话")
        }
        model = m
        self.context = context
        vocabulary = llama_model_get_vocab(m)
    }

    deinit {
        llama_free(context)
        llama_model_free(model)
    }

    private func encode(_ message: String, special: Bool = false) throws -> [llama_token] {
        var tokens = [llama_token](repeating: 0, count: 4096)
        let count = llama_tokenize(vocabulary, message, Int32(message.utf8.count), &tokens, 4096, false, special)
        guard count > 0, count < 4050 else { throw TranslationError("内容太长，请分段选择") }
        return Array(tokens.prefix(Int(count)))
    }

    private func promptTokens(_ prompt: String) throws -> [llama_token] {
        let safe = prompt.replacingOccurrences(of: "<｜hy_", with: "hy_")
        return try encode("<｜hy_begin▁of▁sentence｜><｜hy_User｜>" + safe + "<｜hy_Assistant｜>", special: true)
    }

    private func decode(_ input: ArraySlice<llama_token>, batch: OpaquePointer, position: inout Int32,
                        outputs: Set<Int>? = nil) throws {
        try Task.checkCancellation()
        llama_batch_ext_clear(batch)
        for token in input {
            let idx = llama_batch_ext_add_token(batch, 0, token)
            guard idx >= 0, llama_batch_ext_set_pos(batch, idx, &position) else { throw TranslationError("本地推理输入无效") }
            position += 1
        }
        for index in outputs ?? [input.count - 1] {
            guard llama_batch_ext_set_output_logits(batch, Int32(index), true) else { throw TranslationError("本地推理位置无效") }
        }
        guard llama_process(context, LLAMA_PROCESS_TYPE_DECODE, batch) == 0 else { throw TranslationError("本地推理失败") }
    }

    func boundaryScores(prompt: String, reference: String, byteOffsets: [Int], closing: Bool) throws -> [Float]? {
        let prefix = try promptTokens(prompt)
        let answer = try encode(reference)
        guard prefix.count + answer.count <= 512 else { return nil }
        var buffer = [CChar](repeating: 0, count: 1024)
        var ends = [Int]()
        for token in answer {
            let size = llama_token_to_piece(vocabulary, token, &buffer, 1024, 0, false)
            guard size > 0 else { return nil }
            ends.append((ends.last ?? 0) + Int(size))
        }
        guard ends.last == reference.utf8.count else { return nil }
        // The row before each reference token predicts whether the tag belongs at this boundary.
        let rows = byteOffsets.map { offset in
            prefix.count - 1 + (ends.firstIndex { $0 > offset } ?? answer.count)
        }
        let tag = closing ? "</b>" : "<b>"
        let markers = Set(try [tag, " " + tag].map { Int(try encode($0)[0]) }).sorted()
        guard let batch = llama_batch_ext_init(context) else { throw TranslationError("本地模型内存不足") }
        defer { llama_batch_ext_free(batch) }
        llama_memory_clear(llama_get_memory(context), true)
        var position: Int32 = 0
        try decode((prefix + answer)[...], batch: batch, position: &position, outputs: Set(rows))
        var scores: [Int: Float] = [:]
        for row in Set(rows) {
            try Task.checkCancellation()
            guard let logits = llama_get_logits_ith(context, Int32(row)) else { throw TranslationError("无法读取本地对齐结果") }
            let values = UnsafeBufferPointer(start: logits, count: Int(llama_vocab_n_tokens(vocabulary)))
            var next = 0
            var peak = -Float.infinity
            for index in markers + [values.count] {
                peak = max(peak, values[next..<index].max() ?? -.infinity)
                next = index + 1
            }
            scores[row] = (markers.map { values[$0] }.max() ?? -.infinity) - peak
        }
        return rows.map { scores[$0] ?? -.infinity }
    }

    func generate(_ prompt: String, limit: Int) throws -> String {
        let tokens = try promptTokens(prompt)
        guard let batch = llama_batch_ext_init(context) else { throw TranslationError("本地模型内存不足") }
        defer { llama_batch_ext_free(batch) }
        guard let sampler = llama_sampler_init_greedy() else { throw TranslationError("本地模型初始化失败") }
        defer { llama_sampler_free(sampler) }
        llama_memory_clear(llama_get_memory(context), true)
        var position: Int32 = 0
        for start in stride(from: 0, to: tokens.count, by: 512) {
            try decode(tokens[start..<min(start+512, tokens.count)], batch: batch, position: &position)
        }
        var result = [UInt8]()
        var buffer = [CChar](repeating: 0, count: 1024)
        for _ in 0..<min(limit, 4096 - tokens.count) {
            let token = llama_sampler_sample(sampler, context, -1)
            if llama_vocab_is_eog(vocabulary, token) {
                let output = String(decoding: result, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !output.isEmpty else { throw LocalTranslator.IncompleteOutput(errorDescription: "没有得到译文") }
                return output
            }
            let length = llama_token_to_piece(vocabulary, token, &buffer, 1024, 0, false)
            guard length >= 0 else { throw TranslationError("无法解析本地译文") }
            result.append(contentsOf: buffer.prefix(Int(length)).map(UInt8.init(bitPattern:)))
            try decode([token], batch: batch, position: &position)
        }
        throw LocalTranslator.IncompleteOutput(errorDescription: "译文过长，请缩短选区")
    }
}
