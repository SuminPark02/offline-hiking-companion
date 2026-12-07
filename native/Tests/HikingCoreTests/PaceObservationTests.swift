import XCTest
@testable import HikingCore

final class PaceObservationTests: XCTestCase {
    private func observation() -> PaceObservation {
        .init(observedAt: 100, windowSeconds: 30, walkingSpeedKmh: 4.5, equivalentSpeedKmh: 4.5, status: .normal, phase: .ascent)
    }
    func testFreshnessAndInvalidNumbers() {
        var pace = observation()
        XCTAssertNotNil(pace.fresh(at: 145))
        XCTAssertNil(pace.fresh(at: 146))
        XCTAssertNil(pace.fresh(at: 94))
        pace.walkingSpeedKmh = .nan
        XCTAssertNil(pace.fresh(at: 100))
        pace = observation(); pace.equivalentSpeedKmh = -1
        XCTAssertNil(pace.fresh(at: 100))
    }
    func testContextRoundTripAndOldRequestWithoutPace() throws {
        var context = QuestionContext(question: "페이스", trailName: nil, navigation: .init(status: "idle", message: ""),
            sensor: nil, heartRate: nil, steps: nil, timestamp: 110)
        context.pace = observation()
        let restored = try JSONDecoder().decode(QuestionContext.self, from: JSONEncoder().encode(context))
        XCTAssertEqual(CompanionState(question: restored).pace?.walkingSpeedKmh, 4.5)
        context.timestamp = 146
        XCTAssertNil(CompanionState(question: context).pace)
        context.pace = nil
        let old = try JSONEncoder().encode(context)
        XCTAssertNil(try JSONDecoder().decode(QuestionContext.self, from: old).pace)
    }
}
