import Foundation
import HikingCore

/// App-owned transactional session. Rejected/cancelled requests never change accepted reports.
struct GanwolSession {
    var reports: [[String: Any]] = []
    var history: [[String: Any]] = []
    var snapshots: [[String: Any]] = []
    var dialogue: [[String: Any]] = []
    var lastTime: Double?

    func context(at timestamp: Double) throws -> [String: Any] {
        if let lastTime, timestamp < lastTime { throw QwenError.invalidStructuredOutput }
        let evidenceRefs = Set(reports.compactMap { ($0["finding"] as? [String: Any])?["source_ref"] as? String })
        let recent = history.filter { h in
            let age = timestamp - (h["epoch"] as? Double ?? 0)
            return evidenceRefs.contains(h["source_ref"] as? String ?? "") || (0...1200).contains(age)
        }
        let slots: [[String: Any]] = [20, 15, 10, 5].map { minutes in
            var slot: [String: Any] = ["minutes_ago": minutes, "range_minutes": [minutes-5, minutes], "status": "MISSING"]
            let matches = snapshots.filter { s in
                let age = timestamp - (s["epoch"] as? Double ?? 0)
                return age > Double((minutes-5)*60) && age <= Double(minutes*60)
            }.sorted { ($0["epoch"] as? Double ?? 0) < ($1["epoch"] as? Double ?? 0) }
            if var sample = matches.first {
                let epoch = sample.removeValue(forKey: "epoch") as? Double ?? timestamp
                slot.merge(sample) { _, value in value }; slot["status"] = "AVAILABLE"
                slot["age_minutes"] = (timestamp-epoch)/60
            }
            return slot
        }
        let recentDialogue = dialogue.filter { (0...1200).contains(timestamp - ($0["epoch"] as? Double ?? 0)) }.suffix(2)
        return ["active_reports": reports, "history": recent.map { h in h.filter { $0.key != "epoch" } },
                "state_history_20min": slots, "recent_assistant_questions": recentDialogue.map { d in
                    ["source_ref": d["assistant_ref"]!, "questions": d["questions"]!, "action_plan": d["action_plan"]!]
                }]
    }

    func transition(_ a: [String: Any], state: CompanionState) throws -> [[String: Any]] {
        let findings = a["findings"] as? [[String: Any]] ?? []
        let update = a["session_update"] as? [String: Any] ?? [:]
        let op = update["op"] as? String ?? ""
        let targets = Set(update["report_ids"] as? [String] ?? [])
        let oldIDs = Set(reports.compactMap { $0["report_id"] as? String })
        guard targets.isSubset(of: oldIDs) else { throw QwenError.invalidStructuredOutput }
        if ["CORRECT", "RESOLVE"].contains(op) {
            guard !targets.isEmpty, !findings.isEmpty else { throw QwenError.invalidStructuredOutput }
        } else if !targets.isEmpty { throw QwenError.invalidStructuredOutput }
        guard !(op == "KEEP" && !findings.isEmpty), !(op == "ADD" && findings.isEmpty) else { throw QwenError.invalidStructuredOutput }
        if op == "RESOLVE" && findings.contains(where: { $0["temporality"] as? String != "RECENT_RESOLVED" }) { throw QwenError.invalidStructuredOutput }
        var result = reports
        for target in reports where targets.contains(target["report_id"] as? String ?? "") {
            let old = target["finding"] as! [String: Any]
            let matches = findings.filter { $0["state_id"] as? String == old["state_id"] as? String && $0["subject_id"] as? String == old["subject_id"] as? String }
            // Reassignment needs explicit correction + reference to the original user's evidence.
            let reassigned = op == "CORRECT" && findings.contains {
                $0["state_id"] as? String == old["state_id"] as? String && ($0["context_refs"] as? [String] ?? []).contains(old["source_ref"] as? String ?? "")
            }
            let familyChange = op == "CORRECT" && findings.contains { f in
                let families = ["STATE_CHOKING_", "STATE_HYPOGLYCEMIA_"]
                return f["subject_id"] as? String == old["subject_id"] as? String &&
                    families.contains { (f["state_id"] as? String ?? "").hasPrefix($0) && (old["state_id"] as? String ?? "").hasPrefix($0) } &&
                    (f["context_refs"] as? [String] ?? []).contains(old["source_ref"] as? String ?? "")
            }
            guard !matches.isEmpty || reassigned || familyChange else { throw QwenError.invalidStructuredOutput }
        }
        result.removeAll { targets.contains($0["report_id"] as? String ?? "") }
        var keys: Set<String> = []
        let context = try context(at: state.timestamp)
        let prior = context["history"] as! [[String: Any]]
        let evidence = Dictionary(uniqueKeysWithValues: prior.filter { $0["kind"] as? String != "DELIVERED_ADVICE" }.map { ($0["source_ref"] as! String, ($0["data"] as? [String: Any])?["text"] as? String ?? "") })
        for finding in findings {
            let sid = finding["state_id"] as! String, subject = finding["subject_id"] as! String
            let assertion = finding["assertion"] as! String, temporal = finding["temporality"] as! String
            let source = finding["source_ref"] as! String, text = finding["evidence_text"] as! String
            let origin = source == "U1" ? state.question ?? "" : evidence[source] ?? ""
            guard !text.isEmpty, origin.contains(text) else { throw QwenError.invalidStructuredOutput }
            let key = [sid, subject, assertion, temporal].joined(separator: "|")
            guard keys.insert(key).inserted else { throw QwenError.invalidStructuredOutput }
            // Current assertions require current evidence; old reports cannot resurrect themselves.
            if source != "U1", temporal == "CURRENT", assertion == "PRESENT" { throw QwenError.invalidStructuredOutput }
            let anchors = ["STATE_CHEST": ["가슴", "흉", "심장", "chest"], "STATE_BREATHING": ["숨", "호흡", "breath"],
                           "STATE_UNRESPONSIVE": ["반응", "의식", "기절", "대답", "답"], "STATE_ARREST": ["숨", "호흡", "반응", "심정지"]]
            if assertion == "PRESENT", temporal == "CURRENT", let words = anchors[sid], !words.contains(where: text.lowercased().contains) { throw QwenError.invalidStructuredOutput }
            result.removeAll { row in
                let f = row["finding"] as! [String: Any]
                return f["subject_id"] as? String == subject && f["state_id"] as? String == sid &&
                    (f["temporality"] as? String == temporal || (temporal == "CURRENT" && f["temporality"] as? String == "RECENT_RESOLVED"))
            }
            result.append(["report_id": "REP_" + UUID().uuidString, "finding": finding])
        }
        // Keep unresolved evidence. Refuse a context overflow rather than silently dropping reports.
        guard result.count <= 24 else { throw QwenError.promptTooLong }
        return result
    }

