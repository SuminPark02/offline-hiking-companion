import Foundation
import HikingCore

/// Narrow evidence-scoped normalization from the reference conversation layer.
/// It does not infer diagnoses; unclear pronouns/polarity are clarified or rejected.
enum GanwolInterpretation {
    static let aliases = ["STATE_ANKLE": "발목", "STATE_KNEE": "무릎", "STATE_WATER_LOW": "식수|물\\s*(?:부족|이|은|을|한|거의|충분|없|좀)",
        "STATE_BREATHING": "호흡|숨", "STATE_CHEST": "가슴|흉통", "STATE_BATTERY_LOW": "배터리", "STATE_LOST": "길을?\\s*잃|길\\s*잃",
        "STATE_CHOKING_MILD": "목에?\\s*(?:걸|막)|기도|음식", "STATE_CHOKING_UNCERTAIN": "목에?\\s*(?:걸|막)|기도|음식",
        "STATE_HYPOGLYCEMIA_SUSPECTED": "저혈당", "STATE_HYPOGLYCEMIA_ALERT": "저혈당"]
    static func matches(_ pattern: String, _ text: String) -> Bool { text.range(of: pattern, options: .regularExpression) != nil }
    static func subject(_ text: String) -> String {
        let regex = try! NSRegularExpression(pattern: "친구|동행|같이\\s*온\\s*사람|나는|내가|내\\s|본인|나의")
        let hits = regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
        guard let last = hits.last, let range = Range(last.range, in: text) else { return "self" }
        return matches("친구|동행|같이", String(text[range])) ? "companion_1" : "self"
    }
    static func clause(_ text: String, state: String) -> String {
        guard let pattern = aliases[state], let range = text.range(of: pattern, options: .regularExpression) else { return text }
        // Stop at punctuation or a new subject/topic. Do not propagate a later negation backwards.
        var end = text.endIndex
        for regex in ["[.!?;]", "친구|동행|나는|내가|본인"] + aliases.filter { $0.key != state && $0.value != pattern }.map(\.value) {
            if let next = text.range(of: regex, options: .regularExpression, range: range.upperBound..<text.endIndex), next.lowerBound < end { end = next.lowerBound }
        }
        let prefix = String(text[..<range.lowerBound])
        let boundaries = try! NSRegularExpression(pattern: "[.!?;]|고\\s+|지만\\s*|그런데\\s*|근데\\s*|[,;]\\s*")
        let hits = boundaries.matches(in: prefix, range: NSRange(prefix.startIndex..<prefix.endIndex, in: prefix))
        let start = hits.last.flatMap { Range($0.range, in: text)?.upperBound } ?? text.startIndex
        return String(text[start..<end])
    }
    static func repair(_ original: [String: Any], state: CompanionState, session: GanwolSession) throws -> [String: Any] {
        var a = original
        let text = state.question ?? ""
        var findings = a["findings"] as? [[String: Any]] ?? []
        var targets = Set((a["session_update"] as? [String: Any])?["report_ids"] as? [String] ?? [])
        let hypothetical = "만약|(?:다치|접질리|아프|막히|걸리)면|가정하면"
        let past = "작년|예전|과거|어제|지난\\s*(?:주|달|해)"
        let negative = "안\\s*(?:아프|아파|아픈|아픔)|아프지\\s*않|통증[이가은는도\\s]*(?:없|사라)|증상[이가은는도\\s]*없"
        let resolved = "해결(?:됐|되었)|(?:통증|증상|상태)[^.!?]{0,16}(?:없어졌|사라졌|끝났)|다\\s*나았|물\\s*(?:이|은)?\\s*충분"
        let notResolved = "해결(?:되지|된\\s*건)\\s*않|해결\\s*안|안\\s*해결|끝나지\\s*않|아직\\s*아프|아직\\s*아파"
        for i in findings.indices where findings[i]["source_ref"] as? String == "U1" {
            let sid = GanwolRAG.str(findings[i], "state_id")
            guard let pattern = aliases[sid] else { continue }
            let scope = clause(text, state: sid)
            guard matches(pattern, scope) else { continue }
            findings[i]["evidence_text"] = text
            findings[i]["subject_id"] = subject(scope)
            if matches(hypothetical, scope) { findings[i]["temporality"] = "HYPOTHETICAL" }
            else if matches(past, scope) && !matches("지금|현재|이제|방금", scope) { findings[i]["temporality"] = "PAST_REMOTE" }
            if matches(negative, scope) && !matches(notResolved, scope) { findings[i]["assertion"] = "ABSENT" }
            if sid == "STATE_CHOKING_MILD", !matches("말|기침|호흡|숨|의사표현|목소리", scope) { findings[i]["state_id"] = "STATE_CHOKING_UNCERTAIN" }
            if sid == "STATE_HYPOGLYCEMIA_ALERT", !(matches("의식.*(?:명료|또렷)|정신.*(?:명료|또렷)", scope) && matches("삼킬\\s*수\\s*있|삼킴.*가능", scope)) {
                findings[i]["state_id"] = "STATE_HYPOGLYCEMIA_SUSPECTED"
            }
        }
        for report in session.reports {
            let old = report["finding"] as! [String: Any], sid = GanwolRAG.str(old, "state_id")
            guard GanwolRAG.str(old, "temporality") == "CURRENT", GanwolRAG.str(old, "assertion") == "PRESENT", let alias = aliases[sid], matches(alias, text) else { continue }
            let scope = clause(text, state: sid)
            if subject(scope) == GanwolRAG.str(old, "subject_id"), !matches(hypothetical, scope),
               !(matches(past, scope) && !matches("지금|현재|이제|방금", scope)),
               (matches(resolved, scope) || matches(negative, scope)), !matches(notResolved, scope) {
                findings.removeAll { GanwolRAG.str($0, "state_id") == sid && GanwolRAG.str($0, "subject_id") == GanwolRAG.str(old, "subject_id") }
                findings.append(["state_id": sid, "subject_id": old["subject_id"]!, "assertion": "PRESENT", "temporality": "RECENT_RESOLVED", "source_ref": "U1", "evidence_text": text, "context_refs": [old["source_ref"]!]])
                targets.insert(report["report_id"] as! String)
            }
        }
        if matches("이제\\s*(?:괜찮|좋아)|다\\s*괜찮", text), findings.isEmpty, !session.reports.isEmpty {
            a["clarification_slots"] = ["dialogue.status_check"]; a["response_kind"] = "CLARIFY"
        }
        let families: [Set<String>] = [Set(["MILD", "SEVERE", "UNCERTAIN", "UNRESPONSIVE"].map { "STATE_CHOKING_" + $0 }), Set(["SUSPECTED", "ALERT", "SEVERE"].map { "STATE_HYPOGLYCEMIA_" + $0 })]
        for i in findings.indices where GanwolRAG.str(findings[i], "assertion") == "PRESENT" && GanwolRAG.str(findings[i], "temporality") == "CURRENT" {
            for family in families where family.contains(GanwolRAG.str(findings[i], "state_id")) {
                for report in session.reports {
                    let old = report["finding"] as! [String: Any]
                    if family.contains(GanwolRAG.str(old, "state_id")), GanwolRAG.str(old, "state_id") != GanwolRAG.str(findings[i], "state_id"),
                       GanwolRAG.str(old, "subject_id") == GanwolRAG.str(findings[i], "subject_id"), GanwolRAG.str(old, "temporality") == "CURRENT" {
                        targets.insert(report["report_id"] as! String)
                        findings[i]["context_refs"] = GanwolRAG.unique(GanwolRAG.strings(findings[i], "context_refs") + [GanwolRAG.str(old, "source_ref")])
                    }
                }
            }
        }
        if findings.allSatisfy({ ["HYPOTHETICAL", "PAST_REMOTE"].contains(GanwolRAG.str($0, "temporality")) }) { targets = [] }
        let op = !targets.isEmpty && !findings.isEmpty ? (findings.allSatisfy { GanwolRAG.str($0, "temporality") == "RECENT_RESOLVED" } ? "RESOLVE" : "CORRECT") : findings.isEmpty ? "KEEP" : "ADD"
        a["findings"] = findings; a["session_update"] = ["op": op, "report_ids": targets.sorted()]
        return a
    }
}
