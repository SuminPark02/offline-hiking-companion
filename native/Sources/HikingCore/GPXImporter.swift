import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

public final class GPXImporter: NSObject, XMLParserDelegate {
    private var points: [Coordinate] = []
    private var current: Coordinate?
    private var element = ""
    private var text = ""
    private var segmentCount = 0
    private var invalid = false
    private var routeCount = 0
    private var trackCount = 0
    public static func parse(_ data: Data, name: String) throws -> Trail {
        guard data.count <= 10_000_000, let raw = String(data: data, encoding: .utf8), !raw.uppercased().contains("<!DOCTYPE"), !raw.uppercased().contains("<!ENTITY") else { throw HikingError.malformedGPX }
        let delegate = GPXImporter(), parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true; parser.shouldResolveExternalEntities = false; parser.delegate = delegate
        guard parser.parse(), !delegate.invalid, delegate.segmentCount <= 1, delegate.routeCount <= 1, !(delegate.routeCount > 0 && delegate.trackCount > 0) else { throw HikingError.malformedGPX }
        let trail = Trail(id: UUID().uuidString, name: name, source: "사용자 가져오기 · 현장 검증 전", points: delegate.points)
        try trail.validate(); return trail
    }
    public func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName: String?, attributes: [String:String]) {
        element = elementName; text = ""
        if elementName == "trkseg" { segmentCount += 1 }
        if elementName == "rte" { routeCount += 1 }
        if elementName == "trk" { trackCount += 1 }
        if elementName == "trkpt" || elementName == "rtept" {
            guard let lat = attributes["lat"].flatMap(Double.init), let lon = attributes["lon"].flatMap(Double.init) else { invalid = true; return }
            current = Coordinate(latitude: lat, longitude: lon)
        }
    }
    public func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }
    public func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName: String?) {
        if elementName == "ele" { current?.elevation = Double(text.trimmingCharacters(in: .whitespacesAndNewlines)) }
        if elementName == "trkpt" || elementName == "rtept", let current {
            if points.count >= 100_000 { invalid = true; parser.abortParsing(); return }
            points.append(current); self.current = nil
        }
        text = ""
    }
}
