import SwiftUI
import WatchKit
import Combine
import HikingCore
import AVFoundation
import CoreLocation
import ImageIO
import HikingWatchMaps

@main
struct HikingWatchApp: App {
    @StateObject private var bridge: WatchBridge
    @StateObject private var workout: WorkoutManager
    init() {
        let bridge = WatchBridge(); _bridge = StateObject(wrappedValue: bridge)
        _workout = StateObject(wrappedValue: WorkoutManager(bridge: bridge))
    }
    var body: some Scene { WindowGroup { WatchHikingView(bridge: bridge, workout: workout) } }
}
struct WatchHikingView: View {
    @ObservedObject var bridge: WatchBridge
    @ObservedObject var workout: WorkoutManager
    @Environment(\.scenePhase) private var phase
    @State private var previousAlert = ""
    private let lime = Color(red: 0.79, green: 0.89, blue: 0.65)
    @State private var showHeart = false
    @StateObject private var microphone = WatchMicrophone()
    @State private var page = 0
    @State private var displayedConversationEvent = ""
    @StateObject private var position = WatchPositionService()
    private var liveSensorsEnabled: Bool {
        #if targetEnvironment(simulator)
        return false
        #else
        return !ProcessInfo.processInfo.arguments.contains("--watch-screenshot")
        #endif
    }
    var body: some View {
        TimelineView(.periodic(from: .now, by: 2)) { timeline in
            let now = timeline.date.timeIntervalSince1970
            let guidance = bridge.guidance
            let fresh = guidance?.isFresh(now: now) == true
            let fix = bestPosition(now: now)
            ZStack(alignment: .top) {
                if page == 0 {
                    WatchRouteMap(route: bridge.route, current: fix?.coordinate, accuracy: fix?.accuracy, isFresh: fix?.fresh == true,
                                  locationStatus: fix == nil ? position.status : fix?.fresh == true ? "내 위치 · " + (fix?.source ?? "") : "마지막 위치 · GPS 확인 중") {
                        if liveSensorsEnabled { position.start() }; bridge.requestLatestState()
                    }.ignoresSafeArea()
                } else {
                    ScrollView {
                        VStack(spacing: 10) {
                            WatchBuddy().frame(width: 56, height: 60).accessibilityLabel("트레일 버디")
                            if let conversation = bridge.conversation, !conversation.question.isEmpty {
                                Text(conversation.question).font(.system(size: 11)).foregroundColor(lime)
                                if conversation.pending { ProgressView("답변 중…").font(.caption2) }
                                else if let answer = conversation.answer {
                                    Text(answer).font(.system(size: 12)).multilineTextAlignment(.leading)
                                    if let source = conversation.source {
                                        Text(source).font(.system(size: 9)).foregroundColor(.secondary)
                                    }
                                }
                            } else {
                                Text(bridge.watchAnswer ?? (fresh ? guidance?.message ?? "무엇이 궁금해요?" : "iPhone을 연결해주세요."))
                                    .font(.system(size: 12)).multilineTextAlignment(.center)
                            }
                            Button {
                                if microphone.recording { microphone.finish() }
                                else if bridge.reachable {
                                    microphone.begin { data in bridge.askVoiceFromWatch(data) }
                                } else { bridge.watchAnswer = "iPhone 연결 후 말해주세요." }
                            } label: {
                                ZStack {
                                    Circle().fill(lime.opacity(0.10)).frame(width: 58, height: 58)
                                    Circle().fill(microphone.recording ? Color.pink : lime).frame(width: 46, height: 46)
                                    Image(systemName: microphone.recording ? "stop.fill" : "mic.fill").font(.system(size: 23, weight: .semibold))
                                        .foregroundColor(Color(red: 0.09, green: 0.24, blue: 0.18))
                                }
                            }.buttonStyle(.plain).disabled(bridge.watchQuestionPending || microphone.preparing)
                                .accessibilityLabel(microphone.recording ? "녹음 끝내고 질문하기" : "버디에게 말하기")
                            if microphone.recording { Text("듣고 있어요 · 눌러서 끝내기").font(.caption2).foregroundColor(lime) }
                            if let error = microphone.error { Text(error).font(.caption2).foregroundColor(.secondary) }
                            if let transcript = bridge.voiceTranscript { Text("들은 말: " + transcript).font(.caption2).foregroundColor(.secondary) }
                            if bridge.watchQuestionPending { ProgressView("답변 중…").font(.caption2) }
                        }.padding(.bottom, 18)
                    }.padding(.top, 30).accessibilityLabel("컴패니언과 이야기하기")
                }
                HStack(spacing: 5) {
                    Button { page = page == 0 ? 1 : 0 } label: {
                        Image(systemName: page == 0 ? "bubble.left" : "map").font(.system(size: 14, weight: .semibold))
                            .frame(width: 32, height: 28)
                    }.buttonStyle(.plain).accessibilityLabel(page == 0 ? "컴패니언 보기" : "지도 보기")
                    Circle().fill(bridge.reachable ? lime : .gray).frame(width: 4, height: 4)
                        .accessibilityLabel(bridge.reachable ? "iPhone 연결됨" : "iPhone 연결 대기")
                    if guidance?.isSimulation == true {
                        Text("가상").font(.system(size: 8)).foregroundColor(.orange).lineLimit(1).fixedSize()
                    }
                    Spacer()
                    Button { showHeart = true } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "heart.fill").foregroundColor(.pink)
                            Text(heartRate(now: now)).monospacedDigit().lineLimit(1).fixedSize()
                        }.font(.system(size: 12, weight: .semibold)).padding(7)
                    }.buttonStyle(.plain).accessibilityLabel("심박수 크게 보기")
                }.foregroundColor(.white).padding(.horizontal, 8)
                    .background(Color(red: 0.07, green: 0.15, blue: 0.10).opacity(0.82), in: Capsule())
                    .padding(.horizontal, 5)
            }.background(Color(red: 0.07, green: 0.11, blue: 0.08).ignoresSafeArea())
            .sheet(isPresented: $showHeart) {
                TimelineView(.periodic(from: .now, by: 2)) { clock in
                    ScrollView {
                        VStack(spacing: 12) {
                            Image(systemName: "heart.fill").font(.title2).foregroundColor(.pink)
                            Text(heartRate(now: clock.date.timeIntervalSince1970))
                                .font(.system(size: 52, weight: .bold, design: .rounded)).monospacedDigit()
                            Text("bpm").font(.caption).foregroundColor(.secondary)
                            if workout.busy { ProgressView() }
                            Text(workout.status).font(.caption2).foregroundColor(.secondary)
                            Button("닫기") { showHeart = false }.font(.caption)
                        }
                    }
                }
            }
        }
        .task {
            #if targetEnvironment(simulator)
            while !Task.isCancelled {
                if phase == .active { bridge.requestLatestState() }
                do { try await Task.sleep(nanoseconds: 2_000_000_000) } catch { break }
            }
            #endif
        }
        .onAppear {
            if liveSensorsEnabled { workout.setForeground(true) }
            if page == 0 { if liveSensorsEnabled { position.start() } }
            #if DEBUG
            // Screenshot fixtures are opt-in launch arguments, never real sensor readings.
            let args = ProcessInfo.processInfo.arguments
            if args.contains("--watch-screenshot") {
                let now = Date().timeIntervalSince1970
                if let dataset = try? BundledTrailData.ganwolsan(), let segment = dataset.segments.max(by: { $0.points.count < $1.points.count }),
                   let trail = try? dataset.trail(for: segment, reversed: false) {
                    bridge.route = WristRoute(trail: trail)
                    bridge.guidance = WristGuidance(message: "저장한 경로를 따라 이동하세요.", remainingMeters: 1250, timestamp: now, status: "onRoute", coordinate: trail.points[trail.points.count/2], locationTimestamp: now, sessionActive: true)
                }
                if args.contains("--buddy") { page = 1; bridge.watchAnswer = "한 걸음씩 함께 걸어요. 무엇이 궁금해요?" }
                if args.contains("--heart") { showHeart = true }
            }
            #endif
        }
        .onReceive(bridge.$conversation) { conversation in
            guard let conversation, !conversation.question.isEmpty else { return }
            let event = conversation.id + (conversation.pending ? ":pending" : ":complete")
            guard event != displayedConversationEvent else { return }
            displayedConversationEvent = event
            page = 1
            if conversation.answer != nil && !conversation.pending { WKInterfaceDevice.current().play(.notification) }
        }
        .onReceive(bridge.$guidance) { guidance in
            guard let guidance, guidance.isFresh(), let status = guidance.status else { return }
            let changed = status != previousAlert; previousAlert = status
            if changed && ["offRoute", "arrived", "helpRequested"].contains(status) { WKInterfaceDevice.current().play(status == "arrived" ? .success : .notification) }
        }
        .onChange(of: phase) { phase in
            if phase == .active { bridge.requestLatestState() }
            // Inactive also occurs for dictation, permission sheets and wrist lowering.
            // Only a real transition to background ends the measurement session.
            if liveSensorsEnabled, phase != .inactive {
                workout.setForeground(phase == .active)
            }
            if phase == .background { microphone.cancel(); position.stop() }
            if phase == .active && page == 0 { if liveSensorsEnabled { position.start() } }
        }
        .onChange(of: page) { page in microphone.cancel(); if page == 0 { if liveSensorsEnabled { position.start() } } else { position.stop() } }
        .onDisappear { microphone.cancel(); position.stop() }
    }
    private func bestPosition(now: Double) -> (coordinate: Coordinate, accuracy: Double, source: String, fresh: Bool)? {
        #if targetEnvironment(simulator)
        if let guidance = bridge.guidance, guidance.isSimulation == true, guidance.locationIsFresh(now: now), let coordinate = guidance.coordinate {
            return (coordinate, guidance.horizontalAccuracy ?? 5, "가상 재생", true)
        }
        #endif
        var candidates: [(Coordinate, Double, String)] = []
        if let location = position.location, (-5...30).contains(now-location.timestamp.timeIntervalSince1970), (0...1000).contains(location.horizontalAccuracy) {
            candidates.append((Coordinate(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude), location.horizontalAccuracy, "워치"))
        }
        if let guidance = bridge.guidance, guidance.locationIsFresh(now: now), let coordinate = guidance.coordinate {
            candidates.append((coordinate, guidance.horizontalAccuracy ?? 40, "폰"))
        }
        if let best = candidates.min(by: { $0.1 < $1.1 }) { return (best.0, best.1, best.2, true) }
        if let last = position.location, last.timestamp.timeIntervalSince1970 <= now+5, (0...1000).contains(last.horizontalAccuracy) {
            return (Coordinate(latitude: last.coordinate.latitude, longitude: last.coordinate.longitude),last.horizontalAccuracy,"마지막 위치",false)
        }
        return nil
    }
    private func heartRate(now: Double) -> String {
        #if targetEnvironment(simulator)
        if bridge.guidance?.isSimulation == true {
            return bridge.guidance?.freshReplayBPM(now: now).map { String(Int($0.rounded())) } ?? "—"
        }
        #endif
        guard workout.active, let bpm = workout.bpm, let measured = workout.measuredAt,
              (-5...30).contains(now-measured.timeIntervalSince1970) else { return "—" }
        return String(Int(bpm))
    }
}

