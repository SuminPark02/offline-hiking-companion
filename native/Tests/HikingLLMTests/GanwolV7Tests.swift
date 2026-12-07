import XCTest
import HikingCore
@testable import HikingLLM

final class GanwolV7Tests: XCTestCase {
    func testBundledModelResolvesToAnExistingFile() throws {
        let url = try XCTUnwrap(QwenRuntime.bundledModelURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, GanwolV7.modelBytes)
    }
    func testFlatAppleBundleWithResourcesAndModelsDirectories() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".bundle")
        defer { try? FileManager.default.removeItem(at: root) }
        for name in ["Resources", "Models"] {
            try FileManager.default.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        let info = ["CFBundleIdentifier": "test.hiking.model", "CFBundleName": "Test", "CFBundlePackageType": "BNDL"]
        try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0).write(to: root.appendingPathComponent("Info.plist"))
        let expected = root.appendingPathComponent("Models/" + GanwolV7.modelFile)
        try Data("GGUF".utf8).write(to: expected)
        let bundle = try XCTUnwrap(Bundle(url: root))
        XCTAssertEqual(bundle.resourceURL?.lastPathComponent, "Resources")
        let url = try XCTUnwrap(QwenRuntime.modelURL(in: bundle))
        XCTAssertEqual(url.standardizedFileURL.path, expected.standardizedFileURL.path)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
    }
    func state(_ question: String, battery: Int? = nil) -> CompanionState {
        let now = Date().timeIntervalSince1970
        var context = QuestionContext(question: question, trailName: "간월산", navigation: .init(status: "onRoute", message: "안내", remainingMeters: 1250),
            sensor: .init(timestamp: now, coordinate: .init(latitude: 35.55, longitude: 129.04, elevation: 812), horizontalAccuracy: 5, verticalAccuracy: 10),
            heartRate: 112, steps: 2100, timestamp: now)
        context.batteryPercent = battery
        return CompanionState(question: context)
    }
    func interpretation(_ queries: [String]) -> [String: Any] {
        ["clarification_slots": [String](), "dialogue_acts": ["FACT_QUESTION"], "findings": [Any](),
         "query_ids": queries, "response_kind": "FACT", "session_update": ["op": "KEEP", "report_ids": [String]()]]
    }
    func testUsesLiveQuestionAndNeverFixtureBattery() throws {
        let stage = try GanwolV7.stageA(state("지금 배터리는?"))
        XCTAssertTrue(stage.prompt.contains("지금 배터리는?"))
        XCTAssertTrue(stage.prompt.contains("\"battery_percent\":null"))
        XCTAssertFalse(stage.prompt.contains("2026-11-23T10:00:00"))
        XCTAssertFalse(stage.prompt.contains("배터리 얼마나 남았어?"))
        let schema = stage.schema["properties"] as! [String: Any]
        let findings = schema["findings"] as! [String: Any]
        let item = findings["items"] as! [String: Any]
        let fields = item["properties"] as! [String: Any]
        XCTAssertEqual((fields["evidence_text"] as! [String: Any])["enum"] as? [String], ["지금 배터리는?"])
    }
    func testZeroBatteryIsAnObservation() throws {
        let selected = try GanwolV7.selection(interpretation(["session.battery"]), state: state("배터리?", battery: 0))
        XCTAssertTrue(try GanwolV7.render(selected.expected, selection: selected).contains("0%"))
    }
    func testBMustMatchThisRequestsRetrievedIDs() throws {
        let selected = try GanwolV7.selection(interpretation(["ganwol.location"]), state: state("간월산 어디야?"))
        XCTAssertTrue(try GanwolV7.render(selected.expected, selection: selected).contains("울주군"))
        var wrong = selected.expected; wrong["fact_ids"] = ["INVENTED"]
        XCTAssertThrowsError(try GanwolV7.render(wrong, selection: selected))
    }
    func testCurrentAltitudeIsNotMountainSummit() throws {
        let selected = try GanwolV7.selection(interpretation(["mountain.elevation", "route.remaining_distance"]), state: state("지금 고도와 남은 거리"))
        let text = try GanwolV7.render(selected.expected, selection: selected)
        XCTAssertTrue(text.contains("812m")); XCTAssertTrue(text.contains("1250m"))
        XCTAssertFalse(text.contains("1,069"))
    }
    func testRejectsStatefulMedicalWorkflowInsteadOfDisplayingJSON() throws {
        var a = interpretation([])
        a["findings"] = [["state_id": "STATE_ANKLE"]]
        XCTAssertThrowsError(try GanwolV7.selection(a, state: state("발목 아파")))
    }
    func testRejectsLongQuestionWithoutSilentTruncation() throws {
        XCTAssertThrowsError(try GanwolV7.stageA(state(String(repeating: "가", count: 321))))
    }
    func testSchemaRejectsUnknownAndDuplicateIDs() throws {
        let schema = try GanwolV7.stageA(state("간월산 어디야?")).schema
        let valid = interpretation(["ganwol.location"])
        XCTAssertNoThrow(try GanwolGrammar.validate(valid, schema: schema))
        XCTAssertThrowsError(try GanwolGrammar.validate(interpretation(["INVENTED"]), schema: schema))
        XCTAssertThrowsError(try GanwolGrammar.validate(interpretation(["ganwol.location", "ganwol.location"]), schema: schema))
        let grammar = try GanwolGrammar.make(schema)
        XCTAssertTrue(grammar.contains("root ::="))
    }
}
