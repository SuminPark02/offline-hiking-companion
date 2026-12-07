import XCTest
@testable import HikingCore

final class CompanionStateTests: XCTestCase {
    private func context(status: String = "onRoute", timestamp: Double = 100, accuracy: Double = 5) -> QuestionContext {
        QuestionContext(question: "현재 상태", trailName: "테스트 구간", navigation: .init(status: status, message: "기본 안내", remainingMeters: 500), sensor: .init(timestamp: timestamp, coordinate: .init(latitude: 35.55, longitude: 129.04, elevation: 800), horizontalAccuracy: accuracy, verticalAccuracy: 10), heartRate: 112, steps: 200, timestamp: 100)
    }
    func testFreshStateJSONCarriesActualFacts() throws {
        let state = CompanionState(question: context())
        XCTAssertEqual(state.situation, .navigating)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(try state.json().utf8)) as? [String: Any])
        XCTAssertEqual(object["steps"] as? Int, 200)
        XCTAssertEqual(object["heartRate"] as? Double, 112)
        XCTAssertNil(state.alert)
    }
    func testStaleAndLowAccuracyStateCannotSupplyRemainingDistance() {
        for context in [context(timestamp: 10), context(accuracy: 100)] {
            let state = CompanionState(question: context)
            XCTAssertEqual(state.situation, .gpsUnavailable)
            XCTAssertNil(state.navigation.remainingMeters)
        }
    }
    func testSafetyOnlyUsesVerifiedOffRouteOrExplicitHelp() {
        XCTAssertNotNil(CompanionState(question: context(status: "offRoute")).alert)
        var request = context(); request.heartRate = 220
        XCTAssertNil(CompanionState(question: request).alert)
        request.helpRequested = true
        XCTAssertEqual(CompanionState(question: request).situation, .helpRequested)
    }
    func testOffRouteAlarmIsDeduplicatedAndRateLimited() {
        var gate = SafetyAlertGate()
        XCTAssertFalse(gate.update(status: "uncertain", now: 0))
        XCTAssertTrue(gate.update(status: "offRoute", now: 100))
        XCTAssertFalse(gate.update(status: "offRoute", now: 200))
        XCTAssertFalse(gate.update(status: "onRoute", now: 201))
        XCTAssertTrue(gate.update(status: "offRoute", now: 202))
        XCTAssertFalse(gate.update(status: "onRoute", now: 203))
        XCTAssertFalse(gate.update(status: "offRoute", now: 204))
    }
    func testMissingHeartRateAndInventedNumbersAreRejected() {
        var request = context(); request.heartRate = nil
        request.question = "심박수 알려줘"
        XCTAssertFalse(CompanionResponseValidator.accepts("심박수는 10이에요", state: CompanionState(question: request)))
        request = context(); request.question = "고도와 남은 거리"
        let state = CompanionState(question: request)
        XCTAssertTrue(CompanionResponseValidator.accepts("고도는 800m, 남은 거리는 0.5km예요.", state: state))
        XCTAssertFalse(CompanionResponseValidator.accepts("고도는 999m예요.", state: state))
        request.question = "몇 분 걸려?"
        XCTAssertFalse(CompanionResponseValidator.accepts("10분 걸려요", state: CompanionState(question: request)))
    }
    func testCompactModelStateKeepsFactsAndOmitsRedundantTelemetry() throws {
        let state = CompanionState(question: context())
        let full = try state.json(), compact = try state.inferenceJSON()
        XCTAssertLessThan(compact.utf8.count, full.utf8.count)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(compact.utf8)) as? [String: Any])
        XCTAssertEqual(object["heartRate"] as? Double, 112)
        XCTAssertEqual(object["steps"] as? Int, 200)
        let sensor = try XCTUnwrap(object["sensor"] as? [String: Any])
        let coordinate = try XCTUnwrap(sensor["coordinate"] as? [String: Any])
        XCTAssertEqual(coordinate["elevation"] as? Double, 800)
        XCTAssertNil(coordinate["latitude"])
        XCTAssertNil(sensor["timestamp"])
        XCTAssertNotNil((object["navigation"] as? [String: Any])?["remainingMeters"])
    }
}
