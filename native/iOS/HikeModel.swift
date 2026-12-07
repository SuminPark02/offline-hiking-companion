import Foundation
import Combine
import CoreLocation
import HikingCore
import HikingOfflineMaps
import HikingLLM
import UserNotifications
import UIKit
import AudioToolbox
import Darwin

@MainActor
final class HikeModel: ObservableObject {
    let sensors = SensorService()
    let bridge = WatchBridge()
    let store: LocalStore
    @Published private(set) var localTrails: TrailDataset?
    @Published private(set) var sinbulTrails: TrailDataset?
    @Published private(set) var preparingCourses = true
    private var courseLoadingTask: Task<Void, Never>?
    var allMountains: [TrailDataset] { [localTrails, sinbulTrails].compactMap { $0 } }
    var selectedMountain: TrailDataset? {
        allMountains.first { mountain in mountain.segments.contains { selected?.id == $0.id || selected?.id == $0.id+"-reverse" } }
    }
    var selectedSourceGroup: TrailGroup? {
        guard let mountain = selectedMountain, let part = mountain.segments.first(where: { selected?.id == $0.id || selected?.id == $0.id+"-reverse" }) else { return nil }
        return mountain.groups?.first { $0.id == part.groupID }
    }
    // Replace only this dependency when the model team's on-device adapter is ready.
    var guidanceProvider: any GuidanceProvider = RuleGuidanceProvider()
    var questionProvider: any QuestionAnsweringProvider = LocalFactsQAProvider()
    @Published var useQwen = true { didSet {
        UserDefaults.standard.set(useQwen, forKey: "useQwen")
        configureProviders()
    } }
    @Published private(set) var performanceRunning = false
    @Published private(set) var performanceStatus = ""
    @Published private(set) var performanceReportURL: URL?
    private var performanceTask: Task<Void, Never>?
    @Published private(set) var studyScene = ""
    @Published private(set) var studyOutput = ""
    @Published var safetyAlert: String?
    private var helpRequested = false
    private var safetyGate = SafetyAlertGate()
    private lazy var watchVoice = VoiceService()
    private var recognizingWatchAudio = false
    private var lastWatchPublish = 0.0
    private var lastWatchStatus = ""
    private func configureProviders() {
        guidanceTask?.cancel()
        guidanceProvider = useQwen ? QwenCompanionProvider() : RuleGuidanceProvider()
        questionProvider = useQwen ? QwenCompanionProvider() : LocalFactsQAProvider()
        if !useQwen { Task { await QwenRuntime.shared.unload() } }
    }
    func releaseModelMemory() {
        performanceTask?.cancel()
        guidanceTask?.cancel()
        Task { await QwenRuntime.shared.unload() }
    }
    private let naismith = Naismith()
    @Published private(set) var paceSnapshot: NaismithSnapshot?
    @Published private(set) var paceMemoryURL: URL?
    @Published private(set) var paceStatus = ""
    @Published private(set) var virtualPaceElapsed = 0.0
    private var paceObservedAt: Double?
    private func currentPaceObservation(now: Double) -> PaceObservation? {
        guard record != nil, let pace = paceSnapshot, let observed = paceObservedAt,
              let status = PaceObservation.Status(rawValue: pace.pace.rawValue) else { return nil }
        let phase: PaceObservation.Phase
        if let change = pace.elevationChangeMeters, change >= 2 { phase = .ascent }
        else if let change = pace.elevationChangeMeters, change <= -2 { phase = .descent }
        else { phase = .unknown }
        return PaceObservation(observedAt: observed, windowSeconds: pace.elapsedSeconds,
            walkingSpeedKmh: pace.speedKmh, equivalentSpeedKmh: pace.equivalentSpeedKmh,
            status: status, phase: phase, elevationChangeMeters: pace.elevationChangeMeters,
            elevationSource: pace.elevationSource, langmuirApplied: pace.langmuirApplied,
            isVirtual: virtualHikeEnabled).fresh(at: now)
    }
    private func resetPaceMemory() {
        naismith.reset(); paceSnapshot = nil; paceMemoryURL = nil; paceStatus = ""
        virtualPaceElapsed = 0; paceObservedAt = nil
    }
    @Published var userAgeText = UserDefaults.standard.string(forKey: "heartRateUserAge") ?? "" {
        didSet { UserDefaults.standard.set(userAgeText, forKey: "heartRateUserAge") }
    }
    var userAgeYears: Int? { Int(userAgeText).flatMap { (18...100).contains($0) ? $0 : nil } }
    var appliedHeartRateAge: Int? { virtualHikeEnabled ? recordedHeartRate?.subjectAgeYears : userAgeYears }
    func heartRateReference(now: Double) -> HeartRateReference? {
        guard let bpm = displayedHeartRate(now: now) else { return nil }
        return HeartRateReference(bpm: bpm, ageYears: appliedHeartRateAge,
            ageBasis: virtualHikeEnabled ? .recordedParticipant : .userEntered)
    }
    @Published private(set) var virtualHikeEnabled = false
    @Published var virtualHikeSelected = false
    @Published private(set) var virtualHikePlaying = false
    @Published private(set) var virtualHikeSeeking = false
    @Published private(set) var virtualHikeStartProgress = 0.0
    @Published private(set) var virtualHikePreparing = false
    @Published var virtualHikeSpeed = 5.0
    @Published private(set) var virtualHikeMeters = 0.0
    private var virtualRoute: VirtualRoutePlayback?
    private var recordedHeartRate: RecordedHeartRate?
    var virtualHikeDuration: Double { virtualRoute?.durationSeconds ?? 0 }
    var virtualHikeProgress: Double {
        guard let route = virtualRoute else { return virtualHikeStartProgress }
        return min(1, max(0, virtualHikeMeters / route.length))
    }
    var virtualPlaybackLabel: String {
        if !virtualHikeEnabled { return "재생 대기" }
        if virtualHikeProgress >= 1 { return "구간 도착" }
        return virtualHikePlaying ? "재생 중" : "일시정지"
    }
    func selectVirtualHike(_ selected: Bool) {
        guard !virtualHikePreparing, !virtualHikeSeeking, !answering else { return }
        virtualHikeSelected = selected
        if !selected { stopVirtualHike() }
    }
    func toggleVirtualPlayback() async {
        guard virtualHikeSelected, !virtualHikeSeeking, !virtualHikePreparing, !answering else { return }
        if !virtualHikeEnabled { await enableVirtualHike(); return }
        if virtualHikeProgress >= 1 { await seekVirtualHike(to: 0) }
        virtualHikePlaying.toggle()
    }
    func seekVirtualHike(to progress: Double) async {
        guard !answering, !virtualHikeSeeking, !virtualHikePreparing else { return }
        let target = progress.isFinite ? min(1, max(0, progress)) : 0
        virtualHikeStartProgress = target
        guard virtualHikeEnabled, let route = virtualRoute else { return }
        let resume = virtualHikePlaying
        virtualHikeSeeking = true; virtualHikePlaying = false
        defer { virtualHikeSeeking = false }
        guidanceTask?.cancel()
        await QwenRuntime.shared.resetConversation()
        let now = Date().timeIntervalSince1970
        virtualHikeMeters = route.meters(atProgress: target)
        virtualPaceElapsed = route.elapsedSeconds(atMeters: virtualHikeMeters)
        // Reset navigation, trace and pace history instead of joining two distant positions.
        engine = NavigationEngine(); safetyGate = SafetyAlertGate()
        safetyAlert = nil; helpRequested = false; messages = []
        lastGuidanceStatus = ""; lastGuidanceTime = 0
        paceSnapshot = nil; paceObservedAt = nil
        do {
            try naismith.startSession(virtual: true)
            paceMemoryURL = naismith.memoryURL
            for sample in route.recentSamples(endingAtMeters: virtualHikeMeters, now: now) {
                try naismith.update(sample, now: sample.timestamp)
            }
            paceSnapshot = naismith.latestSnapshot
            paceObservedAt = paceSnapshot == nil ? nil : now
            paceStatus = paceSnapshot == nil ? "가상 시간 30초 관측 후 페이스가 표시돼요." : "선택한 가상 위치의 최근 30초 페이스"
        } catch { paceStatus = "가상 페이스 준비 실패: " + error.localizedDescription }
        let trace = route.trace(at: virtualHikeMeters)
        let started = now - virtualPaceElapsed
        let samples = trace.enumerated().map { index, point in
            SensorSample(timestamp: started + virtualPaceElapsed * Double(index) / Double(max(1, trace.count - 1)),
                coordinate: point, horizontalAccuracy: 5)
        }
        record = HikeRecord(trailID: route.trail.id, startedAt: started, samples: samples)
        lastSample = virtualSample(route, at: virtualHikeMeters, now: now)
        navigation = route.navigationState(atMeters: virtualHikeMeters)
        guidance = navigation.message; traveledMeters = virtualHikeMeters
        virtualHikePlaying = resume && target < 1
        publishWatchState(includeRoute: true)
    }
    var heartRateReplayDuration: Double { recordedHeartRate?.durationSeconds ?? 0 }
    var heartRateReplayFinished: Bool { virtualHikeEnabled && virtualPaceElapsed >= heartRateReplayDuration }
    private func virtualSample(_ route: VirtualRoutePlayback, at meters: Double, now: Double) -> SensorSample {
        var sample = route.sample(at: meters, now: now)
        sample.heartRate = recordedHeartRate?.bpm(at: virtualPaceElapsed)
        sample.heartRateTimestamp = sample.heartRate == nil ? nil : now
        return sample
    }
    private func attachHeartRateSource(to context: inout QuestionContext) {
        if virtualHikeEnabled {
            context.heartRateSource = .physionetReplay
            context.heartRateReplayOffsetSeconds = virtualPaceElapsed
            context.heartRateAgeYears = recordedHeartRate?.subjectAgeYears
            context.heartRateAgeBasis = .recordedParticipant
        } else if context.heartRate != nil {
            context.heartRateSource = .appleWatch
            context.heartRateAgeYears = userAgeYears
            context.heartRateAgeBasis = .userEntered
        }
    }
    private var virtualHikeTask: Task<Void, Never>?
    private var preVirtualTrail: Trail?
    var displayedSteps: Int? { virtualHikeEnabled ? lastSample?.steps : sensors.steps }
    func displayedHeartRate(now: Double) -> Double? {
        if virtualHikeEnabled {
            guard let sample = lastSample, (-5...30).contains(now - sample.timestamp) else { return nil }
            return sample.heartRate
        }
        return bridge.reading?.freshBPM(now: now)
    }
    var virtualBatteryPercent: Int { 80 - Int(min(1, virtualHikeMeters / max(1, virtualRoute?.length ?? 1)) * 8) }

