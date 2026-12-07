import XCTest
@testable import HikingCore

final class VirtualHikeTests: XCTestCase {
    func testTenDistinctQuestionsUseGanwolSnapshots() throws {
        let pack = try VirtualHikePack.bundled()
        XCTAssertEqual(Set(pack.cases.map(\.question)).count, 10)
        XCTAssertTrue(pack.trail.points.allSatisfy { (35.5...35.6).contains($0.latitude) && (129.0...129.1).contains($0.longitude) })
        let now = Date().timeIntervalSince1970
        let normal = pack.cases[0].request(question: "걸음 수는?", now: now)
        XCTAssertEqual(normal.question, "걸음 수는?")
        XCTAssertEqual(normal.timestamp, now)
        XCTAssertEqual(try XCTUnwrap(normal.sensor).timestamp, now, accuracy: 0.001)
        XCTAssertEqual(normal.batteryPercent, 79)
        XCTAssertEqual(normal.steps, 221)
        XCTAssertNotNil(CompanionState(question: normal).sensor)
    }
    func testRebasingPreservesStaleAndMissingGPS() throws {
        let pack = try VirtualHikePack.bundled(), now = Date().timeIntervalSince1970
        let stale = pack.cases.first { $0.id == "Q05" }!.request(question: "지금 위치?", now: now)
        XCTAssertEqual(now - (try XCTUnwrap(stale.sensor).timestamp), 45, accuracy: 0.001)
        XCTAssertNil(CompanionState(question: stale).sensor)
        XCTAssertNil(CompanionState(question: stale).navigation.remainingMeters)
        let missing = pack.cases.first { $0.id == "Q06" }!.request(question: "고도?", now: now)
        XCTAssertNil(missing.sensor)
        let noWatch = pack.cases.first { $0.id == "Q07" }!.request(question: "심박수?", now: now)
        XCTAssertNil(noWatch.heartRate)
    }
    func testOffRouteArrivalAndHelpAreFixtureInputsOnly() throws {
        let pack = try VirtualHikePack.bundled()
        XCTAssertEqual(pack.cases.first { $0.id == "Q03" }!.context.navigation.status, "offRoute")
        XCTAssertEqual(pack.cases.first { $0.id == "Q10" }!.context.navigation.status, "arrived")
        XCTAssertTrue(pack.cases.first { $0.id == "Q09" }!.context.helpRequested)
        XCTAssertTrue(pack.cases.allSatisfy { $0.context.sensor?.coordinate.elevation == nil || $0.context.sensor!.coordinate.elevation! > 0 })
    }
}
