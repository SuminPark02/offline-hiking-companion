import Foundation

public enum HeartRateAgeBasis: String, Codable, Sendable {
    case userEntered = "USER_ENTERED"
    case recordedParticipant = "RECORDED_PARTICIPANT"
}

/// General adult exercise reference from the AHA chart; never a diagnosis or safety gate.
public struct HeartRateReference: Codable, Sendable {
    public enum Zone: String, Codable, Sendable {
        case below = "BELOW_50_PERCENT", within = "WITHIN_50_TO_85_PERCENT", above = "ABOVE_85_PERCENT"
        public var displayName: String {
            switch self {
            case .below: return "참고 구간 아래"
            case .within: return "참고 구간 안"
            case .above: return "참고 구간 위"
            }
        }
    }
    public let bpm: Double
    public let ageYears: Int
    public let ageBasis: HeartRateAgeBasis
    public static let sourceURL = "https://www.heart.org/en/healthy-living/exercise-and-physical-activity/fitness-basics/target-heart-rates"
    public var estimatedMaximumBPM: Double { Double(220 - ageYears) }
    public var lowerTargetBPM: Double { estimatedMaximumBPM * 0.5 }
    public var upperTargetBPM: Double { estimatedMaximumBPM * 0.85 }
    public var percentOfEstimatedMaximum: Double { bpm / estimatedMaximumBPM * 100 }
    public var zone: Zone { bpm < lowerTargetBPM ? .below : bpm <= upperTargetBPM ? .within : .above }
    public init?(bpm: Double, ageYears: Int?, ageBasis: HeartRateAgeBasis?) {
        guard bpm.isFinite, (1...300).contains(bpm), let ageYears, (18...100).contains(ageYears), let ageBasis else { return nil }
        self.bpm = bpm; self.ageYears = ageYears; self.ageBasis = ageBasis
    }
}
