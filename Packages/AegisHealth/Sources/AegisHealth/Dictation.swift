import AegisCore
import AVFoundation
import Foundation
import Speech

/// Speech to text for the food log's box: held between the owner's tap on
/// the microphone and the next. The recognizer is required to stay on this
/// iPhone, and where it cannot, the start fails instead of sending the
/// sound anywhere. No sound is kept.
@MainActor
final class Dictation {
    enum Failure: LocalizedError {
        case microphoneOff, speechOff, noMicrophone, notHere

        var errorDescription: String? {
            switch self {
            case .microphoneOff: "The microphone is off for Aegis Health. Allow it in the \(HostApp.device)'s Settings, or type instead."
            case .speechOff: "Speech recognition is off for Aegis Health. Allow it in the \(HostApp.device)'s Settings, or type instead."
            case .noMicrophone: "No microphone is available."
            case .notHere: "This \(HostApp.device) cannot turn speech in its language to text by itself. Type instead."
            }
        }
    }

    /// Asked at the first use, the microphone first. Tests answer for the owner.
    var mayListen: () async -> Bool = { await AVCaptureDevice.requestAccess(for: .audio) }
    var mayRecognise: () async -> Bool = {
        await withCheckedContinuation { done in
            SFSpeechRecognizer.requestAuthorization { done.resume(returning: $0 == .authorized) }
        }
    }

    private(set) var isListening = false
    private var engine: AVAudioEngine?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var said = ""
    private var settled = false

    func start() async throws {
        guard !isListening else { return }
        guard await mayListen() else { throw Failure.microphoneOff }
        guard await mayRecognise() else { throw Failure.speechOff }
        guard let recognizer = SFSpeechRecognizer(), recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else { throw Failure.notHere }
        // Another tap while the questions were open.
        guard !isListening else { return }
        do {
            try listen(with: recognizer)
        } catch {
            finish()
            throw error
        }
        isListening = true
    }

    private func listen(with recognizer: SFSpeechRecognizer) throws {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .measurement, options: .duckOthers)
        try session.setActive(true, options: .notifyOthersOnDeactivation)
        #endif
        // A new engine each time: one remembers the format of the
        // microphone it first saw, and a tap with an old one ends the app.
        let engine = AVAudioEngine()
        self.engine = engine
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0), hardware = input.inputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0, hardware.sampleRate == format.sampleRate else { throw Failure.noMicrophone }

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.taskHint = .dictation
        self.request = request
        said = ""
        settled = false
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let over = result?.isFinal ?? false || error != nil
            Task { @MainActor [weak self] in
                guard let self, self.request === request else { return }
                if let text, !text.isEmpty { self.said = text }
                if over { self.settled = true }
            }
        }
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in request.append(buffer) }
        engine.prepare()
        try engine.start()
    }

    /// What was said, or nil for nothing.
    func stop() async -> String? {
        guard isListening else { return nil }
        isListening = false
        silence()
        request?.endAudio()
        // The recognizer settles on its last words.
        for _ in 0..<12 where !settled { try? await Task.sleep(nanoseconds: 100_000_000) }
        let text = said.trimmingCharacters(in: .whitespacesAndNewlines)
        finish()
        return text.isEmpty ? nil : text
    }

    /// The microphone is let go of, and other apps' sound comes back.
    private func silence() {
        guard let engine else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        self.engine = nil
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }

    private func finish() {
        silence()
        task?.cancel()
        task = nil
        request = nil
        said = ""
    }
}
