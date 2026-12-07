import XCTest
import HikingWatchMaps
@testable import HikingCore

final class WatchMapTests: XCTestCase {
    func testMercatorMatchesXYZWorldAndPreservesNorth() {
        XCTAssertEqual(WatchMapGeometry.project(.init(latitude: 0, longitude: 0)), .init(x: 0.5,y: 0.5))
        XCTAssertLessThan(WatchMapGeometry.project(.init(latitude: 35,longitude: 129)).y,0.5)
        XCTAssertTrue(WatchMapGeometry.project(.init(latitude: 90,longitude: 0)).y.isFinite)
    }
    func testLightweightTerrainCoversBothMountains() throws {
        let data = try Data(contentsOf: XCTUnwrap(WatchTerrain.imageURL))
        XCTAssertLessThan(data.count,700_000)
        XCTAssertEqual(Array(data.prefix(8)),[137,80,78,71,13,10,26,10])
        let metadata = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: XCTUnwrap(WatchTerrain.metadataURL))) as? [String: Any])
        let west = try XCTUnwrap(metadata["westX"] as? Double), east = try XCTUnwrap(metadata["eastX"] as? Double)
        let north = try XCTUnwrap(metadata["northY"] as? Double), south = try XCTUnwrap(metadata["southY"] as? Double)
        for mountain in [try BundledTrailData.ganwolsan(),try BundledTrailData.sinbulsan()] {
            for point in mountain.segments.flatMap(\.points)+mountain.pointsOfInterest.map(\.coordinate) {
                let projected = WatchMapGeometry.project(point)
                XCTAssertTrue((west...east).contains(projected.x)); XCTAssertTrue((north...south).contains(projected.y))
            }
        }
    }
    func testFittedRouteRemainsInsidePortraitAndLandscapeViewport() throws {
        let route = try BundledTrailData.sinbulsan().segments.max { $0.lengthMeters < $1.lengthMeters }!.points
        for aspect in [0.7,1.0,1.4] {
            let fitted = try XCTUnwrap(WatchMapGeometry.fit(route,aspectRatio: aspect))
            let width = 1/pow(2,fitted.zoom)
            for coordinate in route {
                let p = WatchMapGeometry.project(coordinate)
                XCTAssertLessThanOrEqual(abs(p.x-fitted.center.x),width/2)
                XCTAssertLessThanOrEqual(abs(p.y-fitted.center.y),width/aspect/2)
            }
        }
    }
}
