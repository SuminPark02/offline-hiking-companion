import Foundation
import HikingCore

final class LocalStore {
    let root: URL
    init() throws {
        root = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true).appendingPathComponent("Hiking", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        var url = root; var values = URLResourceValues(); values.isExcludedFromBackup = true; try url.setResourceValues(values)
        for folder in ["trails", "hikes", "maps", "synced"] { try FileManager.default.createDirectory(at: root.appendingPathComponent(folder), withIntermediateDirectories: true) }
    }
    func write<T: Encodable>(_ value: T, to url: URL) throws {
        let data = try JSONEncoder().encode(value)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
    func save(_ trail: Trail) throws { try trail.validate(); try write(trail, to: root.appendingPathComponent("trails/\(trail.id).json")) }
    func save(_ hike: HikeRecord) throws {
        // Snapshot first. Journal duplicates after a crash are filtered by timestamp on load.
        try write(hike, to: root.appendingPathComponent("hikes/\(hike.id).json"))
        let journal = root.appendingPathComponent("hikes/\(hike.id).samples.jsonl")
        if FileManager.default.fileExists(atPath: journal.path) { try FileManager.default.removeItem(at: journal) }
    }
    func append(_ sample: SensorSample, hikeID: String) throws {
        let journal = root.appendingPathComponent("hikes/\(hikeID).samples.jsonl")
        if !FileManager.default.fileExists(atPath: journal.path) {
            try Data().write(to: journal, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
        var data = try JSONEncoder().encode(sample); data.append(10)
        let handle = try FileHandle(forWritingTo: journal)
        defer { try? handle.close() }
        try handle.seekToEnd(); try handle.write(contentsOf: data); try handle.synchronize()
    }
    func trails() throws -> [Trail] {
        try files("trails").map { try JSONDecoder().decode(Trail.self, from: Data(contentsOf: $0)) }.sorted { $0.name < $1.name }
    }
    func hikes() throws -> [HikeRecord] {
        try files("hikes").map { url in
            var hike = try JSONDecoder().decode(HikeRecord.self, from: Data(contentsOf: url))
            let journal = root.appendingPathComponent("hikes/\(hike.id).samples.jsonl")
            if FileManager.default.fileExists(atPath: journal.path) {
                let data = try Data(contentsOf: journal)
                let lines = data.split(separator: 10, omittingEmptySubsequences: false)
                for line in lines.dropLast() where !line.isEmpty {
                    let sample = try JSONDecoder().decode(SensorSample.self, from: Data(line))
                    if sample.timestamp > (hike.samples.last?.timestamp ?? 0) { hike.samples.append(sample) }
                }
                // An unfinished trailing line may be left by process termination; never invent a sample.
            }
            return hike
        }.sorted { $0.startedAt > $1.startedAt }
    }
    func pending() throws -> [HikeRecord] { try hikes().filter { $0.endedAt != nil && !FileManager.default.fileExists(atPath: root.appendingPathComponent("synced/\($0.id).json").path) } }
    /// Count metadata only, without allocating every GPS sample or replaying journals.
    func recordCounts() throws -> (saved: Int, pending: Int) {
        struct Header: Decodable { var id: String; var endedAt: Double? }
        var saved = 0, pending = 0
        for url in try files("hikes") {
            let header = try JSONDecoder().decode(Header.self, from: Data(contentsOf: url, options: .mappedIfSafe))
            guard header.endedAt != nil else { continue }
            saved += 1
            if !FileManager.default.fileExists(atPath: root.appendingPathComponent("synced/\(header.id).json").path) { pending += 1 }
        }
        return (saved, pending)
    }
    func markSynced(_ id: String) throws { try write(["id": id], to: root.appendingPathComponent("synced/\(id).json")) }
    func files(_ folder: String) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: root.appendingPathComponent(folder), includingPropertiesForKeys: nil).filter { $0.pathExtension == "json" }
    }
    func mapPacks() throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: root.appendingPathComponent("maps"), includingPropertiesForKeys: nil).filter { FileManager.default.fileExists(atPath: $0.appendingPathComponent("manifest.json").path) && !$0.lastPathComponent.hasPrefix(".") }
    }
}
