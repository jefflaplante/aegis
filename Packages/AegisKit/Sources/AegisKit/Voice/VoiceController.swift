import AVFoundation
import AegisCore
import Foundation
import Speech

public enum VoiceError: LocalizedError {
    case microphoneDenied
    case speechDenied
    case noMicrophone
    case recognizerUnavailable
    case onDeviceUnavailable
    /// The only microphone is Bluetooth (AirPods), and opening it would
    /// drop what plays through them to call quality.
    case bluetoothMicOnly

    public var errorDescription: String? {
        switch self {
        case .microphoneDenied: return "Microphone access is off for Aegis."
        case .speechDenied: return "Speech recognition access is off for Aegis."
        case .noMicrophone: return "No microphone is available."
        case .recognizerUnavailable: return "Speech recognition is not available right now."
        case .onDeviceUnavailable:
            return "On-device recognition is not available for this language. Switch voice input to the gateway, or change the system language."
        case .bluetoothMicOnly:
            return "Wake word is paused: the only microphone is Bluetooth, and listening on it would interrupt what plays."
        }
    }
}

/// What a finished listen produced.
public enum Utterance: Sendable {
    /// Recognized on this device.
    case text(String)
    /// Recorded for the gateway to transcribe.
    case audio(Data, contentType: String)
}

/// Microphone capture, speech recognition and speech output.
///
/// On-device input is strict: recognition is required to stay on the
/// device, and if the system cannot do that for the current language the
/// call fails instead of quietly sending audio to a recognition service.
@MainActor
public final class VoiceController: NSObject, ObservableObject {
    @Published public internal(set) var isListening = false
    @Published public private(set) var isSpeaking = false
    @Published public internal(set) var partialTranscript = ""
    /// Input energy while listening, 0...1. Drives the core animation.
    @Published public internal(set) var level: Double = 0

    /// Replaced before every capture (see `freshInput`).
    var engine = AVAudioEngine()

    /// A new engine, its input node and the format to tap it with.
    ///
    /// An engine remembers the input format it first saw. When the
    /// microphone changes afterwards (lid closed, display asleep, headphones
    /// connected or removed), tapping with the remembered format raises an
    /// Objective-C exception, which Swift cannot catch and which ends the
    /// app. A new engine reads the hardware as it is now. The checks below
    /// cover the other two causes of that exception: no usable input, and a
    /// tap that is already installed.
    ///
    /// On the Mac the engine is pinned to a microphone that is not
    /// Bluetooth (AudioInputs+Capture.swift): opening AirPods' microphone
    /// drops whatever plays through them to call quality. `passive`
    /// listening (the wake word) then never opens a Bluetooth microphone;
    /// push-to-talk uses one only when the Mac has no other.
    func freshInput(passive: Bool = false) throws -> (AVAudioInputNode, AVAudioFormat) {
        if engine.isRunning { engine.stop() }
        engine.inputNode.removeTap(onBus: 0)
        #if os(macOS)
        let device = AudioInputs.captureInput()
        if device == nil, passive, AudioInputs.defaultIsBluetooth() { throw VoiceError.bluetoothMicOnly }
        #endif
        engine = AVAudioEngine()
        let input = engine.inputNode
        #if os(macOS)
        if let device, !AudioInputs.pin(input, to: device) { throw VoiceError.noMicrophone }
        #endif
        let format = input.outputFormat(forBus: 0)
        let hardware = input.inputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0,
              hardware.sampleRate > 0, hardware.channelCount > 0,
              hardware.sampleRate == format.sampleRate else {
            throw VoiceError.noMicrophone
        }
        input.removeTap(onBus: 0)
        return (input, format)
    }
    var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    var recognitionTask: SFSpeechRecognitionTask?
    private var gotFinalResult = false
    private var recordingFile: AVAudioFile?
    private var recordingURL: URL?
    private var listenMode: SpeechInputMode = .onDevice

