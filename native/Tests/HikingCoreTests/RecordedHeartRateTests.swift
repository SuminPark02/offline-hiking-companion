import XCTest
@testable import HikingCore

final class RecordedHeartRateTests: XCTestCase {
    func testFallbackKeepsReplaySourceAndDoesNotRequestWatchOnEnd() async throws {
        var request = QuestionContext(question: "심박수", trailName: nil, navigation: .init(status: "idle", message: ""),
            sensor: nil, heartRate: 109, steps: nil, timestamp: 100)
        request.heartRateSource = .physionetReplay
        let value = try await LocalFactsQAProvider().answer(request)
        XCTAssertTrue(value.text.contains("PhysioNet E4 S01 재생"))
        request.heartRate = nil
        let ended = try await LocalFactsQAProvider().answer(request)
        XCTAssertTrue(ended.text.contains("재생이 끝났거나"))
        XCTAssertFalse(ended.text.contains("Apple Watch"))
    }
    func testBundledS01PreservesOriginalValuesAndEndsWithoutLooping() throws {
        let replay = try RecordedHeartRate.aerobicS01()
        XCTAssertEqual(replay.sampleRateHz, 1)
        XCTAssertEqual(replay.values.count, 2031)
        XCTAssertEqual(replay.durationSeconds, 2031)
        XCTAssertEqual(replay.subjectAgeYears, 21)
        XCTAssertEqual(replay.bpm(at: 0), 109)
        XCTAssertEqual(replay.bpm(at: 0.9), 109)
        XCTAssertEqual(replay.bpm(at: 2030.9), 92.75)
        XCTAssertNil(replay.bpm(at: 2031))
        XCTAssertNil(replay.bpm(at: -1))
        XCTAssertNil(replay.bpm(at: .nan))
        XCTAssertNil(replay.bpm(at: .infinity))
    }
    func testMissingInvalidRowsKeepTheirTimelineSlots() throws {
        let replay = try RecordedHeartRate(csv: "2013-03-03 17:43:47\r\n2\r\n100\r\nNaN\r\n\r\n140\r\n")
        XCTAssertEqual(replay.values.count, 4)
        XCTAssertEqual(replay.durationSeconds, 2)
        XCTAssertEqual(replay.bpm(at: 0), 100)
        XCTAssertNil(replay.bpm(at: 0.5))
        XCTAssertNil(replay.bpm(at: 1))
        XCTAssertEqual(replay.bpm(at: 1.5), 140)
        XCTAssertNil(replay.bpm(at: 2))
        XCTAssertThrowsError(try RecordedHeartRate(csv: "start\n0\n100"))
    }
    func testReferenceMatchesChartAndBoundaries() throws {
        let rows = [(20,100,170),(30,95,162),(35,93,157),(40,90,153),(45,88,149),
                    (50,85,145),(55,83,140),(60,80,136),(65,78,132),(70,75,128)]
        for (age, low, high) in rows {
            let value = try XCTUnwrap(HeartRateReference(bpm: 120, ageYears: age, ageBasis: .userEntered))
            XCTAssertEqual(Int(value.lowerTargetBPM.rounded()), low)
            XCTAssertEqual(Int(value.upperTargetBPM.rounded()), high)
            XCTAssertEqual(value.estimatedMaximumBPM, Double(220 - age))
        }
        XCTAssertEqual(HeartRateReference(bpm: 99, ageYears: 20, ageBasis: .userEntered)?.zone, .below)
        XCTAssertEqual(HeartRateReference(bpm: 100, ageYears: 20, ageBasis: .userEntered)?.zone, .within)
        XCTAssertEqual(HeartRateReference(bpm: 170, ageYears: 20, ageBasis: .userEntered)?.zone, .within)
        XCTAssertEqual(HeartRateReference(bpm: 171, ageYears: 20, ageBasis: .userEntered)?.zone, .above)
        XCTAssertNil(HeartRateReference(bpm: .nan, ageYears: 21, ageBasis: .userEntered))
        XCTAssertNil(HeartRateReference(bpm: 100, ageYears: nil, ageBasis: .userEntered))
        XCTAssertNil(HeartRateReference(bpm: 100, ageYears: 17, ageBasis: .userEntered))
    }
}
