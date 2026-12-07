import Foundation

public struct WristReading: Codable, Sendable {
    public var bpm: Double?
    public var timestamp: Double
    public var active: Bool?
    public init(bpm: Double?, timestamp: Double, active: Bool = true) {
        self.bpm = bpm; self.timestamp = timestamp; self.active = active
    }
    public func freshBPM(now: Double = Date().timeIntervalSince1970) -> Double? {
        guard active != false, timestamp.isFinite, (-5...30).contains(now-timestamp),
              let bpm, bpm.isFinite, (1...300).contains(bpm) else { return nil }
        return bpm
    }
}
public struct WristGuidance: Codable, Sendable {
    public var message: String
    public var remainingMeters: Double?
    public var timestamp: Double
    public var status: String?
    public var elevation: Double?
    public var steps: Int?
    public var coordinate: Coordinate?
    public var locationTimestamp: Double?
    public var sessionActive: Bool?
    public var horizontalAccuracy: Double?
    public var isSimulation: Bool?
    public var replayHeartRate: Double?
    public init(message: String, remainingMeters: Double?, timestamp: Double, status: String? = nil, elevation: Double? = nil, steps: Int? = nil, coordinate: Coordinate? = nil, locationTimestamp: Double? = nil, sessionActive: Bool? = nil, horizontalAccuracy: Double? = nil, isSimulation: Bool = false, replayHeartRate: Double? = nil) {
        self.message = message; self.remainingMeters = remainingMeters; self.timestamp = timestamp
        self.status = status; self.elevation = elevation; self.steps = steps; self.coordinate = coordinate
        self.locationTimestamp = locationTimestamp; self.sessionActive = sessionActive
        self.horizontalAccuracy = horizontalAccuracy
        self.isSimulation = isSimulation ? true : nil
        self.replayHeartRate = isSimulation ? replayHeartRate : nil
    }
    public func freshReplayBPM(now: Double = Date().timeIntervalSince1970) -> Double? {
        guard isSimulation == true, isFresh(now: now), let bpm = replayHeartRate,
              bpm.isFinite, (1...300).contains(bpm) else { return nil }
        return bpm
    }
    public func isFresh(now: Double = Date().timeIntervalSince1970) -> Bool {
        timestamp.isFinite && (-5...30).contains(now-timestamp)
    }
    public func locationIsFresh(now: Double = Date().timeIntervalSince1970) -> Bool {
        guard let locationTimestamp, locationTimestamp.isFinite, coordinate?.isValid == true else { return false }
        return (-5...30).contains(now-locationTimestamp)
    }
}
public struct WristRoute: Codable, Sendable {
    public var id: String
    public var name: String
    public var points: [Coordinate]
    public init(trail: Trail?) {
        id = trail?.id ?? "none"; name = trail?.name ?? "코스를 선택해주세요"
        let source = trail?.points ?? []
        if source.count <= 160 { points = source }
        else {
            // Preserve both endpoints and order while bounding Bluetooth payload and watch rendering.
            points = (0..<160).map { source[Int((Double($0) * Double(source.count-1) / 159).rounded())] }
        }
    }
    public var isValid: Bool { !id.isEmpty && name.count <= 1000 && points.count <= 160 && points.allSatisfy(\.isValid) }
}

/// Latest phone conversation, independent of frequently refreshed navigation telemetry.
public struct WristConversation: Codable, Sendable, Equatable {
    public var id: String
    public var question: String
    public var answer: String?
    public var source: String?
    public var pending: Bool
    public var timestamp: Double
    public init(id: String, question: String, answer: String?, source: String?, pending: Bool, timestamp: Double) {
        self.id = id; self.question = question; self.answer = answer
        self.source = source; self.pending = pending; self.timestamp = timestamp
    }
    public var isValid: Bool {
        !id.isEmpty && id.count <= 100 && question.count <= 500 &&
        (answer?.count ?? 0) <= 1500 && (source?.count ?? 0) <= 500 && timestamp.isFinite
    }
}
