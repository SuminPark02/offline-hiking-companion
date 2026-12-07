
//
//  Naismith.swift
//  OfflineHiking
//

import Foundation
import HikingCore

// MARK: - Pace Classification

enum HikingPace: String, Codable {
    case slow = "SLOW"
    case normal = "NORMAL"
    case fast = "FAST"
}

// MARK: - Pace Snapshot

struct NaismithSnapshot: Codable {

    let timestamp: Double
    let elapsedSeconds: Double

    let distanceMeters: Double

    let elevationChangeMeters: Double?
    let elevationSource: String
    let slopeDegrees: Double?

    let speedKmh: Double
    let speedChangeKmh: Double?

    let consecutiveDescents: Int
    let langmuirApplied: Bool

    let baseTimeSeconds: Double
    let correctedTimeSeconds: Double

    let equivalentSpeedKmh: Double

    let pace: HikingPace

    // MARK: Markdown Conversion

    var markdown: String {

        let date = Date(
            timeIntervalSince1970: timestamp
        )

        let timestampString =
            ISO8601DateFormatter().string(from: date)

        func number(_ value: Double?) -> String {
            guard let value, value.isFinite else {
                return "N/A"
            }

            return String(
                format: "%.2f",
                locale: Locale(identifier: "en_US_POSIX"),
                value
            )
        }

        return """
        ## Pace Record

        - timestamp: \(timestampString)
        - elapsed_time_s: \(number(elapsedSeconds))
        - distance_m: \(number(distanceMeters))
        - elevation_change_m: \(number(elevationChangeMeters))
        - elevation_source: \(elevationSource)
        - slope_degrees: \(number(slopeDegrees))
        - speed_kmh: \(number(speedKmh))
        - speed_change_kmh: \(number(speedChangeKmh))
        - consecutive_descents: \(consecutiveDescents)
        - langmuir_applied: \(langmuirApplied)
        - base_time_s: \(number(baseTimeSeconds))
        - corrected_time_s: \(number(correctedTimeSeconds))
        - equivalent_speed_kmh: \(number(equivalentSpeedKmh))
        - pace_status: \(pace.rawValue)

        ---

        """ + "\n"
    }
}

// MARK: - Naismith Pace Service

@MainActor
final class Naismith {

    // MARK: Configuration

    private let recordInterval: Double = 30

    private let samplingInterval: Double = 5

    private let maximumSampleGap: Double = 20

    private let maximumGPSAccuracy: Double = 20

    private let minimumDescentMeters: Double = 2

    private let requiredDescentCount: Int = 3

    // MARK: Internal State

    private var windowStart: SensorSample?

    private var previousSample: SensorSample?

    private var accumulatedDistance: Double = 0

    private var previousSpeed: Double?

    private var consecutiveDescents: Int = 0

    private(set) var latestSnapshot: NaismithSnapshot?

    private(set) var memoryURL: URL?

    // MARK: Session Management

    func startSession(virtual: Bool = false) throws {

        reset()

        let folder = FileManager.default
            .temporaryDirectory
            .appendingPathComponent(
                "HikingPaceMemory",
                isDirectory: true
            )

        try FileManager.default.createDirectory(
            at: folder,
            withIntermediateDirectories: true
        )

        let file = folder.appendingPathComponent(
            "pace_\(UUID().uuidString).md"
        )

        let header = """
        # Hiking Pace Memory

        - data_source: \(virtual ? "VIRTUAL_FIXTURE" : "REAL_SENSORS")
        - time_basis: \(virtual ? "VIRTUAL_ELAPSED_TIME" : "SENSOR_TIMESTAMP")
        - record_interval_s: 30
        - slow_threshold_kmh: 4
        - fast_threshold_kmh: 6
        - descent_confirmation_count: 3

        ---

        """ + "\n"

        try Data(header.utf8).write(
            to: file,
            options: [
                .atomic,
                .completeFileProtectionUntilFirstUserAuthentication
            ]
        )

        memoryURL = file
    }

    func reset() {

        if let memoryURL {
            try? FileManager.default.removeItem(
                at: memoryURL
            )
        }

        memoryURL = nil
        windowStart = nil
        previousSample = nil
        previousSpeed = nil
        accumulatedDistance = 0
        consecutiveDescents = 0
        latestSnapshot = nil
    }

    // MARK: Sensor Update

