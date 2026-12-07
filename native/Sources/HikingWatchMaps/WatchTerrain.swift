import Foundation

public enum WatchTerrain {
    public static var imageURL: URL? { Bundle.module.url(forResource: "watch-terrain", withExtension: "png") }
    public static var metadataURL: URL? { Bundle.module.url(forResource: "watch-terrain", withExtension: "json") }
}
