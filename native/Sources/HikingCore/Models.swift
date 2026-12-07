import Foundation

public struct Coordinate: Codable, Equatable, Sendable {
    public var latitude: Double
    public var longitude: Double
    public var elevation: Double?
    public init(latitude: Double, longitude: Double, elevation: Double? = nil) {
        self.latitude = latitude; self.longitude = longitude; self.elevation = elevation
    }
    public var isValid: Bool { latitude.isFinite && longitude.isFinite && abs(latitude) <= 90 && abs(longitude) <= 180 && (elevation?.isFinite ?? true) }
}
public struct Trail: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var source: String
    public var verifiedAt: String?
    public var points: [Coordinate]
    public init(id: String, name: String, source: String, verifiedAt: String? = nil, points: [Coordinate]) {
        self.id = id; self.name = name; self.source = source; self.verifiedAt = verifiedAt; self.points = points
    }
    public func validate() throws {
        guard !id.isEmpty, !name.isEmpty, !source.isEmpty, points.count >= 2, points.count <= 100_000, points.allSatisfy(\.isValid) else { throw HikingError.invalidTrail }
        guard zip(points, points.dropFirst()).contains(where: { Geometry.distance($0, $1) > 0.1 }) else { throw HikingError.invalidTrail }
    }
}
public enum HikingError: Error { case invalidTrail, noTrack, malformedGPX }
public struct SensorSample: Codable, Equatable, Sendable {
    public var timestamp: Double
    public var coordinate: Coordinate
    public var horizontalAccuracy: Double
    public var verticalAccuracy: Double?
    public var heartRate: Double?
    public var heartRateTimestamp: Double?
    public var steps: Int?
    public var relativeAltitude: Double?
    public init(timestamp: Double, coordinate: Coordinate, horizontalAccuracy: Double, verticalAccuracy: Double? = nil, heartRate: Double? = nil, heartRateTimestamp: Double? = nil, steps: Int? = nil, relativeAltitude: Double? = nil) {
        self.timestamp = timestamp; self.coordinate = coordinate; self.horizontalAccuracy = horizontalAccuracy
        self.verticalAccuracy = verticalAccuracy; self.heartRate = heartRate; self.heartRateTimestamp = heartRateTimestamp
        self.steps = steps; self.relativeAltitude = relativeAltitude
    }
}
public struct HikeRecord: Codable, Identifiable, Sendable {
    public var id: String
    public var trailID: String?
    public var startedAt: Double
    public var endedAt: Double?
    public var samples: [SensorSample]
    public init(id: String = UUID().uuidString, trailID: String?, startedAt: Double = Date().timeIntervalSince1970, endedAt: Double? = nil, samples: [SensorSample] = []) {
        self.id = id; self.trailID = trailID; self.startedAt = startedAt; self.endedAt = endedAt; self.samples = samples
    }
}
public struct TileManifest: Codable, Sendable {
    public struct Tile: Codable, Sendable {
        public var z: Int; public var x: Int; public var y: Int; public var sha256: String
    }
    public var id: String
    public var attribution: String
    public var title: String?
    public var minZoom: Int
    public var maxZoom: Int
    public var south: Double
    public var west: Double
    public var north: Double
    public var east: Double
    public var tiles: [Tile]
    public func contains(_ coordinate: Coordinate) -> Bool {
        coordinate.isValid && south.isFinite && north.isFinite && west.isFinite && east.isFinite
            && south <= north && west <= east
            && (south...north).contains(coordinate.latitude) && (west...east).contains(coordinate.longitude)
    }
}
