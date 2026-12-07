import Foundation
import Combine
import AVFoundation
import Speech
import UIKit

@MainActor
final class VoiceService: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    @Published var transcript = ""
    @Published var isListening = false
    @Published var isPreparing = false
    @Published var isSpeaking = false
    @Published var errorMessage: String?
    private let engine = AVAudioEngine()
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "ko-KR"))
    private let speaker = AVSpeechSynthesizer()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var recognition: SFSpeechRecognitionTask?
    private var spoken: AVSpeechUtterance?
    private var tapInstalled = false
    private var generation = UUID()
    private var timeLimit: Task<Void, Never>?
    private var interruption: AnyCancellable?
    override init() {
        super.init(); speaker.delegate = self
        interruption = NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification).sink { [weak self] _ in
            Task { @MainActor in self?.stopAll() }
        }
    }
    func startListening() {
        guard !isListening, !isPreparing else { return }
        stopSpeaking(); errorMessage = nil
        guard let recognizer, recognizer.supportsOnDeviceRecognition else {
            errorMessage = "이 기기에서 온디바이스 한국어 음성 인식을 사용할 수 없어요. 텍스트로 질문해주세요."; return
        }
        isPreparing = true; transcript = ""; generation = UUID(); let token = generation
        Task { @MainActor in
            let speech = await withCheckedContinuation { continuation in SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) } }
            guard generation == token else { return }
            guard speech == .authorized else { isPreparing = false; errorMessage = "설정에서 음성 인식 권한을 허용해주세요."; return }
            let microphone = await withCheckedContinuation { continuation in AVAudioApplication.requestRecordPermission { continuation.resume(returning: $0) } }
            guard generation == token else { return }
            guard microphone else { isPreparing = false; errorMessage = "설정에서 마이크 권한을 허용해주세요."; return }
            do { try beginRecognition(recognizer, token: token) }
            catch { stopListening(); errorMessage = "마이크를 사용할 수 없어요. 텍스트로 질문해주세요." }
        }
    }
    private func beginRecognition(_ recognizer: SFSpeechRecognizer, token: UUID) throws {
        let audio = AVAudioSession.sharedInstance()
        try audio.setCategory(.record, mode: .measurement, options: .duckOthers)
        try audio.setActive(true, options: .notifyOthersOnDeactivation)
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true // No cloud fallback and no audio file is created.
        request.shouldReportPartialResults = true
        self.request = request
        let input = engine.inputNode, format = engine.inputNode.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else { throw VoiceError.microphoneUnavailable }
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in request.append(buffer) }
        tapInstalled = true
        recognition = recognizer.recognitionTask(with: request) { [weak self] result, error in
            Task { @MainActor in
                guard let self, self.generation == token else { return }
                if let result { self.transcript = String(result.bestTranscription.formattedString.prefix(500)) }
                if result?.isFinal == true || error != nil {
                    self.stopListening()
                    if error != nil { self.errorMessage = "음성 입력이 종료됐어요. 문장을 확인해주세요." }
                }
            }
        }
        engine.prepare(); try engine.start(); isPreparing = false; isListening = true
        timeLimit = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 30_000_000_000)
            guard !Task.isCancelled, self?.generation == token else { return }
            self?.stopListening()
        }
    }
    func stopListening() {
        generation = UUID(); timeLimit?.cancel(); timeLimit = nil
        engine.stop()
        if tapInstalled { engine.inputNode.removeTap(onBus: 0); tapInstalled = false }
        request?.endAudio(); recognition?.cancel(); recognition = nil; request = nil
        isListening = false; isPreparing = false
        if !isSpeaking { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
    }
    func speak(_ text: String) {
        stopListening(); stopSpeaking(); errorMessage = nil
        guard let voice = AVSpeechSynthesisVoice(language: "ko-KR") else { errorMessage = "한국어 읽기 음성이 기기에 없어요. 텍스트 답변을 확인해주세요."; return }
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: .duckOthers)
            try AVAudioSession.sharedInstance().setActive(true)
            let utterance = AVSpeechUtterance(string: String(text.prefix(1500)))
            utterance.voice = voice; utterance.rate = 0.48; spoken = utterance; isSpeaking = true
            speaker.speak(utterance)
        } catch { isSpeaking = false; errorMessage = error.localizedDescription }
    }
    func stopSpeaking() {
        spoken = nil; speaker.stopSpeaking(at: .immediate); isSpeaking = false
        if !isListening && !isPreparing { try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation) }
    }
    func stopAll() { stopListening(); stopSpeaking() }
    /// Watch audio stays between paired devices and uses only on-device Korean recognition.
    func transcribeWatchAudio(_ data: Data) async throws -> String {
        func failure(_ message: String) -> NSError { NSError(domain: "WatchVoice", code: 1, userInfo: [NSLocalizedDescriptionKey: message]) }
        guard !data.isEmpty, data.count <= 50_000 else { throw failure("짧게 다시 말해주세요.") }
        guard let recognizer, recognizer.supportsOnDeviceRecognition else { throw failure("iPhone에서 온디바이스 한국어 음성 인식을 준비해주세요.") }
        var authorization = SFSpeechRecognizer.authorizationStatus()
        if authorization == .notDetermined {
            guard UIApplication.shared.applicationState == .active else { throw failure("처음에는 iPhone 앱을 열고 음성 인식 권한을 허용해주세요.") }
            authorization = await withCheckedContinuation { continuation in SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) } }
        }
        guard authorization == .authorized else { throw failure("iPhone 설정에서 음성 인식 권한을 허용해주세요.") }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("watch-"+UUID().uuidString+".m4a")
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        defer { try? FileManager.default.removeItem(at: url) }
        let session = WatchFileRecognition()
        return try await withTaskCancellationHandler {
            try await session.run(recognizer: recognizer, url: url)
        } onCancel: { Task { @MainActor in session.cancel() } }
    }
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let identifier = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in
            guard let self, self.spoken.map(ObjectIdentifier.init) == identifier else { return }; self.stopSpeaking()
        }
    }
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let identifier = ObjectIdentifier(utterance)
        Task { @MainActor [weak self] in
            guard let self, self.spoken.map(ObjectIdentifier.init) == identifier else { return }; self.stopSpeaking()
        }
    }
}

