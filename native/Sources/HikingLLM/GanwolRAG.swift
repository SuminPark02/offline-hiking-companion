import Foundation
import HikingCore
import CSQLite

/// Read-only, bundled databases. No SQL derived from user or model text is executed.
final class GanwolDatabase {
    private var handle: OpaquePointer?
    private let tables: Set<String>
    init(_ name: String) throws {
        let url = Bundle.module.url(forResource: name, withExtension: "sqlite", subdirectory: "Resources/GanwolRAG")
        guard let url, sqlite3_open_v2(url.path, &handle, SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else {
            if let handle { sqlite3_close(handle) }; handle = nil
            throw QwenError.modelMissing
        }
        tables = name == "knowledge" ? ["action", "state_policy", "protocol_review", "source"] :
            ["scenario_case", "text_entry", "first_aid_bundle", "first_aid_source", "medical_triage", "operational_fact", "live_observation", "ganwol_fact", "ganwol_source", "source", "grounded_fact", "reply_template", "ganwol_query", "state_definition"]
    }
    deinit { if let handle { sqlite3_close(handle) } }
    func rows(_ table: String, id: String? = nil) throws -> [[String: Any]] {
        guard tables.contains(table), let handle else { throw QwenError.invalidStructuredOutput }
        var statement: OpaquePointer?
        let sql = "SELECT body" + (table == "ganwol_fact" ? ", review_due" : "") + " FROM \(table)" + (id == nil ? " ORDER BY id" : " WHERE id = ?")
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else { throw QwenError.invalidStructuredOutput }
        defer { sqlite3_finalize(statement) }
        if let id {
            let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            guard id.withCString({ sqlite3_bind_text(statement, 1, $0, -1, transient) }) == SQLITE_OK else { throw QwenError.invalidStructuredOutput }
        }
        var result: [[String: Any]] = []
        while true {
            let status = sqlite3_step(statement)
            if status == SQLITE_DONE { break }
            guard status == SQLITE_ROW, let text = sqlite3_column_text(statement, 0),
                  var object = try JSONSerialization.jsonObject(with: Data(String(cString: text).utf8)) as? [String: Any] else { throw QwenError.invalidStructuredOutput }
            if table == "ganwol_fact", let due = sqlite3_column_text(statement, 1) { object["review_due"] = String(cString: due) }
            result.append(object)
        }
        return result
    }
    func row(_ table: String, _ id: String) throws -> [String: Any]? { try rows(table, id: id).first }
}

enum GanwolRAG {
    static let clarifications = ["patient.symptoms": "지금 어떤 증상이 있는지 알려주세요.",
        "patient.which_symptom": "앞서 물은 상태 중 어느 쪽에 해당하나요?", "patient.symptom_confirm": "해당 증상이나 상황이 실제로 있는지 더 설명해 주세요.",
        "dialogue.referent": "어떤 내용이나 대상을 말씀하시는지 알려주세요.", "measurement.kind": "그 숫자가 무엇을 측정한 값인지 알려주세요.",
        "dialogue.status_check": "앞서 말씀하신 증상이 지금도 계속되나요?"]
    static func strings(_ object: [String: Any], _ key: String) -> [String] { object[key] as? [String] ?? [] }
    static func str(_ object: [String: Any], _ key: String) -> String { object[key] as? String ?? "" }
    static func unique(_ strings: [String]) -> [String] {
        var seen: Set<String> = []; return strings.filter { seen.insert($0).inserted }
    }
    static func arraySchema(_ values: [String], maximum: Int) -> [String: Any] {
        ["type": "array", "items": values.isEmpty ? ["type": "string"] : ["enum": unique(values)], "maxItems": min(maximum, Set(values).count), "uniqueItems": true]
    }
    struct Output {
        var text: String
        var details: [GuidanceDetail]
        var questions: [String]
        var plan: [String: Any]
        var reports: [[String: Any]]
    }
    struct Prepared {
        var stage: GanwolV7.Stage
        var expected: [String: Any]
        var output: Output
    }

