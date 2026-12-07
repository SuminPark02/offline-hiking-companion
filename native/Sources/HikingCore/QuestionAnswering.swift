import Foundation

public struct QuestionContext: Codable, Sendable {
    public var schemaVersion = 1
    public var question: String
    public var trailName: String?
    public var navigation: NavigationState
    public var sensor: SensorSample?
    public var heartRate: Double?
    public var heartRateSource: HeartRateSource?
    public var heartRateReplayOffsetSeconds: Double?
    public var heartRateAgeYears: Int?
    public var heartRateAgeBasis: HeartRateAgeBasis?
    public var steps: Int?
    public var timestamp: Double
    public var sourceGroup: TrailGroup?
    public var batteryPercent: Int?
    public var pace: PaceObservation?
    public var helpRequested = false
    public init(question: String, trailName: String?, navigation: NavigationState, sensor: SensorSample?, heartRate: Double?, steps: Int?, timestamp: Double, sourceGroup: TrailGroup? = nil) {
        self.question = question; self.trailName = trailName; self.navigation = navigation
        self.sensor = sensor; self.heartRate = heartRate; self.steps = steps; self.timestamp = timestamp; self.sourceGroup = sourceGroup
    }
}
public protocol QuestionAnsweringProvider: Sendable {
    func answer(_ context: QuestionContext) async throws -> GuidanceReply
}
/// Data-only baseline for integration testing. This is not an LLM or a medical assessment.
public struct LocalFactsQAProvider: QuestionAnsweringProvider {
    public init() {}
    public func answer(_ context: QuestionContext) async throws -> GuidanceReply {
        let question = context.question.lowercased()
        let fresh = context.sensor.flatMap { sample in
            sample.timestamp.isFinite && (-5...30).contains(context.timestamp-sample.timestamp) && sample.horizontalAccuracy <= 40 ? sample : nil
        }
        let text: String
        if question.contains("심박") || question.contains("bpm") {
            if let bpm = context.heartRate, bpm.isFinite, (1...300).contains(bpm) {
                let origin = context.heartRateSource?.displayName ?? "워치"
                text = "\(origin) 심박수는 \(Int(bpm.rounded())) bpm이에요."
            }
            else if context.heartRateSource == .physionetReplay {
                text = "PhysioNet 심박 기록 재생이 끝났거나 해당 시점의 값이 없어요."
            } else { text = "최신 심박수가 없어요. Apple Watch 앱을 열고 건강 권한과 측정 상태를 확인해주세요." }
        } else if question.contains("걸음") || question.contains("몇 보") {
            text = context.steps.map { "현재 화면 기준 걸음 수는 \($0)걸음이에요. 안내 중이면 안내 시작 이후의 걸음 수예요." } ?? "걸음 수가 아직 없어요. iPhone의 동작 및 피트니스 권한을 확인해주세요."
        } else if question.contains("고도") || question.contains("해발") || question.contains("높이") {
            if let value = fresh?.coordinate.elevation, value.isFinite { text = "iPhone GPS로 측정한 현재 고도는 약 \(Int(value.rounded()))m예요. GPS 측정 오차가 있을 수 있어요." }
            else { text = "현재 고도를 확인할 수 없어요. 최신 GPS 위치와 고도 수신이 필요해요." }
        } else if question.contains("시간") || question.contains("몇 분") {
            if let group = context.sourceGroup, let up = group.uphillMinutes, let down = group.downhillMinutes {
                text = "원자료 ‘\(group.name)’ 전체 구간의 상행 기준은 \(Int(up))분, 하행은 \(Int(down))분이에요. 분리된 일부 선이나 현재 위치부터의 예상 시간이 아니며, 개인 페이스 예측도 아직 연결되지 않았어요."
            } else { text = "선택한 코스의 소요시간 기준이 없어요. 현재 위치부터의 개인 예상 시간은 아직 계산하지 않아요." }
        } else if question.contains("거리") || question.contains("얼마나 남") || question.contains("몇 킬로") {
            if context.navigation.status == "uncertain" { text = "GPS 위치가 불확실해 남은 거리를 확정할 수 없어요. 위치 수신을 확인해주세요." }
            else if let value = context.navigation.remainingMeters, value.isFinite, value >= 0 { text = String(format: "선택한 구간 끝까지 약 %.2fkm 남았어요. 전체 정상 코스의 남은 거리는 아닐 수 있어요.",value/1000) }
            else { text = "코스를 선택하고 안내를 시작하면 선택 구간의 남은 거리를 계산할 수 있어요." }
        } else if question.contains("어디") || question.contains("위치") {
            if let coordinate = fresh?.coordinate { text = String(format:"마지막으로 확인한 현재 위치는 위도 %.5f, 경도 %.5f예요. 지도에서 픽셀 등산객으로 표시돼요.",coordinate.latitude,coordinate.longitude) }
            else { text = "현재 위치를 확인 중이에요. 위치 권한과 GPS 수신 상태를 확인해주세요." }
        } else if question.contains("코스") || question.contains("경로") || question.contains("길") {
            text = context.trailName.map { "선택한 코스는 ‘\($0)’예요. " + context.navigation.message } ?? "아직 코스를 선택하지 않았어요. 간월산 지도에서 구간과 방향을 선택해주세요."
        } else {
            text = "지금은 경로·센서 정보로 답변해요. 남은 거리, 고도, 걸음 수, 심박수, 기준 시간을 물어보세요."
        }
        return GuidanceReply(text: text)
    }
}
