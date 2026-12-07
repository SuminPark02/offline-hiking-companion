import XCTest
import HikingCore
@testable import HikingLLM

final class PaceInputTests: XCTestCase {
    private func state(virtual: Bool = false, age: Double = 10) -> CompanionState {
        var request = QuestionContext(question: "지금 페이스 어때?", trailName: "간월산", navigation: .init(status: "idle", message: ""),
            sensor: nil, heartRate: nil, steps: nil, timestamp: 100)
        request.pace = .init(observedAt: 100 - age, windowSeconds: 30, walkingSpeedKmh: 4.32, equivalentSpeedKmh: 4.1,
            status: .normal, phase: .ascent, elevationChangeMeters: 5, elevationSource: "BAROMETER", isVirtual: virtual)
        return CompanionState(question: request)
    }
    private var interpretation: [String: Any] {
        ["dialogue_acts": ["FACT_QUESTION"], "findings": [Any](), "session_update": ["op": "KEEP", "report_ids": [String]()],
         "query_ids": [String](), "clarification_slots": [String](), "response_kind": "FACT"]
    }
    func testAInputCarriesMeasuredAndCorrectedPaceWithSource() throws {
        let payload = try GanwolRAG.payload(GanwolV7.stageA(state(virtual: true)).prompt)
        let observations = try XCTUnwrap(payload["observations"] as? [String: Any])
        let sensor = try XCTUnwrap(observations["sensor_state"] as? [String: Any])
        XCTAssertEqual(sensor["pace_status"] as? String, "NORMAL")
        XCTAssertEqual(sensor["phase"] as? String, "ASCENT")
        XCTAssertEqual(sensor["walking_speed_kmh"] as? Double, 4.32)
        XCTAssertEqual(sensor["quality"] as? String, "VALID")
        let pace = try XCTUnwrap(payload["pace_context"] as? [String: Any])
        XCTAssertEqual(pace["equivalent_speed_kmh"] as? Double, 4.1)
        XCTAssertEqual(pace["data_source"] as? String, "VIRTUAL_FIXTURE")
        XCTAssertEqual(pace["window_seconds"] as? Double, 30)
    }
    func testStalePaceStaysUnknownInPromptAndAnswer() throws {
        let stale = state(age: 46)
        let payload = try GanwolRAG.payload(GanwolV7.stageA(stale).prompt)
        let sensor = (payload["observations"] as! [String: Any])["sensor_state"] as! [String: Any]
        XCTAssertEqual(sensor["pace_status"] as? String, "UNKNOWN")
        XCTAssertTrue(sensor["walking_speed_kmh"] is NSNull)
        XCTAssertNil(payload["pace_context"])
        let prepared = try GanwolRAG.prepare(interpretation, state: stale, session: GanwolSession())
        XCTAssertTrue(prepared.output.text.contains("아직 없어요"))
        XCTAssertFalse(prepared.output.text.contains("4.32"))
    }
    func testBInputUsesSamePaceAndGroundedFactWithoutInventedState() throws {
        let prepared = try GanwolRAG.prepare(interpretation, state: state(), session: GanwolSession())
        let payload = try GanwolRAG.payload(prepared.stage.prompt)
        XCTAssertEqual((payload["pace_context"] as? [String: Any])?["data_source"] as? String, "DEVICE_SENSORS")
        XCTAssertTrue((prepared.expected["fact_ids"] as? [String] ?? []).contains("APP_recent_pace"))
        XCTAssertTrue(prepared.output.text.contains("4.32"))
        XCTAssertTrue(prepared.output.text.contains("4.10"))
        XCTAssertTrue(prepared.output.reports.isEmpty)
        try GanwolGrammar.validate(prepared.expected, schema: prepared.stage.schema)
    }
    func testHistorySnapshotRetainsPace() throws {
        var session = GanwolSession()
        session.capture(state(virtual: true))
        let snapshot = try XCTUnwrap(session.snapshots.first)
        XCTAssertEqual((snapshot["sensor"] as? [String: Any])?["pace_status"] as? String, "NORMAL")
        XCTAssertEqual((snapshot["pace_context"] as? [String: Any])?["data_source"] as? String, "VIRTUAL_FIXTURE")
    }
}