@MainActor
final class WatchMicrophone: NSObject, ObservableObject, AVAudioRecorderDelegate {
    @Published var recording = false
    @Published var preparing = false
    @Published var error: String?
    private var recorder: AVAudioRecorder?
    private var file: URL?
    private var generation = UUID()
    private var deliver: ((Data) -> Void)?
    func begin(deliver: @escaping (Data) -> Void) {
        guard !recording, !preparing else { return }
        error = nil; preparing = true; generation = UUID(); let token = generation
        requestRecordPermission { allowed in
            Task { @MainActor in
                guard self.generation == token else { return }
                self.preparing = false
                guard allowed else { self.error = "워치 설정에서 마이크를 허용해주세요."; return }
                do {
                    let audio = AVAudioSession.sharedInstance()
                    try audio.setCategory(.record, mode: .default)
                    try audio.setActive(true)
                    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".m4a")
                    self.file = url; self.deliver = deliver
                    let recorder = try AVAudioRecorder(url: url, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 16000, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 16000])
                    self.recorder = recorder; recorder.delegate = self
                    guard recorder.record(forDuration: 15) else { throw CocoaError(.fileWriteUnknown) }
                    self.recording = true
                    WKInterfaceDevice.current().play(.start)
                } catch { self.cancel(); self.error = "녹음을 시작하지 못했어요." }
            }
        }
    }
    // Keep the modern permission API while supporting Series 3 on watchOS 8.
    private func requestRecordPermission(_ completion: @escaping @Sendable (Bool) -> Void) {
        if #available(watchOS 10.0, *) {
            AVAudioApplication.requestRecordPermission(completionHandler: completion)
        } else {
            AVAudioSession.sharedInstance().requestRecordPermission(completion)
        }
    }
    func finish() {
        guard recording else { return }
        recorder?.stop() // delegate delivers the finalized AAC file
    }
    func cancel() {
        generation = UUID(); deliver = nil; preparing = false; recording = false
        recorder?.delegate = nil; recorder?.stop(); recorder = nil
        if let file { try? FileManager.default.removeItem(at: file) }; file = nil
        try? AVAudioSession.sharedInstance().setActive(false)
    }
    nonisolated func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        Task { @MainActor in
            guard self.recorder === recorder else { return }
            let data = self.file.flatMap { try? Data(contentsOf: $0) }
            let deliver = self.deliver
            self.cancel()
            guard flag, let data, !data.isEmpty, data.count <= 50_000 else { self.error = "녹음을 확인하지 못했어요. 짧게 다시 말해주세요."; return }
            WKInterfaceDevice.current().play(.stop)
            deliver?(data)
        }
    }
}
@MainActor
final class WatchPositionService: NSObject, ObservableObject, @preconcurrency CLLocationManagerDelegate {
    @Published var location: CLLocation?
    @Published var status = "GPS 수신 대기"
    private let manager = CLLocationManager()
    private var running = false
    override init() {
        super.init(); manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        manager.distanceFilter = kCLDistanceFilterNone
    }
    func start() {
        running = true
        switch manager.authorizationStatus {
        case .notDetermined: manager.requestWhenInUseAuthorization()
        case .denied, .restricted: status = "위치 권한 필요"
        default: manager.startUpdatingLocation()
        }
    }
    func stop() { running = false; manager.stopUpdatingLocation() }
    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if running { start() }
    }
    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard running, let fix = locations.last, fix.horizontalAccuracy >= 0,
              fix.timestamp > (location?.timestamp ?? .distantPast), CLLocationCoordinate2DIsValid(fix.coordinate) else { return }
        location = fix; status = "GPS 수신 중"
    }
    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) { status = "GPS 수신 대기" }
}

