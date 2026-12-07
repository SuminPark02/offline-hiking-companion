import Foundation

public enum BundledOfflineMap {
    /// Read directly from the installed resource bundle; no copying or network on launch.
    public static var folder: URL? {
        guard let url = Bundle.module.resourceURL?.appendingPathComponent("OfflineTerrain", isDirectory: true),
              FileManager.default.fileExists(atPath: url.appendingPathComponent("manifest.json").path) else { return nil }
        return url
    }
}
