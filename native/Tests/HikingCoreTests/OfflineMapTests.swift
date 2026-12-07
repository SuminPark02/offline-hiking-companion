import XCTest
import CryptoKit
import HikingOfflineMaps
@testable import HikingCore

final class OfflineMapTests: XCTestCase {
    private func map() throws -> (URL, TileManifest) {
        let folder = try XCTUnwrap(BundledOfflineMap.folder)
        return (folder, try JSONDecoder().decode(TileManifest.self, from: Data(contentsOf: folder.appendingPathComponent("manifest.json"))))
    }

    func testBundledMapActuallyCoversBothMountainsAtEveryStoredZoom() throws {
        let (_, manifest) = try map()
        let available = Set(manifest.tiles.map { "\($0.z)/\($0.x)/\($0.y)" })
        for dataset in [try BundledTrailData.ganwolsan(), try BundledTrailData.sinbulsan()] {
            let points = dataset.segments.flatMap(\.points) + dataset.pointsOfInterest.map(\.coordinate)
            for point in points {
                XCTAssertTrue(manifest.contains(point))
                for zoom in manifest.minZoom...manifest.maxZoom {
                    let n = pow(2.0, Double(zoom))
                    let x = Int(floor((point.longitude+180)/360*n))
                    let y = Int(floor((1-asinh(tan(point.latitude * .pi/180)) / .pi)/2*n))
                    XCTAssertTrue(available.contains("\(zoom)/\(x)/\(y)"))
                }
            }
        }
    }

    func testEveryOfflineTileIsPresentAndMatchesItsDigest() throws {
        let (folder, manifest) = try map()
        XCTAssertFalse(manifest.attribution.isEmpty)
        XCTAssertEqual(manifest.tiles.count, Set(manifest.tiles.map { "\($0.z)/\($0.x)/\($0.y)" }).count)
        for tile in manifest.tiles {
            let bytes = try Data(contentsOf: folder.appendingPathComponent("\(tile.z)/\(tile.x)/\(tile.y).png"))
            XCTAssertEqual(Array(bytes.prefix(8)), [137,80,78,71,13,10,26,10])
            XCTAssertEqual(SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined(), tile.sha256)
        }
    }

    func testOutsideAndInvalidLocationsAreNotAdvertisedAsCovered() throws {
        let (_, manifest) = try map()
        XCTAssertFalse(manifest.contains(Coordinate(latitude: 37.5665, longitude: 126.978)))
        XCTAssertFalse(manifest.contains(Coordinate(latitude: .nan, longitude: 129)))
        XCTAssertTrue(manifest.contains(Coordinate(latitude: 35.55, longitude: 129.04)))
    }
}
