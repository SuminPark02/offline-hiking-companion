import XCTest
@testable import HikingCore

final class PairedSimulationTests: XCTestCase {
    func testReplayRequiresSimulationFlagFreshnessAndValidBPM() throws {
        let live = WristGuidance(message: "live", remainingMeters: 100, timestamp: 100, replayHeartRate: 109)
        XCTAssertNil(live.replayHeartRate)
        XCTAssertNil(live.freshReplayBPM(now: 100))
        var replay = WristGuidance(message: "demo", remainingMeters: 100, timestamp: 100, isSimulation: true, replayHeartRate: 109)
        let decoded = try JSONDecoder().decode(WristGuidance.self, from: JSONEncoder().encode(replay))
        XCTAssertEqual(decoded.freshReplayBPM(now: 105), 109)
        XCTAssertNil(decoded.freshReplayBPM(now: 131))
        replay.replayHeartRate = 999
        XCTAssertNil(replay.freshReplayBPM(now: 100))
    }
    func testExistingWatchPayloadRemainsCompatible() throws {
        let json = Data(#"{"message":"ready","timestamp":100}"#.utf8)
        let payload = try JSONDecoder().decode(WristGuidance.self, from: json)
        XCTAssertNil(payload.isSimulation)
        XCTAssertNil(payload.replayHeartRate)
        XCTAssertTrue(payload.isFresh(now: 100))
    }
    func testConversationTransportPreservesPendingAnswerAndFailureSource() throws {
        var value = WristConversation(id: "request-1", question: "내 페이스 어때", answer: nil, source: nil, pending: true, timestamp: 100)
        XCTAssertTrue(value.isValid)
        XCTAssertEqual(try JSONDecoder().decode(WristConversation.self, from: JSONEncoder().encode(value)), value)
        value.pending = false
        value.answer = "지도와 센서 화면을 확인해주세요."
        value.source = "기본 응답 · 모델 응답 실패 · timedOut"
        let decoded = try JSONDecoder().decode(WristConversation.self, from: JSONEncoder().encode(value))
        XCTAssertFalse(decoded.pending)
        XCTAssertEqual(decoded.answer, value.answer)
        XCTAssertEqual(decoded.source, value.source)
        value.answer = String(repeating: "a", count: 1501)
        XCTAssertFalse(value.isValid)
    }
}
