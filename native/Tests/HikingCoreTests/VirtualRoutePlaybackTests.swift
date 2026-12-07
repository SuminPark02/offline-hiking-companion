import XCTest
@testable import HikingCore

final class VirtualRoutePlaybackTests: XCTestCase {
    func testSeekingClampsAndRebuildsOnlyRecentWindow() throws {
        let route = try VirtualRoutePlayback(trail: Trail(id: "seek", name: "seek", source: "synthetic", points: [
            Coordinate(latitude: 35.5, longitude: 129), Coordinate(latitude: 35.51, longitude: 129)
        ]))
        XCTAssertEqual(route.meters(atProgress: -1), 0)
        XCTAssertEqual(route.meters(atProgress: 2), route.length)
        XCTAssertEqual(route.meters(atProgress: .nan), 0)
        XCTAssertEqual(route.navigationState(atMeters: route.length).status, "arrived")
        XCTAssertEqual(route.navigationState(atMeters: 0).status, "onRoute")
        XCTAssertEqual(route.navigationState(atMeters: route.length / 2).progress!, 0.5, accuracy: 0.0001)
        let samples = route.recentSamples(endingAtMeters: route.length / 2, now: 10000)
        XCTAssertEqual(samples.count, 7)
        XCTAssertEqual(samples.first!.timestamp, 9970, accuracy: 0.001)
        XCTAssertEqual(samples.last!.timestamp, 10000, accuracy: 0.001)
        XCTAssertEqual(samples.last!.coordinate.latitude, route.coordinate(at: route.length / 2).latitude, accuracy: 0.000001)
        for (a, b) in zip(samples, samples.dropFirst()) {
            XCTAssertLessThan(Geometry.distance(a.coordinate, b.coordinate), 6.1)
        }
        XCTAssertEqual(route.recentSamples(endingAtMeters: 0, now: 10000).count, 1)
        XCTAssertEqual(route.elapsedSeconds(atMeters: route.length), route.durationSeconds)
    }
    func testInterpolationClampsAndKeepsCorners() throws {
        let a = Coordinate(latitude: 35.5, longitude: 129), b = Coordinate(latitude: 35.501, longitude: 129)
        let c = Coordinate(latitude: 35.501, longitude: 129.001)
        let route = try VirtualRoutePlayback(trail: Trail(id: "test", name: "test", source: "synthetic", points: [a,b,c]))
        let firstLeg = Geometry.distance(a,b)
        XCTAssertEqual(route.coordinate(at: -10), a)
        XCTAssertEqual(route.coordinate(at: route.length + 10), c)
        XCTAssertEqual(route.coordinate(at: firstLeg / 2).latitude, 35.5005, accuracy: 0.000001)
        XCTAssertEqual(route.trace(at: route.length), [a,b,c])
        XCTAssertEqual(route.coordinate(at: .nan), a)
    }
    func testSyntheticSensorValuesShareTimestampAndDistance() throws {
        let data = try BundledTrailData.ganwolsan()
        let segment = try XCTUnwrap(data.segments.first { $0.name == "이천리구간" })
        let route = try VirtualRoutePlayback(trail: data.trail(for: segment))
        let sample = route.sample(at: route.length / 2, now: 12345)
        XCTAssertEqual(sample.timestamp, 12345)
        XCTAssertEqual(sample.heartRateTimestamp, 12345)
        XCTAssertTrue((100...140).contains(try XCTUnwrap(sample.heartRate)))
        XCTAssertEqual(sample.steps, Int(route.length / 2 / 0.7))
        XCTAssertNotNil(sample.coordinate.elevation)
        XCTAssertEqual(sample.coordinate.latitude, route.coordinate(at: route.length / 2).latitude)
    }
    func testIcheonRouteStaysOnRouteAndRemainingDecreases() throws {
        let dataset = try BundledTrailData.ganwolsan()
        let segment = try XCTUnwrap(dataset.segments.first { $0.name == "이천리구간" })
        let route = try VirtualRoutePlayback(trail: dataset.trail(for: segment))
        var engine = NavigationEngine(), previous = route.length + 1
        for distance in stride(from: 0.0, through: route.length, by: 12) {
            let now = 1_000 + distance / 12
            let sample = SensorSample(timestamp: now, coordinate: route.coordinate(at: distance), horizontalAccuracy: 5)
            let state = engine.update(trail: route.trail, sample: sample, now: now)
            XCTAssertEqual(state.status, "onRoute")
            let remaining = try XCTUnwrap(state.remainingMeters)
            XCTAssertLessThanOrEqual(remaining, previous + 0.1)
            previous = remaining
        }
    }
}
