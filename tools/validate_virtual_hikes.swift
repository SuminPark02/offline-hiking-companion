import Foundation

// Compile with the app's actual Models.swift and Navigation.swift (see dataset README).
struct ReplayFrame: Decodable {
    var offsetSeconds: Int
    var eventTime: Double
    var sensor: SensorSample?
    var heartRate: Double?
    var heartRateTimestamp: Double?
    var batteryPercent: Int
    var helpRequested: Bool
}
struct Replay: Decodable {
    var id: String
    var frames: [ReplayFrame]
}
struct Row: Codable {
    var offsetSeconds: Int
    var eventTime: Double
    var navigation: NavigationState
    var sensor: SensorSample?
    var heartRate: Double?
    var steps: Int?
    var batteryPercent: Int
    var helpRequested: Bool
}

@main
struct ValidateVirtualHikes {
    static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let decoder = JSONDecoder(), encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let trail = try decoder.decode(Trail.self, from: Data(contentsOf: root.appendingPathComponent("route/trail.json")))
        try trail.validate()
        let generated = root.appendingPathComponent("navigation-reference", isDirectory: true)
        try FileManager.default.createDirectory(at: generated, withIntermediateDirectories: true)
        var states: [String: [Row]] = [:]
        for file in try FileManager.default.contentsOfDirectory(at: root.appendingPathComponent("scenarios"), includingPropertiesForKeys: nil).sorted(by: { $0.path < $1.path }) where file.pathExtension == "json" {
            let scenario = try decoder.decode(Replay.self, from: Data(contentsOf: file))
            var engine = NavigationEngine()
            var last: SensorSample?
            var rows: [Row] = []
            for frame in scenario.frames {
                let navigation: NavigationState
                if let sample = frame.sensor {
                    navigation = engine.update(trail: trail, sample: sample, now: frame.eventTime)
                    last = sample
                } else if let sample = last {
                    // Same stale-location behavior as an app watchdog. Do not manufacture a fix.
                    navigation = engine.update(trail: trail, sample: sample, now: frame.eventTime)
                } else {
                    navigation = engine.begin(trail: trail, sample: nil, now: frame.eventTime)
                }
                let freshHR = frame.heartRateTimestamp.flatMap { time -> Double? in
                    (-5...30).contains(frame.eventTime - time) ? frame.heartRate : nil
                }
                rows.append(Row(offsetSeconds: frame.offsetSeconds, eventTime: frame.eventTime,
                    navigation: navigation, sensor: frame.sensor, heartRate: freshHR,
                    steps: frame.sensor?.steps, batteryPercent: frame.batteryPercent, helpRequested: frame.helpRequested))
            }
            states[scenario.id] = rows
            try encoder.encode(rows).write(to: generated.appendingPathComponent(scenario.id + ".json"))
        }
        let qaURL = root.appendingPathComponent("qa/questions_10.json")
        var qa = try JSONSerialization.jsonObject(with: Data(contentsOf: qaURL)) as! [String: Any]
        var cases = qa["cases"] as! [[String: Any]]
        for i in cases.indices {
            let sid = cases[i]["scenarioID"] as! String
            let offset = cases[i]["offsetSeconds"] as! Int
            let row = states[sid]!.first { $0.offsetSeconds == offset }!
            let expected = cases[i]["expectedNavigationStatus"] as! String
            guard row.navigation.status == expected else {
                throw NSError(domain: "VirtualHikeValidation", code: 1, userInfo: [NSLocalizedDescriptionKey: "\(cases[i]["id"]!): expected \(expected), got \(row.navigation.status)"])
            }
            cases[i]["navigationReference"] = try JSONSerialization.jsonObject(with: encoder.encode(row.navigation))
            cases[i]["navigationReferenceMethod"] = "Actual app NavigationEngine, sequential replay with synthetic eventTime"
            var context: [String: Any] = ["schemaVersion": 1, "question": cases[i]["question"]!, "trailName": trail.name,
                "navigation": cases[i]["navigationReference"]!, "timestamp": row.eventTime,
                "batteryPercent": row.batteryPercent, "helpRequested": row.helpRequested]
            if let sensor = row.sensor { context["sensor"] = try JSONSerialization.jsonObject(with: encoder.encode(sensor)) }
            if let heartRate = row.heartRate { context["heartRate"] = heartRate }
            if let steps = row.steps { context["steps"] = steps }
            cases[i]["questionContext"] = context
        }
        qa["cases"] = cases
        qa["navigationValidationPassed"] = true
        try JSONSerialization.data(withJSONObject: qa, options: [.prettyPrinted, .sortedKeys]).write(to: qaURL)
        print("Validated 8 sequential scenarios and 10 navigation expectations using actual NavigationEngine. No LLM calls.")
    }
}