    @discardableResult
    func update(
        _ sample: SensorSample,
        now: Double = Date().timeIntervalSince1970
    ) throws -> NaismithSnapshot? {

        // Reject inaccurate or stale GPS samples.

        guard sample.coordinate.isValid,
              sample.timestamp.isFinite,
              sample.horizontalAccuracy.isFinite,
              (0...maximumGPSAccuracy)
                .contains(sample.horizontalAccuracy),
              (-5...15).contains(
                now - sample.timestamp
              )
        else {
            return nil
        }

        // Initialize the first observation.

        guard let previous = previousSample,
              let start = windowStart
        else {
            beginWindow(with: sample)
            return nil
        }

        let sampleDelta =
            sample.timestamp - previous.timestamp

        guard sampleDelta > 0 else {
            return nil
        }

        // Limit GPS processing to one sample per 5 seconds.

        guard sampleDelta >= samplingInterval else {
            return nil
        }

        // Do not connect observations across GPS outages.

        if sampleDelta > maximumSampleGap {

            consecutiveDescents = 0
            previousSpeed = nil
            latestSnapshot = nil

            beginWindow(with: sample)

            return nil
        }

        // Horizontal distance from existing HikingCore.

        let distance = Geometry.distance(
            previous.coordinate,
            sample.coordinate
        )

        guard distance.isFinite,
              distance >= 0
        else {
            return nil
        }

        // Reject clearly implausible hiking GPS jumps.
        // 5 m/s = 18 km/h.

        if distance / sampleDelta > 5.0 {

            consecutiveDescents = 0
            previousSpeed = nil
            latestSnapshot = nil

            beginWindow(with: sample)

            return nil
        }

        accumulatedDistance += distance

        previousSample = sample

        let elapsed =
            sample.timestamp - start.timestamp

        // Generate one memory record per observation window.

        guard elapsed >= recordInterval else {
            return nil
        }

        let speed =
            accumulatedDistance / elapsed * 3.6

        let speedChange = previousSpeed.map {
            speed - $0
        }

        // MARK: Elevation Change

        let elevation = calculateElevationChange(
            from: start,
            to: sample
        )

        let deltaH = elevation.change

        // MARK: Descent Confirmation

        if let deltaH,
           deltaH <= -minimumDescentMeters,
           accumulatedDistance > 0 {

            consecutiveDescents += 1

        } else {

            consecutiveDescents = 0
        }

        // MARK: Slope Angle

        var slopeDegrees: Double?

        if let deltaH,
           accumulatedDistance > 0 {

            slopeDegrees =
                atan2(
                    abs(deltaH),
                    accumulatedDistance
                ) * 180.0 / Double.pi
        }

        // MARK: Langmuir Correction

        let baseTime =
            accumulatedDistance * 0.72

        var correctedTime = baseTime

        var langmuirApplied = false

        if consecutiveDescents >= requiredDescentCount,
           let deltaH,
           deltaH < 0,
           let slope = slopeDegrees {

            let descentMeters = abs(deltaH)

            // Gentle descent: 5 <= slope < 12 degrees
            // Subtract 10 minutes per 300m descent.

            if slope >= 5 && slope < 12 {

                correctedTime =
                    baseTime - 2.0 * descentMeters

                langmuirApplied = true
            }

            // Steep descent: slope >= 12 degrees
            // Add 10 minutes per 300m descent.

            else if slope >= 12 {

                correctedTime =
                    baseTime + 2.0 * descentMeters

                langmuirApplied = true
            }
        }

        correctedTime = max(0, correctedTime)

        // MARK: Equivalent Speed

        let equivalentSpeed: Double

        if langmuirApplied && baseTime > 0 {

            equivalentSpeed =
                speed * correctedTime / baseTime

        } else {

            equivalentSpeed = speed
        }

        // MARK: Pace Classification

        let pace = classify(equivalentSpeed)

        // MARK: Snapshot

        let snapshot = NaismithSnapshot(

            timestamp: sample.timestamp,

            elapsedSeconds: elapsed,

            distanceMeters: accumulatedDistance,

            elevationChangeMeters: deltaH,

            elevationSource: elevation.source,

            slopeDegrees: slopeDegrees,

            speedKmh: speed,

            speedChangeKmh: speedChange,

            consecutiveDescents: consecutiveDescents,

            langmuirApplied: langmuirApplied,

            baseTimeSeconds: baseTime,

            correctedTimeSeconds: correctedTime,

            equivalentSpeedKmh: equivalentSpeed,

            pace: pace
        )

        latestSnapshot = snapshot
        previousSpeed = speed

        // Start the next non-overlapping window.

        beginWindow(with: sample)

        // Append the new record to Markdown memory.

        try appendMemory(snapshot)

        return snapshot
    }

    // MARK: Window Initialization

    private func beginWindow(
        with sample: SensorSample
    ) {

        windowStart = sample
        previousSample = sample
        accumulatedDistance = 0
    }

    // MARK: Elevation Source Selection

    private func calculateElevationChange(
        from first: SensorSample,
        to last: SensorSample
    ) -> (change: Double?, source: String) {

        // Primary source: iPhone barometer.

        if let firstAltitude = first.relativeAltitude,
           let lastAltitude = last.relativeAltitude,
           firstAltitude.isFinite,
           lastAltitude.isFinite {

            return (
                lastAltitude - firstAltitude,
                "BAROMETER"
            )
        }

        // Fallback: GPS altitude with accuracy checks.

        if let firstAltitude = first.coordinate.elevation,
           let lastAltitude = last.coordinate.elevation,
           let firstAccuracy = first.verticalAccuracy,
           let lastAccuracy = last.verticalAccuracy,

           firstAltitude.isFinite,
           lastAltitude.isFinite,

           (0...10).contains(firstAccuracy),
           (0...10).contains(lastAccuracy) {

            return (
                lastAltitude - firstAltitude,
                "GPS"
            )
        }

        // Never substitute missing elevation with zero.

        return (nil, "UNAVAILABLE")
    }

    // MARK: Classification

    private func classify(
        _ speed: Double
    ) -> HikingPace {

        if speed <= 4.0 {
            return .slow

        } else if speed >= 6.0 {
            return .fast

        } else {
            return .normal
        }
    }

    // MARK: Markdown Memory

    private func appendMemory(
        _ snapshot: NaismithSnapshot
    ) throws {

        guard let memoryURL else {
            return
        }

        let handle = try FileHandle(
            forWritingTo: memoryURL
        )

        defer {
            try? handle.close()
        }

        try handle.seekToEnd()

        try handle.write(
            contentsOf: Data(snapshot.markdown.utf8)
        )
    }

    // Latest context for future LLM integration.

    var currentMemory: String? {
        latestSnapshot?.markdown
    }
}

