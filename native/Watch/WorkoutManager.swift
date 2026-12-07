import Foundation
import HealthKit
import WatchKit
import Combine
import HikingCore

final class WorkoutManager: NSObject, ObservableObject, HKWorkoutSessionDelegate, HKLiveWorkoutBuilderDelegate {
    @Published var active = false
    @Published var busy = false
    @Published var bpm: Double?
    @Published var measuredAt: Date?
    @Published var status = "심박수 연결 준비 중"
    let bridge: WatchBridge
    private let health = HKHealthStore()
    private var workout: HKWorkoutSession?
    private var builder: HKLiveWorkoutBuilder?
    private var foreground = false
    private var authorizationGeneration = 0
    private var stopping = false
    func setForeground(_ value: Bool) {
        foreground = value
        if value { start() } else { stop() }
    }
    init(bridge: WatchBridge) { self.bridge = bridge; super.init() }
    func start() {
        guard !active, !busy else { return }
        guard HKHealthStore.isHealthDataAvailable() else { status = "이 기기에서는 건강 데이터를 사용할 수 없어요."; return }
        busy = true; bpm = nil; measuredAt = nil
        authorizationGeneration += 1
        let generation = authorizationGeneration
        let heart = HKQuantityType.quantityType(forIdentifier: .heartRate)!
        // Workout authorization is needed for the sensor session; no HKWorkout is automatically saved.
        health.requestAuthorization(toShare: [HKObjectType.workoutType()], read: [heart]) { success, error in
            DispatchQueue.main.async {
                guard self.authorizationGeneration == generation else { return }
                guard success else { self.busy = false; self.status = error?.localizedDescription ?? "건강 데이터 권한을 확인해주세요."; return }
                self.beginWorkout()
            }
        }
    }
    private func beginWorkout() {
        do {
            let config = HKWorkoutConfiguration(); config.activityType = .hiking; config.locationType = .outdoor
            let session = try HKWorkoutSession(healthStore: health, configuration: config)
            let builder = session.associatedWorkoutBuilder()
            builder.dataSource = HKLiveWorkoutDataSource(healthStore: health, workoutConfiguration: config)
            session.delegate = self; builder.delegate = self
            self.workout = session; self.builder = builder
            let start = Date(); session.startActivity(with: start)
            builder.beginCollection(withStart: start) { success, error in
                DispatchQueue.main.async {
                    guard self.workout === session else { return }
                    guard !self.stopping else { return }
                    self.busy = false
                    if success {
                        self.active = true; self.status = "심박수 수신을 기다리고 있어요."
                        self.bridge.send(WristReading(bpm: nil, timestamp: start.timeIntervalSince1970), key: "heartRate")
                    } else {
                        self.status = error?.localizedDescription ?? "심박수 수집을 시작하지 못했어요."
                        session.end()
                    }
                }
            }
        } catch { busy = false; status = error.localizedDescription }
    }
    func stop() {
        authorizationGeneration += 1
        guard let workout else { busy = false; return }
        guard !stopping else { return }
        stopping = true
        busy = true; active = false; bpm = nil; measuredAt = nil
        // Invalidate the phone's previous value immediately, before asynchronous session teardown.
        bridge.send(WristReading(bpm: nil, timestamp: Date().timeIntervalSince1970, active: false), key: "heartRate")
        workout.end()
    }
    private func clearSession(message: String) {
        builder?.discardWorkout()
        workout = nil; builder = nil; active = false; busy = false; bpm = nil; measuredAt = nil; stopping = false
        status = message
        bridge.send(WristReading(bpm: nil, timestamp: Date().timeIntervalSince1970, active: false), key: "heartRate")
    }
    func workoutSession(_ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState, from fromState: HKWorkoutSessionState, date: Date) {
        guard toState == .ended else { return }
        DispatchQueue.main.async {
            guard self.workout === workoutSession else { return }
            let resume = self.stopping && self.foreground
            self.clearSession(message: "심박수 측정을 종료했어요.")
            if resume { self.start() }
        }
    }
    func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        DispatchQueue.main.async {
            guard self.workout === workoutSession else { return }
            self.clearSession(message: "측정 오류: " + error.localizedDescription)
        }
    }
    func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}
    func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder, didCollectDataOf collectedTypes: Set<HKSampleType>) {
        let heart = HKQuantityType.quantityType(forIdentifier: .heartRate)!
        guard collectedTypes.contains(heart), let stats = workoutBuilder.statistics(for: heart),
              let value = stats.mostRecentQuantity()?.doubleValue(for: HKUnit.count().unitDivided(by: .minute())),
              let interval = stats.mostRecentQuantityDateInterval() else { return }
        let reading = WristReading(bpm: value, timestamp: interval.end.timeIntervalSince1970)
        guard reading.freshBPM() != nil else { return }
        DispatchQueue.main.async {
            guard self.active, self.builder === workoutBuilder else { return }
            self.bpm = value; self.measuredAt = interval.end; self.status = "실시간 심박수 측정 중"
            self.bridge.send(reading, key: "heartRate")
        }
    }
}
