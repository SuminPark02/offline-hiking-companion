import Foundation

public struct CompanionState: Codable, Sendable {
    public enum Situation: String, Codable, Sendable {
        case idle, ready, navigating, offRoute, arrived, gpsUnavailable, helpRequested
    }
    public var schemaVersion = 1
    public var situation: Situation
    public var timestamp: Double
    public var question: String?
    public var trailName: String?
    public var navigation: NavigationState
    public var sensor: SensorSample?
    public var heartRate: Double?
    public var heartRateSource: HeartRateSource?
    public var heartRateReplayOffsetSeconds: Double?
    public var heartRateReference: HeartRateReference?
    public var steps: Int?
    public var sourceGroup: TrailGroup?
    public var alert: String?
    public var batteryPercent: Int?
    public var pace: PaceObservation?

    public init(question context: QuestionContext, helpRequested: Bool = false) {
        timestamp = context.timestamp; question = context.question.isEmpty ? nil : context.question
        trailName = context.trailName; navigation = context.navigation; sourceGroup = context.sourceGroup
        sensor = context.sensor.flatMap { s in
            guard s.coordinate.isValid, s.timestamp.isFinite, (-5...30).contains(context.timestamp-s.timestamp),
                  s.horizontalAccuracy.isFinite, s.horizontalAccuracy >= 0 else { return nil }
            var s = s
            if s.verticalAccuracy.map({ $0.isFinite && $0 >= 0 }) != true { s.coordinate.elevation = nil; s.verticalAccuracy = nil }
            if s.relativeAltitude?.isFinite != true { s.relativeAltitude = nil }
            // Heart rate is separately filtered by the bridge at the current request time.
            s.heartRate = nil; s.heartRateTimestamp = nil
            return s
        }
        heartRate = context.heartRate.flatMap { $0.isFinite && (1...300).contains($0) ? $0 : nil }
        heartRateSource = context.heartRateSource
        heartRateReplayOffsetSeconds = context.heartRateReplayOffsetSeconds.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        heartRateReference = heartRate.flatMap { bpm in
            guard context.heartRateSource != .physionetReplay || context.heartRateAgeBasis == .recordedParticipant else { return nil }
            return HeartRateReference(bpm: bpm, ageYears: context.heartRateAgeYears, ageBasis: context.heartRateAgeBasis)
        }
        batteryPercent = context.batteryPercent.flatMap { (0...100).contains($0) ? $0 : nil }
        steps = context.steps.flatMap { $0 >= 0 ? $0 : nil }
        pace = context.pace?.fresh(at: context.timestamp)
        if helpRequested || context.helpRequested { situation = .helpRequested }
        else if context.navigation.status == "idle" { situation = context.trailName == nil ? .idle : .ready }
        else if sensor == nil || (sensor?.horizontalAccuracy ?? .infinity) > 40 || context.navigation.status == "uncertain" { situation = .gpsUnavailable }
        else {
            switch context.navigation.status {
            case "offRoute": situation = .offRoute
            case "arrived": situation = .arrived
            case "ready", "recording": situation = .ready
            default: situation = .navigating
            }
        }
        if situation == .gpsUnavailable {
            navigation.remainingMeters = nil; navigation.distanceFromTrail = nil; navigation.progress = nil
        }
        switch situation {
        case .helpRequested: alert = "도움이 필요하면 안전한 곳에서 상황을 확인하고 직접 구조 요청을 진행하세요. 이 알림은 신고를 전송하지 않습니다."
        case .offRoute: alert = "경로에서 벗어났어요. 잠시 멈춰 현재 위치와 지나온 길을 확인하세요."
        default: alert = nil
        }
    }
    public func json() throws -> String {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        return String(decoding: try encoder.encode(self), as: UTF8.self)
    }
    /// Keep the full state contract for handoff, but omit nonessential telemetry during inference.
    public func inferenceJSON() throws -> String {
        var object = try JSONSerialization.jsonObject(with: Data(try json().utf8)) as! [String: Any]
        object.removeValue(forKey: "timestamp")
        if var sensor = object["sensor"] as? [String: Any] {
            if var coordinate = sensor["coordinate"] as? [String: Any] {
                coordinate.removeValue(forKey: "latitude"); coordinate.removeValue(forKey: "longitude")
                sensor["coordinate"] = coordinate
            }
            for key in ["timestamp", "horizontalAccuracy", "verticalAccuracy", "heartRate", "heartRateTimestamp", "steps", "relativeAltitude"] { sensor.removeValue(forKey: key) }
            object["sensor"] = sensor
        }
        if var nav = object["navigation"] as? [String: Any] {
            nav.removeValue(forKey: "progress"); nav.removeValue(forKey: "distanceFromTrail")
            object["navigation"] = nav
        }
        let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        return String(decoding: data, as: UTF8.self)
    }
}
