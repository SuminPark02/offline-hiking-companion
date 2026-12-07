import XCTest
@testable import HikingCore

final class HikingCoreTests: XCTestCase {
    let start = Coordinate(latitude: 35.55, longitude: 129.0)
    var trail: Trail { Trail(id: "test", name: "test", source: "test fixture", points: [start, Coordinate(latitude: 35.56, longitude: 129.0)]) }
    func sample(_ latitude: Double = 35.555, longitude: Double = 129.0, time: Double = 100, accuracy: Double = 5) -> SensorSample {
        SensorSample(timestamp: time, coordinate: Coordinate(latitude: latitude, longitude: longitude), horizontalAccuracy: accuracy)
    }
    func testDistanceUsesRemainingRoute() {
        var engine = NavigationEngine()
        let result = engine.update(trail: trail, sample: sample(), now: 100)
        XCTAssertEqual(result.status,"onRoute"); XCTAssertEqual(result.remainingMeters!,556,accuracy: 3)
    }
    func testStaleAndLowAccuracyNeverTriggerOffRoute() {
        var engine = NavigationEngine()
        XCTAssertEqual(engine.update(trail: trail,sample: sample(longitude: 129.01,accuracy: 80),now: 100).status,"uncertain")
        XCTAssertEqual(engine.update(trail: trail,sample: sample(),now: 200).status,"uncertain")
    }
    func testOffRouteRequiresPersistentAccurateFixes() {
        var engine = NavigationEngine()
        XCTAssertEqual(engine.update(trail: trail,sample: sample(longitude: 129.002),now: 100).status,"onRoute")
        XCTAssertEqual(engine.update(trail: trail,sample: sample(longitude: 129.002,time: 116),now: 116).status,"offRoute")
        XCTAssertEqual(engine.update(trail: trail,sample: sample(time: 117),now: 117).status,"onRoute")
    }
    func testOutAndBackDoesNotStartAtFinish() {
        var engine = NavigationEngine(); var loop = trail; loop.points.append(start)
        let result = engine.update(trail: loop,sample: sample(35.55),now: 100)
        XCTAssertGreaterThan(result.remainingMeters!,2000)
    }
    func testOutAndBackProgressesOnReturnLeg() {
        var engine = NavigationEngine(); var loop = trail; loop.points.append(start)
        _ = engine.update(trail: loop, sample: sample(35.5599), now: 100)
        _ = engine.update(trail: loop, sample: sample(35.56, time: 105), now: 105)
        let returning = engine.update(trail: loop, sample: sample(35.5599, time: 110), now: 110)
        XCTAssertGreaterThan(returning.progress!, 0.5)
    }
    func testArrivalRequiresDwell() {
        var engine = NavigationEngine()
        XCTAssertEqual(engine.update(trail: trail,sample: sample(35.56),now: 100).status,"onRoute")
        XCTAssertEqual(engine.update(trail: trail,sample: sample(35.56,time: 111),now: 111).status,"arrived")
    }
    func testGPXImportAndSegmentGapRejection() throws {
        let gpx = "<gpx><trk><trkseg><trkpt lat='35.55' lon='129'/><trkpt lat='35.56' lon='129'><ele>800</ele></trkpt></trkseg></trk></gpx>"
        let route = try GPXImporter.parse(Data(gpx.utf8),name: "간월산")
        XCTAssertEqual(route.points.count,2); XCTAssertEqual(route.points.last?.elevation,800)
        XCTAssertThrowsError(try GPXImporter.parse(Data(gpx.replacingOccurrences(of: "</trkseg>",with: "</trkseg><trkseg/>").utf8),name:"bad"))
        XCTAssertThrowsError(try GPXImporter.parse(Data("<!DOCTYPE gpx><gpx/>".utf8),name:"bad"))
    }
}
