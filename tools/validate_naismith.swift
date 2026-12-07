import Foundation
import HikingCore

// Compile with native/iOS/Naismith.swift and the built HikingCore module/object.
@main
struct ValidateNaismith {
    @MainActor
    static func main() throws {
        func sample(_ time: Double, meters: Double, altitude: Double? = nil, relative: Double? = nil,
                    accuracy: Double = 5, vertical: Double? = nil) -> SensorSample {
            SensorSample(timestamp: time, coordinate: Coordinate(latitude: 35.5 + meters / 111_195,
                longitude: 129, elevation: altitude), horizontalAccuracy: accuracy, verticalAccuracy: vertical,
                relativeAltitude: relative)
        }
        let service = Naismith()
        try service.startSession()
        let memory = service.memoryURL!
        defer { service.reset() }
        for t in stride(from: 0.0, through: 30, by: 5) {
            _ = try service.update(sample(t, meters: t * 1.25), now: t)
        }
        let normal = service.latestSnapshot!
        precondition(normal.pace == .normal && abs(normal.speedKmh - 4.5) < 0.01)
        precondition(normal.elevationChangeMeters == nil && normal.elevationSource == "UNAVAILABLE")
        let savedText = try String(contentsOf: memory, encoding: .utf8)
        precondition(savedText.contains("pace_status: NORMAL"))
        service.reset()
        precondition(!FileManager.default.fileExists(atPath: memory.path))
        print("PASS 30-second window, missing elevation, Markdown write, discard cleanup")

        try service.startSession()
        _ = try service.update(sample(0, meters: 0), now: 0)
        _ = try service.update(sample(5, meters: 6), now: 5)
        _ = try service.update(sample(30, meters: 35), now: 30)
        precondition(service.latestSnapshot == nil)
        for t in stride(from: 35.0, through: 60, by: 5) {
            _ = try service.update(sample(t, meters: 35 + (t - 30) * 1.25), now: t)
        }
        precondition(service.latestSnapshot?.elapsedSeconds == 30)
        print("PASS GPS outage starts a fresh window")

        try service.startSession()
        _ = try service.update(sample(0, meters: 0), now: 0)
        _ = try service.update(sample(5, meters: 200), now: 5)
        precondition(service.latestSnapshot == nil)
        for t in stride(from: 10.0, through: 35, by: 5) {
            _ = try service.update(sample(t, meters: 200 + t - 5), now: t)
        }
        precondition((service.latestSnapshot?.distanceMeters ?? 999) < 31)
        print("PASS impossible GPS jump is excluded")

        try service.startSession()
        _ = try service.update(sample(0, meters: 0, altitude: 100, relative: 0, vertical: 5), now: 0)
        for t in stride(from: 5.0, through: 90, by: 5) {
            _ = try service.update(sample(t, meters: t, altitude: 100 - t / 10,
                relative: -t / 10, vertical: 5), now: t)
        }
        let descent = service.latestSnapshot!
        precondition(descent.consecutiveDescents == 3 && descent.langmuirApplied)
        precondition(descent.elevationSource == "BAROMETER")
        precondition(descent.correctedTimeSeconds < descent.baseTimeSeconds)
        print("PASS three descent windows, barometer priority, Langmuir correction")

        try service.startSession()
        let stale = try service.update(sample(0, meters: 0), now: 30)
        let inaccurate = try service.update(sample(0, meters: 0, accuracy: 50), now: 0)
        precondition(stale == nil && inaccurate == nil)
        precondition(service.latestSnapshot == nil)
        print("PASS stale and inaccurate samples rejected")

        // Accelerated GPS samples must be paced against virtual elapsed time, not wall time.
        try service.startSession(virtual: true)
        for wall in 0...6 {
            let virtualTime = Double(wall) * 5
            _ = try service.update(sample(virtualTime, meters: virtualTime * 1.2), now: virtualTime)
        }
        precondition(abs(service.latestSnapshot!.speedKmh - 4.32) < 0.01)
        let virtualText = try String(contentsOf: service.memoryURL!, encoding: .utf8)
        precondition(virtualText.contains("VIRTUAL_FIXTURE") && virtualText.contains("VIRTUAL_ELAPSED_TIME"))
        print("PASS 5x replay clock and explicit synthetic memory label")
    }
}
