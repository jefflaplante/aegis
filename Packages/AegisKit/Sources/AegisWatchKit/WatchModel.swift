#if os(watchOS)
import AegisCore
import AegisDesign
import AVFoundation
import Foundation
import WatchConnectivity
import WatchKit

/// The watch app's state. The watch is a remote for the iPhone app: it
/// records a question, hands the recording to the iPhone, then shows and
/// speaks the reply the iPhone relays back from the gateway.
@MainActor
public final class WatchModel: NSObject, ObservableObject {
    public enum Stage: Equatable { case idle, recording, waiting, speaking }

    @Published public private(set) var stage: Stage = .idle
    @Published public private(set) var reachable = false
    @Published public private(set) var assistantName = "Aegis"
    @Published public private(set) var heard = ""
    @Published public private(set) var reply = ""
    @Published public private(set) var fault: String?
    /// The gateway's cameras, once the iPhone has listed them.
    @Published public private(set) var cameras: [WatchCamera] = []
    /// The camera whose picture is open, its picture and why there is none.
    @Published public var openCamera: WatchCamera?
    @Published public private(set) var snapshot: Data?
    @Published public private(set) var snapshotFault: String?
    /// The iPhone app runs on its own, without a server: the watch is
    /// then only the Training session's screens. Kept between launches.
    @Published public private(set) var standalone = UserDefaults.standard.string(forKey: WatchLink.modeKey) == "standalone"
    /// Microphone energy while recording, 0...1.
    @Published public private(set) var level: Double = 0

    private var recorder: AVAudioRecorder?
    private var recordingURL: URL?
    private var meter: Timer?
    private var currentID: String?
    private var watchdog: Task<Void, Never>?
    private let synthesizer = AVSpeechSynthesizer()

    private static let maxRecordingSeconds: TimeInterval = 45
    private static let replyTimeoutSeconds: UInt64 = 120