    func enableVirtualHike() async {
        guard !virtualHikePreparing, !virtualHikeEnabled, record == nil, finishedGuidance == nil, !answering, !performanceRunning, !busy else {
            errorMessage = "실제 안내·질문을 종료한 뒤 가상 데이터를 켜주세요."; return
        }
        virtualHikePreparing = true
        defer { virtualHikePreparing = false }
        await prepareCourses()
        guard let mountain = localTrails, let segment = mountain.segments.first(where: { $0.name == "이천리구간" }) else {
            errorMessage = "이천리구간 자료를 불러오지 못했어요."; return
        }
        do {
            let route = try VirtualRoutePlayback(trail: mountain.trail(for: segment))
            let replay = try RecordedHeartRate.aerobicS01()
            await QwenRuntime.shared.resetConversation()
            preVirtualTrail = selected
            virtualRoute = route; recordedHeartRate = replay; virtualPaceElapsed = 0
            virtualHikeMeters = 0; virtualHikeEnabled = true
            virtualHikeSelected = true
            selected = route.trail; messages = []; helpRequested = false
            lastSample = virtualSample(route, at: 0, now: Date().timeIntervalSince1970)
            startGuidance()
            guard record != nil else { stopVirtualHike(); return }
            receiveSample(virtualSample(route, at: 0, now: Date().timeIntervalSince1970))
            virtualHikePreparing = false
            if virtualHikeStartProgress > 0 { await seekVirtualHike(to: virtualHikeStartProgress) }
            virtualHikePlaying = virtualHikeProgress < 1
            virtualHikeTask = Task { @MainActor [weak self] in
                var previous = ProcessInfo.processInfo.systemUptime
                while !Task.isCancelled {
                    do { try await Task.sleep(nanoseconds: 1_000_000_000) } catch { break }
                    guard let self, self.virtualHikeEnabled, self.record != nil else { break }
                    let time = ProcessInfo.processInfo.systemUptime
                    let delta = min(2, max(0, time - previous)); previous = time
                    guard UIApplication.shared.applicationState == .active else { continue }
                    guard !self.virtualHikeSeeking else { continue }
                    if self.virtualHikePlaying {
                        self.virtualHikeMeters = min(route.length, self.virtualHikeMeters + delta * VirtualRoutePlayback.walkingMetersPerSecond * max(0, self.virtualHikeSpeed))
                        self.virtualPaceElapsed = route.elapsedSeconds(atMeters: self.virtualHikeMeters)
                        if self.virtualHikeMeters >= route.length { self.virtualHikePlaying = false }
                    }
                    self.receiveSample(self.virtualSample(route, at: self.virtualHikeMeters, now: Date().timeIntervalSince1970))
                    if !self.virtualHikePlaying, self.paceSnapshot != nil { self.paceObservedAt = Date().timeIntervalSince1970 }
                }
            }
        } catch { errorMessage = "가상 산행 준비 실패: " + error.localizedDescription }
    }
    func stopVirtualHike() {
        virtualHikeSelected = false; virtualHikePlaying = false; virtualHikeStartProgress = 0
        guard virtualHikeEnabled else { return }
        virtualHikeTask?.cancel(); virtualHikeTask = nil
        resetPaceMemory()
        guidanceTask?.cancel(); guidanceTask = nil
        record = nil; finishedGuidance = nil; finishedSteps = nil
        lastSample = nil; virtualRoute = nil; recordedHeartRate = nil; virtualHikeMeters = 0
        virtualHikeEnabled = false
        engine = NavigationEngine(); navigation = NavigationState(status: "idle", message: "가상 산행을 종료했어요.")
        guidance = ""; traveledMeters = 0; messages = []; safetyAlert = nil; helpRequested = false
        selected = preVirtualTrail; preVirtualTrail = nil
        sensors.stop(); sensors.startPreview(); sensors.refreshLocation()
        if let location = sensors.location { receive(location) }
        Task { await QwenRuntime.shared.resetConversation() }
        publishWatchState(includeRoute: true)
    }
    @Published var messages: [BuddyMessage] = []
    @Published var answering = false
    @Published var trails: [Trail] = []
    @Published var selected: Trail? { didSet {
        UserDefaults.standard.set(selected?.id, forKey: "selectedTrailID")
        publishWatchState(includeRoute: true)
    } }
    // Active guidance uses an in-memory trace for progress and backtracking.
    // It becomes a saved hike only when the user explicitly chooses Save at the end.
    @Published var record: HikeRecord?
    @Published var finishedGuidance: HikeRecord?
    @Published var finishedSteps: Int?
    @Published var navigation = NavigationState(status: "idle", message: "코스를 선택하면 현재 위치에 맞춰 안내해드릴게요.")
    @Published var guidance = ""
    @Published var traveledMeters = 0.0
    @Published var lastSample: SensorSample?
    @Published var errorMessage: String?
    @Published var savedHikes = 0
    @Published var pendingHikes = 0
    @Published var mapFolders: [URL] = []
    @Published var mapFolder: URL? { didSet {
        UserDefaults.standard.set(mapFolder?.lastPathComponent ?? "", forKey: "selectedMapID")
        mapManifest = mapFolder.flatMap { try? Data(contentsOf: $0.appendingPathComponent("manifest.json")) }
            .flatMap { try? JSONDecoder().decode(TileManifest.self, from: $0) }
    } }
    @Published private(set) var mapManifest: TileManifest?
    func mapTitle(_ folder: URL) -> String {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("manifest.json")),
              let manifest = try? JSONDecoder().decode(TileManifest.self, from: data) else { return folder.lastPathComponent }
        return manifest.title ?? manifest.id
    }
    @Published var busy = false
    @Published var taskStatus = ""
    @Published var serverTrails: [CatalogTrail] = []
    @Published var serverMaps: [CatalogMap] = []
    private var engine = NavigationEngine()
    private var lastGuidanceTime = 0.0
    private var lastGuidanceStatus = ""
    private var guidanceTask: Task<Void, Never>?
    private var watchdog: AnyCancellable?
    private var lastRAGObservationTime = 0.0
    init(store: LocalStore) {
        self.store = store
        useQwen = UserDefaults.standard.object(forKey: "useQwen") as? Bool ?? true
        configureProviders()
        sensors.onLocation = { [weak self] fix in self?.receive(fix) }
        bridge.onStateRequest = { [weak self] in self?.publishWatchState(includeRoute: true) }
        bridge.onQuestion = { [weak self] question in await self?.answerQuestion(question) }
        bridge.onVoiceQuestion = { [weak self] data in
            guard let self, !self.recognizingWatchAudio, !self.answering else { return (nil, "이전 질문에 답변 중이에요. 잠시 후 다시 말해주세요.") }
            self.recognizingWatchAudio = true
            defer { self.recognizingWatchAudio = false }
            do {
                let text = try await self.watchVoice.transcribeWatchAudio(data)
                let answer = await self.answerQuestion(text)
                return (text, answer ?? "iPhone에서 답변을 확인해주세요.")
            } catch { return (nil, error.localizedDescription) }
        }
        refresh()
        if selected == nil, let id = UserDefaults.standard.string(forKey: "selectedTrailID") { selected = trails.first { $0.id == id } }
        if let id = UserDefaults.standard.string(forKey: "selectedMapID") { mapFolder = mapFolders.first { $0.lastPathComponent == id } }
        else { mapFolder = BundledOfflineMap.folder }
        mapManifest = mapFolder.flatMap { try? Data(contentsOf: $0.appendingPathComponent("manifest.json")) }
            .flatMap { try? JSONDecoder().decode(TileManifest.self, from: $0) }
        watchdog = Timer.publish(every: 5, on: .main, in: .common).autoconnect().sink { [weak self] _ in
            guard let self else { return }
            if self.record != nil, let sample = self.lastSample, Date().timeIntervalSince1970 - sample.timestamp > 15 {
                self.navigation = self.engine.update(trail: self.selected, sample: sample)
                self.guidance = self.navigation.message
                self.guidanceTask?.cancel()
            }
            self.publishWatchState()
            let now = Date().timeIntervalSince1970
            if self.record != nil, self.useQwen, now - self.lastRAGObservationTime >= 300 {
                self.lastRAGObservationTime = now
                var context = QuestionContext(question: "", trailName: self.selected?.name, navigation: self.navigation,
                    sensor: self.lastSample, heartRate: self.displayedHeartRate(now: now), steps: self.displayedSteps, timestamp: now)
                self.attachHeartRateSource(to: &context)
                context.pace = self.currentPaceObservation(now: now)
                if self.virtualHikeEnabled { context.batteryPercent = self.virtualBatteryPercent }
                let state = CompanionState(question: context)
                Task { await QwenRuntime.shared.recordObservation(state: state) }
            }
        }
    }
    /// Decode and validate mountain data after the first screen appears, away from the UI thread.
    func prepareCourses() async {
        if let task = courseLoadingTask { await task.value; return }
        guard preparingCourses else { return }
        let task = Task { @MainActor [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                var errors: [String] = []
                var ganwol: TrailDataset?, sinbul: TrailDataset?
                do { ganwol = try BundledTrailData.ganwolsan() }
                catch { errors.append("간월산: " + error.localizedDescription) }
                do { sinbul = try BundledTrailData.sinbulsan() }
                catch { errors.append("신불산: " + error.localizedDescription) }
                return (ganwol, sinbul, errors)
            }.value
            guard let self else { return }
            self.localTrails = result.0; self.sinbulTrails = result.1
            self.preparingCourses = false
            if !result.2.isEmpty { self.errorMessage = result.2.joined(separator: "\n") }
        }
        courseLoadingTask = task
        await task.value
    }
    func refreshPerformanceReport() {
        let folder = store.root.appendingPathComponent("performance", isDirectory: true)
        performanceReportURL = (try? FileManager.default.contentsOfDirectory(at: folder,
            includingPropertiesForKeys: nil))?.filter { $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }.first
    }
    func cancelPerformanceComparison() { performanceTask?.cancel() }
    func runFilmingDemo() async {
        guard !performanceRunning, record == nil else { return }
        let previousIdleTimer = UIApplication.shared.isIdleTimerDisabled
        UIApplication.shared.isIdleTimerDisabled = true
        defer { UIApplication.shared.isIdleTimerDisabled = previousIdleTimer }
        virtualHikeSpeed = 0
        await enableVirtualHike()
        guard let route = virtualRoute else { return }
        let folder = store.root.appendingPathComponent("requested-study")
        func mark(_ phase: String) throws {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let object = ["phase": phase, "synthetic": "true", "route": route.trail.name,
                          "note": "Arrival means selected segment endpoint, not verified summit."]
            try JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys])
                .write(to: folder.appendingPathComponent("filming-status.json"), options: .atomic)
        }
        do {
            studyScene = "출발 · 가상 산행"; studyOutput = ""
            try mark("start")
            try await Task.sleep(nanoseconds: 20_000_000_000)
            virtualHikeMeters = route.length * 0.5
            engine = NavigationEngine()
            receiveSample(virtualSample(route, at: virtualHikeMeters, now: Date().timeIntervalSince1970))
            studyScene = "산행 중 · 가상 위치 재생"
            try mark("hiking")
            // Produce a genuine 30-second computed virtual pace window before asking.
            virtualHikeSpeed = 1
            try await Task.sleep(nanoseconds: 35_000_000_000)
            virtualHikeSpeed = 0
            try mark("question_generating")
            _ = await answerQuestion("내 페이스 어때?")
            try mark("question_answered")
            try await Task.sleep(nanoseconds: 25_000_000_000)
            virtualHikeMeters = route.length
            engine = NavigationEngine()
            receiveSample(virtualSample(route, at: virtualHikeMeters, now: Date().timeIntervalSince1970))
            studyScene = "도착 지점 확인 중 · 가상 위치 재생"
            try mark("arrival_wait")
            try await Task.sleep(nanoseconds: 12_000_000_000)
            studyScene = "선택 구간 도착 · 가상 산행"
            try mark("arrival")
            try await Task.sleep(nanoseconds: 20_000_000_000)
            try mark("completed")
        } catch { errorMessage = "데모 녹화 준비 오류: \(error)" }
    }
    func runRequestedStudy(demoOnly: Bool = false) {
        guard !performanceRunning, !answering, record == nil else { return }
        performanceRunning = true
        guidanceTask?.cancel()
        performanceTask = Task { @MainActor in
            defer { performanceRunning = false; performanceTask = nil }
            let study = RequestedPhoneStudy(folder: store.root.appendingPathComponent("requested-study"))
            let url = await study.run(demoOnly: demoOnly) { [weak self] scene, output in
                self?.studyScene = scene
                self?.studyOutput = output
                self?.performanceStatus = scene
            }
            performanceReportURL = url
        }
    }
    func runPerformanceComparison(requestCount: Int = 10) {
        let requestCount = max(1, min(requestCount, 30))
        guard !performanceRunning, !answering, !recognizingWatchAudio, record == nil, !busy else { return }
        performanceRunning = true
        performanceStatus = "비교 준비 중…"
        guidanceTask?.cancel()
        performanceTask = Task { @MainActor in
            let previousIdleTimerDisabled = UIApplication.shared.isIdleTimerDisabled
            let previousBrightness = UIScreen.main.brightness
            UIApplication.shared.isIdleTimerDisabled = true
            defer {
                UIApplication.shared.isIdleTimerDisabled = previousIdleTimerDisabled
                UIScreen.main.brightness = previousBrightness
                performanceRunning = false; performanceTask = nil
            }
            // Do not hold the normal model and the test model in memory together.
            await QwenRuntime.shared.unload()
            let runtime = QwenRuntime()
            let previousBatteryMonitoring = UIDevice.current.isBatteryMonitoringEnabled
            UIDevice.current.isBatteryMonitoringEnabled = true
            defer { UIDevice.current.isBatteryMonitoringEnabled = previousBatteryMonitoring }
            var report = PhonePerformanceReport()
            report.requestedLLMRequests = requestCount
            var observations: [PhonePerformanceReport.Observation] = []
            let reportFolder = store.root.appendingPathComponent("performance", isDirectory: true)
            let reportFilename = "iphone-benchmark-" + ISO8601DateFormatter().string(from: report.startedAt).replacingOccurrences(of: ":", with: "-") + "-" + UUID().uuidString.prefix(8) + ".json"
            let reportURL = reportFolder.appendingPathComponent(reportFilename)
            func checkpoint() throws {
                report.observations = observations
                try FileManager.default.createDirectory(at: reportFolder, withIntermediateDirectories: true)
                let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                encoder.dateEncodingStrategy = .iso8601
                try encoder.encode(report).write(to: reportURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            }
            let sampler = Task { @MainActor in
                while !Task.isCancelled {
                    observations.append(.capture())
                    do { try await Task.sleep(nanoseconds: 500_000_000) } catch { break }
                }
            }
            do {
                try checkpoint()
                try Task.checkCancellation()
                let bundleURL = Bundle.main.bundleURL
                report.appFileBytes = await Task.detached(priority: .utility) {
                    PhonePerformanceReport.bundleSize(bundleURL)
                }.value
                try Task.checkCancellation()
                let cooldownStart = ProcessInfo.processInfo.systemUptime
                report.activeMode = "cooldown"
                if ProcessInfo.processInfo.thermalState != .nominal { UIScreen.main.brightness = 0.05 }
                while ProcessInfo.processInfo.thermalState != .nominal {
                    performanceStatus = "기기 냉각 대기 중 · OS 발열 상태가 nominal이 되면 시작해요."
                    report.status = "cooling"
                    try checkpoint()
                    try await Task.sleep(nanoseconds: 5_000_000_000)
                }
                UIScreen.main.brightness = previousBrightness
                report.cooldownSeconds = ProcessInfo.processInfo.systemUptime - cooldownStart
                report.measurementStartedAt = Date()
                report.status = "running"
                report.activeMode = nil
                try checkpoint()
                let now = Date().timeIntervalSince1970
                let sample = SensorSample(timestamp: now,
                    coordinate: Coordinate(latitude: 35.55, longitude: 129.04, elevation: 812),
                    horizontalAccuracy: 5, verticalAccuracy: 10, steps: 2100)
                let request = QuestionContext(question: "지금 고도와 남은 거리를 알려줘", trailName: "성능 측정용 가상 구간",
                    navigation: .init(status: "onRoute", message: "측정용 상태", remainingMeters: 1250),
                    sensor: sample, heartRate: 112, steps: 2100, timestamp: now)
                let state = CompanionState(question: request)
                performanceStatus = "규칙 응답 측정 중…"
                let before = PhonePerformanceReport.Observation.capture()
                let start = ProcessInfo.processInfo.systemUptime
                let rule = try await LocalFactsQAProvider().answer(request)
                report.rows.append(.init(mode: "rule", seconds: ProcessInfo.processInfo.systemUptime - start,
                    answer: rule.text, before: before, after: .capture()))
                let modes = ["cold"] + (requestCount > 1 ? (1..<requestCount).map { "warm-\($0)" } : [])
                for (index, mode) in modes.enumerated() {
                    try Task.checkCancellation()
                    performanceStatus = "\(GanwolV7.modelName) · \(index + 1)/\(requestCount) · \(mode)"
                    let id = UUID()
                    let before = PhonePerformanceReport.Observation.capture()
                    report.activeMode = mode
                    try checkpoint()
                    do {
                        // Compare the same fresh conversation each time; keep model weights resident.
                        await runtime.resetConversation()
                        let text = try await runtime.answer(state: state, measurementID: id)
                        let metric = InferenceMetrics.shared.snapshot().records.first { $0.id == id }
                        report.rows.append(.init(mode: mode, seconds: metric?.totalSeconds,
                            loadSeconds: metric?.loadSeconds, prefillSeconds: metric?.prefillSeconds,
                            generationSeconds: metric?.generationSeconds, generatedTokens: metric?.generatedTokens,
                            tokensPerSecond: metric?.tokensPerSecond,
                            // runtime.answer returns only after dynamic schema and exact B selection checks.
                            validated: true, answer: text,
                            before: before, after: .capture()))
                    } catch {
                        let metric = InferenceMetrics.shared.snapshot().records.first { $0.id == id }
                        report.rows.append(.init(mode: mode, seconds: metric?.totalSeconds,
                            loadSeconds: metric?.loadSeconds, prefillSeconds: metric?.prefillSeconds,
                            generationSeconds: metric?.generationSeconds, generatedTokens: metric?.generatedTokens,
                            error: String(describing: error), before: before, after: .capture()))
                        if error is CancellationError { throw error }
                    }
                    report.activeMode = nil
                    try checkpoint()
                }
                report.status = report.rows.filter { $0.error != nil }.isEmpty ? "completed" : "completed_with_errors"
            } catch is CancellationError { report.status = "cancelled" }
            catch { report.status = "failed: " + String(describing: error) }
            sampler.cancel()
            await sampler.value
            await runtime.unload()
            observations.append(.capture())
            report.observations = observations
            report.finishedAt = Date()
            do {
                report.activeMode = nil
                try checkpoint()
                performanceReportURL = reportURL
                performanceStatus = report.status == "completed" ? "비교 결과를 저장했어요." : "중단·실패까지의 측정 결과를 저장했어요."
                if report.status == "completed" || report.status == "completed_with_errors" {
                    let cold = report.rows.first { $0.mode == "cold" }?.seconds ?? 0
                    let warm = report.rows.filter { $0.mode.hasPrefix("warm") }.compactMap(\.seconds).sorted()
                    let validated = report.rows.filter { $0.validated == true }.count
                    performanceStatus = String(format: "저장 완료 · 첫 요청 %.2f초 · 재사용 중앙값 %.2f초 · 계약 검증 %d/%d", cold, warm.isEmpty ? 0 : warm[warm.count / 2], validated, requestCount)
                }
            } catch { performanceStatus = "결과 저장 실패: " + error.localizedDescription }
        }
    }

    func refreshRecordCounts() {
        do { let counts = try store.recordCounts(); savedHikes = counts.saved; pendingHikes = counts.pending }
        catch { errorMessage = "저장소: " + error.localizedDescription }
    }
    func refresh() {
        do {
            trails = try store.trails()
            mapFolders = [BundledOfflineMap.folder].compactMap { $0 } + (try store.mapPacks())
        } catch { errorMessage = "저장소: " + error.localizedDescription }
    }
    func startGuidance() {
        guard !performanceRunning else { return }
        guard finishedGuidance == nil else { return }
        guard let selected else { errorMessage = "안내받을 코스를 먼저 선택해주세요."; return }
        do { try selected.validate() }
        catch { errorMessage = "선택한 경로를 확인할 수 없습니다."; return }
        guidanceTask?.cancel()
        if record == nil {
            safetyGate = SafetyAlertGate(); helpRequested = false
            record = HikeRecord(trailID: selected.id)
            engine = NavigationEngine(); traveledMeters = 0; guidance = ""
            lastGuidanceStatus = ""; lastGuidanceTime = 0
            navigation = engine.begin(trail: selected, sample: lastSample)
            resetPaceMemory()
            do {
                try naismith.startSession(virtual: virtualHikeEnabled)
                paceMemoryURL = naismith.memoryURL
                paceStatus = "30초 관측 후 페이스가 표시돼요."
            } catch { paceStatus = "페이스 기록 파일을 준비하지 못했어요: " + error.localizedDescription }
        }
        if !virtualHikeEnabled {
            sensors.start(from: Date(timeIntervalSince1970: record?.startedAt ?? Date().timeIntervalSince1970))
        }
        taskStatus = ""
        if !virtualHikeEnabled {
            UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        }
        publishWatchState(includeRoute: true)
    }
    func finishGuidance() {
        if virtualHikeEnabled { stopVirtualHike(); return }
        guard var current = record else { return }
        current.endedAt = Date().timeIntervalSince1970
        finishedSteps = sensors.steps
        guidanceTask?.cancel(); guidanceTask = nil
        record = nil
        finishedGuidance = current
        engine = NavigationEngine()
        guidance = ""
        navigation = NavigationState(status: "idle", message: "안내를 마쳤어요. 다음 코스를 선택할 수 있어요.")
        sensors.stop()
        publishWatchState()
    }
    func saveFinishedGuidance() {
        guard let completed = finishedGuidance else { return }
        do {
            // Save pace memory before committing the hike, so an error leaves the summary retryable.
            if let source = naismith.memoryURL {
                let folder = store.root.appendingPathComponent("memory", isDirectory: true)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try Data(contentsOf: source).write(to: folder.appendingPathComponent(completed.id + "_pace.md"),
                    options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            }
            try store.save(completed)
            resetPaceMemory()
            finishedGuidance = nil; finishedSteps = nil
            refreshRecordCounts(); taskStatus = "선택한 산행 기록을 기기에 저장했어요."
        } catch { errorMessage = "저장하지 못했어요. 다시 시도할 수 있어요: " + error.localizedDescription }
    }
    func dismissFinishedGuidance() {
        // Nothing was written to disk during guidance, so there is no file to delete.
        let hadSummary = finishedGuidance != nil
        if hadSummary { resetPaceMemory() }
        finishedGuidance = nil; finishedSteps = nil
        if hadSummary { taskStatus = "안내를 종료했어요." }
    }
    private func receive(_ fix: CLLocation) {
        guard !virtualHikeEnabled else { return }
        let now = Date().timeIntervalSince1970, stamp = fix.timestamp.timeIntervalSince1970
        let hr = bridge.reading.flatMap { reading -> WristReading? in
            reading.freshBPM(now: now) != nil && abs(stamp-reading.timestamp) <= 30 && reading.timestamp <= stamp+5 ? reading : nil
        }
        let sample = SensorSample(timestamp: stamp,
            coordinate: Coordinate(latitude: fix.coordinate.latitude, longitude: fix.coordinate.longitude, elevation: fix.verticalAccuracy >= 0 ? fix.altitude : nil),
            horizontalAccuracy: fix.horizontalAccuracy, verticalAccuracy: fix.verticalAccuracy >= 0 ? fix.verticalAccuracy : nil,
            heartRate: hr?.bpm, heartRateTimestamp: hr?.timestamp, steps: sensors.steps, relativeAltitude: sensors.relativeAltitude)
        receiveSample(sample)
    }
    private func receiveSample(_ sample: SensorSample) {
        let now = Date().timeIntervalSince1970, stamp = sample.timestamp
        lastSample = sample
        guard var current = record, sensors.running || virtualHikeEnabled else { return }
        guard stamp >= current.startedAt, stamp > (current.samples.last?.timestamp ?? 0) else { return }
        if naismith.memoryURL != nil {
            var paceSample = sample
            if virtualHikeEnabled {
                // Accelerated replay must use virtual elapsed time, rather than look like GPS jumps.
                paceSample.timestamp = current.startedAt + virtualPaceElapsed
            }
            do {
                if try naismith.update(paceSample, now: virtualHikeEnabled ? paceSample.timestamp : now) != nil {
                    paceObservedAt = now
                }
                paceSnapshot = naismith.latestSnapshot
                paceStatus = paceSnapshot == nil ? "정확한 GPS로 30초 관측 중이에요." : "30초 구간 페이스 기록 중"
            } catch { paceStatus = "페이스 기록 실패: " + error.localizedDescription }
        }
        if virtualHikeEnabled, let route = virtualRoute {
            navigation = route.navigationState(atMeters: virtualHikeMeters)
        } else {
            navigation = engine.update(trail: selected, sample: sample, now: now)
        }
        if safetyGate.update(status: navigation.status, now: now) {
            raiseSafetyAlert("경로에서 벗어났어요. 잠시 멈춰 현재 위치와 지나온 길을 확인하세요.")
        }
        if sample.coordinate.isValid, sample.horizontalAccuracy.isFinite, (0...40).contains(sample.horizontalAccuracy), stamp <= now+5 {
            guard current.samples.count < 100_000 else { finishGuidance(); errorMessage = "안내 데이터 한도에 도달해 안내를 종료했어요."; return }
            let increment = current.samples.last.map { Geometry.distance($0.coordinate, sample.coordinate) } ?? 0
            if current.samples.isEmpty || increment >= 3 || stamp-(current.samples.last?.timestamp ?? 0) >= 10 {
                current.samples.append(sample)
                record = current; traveledMeters += increment
            }
        }
        publishWatchState()
        // Bound model work: latest event wins, no parallel or per-GPS-fix inference.
        if UIApplication.shared.applicationState == .active && (navigation.status != lastGuidanceStatus || now-lastGuidanceTime >= 120) {
            lastGuidanceStatus = navigation.status; lastGuidanceTime = now
            guidanceTask?.cancel()
            let context = GuidanceContext(trailName: selected?.name, navigation: navigation, sensor: sample)
            let fallback = navigation.message, provider = guidanceProvider, sessionID = current.id
            guidance = fallback
            guidanceTask = Task { @MainActor [weak self] in
                do {
                    let result = try await provider.explain(context)
                    guard !Task.isCancelled, self?.record?.id == sessionID, result.text.count <= 300, !result.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                    self?.guidance = result.text
                } catch { if !Task.isCancelled { self?.guidance = fallback } }
            }
        }
    }
    func answerQuestion(_ question: String) async -> String? {
        let question = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !virtualHikePreparing, !virtualHikeSeeking, !performanceRunning, !answering, !question.isEmpty, question.count <= 500 else { return nil }
        answering = true; defer { answering = false; publishWatchState(includeRoute: true) }
        messages.append(BuddyMessage(isUser: true, text: question))
        if messages.count > 12 { messages.removeFirst(messages.count-12) }
        publishWatchState(includeRoute: true)
        let now = Date().timeIntervalSince1970
        var context = QuestionContext(question: question, trailName: selected?.name, navigation: navigation,
                                      sensor: lastSample, heartRate: displayedHeartRate(now: now), steps: displayedSteps, timestamp: now, sourceGroup: selectedSourceGroup)
        if virtualHikeEnabled { context.trailName = "가상 데이터 · " + (selected?.name ?? "간월산") }
        attachHeartRateSource(to: &context)
        context.pace = currentPaceObservation(now: now)
        context.helpRequested = helpRequested
        let wasMonitoringBattery = UIDevice.current.isBatteryMonitoringEnabled
        UIDevice.current.isBatteryMonitoringEnabled = true
        let batteryLevel = UIDevice.current.batteryLevel
        context.batteryPercent = batteryLevel >= 0 && batteryLevel <= 1 ? Int((batteryLevel * 100).rounded()) : nil
        UIDevice.current.isBatteryMonitoringEnabled = wasMonitoringBattery
        if virtualHikeEnabled { context.batteryPercent = virtualBatteryPercent }
        let requestedVirtualMode = virtualHikeEnabled
        let requestedTrailID = selected?.id
        let requestedMode = useQwen
        let text: String
        var source = useQwen ? GanwolV7.modelName : "기본 응답"
        var answerDetails: [GuidanceDetail]?
        do {
            let reply = try await questionProvider.answer(context)
            guard requestedTrailID == selected?.id, requestedMode == useQwen, requestedVirtualMode == virtualHikeEnabled else { return nil }
            source = reply.source ?? "기본 응답"
            answerDetails = reply.details
            let candidate = reply.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !Task.isCancelled else { return nil }
            text = !candidate.isEmpty && candidate.count <= 1500 ? candidate : "답변을 받지 못했어요. 질문을 다시 입력해주세요."
        } catch { text = "지금은 답변을 받지 못했어요. 지도와 센서 화면을 확인하고 다시 질문해주세요." }
        guard requestedVirtualMode == virtualHikeEnabled, requestedTrailID == selected?.id else { return nil }
        messages.append(BuddyMessage(isUser: false, text: text, source: source, details: answerDetails))
        if messages.count > 12 { messages.removeFirst(messages.count-12) }
        return text
    }
    func resetConversation() async {
        guard !answering, !performanceRunning else { return }
        await QwenRuntime.shared.resetConversation()
        messages.removeAll()
        publishWatchState(includeRoute: true)
    }
    func requestHelp() {
        helpRequested = true
        raiseSafetyAlert("도움이 필요한 상황이에요. 안전한 곳에서 현재 위치를 확인하고 직접 구조 요청을 진행하세요. 이 앱은 자동으로 신고하거나 연락하지 않습니다.")
        publishWatchState()
    }
    func acknowledgeSafetyAlert() { safetyAlert = nil; helpRequested = false; publishWatchState() }
    private func raiseSafetyAlert(_ text: String) {
        safetyAlert = text
        if UIApplication.shared.applicationState == .active {
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            AudioServicesPlayAlertSound(1005)
        } else {
            let content = UNMutableNotificationContent(); content.title = "산행 안전 알림"; content.body = text; content.sound = .default
            let request = UNNotificationRequest(identifier: "hiking-safety", content: content, trigger: nil)
            UNUserNotificationCenter.current().add(request)
        }
    }
    private func publishWatchState(includeRoute: Bool = false) {
        #if !targetEnvironment(simulator)
        guard !virtualHikeEnabled else { return }
        #endif
        guard bridge.watchAvailable else { return }
        let key = "\(selected?.id ?? ""):\(record?.id ?? ""):\(navigation.status):\(helpRequested)"
        let time = Date().timeIntervalSince1970
        guard includeRoute || key != lastWatchStatus || time-lastWatchPublish >= 5 else { return }
        lastWatchStatus = key; lastWatchPublish = time
        if includeRoute { bridge.send(WristRoute(trail: selected), key: "route") }
        let questionIndex = messages.lastIndex(where: { $0.isUser })
        let question = questionIndex.map { messages[$0] }
        let response = questionIndex.flatMap { index in messages.dropFirst(index+1).last(where: { !$0.isUser }) }
        bridge.send(WristConversation(id: question?.id.uuidString ?? "empty", question: question?.text ?? "",
                                      answer: response?.text, source: response?.source, pending: answering,
                                      timestamp: time), key: "conversation")
        let now = Date().timeIntervalSince1970
        let fresh = lastSample.flatMap { (-5...30).contains(now-$0.timestamp) && $0.coordinate.isValid && $0.horizontalAccuracy.isFinite && (0...1000).contains($0.horizontalAccuracy) ? $0 : nil }
        bridge.send(WristGuidance(message: helpRequested ? "도움이 필요해요. iPhone에서 상황을 확인해주세요. 자동 신고는 전송되지 않습니다." : record == nil ? "iPhone에서 코스를 선택하고 안내를 시작해주세요." : navigation.message,
                                 remainingMeters: record == nil ? nil : navigation.remainingMeters, timestamp: now,
                                 status: helpRequested ? "helpRequested" : record == nil ? "idle" : navigation.status,
                                 elevation: fresh?.coordinate.elevation, steps: displayedSteps,
                                 coordinate: fresh?.coordinate, locationTimestamp: fresh?.timestamp,
                                 sessionActive: record != nil, horizontalAccuracy: fresh?.horizontalAccuracy,
                                 isSimulation: virtualHikeEnabled,
                                 replayHeartRate: virtualHikeEnabled ? displayedHeartRate(now: now) : nil), key: "guidance")
    }
    func chooseSegment(_ segment: TrailSegment, reversed: Bool) {
        guard record == nil, let dataset = allMountains.first(where: { $0.segments.contains(where: { $0.id == segment.id }) }) else { return }
        do {
            let trail = try dataset.trail(for: segment, reversed: reversed)
            try store.save(trail); refresh(); selected = trail
            taskStatus = "선택한 구간만 안내합니다. 전체 정상 왕복 코스가 아닐 수 있어요."
        } catch { errorMessage = "경로 선택 실패: " + error.localizedDescription }
    }
    func importGPX(_ url: URL) {
        guard record == nil else { errorMessage = "안내를 종료한 뒤 코스를 변경하세요."; return }
        let access = url.startAccessingSecurityScopedResource(); defer { if access { url.stopAccessingSecurityScopedResource() } }
        do {
            let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size <= 10_000_000 else { throw HikingError.malformedGPX }
            let trail = try GPXImporter.parse(Data(contentsOf: url), name: url.deletingPathExtension().lastPathComponent)
            try store.save(trail); refresh(); selected = trail
        } catch { errorMessage = "GPX 가져오기 실패. 하나의 연속된 트랙인지 확인하세요: " + error.localizedDescription }
    }
    func loadCatalog(_ api: APIClient) async {
        guard !busy else { return }; busy = true; defer { busy = false }
        do { serverTrails = try await api.trails(); serverMaps = try await api.maps(); taskStatus = "서버 목록을 불러왔습니다." }
        catch { errorMessage = error.localizedDescription }
    }
    func download(_ id: String, api: APIClient) async {
        guard !busy, record == nil else { return }; busy = true; defer { busy = false }
        do { let trail = try await api.trail(id); try store.save(trail); refresh(); selected = trail; taskStatus = "경로 저장 완료" }
        catch { errorMessage = error.localizedDescription }
    }
    func downloadMap(_ id: String, api: APIClient) async {
        guard !busy else { return }; busy = true; taskStatus = "지도 다운로드 중…"; defer { busy = false }
        do { try await api.downloadMap(id, store: store); refresh(); mapFolder = mapFolders.first { $0.lastPathComponent == id }; taskStatus = "지도 파일 검증·저장 완료" }
        catch { errorMessage = error.localizedDescription; taskStatus = "지도 다운로드 실패" }
    }
    func sync(_ api: APIClient) async {
        guard !busy else { return }; busy = true; defer { busy = false }
        do {
            for hike in try store.pending() { try await api.upload(hike); try store.markSynced(hike.id) }
            refreshRecordCounts(); taskStatus = "완료한 산행 기록을 동기화했습니다."
        } catch { refreshRecordCounts(); errorMessage = "미전송 기록은 기기에 남아 있습니다: " + error.localizedDescription }
    }
}

struct BuddyMessage: Identifiable {
    let id = UUID()
    let isUser: Bool
    let text: String
    var source: String? = nil
    var details: [GuidanceDetail]?
}


/// Explicitly exported synthetic benchmark; contains no real GPS or user questions.
@MainActor
private struct PhonePerformanceReport: Encodable {
    nonisolated static func bundleSize(_ root: URL) -> Int64? {
        guard let files = FileManager.default.enumerator(at: root,
            includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]) else { return nil }
        var total: Int64 = 0
        for case let url as URL in files {
            if let v = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
               v.isRegularFile == true, v.isSymbolicLink != true { total += Int64(v.fileSize ?? 0) }
        }
        return total
    }
    struct Observation: Encodable {
        var date: Date
        var uptime: Double
        var thermal: String
        var footprintBytes: UInt64?
        var batteryPercent: Double?
        var batteryState: String
        var lowPowerMode: Bool
        var brightness: Double
        var lifetimePeakFootprintBytes: Int64? = nil
        @MainActor static func capture() -> Self {
            let thermal: String
            switch ProcessInfo.processInfo.thermalState {
            case .nominal: thermal = "nominal"
            case .fair: thermal = "fair"
            case .serious: thermal = "serious"
            case .critical: thermal = "critical"
            @unknown default: thermal = "unknown"
            }
            let batteryState: String
            switch UIDevice.current.batteryState {
            case .unplugged: batteryState = "unplugged"
            case .charging: batteryState = "charging"
            case .full: batteryState = "full"
            default: batteryState = "unknown"
            }
            var info = task_vm_info_data_t()
            var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
            let result = withUnsafeMutablePointer(to: &info) { pointer in
                pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                    task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
                }
            }
            let level = UIDevice.current.batteryLevel
            return Self(date: Date(), uptime: ProcessInfo.processInfo.systemUptime, thermal: thermal,
                footprintBytes: result == KERN_SUCCESS ? info.phys_footprint : nil,
                batteryPercent: level >= 0 ? Double(level) * 100 : nil, batteryState: batteryState,
                lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled, brightness: Double(UIScreen.main.brightness),
                lifetimePeakFootprintBytes: result == KERN_SUCCESS ? info.ledger_phys_footprint_peak : nil)
        }
    }
    struct Row: Encodable {
        var mode: String
        var seconds: Double?
        var loadSeconds: Double?
        var prefillSeconds: Double?
        var generationSeconds: Double?
        var generatedTokens: Int?
        var tokensPerSecond: Double?
        var validated: Bool?
        var answer: String?
        var error: String?
        var before: Observation
        var after: Observation
    }
    var schemaVersion = 1
    var startedAt = Date()
    var finishedAt: Date?
    var status = "running"
    var deviceIdentifier: String = {
        var system = utsname(); uname(&system)
        let capacity = MemoryLayout.size(ofValue: system.machine)
        return withUnsafePointer(to: &system.machine) {
            $0.withMemoryRebound(to: CChar.self, capacity: capacity) { String(cString: $0) }
        }
    }()
    var operatingSystem = UIDevice.current.systemVersion
    var appVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    var appBuild = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String
    var model = GanwolV7.modelID
    var requestedLLMRequests = 10
    var activeMode: String?
    var measurementStartedAt: Date?
    var cooldownSeconds: Double?
    var temperatureMeasurement = "NOT_MEASURED_NO_EXTERNAL_THERMOMETER"
    var expectedBundledModelSHA256 = GanwolV7.modelSHA256
    var runtime = "llama.cpp b11785"
    var validationMethod = GanwolV7.validationMethod
    var appFileBytes: Int64?
    var modelFileBytes = QwenRuntime.bundledModelURL.flatMap { try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize }
    var question = "지금 고도와 남은 거리를 알려줘"
    var syntheticInput = "고도 812m / 남은 거리 1250m / 심박수 112bpm / 걸음 2100"
    var limitations = ["LLM 시간은 actor 실행 시작부터 반환까지이며 대기열·음성·UI 표시 제외",
        "cold는 모델 미로드이며 OS 파일·GPU 캐시가 비어 있음을 보장하지 않음",
        "0.5초 RAM·발열 샘플은 절대 최고치와 섭씨 온도가 아님",
        "배터리는 OS의 거친 잔량값. 짧은 시험으로 소모량·장시간 발열을 판단할 수 없음",
        "앱 파일 합계는 IPA 다운로드·실제 설치 점유와 다름",
        "지도·GPS 미리보기·Watch 연결 등 앱의 다른 작업은 실행 중일 수 있음",
        "고정된 가상 입력만 사용. 실제 위치·심박수·사용자 질문을 저장하지 않음"]
    var rows: [Row] = []
    var observations: [Observation] = []
}

