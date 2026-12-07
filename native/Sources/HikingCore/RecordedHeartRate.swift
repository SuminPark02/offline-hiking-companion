import Foundation

public enum HeartRateSource: String, Codable, Sendable {
    case appleWatch = "APPLE_WATCH"
    case physionetReplay = "PHYSIONET_E4_AEROBIC_S01_REPLAY"
    case syntheticFixture = "SYNTHETIC_FIXTURE"
    public var displayName: String {
        switch self {
        case .appleWatch: return "Apple Watch"
        case .physionetReplay: return "PhysioNet E4 S01 재생"
        case .syntheticFixture: return "가상 생성"
        }
    }
}

/// E4 HR.csv: recording start, sample rate, then one average BPM per row.
/// Invalid rows keep their time slot; replay never loops or holds the last value.
public struct RecordedHeartRate: Sendable {
    public enum LoadError: Error { case invalidHeader, invalidRate, invalidLength, resourceMissing }
    public let recordingStartUTC: String
    public let sampleRateHz: Double
    public let values: [Double?]
    public let subjectAgeYears: Int?
    public var durationSeconds: Double { Double(values.count) / sampleRateHz }

    public init(csv: String, subjectAgeYears: Int? = nil) throws {
        let text = csv.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        var rows = text.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        while rows.last?.isEmpty == true { rows.removeLast() }
        guard rows.count >= 3, !rows[0].isEmpty, !rows[0].contains(",") else { throw LoadError.invalidHeader }
        guard let rate = Double(rows[1]), rate.isFinite, rate > 0, rate <= 1000 else { throw LoadError.invalidRate }
        guard rows.count - 2 <= 100_000 else { throw LoadError.invalidLength }
        recordingStartUTC = rows[0]; sampleRateHz = rate
        self.subjectAgeYears = subjectAgeYears
        values = rows.dropFirst(2).map { row in
            guard let bpm = Double(row), bpm.isFinite, (1...300).contains(bpm) else { return nil }
            return bpm
        }
    }
    public func bpm(at elapsedSeconds: Double) -> Double? {
        guard elapsedSeconds.isFinite, elapsedSeconds >= 0, elapsedSeconds < durationSeconds else { return nil }
        let index = Int(floor(elapsedSeconds * sampleRateHz))
        guard values.indices.contains(index) else { return nil }
        return values[index]
    }
    public static func aerobicS01() throws -> RecordedHeartRate {
        guard let url = Bundle.module.url(forResource: "physionet-aerobic-s01-hr", withExtension: "csv") else {
            throw LoadError.resourceMissing
        }
        guard let metadata = Bundle.module.url(forResource: "physionet-s01-provenance", withExtension: "json") else { throw LoadError.resourceMissing }
        let object = try JSONSerialization.jsonObject(with: Data(contentsOf: metadata)) as? [String: Any]
        return try RecordedHeartRate(csv: String(contentsOf: url, encoding: .utf8), subjectAgeYears: object?["subject_age_years"] as? Int)
    }
}
