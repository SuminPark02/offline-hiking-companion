import Foundation

public struct TrailSegment: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var groupID: String
    public var name: String
    public var part: Int
    public var partCount: Int
    public var difficulty: String
    public var points: [Coordinate]
    public var lengthMeters: Double {
        zip(points, points.dropFirst()).reduce(0) { $0 + Geometry.distance($1.0, $1.1) }
    }
    public var displayName: String { name + " · " + groupID + (partCount > 1 ? " · 구간 \(part)/\(partCount)" : "") }
}
public struct TrailPOI: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var kind: String
    public var name: String
    public var coordinate: Coordinate
}
public struct TrailGroup: Codable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var distanceMeters: Double?
    public var difficulty: String
    public var uphillMinutes: Double?
    public var downhillMinutes: Double?
    public var sourceDate: String
}
public struct TrailDataset: Codable, Sendable {
    public var schemaVersion: Int
    public var id: String
    public var title: String
    public var source: String
    public var sourceDate: String
    public var segments: [TrailSegment]
    public var groups: [TrailGroup]?
    public var pointsOfInterest: [TrailPOI]
    public func trail(for segment: TrailSegment, reversed: Bool = false) throws -> Trail {
        guard segments.contains(where: { $0.id == segment.id }) else { throw HikingError.invalidTrail }
        let trail = Trail(id: segment.id + (reversed ? "-reverse" : ""),
                          name: title + " · " + segment.displayName + (reversed ? " · 역방향" : ""),
                          source: source + " · 자료 기준 " + sourceDate + " · 현장 검증 전",
                          points: reversed ? Array(segment.points.reversed()) : segment.points)
        try trail.validate(); return trail
    }
    public func validate() throws {
        guard schemaVersion == 1, !id.isEmpty, !sourceDate.isEmpty, !segments.isEmpty,
              Set(segments.map(\.id)).count == segments.count,
              Set(pointsOfInterest.map(\.id)).count == pointsOfInterest.count,
              pointsOfInterest.allSatisfy({ $0.coordinate.isValid }) else { throw HikingError.invalidTrail }
        if let groups {
            guard Set(groups.map(\.id)).count == groups.count,
                  groups.allSatisfy({ !$0.id.isEmpty && !$0.sourceDate.isEmpty && [$0.distanceMeters,$0.uphillMinutes,$0.downhillMinutes].compactMap { $0 }.allSatisfy { $0.isFinite && $0 >= 0 } }),
                  segments.allSatisfy({ part in groups.contains { $0.id == part.groupID } }) else { throw HikingError.invalidTrail }
        }
        for segment in segments {
            guard segment.part > 0, segment.part <= segment.partCount else { throw HikingError.invalidTrail }
            _ = try trail(for: segment)
        }
    }
}
public enum BundledTrailData {
    public static func ganwolsan() throws -> TrailDataset { try load("ganwolsan") }
    public static func sinbulsan() throws -> TrailDataset { try load("sinbulsan") }
    private static func load(_ name: String) throws -> TrailDataset {
        guard let url = Bundle.module.url(forResource: name, withExtension: "json") else { throw HikingError.noTrack }
        let dataset = try JSONDecoder().decode(TrailDataset.self, from: Data(contentsOf: url))
        try dataset.validate(); return dataset
    }
}
