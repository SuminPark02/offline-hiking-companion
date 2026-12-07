import SwiftUI
import Combine
import UniformTypeIdentifiers
import UIKit
import HikingCore
import HikingLLM

@MainActor
struct GuidanceDetailsView: View {
    let details: [GuidanceDetail]
    var body: some View {
        DisclosureGroup("상세 안내 · 조건과 출처") {
            ForEach(Array(details.filter { $0.isFootnote != true }.enumerated()), id: \.offset) { _, detail in
                VStack(alignment: .leading, spacing: 4) {
                    Text(detail.title).font(.caption.weight(.semibold))
                    Text(detail.text).font(.caption).textSelection(.enabled)
                }.padding(.vertical, 5)
            }
            let footnotes = details.filter { $0.isFootnote == true }
            if !footnotes.isEmpty {
                Divider().padding(.top, 8)
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(footnotes.enumerated()), id: \.offset) { _, detail in
                        Text(detail.title).fontWeight(.medium)
                        Text(detail.text).textSelection(.enabled)
                    }
                }.font(.caption2).foregroundStyle(.secondary).padding(.top, 4)
            }
        }.font(.caption)
    }
}

/// Isolated Q&A sandbox: fixture inputs never replace real GPS, records, or Watch state.
@MainActor
struct VirtualHikeQAView: View {
    @ObservedObject var model: HikeModel
    @State private var pack: VirtualHikePack?
    @State private var selectedID = ""
    @State private var draft = ""
    @State private var runtime = QwenRuntime()
    @State private var reply: GuidanceReply?
    @State private var errorMessage: String?
    @State private var preparing = true
    @State private var running = false
    @State private var elapsed: Double?
    @State private var queryTask: Task<Void, Never>?
    @State private var lastAsked = ""
    private var selected: VirtualHikeCase? { pack?.cases.first { $0.id == selectedID } }
    var body: some View {
        Form {
            Section {
                Label("가상 산행 · 실제 측정값 아님", systemImage: "testtube.2")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.orange)
                Text("간월산의 저장된 등산로 위에 만든 고정 시점입니다. 위치·고도·심박수·걸음 수·배터리는 모두 실험용 값이에요.").font(.caption)
            }
            if let pack, let selected {
                Section("산행 상황 선택") {
                    Picker("상황", selection: $selectedID) {
                        ForEach(pack.cases) { item in Text(item.title).tag(item.id) }
                    }.disabled(running || preparing)
                }
                Section("간월산 가상 위치") {
                    TrailMapView(trail: pack.trail, samples: [], current: selected.request(question: "").sensor,
                                 mapFolder: model.mapFolder, follow: false, recenterID: pack.cases.firstIndex(where: { $0.id == selectedID }) ?? 0)
                        .frame(height: 210).listRowInsets(EdgeInsets())
                    let context = selected.context
                    LabeledContent("경로 상태", value: context.navigation.message)
                    LabeledContent("가상 고도", value: context.sensor?.coordinate.elevation.map { String(format: "%.0f m", $0) } ?? "없음")
                    LabeledContent("선택 구간 끝까지", value: context.navigation.remainingMeters.map { String(format: "%.0f m", $0) } ?? "확인 불가")
                    LabeledContent("가상 심박수", value: context.heartRate.map { String(format: "%.0f bpm", $0) } ?? "없음")
                    LabeledContent("가상 걸음 수", value: context.steps.map { "\($0)걸음" } ?? "없음")
                    LabeledContent("가상 배터리", value: context.batteryPercent.map { "\($0)%" } ?? "없음")
                    if let sample = context.sensor {
                        LabeledContent("위치 관측 지연", value: String(format: "%.0f초", context.timestamp - sample.timestamp))
                        LabeledContent("GPS 수평 오차", value: String(format: "±%.0f m", sample.horizontalAccuracy))
                    }
                }
                Section("질문") {
                    TextField("이 상황에서 궁금한 점", text: $draft, axis: .vertical).lineLimit(2...5)
                        .disabled(running || preparing)
                    Text("예시 질문을 그대로 쓰거나 ‘발목을 삐끗했어’처럼 직접 바꿔 물어볼 수 있어요. 상황을 바꾸면 이 화면의 대화 상태가 초기화돼요.").font(.caption).foregroundStyle(.secondary)
                    Button("가상 데이터로 질문하기") { ask(selected) }
                        .disabled(running || preparing || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if running {
                        ProgressView("기기 안에서 답변 확인 중…")
                        Button("질문 취소") { queryTask?.cancel() }
                    }
                    Text(GanwolV7.modelName + " · 로컬 RAG").font(.caption2).foregroundStyle(.secondary)
                }
            }
            if let reply {
                Section("가상 산행 답변") {
                    Text("질문: " + lastAsked).font(.caption).foregroundStyle(.secondary)
                    Text(reply.text).textSelection(.enabled)
                    if let source = reply.source { Text("가상 입력 · " + source).font(.caption2).foregroundStyle(.secondary) }
                    if let elapsed { Text(String(format: "응답 대기 %.2f초", elapsed)).font(.caption) }
                    if let details = reply.details, !details.isEmpty { GuidanceDetailsView(details: details) }
                    Button("이 화면의 대화 초기화") {
                        preparing = true
                        Task { await runtime.resetConversation(); replyReset(); preparing = false }
                    }.disabled(running)
                }
            }
            if let errorMessage { Text(errorMessage).font(.caption).foregroundStyle(.red) }
            if preparing { ProgressView("가상 입력 준비 중…") }
        }
        .navigationTitle("간월산 가상 Q&A").navigationBarTitleDisplayMode(.inline)
        .task {
            do {
                await QwenRuntime.shared.unload()
                pack = try VirtualHikePack.bundled()
                selectedID = pack?.cases.first?.id ?? ""
            } catch { errorMessage = "가상 산행 데이터를 읽을 수 없어요."; preparing = false }
        }
        .task(id: selectedID) {
            guard let selected else { return }
            preparing = true
            await runtime.resetConversation()
            draft = selected.question; replyReset(); preparing = false
        }
        .onDisappear {
            queryTask?.cancel()
            Task { await runtime.unload() }
        }
    }
    private func replyReset() { reply = nil; elapsed = nil; errorMessage = nil; lastAsked = "" }
    private func ask(_ selected: VirtualHikeCase) {
        let question = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !running, !preparing, !question.isEmpty else { return }
        guard question.count <= 320 else { errorMessage = "질문을 320자 이내로 나눠 입력해주세요."; return }
        running = true; replyReset(); lastAsked = question
        let context = selected.request(question: question)
        queryTask = Task { @MainActor in
            let start = ProcessInfo.processInfo.systemUptime
            defer { running = false; queryTask = nil }
            do {
                let result = try await QwenCompanionProvider(runtime: runtime).answer(context)
                try Task.checkCancellation()
                reply = result; elapsed = ProcessInfo.processInfo.systemUptime - start
            } catch is CancellationError { errorMessage = "가상 질문을 취소했어요." }
            catch { errorMessage = "가상 질문을 처리하지 못했어요. 다시 시도해주세요." }
        }
    }
}

