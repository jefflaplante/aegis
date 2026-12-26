import AegisCore
import AVFoundation
import Foundation

/// The rattle of a split-flap board changing: a soft clack for each step,
/// a few at once at most. Off when the user muted it (Config, or the
/// speaker on a board's tile), and on an iPhone or iPad silent with the
/// ring switch: the sound is ambient, and never stops other audio.
@MainActor
public final class FlapSound {
    public static let shared = FlapSound()

    /// The user's setting (AppSettings.flapSound).
    public var enabled = true

    /// At most this many clacks sound at once.
    static let voiceCap = 8

    private var players: [AVAudioPlayer] = []
    private var next = 0
    private var rattle: Task<Void, Never>?
    /// The run the rattle is for, so that one board drawn twice (the home
    /// screen and a sheet) is heard once.
    private var sounding: FlapRun?

    /// Starts the sound of `run`, taking over from any other.
    func play(_ run: FlapRun) {
        guard enabled, run.longest > 0, sounding != run else { return }
        guard prepare() else { return }
        rattle?.cancel()
        sounding = run
        rattle = Task { @MainActor [weak self] in
            for step in 0..<run.longest {
                // Against the run's own clock, so the sound does not drift
                // from the flaps.
                let due = run.start + Double(step + 1) * FlapRun.step
                let wait = due - Date().timeIntervalSinceReferenceDate
                if wait > 0 {
                    do { try await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) } catch { return }
                } else if wait < -0.2 {
                    // Far behind (the app was held up): skip, do not bunch.
                    continue
                }
                guard let self, !Task.isCancelled else { return }
                self.clack(voices: FlapClack.voices(moving: run.moving(atStep: step)))
            }
            if self?.sounding == run { self?.sounding = nil }
        }
    }

    /// Stops the sound of `run`, if it is the one sounding (its board went
    /// out of view), or of anything with nil.
    public func stop(_ run: FlapRun? = nil) {
        guard run == nil || run == sounding else { return }
        rattle?.cancel()
        rattle = nil
        sounding = nil
        // A clack already started, or set to start a few milliseconds on.
        for player in players { player.stop() }
    }

    /// The run that is sounding, and how many clacks have been asked for:
    /// for tests.
    var soundingRun: FlapRun? { sounding }
    private(set) var clacks = 0

    private func clack(voices: Int) {
        clacks += 1
        guard !players.isEmpty else { return }
        for voice in 0..<voices {
            let player = players[next % players.count]
            next += 1
            player.volume = Float.random(in: 0.35...0.7) * (voice == 0 ? 1 : 0.7)
            player.currentTime = 0
            // Not all on the same instant: that is one louder clack.
            if voice == 0 {
                player.play()
            } else {
                player.play(atTime: player.deviceCurrentTime + Double.random(in: 0.006...0.03))
            }
        }
    }

    /// Makes the players once, and asks for an audio session that mixes
    /// with whatever else is playing. False when sound should not be made
    /// now.
    private func prepare() -> Bool {
        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        // Voice is using the microphone, or a camera's live view the
        // speaker: no rattle over either, and their session stays theirs.
        guard session.category == .ambient || session.category == .soloAmbient else { return false }
        if session.category == .soloAmbient {
            try? session.setCategory(.ambient, mode: .default, options: [.mixWithOthers])
        }
        #endif
        if players.isEmpty {
            players = (0..<Self.voiceCap).compactMap { index in
                let player = try? AVAudioPlayer(data: FlapClack.wav(variant: index))
                player?.prepareToPlay()
                return player
            }
        }
        return !players.isEmpty
    }
}
