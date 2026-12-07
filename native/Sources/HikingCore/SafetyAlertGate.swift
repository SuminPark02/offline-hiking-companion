import Foundation

/// Alerts use navigation's sustained off-route decision, never generated model text or HR alone.
public struct SafetyAlertGate: Sendable {
    private var inOffRouteEpisode = false
    private var lastAlertTime: Double?
    public init() {}
    public mutating func update(status: String, now: Double) -> Bool {
        guard now.isFinite else { return false }
        if ["onRoute", "arrived", "idle"].contains(status) { inOffRouteEpisode = false }
        guard status == "offRoute", !inOffRouteEpisode else { return false }
        inOffRouteEpisode = true
        guard lastAlertTime.map({ now-$0 >= 90 }) ?? true else { return false }
        lastAlertTime = now
        return true
    }
}
