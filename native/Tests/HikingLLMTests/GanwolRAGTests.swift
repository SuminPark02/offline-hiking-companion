import XCTest
import HikingCore
@testable import HikingLLM

final class GanwolRAGTests: XCTestCase {
    func state(_ question: String, time: Double = 1_795_521_600) -> CompanionState {
        let context = QuestionContext(question: question, trailName: "간월산", navigation: .init(status: "idle", message: "준비"), sensor: nil, heartRate: nil, steps: nil, timestamp: time)
        return CompanionState(question: context)
    }
    func a(_ question: String, states: [(String, String, String, String)] = [], queries: [String] = [], kind: String = "GUIDE") -> [String: Any] {
        ["clarification_slots": [String](), "dialogue_acts": [states.isEmpty ? "FACT_QUESTION" : "STATE_REPORT"],
         "findings": states.map { sid, subject, assertion, temporal in
            ["state_id": sid, "subject_id": subject, "assertion": assertion, "temporality": temporal, "source_ref": "U1", "evidence_text": question, "context_refs": [String]()] as [String: Any]
         }, "query_ids": queries, "response_kind": kind, "session_update": ["op": states.isEmpty ? "KEEP" : "ADD", "report_ids": [String]()]]
    }
    func testAllDeliveredDatabasesAreQueryableReadOnly() throws {
        let kb = try GanwolDatabase("knowledge"), db = try GanwolDatabase("runtime")
        XCTAssertEqual(try kb.rows("action").count, 46)
        XCTAssertEqual(try kb.rows("state_policy").count, 59)
        XCTAssertEqual(try db.rows("first_aid_bundle").count, 25)
        XCTAssertEqual(try db.rows("operational_fact").count, 12)
        XCTAssertThrowsError(try db.rows("sqlite_master; DROP TABLE action"))
        XCTAssertTrue(try kb.rows("action", id: "' OR 1=1 --").isEmpty)
    }
    func testAnkleReportRetrievesWholeCareBundleAndSources() throws {
        let question = "발목을 삐끗해서 아파"
        let result = try GanwolRAG.prepare(a(question, states: [("STATE_ANKLE", "self", "PRESENT", "CURRENT")]), state: state(question), session: GanwolSession())
        XCTAssertEqual(result.expected["primary_action_id"] as? String, "ACTION_JOINT_REST")
        XCTAssertEqual(result.expected["care_bundle_ids"] as? [String], ["self::PROTOCOL_JOINT"])
        let card = try XCTUnwrap(result.output.details.first { $0.title.contains("관절") })
        XCTAssertTrue(card.text.contains("20분"))
        XCTAssertTrue(card.text.contains("조건:"))
        XCTAssertTrue(card.text.contains("redcross.org"))
        XCTAssertTrue(card.text.contains("억지로"))
    }
    func testPastNegatedAndHypotheticalNeverActivateCurrentCare() throws {
        for (assertion, temporal) in [("ABSENT", "CURRENT"), ("PRESENT", "PAST_REMOTE"), ("PRESENT", "HYPOTHETICAL")] {
            let q = "발목 상태"
            let result = try GanwolRAG.prepare(a(q, states: [("STATE_ANKLE", "self", assertion, temporal)]), state: state(q), session: GanwolSession())
            XCTAssertEqual(result.expected["primary_action_id"] as? String, "NONE")
            XCTAssertTrue((result.expected["care_bundle_ids"] as? [String])!.isEmpty)
        }
    }
    func testOperationalHoursNeverBecomeCurrentOpenOrWaterSafety() throws {
        let q = "간월재 휴게소 지금 열었어?"
        let result = try GanwolRAG.prepare(a(q, queries: ["ganwol.facility_open"], kind: "FACT"), state: state(q), session: GanwolSession())
        let payload = try GanwolRAG.payload(result.stage.prompt)
        let cards = payload["operational_context"] as! [[String: Any]]
        XCTAssertFalse(cards.isEmpty)
        XCTAssertTrue(cards.allSatisfy { $0["current_availability"] as? String == "UNKNOWN" && $0["navigation_authorized"] as? Bool == false })
        XCTAssertTrue(result.output.details.contains { $0.text.contains("현재 이용 가능 여부: 미확인") })
    }
    func testConflictingHeatColdBlocksOpposedCare() throws {
        let q = "더워서 어지러운데 추워서 몸도 떨려"
        let result = try GanwolRAG.prepare(a(q, states: [("STATE_HOT_DIZZY", "self", "PRESENT", "CURRENT"), ("STATE_COLD_SHIVER", "self", "PRESENT", "CURRENT")]), state: state(q), session: GanwolSession())
        XCTAssertEqual(result.expected["decision"] as? String, "CLARIFY_CONFLICT")
        XCTAssertEqual(result.expected["bundle_ids"] as? [String], [])
        XCTAssertTrue(result.output.details.contains { $0.text.contains("활성화하지 않았습니다") })
        XCTAssertFalse(result.output.text.contains("체온을 낮추"))
    }
    func testAcceptedStateFeedsNextTurnAndResolutionNeedsEvidence() throws {
        var session = GanwolSession()
        let q = "발목이 아파", s = state(q)
        let first = try GanwolRAG.prepare(a(q, states: [("STATE_ANKLE", "self", "PRESENT", "CURRENT")]), state: s, session: session)
        session.commit(reports: first.output.reports, state: s, text: first.output.text, questions: first.output.questions, plan: first.output.plan)
        XCTAssertEqual(session.reports.count, 1)
        let s2 = state("발목 통증이 없어졌어", time: s.timestamp+60)
        let stage = try GanwolV7.stageA(s2, session: session)
        XCTAssertTrue(stage.prompt.contains("REP_")); XCTAssertTrue(stage.prompt.contains("TURN_"))
        let repaired = try GanwolInterpretation.repair(a(s2.question!, kind: "ACK"), state: s2, session: session)
        try GanwolGrammar.validate(repaired, schema: stage.schema)
        let next = try GanwolRAG.prepare(repaired, state: s2, session: session)
        XCTAssertEqual((repaired["session_update"] as? [String: Any])?["op"] as? String, "RESOLVE")
        XCTAssertEqual(next.expected["primary_action_id"] as? String, "NONE")
        // Merely preparing the turn cannot commit a change (B may fail or be cancelled).
        XCTAssertEqual((session.reports[0]["finding"] as! [String: Any])["temporality"] as? String, "CURRENT")
    }
    func testUnresolvedStateIsNotClearedByAgeOrThanks() throws {
        var session = GanwolSession()
        let q = "발목이 아파", s = state(q)
        let first = try GanwolRAG.prepare(a(q, states: [("STATE_ANKLE", "self", "PRESENT", "CURRENT")]), state: s, session: session)
        session.commit(reports: first.output.reports, state: s, text: first.output.text, questions: [], plan: first.output.plan)
        let later = state("고마워", time: s.timestamp+1800)
        let next = try GanwolRAG.prepare(a("고마워", kind: "ACK"), state: later, session: session)
        XCTAssertEqual(next.expected["primary_action_id"] as? String, "ACTION_JOINT_REST")
        XCTAssertTrue(try GanwolV7.stageA(later, session: session).prompt.contains(q))
    }
    func testUnsupportedControlIsRequestedButNeverExecuted() throws {
        let q = "음성 안내 꺼줘"
        let result = try GanwolRAG.prepare(a(q, queries: ["app.mute"], kind: "CONTROL"), state: state(q), session: GanwolSession())
        XCTAssertTrue(result.output.text.contains("실행하지 않았어요"))
    }
    func testClosureMovementRestrictionSurvivesAnkleReport() throws {
        let q = "앞길 통제 안내가 있고 발목도 아파"
        let result = try GanwolRAG.prepare(a(q, states: [("STATE_CLOSURE", "self", "PRESENT", "CURRENT"), ("STATE_ANKLE", "self", "PRESENT", "CURRENT")]), state: state(q), session: GanwolSession())
        XCTAssertEqual(result.expected["movement_policy"] as? String, "DO_NOT_ENTER")
    }
    func testCurrentMildChokingIsSupersededWhenSamePersonWorsens() throws {
        var session = GanwolSession()
        let q = "음식이 걸렸지만 말과 기침이 가능해", s = state(q)
        let first = try GanwolRAG.prepare(a(q, states: [("STATE_CHOKING_MILD", "self", "PRESENT", "CURRENT")]), state: s, session: session)
        session.commit(reports: first.output.reports, state: s, text: first.output.text, questions: [], plan: first.output.plan)
        let q2 = "음식이 막혀서 말과 기침을 못해", s2 = state(q2, time: s.timestamp+30)
        let corrected = try GanwolInterpretation.repair(a(q2, states: [("STATE_CHOKING_SEVERE", "self", "PRESENT", "CURRENT")]), state: s2, session: session)
        let next = try GanwolRAG.prepare(corrected, state: s2, session: session)
        XCTAssertEqual(next.output.reports.count, 1)
        XCTAssertFalse((next.expected["care_bundle_ids"] as? [String] ?? []).contains("self::PROTOCOL_CHOKING_MILD"))
    }
    func testSymptomRecordCannotUseAssistantWordsAsPatientEvidence() throws {
        var session = GanwolSession()
        let s = state("발목이 아파")
        let first = try GanwolRAG.prepare(a(s.question!, states: [("STATE_ANKLE", "self", "PRESENT", "CURRENT")]), state: s, session: session)
        session.commit(reports: first.output.reports, state: s, text: first.output.text, questions: [], plan: first.output.plan)
        let next = state("응", time: s.timestamp+60)
        var bad = a("가슴이 아파", states: [("STATE_CHEST", "self", "PRESENT", "CURRENT")])
        var findings = bad["findings"] as! [[String: Any]]
        findings[0]["source_ref"] = session.history.last!["source_ref"]!
        bad["findings"] = findings
        XCTAssertThrowsError(try GanwolRAG.prepare(bad, state: next, session: session))
    }
    func testMissingFiveMinuteObservationsStayMissing() throws {
        var session = GanwolSession()
        let s = state("현재 상태")
        session.capture(s)
        let context = try session.context(at: s.timestamp+600)
        let slots = context["state_history_20min"] as! [[String: Any]]
        XCTAssertEqual(slots.filter { $0["status"] as? String == "AVAILABLE" }.count, 1)
        XCTAssertEqual(slots.filter { $0["status"] as? String == "MISSING" }.count, 3)
        XCTAssertTrue(session.reports.isEmpty)
    }
}
