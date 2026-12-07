import Foundation

public struct AltitudeReadout: Sendable {
    public let meters: Double
    public let accuracyMeters: Double
    public static func from(_ sample: SensorSample?, now: Double) -> AltitudeReadout? {
        guard let sample, now.isFinite, sample.timestamp.isFinite,
              (-5...30).contains(now-sample.timestamp),
              let altitude = sample.coordinate.elevation, altitude.isFinite,
              let accuracy = sample.verticalAccuracy, accuracy.isFinite, accuracy >= 0 else { return nil }
        // Horizontal accuracy controls route matching, not the independent altitude measurement.
        return .init(meters: altitude, accuracyMeters: accuracy)
    }
}