@MainActor
private final class WatchFileRecognition {
    private var task: SFSpeechRecognitionTask?
    private var timeout: Task<Void, Never>?
    private var completion: CheckedContinuation<String, Error>?
    func run(recognizer: SFSpeechRecognizer, url: URL) async throws -> String {
        try Task.checkCancellation()
        return try await withCheckedThrowingContinuation { continuation in
            completion = continuation
            let request = SFSpeechURLRecognitionRequest(url: url)
            request.requiresOnDeviceRecognition = true; request.shouldReportPartialResults = false
            task = recognizer.recognitionTask(with: request) { [weak self] result, error in
                let text = result?.isFinal == true ? result?.bestTranscription.formattedString : nil
                Task { @MainActor in
                    if let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        self?.finish(.success(String(text.prefix(500))))
                    } else if error != nil || result?.isFinal == true {
                        self?.finish(.failure(NSError(domain: "WatchVoice", code: 2, userInfo: [NSLocalizedDescriptionKey: "말을 인식하지 못했어요. iPhone 음성 인식 상태를 확인하고 다시 말해주세요."])))
                    }
                }
            }
            timeout = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 25_000_000_000)
                guard !Task.isCancelled else { return }
                self?.finish(.failure(NSError(domain: "WatchVoice", code: 3, userInfo: [NSLocalizedDescriptionKey: "음성 인식이 지연돼요. 다시 말해주세요."])))
            }
        }
    }
    func cancel() { finish(.failure(CancellationError())) }
    private func finish(_ result: Result<String, Error>) {
        guard let completion else { return }
        self.completion = nil; timeout?.cancel(); timeout = nil
        task?.cancel(); task = nil
        completion.resume(with: result)
    }
}
private enum VoiceError: Error { case microphoneUnavailable }
