import Foundation
import HikingCore
import llama

public enum QwenError: Error { case modelMissing, loadFailed, contextFailed, promptTooLong, inferenceFailed, timedOut, emptyAnswer, invalidStructuredOutput, unsupportedTrainedWorkflow, questionTooLong, tokenLimit }

/// Serialized, lazy on-device inference. No network calls or UI-thread model loading.
public actor QwenRuntime {
    public static let shared = QwenRuntime()
    private var model: OpaquePointer?
    private var context: OpaquePointer?
    private var loadedPath: String?
    private var session = GanwolSession()
    private var answerDetails: [GuidanceDetail] = []
    public func resetConversation() { session = GanwolSession(); answerDetails = [] }
    public func recordObservation(state: CompanionState) { session.capture(state) }
    public func details() -> [GuidanceDetail] { answerDetails }
    public func answerReply(state: CompanionState, modelURL: URL? = nil, measurementID: UUID = UUID()) throws -> GuidanceReply {
        let text = try answer(state: state, modelURL: modelURL, measurementID: measurementID)
        return .init(text: text, source: GanwolV7.modelName + " · 로컬 RAG", details: answerDetails)
    }
    private var idleRelease: Task<Void, Never>?
    private var idleGeneration = UUID()
    public init() {}
    public var isLoaded: Bool { context != nil }
    private static let backend: Void = { llama_backend_init() }()
    public static var bundledModelURL: URL? {
        modelURL(in: Bundle.module)
    }
    static func modelURL(in bundle: Bundle) -> URL? {
        // Apple bundles may choose the copied Resources directory as resourceURL.
        // Ask Bundle to resolve Models instead of appending to that inferred directory.
        bundle.url(forResource: GanwolV7.modelFile, withExtension: nil, subdirectory: "Models")
    }
    deinit {
        if let context { llama_free(context) }
        if let model { llama_model_free(model) }
    }
    public func unload() {
        idleRelease?.cancel(); idleRelease = nil; idleGeneration = UUID()
        if let context { llama_synchronize(context); llama_free(context) }; context = nil
        if let model { llama_model_free(model) }; model = nil; loadedPath = nil
        InferenceMetrics.shared.state(loaded: false, phase: "대기")
    }
    private func load(_ url: URL) throws {
        if loadedPath == url.path, context != nil { return }
        unload()
        InferenceMetrics.shared.state(loaded: false, phase: "모델 로딩")
        guard FileManager.default.fileExists(atPath: url.path) else { throw QwenError.modelMissing }
        _ = Self.backend
        var params = llama_model_default_params()
        #if targetEnvironment(simulator)
        params.n_gpu_layers = 0
        #else
        params.n_gpu_layers = 99
        #endif
        guard let m = llama_model_load_from_file(url.path, params) else { throw QwenError.loadFailed }
        var config = llama_context_default_params()
        config.n_ctx = 8192; config.n_batch = 128; config.n_ubatch = 64
        config.n_threads = 2; config.n_threads_batch = 2
        guard let c = llama_init_from_model(m, config) else { llama_model_free(m); throw QwenError.contextFailed }
        model = m; context = c; loadedPath = url.path
    }
    public func answer(state: CompanionState, modelURL: URL? = nil, measurementID: UUID = UUID(), captureBenchmarkTrace: Bool = false) throws -> String {
        let started = ProcessInfo.processInfo.systemUptime
        let date = Date()
        var cold = context == nil
        var loadSeconds = 0.0, prefillSeconds = 0.0, generationSeconds = 0.0
        var generatedTokens = 0
        var firstTokenSeconds: Double?
        var traces: [BenchmarkStageTrace] = []
        var outcome = "오류 · 기본 응답"
        defer {
            InferenceMetrics.shared.append(.init(id: measurementID, date: date, cold: cold,
                totalSeconds: ProcessInfo.processInfo.systemUptime - started, loadSeconds: loadSeconds,
                prefillSeconds: prefillSeconds, generationSeconds: generationSeconds,
                generatedTokens: generatedTokens, firstTokenSeconds: firstTokenSeconds,
                benchmarkStages: captureBenchmarkTrace ? traces : nil, outcome: outcome))
        }
        idleRelease?.cancel(); idleGeneration = UUID()
        defer { scheduleIdleRelease() }
        try Task.checkCancellation()
        guard let url = modelURL ?? Self.bundledModelURL else { throw QwenError.modelMissing }
        cold = context == nil || loadedPath != url.path
        InferenceMetrics.shared.state(loaded: context != nil, phase: cold ? "모델 로딩" : "입력 준비")
        let loadStart = ProcessInfo.processInfo.systemUptime
        do { try load(url) }
        catch { loadSeconds = ProcessInfo.processInfo.systemUptime - loadStart; throw error }
        loadSeconds = ProcessInfo.processInfo.systemUptime - loadStart
        InferenceMetrics.shared.state(loaded: true, phase: "입력 처리")
        try Task.checkCancellation()
        guard let model, let context, let vocab = llama_model_get_vocab(model) else { throw QwenError.contextFailed }
        let deadline = Date().addingTimeInterval(120)
        func generate(_ stage: GanwolV7.Stage, name: String, limit: Int) throws -> [String: Any] {
            InferenceMetrics.shared.state(loaded: true, phase: "입력 처리")
            func check() throws {
                try Task.checkCancellation()
                if Date() >= deadline { throw QwenError.timedOut }
            }
            let prompt = stage.prompt
            var tokens = [llama_token](repeating: 0, count: 8192)
            let count = prompt.withCString { llama_tokenize(vocab, $0, Int32(prompt.utf8.count), &tokens, Int32(tokens.count), false, true) }
            guard count > 0, Int(count) + limit < 8192 else { throw QwenError.promptTooLong }
            tokens = Array(tokens.prefix(Int(count)))
            llama_memory_clear(llama_get_memory(context), true)
            defer { llama_memory_clear(llama_get_memory(context), true) }
            let prefillStart = ProcessInfo.processInfo.systemUptime
            var generationStart: Double?
            defer {
                if let generationStart { generationSeconds += ProcessInfo.processInfo.systemUptime - generationStart }
                else { prefillSeconds += ProcessInfo.processInfo.systemUptime - prefillStart }
            }
            for start in stride(from: 0, to: tokens.count, by: 64) {
                try check()
                var chunk = Array(tokens[start..<min(start + 64, tokens.count)])
                let status = chunk.withUnsafeMutableBufferPointer { llama_decode(context, llama_batch_get_one($0.baseAddress, Int32($0.count))) }
                guard status == 0 else { throw QwenError.inferenceFailed }
            }
            let grammar = try GanwolGrammar.make(stage.schema)
            guard let sampler = llama_sampler_chain_init(llama_sampler_chain_default_params()) else { throw QwenError.inferenceFailed }
            defer { llama_sampler_free(sampler) }
            guard let constrained = grammar.withCString({ llama_sampler_init_grammar(vocab, $0, "root") }) else { throw QwenError.inferenceFailed }
            llama_sampler_chain_add(sampler, constrained)
            guard let greedy = llama_sampler_init_greedy() else { throw QwenError.inferenceFailed }
            llama_sampler_chain_add(sampler, greedy)
            prefillSeconds += ProcessInfo.processInfo.systemUptime - prefillStart
            generationStart = ProcessInfo.processInfo.systemUptime
            InferenceMetrics.shared.state(loaded: true, phase: "학습 모델 JSON 생성")
            var bytes = [UInt8]()
            var finished = false
            let initialTokens = generatedTokens
            defer {
                if captureBenchmarkTrace {
                    traces.append(.init(stage: name, text: String(decoding: bytes, as: UTF8.self),
                        generatedTokens: generatedTokens - initialTokens, completed: finished))
                }
            }
            for _ in 0..<limit {
                try check()
                var token = llama_sampler_sample(sampler, context, -1)
                if llama_vocab_is_eog(vocab, token) { finished = true; break }
                if firstTokenSeconds == nil { firstTokenSeconds = ProcessInfo.processInfo.systemUptime - started }
                var piece = [CChar](repeating: 0, count: 1024)
                let length = llama_token_to_piece(vocab, token, &piece, Int32(piece.count), 0, false)
                guard length >= 0, length <= piece.count else { throw QwenError.inferenceFailed }
                generatedTokens += 1
                bytes.append(contentsOf: piece.prefix(Int(length)).map { UInt8(bitPattern: $0) })
                let status = withUnsafeMutablePointer(to: &token) { llama_decode(context, llama_batch_get_one($0, 1)) }
                guard status == 0 else { throw QwenError.inferenceFailed }
            }
            guard finished else { throw QwenError.tokenLimit }
            guard let object = try JSONSerialization.jsonObject(with: Data(bytes)) as? [String: Any] else { throw QwenError.invalidStructuredOutput }
            try GanwolGrammar.validate(object, schema: stage.schema)
            return object
        }
        answerDetails = []
        let stageA = try GanwolV7.stageA(state, session: session)
        let originalA = try generate(stageA, name: "A", limit: 768)
        let a = try GanwolInterpretation.repair(originalA, state: state, session: session)
        try GanwolGrammar.validate(a, schema: stageA.schema)
        let selection = try GanwolRAG.prepare(a, state: state, session: session)
        let b = try generate(selection.stage, name: "B", limit: 512)
        guard NSDictionary(dictionary: b).isEqual(to: selection.expected) else { throw QwenError.invalidStructuredOutput }
        try Task.checkCancellation()
        let answer = selection.output.text
        session.commit(reports: selection.output.reports, state: state, text: answer,
                       questions: selection.output.questions, plan: selection.output.plan)
        answerDetails = selection.output.details
        outcome = "학습 모델 A/B 검증 성공"
        return answer
    }

    private func scheduleIdleRelease() {
        let generation = UUID(); idleGeneration = generation
        idleRelease?.cancel()
        idleRelease = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 45_000_000_000)
            guard !Task.isCancelled else { return }
            await self?.releaseIfIdle(generation)
        }
    }
    private func releaseIfIdle(_ generation: UUID) {
        guard idleGeneration == generation else { return }
        unload()
    }
}

