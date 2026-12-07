import XCTest
@testable import HikingCore

final class WristAndQATests: XCTestCase {
    func testHeartRateFreshnessAndExplicitStop() throws {
        XCTAssertEqual(WristReading(bpm: 123, timestamp: 100).freshBPM(now: 110),123)
        XCTAssertNil(WristReading(bpm: 123, timestamp: 100).freshBPM(now: 131))
        XCTAssertNil(WristReading(bpm: 123, timestamp: 120).freshBPM(now: 100))
        XCTAssertNil(WristReading(bpm: 123, timestamp: 100, active: false).freshBPM(now: 101))
        XCTAssertNil(WristReading(bpm: .nan, timestamp: 100).freshBPM(now: 101))
        let legacy = try JSONDecoder().decode(WristReading.self,from:Data("{\"bpm\":100,\"timestamp\":100}".utf8))
        XCTAssertEqual(legacy.freshBPM(now: 101),100)
    }
    func testRouteCompressionKeepsBothEndpoints() {
        let points = (0..<2000).map { Coordinate(latitude: 35+Double($0)*0.000001,longitude:129) }
        let trail = Trail(id:"test",name:"test",source:"fixture",points:points)
        let route = WristRoute(trail:trail)
        XCTAssertEqual(route.points.count,160);XCTAssertEqual(route.points.first,points.first);XCTAssertEqual(route.points.last,points.last)
        XCTAssertTrue(route.isValid)
        XCTAssertTrue(WristRoute(trail:nil).points.isEmpty)
    }
    func testFreshTransmissionDoesNotMakeOldGPSFresh() {
        let state = WristGuidance(message:"GPS 확인 중",remainingMeters:nil,timestamp:1000,coordinate:Coordinate(latitude:35,longitude:129),locationTimestamp:900)
        XCTAssertTrue(state.isFresh(now:1001));XCTAssertFalse(state.locationIsFresh(now:1001))
    }
    private func context(_ question: String, state: String = "onRoute", sampleTime: Double = 100) -> QuestionContext {
        QuestionContext(question:question,trailName:"테스트 구간",navigation:NavigationState(status:state,message:"경로 안내",remainingMeters:1250),
                        sensor:SensorSample(timestamp:sampleTime,coordinate:Coordinate(latitude:35,longitude:129,elevation:800),horizontalAccuracy:5),heartRate:123,steps:2000,timestamp:100)
    }
    func testQAUsesActualValues() async throws {
        let provider = LocalFactsQAProvider()
        let elevation = try await provider.answer(context("현재 고도는?"))
        let heart = try await provider.answer(context("심박수는?"))
        let remaining = try await provider.answer(context("남은 거리는?"))
        XCTAssertTrue(elevation.text.contains("800m"));XCTAssertTrue(heart.text.contains("123 bpm"));XCTAssertTrue(remaining.text.contains("1.25km"))
    }
    func testQADoesNotInventStaleAltitudeOrUncertainRemainingDistance() async throws {
        let provider = LocalFactsQAProvider()
        let elevation = try await provider.answer(context("고도",sampleTime:1))
        let distance = try await provider.answer(context("남은 거리",state:"uncertain"))
        XCTAssertFalse(elevation.text.contains("800"));XCTAssertFalse(distance.text.contains("1.25"))
    }
    func testUnknownQuestionDoesNotPretendToUseLLM() async throws {
        let response = try await LocalFactsQAProvider().answer(context("내일 날씨 어때?"))
        XCTAssertTrue(response.text.contains("경로·센서"));XCTAssertTrue(response.text.contains("물어보세요"));XCTAssertFalse(response.text.contains("맑"))
    }
}
