import Foundation
import Combine
import CoreLocation
import CoreMotion
import UIKit
import HikingCore

final class SensorService: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var location: CLLocation?
    @Published var steps: Int?
    @Published var stepStatus = "수신 대기"
    @Published var relativeAltitude: Double?
    @Published var status = "현재 위치를 확인합니다."
    @Published var motionIssue: String?
    @Published var locationDenied = false
    @Published var running = false
    var onLocation: ((CLLocation) -> Void)?
    private let manager = CLLocationManager()
    private let pedometer = CMPedometer()
    private let altimeter = CMAltimeter()
    private var previewing = false
    private var motionGeneration = 0
    private var sessionStartedAt: Date?

    override init() {
        super.init(); manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.distanceFilter = kCLDistanceFilterNone
        manager.activityType = .fitness
        manager.pausesLocationUpdatesAutomatically = false
    }
    /// Foreground-only display. No hike record is created until Start is tapped.
    func startPreview() {
        if running {
            requestLocation()
            if (steps == nil || motionIssue != nil), let start = sessionStartedAt {
                startMotion(from: start, includeAltitude: true)
            }
            return
        }
        guard !previewing else { return }
        previewing = true
        manager.distanceFilter = kCLDistanceFilterNone
        requestLocation()
        startMotion(from: Calendar.current.startOfDay(for: Date()), includeAltitude: false)
    }
    func pausePreview() {
        guard !running else { return }
        previewing = false; motionGeneration += 1
        manager.stopUpdatingLocation(); pedometer.stopUpdates(); altimeter.stopRelativeAltitudeUpdates()
    }
    func refreshLocation() {
        if !running && !previewing { startPreview() }
        else { requestLocation() }
    }
    func start(from date: Date = Date()) {
        sessionStartedAt = date
        running = true; previewing = false; steps = nil; relativeAltitude = nil
        requestLocation()
        startMotion(from: date, includeAltitude: true)
    }
    private func requestLocation() {
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .denied, .restricted:
            locationDenied = true; status = "설정에서 위치 접근을 허용해주세요."
            manager.stopUpdatingLocation()
        default: beginLocation()
        }
    }
    private func startMotion(from date: Date, includeAltitude: Bool) {
        motionGeneration += 1
        let generation = motionGeneration
        pedometer.stopUpdates(); altimeter.stopRelativeAltitudeUpdates()
        steps = nil; motionIssue = nil; stepStatus = "수신 대기"
        if CMPedometer.isStepCountingAvailable() {
            let authorization = CMPedometer.authorizationStatus()
            if authorization == .denied || authorization == .restricted {
                stepStatus = "동작 권한 필요"
                motionIssue = "설정에서 동작 및 피트니스 접근을 허용해주세요."
            } else {
                // A newly started, authorized session has zero accumulated steps until events arrive.
                // Do not substitute today's total for a new session, or claim zero without permission.
                if includeAltitude && authorization == .authorized && abs(date.timeIntervalSinceNow) <= 1 {
                    steps = 0; stepStatus = "측정 중"
                }
                // Historical data gives an immediate today/session total; live updates follow.
                pedometer.queryPedometerData(from: date, to: Date()) { [weak self] data, error in
                    DispatchQueue.main.async {
                        guard let self, self.motionGeneration == generation else { return }
                        if let data { self.steps = max(self.steps ?? 0, data.numberOfSteps.intValue); self.stepStatus = "측정 중"; self.motionIssue = nil }
                        if let error, data == nil, self.steps == nil { self.stepStatus = "동작 권한·수신 확인"; self.motionIssue = "걸음 수: " + error.localizedDescription }
                    }
                }
                pedometer.startUpdates(from: date) { [weak self] data, error in
                    DispatchQueue.main.async {
                        guard let self, self.motionGeneration == generation else { return }
                        if let data { self.steps = max(self.steps ?? 0, data.numberOfSteps.intValue); self.stepStatus = "측정 중"; self.motionIssue = nil }
                        if let error { self.steps = nil; self.stepStatus = "동작 권한·수신 확인"; self.motionIssue = "걸음 수: " + error.localizedDescription }
                    }
                }
            }
        } else { stepStatus = "미지원 기기"; motionIssue = "이 기기에서는 걸음 수 측정을 지원하지 않아요." }
        if includeAltitude && CMAltimeter.isRelativeAltitudeAvailable() {
            altimeter.startRelativeAltitudeUpdates(to: .main) { [weak self] data, error in
                guard let self, self.motionGeneration == generation else { return }
                if let data { self.relativeAltitude = data.relativeAltitude.doubleValue }
                // Barometer availability must not hide valid pedometer data.
                if error != nil { self.relativeAltitude = nil }
            }
        }
    }
    private func beginLocation() {
        guard running || previewing else { return }
        locationDenied = false
        // Background collection is enabled only for a user-started hike, with capability present.
        let modes = Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String] ?? []
        manager.allowsBackgroundLocationUpdates = running && modes.contains("location")
        manager.showsBackgroundLocationIndicator = running
        manager.startUpdatingLocation()
        status = manager.accuracyAuthorization == .reducedAccuracy ? "정확한 위치를 허용하면 경로 안내가 더 정확해져요." : running ? "휴대폰 GPS로 선택한 코스를 안내하고 있어요." : "현재 위치·고도와 오늘 걸음 수를 확인하고 있어요."
    }
    func stop() {
        sessionStartedAt = nil
        running = false; previewing = false; motionGeneration += 1
        manager.stopUpdatingLocation(); manager.allowsBackgroundLocationUpdates = false
        pedometer.stopUpdates(); altimeter.stopRelativeAltitudeUpdates(); relativeAltitude = nil
        startPreview()
    }
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) { requestLocationIfAuthorized() }
    private func requestLocationIfAuthorized() {
        switch manager.authorizationStatus {
        case .authorizedAlways, .authorizedWhenInUse: beginLocation()
        case .denied, .restricted:
            locationDenied = true; status = "위치 권한이 없어요. 설정에서 허용해주세요."
        default: break
        }
    }
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard running || previewing else { return }
        for fix in locations.sorted(by: { $0.timestamp < $1.timestamp }) {
            guard CLLocationCoordinate2DIsValid(fix.coordinate), fix.horizontalAccuracy >= 0,
                  fix.timestamp > (location?.timestamp ?? .distantPast), fix.timestamp.timeIntervalSinceNow <= 5 else { continue }
            location = fix; onLocation?(fix)
        }
    }
    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) { status = "GPS 수신: " + error.localizedDescription }
}
