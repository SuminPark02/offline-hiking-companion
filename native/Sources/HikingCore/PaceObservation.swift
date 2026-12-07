import Foundation

/// A recent, computed pace window. It is an observation, not a symptom or an ETA.
public struct PaceObservation: Codable, Sendable {
    public enum Status: String, Codable, Sendable { case slow = "SLOW", normal = "NORMAL", fast = "FAST" }
    public enum Phase: String, Codable, Sendable { case ascent = "ASCENT", descent = "DESCENT", unknown = "UNKNOWN" }
    public var observedAt: Double
    public var windowSeconds: Double
    public var walkingSpeedKmh: Double
    public var equivalentSpeedKmh: Double
    public var status: Status
    public var phase: Phase
    public var elevationChangeMeters: Double?
    public var elevationSource: String
    public var langmuirApplied: Bool
    public var isVirtual: Bool
    public var policyVersion: String { "naismith-langmuir-v1" }

    public init(observedAt: Double, windowSeconds: Double, walkingSpeedKmh: Double, equivalentSpeedKmh: Double,
                status: Status, phase: Phase, elevationChangeMeters: Double? = nil,
                elevationSource: String = "UNAVAILABLE", langmuirApplied: Bool = false, isVirtual: Bool = false) {
        self.observedAt = observedAt; self.windowSeconds = windowSeconds
        self.walkingSpeedKmh = walkingSpeedKmh; self.equivalentSpeedKmh = equivalentSpeedKmh
        self.status = status; self.phase = phase; self.elevationChangeMeters = elevationChangeMeters
        self.elevationSource = elevationSource; self.langmuirApplied = langmuirApplied; self.isVirtual = isVirtual
    }
    public func fresh(at timestamp: Double) -> PaceObservation? {
        guard timestamp.isFinite, observedAt.isFinite, (-5...45).contains(timestamp - observedAt),
              windowSeconds.isFinite, (1...120).contains(windowSeconds),
              walkingSpeedKmh.isFinite, walkingSpeedKmh >= 0,
              equivalentSpeedKmh.isFinite, equivalentSpeedKmh >= 0,
              elevationChangeMeters?.isFinite != false else { return nil }
        return self
    }
}
