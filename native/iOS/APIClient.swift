import Foundation
import Security
import CryptoKit
import HikingCore

struct CatalogTrail: Decodable, Identifiable {
    var id: String; var name: String; var source: String; var verifiedAt: String?
}
struct CatalogMap: Decodable, Identifiable { var id: String; var attribution: String }
enum APIError: LocalizedError {
    case invalidURL, response(Int), invalidData
    var errorDescription: String? {
        switch self {
        case .invalidURL: return "서버 주소를 확인하세요. HTTPS 또는 로컬 개발 서버를 사용하세요."
        case .response(let code): return "서버 응답 오류: \(code)"
        case .invalidData: return "서버 데이터 또는 지도 파일 검증에 실패했습니다."
        }
    }
}
enum TokenVault {
    static let service = "OfflineHikingCompanion.API"
    static func read() -> String {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: "token", kSecReturnData as String: true]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }
    static func save(_ token: String) throws {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: "token"]
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: Data(token.utf8)] as CFDictionary)
        if status == errSecItemNotFound {
            var insert = query; insert[kSecValueData as String] = Data(token.utf8); insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            guard SecItemAdd(insert as CFDictionary, nil) == errSecSuccess else { throw APIError.invalidData }
        } else if status != errSecSuccess { throw APIError.invalidData }
    }
}
struct APIClient {
    var baseURL: String
    var token: String
    private func request(_ path: String, method: String = "GET", body: Data? = nil) async throws -> Data {
        guard var url = URL(string: baseURL), let scheme = url.scheme, let host = url.host,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil,
              scheme == "https" || (scheme == "http" && Self.isLocal(host)) else { throw APIError.invalidURL }
        url.appendPathComponent(path)
        var request = URLRequest(url: url); request.httpMethod = method; request.httpBody = body
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type"); request.timeoutInterval = 30
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw APIError.invalidData }
        guard (200..<300).contains(http.statusCode) else { throw APIError.response(http.statusCode) }
        guard data.count <= 20_000_000 else { throw APIError.invalidData }
        return data
    }
    private static func isLocal(_ host: String) -> Bool {
        if host == "localhost" || host == "127.0.0.1" || host.hasSuffix(".local") { return true }
        let parts = host.split(separator: ".").compactMap { Int($0) }
        guard parts.count == 4, parts.allSatisfy({ (0...255).contains($0) }) else { return false }
        return parts[0] == 10 || (parts[0] == 192 && parts[1] == 168) || (parts[0] == 172 && (16...31).contains(parts[1]))
    }
    static func validID(_ id: String) -> Bool { id.range(of: "^[A-Za-z0-9_-]{1,100}$", options: .regularExpression) != nil }
    func trails() async throws -> [CatalogTrail] { try JSONDecoder().decode([CatalogTrail].self, from: await request("v1/trails")) }
    func maps() async throws -> [CatalogMap] { try JSONDecoder().decode([CatalogMap].self, from: await request("v1/maps")) }
    func trail(_ id: String) async throws -> Trail {
        guard Self.validID(id) else { throw APIError.invalidData }
        let trail = try JSONDecoder().decode(Trail.self, from: await request("v1/trails/\(id)"))
        guard trail.id == id else { throw APIError.invalidData }; try trail.validate(); return trail
    }
    func upload(_ hike: HikeRecord) async throws {
        guard Self.validID(hike.id) else { throw APIError.invalidData }
        _ = try await request("v1/hikes/\(hike.id)", method: "PUT", body: JSONEncoder().encode(hike))
    }
    func downloadMap(_ id: String, store: LocalStore) async throws {
        guard Self.validID(id) else { throw APIError.invalidData }
        let data = try await request("v1/maps/\(id)/manifest")
        let manifest = try JSONDecoder().decode(TileManifest.self, from: data)
        guard manifest.id == id, !manifest.attribution.isEmpty, (1...10_000).contains(manifest.tiles.count),
              (0...18).contains(manifest.minZoom), manifest.maxZoom >= manifest.minZoom, manifest.maxZoom <= 18,
              manifest.south.isFinite, manifest.north.isFinite, manifest.west.isFinite, manifest.east.isFinite,
              manifest.south >= -86, manifest.north <= 86, manifest.south < manifest.north,
              manifest.west >= -180, manifest.east <= 180, manifest.west < manifest.east else { throw APIError.invalidData }
        let target = store.root.appendingPathComponent("maps/\(id)")
        // Never overwrite a working pack; import a changed map using a new version ID.
        if FileManager.default.fileExists(atPath: target.path) { return }
        let staging = store.root.appendingPathComponent("maps/.\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: staging) }
        var total = 0
        var seen = Set<String>()
        for tile in manifest.tiles {
            try Task.checkCancellation()
            guard (manifest.minZoom...manifest.maxZoom).contains(tile.z), tile.x >= 0, tile.x < (1 << tile.z), tile.y >= 0, tile.y < (1 << tile.z) else { throw APIError.invalidData }
            let relative = "\(tile.z)/\(tile.x)/\(tile.y).png"
            guard seen.insert(relative).inserted else { throw APIError.invalidData }
            let bytes = try await request("v1/maps/\(id)/tiles/\(tile.z)/\(tile.x)/\(tile.y)")
            total += bytes.count
            guard bytes.count <= 2_000_000, total <= 500_000_000,
                  bytes.starts(with: [137,80,78,71,13,10,26,10]),
                  SHA256.hash(data: bytes).map({ String(format: "%02x", $0) }).joined() == tile.sha256 else { throw APIError.invalidData }
            let file = staging.appendingPathComponent(relative)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try bytes.write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
        try data.write(to: staging.appendingPathComponent("manifest.json"), options: .atomic)
        try FileManager.default.moveItem(at: staging, to: target)
    }
}
