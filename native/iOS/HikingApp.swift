import SwiftUI

@main
@MainActor
struct HikingApp: App {
    private let store: LocalStore?
    private let startupError: String?
    init() {
        do { store = try LocalStore(); startupError = nil }
        catch { store = nil; startupError = error.localizedDescription }
    }
    var body: some Scene {
        WindowGroup {
            if let store { HikingRootView(store: store) }
            else { ContentUnavailableView("저장소를 열 수 없습니다", systemImage: "externaldrive.badge.exclamationmark", description: Text(startupError ?? "앱을 다시 실행하세요.")) }
        }
    }
}
@MainActor
struct HikingRootView: View {
    @StateObject private var model: HikeModel
    init(store: LocalStore) { _model = StateObject(wrappedValue: HikeModel(store: store)) }
    @State private var virtualDemoStarted = false
    var body: some View {
        HikingView(model: model, sensors: model.sensors, bridge: model.bridge)
            .task {
                #if targetEnvironment(simulator)
                if !virtualDemoStarted && ProcessInfo.processInfo.arguments.contains("--hiking-virtual-demo") {
                    virtualDemoStarted = true
                    await model.enableVirtualHike()
                }
                #endif
                if !virtualDemoStarted && ProcessInfo.processInfo.arguments.contains("--hiking-filming-demo") {
                    virtualDemoStarted = true
                    await model.runFilmingDemo()
                }
            }
    }
}