    public override init() {
        super.init()
        synthesizer.delegate = self
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    public var phase: CorePhase {
        switch stage {
        case .recording: return .listening
        case .waiting: return .thinking
        case .speaking: return .speaking
        case .idle: return reachable ? .idle : .offline
        }
    }

    public var statusLine: String {
        switch stage {
        case .recording: return "Listening. Tap to send"
        case .waiting: return heard.isEmpty ? "Sending" : "Thinking"
        case .speaking: return "Tap to stop"
        case .idle: return reachable ? "Tap to talk" : "iPhone not reachable"
        }
    }

    /// The avatar is the only control: tap to talk, tap to send, tap to hush.
    public func tap() {
        switch stage {
        case .idle: Task { await startRecording() }
        case .recording: finishRecording()
        case .speaking: stopSpeaking()
        case .waiting: break
        }
    }

    // MARK: Recording

    private func startRecording() async {
        fault = nil
        guard WCSession.default.activationState == .activated, WCSession.default.isReachable else {
            reachable = false
            fault = "Bring your iPhone nearby and open Aegis on it once."
            WKInterfaceDevice.current().play(.failure)
            return
        }
        guard await AVAudioApplication.requestRecordPermission() else {
            fault = "Microphone access is off for Aegis on this watch."
            return
        }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playAndRecord, mode: .default)
            try session.setActive(true)
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("aegis-\(UUID().uuidString).m4a")
            let settings: [String: Any] = [
                AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
                AVSampleRateKey: 16_000,
                AVNumberOfChannelsKey: 1,
                AVEncoderBitRateKey: 24_000,
            ]
            let recorder = try AVAudioRecorder(url: url, settings: settings)
            recorder.isMeteringEnabled = true
            guard recorder.record(forDuration: Self.maxRecordingSeconds) else {
                fault = "The microphone could not start."
                return
            }
            self.recorder = recorder
            recordingURL = url
            heard = ""
            reply = ""
            stage = .recording
            WKInterfaceDevice.current().play(.start)
            // Wake the iPhone app now so it is connected by the time the
            // recording arrives.
            send(.hello)
            meter = Timer.scheduledTimer(withTimeInterval: 0.06, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.pollMeter() }
            }
        } catch {
            fault = "The microphone could not start."
        }
    }

    private func pollMeter() {
        guard let recorder, stage == .recording else { return }
        if !recorder.isRecording {
            finishRecording() // hit the time limit
            return
        }
        recorder.updateMeters()
        let decibels = Double(recorder.averagePower(forChannel: 0))
        level = min(1, max(0, (decibels + 50) / 40))
    }

    private func finishRecording() {
        meter?.invalidate()
        meter = nil
        level = 0
        recorder?.stop()
        recorder = nil
        guard let url = recordingURL else {
            stage = .idle
            return
        }
        recordingURL = nil
        let id = "watch_\(UUID().uuidString)"
        currentID = id
        stage = .waiting
        WKInterfaceDevice.current().play(.click)
        WCSession.default.transferFile(url, metadata: [WatchLink.requestIDKey: id])
        // A file transfer waits until the iPhone app next runs; a message
        // wakes it in the background, so the recording arrives now.
        send(.hello)

        watchdog?.cancel()
        watchdog = Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.replyTimeoutSeconds * 1_000_000_000)
            guard !Task.isCancelled else { return }
            self?.fail(id: id, message: "No answer from the iPhone.")
        }
    }

    // MARK: Events from the iPhone

    fileprivate func handle(_ event: WatchEvent) {
        switch event {
        case .state(let name, _):
            if !name.isEmpty { assistantName = name }
        case .heard(let id, let text):
            guard id == currentID else { return }
            heard = text
        case .reply(let id, let text, let final):
            guard id == currentID else { return }
            reply = text
            if final {
                watchdog?.cancel()
                currentID = nil
                WKInterfaceDevice.current().play(.success)
                speak(text)
            }
        case .failed(let id, let message):
            fail(id: id, message: message)
        case .cameras(let list, _):
            // Without cameras the watch simply shows no list.
            if cameras != list { cameras = list }
        case .snapshot(let camera, let jpeg):
            guard camera == openCamera?.id else { return }
            snapshot = jpeg
            snapshotFault = nil
        case .snapshotFailed(let camera, let message):
            guard camera == openCamera?.id else { return }
            snapshotFault = message
        }
    }

    // MARK: Cameras

    /// Opens a camera's picture.
    public func open(_ camera: WatchCamera) {
        snapshot = nil
        snapshotFault = nil
        openCamera = camera
    }

    /// Asks the iPhone for the open camera's picture again.
    public func refreshSnapshot() {
        guard let camera = openCamera else { return }
        guard WCSession.default.activationState == .activated, WCSession.default.isReachable else {
            snapshotFault = "iPhone not reachable."
            return
        }
        send(.snapshot(camera: camera.id))
    }

    private func fail(id: String, message: String) {
        guard id == currentID else { return }
        watchdog?.cancel()
        currentID = nil
        fault = message
        stage = .idle
        WKInterfaceDevice.current().play(.failure)
    }

    fileprivate func setReachable(_ value: Bool) {
        reachable = value
        if value {
            send(.hello)
            send(.cameras)
        }
    }

    private func send(_ request: WatchRequest) {
        let session = WCSession.default
        guard session.activationState == .activated, session.isReachable,
              let data = WatchLink.encode(request) else { return }
        session.sendMessageData(data, replyHandler: nil, errorHandler: nil)
    }

    // MARK: Speaking

    private func speak(_ text: String) {
        let spoken = SpeechText.speakable(text, maxCharacters: 600)
        guard !spoken.isEmpty else {
            stage = .idle
            return
        }
        stage = .speaking
        synthesizer.speak(AVSpeechUtterance(string: spoken))
    }

    private func stopSpeaking() {
        synthesizer.stopSpeaking(at: .immediate)
        stage = .idle
    }

    fileprivate func speechEnded() {
        if stage == .speaking { stage = .idle }
    }
}

extension WatchModel {
    func setMode(_ mode: String) {
        UserDefaults.standard.set(mode, forKey: WatchLink.modeKey)
        standalone = mode == "standalone"
    }
}

extension WatchModel: WCSessionDelegate {
    public nonisolated func session(
        _ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?
    ) {
        let reachable = session.isReachable
        let mode = session.receivedApplicationContext[WatchLink.modeKey] as? String
        Task { @MainActor in
            self.setReachable(reachable)
            if let mode { self.setMode(mode) }
        }
    }

    public nonisolated func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) {
        guard let mode = context[WatchLink.modeKey] as? String else { return }
        Task { @MainActor in self.setMode(mode) }
    }

    public nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        let reachable = session.isReachable
        Task { @MainActor in self.setReachable(reachable) }
    }

    public nonisolated func session(_ session: WCSession, didReceiveMessageData messageData: Data) {
        guard let event = WatchLink.decodeEvent(messageData) else { return }
        Task { @MainActor in self.handle(event) }
    }
}

extension WatchModel: AVSpeechSynthesizerDelegate {
    public nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.speechEnded() }
    }

    public nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in self.speechEnded() }
    }
}
#endif
