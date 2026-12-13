import AegisCore
import AVFoundation
import SwiftUI

/// Plays one camera's live stream: the gateway's HLS route, fetched through
/// a loopback proxy that adds this device's token (CameraStreamProxy).
@MainActor
final class CameraLivePlayer: ObservableObject {
    enum Phase: Equatable {
        /// The gateway is starting its relay; nothing to show yet.
        case starting
        case playing
        /// Was playing and is waiting for more of the stream.
        case stalled
        case failed(CameraFailure)
    }

    @Published private(set) var phase: Phase = .starting
    /// Width over height of the video, once known.
    @Published private(set) var ratio: CGFloat = 16.0 / 9.0
    /// Whether the stream carries sound (a camera without a microphone, or
    /// with one the gateway cannot relay, does not).
    @Published private(set) var hasAudio = false
    /// A live view starts silent: sound is the viewer's choice, each time.
    @Published private(set) var muted = true

    let player = AVPlayer()

    /// How many times a stream that ended is started again without asking.
    static let automaticRetries = 3

    private var proxy: CameraStreamProxy?
    private var observations: [NSKeyValueObservation] = []
    /// Raised by every start and stop, so answers for an older stream are
    /// dropped.
    private var generation = 0
    private var retriesLeft = CameraLivePlayer.automaticRetries
    private var retry: Task<Void, Never>?
    private var wasPlaying = false

    init() {
        player.isMuted = true
        player.allowsExternalPlayback = false
        player.automaticallyWaitsToMinimizeStalling = true
    }

    /// Opens the stream. Safe to call again: the previous one is closed.
    func start(model: AppModel, camera: String, userAsked: Bool = true) async {
        close()
        if userAsked { retriesLeft = Self.automaticRetries }
        generation += 1
        let mine = generation
        phase = .starting
        hasAudio = false
        // Quiet before the first sample: watching a muted camera must not
        // stop the music.
        if muted { CameraAudio.quiet() }
        guard model.cameraHub.available else {
            phase = .failed(model.connection == .online ? .unsupported : .notConnected)
            return
        }
        let proxy = CameraStreamProxy(
            fetch: { [weak model] file, query in
                guard let model else { throw CameraFailure.notConnected }
                return try await model.cameraLiveFile(camera: camera, file: file, query: query)
            },
            onFailure: { [weak self, weak model] failure in
                Task { @MainActor [weak self, weak model] in
                    guard let self, let model, self.generation == mine else { return }
                    self.fail(failure, model: model, camera: camera)
                }
            })
        do {
            let url = try await proxy.start()
            guard generation == mine else {
                proxy.stop()
                return
            }
            self.proxy = proxy
            let item = AVPlayerItem(url: url)
            // As close to the camera as the stream allows.
            item.preferredForwardBufferDuration = 1
            item.automaticallyPreservesTimeOffsetFromLive = true
            observe(item, model: model, camera: camera, generation: mine)
            player.replaceCurrentItem(with: item)
            player.play()
        } catch let failure as CameraFailure {
            proxy.stop()
            if generation == mine { phase = .failed(failure) }
        } catch {
            proxy.stop()
            if generation == mine, !(error is CancellationError) { phase = .failed(.other(error.localizedDescription)) }
        }
    }

    /// Turns the camera's sound on or off.
    func setMuted(_ muted: Bool) {
        self.muted = muted
        if !muted { CameraAudio.unmuted() }
        player.isMuted = muted
        if muted { CameraAudio.quiet() }
    }

    /// Closes the stream. The gateway stops its relay by itself once
    /// nothing asks for the stream any more.
    func stop() {
        generation += 1
        close()
        if !muted { setMuted(true) }
        CameraAudio.done()
    }

    private func close() {
        retry?.cancel()
        retry = nil
        observations.forEach { $0.invalidate() }
        observations.removeAll()
        player.pause()
        player.replaceCurrentItem(with: nil)
        proxy?.stop()
        proxy = nil
        wasPlaying = false
    }

