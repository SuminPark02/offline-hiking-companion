import XCTest
@testable import HikingCore

final class GuidanceStartTests: XCTestCase {
    private let trail = Trail(id: "start-test", name: "test", source: "fixture", points: [
        Coordinate(latitude: 35.55, longitude: 129), Coordinate(latitude: 35.56, longitude: 129)
    ])
    private func fix(timestamp: Double = 99, horizontal: Double = 5, vertical: Double? = 10) -> SensorSample {
        SensorSample(timestamp: timestamp, coordinate: Coordinate(latitude: 35.555, longitude: 129, elevation: 812), horizontalAccuracy: horizontal, verticalAccuracy: vertical)
    }
    func testStartUsesPreviewLocationReceivedBeforeStart() throws {
        var engine = NavigationEngine()
        let state = engine.begin(trail: trail, sample: fix(), now: 100)
        XCTAssertEqual(state.status, "onRoute")
        XCTAssertEqual(try XCTUnwrap(state.remainingMeters), 556, accuracy: 3)
        XCTAssertEqual(try XCTUnwrap(state.progress), 0.5, accuracy: 0.01)
    }
    func testStartDoesNotInventDistanceFromMissingStaleOrInaccurateGPS() {
        var engine = NavigationEngine()
        XCTAssertNil(engine.begin(trail: trail, sample: nil, now: 100).remainingMeters)
        XCTAssertEqual(engine.begin(trail: trail, sample: fix(timestamp: 70), now: 100).status, "uncertain")
        XCTAssertNil(engine.begin(trail: trail, sample: fix(horizontal: 80), now: 100).remainingMeters)
    }
    func testValidAltitudeDoesNotDependOnHorizontalRouteAccuracy() throws {
        let sample = fix(horizontal: 150)
        let reading = try XCTUnwrap(AltitudeReadout.from(sample, now: 100))
        XCTAssertEqual(reading.meters, 812)
        XCTAssertEqual(reading.accuracyMeters, 10)
        var engine = NavigationEngine()
        XCTAssertNil(engine.begin(trail: trail, sample: sample, now: 100).remainingMeters)
    }
    func testAltitudeRejectsStaleAndUnavailableVerticalMeasurement() {
        XCTAssertNil(AltitudeReadout.from(fix(timestamp: 60), now: 100))
        XCTAssertNil(AltitudeReadout.from(fix(vertical: nil), now: 100))
        XCTAssertNil(AltitudeReadout.from(fix(vertical: -1), now: 100))
        XCTAssertNil(AltitudeReadout.from(fix(vertical: .nan), now: 100))
    }
}