    private let synthesizer = AVSpeechSynthesizer()
    private var player: AVAudioPlayer?
    /// The task playing a reply piece by piece, and what the piece now
    /// playing is waiting on.
    private var speechTask: Task<Void, Never>?
    private var segmentFinished: CheckedContinuation<Void, Never>?

    // Wake word (VoiceController+Wake.swift). Stored here because an
    // extension cannot hold state.
    /// Listening for the wake phrase is switched on.
    @Published public internal(set) var wakeArmed = false
    /// Why wake listening is not working, when it is not.
    @Published public internal(set) var wakeProblem: String?
    /// Called with what was said after the wake phrase.
    public var onWakeCommand: ((String) -> Void)?
    var wakePhrases: [String] = []
    var wakeRunning = false
    var wakeCapturing = false
    var wakeSessionStart = Date()
    var wakeCaptureStart = Date()
    var wakeLastChange = Date()
    var wakeTicker: Task<Void, Never>?
    var wakeFailures = 0
    var wakeRetryAt = Date.distantPast
    var wakeGeneration = 0
    /// Whether the listen that just ended had come in through the wake
    /// phrase (and so was delivered by `onWakeCommand`).
    public internal(set) var lastListenWasWake = false
    /// The recognizer's own explanation when the last listen produced no
    /// words, if it gave one.
    public internal(set) var lastRecognitionFailure: String?

    public override init() {
        super.init()
        synthesizer.delegate = self
    }

    // MARK: Permissions

    public func ensurePermissions(for mode: SpeechInputMode) async throws {
        guard await AVCaptureDevice.requestAccess(for: .audio) else { throw VoiceError.microphoneDenied }
        guard mode == .onDevice else { return }
        let status = await withCheckedContinuation { (continuation: CheckedContinuation<SFSpeechRecognizerAuthorizationStatus, Never>) in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        guard status == .authorized else { throw VoiceError.speechDenied }
    }

    // MARK: Recorded audio

    /// Transcribes a recording on this device. Like live listening, it
    /// refuses rather than send the audio to a recognition service.
    public func transcribeFile(at url: URL) async throws -> String {
        var status = SFSpeechRecognizer.authorizationStatus()
        if status == .notDetermined {
            status = await withCheckedContinuation { (continuation: CheckedContinuation<SFSpeechRecognizerAuthorizationStatus, Never>) in
                SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
            }
        }
        guard status == .authorized else { throw VoiceError.speechDenied }
        guard let recognizer = SFSpeechRecognizer(), recognizer.isAvailable else {
            throw VoiceError.recognizerUnavailable
        }
        guard recognizer.supportsOnDeviceRecognition else { throw VoiceError.onDeviceUnavailable }

        let request = SFSpeechURLRecognitionRequest(url: url)
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        let once = ResumeOnce()
        return try await withCheckedThrowingContinuation { continuation in
            recognizer.recognitionTask(with: request) { result, error in
                if let result, result.isFinal {
                    if once.claim() { continuation.resume(returning: result.bestTranscription.formattedString) }
                } else if let error {
                    if once.claim() { continuation.resume(throwing: error) }
                }
            }
        }
    }

    // MARK: Listening

    public func startListening(mode: SpeechInputMode) async throws {
        // Push-to-talk takes the microphone from wake listening, which
        // resumes by itself afterwards.
        if wakeRunning { stopWakeSession() }
        guard !isListening else { return }
        try await ensurePermissions(for: mode)
        stopSpeaking()

        #if os(iOS)
        let audioSession = AVAudioSession.sharedInstance()
        try audioSession.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .handsFreeBluetooth])
        try audioSession.setActive(true, options: .notifyOthersOnDeactivation)
        #endif

        let (input, format) = try freshInput()

        listenMode = mode
        partialTranscript = ""
        gotFinalResult = false
        lastRecognitionFailure = nil