    private func observe(_ item: AVPlayerItem, model: AppModel, camera: String, generation mine: Int) {
        observations.append(item.observe(\.status, options: [.new]) { [weak self, weak model] item, _ in
            guard item.status == .failed else { return }
            let reason = item.error?.localizedDescription
            Task { @MainActor [weak self, weak model] in
                guard let self, let model, self.generation == mine else { return }
                self.fail(.other(reason ?? "The stream could not be played."), model: model, camera: camera)
            }
        })
        observations.append(item.observe(\.tracks, options: [.initial, .new]) { [weak self] item, _ in
            let audio = item.tracks.contains { $0.assetTrack?.mediaType == .audio }
            Task { @MainActor [weak self] in
                guard let self, self.generation == mine, self.hasAudio != audio else { return }
                self.hasAudio = audio
            }
        })
        observations.append(item.observe(\.presentationSize, options: [.new]) { [weak self] item, _ in
            let size = item.presentationSize
            guard size.width > 0, size.height > 0 else { return }
            Task { @MainActor [weak self] in
                guard let self, self.generation == mine else { return }
                self.ratio = size.width / size.height
            }
        })
        observations.append(player.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
            let status = player.timeControlStatus
            Task { @MainActor [weak self] in
                guard let self, self.generation == mine else { return }
                if case .failed = self.phase { return }
                switch status {
                case .playing:
                    self.wasPlaying = true
                    self.retriesLeft = Self.automaticRetries
                    self.phase = .playing
                case .waitingToPlayAtSpecifiedRate:
                    self.phase = self.wasPlaying ? .stalled : .starting
                default:
                    break
                }
            }
        })
    }

    /// The gateway refused a file or the player gave up. The reason the
    /// gateway gave wins over the player's own, which only says that a
    /// file could not be loaded.
    private func fail(_ failure: CameraFailure, model: AppModel, camera: String) {
        if case .failed(let earlier) = phase {
            if case .other = earlier, failure != earlier, !isPlayerError(failure) { phase = .failed(failure) }
            return
        }
        close()
        phase = .failed(failure)
        // A stream that ended (the camera system restarted, the relay was
        // stopped) is opened again by itself a few times.
        guard failure == .upstream || isPlayerError(failure), retriesLeft > 0 else { return }
        retriesLeft -= 1
        let mine = generation
        retry = Task { [weak self, weak model] in
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled, let self, let model, self.generation == mine else { return }
            await self.start(model: model, camera: camera, userAsked: false)
        }
    }

    private func isPlayerError(_ failure: CameraFailure) -> Bool {
        if case .other = failure { return true }
        return false
    }
}

/// The app's audio session while a camera is open (iOS; a Mac has none).
/// Muted, the live view is ambient and mixes, so it interrupts nothing.
/// Unmuted it is playback: the viewer asked for the sound, so it plays
/// with the silent switch on, over whatever else was playing.
enum CameraAudio {
    #if os(iOS)
    private static var took = false

    static func quiet() {
        guard !took else {
            done()
            return
        }
        let session = AVAudioSession.sharedInstance()
        // Leave a session someone else set up (voice) as it is.
        guard session.category == .soloAmbient else { return }
        try? session.setCategory(.ambient, mode: .default, options: [.mixWithOthers])
    }

    static func unmuted() {
        let session = AVAudioSession.sharedInstance()
        guard session.category != .playAndRecord else { return }
        try? session.setCategory(.playback, mode: .moviePlayback)
        try? session.setActive(true)
        took = true
    }

    static func done() {
        guard took else { return }
        took = false
        let session = AVAudioSession.sharedInstance()
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
        try? session.setCategory(.ambient, mode: .default, options: [.mixWithOthers])
    }
    #else
    static func quiet() {}
    static func unmuted() {}
    static func done() {}
    #endif
}

#if os(macOS)
import AppKit

/// The video itself, with no controls: a live camera has nothing to scrub.
struct CameraVideoSurface: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        let layer = AVPlayerLayer(player: player)
        layer.videoGravity = .resizeAspect
        layer.backgroundColor = NSColor.black.cgColor
        view.layer = layer
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        (view.layer as? AVPlayerLayer)?.player = player
    }
}
#else
import UIKit

struct CameraVideoSurface: UIViewRepresentable {
    let player: AVPlayer

    final class Surface: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer? { layer as? AVPlayerLayer }
    }

    func makeUIView(context: Context) -> Surface {
        let view = Surface()
        view.backgroundColor = .black
        view.playerLayer?.videoGravity = .resizeAspect
        view.playerLayer?.player = player
        return view
    }

    func updateUIView(_ view: Surface, context: Context) {
        view.playerLayer?.player = player
    }
}
#endif