public struct QwenCompanionProvider: QuestionAnsweringProvider, GuidanceProvider {
    public let runtime: QwenRuntime
    public let modelURL: URL?
    public init(runtime: QwenRuntime = .shared, modelURL: URL? = nil) { self.runtime = runtime; self.modelURL = modelURL }
    public func answer(_ context: QuestionContext) async throws -> GuidanceReply {
        let measurementID = UUID()
        do {
            let state = CompanionState(question: context)
            let reply = try await runtime.answerReply(state: state, modelURL: modelURL, measurementID: measurementID)
            InferenceMetrics.shared.outcome(measurementID, "LLM · 로컬 RAG 성공")
            return reply
        } catch is CancellationError {
            InferenceMetrics.shared.outcome(measurementID, "취소")
            throw CancellationError()
        }
        catch QwenError.unsupportedTrainedWorkflow {
            InferenceMetrics.shared.outcome(measurementID, "앱 지원 범위 밖 · 기본 응답")
            return .init(text: "이 질문은 아직 앱에 연결되지 않은 상태·대화 처리 기능이 필요해요. 지도와 센서 정보를 확인하거나 질문을 구체적으로 다시 입력해주세요.", source: "기본 응답 · 학습 모델 지원 범위")
        }
        catch QwenError.questionTooLong {
            return .init(text: "학습 모델에는 한 번에 320자까지 질문할 수 있어요. 질문을 나눠 입력해주세요.", source: "기본 응답 · 질문 길이")
        }
        catch {
            let reason = (error as? QwenError).map { String(describing: $0) } ?? "outputParsingFailed"
            InferenceMetrics.shared.outcome(measurementID, "오류 · " + reason)
            let fallback = try await LocalFactsQAProvider().answer(context)
            return .init(text: fallback.text, source: "기본 응답 · 모델 응답 실패 · " + reason)
        }
    }
    public func explain(_ context: GuidanceContext) async throws -> GuidanceReply {
        // v7 is a query/state interpreter, not a free-form navigation text generator.
        // Navigation and safety decisions continue to use the app's deterministic engine.
        try Task.checkCancellation()
        return .init(text: context.navigation.message, source: "경로 엔진")
    }
}