        switch mode {
        case .onDevice:
            guard let recognizer = SFSpeechRecognizer(), recognizer.isAvailable else {
                throw VoiceError.recognizerUnavailable
            }
            guard recognizer.supportsOnDeviceRecognition else { throw VoiceError.onDeviceUnavailable }
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.shouldReportPartialResults = true
            request.requiresOnDeviceRecognition = true
            recognitionRequest = request
            recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
                let text = result?.bestTranscription.formattedString
                let finished = (result?.isFinal ?? false) || error != nil
                // Why the recognizer stopped, unless it was simply told to.
                let failure = error.flatMap { SpeechFailure.isCancellation($0) ? nil : SpeechFailure.describe($0) }
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if let text { self.partialTranscript = text }
                    if let failure { self.lastRecognitionFailure = failure }
                    if finished { self.gotFinalResult = true }
                }
            }
        case .server:
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("aegis-\(UUID().uuidString).m4a")
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: format.sampleRate,
                AVNumberOfChannelsKey: Int(format.channelCount),
                AVEncoderBitRateKey: 48_000,
            ]
            recordingFile = try AVAudioFile(
                forWriting: url, settings: settings, commonFormat: .pcmFormatFloat32, interleaved: false)
            recordingURL = url
        }

        let request = recognitionRequest
        let file = recordingFile
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            request?.append(buffer)
            if let file { try? file.write(from: buffer) }
            let energy = VoiceController.energy(of: buffer)
            Task { @MainActor [weak self] in self?.level = energy }
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0)
            cleanupListening()
            throw error
        }
        isListening = true
    }

    /// Stops capture and returns what was said, or nil when nothing usable
    /// was captured.
    public func stopListening() async -> Utterance? {
        if wakeCapturing {
            // The request came in through the wake phrase: send it that way.
            lastListenWasWake = true
            finishWakeCapture(deliver: true)
            return nil
        }
        lastListenWasWake = false
        guard isListening else { return nil }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        isListening = false
        level = 0

        switch listenMode {
        case .onDevice:
            recognitionRequest?.endAudio()
            // Give the recognizer a moment to settle on its final words.
            for _ in 0..<12 where !gotFinalResult {
                try? await Task.sleep(nanoseconds: 100_000_000)
            }
            let text = partialTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
            cleanupListening()
            return text.isEmpty ? nil : .text(text)
        case .server:
            let url = recordingURL
            cleanupListening() // releases the file, which finalizes it
            guard let url else { return nil }
            defer { try? FileManager.default.removeItem(at: url) }
            guard let data = try? Data(contentsOf: url), data.count > 1024 else { return nil }
            return .audio(data, contentType: "audio/mp4")
        }
    }

    public func cancelListening() {
        if wakeCapturing {
            finishWakeCapture(deliver: false)
            return
        }
        guard isListening else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        isListening = false
        level = 0
        let url = recordingURL
        cleanupListening()
        if let url { try? FileManager.default.removeItem(at: url) }
        partialTranscript = ""
    }

    func cleanupListening() {
        recognitionTask?.cancel()
        recognitionTask = nil
        recognitionRequest = nil
        recordingFile = nil
        recordingURL = nil
    }

    nonisolated static func energy(of buffer: AVAudioPCMBuffer) -> Double {
        guard let channel = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        let count = Int(buffer.frameLength)
        var sum: Float = 0
        for index in 0..<count {
            let sample = channel[index]
            sum += sample * sample
        }
        let rms = (sum / Float(count)).squareRoot()
        // Map roughly -50 dB...-10 dB onto 0...1.
        let decibels = 20 * log10(max(rms, 0.000_01))
        return Double(min(1, max(0, (decibels + 50) / 40)))
    }

    // MARK: Speaking

    /// Speaks a chat reply with the system voice.
    public func speakOnDevice(_ reply: String) {
        let text = SpeechText.speakable(reply)
        guard !text.isEmpty else { return }
        stopSpeaking()
        let utterance = AVSpeechUtterance(string: text)
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        isSpeaking = true
        synthesizer.speak(utterance)
    }

    /// Plays audio synthesized by the gateway.
    public func play(_ audio: Data) {
        stopSpeaking()
        guard let player = try? AVAudioPlayer(data: audio) else { return }
        player.delegate = self
        self.player = player
        isSpeaking = player.play()
    }

    /// Speaks a reply the gateway synthesizes piece by piece. The first
    /// piece plays as soon as it arrives, and each next piece is fetched
    /// while the one before it plays, so a long reply starts as fast as a
    /// short one. If a piece cannot be fetched or played, `onFailure` gets
    /// the text that was not spoken.
    public func speak(
        segments: [String],
        synthesize: @escaping @Sendable (String) async throws -> Data,
        onFailure: @escaping @MainActor (String) -> Void
    ) {
        stopSpeaking()
        guard !segments.isEmpty else { return }
        isSpeaking = true
        speechTask = Task { @MainActor [weak self] in
            var next: Task<Data, Error>? = Task { try await synthesize(segments[0]) }
            for index in segments.indices {
                guard let fetching = next else { break }
                // Fetch the following piece while this one is spoken.
                next = index + 1 < segments.count ? Task { try await synthesize(segments[index + 1]) } : nil
                let audio = try? await fetching.value
                guard let self, !Task.isCancelled else {
                    next?.cancel()
                    return
                }
                guard let audio, await self.playSegment(audio) else {
                    next?.cancel()
                    if Task.isCancelled { return }
                    self.isSpeaking = false
                    self.speechTask = nil
                    onFailure(segments[index...].joined(separator: " "))
                    return
                }
                if Task.isCancelled {
                    next?.cancel()
                    return
                }
            }
            self?.isSpeaking = false
            self?.speechTask = nil
        }
    }

    /// Plays one piece and returns when it has finished or been stopped.
    /// False when the audio could not be played at all.
    private func playSegment(_ audio: Data) async -> Bool {
        // Stopped while the audio was on its way: play nothing.
        if Task.isCancelled { return true }
        guard let player = try? AVAudioPlayer(data: audio) else { return false }
        player.delegate = self
        self.player = player
        guard player.play() else {
            self.player = nil
            return false
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            segmentFinished = continuation
        }
        return true
    }

    private func finishSegment() {
        segmentFinished?.resume()
        segmentFinished = nil
    }

    public func stopSpeaking() {
        speechTask?.cancel()
        speechTask = nil
        if synthesizer.isSpeaking { synthesizer.stopSpeaking(at: .immediate) }
        player?.stop()
        player = nil
        finishSegment()
        isSpeaking = false
    }
}

extension VoiceController: AVSpeechSynthesizerDelegate {
    public nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.isSpeaking = false }
    }

    public nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in self.isSpeaking = false }
    }
}

extension VoiceController: AVAudioPlayerDelegate {
    public nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            // Between the pieces of one reply the app is still speaking.
            if self.segmentFinished != nil {
                self.finishSegment()
                return
            }
            self.player = nil
            self.isSpeaking = false
        }
    }
}

/// Guards a continuation against a callback that fires more than once.
private final class ResumeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false

    func claim() -> Bool {
        lock.withLock {
            if claimed { return false }
            claimed = true
            return true
        }
    }
}

#if os(iOS)
extension AVAudioSession.CategoryOptions {
    /// A Bluetooth headset's microphone (the hands-free profile). Apple
    /// renamed the option in the iOS 26 SDK and deprecated the old name;
    /// the older SDK has only the old one. Same option either way.
    #if compiler(>=6.2)
    static let handsFreeBluetooth: AVAudioSession.CategoryOptions = .allowBluetoothHFP
    #else
    static let handsFreeBluetooth: AVAudioSession.CategoryOptions = .allowBluetooth
    #endif
}
#endif
