import Foundation

/// Fixed simulation snapshots. No device sensors, user location, or evaluation labels enter them.
public struct VirtualHikePack: Decodable, Sendable {
    public var schemaVersion: Int
    public var simulation: Bool
    public var trail: Trail
    public var cases: [VirtualHikeCase]
    public static func bundled() throws -> VirtualHikePack {
        guard let url = Bundle.module.url(forResource: "virtual-hike-qa", withExtension: "json") else { throw HikingError.invalidTrail }
        let pack = try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
        guard pack.simulation, pack.schemaVersion == 1, pack.cases.count == 10 else { throw HikingError.invalidTrail }
        try pack.trail.validate()
        return pack
    }
}
public struct VirtualHikeCase: Decodable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var question: String
    public var context: QuestionContext
    /// Move the virtual clock to now while retaining missing and stale observation semantics.
    public func request(question: String, now: Double = Date().timeIntervalSince1970) -> QuestionContext {
        var value = context
        let shift = now - value.timestamp
        value.timestamp = now
        value.question = question
        if let timestamp = value.sensor?.timestamp { value.sensor?.timestamp = timestamp + shift }
        if let timestamp = value.sensor?.heartRateTimestamp { value.sensor?.heartRateTimestamp = timestamp + shift }
        value.trailName = "간월산 · 가상 산행"
        if value.heartRate != nil { value.heartRateSource = .syntheticFixture }
        return value
    }
}
