import Foundation
import HikingCore
import HikingLLM
import Darwin

let now = Date().timeIntervalSince1970
let sample = SensorSample(timestamp: now, coordinate: Coordinate(latitude: 35.55, longitude: 129.04, elevation: 812), horizontalAccuracy: 5, verticalAccuracy: 10, steps: 2100)
var request = QuestionContext(question: CommandLine.arguments.dropFirst().first(where: { !$0.hasPrefix("--") }) ?? "지금 내 상태를 알려줘", trailName: "간월산 테스트 구간", navigation: .init(status: "onRoute", message: "저장한 경로를 따라 이동하세요.", remainingMeters: 1250), sensor: sample, heartRate: 112, steps: 2100, timestamp: now)
if CommandLine.arguments.contains("--missing") { request.sensor = nil; request.heartRate = nil; request.steps = nil; request.navigation.status = "uncertain" }
if CommandLine.arguments.contains("--offroute") { request.navigation.status = "offRoute" }
if CommandLine.arguments.contains("--rag-sequence") {
    // Fixed synthetic input, not user/device history. Verify real A/B inference across two turns.
    let runtime = QwenRuntime()
    do {
        var results: [[String: Any]] = []
        for (index, question) in ["발목을 삐끗해서 아파", "지금 발목 통증이 없어졌어"].enumerated() {
            var context = request
            context.question = question; context.timestamp = now + Double(index * 60)
            context.sensor?.timestamp = context.timestamp
            let reply = try await runtime.answerReply(state: CompanionState(question: context))
            results.append(["question": question, "reply": reply.text, "source": reply.source ?? "",
                            "details": (reply.details ?? []).map { ["title": $0.title, "text": $0.text] }])
        }
        await runtime.unload()
        let result = try JSONSerialization.data(withJSONObject: ["synthetic": true, "validationMethod": GanwolV7.validationMethod, "turns": results], options: [.prettyPrinted, .sortedKeys])
        print(String(decoding: result, as: UTF8.self)); exit(0)
    } catch {
        await runtime.unload(); fputs("RAG_SEQUENCE_ERROR: \(error)\n", stderr); exit(1)
    }
}
if CommandLine.arguments.contains("--benchmark") {
    struct Row: Codable {
        var mode: String
        var seconds: Double
        var loadSeconds: Double?
        var prefillSeconds: Double?
        var generationSeconds: Double?
        var generatedTokens: Int?
        var tokensPerSecond: Double?
        var validated: Bool?
        var answer: String
        var thermalBefore: String
        var thermalAfter: String
    }
    func thermal() -> String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: return "nominal"
        case .fair: return "fair"
        case .serious: return "serious"
        case .critical: return "critical"
        @unknown default: return "unknown"
        }
    }
    var rows: [Row] = []
    let runtime = QwenRuntime()
    do {
        // Both providers see the same immutable synthetic state, including timestamps.
        let state = CompanionState(question: request)
        let beforeRule = thermal()
        let ruleStart = ProcessInfo.processInfo.systemUptime
        let rule = try await LocalFactsQAProvider().answer(request)
        rows.append(Row(mode: "rule", seconds: ProcessInfo.processInfo.systemUptime - ruleStart,
            answer: rule.text, thermalBefore: beforeRule, thermalAfter: thermal()))
        for mode in ["cold", "warm-1", "warm-2", "warm-3"] {
            await runtime.resetConversation()
            let id = UUID()
            let before = thermal()
            let text = try await runtime.answer(state: state, measurementID: id)
            guard let metric = InferenceMetrics.shared.snapshot().records.first(where: { $0.id == id }),
                  metric.totalSeconds >= metric.loadSeconds + metric.prefillSeconds + metric.generationSeconds,
                  metric.generatedTokens > 0, metric.generationSeconds > 0,
                  metric.cold == (mode == "cold") else {
                throw NSError(domain: "BenchmarkMetrics", code: 1)
            }
            rows.append(Row(mode: mode, seconds: metric.totalSeconds, loadSeconds: metric.loadSeconds,
                prefillSeconds: metric.prefillSeconds, generationSeconds: metric.generationSeconds,
                generatedTokens: metric.generatedTokens, tokensPerSecond: metric.tokensPerSecond,
                validated: true, answer: text,
                thermalBefore: before, thermalAfter: thermal()))
        }
        await runtime.unload()
        guard !InferenceMetrics.shared.snapshot().loaded else { throw NSError(domain: "BenchmarkUnload", code: 1) }
        struct Report: Codable {
            var model = GanwolV7.modelName
            var modelSHA256 = GanwolV7.modelSHA256
            var validationMethod = GanwolV7.validationMethod
            var operatingSystem: String
            var hardware: String
            var physicalMemoryBytes: UInt64
            var processPeakRSSBytes: Int64
            var date: Date
            var question: String
            var rows: [Row]
        }
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var hardware = [CChar](repeating: 0, count: max(1, size))
        sysctlbyname("hw.model", &hardware, &size, nil, 0)
        let report = Report(operatingSystem: ProcessInfo.processInfo.operatingSystemVersionString,
            hardware: String(cString: hardware), physicalMemoryBytes: ProcessInfo.processInfo.physicalMemory,
            processPeakRSSBytes: Int64(usage.ru_maxrss), date: Date(), question: request.question, rows: rows)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]; encoder.dateEncodingStrategy = .iso8601
        print(String(decoding: try encoder.encode(report), as: UTF8.self))
        exit(0)
    } catch {
        await runtime.unload()
        fputs("BENCHMARK_ERROR: \(error)\n", stderr)
        exit(1)
    }
}

do {
    let state = CompanionState(question: request)
    print("STATE_JSON: \(try state.json())")
    let start = Date()
    let answer = try await QwenRuntime.shared.answer(state: state)
    print("QWEN_ANSWER: \(answer)")
    print("STRUCTURED_CONTRACT_VALIDATED: \(true)")
    
    print("ELAPSED: \(Date().timeIntervalSince(start))s")
    if CommandLine.arguments.contains("--idle-check") {
        print("IDLE_BEFORE: \(await QwenRuntime.shared.isLoaded)")
        try await Task.sleep(nanoseconds: 46_000_000_000)
        let loaded = await QwenRuntime.shared.isLoaded
        print("IDLE_AFTER: \(loaded)")
        if loaded { exit(2) }
    }
    await QwenRuntime.shared.unload()
} catch { print("QWEN_ERROR: \(error)"); exit(1) }
