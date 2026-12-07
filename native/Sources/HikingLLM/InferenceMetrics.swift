import Foundation

/// Text is retained only for explicitly opted-in synthetic benchmark requests.
public struct BenchmarkStageTrace: Codable, Sendable {
    public let stage: String
    public let text: String
    public let generatedTokens: Int
    public let completed: Bool
}

public struct InferenceMeasurement: Identifiable, Sendable {
    public let id: UUID
    public let date: Date
    public let cold: Bool
    public let totalSeconds: Double
    public let loadSeconds: Double
    public let prefillSeconds: Double
    public let generationSeconds: Double
    public let generatedTokens: Int
    public var firstTokenSeconds: Double? = nil
    public var benchmarkStages: [BenchmarkStageTrace]? = nil
    public var outcome: String
    public var tokensPerSecond: Double? {
        generationSeconds > 0 && generatedTokens > 0 ? Double(generatedTokens) / generationSeconds : nil
    }
}

/// Independent of the inference actor so diagnostics remain readable during decoding.
public final class InferenceMetrics: @unchecked Sendable {
    public static let shared = InferenceMetrics()
    private let lock = NSLock()
    private var records: [InferenceMeasurement] = []
    private var loaded = false
    private var phase = "대기"
    public func snapshot() -> (records: [InferenceMeasurement], loaded: Bool, phase: String) {
        lock.lock(); defer { lock.unlock() }
        return (records, loaded, phase)
    }
    func state(loaded: Bool, phase: String) {
        lock.lock(); defer { lock.unlock() }
        self.loaded = loaded; self.phase = phase
    }
    func append(_ record: InferenceMeasurement) {
        lock.lock(); defer { lock.unlock() }
        records.insert(record, at: 0)
        if records.count > 30 { records.removeLast(records.count - 30) }
        phase = "대기"
    }
    func outcome(_ id: UUID, _ value: String) {
        lock.lock(); defer { lock.unlock() }
        if let index = records.firstIndex(where: { $0.id == id }) { records[index].outcome = value }
    }
}
