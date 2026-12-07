import XCTest
@testable import HikingCore

final class SinbulAndMetadataTests: XCTestCase {
    func testSinbulArchiveCountsAndMissingElevation() throws {
        let data = try BundledTrailData.sinbulsan()
        XCTAssertEqual(data.title,"신불산")
        XCTAssertEqual(data.groups?.count,124)
        XCTAssertEqual(data.segments.count,126)
        XCTAssertEqual(data.pointsOfInterest.filter { $0.kind == "safety" }.count,36)
        XCTAssertEqual(data.pointsOfInterest.filter { $0.kind != "safety" }.count,152)
        XCTAssertTrue(data.segments.flatMap(\.points).allSatisfy { $0.isValid && $0.elevation == nil })
    }
    func testReferenceTimesStayAtOriginalGroupLevel() throws {
        let data = try BundledTrailData.ganwolsan()
        let group = try XCTUnwrap(data.groups?.first { $0.id == "865" })
        XCTAssertEqual(group.distanceMeters,1120)
        XCTAssertEqual(group.uphillMinutes,20)
        XCTAssertEqual(group.downhillMinutes,14)
        XCTAssertEqual(data.segments.filter { $0.groupID == group.id }.count,11)
        // 20 minutes belongs to the original object, not each of the 11 separated paths.
    }
    func testTimeQAClarifiesReferenceIsNotPersonalETA() async throws {
        let group = try XCTUnwrap(BundledTrailData.sinbulsan().groups?.first { $0.id == "34336" })
        let context = QuestionContext(question:"얼마나 시간이 걸려?",trailName:"선택한 일부 선",navigation:NavigationState(status:"onRoute",message:"진행중"),sensor:nil,heartRate:nil,steps:nil,timestamp:100,sourceGroup:group)
        let reply = try await LocalFactsQAProvider().answer(context)
        XCTAssertTrue(reply.text.contains("19분"));XCTAssertTrue(reply.text.contains("13분"));XCTAssertTrue(reply.text.contains("개인 페이스"))
    }
}
