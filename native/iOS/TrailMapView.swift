import SwiftUI
import MapKit
import UIKit
import HikingCore

final class DiskTileOverlay: MKTileOverlay {
    let folder: URL
    let sourceMaximumZ: Int
    private let cache = NSCache<NSString, NSData>()
    init(folder: URL, manifest: TileManifest) {
        self.folder = folder; sourceMaximumZ = manifest.maxZoom; super.init(urlTemplate: nil)
        minimumZ = manifest.minZoom; maximumZ = 22
        cache.totalCostLimit = 4 * 1024 * 1024
        cache.countLimit = 128
        tileSize = CGSize(width: 256, height: 256); canReplaceMapContent = true
    }
    override func loadTile(at path: MKTileOverlayPath, result: @escaping (Data?, Error?) -> Void) {
        // No URL fallback. Missing offline tiles stay blank instead of silently fetching.
        let key = "\(path.z)/\(path.x)/\(path.y)" as NSString
        if let data = cache.object(forKey: key) { result(data as Data, nil); return }
        DispatchQueue.global(qos: .utility).async {
            do {
                let zoom = min(path.z, self.sourceMaximumZ)
                let scale = 1 << max(0, path.z - zoom)
                let file = self.folder.appendingPathComponent("\(zoom)/\(path.x / scale)/\(path.y / scale).png")
                let source = try Data(contentsOf: file)
                let data: Data
                if scale == 1 { data = source }
                else {
                    guard let image = UIImage(data: source) else { throw CocoaError(.fileReadCorruptFile) }
                    let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
                    data = UIGraphicsImageRenderer(size: CGSize(width: 256, height: 256), format: format).pngData { _ in
                        image.draw(in: CGRect(x: CGFloat(-(path.x % scale)*256), y: CGFloat(-(path.y % scale)*256), width: CGFloat(256*scale), height: CGFloat(256*scale)))
                    }
                }
                self.cache.setObject(data as NSData, forKey: key, cost: data.count)
                result(data, nil)
            }
            catch { result(nil, error) }
        }
    }
}
@MainActor
struct TrailMapView: UIViewRepresentable {
    var trail: Trail?
    var samples: [SensorSample]
    var current: SensorSample?
    var mapFolder: URL?
    var follow: Bool
    var recenterID: Int = 0
    var onInteraction: () -> Void = {}
    var dataset: TrailDataset? = nil
    var overviewID: Int = 0
    var hikeOverview: Bool = false
    var topContentInset: CGFloat = 50
    var bottomContentInset: CGFloat = 50
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView(); map.delegate = context.coordinator
        map.showsUserLocation = false; map.pointOfInterestFilter = .excludingAll
        let configuration = MKStandardMapConfiguration(elevationStyle: .flat)
        configuration.emphasisStyle = .muted
        map.preferredConfiguration = configuration
        map.showsCompass = true; map.showsScale = true
        map.setRegion(MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 35.55, longitude: 129.02), span: MKCoordinateSpan(latitudeDelta: 0.07, longitudeDelta: 0.07)), animated: false)
        return map
    }
    func updateUIView(_ map: MKMapView, context: Context) {
        let coordinator = context.coordinator
        coordinator.onInteraction = onInteraction
        if coordinator.datasetID != dataset?.id {
            map.removeOverlays(coordinator.network)
            map.removeAnnotations(coordinator.landmarks)
            coordinator.network = []; coordinator.landmarks = []; coordinator.datasetID = dataset?.id
            if let dataset {
                for segment in dataset.segments {
                    let points = segment.points.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
                    let line = MKPolyline(coordinates: points, count: points.count)
                    line.title = segment.groupID; coordinator.network.append(line)
                }
                map.addOverlays(coordinator.network, level: .aboveLabels)
                coordinator.landmarks = dataset.pointsOfInterest.map { point in
                    let pin = Landmark(); pin.coordinate = CLLocationCoordinate2D(latitude: point.coordinate.latitude, longitude: point.coordinate.longitude)
                    pin.title = point.name; pin.subtitle = "자료 기준 " + dataset.sourceDate + " · 현재 상태 미확인"; pin.kind = point.kind
                    return pin
                }
                map.addAnnotations(coordinator.landmarks)
            }
        }
        if coordinator.folder != mapFolder {
            if let overlay = coordinator.tiles { map.removeOverlay(overlay) }; coordinator.tiles = nil; coordinator.folder = mapFolder
            if let mapFolder, let data = try? Data(contentsOf: mapFolder.appendingPathComponent("manifest.json")), let manifest = try? JSONDecoder().decode(TileManifest.self, from: data) {
                let overlay = DiskTileOverlay(folder: mapFolder, manifest: manifest); coordinator.tiles = overlay
                map.addOverlay(overlay, level: .aboveRoads)
            }
        }
        if coordinator.trailID != trail?.id {
            if let line = coordinator.route { map.removeOverlay(line) }
            if let halo = coordinator.routeHalo { map.removeOverlay(halo) }
            map.removeAnnotations(coordinator.endpoints); coordinator.endpoints = []
            coordinator.route = nil; coordinator.routeHalo = nil; coordinator.trailID = trail?.id
            if let trail {
                let points = trail.points.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
                let halo = MKPolyline(coordinates: points, count: points.count); coordinator.routeHalo = halo
                let line = MKPolyline(coordinates: points, count: points.count); coordinator.route = line
                map.addOverlay(halo, level: .aboveLabels); map.addOverlay(line, level: .aboveLabels)
                if let first = points.first, let last = points.last {
                    let start = Endpoint(); start.coordinate = first; start.title = "선택 구간 출발"; start.isStart = true
                    let end = Endpoint(); end.coordinate = last; end.title = "선택 구간 끝"; end.isStart = false
                    coordinator.endpoints = [start, end]; map.addAnnotations(coordinator.endpoints)
                }
                map.setVisibleMapRect(line.boundingMapRect, edgePadding: UIEdgeInsets(top: topContentInset, left: 30, bottom: bottomContentInset, right: 30), animated: false)
            }
        }
        if coordinator.sampleCount != samples.count {
            coordinator.sampleCount = samples.count
            if let line = coordinator.track { map.removeOverlay(line) }
            // Limit rendering work; preserve all samples on disk.
            let strideBy = max(1, samples.count / 2500)
            let points = samples.enumerated().filter { $0.offset % strideBy == 0 }.map { CLLocationCoordinate2D(latitude: $0.element.coordinate.latitude, longitude: $0.element.coordinate.longitude) }
            let line = MKPolyline(coordinates: points, count: points.count); coordinator.track = line
            map.addOverlay(line, level: .aboveLabels)
        }
        if coordinator.overviewID != overviewID {
            coordinator.overviewID = overviewID
            let rect = coordinator.network.reduce(MKMapRect.null) { $0.union($1.boundingMapRect) }
            if !rect.isNull { map.setVisibleMapRect(rect, edgePadding: UIEdgeInsets(top: max(55, topContentInset), left: 30, bottom: max(90, bottomContentInset), right: 30), animated: true) }
        }
        if hikeOverview && (!coordinator.hikeOverview || coordinator.hikeOverviewTimestamp != current?.timestamp || coordinator.hikeOverviewSampleCount != samples.count || coordinator.hikeOverviewTrailID != trail?.id) {
            var rect = coordinator.route?.boundingMapRect ?? .null
            if let track = coordinator.track { rect = rect.union(track.boundingMapRect) }
            if let current {
                let point = MKMapPoint(CLLocationCoordinate2D(latitude: current.coordinate.latitude, longitude: current.coordinate.longitude))
                rect = rect.union(MKMapRect(x: point.x - 40, y: point.y - 40, width: 80, height: 80))
            }
            if !rect.isNull {
                map.setVisibleMapRect(rect, edgePadding: UIEdgeInsets(top: max(80, topContentInset), left: 45, bottom: 180, right: 45), animated: false)
            }
            coordinator.hikeOverviewTimestamp = current?.timestamp
            coordinator.hikeOverviewSampleCount = samples.count
            coordinator.hikeOverviewTrailID = trail?.id
        }
        coordinator.hikeOverview = hikeOverview
        if let current {
            let coordinate = CLLocationCoordinate2D(latitude: current.coordinate.latitude, longitude: current.coordinate.longitude)
            if coordinator.displayedLocationTimestamp != current.timestamp {
                coordinator.displayedLocationTimestamp = current.timestamp
                coordinator.marker.coordinate = coordinate
                if coordinator.marker.map == nil { map.addAnnotation(coordinator.marker); coordinator.marker.map = map }
                if let accuracy = coordinator.accuracy { map.removeOverlay(accuracy) }
                let circle = MKCircle(center: coordinate, radius: max(0, current.horizontalAccuracy)); coordinator.accuracy = circle; map.addOverlay(circle, level: .aboveLabels)
            }
            if follow && (coordinator.lastFollowTime != current.timestamp || coordinator.recenterID != recenterID) {
                let resetZoom = !coordinator.hasCentered || coordinator.recenterID != recenterID
                coordinator.lastFollowTime = current.timestamp; coordinator.recenterID = recenterID
                if resetZoom {
                    coordinator.hasCentered = true
                    map.setRegion(MKCoordinateRegion(center: coordinate, span: MKCoordinateSpan(latitudeDelta: 0.008, longitudeDelta: 0.008)), animated: false)
                } else { map.setCenter(coordinate, animated: true) }
            }
        }
    }
    final class Marker: MKPointAnnotation { weak var map: MKMapView? }
    final class Landmark: MKPointAnnotation { var kind = "waypoint" }
    final class Endpoint: MKPointAnnotation { var isStart = false }
    final class Coordinator: NSObject, MKMapViewDelegate {
        var folder: URL?; var tiles: DiskTileOverlay?; var trailID: String?
        var route: MKPolyline?; var routeHalo: MKPolyline?; var track: MKPolyline?; var accuracy: MKCircle?
        var datasetID: String?; var network: [MKPolyline] = []; var landmarks: [Landmark] = []
        var endpoints: [Endpoint] = []; var overviewID = 0
        var hikeOverview = false
        var hikeOverviewTimestamp: Double?
        var hikeOverviewSampleCount = -1
        var hikeOverviewTrailID: String?
        var sampleCount = -1; var lastFollowTime: Double?
        var displayedLocationTimestamp: Double?
        var recenterID = -1
        var hasCentered = false
        var onInteraction: (() -> Void)?
        let marker = Marker()
        override init() { super.init(); marker.title = "마지막 수신 위치" }
        func mapView(_ mapView: MKMapView, regionWillChangeAnimated animated: Bool) {
            let gestures = (mapView.gestureRecognizers ?? []) + mapView.subviews.flatMap { $0.gestureRecognizers ?? [] }
            if gestures.contains(where: { $0.state == .began || $0.state == .changed }) { onInteraction?() }
        }
        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            if annotation is Marker {
                let view = MKAnnotationView(annotation: annotation, reuseIdentifier: "pixel-hiker")
                view.image = TrailPixelArt.locationImage
                view.centerOffset = CGPoint(x: 0, y: -37)
                view.canShowCallout = true; view.displayPriority = .required; view.zPriority = .max
                view.accessibilityLabel = "현재 위치의 등산객과 트레일 버디"
                return view
            }
            if let landmark = annotation as? Landmark {
                let view = MKMarkerAnnotationView(annotation: annotation, reuseIdentifier: "landmark")
                view.markerTintColor = landmark.kind == "safety" ? UIColor(red: 0.60, green: 0.46, blue: 0.28, alpha: 1) : UIColor(red: 0.36, green: 0.49, blue: 0.30, alpha: 1)
                view.glyphImage = UIImage(systemName: landmark.kind == "safety" ? "signpost.right" : landmark.kind == "junction" ? "arrow.triangle.branch" : "mappin")
                view.canShowCallout = true; view.displayPriority = .defaultLow
                view.titleVisibility = .hidden; view.clusteringIdentifier = "trail-landmarks"
                return view
            }
            if let endpoint = annotation as? Endpoint {
                let view = MKMarkerAnnotationView(annotation: annotation, reuseIdentifier: "endpoint")
                view.markerTintColor = .systemGreen; view.glyphImage = UIImage(systemName: endpoint.isStart ? "play.fill" : "flag.fill")
                view.canShowCallout = true; view.displayPriority = .required
                return view
            }
            return nil
        }
        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            if let tile = overlay as? MKTileOverlay { return MKTileOverlayRenderer(tileOverlay: tile) }
            if let circle = overlay as? MKCircle {
                let renderer = MKCircleRenderer(circle: circle); renderer.fillColor = UIColor.systemBlue.withAlphaComponent(0.12); renderer.strokeColor = .systemBlue; renderer.lineWidth = 1; return renderer
            }
            if let line = overlay as? MKPolyline {
                let renderer = MKPolylineRenderer(polyline: line)
                if line === routeHalo { renderer.strokeColor = .white; renderer.lineWidth = 10 }
                else if line === route { renderer.strokeColor = UIColor(red: 0.20, green: 0.47, blue: 0.35, alpha: 1); renderer.lineWidth = 6 }
                else if line === track { renderer.strokeColor = .systemOrange; renderer.lineWidth = 5 }
                else { renderer.strokeColor = UIColor(red: 0.43, green: 0.52, blue: 0.38, alpha: 0.8); renderer.lineWidth = 3 }
                renderer.lineJoin = .round; renderer.lineCap = .round
                return renderer
            }
            return MKOverlayRenderer(overlay: overlay)
        }
    }
}

