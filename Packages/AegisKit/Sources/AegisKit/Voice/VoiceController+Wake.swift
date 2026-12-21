import AVFoundation
import AegisCore
import Foundation
import Speech

// Wake word: the microphone stays open and the recognizer runs on this
// device, looking for the wake phrase. What follows the phrase is the
// request; it ends after a short silence.
//
// Audio never leaves the device for this: recognition is required to be
// on-device, and wake listening does not start if the system cannot do
// that. Listening pauses while the assistant is speaking, so it does not
// answer its own voice.

extension VoiceController {
    /// Silence after the last word that ends a request.
    static let wakeEndSilence: TimeInterval = 1.6
    /// How long to wait for a request after the bare wake phrase.
    static let wakeLeadIn: TimeInterval = 6
    /// Longest request.
    static let wakeMaxRequest: TimeInterval = 30
    /// The recognizer is restarted this often while idle, which keeps its
    /// transcript short and its session fresh.
    static let wakeSessionLength: TimeInterval = 45

    /// Starts (or retargets) wake listening. An empty list switches it off.
    public func armWake(phrases: [String]) {
        guard !phrases.isEmpty else {
            disarmWake()
            return
        }
        let changed = phrases != wakePhrases
        wakePhrases = phrases
        if wakeArmed {
            // Pick the new phrases up on a fresh session, unless a request
            // is being spoken right now.
            if changed, wakeRunning, !wakeCapturing { stopWakeSession() }
            return
        }
        wakeArmed = true
        wakeProblem = nil
        wakeFailures = 0
        wakeRetryAt = .distantPast
        wakeTicker = Task { [weak self] in
            while !Task.isCancelled {
                await self?.wakeTick()
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
        }
    }

    /// Shows the armed state without opening the microphone (demo captures).
    public func previewWake() { wakeArmed = true }

    public func disarmWake() {
        wakeTicker?.cancel()
        wakeTicker = nil
        stopWakeSession()
        wakeArmed = false
        wakeProblem = nil
        wakePhrases = []
    }

    /// Runs four times a second while armed: starts a session when the
    /// microphone is free, ends a request after a silence, and recycles an
    /// idle session.
    private func wakeTick() async {
        guard wakeArmed else { return }
        let now = Date()

        if wakeRunning {
            if isSpeaking {
                stopWakeSession()
                return
            }
            if wakeCapturing {
                let heard = partialTranscript
                let quiet = now.timeIntervalSince(wakeLastChange)
                let total = now.timeIntervalSince(wakeCaptureStart)
                if (!heard.isEmpty && quiet > Self.wakeEndSilence) || total > Self.wakeMaxRequest {
                    finishWakeCapture(deliver: true)
                } else if heard.isEmpty, total > Self.wakeLeadIn {
                    finishWakeCapture(deliver: false)
                }
            } else if now.timeIntervalSince(wakeSessionStart) > Self.wakeSessionLength || micChanged {
                // Recycled, or the microphone's rate changed under it.
                stopWakeSession()
            }
            return
        }

        guard !isListening, !isSpeaking, now >= wakeRetryAt else { return }
        do {
            try await startWakeSession()
            // The problem line and the failure count clear once words are
            // actually heard (wakeHeard), not merely because a session
            // started: a recognizer that is switched off starts fine and
            // then fails.
        } catch {
            // Say why, and try again later with growing gaps (a revoked
            // permission or a missing microphone will not fix itself fast).
            wakeFailures += 1
            wakeProblem = error.localizedDescription
            wakeRetryAt = now.addingTimeInterval(min(60, pow(2, Double(wakeFailures))))
        }
    }

    private func startWakeSession() async throws {
        try await ensurePermissions(for: .onDevice)
        // Things may have changed while the permission prompt was up.
        guard wakeArmed, !wakeRunning, !isListening, !isSpeaking else { return }

        guard let recognizer = SFSpeechRecognizer(), recognizer.isAvailable else {
            throw VoiceError.recognizerUnavailable
        }
        guard recognizer.supportsOnDeviceRecognition else { throw VoiceError.onDeviceUnavailable }

        #if os(iOS)
        // The phone's own microphone, with AirPods kept on their music
        // profile: listening that runs all the time must not drop what
        // plays through them to call quality. (Push-to-talk, which someone
        // asked for, may use their microphone.)
        let audioSession = AVAudioSession.sharedInstance()
        try audioSession.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothA2DP])
        try audioSession.setActive(true, options: .notifyOthersOnDeactivation)
        #endif

        _ = try openMic(passive: true)

        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = true
        // Tell the recognizer which unusual words to expect (the name).
        request.contextualStrings = wakePhrases + wakePhrases.flatMap { $0.split(separator: " ").map(String.init) }
        recognitionRequest = request

        wakeGeneration += 1
        let generation = wakeGeneration
        recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let finished = (result?.isFinal ?? false) || error != nil
            let failure = error.flatMap { SpeechFailure.isCancellation($0) ? nil : SpeechFailure.describe($0) }
            Task { @MainActor [weak self] in
                self?.wakeHeard(text, finished: finished, failure: failure, generation: generation)
            }
        }

        do {
            try startMic { [weak self] buffer in
                request.append(buffer)
                let energy = VoiceController.energy(of: buffer)
                Task { @MainActor [weak self] in
                    // The meter only moves once a request is being spoken.
                    guard let self, self.wakeCapturing else { return }
                    self.level = energy
                }
            }
        } catch {
            cleanupListening()
            throw error
        }
        wakeRunning = true
        wakeCapturing = false
        wakeSessionStart = Date()
    }

    private func wakeHeard(_ text: String?, finished: Bool, failure: String?, generation: Int) {
        // A callback from a session that has since been replaced.
        guard wakeRunning, generation == wakeGeneration else { return }
        if let failure, text == nil, !wakeCapturing {
            // The recognizer itself failed (for example Dictation is off):
            // show why under the avatar and back off before trying again.
            wakeProblem = failure
            wakeFailures += 1
            wakeRetryAt = Date().addingTimeInterval(min(60, pow(2, Double(wakeFailures))))
            stopWakeSession()
            return
        }
        if let text, !text.isEmpty {
            wakeFailures = 0
            wakeProblem = nil
        }
        if let text, let command = WakeWord.command(in: text, phrases: wakePhrases) {
            let now = Date()
            if !wakeCapturing {
                wakeCapturing = true
                isListening = true
                partialTranscript = ""
                wakeCaptureStart = now
                wakeLastChange = now
            }
            if command != partialTranscript {
                partialTranscript = command
                wakeLastChange = now
            }
        }
        if finished {
            if wakeCapturing {
                finishWakeCapture(deliver: true)
            } else {
                stopWakeSession()
            }
        }
    }

    func finishWakeCapture(deliver: Bool) {
        let text = partialTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        stopWakeSession()
        partialTranscript = ""
        if deliver, !text.isEmpty { onWakeCommand?(text) }
    }

    func stopWakeSession() {
        if wakeRunning {
            stopMic()
            recognitionRequest?.endAudio()
            cleanupListening()
        }
        wakeRunning = false
        wakeGeneration += 1
        if wakeCapturing {
            wakeCapturing = false
            isListening = false
            level = 0
        }
    }
}