private struct BuddyOverlayHeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 64
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

@MainActor
struct HikingView: View {
    @ObservedObject var model: HikeModel
    @ObservedObject var sensors: SensorService
    @ObservedObject var bridge: WatchBridge
    @StateObject private var voice = VoiceService()
    @State private var question = ""
    @State private var foreground = true
    @AppStorage("speakBuddyAnswers") private var speakAnswers = false
    @FocusState private var questionFocused: Bool
    @Environment(\.scenePhase) private var scenePhase
    @State private var importing = false
    @State private var settings = false
    @State private var follow = true
    @State private var showHikeOverview = false
    @State private var buddyOverlayHeight: CGFloat = 64
    @State private var recenterID = 0
    @State private var showRouteHelp = false
    @State private var showCourses = false
    @State private var overviewID = 0
    @State private var showingGanwolMap = false
    @State private var displayedMountain: TrailDataset?
    @State private var showMapChooser = false
    private var activeMountain: TrailDataset? { displayedMountain ?? model.selectedMountain }
    @State private var now = Date().timeIntervalSince1970
    private let clock = Timer.publish(every: 1, on: .main, in: .common).autoconnect()
    private let ink = Color(red: 0.12, green: 0.22, blue: 0.17)
    private let forest = Color(red: 0.17, green: 0.39, blue: 0.27)
    private let paper = Color(red: 0.98, green: 0.985, blue: 0.96)

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    header.padding(.horizontal, 22).padding(.top, 12)
                    if model.virtualHikeEnabled {
                        Label("가상 경로 · \(model.virtualPlaybackLabel) · \(Int(model.virtualHikeSpeed))배속", systemImage: "testtube.2")
                            .font(.caption.weight(.semibold)).foregroundStyle(.orange)
                            .padding(.horizontal, 22).padding(.top, 8)
                    }
                    Color.clear.frame(height: 12)
                    mapSection
                    controls.padding(.horizontal, 20).padding(.top, -32)
                    questionSection.padding(.horizontal, 20).padding(.top, 14).id("buddy-question")
                    sensorDetails.padding(.horizontal, 20).padding(.top, 10)
                    Color.clear.frame(height: 14)
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .background(paper.ignoresSafeArea())
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $settings) { SettingsView(model: model) }
            .sheet(isPresented: $showCourses) { MountainCoursesView(model: model, didChoose: { showMountain($0) }) }
            .confirmationDialog("볼 산을 선택하세요", isPresented: $showMapChooser, titleVisibility: .visible) {
                ForEach(model.allMountains, id: \.id) { mountain in
                    Button(mountain.title + " 지도") { showMountain(mountain) }
                }
                Button("취소", role: .cancel) {}
            }
            .task { await model.prepareCourses() }
            .sheet(item: $model.finishedGuidance, onDismiss: { model.dismissFinishedGuidance() }) { completed in
                GuidanceFinishedView(model: model, completed: completed)
            }
            .onChange(of: model.record?.id) { _, id in
                showHikeOverview = false
                if id != nil {
                    follow = true
                    recenterID += 1
                    sensors.refreshLocation()
                }
            }
            .onChange(of: model.selected?.id) { _, _ in
                follow = model.record != nil
                showHikeOverview = false
                if model.record != nil { recenterID += 1 }
                if let mountain = model.selectedMountain { displayedMountain = mountain; showingGanwolMap = true }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [UTType(filenameExtension: "gpx") ?? .xml, .xml]) { result in
                switch result {
                case .success(let url): model.importGPX(url)
                case .failure(let error): model.errorMessage = error.localizedDescription
                }
            }
            .alert("확인이 필요합니다", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
                Button("확인") { model.errorMessage = nil }
            } message: { Text(model.errorMessage ?? "") }
            .alert("산행 안전 알림", isPresented: Binding(get: { model.safetyAlert != nil }, set: { if !$0 { model.acknowledgeSafetyAlert() } })) {
                Button("확인") { model.acknowledgeSafetyAlert() }
            } message: { Text(model.safetyAlert ?? "") }
            .alert("GPX가 뭐예요?", isPresented: $showRouteHelp) {
                Button("알겠어요", role: .cancel) {}
            } message: {
                Text("등산로의 좌표를 순서대로 저장한 경로 파일이에요. 가져오면 지도에 따라갈 길이 표시되고 남은 거리와 경로 이탈을 확인할 수 있어요. 파일이 없어도 내 위치·고도·걸음 수를 확인할 수 있어요. 간월산·신불산 코스는 앱에 들어 있어요.")
            }
            .task { if scenePhase == .active { sensors.startPreview() } }
            .onChange(of: scenePhase) { _, phase in
                foreground = phase == .active
                if phase == .active { sensors.startPreview() }
                else { sensors.pausePreview() }
                if phase == .background { voice.stopAll(); model.releaseModelMemory() }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in model.releaseModelMemory() }
            .onReceive(clock) { now = $0.timeIntervalSince1970 }
            .onReceive(voice.$transcript) { if !$0.isEmpty { question = String($0.prefix(500)) } }
            .onDisappear { voice.stopAll() }
        }
        .tint(forest)
        .preferredColorScheme(.light)
    }

    private func showMountain(_ mountain: TrailDataset) {
        guard model.record == nil else { return }
        if model.selectedMountain?.id != mountain.id { model.selected = nil }
        displayedMountain = mountain; showingGanwolMap = true; follow = false; overviewID += 1
    }
    private var header: some View {
        HStack(spacing: 8) {
            Text(activeMountain?.title ?? "Trail")
                .font(.system(size: 22, weight: .bold)).foregroundStyle(ink).lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 4)
            Label(model.mapFolder == nil ? "온라인" : "오프라인", systemImage: model.mapFolder == nil ? "map" : "wifi.slash")
                .font(.system(size: 10, weight: .bold)).padding(.horizontal, 10).padding(.vertical, 10)
                .background(Color(red: 0.86, green: 0.91, blue: 0.82), in: RoundedRectangle(cornerRadius: 9))
            Button { settings = true } label: { Image(systemName: "slider.horizontal.3").font(.subheadline).frame(width: 30, height: 36) }
                .accessibilityLabel("지도와 서버 설정")
        }
    }
    private var mapSection: some View {
        ZStack(alignment: .topLeading) {
            TrailMapView(trail: model.selected, samples: model.record?.samples ?? [], current: model.lastSample, mapFolder: model.mapFolder, follow: follow, recenterID: recenterID, onInteraction: { follow = false; showHikeOverview = false }, dataset: (model.selected != nil || showingGanwolMap) ? activeMountain : nil, overviewID: overviewID, hikeOverview: showHikeOverview, topContentInset: buddyOverlayHeight + 70, bottomContentInset: 180)
                .frame(height: 480 + buddyOverlayHeight + 12)
                .overlay(Color(red: 0.66, green: 0.73, blue: 0.47).opacity(0.07).allowsHitTesting(false))
            guidanceCard
                .background(GeometryReader { geometry in
                    Color.clear.preference(key: BuddyOverlayHeightKey.self, value: geometry.size.height)
                })
                .padding(.horizontal, 18).padding(.top, 12)
                .onPreferenceChange(BuddyOverlayHeightKey.self) { buddyOverlayHeight = $0 }
            HStack(spacing: 6) {
                Image(systemName: positionIsFresh ? "location.fill" : "location.slash")
                Text(model.virtualHikeEnabled ? "가상 위치" : positionIsFresh ? "내 위치" : "위치 확인 중")
                if positionIsFresh, let sample = model.lastSample { Text("±\(Int(sample.horizontalAccuracy)) m").foregroundStyle(.secondary) }
            }.font(.system(size: 10,weight: .medium))
            .padding(9).background(paper.opacity(0.94),in:Capsule())
            .padding(.horizontal, 12).padding(.top, buddyOverlayHeight + 24)
            if let manifest = model.mapManifest, let coordinate = model.lastSample?.coordinate, !manifest.contains(coordinate) {
                Text("내 위치는 저장 지도 범위 밖이에요")
                    .font(.caption2).padding(8).background(paper.opacity(0.95), in: Capsule())
                    .frame(maxWidth: .infinity, alignment: .center).padding(.top, buddyOverlayHeight + 66)
            }
            if model.record != nil {
                HStack(spacing: 6) {
                    Circle().fill(forest).frame(width: 5, height: 5)
                    Text("코스")
                    Circle().fill(.orange).frame(width: 5, height: 5)
                    Text("지나온 길")
                }
                .font(.system(size: 9, weight: .medium))
                .padding(8).background(paper.opacity(0.9), in: Capsule())
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.horizontal, 12).padding(.top, buddyOverlayHeight + 24)
            }
            VStack {
                Spacer()
                HStack {
                    Button {
                        if model.record != nil {
                            follow = false; showHikeOverview = true
                        } else { showMapChooser = true }
                    } label: {
                        Label(model.record != nil ? "산행 전체" : "지도", systemImage: "map").font(.caption.weight(.semibold))
                            .padding(11).background(paper, in: Capsule())
                    }.disabled(model.preparingCourses).padding(.leading, 16)
                    Spacer()
                    Button {
                        showHikeOverview = false; follow = true; recenterID += 1; sensors.refreshLocation()
                    } label: {
                        Image(systemName: follow ? "location.fill" : "location")
                            .font(.system(size: 18, weight: .semibold)).frame(width: 46, height: 46)
                            .background(paper, in: Circle()).shadow(color: ink.opacity(0.15), radius: 8, y: 3)
                    }.accessibilityLabel("내 위치로 지도 이동")
                }.padding(.trailing, 16)
                measurements
                    .padding(.horizontal, 12).padding(.vertical, 9)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.white.opacity(0.35)))
                    .padding(.horizontal, 16)
                    .allowsHitTesting(false)
            }.padding(.bottom, 40)
        }
        .foregroundStyle(ink)
    }
    private var guidanceCard: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(uiImage: TrailPixelArt.buddyImage).interpolation(.none).resizable().scaledToFit()
                .frame(width: 32, height: 34).accessibilityLabel("트레일 버디")
            VStack(alignment: .leading, spacing: 4) {
                Text("TRAIL BUDDY").font(.system(size: 9, weight: .bold)).foregroundStyle(forest)
                Text(compactGuidance).font(.system(size: 13, weight: .medium))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(ink).padding(11).frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
        .background(model.navigation.status == "offRoute" ? Color(red: 0.99, green: 0.91, blue: 0.84) : Color(red: 0.93, green: 0.96, blue: 0.88), in: RoundedRectangle(cornerRadius: 15))
    }
    private var compactGuidance: String {
        if sensors.locationDenied && !model.virtualHikeEnabled { return "위치 권한을 확인해 주세요." }
        if model.record != nil { return guidanceMessage }
        return model.selected == nil ? "어떤 코스를 걸어볼까요?" : "코스가 준비됐어요."
    }
    private var measurements: some View {
        HStack(alignment: .top, spacing: 10) {
            if let bpm = currentHeartRate {
                metric(model.virtualHikeEnabled ? "심박수 (재생)" : "심박수 (watch)", value: "\(Int(bpm.rounded()))",
                    unit: model.heartRateReference(now: now).map { String(format: "bpm · %.0f%%", $0.percentOfEstimatedMaximum) } ?? "bpm",
                    icon: "heart.fill", highlighted: true)
                Rectangle().fill(ink.opacity(0.12)).frame(width: 0.5, height: 40).padding(.top, 8)
            }
            metric(model.virtualHikeEnabled ? "가상 걸음" : sensors.running ? "걸음" : "오늘 걸음", value: model.displayedSteps.map { $0.formatted() } ?? "—", unit: model.displayedSteps == nil ? sensors.stepStatus : "걸음", icon: "figure.walk")
            Rectangle().fill(ink.opacity(0.12)).frame(width: 0.5, height: 40).padding(.top, 8)
            metric("고도", value: altitude, unit: altitudeUnit, icon: "mountain.2")
            Rectangle().fill(ink.opacity(0.12)).frame(width: 0.5, height: 40).padding(.top, 8)
            metric("남은 거리", value: model.navigation.remainingMeters.map(distance) ?? "—", unit: remainingUnit, icon: "flag")
        }
    }
    private var currentHeartRate: Double? {
        model.displayedHeartRate(now: now)
    }
    private var questionSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            questionContent
        }.foregroundStyle(ink)
    }
    private var questionContent: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 8) {
                Menu {
                    Menu("예시 질문", systemImage: "text.bubble") {
                        ForEach(["지금 페이스 어때?"], id: \.self) { example in
                            Button(example) {
                                question = example
                                questionFocused = true
                            }
                        }
                    }
                    Toggle("답변 읽기",isOn:$speakAnswers)
                    Button("새 대화 시작 · 보고 상태 초기화") { Task { await model.resetConversation() } }
                        .disabled(model.answering || model.performanceRunning)
                    if voice.isSpeaking { Button("읽기 중지") { voice.stopSpeaking() } }
                } label: { Image(systemName:"ellipsis").frame(width:24,height:34) }.accessibilityLabel("대화 옵션")
                TextField("버디에게 질문…", text: $question, axis: .vertical)
                    .focused($questionFocused)
                    .font(.subheadline).lineLimit(1...4).submitLabel(.send)
                    .textFieldStyle(.plain)
                    .frame(minHeight: 34, alignment: .center)
                    .disabled(voice.isListening).onSubmit { submitQuestion() }
                    .onChange(of: question) { _, value in if value.count > 500 { question = String(value.prefix(500)) } }
                Button {
                    if voice.isListening || voice.isPreparing { voice.stopListening() }
                    else { voice.startListening() }
                } label: { Image(systemName: voice.isListening ? "stop.circle.fill" : "mic.fill").font(.title3).foregroundStyle(voice.isListening ? .red : forest).frame(width: 34,height: 34) }
                    .accessibilityLabel(voice.isListening ? "음성 입력 종료" : "음성으로 질문 입력")
                Button { submitQuestion() } label: { Image(systemName: "arrow.up.circle.fill").font(.title2).frame(width: 34,height: 34) }
                    .disabled(question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.answering || voice.isListening || voice.isPreparing)
                    .accessibilityLabel("질문 보내기")
            }.padding(12).background(.white, in: RoundedRectangle(cornerRadius: 14))
            if voice.isPreparing { Text("권한 확인 중…").font(.caption2) }
            if voice.isListening { Text("듣는 중 · 눌러서 종료").font(.caption2).foregroundStyle(forest) }
            if let error = voice.errorMessage { Text(error).font(.caption2).foregroundStyle(.secondary) }
            ForEach(Array(model.messages.suffix(2))) { message in
                HStack {
                    if message.isUser { Spacer(minLength: 24) }
                    VStack(alignment: .leading, spacing: 5) {
                        Text(message.isUser ? "나" : "TRAIL BUDDY").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
                        Text(message.text).font(.subheadline).textSelection(.enabled)
                        if let source = message.source { Text(source).font(.caption2).foregroundStyle(.secondary) }
                        if let details = message.details, !details.isEmpty {
                            GuidanceDetailsView(details: details)
                        }
                        if !message.isUser {
                            Button { voice.speak(message.text) } label: { Image(systemName: "speaker.wave.2").font(.caption) }.accessibilityLabel("답변 읽기")
                        }
                    }
                    .padding(12).background(message.isUser ? forest.opacity(0.09) : Color.white.opacity(0.75), in: RoundedRectangle(cornerRadius: 12))
                    if !message.isUser { Spacer(minLength: 24) }
                }
            }
            if model.answering { ProgressView("답변 확인 중…").font(.caption) }
        }.foregroundStyle(ink)
    }
    private func submitQuestion() {
        let submitted = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !submitted.isEmpty, !model.answering, !voice.isListening, !voice.isPreparing else { return }
        question = ""; voice.stopSpeaking()
        Task { @MainActor in
            if let answer = await model.answerQuestion(submitted), speakAnswers, foreground, !voice.isListening, !voice.isPreparing { voice.speak(answer) }
        }
    }
    private var buddyTitle: String {
        if model.navigation.status == "offRoute" { return "잠깐, 경로를 확인해요." }
        if model.navigation.status == "arrived" { return "선택한 구간 끝에 도착했어요!" }
        if model.record != nil { return "한 걸음씩, 함께 걸어요." }
        return model.selected == nil ? "어떤 길을 걸어볼까요?" : "준비되면 함께 출발해요!"
    }
    private var sensorDetails: some View {
        VStack(alignment: .leading,spacing: 6) {
            if model.record != nil {
                HStack {
                    Label(elapsed,systemImage:"clock")
                    Spacer()
                    Text("이동 \(distance(model.traveledMeters)) km")
                }.font(.caption).foregroundStyle(.secondary)
            }
            if sensors.locationDenied {
                Button("위치 권한 설정") {
                    if let url = URL(string:UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }.font(.caption)
            }
            if let issue = sensors.motionIssue {
                Button("걸음 수 설정 확인") {
                    if let url = URL(string:UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }.font(.caption).accessibilityHint(issue)
            }
        }
    }
    private var controls: some View {
        VStack(spacing: 4) {
            HStack(spacing: 8) {
                Text(model.selected?.name ?? "산행 코스를 선택해주세요")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(ink.opacity(0.75)).lineLimit(1)
                if model.record != nil {
                    Spacer(minLength: 0)
                    Label("경과 \(elapsed)", systemImage: "clock")
                        .font(.caption2).monospacedDigit().foregroundStyle(.secondary)
                        .fixedSize()
                }
            }
            HStack(alignment: .center, spacing: 20) {
                Button { showCourses = true } label: {
                    VStack(spacing: 4) {
                        Image(systemName: "map")
                            .font(.system(size: 18, weight: .medium))
                            .frame(width: 44, height: 44)
                            .background(forest.opacity(0.07), in: Circle())
                        Text(model.selected == nil ? "코스 선택" : "코스 변경")
                            .font(.caption2)
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.plain)
                .disabled(model.record != nil)
                Button {
                    if model.virtualHikeSelected { Task { await model.toggleVirtualPlayback() } }
                    else if model.record != nil { model.finishGuidance() }
                    else if model.selected == nil { showCourses = true }
                    else { model.startGuidance() }
                } label: {
                    ZStack {
                        Circle().strokeBorder(forest.opacity(0.12), lineWidth: 1.5)
                        Circle()
                            .fill(LinearGradient(colors: [forest, Color(red: 0.10, green: 0.29, blue: 0.20)], startPoint: .topLeading, endPoint: .bottomTrailing))
                            .padding(5)
                            .shadow(color: forest.opacity(0.20), radius: 5, x: 0, y: 2)
                        Image(systemName: model.virtualHikeSelected ? (model.virtualHikePlaying ? "pause.fill" : "play.fill") : model.record != nil ? "stop.fill" : "play.fill")
                            .font(.system(size: model.record != nil ? 18 : 22, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    .frame(width: 64, height: 64)
                    .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .disabled(model.virtualHikePreparing || model.virtualHikeSeeking || (model.virtualHikeSelected && model.answering))
                .accessibilityLabel(model.virtualHikeSelected ? (model.virtualHikePlaying ? "가상 산행 일시정지" : "가상 산행 재생") : model.record != nil ? "산행 종료" : model.selected == nil ? "산행 코스 선택" : "산행 시작")
                Menu {
                    Button("도움 필요 알림", systemImage: "exclamationmark.triangle") { model.requestHelp() }
                    Button("GPX 가져오기",systemImage:"square.and.arrow.down") { importing=true }.disabled(model.record != nil)
                    Button("GPX란?") { showRouteHelp=true }
                    if !model.trails.isEmpty {
                        Picker("저장한 코스",selection:Binding(get:{model.selected?.id ?? ""},set:{ id in
                            model.selected = model.trails.first { $0.id == id }
                            displayedMountain = model.selectedMountain
                            showingGanwolMap = displayedMountain != nil
                            if model.selected == nil {
                                follow = true
                                recenterID += 1
                            }
                        })) {
                            Text("선택 안 함").tag("")
                            ForEach(model.trails) { Text($0.name).tag($0.id) }
                        }.disabled(model.record != nil)
                    }
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 18, weight: .semibold))
                            .frame(width: 44, height: 44)
                            .background(forest.opacity(0.07), in: Circle())
                        Text("더 보기").font(.caption2)
                    }
                    .frame(maxWidth: .infinity)
                }
                .accessibilityLabel("코스 옵션")
            }
            Text(model.virtualHikeSelected ? (model.virtualHikePlaying ? "가상 산행 일시정지" : "가상 산행 재생") : model.record != nil ? "산행 종료" : model.selected == nil ? "코스 선택 후 시작" : "산행 시작")
                .font(.caption.weight(.semibold)).foregroundStyle(ink)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
        .background(.white, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(forest.opacity(0.09)))
    }
    private var positionIsFresh: Bool {
        guard let sample = model.lastSample else { return false }
        return (-5...30).contains(now-sample.timestamp) && sample.horizontalAccuracy <= 40
    }
    private var altitude: String {
        guard let reading = AltitudeReadout.from(model.lastSample, now: now) else { return "—" }
        return String(format: "%.0f", reading.meters)
    }
    private var altitudeUnit: String {
        guard let reading = AltitudeReadout.from(model.lastSample, now: now) else {
            return sensors.locationDenied ? "위치 권한 필요" : "GPS 고도 수신 대기"
        }
        return String(format: "m · ±%.0fm", ceil(reading.accuracyMeters))
    }
    private var remainingUnit: String {
        if model.navigation.remainingMeters != nil { return "km" }
        if sensors.locationDenied { return "위치 권한 필요" }
        if model.record == nil { return "안내 시작 후 표시" }
        return model.navigation.status == "uncertain" ? "GPS 정확도 확인" : "GPS 수신 대기"
    }
    private var guidanceIcon: String {
        if model.navigation.status == "offRoute" { return "arrow.uturn.backward" }
        if model.navigation.status == "arrived" { return "flag.checkered" }
        return model.record == nil ? "leaf" : "location.north.line"
    }
    private var guidanceMessage: String {
        if sensors.locationDenied { return "위치 권한을 허용하면 지도에서 내 위치와 고도를 볼 수 있어요." }
        if model.record == nil {
            return model.selected == nil ? "간월산·신불산 코스를 골라보세요. 현재 위치에 맞춰 함께 안내할게요." : "코스가 준비됐어요. 안내를 시작하면 남은 거리와 경로 이탈을 알려드릴게요."
        }
        return model.guidance.isEmpty ? model.navigation.message : model.guidance
    }
    private var elapsed: String {
        guard let record = model.record else { return "0:00" }
        let seconds = Int(max(0, model.virtualHikeEnabled ? model.virtualPaceElapsed : now-record.startedAt))
        return String(format: "%d:%02d:%02d", seconds/3600, seconds/60%60, seconds%60)
    }
    private func distance(_ meters: Double) -> String { String(format: "%.2f", meters/1000) }
    private func metric(_ name: String, value: String, unit: String, icon: String, highlighted: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(name, systemImage: icon).font(.system(size: 10, weight: .medium)).foregroundStyle(highlighted ? Color(red: 0.65, green: 0.26, blue: 0.35) : ink.opacity(0.8))
                .lineLimit(1).minimumScaleFactor(0.65)
            Text(value).font(.system(size: 20, weight: .semibold, design: .rounded)).monospacedDigit().minimumScaleFactor(0.65).lineLimit(1).foregroundStyle(highlighted ? Color(red: 0.65, green: 0.26, blue: 0.35) : ink)
            Text(unit).font(.system(size: 9)).foregroundStyle(highlighted ? Color(red: 0.65, green: 0.26, blue: 0.35) : ink.opacity(0.75)).lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 3).padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

@MainActor
struct SettingsView: View {
    @ObservedObject var model: HikeModel
    @Environment(\.dismiss) private var dismiss
    @AppStorage("serverURL") private var serverURL = "http://localhost:8787"
    @State private var token = TokenVault.read()
    @State private var virtualScrubProgress = 0.0
    @State private var virtualScrubbing = false
    private var api: APIClient { APIClient(baseURL: serverURL.trimmingCharacters(in: .whitespacesAndNewlines), token: token) }
    var body: some View {
        NavigationStack {
            Form {
                Section("컴패니언") {
                    Toggle(GanwolV7.modelName + " 기기 내 응답", isOn: $model.useQwen)
                    Text("선택한 학습 모델을 첫 질문 때 불러와요. 로컬 자료에서 상태별 행동·참고 절차를 찾아요. 연구용 초안의 조건·출처는 상세 안내에서 확인하세요. 대화 상태는 앱 실행 중 유지돼요. 끄면 기본 응답을 사용해요.").font(.caption)
                }
                Section("심박수 참고 구간") {
                    TextField("성인 나이 입력 (선택)", text: $model.userAgeText)
                        .keyboardType(.numberPad)
                        .onChange(of: model.userAgeText) { _, text in
                            let digits = String(text.filter(\.isNumber).prefix(3))
                            if digits != text { model.userAgeText = digits }
                        }
                    if !model.userAgeText.isEmpty && model.userAgeYears == nil {
                        Text("18~100세 범위에서 입력해주세요.").font(.caption).foregroundStyle(.secondary)
                    }
                    if model.virtualHikeEnabled {
                        Text("재생 중에는 공개 피험자 S01의 21세를 사용해요. 위에 입력한 본인 나이는 실제 워치 값에만 적용됩니다.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if let reference = model.heartRateReference(now: Date().timeIntervalSince1970) {
                        LabeledContent("적용 나이", value: "\(reference.ageYears)세")
                        LabeledContent("추정 최대심박수", value: String(format: "%.0f bpm", reference.estimatedMaximumBPM))
                        LabeledContent("50~85% 참고 범위", value: String(format: "%.0f~%.0f bpm", reference.lowerTargetBPM.rounded(), reference.upperTargetBPM.rounded()))
                        LabeledContent("현재 비율", value: String(format: "%.1f%% · %@", reference.percentOfEstimatedMaximum, reference.zone.displayName))
                    }
                }
                Section("간월산 가상 산행") {
                    Toggle("가상 데이터 (간월산)", isOn: Binding(get: { model.virtualHikeSelected }, set: { model.selectVirtualHike($0) }))
                    .disabled(model.virtualHikePreparing || model.virtualHikeSeeking || model.answering || model.performanceRunning || (!model.virtualHikeEnabled && (model.record != nil || model.finishedGuidance != nil)))
                    if model.virtualHikePreparing { ProgressView("가상 데이터 준비 중…") }
                    if model.virtualHikeSelected {
                        HStack {
                            Text(model.virtualPlaybackLabel)
                            Spacer()
                            Text(String(format: "%.0f%%", virtualScrubProgress * 100)).monospacedDigit()
                        }
                        Slider(value: $virtualScrubProgress, in: 0...1, onEditingChanged: { editing in
                            virtualScrubbing = editing
                            if !editing {
                                let target = virtualScrubProgress
                                Task {
                                    await model.seekVirtualHike(to: target)
                                    virtualScrubProgress = model.virtualHikeProgress
                                }
                            }
                        })
                        .accessibilityLabel("가상 산행 재생 위치")
                        .accessibilityValue(String(format: "%.0f퍼센트", virtualScrubProgress * 100))
                        .disabled(model.virtualHikePreparing || model.virtualHikeSeeking || model.answering)
                        .onAppear { virtualScrubProgress = model.virtualHikeProgress }
                        .onChange(of: model.virtualHikeProgress) { _, progress in
                            if !virtualScrubbing { virtualScrubProgress = progress }
                        }
                        HStack {
                            Text("출발")
                            Spacer()
                            if model.virtualHikeDuration > 0 {
                                Text(String(format: "%.1f / %.1f분", virtualScrubProgress * model.virtualHikeDuration / 60, model.virtualHikeDuration / 60))
                            }
                            Spacer()
                            Text("구간 도착")
                        }.font(.caption).foregroundStyle(.secondary)
                        HStack {
                            Button { Task { await model.toggleVirtualPlayback() } } label: {
                                Label(model.virtualHikePlaying ? "일시정지" : "재생", systemImage: model.virtualHikePlaying ? "pause.fill" : "play.fill")
                            }
                            Button("처음으로") { Task { await model.seekVirtualHike(to: 0) } }
                        }.buttonStyle(.bordered)
                        .disabled(model.virtualHikePreparing || model.virtualHikeSeeking || model.answering)
                        Picker("가상 이동 속도", selection: $model.virtualHikeSpeed) {
                            Text("1배").tag(1.0)
                            Text("5배").tag(5.0)
                            Text("10배").tag(10.0)
                        }.pickerStyle(.segmented)
                    }
                    Text("체크한 뒤 재생을 누르면 이천리구간 가상 산행이 시작돼요. 메인 화면의 재생 버튼도 사용할 수 있어요. 재생바로 위치를 옮기거나 일시정지할 수 있어요. 위치를 옮기면 대화를 초기화하고 해당 구간의 페이스를 다시 계산해요. 가상 기록은 저장되지 않고 체크를 해제하면 실제 센서로 돌아가요.")
                        .font(.caption).foregroundStyle(.secondary)
                    if model.virtualHikeEnabled {
                        LabeledContent("심박 재생 위치", value: model.heartRateReplayFinished ? "재생 종료" : String(format: "%.0f / %.0f초", model.virtualPaceElapsed, model.heartRateReplayDuration))
                    }
                    DisclosureGroup("심박 재생 데이터 출처") {
                        Text("Hongn et al. (2025), Wearable Device Dataset from Induced Stress and Structured Exercise Sessions v1.0.1. Empatica E4 · AEROBIC/S01 · 1Hz · 2,031개(33분 51초). 실내 자전거 기록이며 간월산 이동과 함께 측정한 값은 아닙니다.")
                            .font(.caption2).foregroundStyle(.secondary)
                        Link("PhysioNet 원본 · DOI 10.13026/he0v-tf17", destination: URL(string: "https://physionet.org/content/wearable-device-dataset/1.0.1/Wearable_Dataset/AEROBIC/S01/")!)
                            .font(.caption)
                        Link("ODC Attribution License v1.0", destination: URL(string: "https://physionet.org/content/wearable-device-dataset/view-license/1.0.1/")!)
                            .font(.caption)
                    }
                    NavigationLink("가상 위치·센서로 질문하기") { VirtualHikeQAView(model: model) }
                        .disabled(model.record != nil || model.performanceRunning || model.answering)
                    Text("아래 질문 화면은 고정된 상황을 따로 시험하는 기능이에요. 움직이는 가상 산행은 위 재생 버튼을 사용하세요.").font(.caption)
                }
                Section("산행 페이스") {
                    if let pace = model.paceSnapshot {
                        let title = pace.pace == .slow ? "느림" : pace.pace == .fast ? "빠름" : "보통"
                        LabeledContent("최근 30초 페이스", value: title)
                        LabeledContent("관측 속도", value: String(format: "%.2f km/h", pace.speedKmh))
                        LabeledContent("보정 등가 속도", value: String(format: "%.2f km/h", pace.equivalentSpeedKmh))
                        Text("고도 출처: \(pace.elevationSource) · 하산 보정: \(pace.langmuirApplied ? "적용" : "미적용")")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        Text(model.paceStatus.isEmpty ? "산행을 시작한 뒤 정확한 위치를 30초 동안 관측하면 표시돼요." : model.paceStatus)
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if let url = model.paceMemoryURL {
                        ShareLink(item: url) { Label("페이스 기록 내보내기", systemImage: "square.and.arrow.up") }
                    }
                    Text("가상 모드에서는 재생 배속을 반영한 가상 시간으로 계산해요. 최근 페이스는 질문 시 LLM 입력에 전달돼요. 45초 넘게 갱신되지 않은 값은 제외하며, 도착 예정 시간을 계산한 값은 아니에요. 기록 저장을 선택하면 페이스 기록도 함께 보관해요.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("iPhone 성능 비교") {
                    Button(model.performanceRunning ? "측정 중…" : "비교 실행·결과 저장") { model.runPerformanceComparison() }
                        .disabled(model.performanceRunning || model.record != nil || model.answering)
                    if model.performanceRunning {
                        ProgressView()
                        Button("측정 취소·현재 결과 저장") { model.cancelPerformanceComparison() }
                    }
                    if !model.performanceStatus.isEmpty { Text(model.performanceStatus).font(.caption) }
                    if let url = model.performanceReportURL {
                        ShareLink(item: url) { Label("최근 결과 공유·파일에 저장", systemImage: "square.and.arrow.up") }
                    }
                    Text("안내를 종료한 뒤 실행하세요. 가상 입력으로 규칙 1회·LLM 첫 요청 1회·재사용 9회를 비교해요. 실행 중 앱을 열어 두세요. 설정의 모델 켬/끔과 관계없이 Qwen을 사용해요. 발열은 섭씨 대신 OS 상태이며 배터리는 짧은 측정으로 비교하기 어려워요.").font(.caption)
                }
                Section("백엔드 연결") {
                    TextField("서버 URL", text: $serverURL).textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    SecureField("API 토큰", text: $token)
                    Button("토큰 저장·목록 불러오기") {
                        do { try TokenVault.save(token); Task { await model.loadCatalog(api) } }
                        catch { model.errorMessage = error.localizedDescription }
                    }
                    Text("실기기에서는 Mac의 로컬 IP 또는 HTTPS 서버 주소를 입력하세요.").font(.caption)
                }
                Section("서버 경로") {
                    if model.serverTrails.isEmpty { Text("등록된 경로가 없습니다.") }
                    ForEach(model.serverTrails) { trail in
                        Button { Task { await model.download(trail.id, api: api) } } label: { VStack(alignment: .leading) { Text(trail.name); Text(trail.source).font(.caption) } }.disabled(model.record != nil)
                    }
                }
                Section("오프라인 배경 지도") {
                    Picker("배경 지도", selection: Binding(get: { model.mapFolder?.lastPathComponent ?? "" }, set: { id in model.mapFolder = model.mapFolders.first { $0.lastPathComponent == id } })) {
                        Text("온라인 Apple 지도").tag("")
                        ForEach(model.mapFolders, id: \.lastPathComponent) { folder in Text(model.mapTitle(folder)).tag(folder.lastPathComponent) }
                    }
                    ForEach(model.serverMaps) { pack in Button("지도 받기: " + pack.id) { Task { await model.downloadMap(pack.id, api: api) } } }
                    Text("간월산·신불산 지형도는 앱에 포함돼 있어요. 등고선 간격 50m · 도로·건물 정보 없음. 출발 전 비행기 모드로 확인하세요.").font(.caption)
                    if let manifest = model.mapManifest {
                        DisclosureGroup("지도 출처") {
                            Text(manifest.attribution).font(.caption2).foregroundStyle(.secondary)
                                .textSelection(.enabled)
                        }
                    }
                }
                Section("산행 기록") {
                    Text("전송 대기 \(model.pendingHikes)개")
                    Button("완료한 기록 서버로 동기화") { Task { await model.sync(api) } }
                    Text("안내 종료 후 직접 저장한 기록만 전송합니다. 전송 실패 시 기록은 기기에 남습니다.").font(.caption)
                }
                if model.busy { ProgressView("처리 중…") }
                if !model.taskStatus.isEmpty { Text(model.taskStatus).font(.caption) }
                if let error = model.errorMessage { Text(error).foregroundStyle(.red).font(.caption) }
            }.disabled(model.busy).navigationTitle("데이터·연결").toolbar { Button("완료") { dismiss() } }
            .task { model.refreshRecordCounts(); model.refreshPerformanceReport() }
        }
    }
}


@MainActor
struct MountainCoursesView: View {
    @ObservedObject var model: HikeModel
    var didChoose: (TrailDataset) -> Void
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                if model.preparingCourses { ProgressView("코스 준비 중…") }
                Section("볼 산을 선택하세요") {
                    ForEach(model.allMountains, id: \.id) { dataset in
                        NavigationLink {
                            MountainSegmentsView(dataset: dataset, mapFolder: model.mapFolder) { segment, reversed in
                                model.chooseSegment(segment, reversed: reversed); didChoose(dataset); dismiss()
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 7) {
                                Text(dataset.title).font(.headline)
                                Text("원본 구간 \(dataset.groups?.count ?? 0)개 · 연속 선 \(dataset.segments.count)개 · 지점 \(dataset.pointsOfInterest.count)개")
                                    .font(.caption).foregroundStyle(.secondary)
                                Text("자료 기준 \(dataset.sourceDate)").font(.caption2).foregroundStyle(.secondary)
                            }.padding(.vertical, 6)
                        }
                    }
                }
                Section { Text("분리된 선을 자동으로 연결하지 않았어요. 선택한 구간이 전체 정상 왕복 코스는 아닐 수 있어요.").font(.caption) }
            }.navigationTitle("등산로 선택").toolbar { Button("닫기") { dismiss() } }
        }
    }
}
@MainActor
struct MountainSegmentsView: View {
    let dataset: TrailDataset
    var mapFolder: URL?
    var select: (TrailSegment, Bool) -> Void
    @State private var query = ""
    private var groups: [String] {
        Array(Set(dataset.segments.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) || $0.groupID.contains(query) }.map(\.groupID))).sorted()
    }
    var body: some View {
        List {
            Section { Text("자료 기준 \(dataset.sourceDate) · 현장 검증 전").font(.caption).foregroundStyle(.orange) }
            ForEach(groups, id: \.self) { group in
                Section(dataset.segments.first(where: { $0.groupID == group }).map { $0.name + " · " + group } ?? group) {
                    ForEach(dataset.segments.filter { $0.groupID == group }) { segment in
                        NavigationLink {
                            MountainSegmentView(dataset: dataset, segment: segment, mapFolder: mapFolder) { select(segment,$0) }
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(segment.partCount > 1 ? "분리 선 \(segment.part) / \(segment.partCount)" : "연속 구간")
                                Text(String(format: "%.2f km",segment.lengthMeters/1000) + " · 원자료 난이도 " + segment.difficulty)
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            Section("함께 표시하는 지점") {
                let safety = dataset.pointsOfInterest.filter { $0.kind == "safety" }.count
                Text("주요 지점 \(dataset.pointsOfInterest.count-safety)개 · 위치표지판 \(safety)개").font(.caption)
                Text("과거 자료 위치이며 현재 존재 여부는 확인되지 않았어요.").font(.caption2).foregroundStyle(.secondary)
            }
        }.navigationTitle(dataset.title).searchable(text: $query,prompt: "구간명이나 번호 검색")
    }
}
@MainActor
struct MountainSegmentView: View {
    let dataset: TrailDataset
    let segment: TrailSegment
    var mapFolder: URL?
    var select: (Bool) -> Void
    @State private var reversed = false
    private var route: Trail? { try? dataset.trail(for: segment, reversed: reversed) }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(segment.displayName).font(.title3.bold())
                TrailMapView(trail: route, samples: [], current: nil, mapFolder: mapFolder, follow: false, dataset: dataset)
                    .frame(height: 300).clipShape(RoundedRectangle(cornerRadius: 16))
                Text(String(format: "선택 구간 %.2f km", segment.lengthMeters/1000)).font(.headline)
                if let group = dataset.groups?.first(where: { $0.id == segment.groupID }) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("원자료 전체 구간의 기준 정보").font(.caption.bold())
                        if let meters = group.distanceMeters { Text(String(format: "원자료 거리 %.2f km",meters/1000)).font(.caption) }
                        if let up = group.uphillMinutes, let down = group.downhillMinutes {
                            Text("상행 \(Int(up))분 · 하행 \(Int(down))분").font(.caption)
                        }
                        Text("이 값은 원본 구간 전체의 기준이에요. 분리 선의 예상 시간이나 개인 페이스 예측은 아니에요.").font(.caption2).foregroundStyle(.secondary)
                    }.padding(12).background(Color.green.opacity(0.07),in:RoundedRectangle(cornerRadius:12))
                }
                Toggle("반대 방향으로 걷기", isOn: $reversed)
                if let first = route?.points.first, let last = route?.points.last {
                    Text(String(format: "출발 %.5f, %.5f\n도착 %.5f, %.5f", first.latitude, first.longitude, last.latitude, last.longitude))
                        .font(.system(size: 12, design: .monospaced))
                }
                Text("출발·도착은 선택한 선의 양 끝이에요. 정상·쉼터 또는 전체 등산 코스임을 의미하지 않아요.")
                    .font(.caption).foregroundStyle(.secondary)
                Text("자료 기준 \(dataset.sourceDate) · 현장 검증 전").font(.caption).foregroundStyle(.orange)
                Button { select(reversed) } label: { Label("이 구간 선택", systemImage: "checkmark.circle").frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent).controlSize(.large).tint(.green)
            }.padding()
        }.navigationTitle("구간과 방향 확인").navigationBarTitleDisplayMode(.inline)
    }
}


@MainActor
struct GuidanceFinishedView: View {
    @ObservedObject var model: HikeModel
    let completed: HikeRecord
    private var duration: String {
        let minutes = Int(max(0, (completed.endedAt ?? completed.startedAt)-completed.startedAt))/60
        return minutes >= 60 ? "\(minutes/60)시간 \(minutes%60)분" : "\(minutes)분"
    }
    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 22) {
                HStack(spacing: 14) {
                    Image(uiImage: TrailPixelArt.buddyImage).interpolation(.none).resizable().frame(width: 55, height: 55)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("안내를 마쳤어요.").font(.title2.bold())
                        Text("함께 걸어서 즐거웠어요!").foregroundStyle(.secondary)
                    }
                }
                HStack {
                    Label(duration, systemImage: "clock")
                    Spacer()
                    Text(String(format: "이동 %.2f km", model.traveledMeters/1000))
                }.font(.subheadline)
                if let steps = model.finishedSteps { Text("함께 걸은 걸음 \(steps.formatted())걸음").font(.subheadline) }
                Divider()
                Text("이번 산행을 남겨둘까요?").font(.headline)
                Text("원할 때만 기록을 저장하세요.")
                    .font(.subheadline).foregroundStyle(.secondary)
                Button { model.saveFinishedGuidance() } label: {
                    Label("기록 저장하기", systemImage: "square.and.arrow.down").frame(maxWidth: .infinity)
                }.buttonStyle(.borderedProminent).tint(Color(red: 0.17, green: 0.39, blue: 0.27)).controlSize(.large)
                Button("저장하지 않고 닫기") { model.dismissFinishedGuidance() }.frame(maxWidth: .infinity)
                if let error = model.errorMessage { Text(error).font(.caption).foregroundStyle(.red) }
                Spacer(minLength: 0)
            }.padding(24).navigationTitle("안내 종료").navigationBarTitleDisplayMode(.inline)
        }.presentationDetents([.medium, .large])
    }
}
