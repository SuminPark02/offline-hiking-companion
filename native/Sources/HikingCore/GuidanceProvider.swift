import Foundation

// Implement this protocol in the model team's adapter. No training or model runtime is coupled to UI.
public struct GuidanceContext: Codable, Sendable {
    public var schemaVersion = 1
    public var trailName: String?
    public var navigation: NavigationState
    public var sensor: SensorSample
    public var locale = "ko-KR"
    public init(trailName: String?, navigation: NavigationState, sensor: SensorSample) {
        self.trailName = trailName; self.navigation = navigation; self.sensor = sensor
    }
}
public struct GuidanceReply: Codable, Sendable {
    public var text: String
    public var source: String?
    public var details: [GuidanceDetail]?
    public init(text: String, source: String? = nil, details: [GuidanceDetail]? = nil) { self.text = text; self.source = source; self.details = details }
}
public struct GuidanceDetail: Codable, Sendable, Equatable {
    public var title: String
    public var text: String
    public var isFootnote: Bool?
    public init(title: String, text: String, isFootnote: Bool = false) {
        self.title = title; self.text = text; self.isFootnote = isFootnote ? true : nil
    }
}
public protocol GuidanceProvider: Sendable {
    func explain(_ context: GuidanceContext) async throws -> GuidanceReply
}
public struct RuleGuidanceProvider: GuidanceProvider {
    public init() {}
    public func explain(_ context: GuidanceContext) async throws -> GuidanceReply { .init(text: context.navigation.message) }
}
