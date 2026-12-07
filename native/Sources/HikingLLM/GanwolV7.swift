import Foundation
import HikingCore

/// The trained model emits IDs, not user-facing prose. Only verified local facts are rendered.
/// Source data is retrieved from bundled SQLite, with conditions and source cards preserved.
public enum GanwolV7 {
    private static let manifest = try? resource("model-manifest.json")
    public static let modelID = manifest?["id"] as? String ?? "unknown"
    public static let modelName = manifest?["label"] as? String ?? "간월산 v7"
    public static let modelFile = modelID + ".gguf"
    public static let modelBytes = manifest?["bytes"] as? Int
    public static let validationMethod = "ganwol-v7-native-sqlite-rag-v2"
    public static var modelSHA256: String {
        manifest?["sha256"] as? String ?? "unknown"
    }
    static func data(_ name: String) throws -> Data {
        guard let url = Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Resources") else { throw QwenError.modelMissing }
        return try Data(contentsOf: url)
    }
    static func resource(_ name: String) throws -> [String: Any] {
        guard let value = try JSONSerialization.jsonObject(with: data(name)) as? [String: Any] else { throw QwenError.invalidStructuredOutput }
        return value
    }
    static func json(_ value: Any) throws -> String {
        String(decoding: try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .fragmentsAllowed, .withoutEscapingSlashes]), as: UTF8.self)
    }
    static func prompt(system: String, payload: Any) throws -> String {
        let content = try json(payload).replacingOccurrences(of: "<|", with: "＜|")
        return "<|im_start|>system\n\(system)<|im_end|>\n<|im_start|>user\n\(content)<|im_end|>\n<|im_start|>assistant\n"
    }
    struct Stage {
        let prompt: String
        let schema: [String: Any]
    }
    static func stageA(_ state: CompanionState, session: GanwolSession = GanwolSession()) throws -> Stage {
        let question = state.question ?? "현재 상태를 알려줘"
        guard question.count <= 320 else { throw QwenError.questionTooLong }
        var payload = try resource("a-payload.json")
        let timestamp = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: state.timestamp))
        payload["reference_time"] = timestamp
        payload["user_text"] = ["source_ref": "U1", "text": question, "entered_at": timestamp]
        var observations = payload["observations"] as! [String: Any]
        var sensor = observations["sensor_state"] as! [String: Any]
        sensor["heart_rate_bpm"] = (state.heartRate as Any?) ?? NSNull()
        sensor["observed_at"] = state.heartRate == nil ? NSNull() : timestamp as Any
        sensor["quality"] = state.heartRate == nil && state.pace == nil ? "UNAVAILABLE" : "VALID"
        if let pace = state.pace?.fresh(at: state.timestamp) {
            sensor["pace_status"] = pace.status.rawValue
            sensor["phase"] = pace.phase.rawValue
            sensor["walking_speed_kmh"] = pace.walkingSpeedKmh
            sensor["pace_policy_version"] = pace.policyVersion
            if state.heartRate == nil {
                sensor["observed_at"] = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: pace.observedAt))
            }
            payload["pace_context"] = paceContext(pace)
        }
        if let heart = heartRateContext(state) { payload["heart_rate_context"] = heart }
        observations["sensor_state"] = sensor
        var location = observations["location"] as! [String: Any]
        if let s = state.sensor {
            location["latitude"] = s.coordinate.latitude; location["longitude"] = s.coordinate.longitude
            location["accuracy_m"] = s.horizontalAccuracy
            location["observed_at"] = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: s.timestamp))
            location["fix_status"] = s.horizontalAccuracy <= 30 ? "FRESH" : "UNKNOWN"
        }
        // The app's trail geometry has not been reconciled with the training pack's edge IDs.
        location["map_match"] = "UNKNOWN"; location["matched_edge_id"] = NSNull()
        observations["location"] = location
        var trip = observations["trip"] as! [String: Any]
        trip["mountain_id"] = state.trailName?.contains("간월") == true ? "ganwol" as Any : NSNull()
        observations["trip"] = trip
        var resources = observations["resources"] as! [String: Any]
        resources["battery_percent"] = (state.batteryPercent as Any?) ?? NSNull()
        observations["resources"] = resources
        payload["observations"] = observations
        let sessionContext = try session.context(at: state.timestamp)
        payload.merge(sessionContext) { _, value in value }
        var schema = try resource("a-schema.json")
        var properties = schema["properties"] as! [String: Any]
        var findings = properties["findings"] as! [String: Any]
        var item = findings["items"] as! [String: Any]
        var fields = item["properties"] as! [String: Any]
        let history = sessionContext["history"] as! [[String: Any]]
        let userHistory = history.filter { $0["kind"] as? String != "DELIVERED_ADVICE" }
        let evidence = [question] + userHistory.compactMap { ($0["data"] as? [String: Any])?["text"] as? String }
        fields["evidence_text"] = ["type": "string", "enum": GanwolRAG.unique(evidence.flatMap { evidenceCandidates($0) })]
        fields["source_ref"] = ["enum": ["U1"] + userHistory.compactMap { $0["source_ref"] as? String }]
        fields["context_refs"] = GanwolRAG.arraySchema(history.compactMap { $0["source_ref"] as? String }, maximum: 12)
        var update = properties["session_update"] as! [String: Any]
        var updateFields = update["properties"] as! [String: Any]
        updateFields["report_ids"] = GanwolRAG.arraySchema(session.reports.compactMap { $0["report_id"] as? String }, maximum: 6)
        update["properties"] = updateFields; properties["session_update"] = update
        item["properties"] = fields; findings["items"] = item
        properties["findings"] = findings; schema["properties"] = properties
        return Stage(prompt: try prompt(system: String(decoding: data("a-system.txt"), as: UTF8.self), payload: payload), schema: schema)
    }
    static func heartRateContext(_ state: CompanionState) -> [String: Any]? {
        guard let source = state.heartRateSource else { return nil }
        var context: [String: Any] = ["data_source": source.rawValue, "value_available": state.heartRate != nil,
            "source_name": source.displayName, "age_reference": NSNull()]
        if source == .physionetReplay {
            context["input_kind"] = "RECORDED_REPLAY"
            context["subject_id"] = "S01"; context["protocol"] = "AEROBIC_STATIONARY_CYCLING"
            context["replay_elapsed_seconds"] = (state.heartRateReplayOffsetSeconds as Any?) ?? NSNull()
            context["paired_with_route_measurement"] = false
        } else { context["input_kind"] = source == .appleWatch ? "LIVE_SENSOR" : "SYNTHETIC_FIXTURE" }
        if let reference = state.heartRateReference {
            context["age_reference"] = ["age_years": reference.ageYears, "age_basis": reference.ageBasis.rawValue,
                "estimated_maximum_bpm": reference.estimatedMaximumBPM, "target_lower_bpm": reference.lowerTargetBPM,
                "target_upper_bpm": reference.upperTargetBPM, "percent_of_estimated_maximum": reference.percentOfEstimatedMaximum,
                "zone": reference.zone.rawValue, "policy_version": "aha-220-minus-age-v1", "source_url": HeartRateReference.sourceURL,
                "meaning": "GENERAL_EXERCISE_REFERENCE_NOT_MEDICAL_OR_SAFETY_JUDGMENT"]
        }
        return context
    }
    static func paceContext(_ pace: PaceObservation) -> [String: Any] {
        ["observed_at": ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: pace.observedAt)),
         "window_seconds": pace.windowSeconds, "walking_speed_kmh": pace.walkingSpeedKmh,
         "equivalent_speed_kmh": pace.equivalentSpeedKmh, "pace_status": pace.status.rawValue,
         "phase": pace.phase.rawValue, "elevation_change_m": (pace.elevationChangeMeters as Any?) ?? NSNull(),
         "elevation_source": pace.elevationSource, "langmuir_applied": pace.langmuirApplied,
         "policy_version": pace.policyVersion, "data_source": pace.isVirtual ? "VIRTUAL_FIXTURE" : "DEVICE_SENSORS"]
    }
    static func evidenceCandidates(_ text: String) -> [String] {
        var result: Set<String> = [text]
        let re = try! NSRegularExpression(pattern: #"[^.!?\n;]+[.!?;]?"#)
        let matches = re.matches(in: text, range: NSRange(text.startIndex..., in: text))
        for i in matches.indices {
            for j in i..<min(i + 4, matches.count) {
                let span = NSRange(location: matches[i].range.location, length: NSMaxRange(matches[j].range) - matches[i].range.location)
                if let range = Range(span, in: text) {
                    let fragment = text[range].trimmingCharacters(in: .whitespacesAndNewlines)
                    if !fragment.isEmpty { result.insert(fragment) }
                }
            }
        }
        return result.sorted { $0.count == $1.count ? $0 < $1 : $0.count < $1.count }
    }
    struct Selection {
        let stage: Stage
        let expected: [String: Any]
        let sentences: [String]
        var facts: [[String: Any]] = []
        var unavailable: [String] = []
    }
    static func factualSelection(_ a: [String: Any], state: CompanionState) throws -> Selection {
        guard let kind = a["response_kind"] as? String,
              let queries = a["query_ids"] as? [String] else { throw QwenError.invalidStructuredOutput }
        var facts: [[String: Any]] = []
        var sentences: [String] = []
        var unavailable: [String] = []
        let rows = try GanwolDatabase("runtime").rows("ganwol_fact").map { body -> [String: Any] in
            ["query_id": body["query_id"]!, "review_due": body["review_due"] ?? "", "body": body]
        }
        let today = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: state.timestamp)).prefix(10)
        let question = state.question ?? ""
        let asksCurrentElevation = !question.contains("간월산") && !question.contains("정상") && (question.contains("고도") || question.contains("높이") || question.contains("해발"))
        for query in queries {
            if query == "mountain.elevation" && asksCurrentElevation { continue }
            if query == "route.remaining_distance", let distance = state.navigation.remainingMeters,
               distance.isFinite, distance >= 0, state.situation == .navigating || state.situation == .arrived {
                let text = "선택한 구간 끝까지 약 \(Int(distance.rounded()))m 남았어요. 정상까지의 거리나 현재 통행 가능 여부를 뜻하지 않아요."
                facts.append(["id": "APP_remaining_distance", "query_id": query, "text": text,
                              "value": distance, "unit": "m", "source_refs": ["APP_NAVIGATION"],
                              "status": "INPUT_OBSERVATION", "current_navigation_verified": false])
                sentences.append(text)
            } else if query == "session.battery", let battery = state.batteryPercent {
                let text = "iPhone 배터리는 \(battery)%예요."
                facts.append(["id": "OBS_session.battery", "query_id": query, "value": battery, "unit": "%",
                              "source_refs": ["RES1"], "status": "INPUT_OBSERVATION", "current_navigation_verified": false])
                sentences.append(text)
            } else if let row = rows.first(where: { $0["query_id"] as? String == query }),
                      let due = row["review_due"] as? String, String(today) <= due,
                      let body = row["body"] as? [String: Any], let text = body["text"] as? String,
                      // Static Ganwol records must never be presented as another mountain's facts.
                      state.trailName?.contains("신불") != true {
                facts.append(body); sentences.append(text)
            } else {
                unavailable.append(query)
            }
        }
        // Sensor questions are outside the learned query taxonomy: retain measured values separately.
        let q = state.question ?? ""
        if asksCurrentElevation {
            if let value = state.sensor?.coordinate.elevation {
                sentences.insert("iPhone GPS로 측정한 현재 고도는 약 \(Int(value.rounded()))m예요.", at: 0)
            } else { sentences.insert("현재 고도를 확인할 최신 GPS 측정값이 없어요.", at: 0) }
        }
        if q.contains("심박") || q.lowercased().contains("bpm") {
            let origin = state.heartRateSource?.displayName ?? "최신"
            sentences.append(state.heartRate.map { "\(origin) 심박수는 \(Int($0.rounded()))bpm이에요." } ?? "최신 심박수 측정값이 없어요.")
            if let reference = state.heartRateReference {
                sentences.append(String(format: "%d세 기준 추정 최대심박수는 %.0fbpm, 50~85%% 참고 범위는 %.0f~%.0fbpm이에요. 현재 약 %.1f%%로 %@예요.", reference.ageYears,
                    reference.estimatedMaximumBPM, reference.lowerTargetBPM.rounded(), reference.upperTargetBPM.rounded(),
                    reference.percentOfEstimatedMaximum, reference.zone.displayName))
            } else if state.heartRate != nil { sentences.append("나이 정보가 없어 연령별 참고 구간은 계산하지 않았어요.") }
        }
        if q.contains("걸음") || q.contains("몇 보") {
            sentences.append(state.steps.map { "현재 화면 기준 걸음 수는 \($0)걸음이에요." } ?? "걸음 수 측정값이 없어요.")
        }
        if q.contains("페이스") || q.contains("속도") || q.contains("빠르게") || q.contains("느리게") {
            if let pace = state.pace?.fresh(at: state.timestamp) {
                let label = pace.status == .slow ? "느림" : pace.status == .fast ? "빠름" : "보통"
                let text = String(format: "%@최근 %.0f초 구간의 이동 속도는 %.2fkm/h, 보정 등가 속도는 %.2fkm/h로 페이스는 ‘%@’예요. 도착 예정 시간을 계산한 값은 아니에요.",
                    pace.isVirtual ? "가상 데이터 기준 " : "", pace.windowSeconds, pace.walkingSpeedKmh, pace.equivalentSpeedKmh, label)
                facts.append(["id": "APP_recent_pace", "query_id": "APP_PACE_OBSERVATION", "text": text,
                    "value": pace.walkingSpeedKmh, "unit": "km/h", "source_refs": ["APP_NAISMITH"],
                    "status": "INPUT_OBSERVATION", "current_navigation_verified": false])
                sentences.append(text)
            } else { sentences.append("최신 30초 구간 페이스가 아직 없어요. 정확한 GPS로 산행 중 관측이 필요해요.") }
        }
        if !unavailable.isEmpty { sentences.append("질문 중 일부는 확인 가능한 오프라인 자료나 관측값이 없어 답을 확정할 수 없어요.") }
        if sentences.isEmpty { sentences = [kind == "ACK" ? "알겠어요. 산행 중 궁금한 점이 있으면 물어보세요." : "간월산 자료와 현재 센서 정보를 물어보세요."] }
        let template = facts.isEmpty ? "REPLY_SOCIAL" : "REPLY_FACTS"
        let ids = facts.compactMap { $0["id"] as? String }
        let expected: [String: Any] = ["bundle_ids": [String](), "care_bundle_ids": [String](),
            "decision": "USE_RETRIEVAL", "fact_ids": ids, "movement_policy": "ASSESS_BEFORE_CONTINUING",
            "primary_action_id": "NONE", "priority": "ROUTINE", "reference_fact_ids": [String](),
            "reply_template_id": template, "secondary_action_ids": [String]()]
        let payload: [String: Any] = ["interpretation": a, "facts": facts, "conflicts": [Any](),
            "retrieved_bundles": [Any](), "reply_candidate": template, "unavailable_queries": unavailable,
            "location_context": NSNull(), "care_context": [Any](), "operational_context": [Any](),
            "action_context": ["candidates": [Any](), "current_states": [Any](),
                               "movement_blocks_progress": false, "closure_closed": false, "unavailable_queries": unavailable]]
        var schema = try resource("b-schema.json")
        var props = schema["properties"] as! [String: Any]
        props["fact_ids"] = ["type": "array", "items": ids.isEmpty ? ["type": "string"] : ["enum": ids], "maxItems": ids.count, "uniqueItems": true]
        props["reply_template_id"] = ["enum": [template]]
        schema["properties"] = props
        return Selection(stage: Stage(prompt: try prompt(system: String(decoding: data("b-system.txt"), as: UTF8.self), payload: payload), schema: schema), expected: expected, sentences: sentences, facts: facts, unavailable: unavailable)
    }
    static func selection(_ a: [String: Any], state: CompanionState) throws -> Selection {
        let full = try GanwolRAG.prepare(a, state: state, session: GanwolSession())
        return Selection(stage: full.stage, expected: full.expected, sentences: [full.output.text])
    }
    static func render(_ b: [String: Any], selection: Selection) throws -> String {
        guard NSDictionary(dictionary: b).isEqual(to: selection.expected) else { throw QwenError.invalidStructuredOutput }
        let text = selection.sentences.joined(separator: " ")
        guard !text.isEmpty, text.count <= 1500 else { throw QwenError.invalidStructuredOutput }
        return text
    }
}

