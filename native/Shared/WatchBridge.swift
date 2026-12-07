import Foundation
import Combine
import WatchConnectivity
import HikingCore

final class WatchBridge: NSObject, ObservableObject, WCSessionDelegate {
    @Published var reachable = false
    @Published var watchAvailable = false
    @Published var reading: WristReading?
    @Published var guidance: WristGuidance?
    @Published var route: WristRoute?
    @Published var errorMessage: String?
    @Published var conversation: WristConversation?
    @Published var watchAnswer: String?
    @Published var watchQuestionPending = false
    @Published var voiceTranscript: String?
    var onQuestion: ((String) async -> String?)?
    var onVoiceQuestion: ((Data) async -> (String?, String))?
    private var questionID: UUID?
    var onStateRequest: (() -> Void)?
    private var outgoing: [String: Any] = [:]
    private var newestReading = 0.0
    #if os(iOS) && targetEnvironment(simulator)
    private var simulatorPeerConfirmed = false
    #endif
    override init() {
        super.init()
        if WCSession.isSupported() { WCSession.default.delegate = self; WCSession.default.activate() }
    }
    // Call on main, just like ObservableObject state. Preserve route when telemetry is refreshed.
    func send<T: Encodable>(_ value: T, key: String) {
        guard let data = try? JSONEncoder().encode(value), data.count <= 50_000 else { return }
        outgoing[key] = data
        flush()
    }
    private func flush() {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated, !outgoing.isEmpty else { return }
        #if os(iOS)
        guard WCSession.default.isPaired, WCSession.default.isWatchAppInstalled else { return }
        #endif
        do { try WCSession.default.updateApplicationContext(outgoing) }
        catch { errorMessage = error.localizedDescription }
        if WCSession.default.isReachable {
            WCSession.default.sendMessage(outgoing, replyHandler: nil) { error in
                DispatchQueue.main.async { self.errorMessage = error.localizedDescription }
            }
        }
    }
    func requestLatestState() {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated, WCSession.default.isReachable else { return }
        WCSession.default.sendMessage(["requestState": true], replyHandler: { reply in
            self.receive(reply)
        }) { error in
            DispatchQueue.main.async { self.errorMessage = error.localizedDescription }
        }
    }
    func askFromWatch(_ question: String) {
        sendWatchQuestion(["question": String(question.prefix(500))])
    }
    func askVoiceFromWatch(_ data: Data) {
        guard !data.isEmpty, data.count <= 50_000 else { watchAnswer = "짧게 다시 말해주세요."; return }
        voiceTranscript = nil
        sendWatchQuestion(["voiceAudio": data])
    }
    private func sendWatchQuestion(_ payload: [String: Any]) {
        guard !watchQuestionPending else { return }
        guard WCSession.isSupported(), WCSession.default.activationState == .activated, WCSession.default.isReachable else {
            watchAnswer = "iPhone을 연결한 뒤 다시 질문해주세요."; return
        }
        let id = UUID(); questionID = id; watchQuestionPending = true
        WCSession.default.sendMessage(payload, replyHandler: { reply in
            DispatchQueue.main.async {
                guard self.questionID == id else { return }
                self.questionID = nil; self.watchQuestionPending = false
                self.watchAnswer = (reply["answer"] as? String).map { String($0.prefix(1500)) } ?? "답변을 받지 못했어요."
                self.voiceTranscript = (reply["transcript"] as? String).map { String($0.prefix(500)) }
            }
        }, errorHandler: { _ in
            DispatchQueue.main.async {
                guard self.questionID == id else { return }
                self.questionID = nil; self.watchQuestionPending = false
                self.watchAnswer = "iPhone 연결을 확인하고 다시 질문해주세요."
            }
        })
        DispatchQueue.main.asyncAfter(deadline: .now()+60) {
            guard self.questionID == id else { return }
            self.questionID = nil; self.watchQuestionPending = false
            self.watchAnswer = "응답이 늦어지고 있어요. iPhone을 확인해주세요."
        }
    }
    private func receive(_ value: [String: Any]) {
        DispatchQueue.main.async {
            let now = Date().timeIntervalSince1970
            if value["requestState"] as? Bool == true { self.onStateRequest?() }
            if let data = value["heartRate"] as? Data, data.count <= 1000,
               let reading = try? JSONDecoder().decode(WristReading.self, from: data),
               reading.timestamp.isFinite, reading.timestamp <= now+5, reading.timestamp >= self.newestReading,
               reading.active == false || (reading.active == true && reading.bpm == nil && now-reading.timestamp <= 30) || reading.freshBPM(now: now) != nil {
                self.newestReading = reading.timestamp
                self.reading = reading // A stop event immediately invalidates the previous BPM.
            }
            if let data = value["guidance"] as? Data, data.count <= 10_000,
               let guidance = try? JSONDecoder().decode(WristGuidance.self, from: data),
               guidance.message.count <= 1000, guidance.timestamp.isFinite, guidance.timestamp <= now+5,
               guidance.timestamp >= (self.guidance?.timestamp ?? 0),
               guidance.coordinate?.isValid ?? true,
               guidance.remainingMeters.map({ $0.isFinite && $0 >= 0 }) ?? true,
               guidance.elevation.map(\.isFinite) ?? true {
                self.guidance = guidance
            }
            if let data = value["conversation"] as? Data, data.count <= 15_000,
               let conversation = try? JSONDecoder().decode(WristConversation.self, from: data),
               conversation.isValid, conversation.timestamp <= now+5,
               conversation.timestamp >= (self.conversation?.timestamp ?? 0) {
                self.conversation = conversation
            }
            if let data = value["route"] as? Data, data.count <= 50_000,
               let route = try? JSONDecoder().decode(WristRoute.self, from: data), route.isValid { self.route = route }
        }
    }
    private func refresh(_ session: WCSession) {
        DispatchQueue.main.async {
            self.reachable = session.isReachable
            #if os(iOS)
            #if targetEnvironment(simulator)
            // Simulator installation metadata may lag even after the paired Watch app sends a request.
            self.watchAvailable = session.activationState == .activated && session.isPaired && (session.isWatchAppInstalled || self.simulatorPeerConfirmed)
            #else
            self.watchAvailable = session.activationState == .activated && session.isPaired && session.isWatchAppInstalled
            #endif
            #else
            self.watchAvailable = true
            #endif
            self.flush()
            self.onStateRequest?()
            #if os(watchOS)
            self.requestLatestState()
            #endif
        }
    }
    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        DispatchQueue.main.async { self.errorMessage = error?.localizedDescription }
        receive(session.receivedApplicationContext); refresh(session)
    }
    func sessionReachabilityDidChange(_ session: WCSession) { refresh(session) }
    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) { receive(message) }
    func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        #if os(iOS)
        if message["requestState"] as? Bool == true {
            DispatchQueue.main.async {
                #if targetEnvironment(simulator)
                self.simulatorPeerConfirmed = true
                self.watchAvailable = session.activationState == .activated && session.isPaired
                #endif
                self.onStateRequest?()
                replyHandler(self.outgoing)
            }
            return
        }
        if let audio = message["voiceAudio"] as? Data, !audio.isEmpty, audio.count <= 50_000 {
            Task { @MainActor in
                let result = await self.onVoiceQuestion?(audio)
                var reply: [String: Any] = ["answer": result?.1 ?? "iPhone에서 앱을 열고 다시 말해주세요."]
                if let text = result?.0 { reply["transcript"] = text }
                replyHandler(reply)
            }
            return
        }
        guard let question = message["question"] as? String, !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, question.count <= 500 else {
            replyHandler(["answer": "질문을 확인해주세요."]); return
        }
        Task { @MainActor in
            let answer = await self.onQuestion?(question)
            replyHandler(["answer": answer ?? "iPhone에서 다른 질문에 답변 중이거나 연결을 준비 중이에요. 잠시 후 다시 질문해주세요."])
        }
        #else
        replyHandler([:])
        #endif
    }
    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) { receive(applicationContext) }
    #if os(iOS)
    func sessionWatchStateDidChange(_ session: WCSession) { refresh(session) }
    func sessionDidBecomeInactive(_ session: WCSession) {}
    func sessionDidDeactivate(_ session: WCSession) { session.activate() }
    #endif
}
