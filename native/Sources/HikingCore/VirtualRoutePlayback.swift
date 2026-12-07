import Foundation

/// Synthetic positions along a bundled route. Never changes device location services.
public struct VirtualRoutePlayback: Sendable {
    public let trail: Trail
    private let cumulative: [Double]
    public var length: Double { cumulative.last ?? 0 }
    public static let walkingMetersPerSecond = 1.2
    public var durationSeconds: Double { length / Self.walkingMetersPerSecond }

    public func meters(atProgress progress: Double) -> Double {
        (progress.isFinite ? min(1, max(0, progress)) : 0) * length
    }

    public func elapsedSeconds(atMeters meters: Double) -> Double {
        (meters.isFinite ? min(length, max(0, meters)) : 0) / Self.walkingMetersPerSecond
    }

    /// Replay positions are known exactly; seeking never creates a real GPS jump.
    public func navigationState(atMeters meters: Double) -> NavigationState {
        let distance = meters.isFinite ? min(length, max(0, meters)) : 0
        let arrived = distance >= length
        return .init(status: arrived ? "arrived" : "onRoute",
            message: arrived ? "선택한 경로의 도착 지점에 도착했습니다." : "저장한 경로를 따라 이동하세요.",
            remainingMeters: length - distance, distanceFromTrail: 0, progress: distance / length)
    }

    /// Rebuild the preceding virtual window so a seek does not masquerade as walking.
    public func recentSamples(endingAtMeters meters: Double, now: Double) -> [SensorSample] {
        let elapsed = elapsedSeconds(atMeters: meters)
        let start = max(0, elapsed - 30)
        var times = Array(stride(from: start, to: elapsed, by: 5.0))
        times.append(elapsed)
        return times.map { sample(at: $0 * Self.walkingMetersPerSecond, now: now - elapsed + $0) }
    }

    public init(trail: Trail) throws {
        try trail.validate()
        var distances = [0.0]
        for (a, b) in zip(trail.points, trail.points.dropFirst()) {
            distances.append(distances.last! + Geometry.distance(a, b))
        }
        guard let total = distances.last, total.isFinite, total > 0 else { throw HikingError.invalidTrail }
        self.trail = trail; cumulative = distances
    }

    public func coordinate(at meters: Double) -> Coordinate {
        let distance = meters.isFinite ? min(length, max(0, meters)) : 0
        guard distance > 0 else { return trail.points[0] }
        guard distance < length else { return trail.points.last! }
        let end = cumulative.firstIndex(where: { $0 >= distance })!
        let a = trail.points[end - 1], b = trail.points[end]
        let fraction = (distance - cumulative[end - 1]) / (cumulative[end] - cumulative[end - 1])
        let elevation: Double?
        if let x = a.elevation, let y = b.elevation { elevation = x + (y - x) * fraction }
        else { elevation = nil }
        return Coordinate(latitude: a.latitude + (b.latitude - a.latitude) * fraction,
                          longitude: a.longitude + (b.longitude - a.longitude) * fraction, elevation: elevation)
    }

    public func trace(at meters: Double) -> [Coordinate] {
        let distance = meters.isFinite ? min(length, max(0, meters)) : 0
        let prefix = trail.points.enumerated().filter { cumulative[$0.offset] < distance }.map(\.element)
        return prefix + [coordinate(at: distance)]
    }

    public func sample(at meters: Double, now: Double) -> SensorSample {
        let distance = meters.isFinite ? min(length, max(0, meters)) : 0
        let progress = distance / length
        var point = coordinate(at: distance)
        // Synthetic elevation/heart rate are fixtures, not measurements or clinical estimates.
        point.elevation = 500 + 200 * progress + 20 * sin(progress * .pi)
        let bpm = (110 + 25 * sin(progress * .pi) + 3 * sin(distance / 50)).rounded()
        return SensorSample(timestamp: now, coordinate: point, horizontalAccuracy: 5, verticalAccuracy: 8,
                            heartRate: bpm, heartRateTimestamp: now, steps: Int(distance / 0.7))
    }
}