// Small code-native pixel sprites; used by both the map's actual GPS marker and the buddy card.
enum TrailPixelArt {
    static let buddy = [
        "........g.......", "........gg......", ".......ggg......", ".....tttttt.....",
        "....tttttttt....", "...tttttttttt...", "..tttttttttttt..", "..tttwwttwwttt..",
        ".ttttwDttwDtttt.", ".tttttttttttttt.", "..tttDDDDDDttt..", "..tttDDDDDDttt..",
        "...tttttttttt...", "....tttttttt....", "....llllllll....", ".....ll..ll....."
    ]
    static let hiker = [
        ".......oo.......", "......oooo......", ".....oooooo.....", "....oooooooo....",
        "...OOOOOOOOOO...", "......ssss......", "......swsw......", "......ssss......",
        ".....bssssb.....", "....ybbbbbb.p...", "....ybbbbbb.p...", "....ysbbbbsp....",
        "....ysbbbbs.p...", ".....sbbbbs.p...", "......bbbb..p...", "......cccc..p...",
        "......c.cc..p...", "......c.cc..p...", "......c.cc..p...", "......c.cc..p...",
        ".....dd.ddd.p...", ".....dd.ddd....."
    ]
    static let palette: [Character: UIColor] = [
        "g": UIColor(red: 0.43, green: 0.70, blue: 0.40, alpha: 1),
        "t": UIColor(red: 0.12, green: 0.69, blue: 0.72, alpha: 1),
        "D": UIColor(red: 0.08, green: 0.32, blue: 0.30, alpha: 1),
        "l": UIColor(red: 0.49, green: 0.82, blue: 0.73, alpha: 1), "w": .white,
        "o": UIColor(red: 0.95, green: 0.48, blue: 0.08, alpha: 1),
        "O": UIColor(red: 0.98, green: 0.68, blue: 0.25, alpha: 1),
        "s": UIColor(red: 0.91, green: 0.73, blue: 0.52, alpha: 1),
        "b": UIColor(red: 0.22, green: 0.48, blue: 0.55, alpha: 1),
        "y": UIColor(red: 0.78, green: 0.64, blue: 0.22, alpha: 1),
        "c": UIColor(red: 0.27, green: 0.34, blue: 0.26, alpha: 1),
        "d": UIColor(red: 0.48, green: 0.43, blue: 0.31, alpha: 1),
        "p": UIColor(red: 0.60, green: 0.57, blue: 0.43, alpha: 1)
    ]
    static func paint(_ rows: [String], origin: CGPoint, unit: CGFloat, context: CGContext) {
        context.setShouldAntialias(false)
        for (y, row) in rows.enumerated() {
            for (x, pixel) in row.enumerated() {
                guard let color = palette[pixel] else { continue }
                context.setFillColor(color.cgColor)
                context.fill(CGRect(x: origin.x+CGFloat(x)*unit, y: origin.y+CGFloat(y)*unit, width: unit, height: unit))
            }
        }
    }
    static let buddyImage: UIImage = UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64)).image { ctx in
        paint(buddy, origin: .zero, unit: 4, context: ctx.cgContext)
    }
    static let locationImage: UIImage = UIGraphicsImageRenderer(size: CGSize(width: 82, height: 90)).image { ctx in
        UIColor(red: 0.22, green: 0.31, blue: 0.21, alpha: 0.16).setFill()
        UIBezierPath(ovalIn: CGRect(x: 13, y: 61, width: 40, height: 9)).fill()
        UIBezierPath(ovalIn: CGRect(x: 51, y: 58, width: 29, height: 8)).fill()
        paint(hiker, origin: CGPoint(x: 7, y: 0), unit: 3, context: ctx.cgContext)
        paint(buddy, origin: CGPoint(x: 48, y: 18), unit: 2, context: ctx.cgContext)
        UIColor(red: 0.15, green: 0.32, blue: 0.23, alpha: 1).setFill()
        UIBezierPath(roundedRect: CGRect(x: 19, y: 70, width: 39, height: 19), cornerRadius: 5).fill()
        ("YOU" as NSString).draw(at: CGPoint(x: 26, y: 71), withAttributes: [.font: UIFont.systemFont(ofSize: 12, weight: .bold), .foregroundColor: UIColor.white])
    }
}