/// Small closed-schema compiler. It accepts only the object/enum/array subset used by A/B.
/// Keys are sorted exactly like the training targets. Semantic checks still run after decoding.
enum GanwolGrammar {
    static func make(_ schema: [String: Any]) throws -> String {
        var rules: [String] = [#"ws ::= [ \t\n\r]*"#]
        var serial = 0
        func quoted(_ value: String) throws -> String { try GanwolV7.json(value) }
        func build(_ s: [String: Any]) throws -> String {
            serial += 1; let name = "r\(serial)"
            let expression: String
            if let values = s["enum"] as? [Any], !values.isEmpty {
                expression = try values.map { try quoted(GanwolV7.json($0)) }.joined(separator: " | ")
            } else if s["type"] as? String == "object", let props = s["properties"] as? [String: [String: Any]] {
                let fields = try props.keys.sorted().map { key in
                    try quoted(GanwolV7.json(key)) + " ws \":\" ws " + build(props[key]!) + " ws"
                }
                expression = "\"{\" ws " + fields.joined(separator: " \",\" ws ") + " \"}\""
            } else if s["type"] as? String == "array" {
                let maxCount = s["maxItems"] as? Int ?? 0
                let minCount = s["minItems"] as? Int ?? 0
                if maxCount == 0 { expression = "\"[\" ws \"]\"" }
                else {
                    guard maxCount <= 32, minCount <= maxCount, let item = s["items"] as? [String: Any] else { throw QwenError.invalidStructuredOutput }
                    let child = try build(item)
                    let choices = (max(1, minCount)...maxCount).map { count in
                        Array(repeating: child + " ws", count: count).joined(separator: " \",\" ws ")
                    }.joined(separator: " | ")
                    expression = "\"[\" ws (" + choices + ")" + (minCount == 0 ? "?" : "") + " \"]\""
                }
            } else { throw QwenError.invalidStructuredOutput }
            rules.append(name + " ::= " + expression)
            return name
        }
        let top = try build(schema)
        rules.append("root ::= " + top + " ws")
        return rules.joined(separator: "\n")
    }
    static func validate(_ value: Any, schema: [String: Any]) throws {
        if let choices = schema["enum"] as? [Any] {
            let rendered = try GanwolV7.json(value)
            guard try choices.contains(where: { try GanwolV7.json($0) == rendered }) else { throw QwenError.invalidStructuredOutput }
        } else if schema["type"] as? String == "object", let props = schema["properties"] as? [String: [String: Any]] {
            guard let object = value as? [String: Any], Set(object.keys) == Set(props.keys) else { throw QwenError.invalidStructuredOutput }
            for (key, s) in props { try validate(object[key]!, schema: s) }
        } else if schema["type"] as? String == "array" {
            guard let items = value as? [Any], items.count <= (schema["maxItems"] as? Int ?? 0),
                  items.count >= (schema["minItems"] as? Int ?? 0) else { throw QwenError.invalidStructuredOutput }
            if !items.isEmpty {
                guard let s = schema["items"] as? [String: Any] else { throw QwenError.invalidStructuredOutput }
                for item in items { try validate(item, schema: s) }
            }
            if schema["uniqueItems"] as? Bool == true {
                let strings = try items.map { try GanwolV7.json($0) }
                guard Set(strings).count == strings.count else { throw QwenError.invalidStructuredOutput }
            }
        } else { throw QwenError.invalidStructuredOutput }
    }
}