    static func prepare(_ a: [String: Any], state: CompanionState, session: GanwolSession) throws -> Prepared {
        let db = try GanwolDatabase("runtime"), knowledge = try GanwolDatabase("knowledge")
        let reports = try session.transition(a, state: state)
        let allFindings = reports.compactMap { $0["finding"] as? [String: Any] }
        let statePolicies = try knowledge.rows("state_policy")
        var current: [[String: Any]] = []
        var bundles: [[String: Any]] = []
        var detail: [GuidanceDetail] = []
        var questions: [String] = strings(a, "clarification_slots").compactMap { clarifications[$0] }
        var textSentences: [String] = []
        let kind = str(a, "response_kind")
        let operation = (a["session_update"] as? [String: Any])?["op"] as? String
        if operation == "RESOLVE" { textSentences.append("방금 상태가 끝났다는 말씀을 반영했어요. 다른 보고 상태는 그대로 유지해요.") }
        if operation == "CORRECT" { textSentences.append("이번 정정 내용을 해당 상태 보고에 반영했어요.") }
        let caseRows = try db.rows("scenario_case")
        for finding in allFindings {
            let sid = str(finding, "state_id"), subject = str(finding, "subject_id")
            let who = subject == "self" ? "본인" : "동행"
            let assertion = str(finding, "assertion"), temporal = str(finding, "temporality")
            let mode = temporal == "HYPOTHETICAL" ? "HYPOTHETICAL" : temporal == "PAST_REMOTE" || temporal == "RECENT_RESOLVED" ? "PAST" : assertion == "UNKNOWN" || temporal == "UNKNOWN" ? "UNCERTAIN" : assertion == "ABSENT" ? "NEGATED" : "CURRENT"
            guard var policy = statePolicies.first(where: { str($0, "id") == sid }) else { throw QwenError.invalidStructuredOutput }
            let matched = caseRows.first { str($0, "topic_id") == sid.replacingOccurrences(of: "STATE_", with: "TOPIC_") && str($0, "subject_role") == (subject == "self" ? "SELF" : "COMPANION") && str($0, "mode") == mode }
            var bundle: [String: Any] = ["id": "B\(bundles.count)", "subject_id": subject, "case_ids": matched.map { [str($0, "id")] } ?? [],
                "action_ids": mode == "CURRENT" ? strings(policy, "action_ids") : [], "protocol_ids": mode == "CURRENT" ? strings(policy, "protocol_ids") : []]
            if let matched {
                bundle["question_ids"] = strings(matched, "question_ids")
                bundle["caution_ids"] = strings(matched, "caution_ids")
                for qid in strings(matched, "question_ids") {
                    if let row = try db.row("text_entry", qid) { questions.append(who + ": " + str(row, "text")) }
                }
            }
            bundles.append(bundle)
            detail.append(.init(title: who + " · " + str(policy, "title"), text: "입력에서 보고된 내용: \(str(finding, "evidence_text"))\n상태: \(mode)\n진단 확정이 아닌 사용자 보고입니다."))
            if mode == "CURRENT" {
                policy["subject_id"] = subject
                current.append(policy)
            } else if mode == "UNCERTAIN" {
                questions.append(who + ": 해당 상태가 현재 실제로 있는지 알려주세요.")
            }
        }
        current.sort { lhs, rhs in
            let l = lhs["priority"] as? Int ?? 0, r = rhs["priority"] as? Int ?? 0
            return l == r ? str(lhs, "id") < str(rhs, "id") : l > r
        }
        let subjects = Set(current.map { str($0, "subject_id") })
        var conflicts: [[String: Any]] = []
        for subject in subjects.sorted() {
            let actions = Set(current.filter { str($0, "subject_id") == subject }.flatMap { strings($0, "action_ids") })
            if !actions.intersection(["ACTION_COOL", "ACTION_COOL_URGENT"]).isEmpty && actions.contains("ACTION_WARM") {
                conflicts.append(["subject_id": subject, "code": "COOL_WARM_CONFLICT"])
                questions.append((subject == "self" ? "본인" : "동행") + ": 더위와 추위에 관한 보고가 함께 있어요. 지금 상태를 다시 알려주세요.")
            }
        }
        var candidates: [[String: Any]] = []
        func add(_ aid: String, priority: Int, subject: String? = nil, eligible: Bool = true) throws {
            guard !candidates.contains(where: { str($0, "id") == aid }), let action = try knowledge.row("action", aid) else { return }
            candidates.append(["id": aid, "priority": priority, "subject_id": (subject as Any?) ?? NSNull(),
                               "state_id": NSNull(), "eligible": eligible, "text": str(action, "text"), "source_refs": strings(action, "source_refs")])
        }
        for policy in current {
            for (index, aid) in strings(policy, "action_ids").enumerated() {
                try add(aid, priority: (policy["priority"] as? Int ?? 0)-index, subject: str(policy, "subject_id"))
            }
            if policy["immediate_help"] as? Bool == true {
                // Call availability is UNKNOWN, not inferred from data-network status.
                try add("ACTION_TRY_CONTACT", priority: (policy["priority"] as? Int ?? 0)+1, subject: str(policy, "subject_id"))
            }
        }
        if let battery = state.batteryPercent, battery <= 20 { try add("ACTION_SAVE_POWER", priority: 32) }
        if current.contains(where: { str($0, "id") == "STATE_LOST" || $0["immediate_help"] as? Bool == true }) { try add("ACTION_LOCATION_SHARE", priority: 40) }
        for aid in ["ACTION_MAINTAIN", "ACTION_REST", "ACTION_CHECK_MAP"] { try add(aid, priority: 0, eligible: false) }
        let movementBlocked = current.contains { ($0["priority"] as? Int ?? 0) >= 30 && !["STATE_FOOD_LOW", "STATE_WATER_LOW", "STATE_RETURN_TIME", "STATE_BATTERY_LOW", "STATE_DATA_OFFLINE"].contains(str($0, "id")) }
        for index in candidates.indices {
            let aid = str(candidates[index], "id")
            let sameSubject = Set(current.filter { str($0, "subject_id") == str(candidates[index], "subject_id") }.map { str($0, "id") })
            let unsafe: Set<String> = ["STATE_UNRESPONSIVE", "STATE_ARREST", "STATE_CHOKING_SEVERE", "STATE_CHOKING_UNRESPONSIVE", "STATE_HYPOGLYCEMIA_SEVERE", "STATE_SEIZURE"]
            if (movementBlocked && ["ACTION_MAINTAIN", "ACTION_SLOW", "ACTION_FOOTING"].contains(aid)) ||
                (aid == "ACTION_HYPOGLYCEMIA_ALERT" && !sameSubject.intersection(unsafe).isEmpty) ||
                (aid == "ACTION_CHOKING_MILD" && !sameSubject.intersection(["STATE_CHOKING_SEVERE", "STATE_CHOKING_UNRESPONSIVE"]).isEmpty) {
                candidates[index]["eligible"] = false
            }
        }
        var eligible = candidates.filter { $0["eligible"] as? Bool == true }.sorted {
            let l = $0["priority"] as? Int ?? 0, r = $1["priority"] as? Int ?? 0
            return l == r ? str($0, "id") < str($1, "id") : l > r
        }
        if !conflicts.isEmpty {
            eligible = eligible.filter { ["ACTION_CONTACT", "ACTION_TRY_CONTACT", "ACTION_NO_CALL", "ACTION_LOCATION_SHARE", "ACTION_CLOSURE_STOP"].contains(str($0, "id")) }
        }
        let actionIDs = eligible.map { str($0, "id") }
        let primary = actionIDs.first ?? "NONE", secondary = Array(actionIDs.dropFirst().prefix(3))
        var movement = current.first.map { str($0, "movement_policy") } ?? "ASSESS_BEFORE_CONTINUING"
        let closureReported = current.contains { str($0, "id") == "STATE_CLOSURE" }
        if closureReported { movement = "DO_NOT_ENTER" }
        else if !conflicts.isEmpty { movement = "HOLD_VERIFY_LOCATION" }
        else if current.contains(where: { str($0, "movement_policy") == "PROTECT_NO_FORCED_WALK" }) { movement = "PROTECT_NO_FORCED_WALK" }
        let priority = !conflicts.isEmpty ? "CLARIFY" : current.contains { $0["immediate_help"] as? Bool == true } ? "EMERGENCY" : current.contains { ($0["priority"] as? Int ?? 0) >= 60 } ? "STOP_ASSESS" : current.contains { ($0["priority"] as? Int ?? 0) >= 40 } ? "ROUTE_CHECK" : "ROUTINE"
        var care: [[String: Any]] = []
        let conflictSubjects = Set(conflicts.map { str($0, "subject_id") })
        for policy in current {
            let subject = str(policy, "subject_id")
            for pid in strings(policy, "protocol_ids") {
                try addCare(pid, subject: subject, activation: conflictSubjects.contains(subject) ? "CONFLICT_REQUIRES_CLARIFICATION" : "CURRENT_REPORT", database: db, cards: &care)
            }
        }
        var careIndex = 0
        while careIndex < care.count {
            let card = care[careIndex], bundle = card["bundle"] as! [String: Any]
            for pid in strings(bundle, "dependency_protocol_ids") {
                try addCare(pid, subject: str(card, "subject_id"), activation: conflictSubjects.contains(str(card, "subject_id")) ? "CONFLICT_REQUIRES_CLARIFICATION" : "CONDITIONAL_REFERENCE", database: db, cards: &care)
            }
            careIndex += 1
            guard care.count <= 24 else { throw QwenError.promptTooLong }
        }
        for index in care.indices {
            let subject = str(care[index], "subject_id"), pid = str(care[index]["bundle"] as! [String: Any], "id")
            let ids = Set(current.filter { str($0, "subject_id") == subject }.map { str($0, "id") })
            if !ids.intersection(["STATE_UNRESPONSIVE", "STATE_ARREST", "STATE_CHOKING_SEVERE", "STATE_CHOKING_UNRESPONSIVE", "STATE_HYPOGLYCEMIA_SEVERE", "STATE_SEIZURE"]).isEmpty && ["PROTOCOL_HYPOGLYCEMIA_ALERT", "PROTOCOL_HYPOGLYCEMIA_SUSPECTED"].contains(pid) { care[index]["activation"] = "BLOCKED_ORAL_UNSAFE" }
            if !ids.intersection(["STATE_CHOKING_SEVERE", "STATE_CHOKING_UNRESPONSIVE"]).isEmpty && pid == "PROTOCOL_CHOKING_MILD" { care[index]["activation"] = "SUPERSEDED_BY_SEVERE_REPORT" }
        }
        care.sort { str($0, "key") < str($1, "key") }
        // Reuse source-bound static fact and sensor handling; all non-fact kinds are allowed here.
        let factual = try GanwolV7.factualSelection(a, state: state)
        var facts = factual.facts
        var unavailable = factual.unavailable
        let queries = strings(a, "query_ids")
        let ganwolScope = state.trailName?.contains("신불") != true
        if ganwolScope, let sample = state.sensor, sample.horizontalAccuracy <= 30,
           queries.contains(where: { $0 == "route.current_place" || $0.hasPrefix("poi.") }) {
            guard let url = Bundle.module.url(forResource: "location_pack", withExtension: "json", subdirectory: "Resources/GanwolRAG"),
                  let pack = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any] else { throw QwenError.modelMissing }
            let anchors = pack["anchors"] as? [[String: Any]] ?? []
            let nearby = anchors.compactMap { anchor -> (Double, [String: Any])? in
                guard let lat = anchor["latitude"] as? Double, let lon = anchor["longitude"] as? Double else { return nil }
                let distance = Geometry.distance(sample.coordinate, Coordinate(latitude: lat, longitude: lon))
                return distance <= 5000 ? (distance, anchor) : nil
            }.sorted { $0.0 < $1.0 }
            if let nearest = nearby.first {
                detail.append(.init(title: "지도상 참고 지명", text: "지도상 가까운 지명은 \(str(nearest.1, "name"))이며 직선거리 약 \(Int(nearest.0.rounded()))m입니다. 도보 거리·안전한 복귀 경로·현재 통행 허가를 뜻하지 않습니다.\n\(str(nearest.1, "source_url"))\n\(str(pack, "attribution")) · \(str(pack, "license"))"))
            }
        }
        var operationalQueries = Set(queries)
        let stateIDs = Set(current.map { str($0, "id") })
        if stateIDs.contains("STATE_WATER_LOW") { operationalQueries.insert("poi.water") }
        if !stateIDs.intersection(["STATE_COLD_SHIVER", "STATE_COLD_CONFUSED", "STATE_THUNDER", "STATE_HOT_DIZZY", "STATE_HOT_CONFUSED"]).isEmpty { operationalQueries.insert("poi.shelter") }
        if current.contains(where: { $0["immediate_help"] as? Bool == true }) { operationalQueries.insert("poi.sign") }
        if queries.contains(where: { $0.hasPrefix("route.") }) { operationalQueries.insert("conditions.closure") }
        let boundary = ["BOUNDARY", "OUT_OF_SCOPE"].contains(kind)
        if boundary { facts = []; unavailable = queries }
        let operational = try db.rows("operational_fact").filter { row in
            ganwolScope && !boundary && !operationalQueries.intersection(strings(row, "query_ids")).isEmpty
        }.compactMap { row -> [String: Any]? in
            var card = row
            let today = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: state.timestamp)).prefix(10)
            if let published = row["source_published_at"] as? String, String(today) < published { return nil }
            card["current_availability"] = "UNKNOWN"; card["navigation_authorized"] = false; card["freshness"] = "REFERENCE_ONLY"
            if let from = row["valid_from"] as? String, let until = row["valid_until"] as? String {
                let active = from <= String(today) && String(today) <= until
                card["designation_temporal_status"] = active ? "IN_EFFECT_AT_REQUEST_TIME" : "OUTSIDE_PUBLISHED_PERIOD"
                if !active { card["text"] = "[현재 요청 시각은 고시 적용 기간 밖입니다.] " + str(row, "text") }
            }
            // No feed for independently verified current facility observations is installed.
            // Preserve absence as UNKNOWN rather than infer OPEN from hours.
            return card
        }
        let medical = try db.rows("medical_triage")
        for rule in medical {
            for subject in Set(allFindings.map { str($0, "subject_id") }).sorted() {
                let matching = allFindings.filter { str($0, "subject_id") == subject && strings(rule, "state_ids").contains(str($0, "state_id")) && str($0, "temporality") == "CURRENT" && str($0, "assertion") != "ABSENT" }
                if matching.isEmpty { continue }
                let incomplete = matching.allSatisfy { str($0, "assertion") == "UNKNOWN" } || matching.contains { strings(rule, "information_incomplete_states").contains(str($0, "state_id")) }
                if incomplete { questions += strings(rule, "assessment_questions").map { (subject == "self" ? "본인: " : "동행: ") + $0 } }
                let title = ["TRIAGE_CHOKING": "기도 막힘 보고 확인", "TRIAGE_HYPOGLYCEMIA": "저혈당 보고 확인", "TRIAGE_BURN": "화상 보고 확인"][str(rule, "id")] ?? "보고 상태 확인"
                detail.append(.init(title: title, text: "진단이 확정된 상태는 아닙니다.\n" + strings(rule, "assessment_questions").joined(separator: "\n") + "\n" + strings(rule, "source_urls").joined(separator: "\n")))
            }
        }
        // All retrieved source cards remain available in details without deleting conditions.
        for card in care {
            let bundle = card["bundle"] as! [String: Any], activation = str(card, "activation")
            let who = str(card, "subject_id") == "self" ? "본인" : "동행"
            if ["BLOCKED_ORAL_UNSAFE", "SUPERSEDED_BY_SEVERE_REPORT", "CONFLICT_REQUIRES_CLARIFICATION"].contains(activation) {
                let reason = ["BLOCKED_ORAL_UNSAFE": "의식·삼킴 관련 위험 보고와 충돌해 경구 절차를 차단했습니다.", "SUPERSEDED_BY_SEVERE_REPORT": "더 심한 상태 보고가 있어 이 절차를 대체했습니다.", "CONFLICT_REQUIRES_CLARIFICATION": "서로 상충하는 상태가 보고되어 먼저 확인해야 합니다."][activation] ?? ""
                detail.append(.init(title: who + " · " + str(bundle, "title"), text: "현재 조건에서는 이 절차를 활성화하지 않았습니다. 상태 확인이 필요합니다.\n" + reason))
                continue
            }
            var sections = [activation == "CONDITIONAL_REFERENCE" ? "조건이 실제로 확인될 때만 적용하는 참고 절차입니다." : "현재 보고에 연결된 참고 절차입니다."]
            sections += strings(bundle, "mandatory_steps")
            sections += (bundle["conditional_steps"] as? [[String: Any]] ?? []).map { "조건: " + str($0, "when") + " → " + str($0, "instruction") }
            sections += strings(bundle, "cautions").map { "주의: " + $0 }
            sections += [str(bundle, "escalation"), "자료 확인일: " + str(bundle, "checked_at")]
            sections += strings(bundle, "source_urls")
            detail.append(.init(title: who + " · " + str(bundle, "title"), text: sections.filter { !$0.isEmpty }.joined(separator: "\n")))
        }
        for op in operational {
            detail.append(.init(title: "간월산 운영 참고 자료", text: str(op, "text") + "\n현재 이용 가능 여부: 미확인\n자료 확인일: " + str(op, "checked_at") + "\n" + strings(op, "source_urls").joined(separator: "\n")))
        }
        var sourceIDs = Set(facts.flatMap { strings($0, "source_refs") } + current.flatMap { strings($0, "source_refs") })
        sourceIDs.formUnion(eligible.flatMap { strings($0, "source_refs") })
        for sid in sourceIDs.sorted() {
            if let source = try db.row("ganwol_source", sid) ?? knowledge.row("source", sid) ?? db.row("source", sid) {
                detail.append(.init(title: "출처 · " + sid, text: [str(source, "organization"), str(source, "title"), str(source, "url"), str(source, "review_status")].filter { !$0.isEmpty }.joined(separator: "\n")))
            }
        }
        let selectedActions = Array(eligible.prefix(4))
        for action in selectedActions {
            let prefix = str(action, "subject_id") == "companion_1" ? "동행: " : ""
            textSentences.append(prefix + str(action, "text"))
        }
        if !boundary {
            if current.isEmpty && questions.isEmpty { textSentences += factual.sentences }
            else { textSentences += facts.compactMap { $0["text"] as? String }.prefix(2) }
        } else {
            textSentences.append("현재 데이터팩 범위에서 이 요청에 대한 안내를 제공할 수 없어요.")
        }
        textSentences += operational.prefix(2).map { str($0, "text") }
        for query in queries.filter({ $0.hasPrefix("app.") }) { textSentences.append("앱 제어 요청(\(query))은 접수했지만 실제 동작을 실행하지 않았어요.") }
        if kind == "CLARIFY" && questions.isEmpty { questions.append(clarifications["dialogue.referent"]!) }
        questions = unique(questions)
        textSentences += questions
        if textSentences.isEmpty { textSentences.append("현재 입력에서 확인할 수 있는 내용을 알려주세요.") }
        if !care.isEmpty { textSentences.append("관련 절차의 조건·주의·출처는 아래 상세 안내에서 확인해주세요.") }
        if !current.isEmpty || !care.isEmpty {
            detail.append(.init(title: "자료 안내", text: "출처가 기록된 연구용 초안으로, 의료 검토와 실제 산행 환경의 검증을 완료하지 않았습니다. 진단·안전성을 보장하지 않으며 자동 구조 신고나 전화를 실행하지 않습니다.", isFootnote: true))
        }
        if (state.question?.contains("심박") == true || state.question?.lowercased().contains("bpm") == true), state.heartRateReference != nil {
            detail.append(.init(title: "심박수 참고 기준", text: "American Heart Association의 일반적 연령 추정치(220−나이, 50~85%)입니다. 개인별 최대심박수·약물·건강 상태에 따라 달라질 수 있으며 안전·위험 판정이나 진단을 뜻하지 않습니다.\n" + HeartRateReference.sourceURL, isFootnote: true))
        }
        let templateMap = ["GUIDE": "REPLY_GUIDANCE", "FACT": "REPLY_FACTS", "SOCIAL": "REPLY_GREETING", "SCENERY": "REPLY_SCENERY", "ACK": "REPLY_ACK", "SUPPORT": "REPLY_SUPPORT", "CLARIFY": "REPLY_CLARIFY", "CONTROL": "REPLY_CONTROL", "OUT_OF_SCOPE": "REPLY_OUT_OF_SCOPE", "BOUNDARY": "REPLY_BOUNDARY"]
        let template = templateMap[kind] ?? "REPLY_UNAVAILABLE"
        let plan: [String: Any] = ["priority": priority, "primary_action_id": primary, "secondary_action_ids": secondary, "movement_policy": movement]
        let expected: [String: Any] = ["decision": conflicts.isEmpty ? "USE_RETRIEVAL" : "CLARIFY_CONFLICT", "bundle_ids": conflicts.isEmpty ? bundles.map { str($0, "id") } : [],
            "fact_ids": facts.map { str($0, "id") }, "reply_template_id": template, "priority": priority,
            "primary_action_id": primary, "secondary_action_ids": secondary, "movement_policy": movement,
            "care_bundle_ids": care.map { str($0, "key") }, "reference_fact_ids": operational.map { str($0, "id") }]
        let summaryCare = care.map { c -> [String: Any] in
            let bundle = c["bundle"] as! [String: Any]
            return ["key": c["key"]!, "subject_id": c["subject_id"]!, "activation": c["activation"]!, "title": bundle["title"]!, "source_ids": strings(bundle, "source_ids"), "content_sha256": bundle["content_sha256"] ?? ""]
        }
        var factsPayload: [String: Any] = ["interpretation": a, "facts": facts, "conflicts": conflicts, "retrieved_bundles": bundles,
            "reply_candidate": template, "unavailable_queries": unavailable, "location_context": NSNull(),
            "care_context": summaryCare, "operational_context": operational,
            "action_context": ["current_states": current, "candidates": candidates,
                "movement_blocks_progress": movementBlocked, "closure_closed": closureReported, "unavailable_queries": unavailable]]
        if let heart = GanwolV7.heartRateContext(state) { factsPayload["heart_rate_context"] = heart }
        if let pace = state.pace?.fresh(at: state.timestamp) { factsPayload["pace_context"] = GanwolV7.paceContext(pace) }
        var properties: [String: Any] = [:]
        for (key, value) in expected {
            if let values = value as? [String] {
                let candidatesForKey = key == "secondary_action_ids" ? candidates.map { str($0, "id") } : values
                properties[key] = arraySchema(candidatesForKey, maximum: key == "secondary_action_ids" ? 3 : 32)
            } else { properties[key] = ["enum": key == "primary_action_id" ? ["NONE"] + candidates.map { str($0, "id") } : [value]] }
        }
        let schema: [String: Any] = ["type": "object", "additionalProperties": false, "properties": properties, "required": properties.keys.sorted()]
        let stage = GanwolV7.Stage(prompt: try GanwolV7.prompt(system: String(decoding: GanwolV7.data("b-system.txt"), as: UTF8.self), payload: factsPayload), schema: schema)
        let full = unique(textSentences.filter { !$0.isEmpty }).joined(separator: "\n")
        if full.count > 1400 { detail.insert(.init(title: "전체 안내", text: full), at: 0) }
        let summary = full.count > 1400 ? "확인한 내용이 길어 전체 안내에 표시했어요. 아래 상세 안내를 펼쳐 확인해주세요." : full
        return Prepared(stage: stage, expected: expected, output: Output(text: summary, details: detail, questions: questions, plan: plan, reports: reports))
    }
    static func addCare(_ id: String, subject: String, activation: String, database: GanwolDatabase, cards: inout [[String: Any]]) throws {
        let key = subject + "::" + id
        guard !cards.contains(where: { str($0, "key") == key }) else { return }
        guard let bundle = try database.row("first_aid_bundle", id) else { throw QwenError.invalidStructuredOutput }
        cards.append(["key": key, "subject_id": subject, "activation": activation, "bundle": bundle])
    }
    static func payload(_ prompt: String) throws -> [String: Any] {
        guard let start = prompt.range(of: "<|im_start|>user\n"), let end = prompt.range(of: "<|im_end|>", range: start.upperBound..<prompt.endIndex) else { throw QwenError.invalidStructuredOutput }
        return try JSONSerialization.jsonObject(with: Data(prompt[start.upperBound..<end.lowerBound].utf8)) as! [String: Any]
    }
}
