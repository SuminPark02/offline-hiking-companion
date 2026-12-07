import Foundation

public enum Geometry {
    public static func distance(_ a: Coordinate, _ b: Coordinate) -> Double {
        let r = Double.pi / 180, p = a.latitude * r, q = b.latitude * r
        let h = pow(sin((q-p)/2), 2) + cos(p)*cos(q)*pow(sin((b.longitude-a.longitude)*r/2), 2)
        return 6_371_000 * 2 * atan2(sqrt(max(0, h)), sqrt(max(0, 1-h)))
    }
    static func projection(_ p: Coordinate, _ a: Coordinate, _ b: Coordinate) -> (distance: Double, fraction: Double) {
        let scale = cos(p.latitude * .pi / 180), meters = 111_195.0
        let ax = (a.longitude-p.longitude)*scale*meters, ay = (a.latitude-p.latitude)*meters
        let bx = (b.longitude-p.longitude)*scale*meters, by = (b.latitude-p.latitude)*meters
        let dx = bx-ax, dy = by-ay, denominator = dx*dx+dy*dy
        let t = denominator > 0 ? min(1, max(0, -(ax*dx+ay*dy)/denominator)) : 0
        return (hypot(ax+t*dx, ay+t*dy), t)
    }
}
public struct NavigationState: Codable, Sendable {
    public var status: String
    public var message: String
    public var remainingMeters: Double?
    public var distanceFromTrail: Double?
    public var progress: Double?
    public init(status: String, message: String, remainingMeters: Double? = nil, distanceFromTrail: Double? = nil, progress: Double? = nil) {
        self.status = status; self.message = message; self.remainingMeters = remainingMeters; self.distanceFromTrail = distanceFromTrail; self.progress = progress
    }
}
public struct NavigationEngine: Sendable {
    private var offSince: Double?
    private var arrivalSince: Double?
    private var previousAlong: Double?
    private var previousTimestamp: Double?
    public init() {}
    /// Start from a recent preview fix without waiting for the next movement event.
    /// A preview sample remains navigation input only; it is not a recorded hike sample.
    public mutating func begin(trail: Trail?, sample: SensorSample?, now: Double = Date().timeIntervalSince1970) -> NavigationState {
        self = NavigationEngine()
        guard let sample else { return .init(status: "ready", message: "GPS 위치를 수신하면 남은 거리를 표시해요.") }
        return update(trail: trail, sample: sample, now: now)
    }
    public mutating func update(trail: Trail?, sample: SensorSample, now: Double = Date().timeIntervalSince1970) -> NavigationState {
        func state(_ status: String, _ message: String) -> NavigationState { .init(status: status, message: message) }
        guard sample.coordinate.isValid, sample.horizontalAccuracy.isFinite, sample.horizontalAccuracy >= 0,
              sample.horizontalAccuracy <= 40, sample.timestamp.isFinite, now-sample.timestamp <= 15, now-sample.timestamp >= -5 else {
            offSince = nil; arrivalSince = nil
            return state("uncertain", "GPS 정확도를 확인하고 있습니다. 현재 위치를 확인하세요.")
        }
        guard let trail, (try? trail.validate()) != nil else { return state("recording", "경로를 가져오면 남은 거리와 이탈 여부를 안내합니다.") }
        var total = 0.0
        var candidates: [(Double, Double)] = []
        for (a,b) in zip(trail.points, trail.points.dropFirst()) {
            let length = Geometry.distance(a,b), match = Geometry.projection(sample.coordinate,a,b)
            candidates.append((match.distance, total + length*match.fraction)); total += length
        }
        // On overlapping/out-and-back sections retain continuity instead of jumping to the finish.
        let elapsed = max(1, sample.timestamp - (previousTimestamp ?? sample.timestamp))
        let limit = max(60, elapsed*4)
        let reachable = candidates.filter { candidate in
            guard let previousAlong else { return true }
            return abs(candidate.1-previousAlong) <= limit
        }
        let pool = reachable.isEmpty ? candidates : reachable
        let closest = pool.min { a,b in
            if abs(a.0-b.0) < 3 {
                guard let previousAlong else { return a.1 < b.1 }
                let aForward = a.1 >= previousAlong, bForward = b.1 >= previousAlong
                if aForward != bForward { return aForward }
                return abs(a.1-previousAlong) < abs(b.1-previousAlong)
            }
            return a.0 < b.0
        }!
        let remaining = max(0,total-closest.1)
        let threshold = max(30,sample.horizontalAccuracy*2)
        if closest.0 > threshold {
            if offSince == nil { offSince = sample.timestamp }
        } else { offSince = nil; previousAlong = closest.1; previousTimestamp = sample.timestamp }
        let off = offSince.map { sample.timestamp-$0 >= 15 } ?? false
        let nearEnd = remaining <= 25 && Geometry.distance(sample.coordinate, trail.points.last!) <= 25 && closest.0 <= threshold
        if nearEnd { if arrivalSince == nil { arrivalSince = sample.timestamp } } else { arrivalSince = nil }
        let arrived = arrivalSince.map { sample.timestamp-$0 >= 10 } ?? false
        return .init(status: off ? "offRoute" : arrived ? "arrived" : "onRoute",
                     message: off ? "예정 경로에서 벗어났습니다. 지나온 기록과 주변 등산로를 확인하세요." : arrived ? "선택한 경로의 도착 지점에 도착했습니다." : "저장한 경로를 따라 이동하세요.",
                     remainingMeters: remaining, distanceFromTrail: closest.0, progress: total > 0 ? closest.1/total : 0)
    }
}