    mutating func commit(reports next: [[String: Any]], state: CompanionState, text: String, questions: [String], plan: [String: Any]) {
        let stamp = ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: state.timestamp))
        let userRef = "TURN_" + UUID().uuidString, assistantRef = "ADVICE_" + UUID().uuidString
        reports = next.map { row in
            var r = row, f = row["finding"] as! [String: Any]
            if f["source_ref"] as? String == "U1" { f["source_ref"] = userRef }
            r["finding"] = f; return r
        }
        history += [["source_ref": userRef, "timestamp": stamp, "epoch": state.timestamp, "kind": "USER_RESPONSE", "data": ["text": state.question ?? ""]],
                    ["source_ref": assistantRef, "timestamp": stamp, "epoch": state.timestamp, "kind": "DELIVERED_ADVICE", "data": ["text": String(text.prefix(360)), "questions": questions]]]
        let refs = Set(reports.compactMap { ($0["finding"] as? [String: Any])?["source_ref"] as? String })
        history = history.filter { refs.contains($0["source_ref"] as? String ?? "") || state.timestamp - ($0["epoch"] as? Double ?? 0) <= 1200 }
        dialogue.append(["epoch": state.timestamp, "assistant_ref": assistantRef, "questions": questions, "action_plan": plan])
        dialogue = Array(dialogue.filter { state.timestamp - ($0["epoch"] as? Double ?? 0) <= 1200 }.suffix(4))
        capture(state)
        lastTime = state.timestamp
    }
    mutating func capture(_ state: CompanionState) {
        if let lastTime, state.timestamp < lastTime { return }
        snapshots.removeAll { state.timestamp - ($0["epoch"] as? Double ?? 0) > 1200 || $0["epoch"] as? Double == state.timestamp }
        var snapshot: [String: Any] = ["epoch": state.timestamp,
            "timestamp": ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: state.timestamp)),
            "states": reports.map { $0["finding"]! }, "battery_percent": (state.batteryPercent as Any?) ?? NSNull(),
            "sensor": ["heart_rate_bpm": (state.heartRate as Any?) ?? NSNull(), "phase": "UNKNOWN", "pace_status": "UNKNOWN"],
            "location": NSNull(), "state_basis": "LAST_ACCEPTED_USER_REPORT_NOT_RECONFIRMED_BY_TICK"]
        if let heart = GanwolV7.heartRateContext(state) { snapshot["heart_rate_context"] = heart }
        if let pace = state.pace?.fresh(at: state.timestamp) {
            var sensor = snapshot["sensor"] as! [String: Any]
            sensor["phase"] = pace.phase.rawValue; sensor["pace_status"] = pace.status.rawValue
            sensor["walking_speed_kmh"] = pace.walkingSpeedKmh
            snapshot["sensor"] = sensor
            snapshot["pace_context"] = GanwolV7.paceContext(pace)
        }
        if let sensor = state.sensor {
            snapshot["location"] = ["latitude": sensor.coordinate.latitude, "longitude": sensor.coordinate.longitude,
                "observed_at": ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: sensor.timestamp)),
                "fix_status": sensor.horizontalAccuracy <= 30 ? "FRESH" : "UNKNOWN"]
        }
        snapshots.append(snapshot)
    }
}
