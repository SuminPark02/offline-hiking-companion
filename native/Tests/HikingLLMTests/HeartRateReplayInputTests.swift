import XCTest
import HikingCore
@testable import HikingLLM

final class HeartRateReplayInputTests: XCTestCase {
    private func request() -> QuestionContext {
        var request = QuestionContext(question: "심박수 어때?", trailName: "간월산 가상 경로", navigation: .init(status: "idle", message: ""),
            sensor: nil, heartRate: 109, steps: nil, timestamp: 1000)
        request.heartRateSource = .physionetReplay; request.heartRateReplayOffsetSeconds = 0
        request.heartRateAgeYears = 21; request.heartRateAgeBasis = .recordedParticipant
        return request
    }
    private var interpretation: [String: Any] {
        ["dialogue_acts": ["FACT_QUESTION"], "findings": [Any](), "session_update": ["op": "KEEP", "report_ids": [String]()],
         "query_ids": [String](), "clarification_slots": [String](), "response_kind": "FACT"]
    }
    func testReplaySourceAndAgeReachBothStagesWithoutChangingBPM() throws {
        let state = CompanionState(question: request())
        let input = try GanwolRAG.payload(GanwolV7.stageA(state).prompt)
        let sensor = (input["observations"] as! [String: Any])["sensor_state"] as! [String: Any]
        XCTAssertEqual(sensor["heart_rate_bpm"] as? Double, 109)
        let context = try XCTUnwrap(input["heart_rate_context"] as? [String: Any])
        XCTAssertEqual(context["input_kind"] as? String, "RECORDED_REPLAY")
        XCTAssertEqual(context["paired_with_route_measurement"] as? Bool, false)
        XCTAssertEqual((context["age_reference"] as? [String: Any])?["estimated_maximum_bpm"] as? Double, 199)
        let prepared = try GanwolRAG.prepare(interpretation, state: state, session: GanwolSession())
        let b = try GanwolRAG.payload(prepared.stage.prompt)
        XCTAssertEqual((b["heart_rate_context"] as? [String: Any])?["subject_id"] as? String, "S01")
        XCTAssertTrue(prepared.output.text.contains("PhysioNet E4 S01 재생"))
        XCTAssertTrue(prepared.output.text.contains("199"))
        XCTAssertTrue(prepared.output.text.contains("참고 구간 안"))
        XCTAssertTrue(prepared.output.reports.isEmpty)
        XCTAssertTrue(prepared.output.details.contains { $0.isFootnote == true && $0.text.contains(HeartRateReference.sourceURL) })
    }
    func testReplayCannotBorrowCurrentUserAgeAndExhaustedDataStaysMissing() throws {
        var request = request()
        request.heartRateAgeYears = 50; request.heartRateAgeBasis = .userEntered
        XCTAssertNil(CompanionState(question: request).heartRateReference)
        request.heartRate = nil; request.heartRateReplayOffsetSeconds = 2031
        let state = CompanionState(question: request)
        let input = try GanwolRAG.payload(GanwolV7.stageA(state).prompt)
        let sensor = (input["observations"] as! [String: Any])["sensor_state"] as! [String: Any]
        XCTAssertTrue(sensor["heart_rate_bpm"] is NSNull)
        XCTAssertEqual((input["heart_rate_context"] as? [String: Any])?["value_available"] as? Bool, false)
        XCTAssertNil(state.alert)
    }
}