private enum WatchMapResources {
    struct Bounds: Decodable { let westX: Double; let eastX: Double; let northY: Double; let southY: Double }
    static let bounds: Bounds? = WatchTerrain.metadataURL.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(Bounds.self, from: $0) }
    static let image: CGImage? = WatchTerrain.imageURL.flatMap { CGImageSourceCreateWithURL($0 as CFURL, nil) }.flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }
    static let datasets: [TrailDataset] = [try? BundledTrailData.ganwolsan(), try? BundledTrailData.sinbulsan()].compactMap { $0 }
    static let network: [[WatchMapPoint]] = datasets.flatMap { $0.segments.map { $0.points.map(WatchMapGeometry.project) } }
    static let peaks: [(String, WatchMapPoint)] = datasets.flatMap { dataset in
        dataset.pointsOfInterest.filter { $0.name.contains("정상") || $0.name == "간월재" }.map { ($0.name, WatchMapGeometry.project($0.coordinate)) }
    }
}

struct WatchRouteMap: View {
    let route: WristRoute?
    let current: Coordinate?
    var accuracy: Double?
    var isFresh = true
    var locationStatus = "GPS 수신 대기"
    var refresh: () -> Void = {}
    @State private var center = WatchMapPoint(x: (129.04+180)/360, y: 0.3942)
    @State private var zoom = 13.0
    @State private var following = false
    @State private var drag = CGSize.zero
    @FocusState private var crownFocused: Bool
    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let width = 1 / pow(2, zoom)
            ZStack {
                Color(red: 0.88, green: 0.91, blue: 0.83)
                Canvas { context, size in
                    func screen(_ point: WatchMapPoint) -> CGPoint {
                        CGPoint(x: (point.x-center.x)/width*size.width+size.width/2+drag.width,
                                y: (point.y-center.y)/width*size.width+size.height/2+drag.height)
                    }
                    if let bounds = WatchMapResources.bounds, let image = WatchMapResources.image {
                        let top = screen(.init(x: bounds.westX, y: bounds.northY)), bottom = screen(.init(x: bounds.eastX, y: bounds.southY))
                        context.draw(Image(decorative: image, scale: 1), in: CGRect(x: top.x, y: top.y, width: bottom.x-top.x, height: bottom.y-top.y))
                    }
                    for points in WatchMapResources.network {
                        var path = Path(); path.addLines(points.map(screen))
                        context.stroke(path, with: .color(Color(red: 0.38, green: 0.50, blue: 0.34).opacity(0.42)), style: StrokeStyle(lineWidth: 1, lineCap: .round))
                    }
                    if let route, route.points.count > 1 {
                        let points = route.points.map { screen(WatchMapGeometry.project($0)) }
                        var path = Path(); path.addLines(points)
                        context.stroke(path, with: .color(.white), style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
                        context.stroke(path, with: .color(Color(red: 0.12, green: 0.39, blue: 0.29)), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                        if let first = points.first { context.fill(Path(ellipseIn: CGRect(x: first.x-3, y: first.y-3, width: 6, height: 6)), with: .color(.white)) }
                        if let last = points.last { context.draw(Text(Image(systemName: "flag.fill")).foregroundColor(.brown), at: last) }
                    }
                    for (name, point) in WatchMapResources.peaks {
                        let p = screen(point)
                        guard CGRect(origin: .zero, size: size).insetBy(dx: 12, dy: 24).contains(p) else { continue }
                        context.draw(Text(name).font(.system(size: 9, weight: .semibold)).foregroundColor(Color(red: 0.18, green: 0.31, blue: 0.21)), at: p)
                    }
                    if let current {
                        let p = screen(WatchMapGeometry.project(current))
                        let visible = CGRect(origin: .zero, size: size).insetBy(dx: 12, dy: 20).contains(p)
                        if visible {
                            let metersPerPixel = width*40075016.686*cos(current.latitude * .pi/180)/size.width
                            let radius = min(60, max(7, (accuracy ?? 10)/metersPerPixel))
                            context.fill(Path(ellipseIn: CGRect(x: p.x-radius, y: p.y-radius, width: radius*2, height: radius*2)), with: .color(.blue.opacity(0.14)))
                            context.fill(Path(ellipseIn: CGRect(x: p.x-7, y: p.y-7, width: 14, height: 14)), with: .color(.white))
                            context.fill(Path(ellipseIn: CGRect(x: p.x-5, y: p.y-5, width: 10, height: 10)), with: .color(isFresh ? .blue : .gray))
                        } else {
                            let edge = CGPoint(x: min(max(p.x, 15),size.width-15), y: min(max(p.y, 32),size.height-44))
                            context.draw(Text(Image(systemName: "location.fill")).foregroundColor(isFresh ? .blue : .gray), at: edge)
                        }
                    }
                    let latitude = current?.latitude ?? 35.55
                    let meters = width*40075016.686*cos(latitude * .pi/180)*40/size.width
                    var scale = Path(); scale.move(to: CGPoint(x: 10,y: size.height-12)); scale.addLine(to: CGPoint(x: 50,y: size.height-12))
                    context.stroke(scale, with: .color(.black.opacity(0.65)), lineWidth: 2)
                    context.draw(Text(meters >= 1000 ? String(format: "%.1fkm",meters/1000) : String(format: "%.0fm",meters)).font(.system(size: 7)).foregroundColor(.black), at: CGPoint(x: 30, y: size.height-22))
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 6).onChanged { value in following = false; drag = value.translation }.onEnded { value in
                    center.x -= value.translation.width/size.width*width
                    center.y -= value.translation.height/size.width*width
                    drag = .zero
                })
                VStack {
                    HStack {
                        Text("N ↑").font(.system(size: 9, weight: .bold))
                        Spacer()
                        Text(locationStatus).font(.system(size: 8)).lineLimit(1)
                    }.foregroundColor(.black.opacity(0.7)).padding(8).background(.white.opacity(0.6)).padding(.top, 86)
                    Spacer()
                    HStack(spacing: 5) {
                        Spacer()
                        mapButton("minus", label: "지도 축소") { zoom = max(10,zoom-0.5); crownFocused = true }
                        mapButton("plus", label: "지도 확대") { zoom = min(18,zoom+0.5); crownFocused = true }
                        mapButton(following ? "location.fill" : "location", label: "내 위치로 이동") {
                            refresh(); following = true; zoom = max(zoom,14)
                            if let current { center = WatchMapGeometry.project(current) }
                            crownFocused = true
                        }
                        mapButton("arrow.up.left.and.arrow.down.right", label: "전체 코스 보기") { fit(size); crownFocused = true }
                    }.padding(7).padding(.bottom, 10)
                }
                if let current, let bounds = WatchMapResources.bounds {
                    let p = WatchMapGeometry.project(current)
                    if p.x < bounds.westX || p.x > bounds.eastX || p.y < bounds.northY || p.y > bounds.southY {
                        Text("저장 지도 범위 밖").font(.system(size: 9)).foregroundColor(.black).padding(6).background(.white.opacity(0.9), in: Capsule())
                    }
                }
            }
            .clipped()
            .focusable().focused($crownFocused)
            .digitalCrownRotation($zoom, from: 10, through: 18, by: 0.25, sensitivity: .low, isContinuous: false, isHapticFeedbackEnabled: true)
            .onAppear { fit(size); crownFocused = true }
            .onChange(of: route?.id) { _ in fit(size) }
            .onChange(of: current) { point in if following, let point { center = WatchMapGeometry.project(point) } }
        }.accessibilityLabel("오프라인 지형도. 크라운으로 확대하거나 지도를 드래그해 이동하세요.")
    }
    private func fit(_ size: CGSize) {
        following = false
        if let fit = WatchMapGeometry.fit(route?.points ?? [], aspectRatio: size.width/max(size.height,1)) { center = fit.center; zoom = fit.zoom }
        else if let current { center = WatchMapGeometry.project(current); zoom = 14; following = true }
        else if let bounds = WatchMapResources.bounds { center = .init(x: (bounds.westX+bounds.eastX)/2, y: (bounds.northY+bounds.southY)/2); zoom = 12 }
    }
    private func mapButton(_ icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: icon).font(.system(size: 11,weight: .semibold)).foregroundColor(Color(red:0.12,green:0.29,blue:0.20)).frame(width: 28,height: 28).background(.white.opacity(0.94),in:Circle()) }
            .buttonStyle(.plain).accessibilityLabel(label)
    }
}
struct WatchBuddy: View {
    private let rows = ["........g.......","........gg......",".......ggg......",".....tttttt.....","....tttttttt....","...tttttttttt...","..tttttttttttt..","..tttwwttwwttt..",".ttttwDttwDtttt.",".tttttttttttttt.","..tttDDDDDDttt..","..tttDDDDDDttt..","...tttttttttt...","....tttttttt....","....llllllll....",".....ll..ll....."]
    var body: some View {
        Canvas { context,size in
            let palette: [Character: Color] = ["g":Color(red:0.43,green:0.70,blue:0.40),"t":Color(red:0.12,green:0.69,blue:0.72),"D":Color(red:0.08,green:0.32,blue:0.30),"l":Color(red:0.49,green:0.82,blue:0.73),"w":.white]
            let unit = min(size.width,size.height)/16
            for (y,row) in rows.enumerated() {
                for (x,pixel) in row.enumerated() {
                    if let color = palette[pixel] {
                        context.fill(Path(CGRect(x:CGFloat(x)*unit,y:CGFloat(y)*unit,width:unit,height:unit)),with:.color(color))
                    }
                }
            }
        }
    }
}
