import Foundation

public struct WatchMapPoint: Equatable, Sendable {
    public var x: Double
    public var y: Double
    public init(x: Double, y: Double) { self.x = x; self.y = y }
}
public enum WatchMapGeometry {
    /// Web Mercator normalized to the world square, matching the offline XYZ raster.
    public static func project(_ coordinate: Coordinate) -> WatchMapPoint {
        let latitude = min(85.05112878, max(-85.05112878, coordinate.latitude))
        return .init(x: (coordinate.longitude+180)/360, y: (1-asinh(tan(latitude * .pi/180)) / .pi)/2)
    }
    public static func fit(_ coordinates: [Coordinate], aspectRatio: Double) -> (center: WatchMapPoint, zoom: Double)? {
        let points = coordinates.filter(\.isValid).map(project)
        guard let first = points.first else { return nil }
        let west = points.reduce(first.x) { min($0, $1.x) }, east = points.reduce(first.x) { max($0, $1.x) }
        let north = points.reduce(first.y) { min($0, $1.y) }, south = points.reduce(first.y) { max($0, $1.y) }
        let width = max(0.00002, max(east-west, (south-north)*max(0.1, aspectRatio))*1.35)
        return (.init(x: (west+east)/2, y: (north+south)/2), min(18, max(10, -log2(width))))
    }
}
