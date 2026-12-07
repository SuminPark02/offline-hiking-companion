import XCTest
@testable import HikingCore

final class BundledTrailTests: XCTestCase {
    func testOriginalMultipartPathsArePreserved() throws {
        let data = try BundledTrailData.ganwolsan()
        XCTAssertEqual(data.segments.count, 20)
        XCTAssertEqual(data.segments.map(\.points.count).reduce(0,+),1235)
        XCTAssertEqual(Dictionary(grouping: data.segments, by: \.groupID).mapValues(\.count), ["864":1,"865":11,"866":2,"867":6])
        let fragmentedLength = data.segments.filter { $0.groupID == "865" }.map(\.lengthMeters).reduce(0,+)
        // The provided GPX incorrectly bridges these paths (~3km); original GIS paths total ~1.12km.
        XCTAssertEqual(fragmentedLength,1120,accuracy: 30)
    }
    func testCoordinatesAndUnknownElevation() throws {
        let data = try BundledTrailData.ganwolsan()
        XCTAssertEqual(data.sourceDate,"2016-12-31")
        let first = try XCTUnwrap(data.segments.first?.points.first)
        XCTAssertEqual(first.latitude,35.5682458712,accuracy:0.00001)
        XCTAssertEqual(first.longitude,129.023440238,accuracy:0.00001)
        XCTAssertTrue(data.segments.flatMap(\.points).allSatisfy { $0.elevation == nil && $0.isValid })
        XCTAssertEqual(data.pointsOfInterest.filter { $0.kind == "safety" }.count,15)
        XCTAssertEqual(data.pointsOfInterest.count,21)
    }
    func testSelectedDirectionAndUnverifiedStatus() throws {
        let data = try BundledTrailData.ganwolsan()
        let segment = try XCTUnwrap(data.segments.first)
        let forward = try data.trail(for: segment)
        let backward = try data.trail(for: segment,reversed:true)
        XCTAssertEqual(forward.points.first,backward.points.last)
        XCTAssertEqual(forward.points.last,backward.points.first)
        XCTAssertNotEqual(forward.id,backward.id)
        XCTAssertNil(forward.verifiedAt)
        XCTAssertTrue(forward.source.contains("2016-12-31"))
    }
}