/// Explicit launch-argument-only study. Ordinary app behavior is never changed by this harness.
@MainActor
private final class RequestedPhoneStudy {
    struct Scenario: Encodable {
        var id: String
        var label: String
        var state: CompanionState
        var productionPath: String
    }
    struct Sample: Encodable {
        var phase: String
        var activeRequest: String?
        var inferencePhase: String
        var observation: PhonePerformanceReport.Observation
    }
    struct Attempt: Encodable {
        var id: String
        var phase: String
        var scenario: String
        var repetition: Int
        var scheduledOffsetSeconds: Double?
        var actualOffsetSeconds: Double?
        var cold: Bool?
        var totalSeconds: Double?
        var firstTokenSeconds: Double?
        var loadSeconds: Double?
        var prefillSeconds: Double?
        var generationSeconds: Double?
        var generatedTokens: Int?
        var tokensPerSecond: Double?
        var rawStages: [BenchmarkStageTrace]?
        var answer: String?
        var error: String?
        var before: PhonePerformanceReport.Observation
        var after: PhonePerformanceReport.Observation
        var sampledGenerationPeakBytes: UInt64?
    }
    struct Minute: Encodable {
        var minute: Int
        var actualOffsetSeconds: Double
        var observation: PhonePerformanceReport.Observation
    }
    @MainActor struct Report: Encodable {
        var schemaVersion = 2
        var protocolID = "ko-pace-ten-unplugged-v3"
        var requestedTotalRequests = 10
        var requestedWarmRequests = 9
        var requestedScenarioIDs = ["pace_question"]
        var measurementStartedAt: Date?
        var measurementStartUptime: Double?
        var measurementFinishedAt: Date?
        var runID = UUID().uuidString
        var model = GanwolV7.modelID
        var modelSHA256 = GanwolV7.modelSHA256
        var device = PhonePerformanceReport().deviceIdentifier
        var operatingSystem = UIDevice.current.systemVersion
        var startedAt = Date()
        var finishedAt: Date?
        var status = "preparing"
        var phase = "preparing"
        var activeRequest: String?
        var demoOnly = false
        var scenarios: [Scenario] = []
        var attempts: [Attempt] = []
        var samples: [Sample] = []
        var minutes: [Minute] = []
        var missedStressSlots: [Int] = []
        var cooldownSeconds: [Double] = []
        var stressStartedAt: Date?
        var stressStartUptime: Double?
        var batteryStart: PhonePerformanceReport.Observation?
        var batteryEnd: PhonePerformanceReport.Observation?
        var stressDurationSeconds = 0
        var stressCadenceSeconds = 0
        var sampleIntervalSeconds = 0.25
        var limitations = [
            "Synthetic fixed inputs; no real hiking sensor measurements.",
            "Only the Korean pace question is measured in this 10-request protocol; automatic FAST/NORMAL cases are not run.",
            "Exactly 10 serial pace-question requests: first cold plus nine warm. Thermal, memory and battery are measured during these requests; no extra timed stress run.",
            "TTFT is first generated A JSON token from actor entry including load; user-visible answer is rendered only on return (totalSeconds).",
            "Tokens and generation time sum A+B structured JSON, not displayed prose.",
            "Memory: 250ms app phys_footprint samples during generation plus OS process lifetime peak; sampled generation peak is a lower bound, not an Instruments measurement.",
            "All measurement requests require unplugged power. Battery change covers the actual 10-request duration, which differs by model; it is not a fixed 10-minute energy comparison.",
            "Recording is performed in a separate demo run to avoid recording overhead in benchmark results.",
            "Cold means weights not resident; OS/GPU caches are not flushed.",
        ]
    }
    let folder: URL
    var report = Report()
    var reportURL: URL
    var samplerError: String?
    init(folder: URL) {
        self.folder = folder
        reportURL = folder.appendingPathComponent("study-\(UUID().uuidString).json")
        // Fixed reference time guarantees byte-identical inputs across models and repetitions.
        let time = 1796194800.0
        report.scenarios = [("uphill_fast", "오르막 · 빠른 페이스", "", true),
                            ("pace_question", "내 페이스 어때?", "내 페이스 어때?", false),
                            ("normal_maintenance", "보통 페이스 유지", "", false)].map { id, label, question, fast in
            var q = QuestionContext(question: question, trailName: "간월산 · 고정 시험 구간",
                navigation: .init(status: "onRoute", message: "경로를 따라 이동 중이에요.", remainingMeters: 1250),
                sensor: .init(timestamp: time, coordinate: .init(latitude: 35.55, longitude: 129.04, elevation: 812),
                    horizontalAccuracy: 5, verticalAccuracy: 10, steps: 2100),
                heartRate: 112, steps: 2100, timestamp: time)
            q.batteryPercent = 80
            q.pace = .init(observedAt: time, windowSeconds: 30, walkingSpeedKmh: fast ? 4.8 : 3.2,
                equivalentSpeedKmh: fast ? 8 : 4, status: fast ? .fast : .normal,
                phase: .ascent, elevationChangeMeters: fast ? 8 : 3, elevationSource: "VIRTUAL_FIXTURE", isVirtual: true)
            return Scenario(id: id, label: label, state: .init(question: q),
                productionPath: question.isEmpty ? "no automatic LLM call in production; explicit synthetic runtime trial" : "user question LLM runtime")
        }
    }
    func checkpoint() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(report).write(to: reportURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
    func sample() {
        let observation = PhonePerformanceReport.Observation.capture()
        report.samples.append(.init(phase: report.phase, activeRequest: report.activeRequest,
            inferencePhase: InferenceMetrics.shared.snapshot().phase, observation: observation))
        if ["cold", "speed"].contains(report.phase), let start = report.measurementStartUptime {
            let elapsed = observation.uptime - start
            let minute = report.minutes.count
            if elapsed >= Double(minute * 60) {
                report.minutes.append(.init(minute: minute, actualOffsetSeconds: elapsed, observation: observation))
                do { try checkpoint() } catch { samplerError = String(describing: error) }
            }
        }
    }
    func cool(_ update: (String, String) -> Void) async throws {
        report.phase = "waiting_for_unplug"; report.status = "waiting_for_unplug"
        while UIDevice.current.batteryState != .unplugged {
            update("비충전 시험 대기", "케이블을 빼면 냉각 후 질문을 정확히 10회 측정합니다.")
            try checkpoint()
            try await Task.sleep(nanoseconds: 5_000_000_000)
            try Task.checkCancellation()
        }
        report.phase = "cooldown"; report.status = "cooling"
        let start = ProcessInfo.processInfo.systemUptime
        var lastChargingTime = start
        update("기기 냉각 중", "최소 2분 휴식 후 발열 상태가 nominal이면 시작합니다.")
        repeat {
            try Task.checkCancellation()
            if UIDevice.current.batteryState != .unplugged { lastChargingTime = ProcessInfo.processInfo.systemUptime }
            try checkpoint()
            try await Task.sleep(nanoseconds: 5_000_000_000)
        } while ProcessInfo.processInfo.systemUptime - lastChargingTime < 120 || ProcessInfo.processInfo.thermalState != .nominal || UIDevice.current.batteryState != .unplugged
        report.cooldownSeconds.append(ProcessInfo.processInfo.systemUptime - start)
        report.status = "running"
    }
    func attempt(runtime: QwenRuntime, scenario: Scenario, repetition: Int, phase: String,
                 slot: Int? = nil, update: (String, String) -> Void) async throws {
        try Task.checkCancellation()
        guard phase == "demo" || UIDevice.current.batteryState == .unplugged else {
            throw NSError(domain: "StudyPowerState", code: 1, userInfo: [NSLocalizedDescriptionKey: "Charger reconnected during measurement; partial evidence preserved."])
        }
        if let samplerError { throw NSError(domain: "StudyCheckpoint", code: 1, userInfo: [NSLocalizedDescriptionKey: samplerError]) }
        await runtime.resetConversation()
        let id = UUID()
        report.phase = phase; report.activeRequest = id.uuidString
        let before = PhonePerformanceReport.Observation.capture()
        let sampleStart = report.samples.count
        let actualOffset = phase == "stress" ? report.stressStartUptime.map { before.uptime - $0 } : nil
        let previousAnswer = report.attempts.last?.answer
        update("\(scenario.label) · \(repetition)/10 생성 중", previousAnswer.map { "직전 응답:\n" + $0 } ?? "답변을 생성하고 있어요…")
        try checkpoint() // Survives a process kill: host sees the active request and last completed rows.
        var answer: String?, failure: String?
        do {
            answer = try await runtime.answer(state: scenario.state, measurementID: id, captureBenchmarkTrace: true)
        } catch {
            failure = String(describing: error)
        }
        let after = PhonePerformanceReport.Observation.capture()
        let metric = InferenceMetrics.shared.snapshot().records.first { $0.id == id }
        let peak = report.samples.dropFirst(sampleStart)
            .filter { $0.activeRequest == id.uuidString && $0.inferencePhase == "학습 모델 JSON 생성" }
            .compactMap { $0.observation.footprintBytes }.max()
        report.attempts.append(.init(id: id.uuidString, phase: phase, scenario: scenario.id, repetition: repetition,
            scheduledOffsetSeconds: slot.map { Double($0 * 30) }, actualOffsetSeconds: actualOffset,
            cold: metric?.cold, totalSeconds: metric?.totalSeconds, firstTokenSeconds: metric?.firstTokenSeconds,
            loadSeconds: metric?.loadSeconds, prefillSeconds: metric?.prefillSeconds,
            generationSeconds: metric?.generationSeconds, generatedTokens: metric?.generatedTokens,
            tokensPerSecond: metric?.tokensPerSecond, rawStages: metric?.benchmarkStages,
            answer: answer, error: failure, before: before, after: after, sampledGenerationPeakBytes: peak))
        report.activeRequest = nil
        update(scenario.label, answer ?? "모델 응답 실패: \(failure ?? "unknown")")
        try checkpoint()
        try Task.checkCancellation()
    }
    func run(demoOnly: Bool, update: (String, String) -> Void) async -> URL {
        report.demoOnly = demoOnly
        let batteryMonitoring = UIDevice.current.isBatteryMonitoringEnabled
        let idleTimer = UIApplication.shared.isIdleTimerDisabled
        UIDevice.current.isBatteryMonitoringEnabled = true
        UIApplication.shared.isIdleTimerDisabled = true
        defer {
            UIDevice.current.isBatteryMonitoringEnabled = batteryMonitoring
            UIApplication.shared.isIdleTimerDisabled = idleTimer
        }
        await QwenRuntime.shared.unload()
        let runtime = QwenRuntime()
        let sampler = Task { @MainActor in
            while !Task.isCancelled {
                sample()
                do { try await Task.sleep(nanoseconds: 250_000_000) } catch { break }
            }
        }
        do {
            try checkpoint()
            if demoOnly {
                report.status = "running"
                for (index, scenario) in report.scenarios.enumerated() {
                    try await attempt(runtime: runtime, scenario: scenario, repetition: index + 1, phase: "demo", update: update)
                    try await Task.sleep(nanoseconds: 12_000_000_000)
                }
            } else {
                try await cool(update)
                report.measurementStartedAt = Date()
                report.measurementStartUptime = ProcessInfo.processInfo.systemUptime
                report.batteryStart = .capture()
                for repetition in 1...10 {
                    try await attempt(runtime: runtime, scenario: report.scenarios[1], repetition: repetition,
                        phase: repetition == 1 ? "cold" : "speed", update: update)
                }
                report.batteryEnd = .capture()
                report.measurementFinishedAt = Date()
                sample()
            }
            report.status = report.attempts.contains { $0.error != nil } ? "completed_with_errors" : "completed"
        } catch is CancellationError { report.status = "cancelled" }
        catch { report.status = "failed: \(error)" }
        sampler.cancel(); await sampler.value
        await runtime.unload()
        report.phase = "finished"; report.finishedAt = Date()
        do { try checkpoint() }
        catch { update("결과 저장 실패", String(describing: error)); return reportURL }
        let lastOutput = report.attempts.last?.answer ?? report.attempts.last?.error ?? ""
        update("시험 종료 · \(report.status)", "저장된 요청 \(report.attempts.count)회\n" + lastOutput)
        return reportURL
    }
}
