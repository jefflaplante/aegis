import AegisCore
import AVFoundation
import SwiftUI

/// Plays one camera's live stream in one quality: the gateway's HLS route,
/// fetched through a loopback proxy that adds this device's token
/// (CameraStreamProxy). CameraLiveFeed goes from one quality to another.
@MainActor
final class CameraLivePlayer: ObservableObject, Identifiable, CameraVideoSource {
    enum Phase: Equatable {
        /// The gateway is starting its relay; nothing to show yet.
        case starting
        case playing
        /// Was playing and is waiting for more of the stream.
        case stalled
        case failed(CameraFailure)
    }

    @Published private(set) var phase: Phase = .starting
    /// The video's size in pixels, once known.
    @Published private(set) var size: CGSize = .zero
    /// The first frame is on the layer: it can be shown.
    @Published var picture = false
    /// Whether the stream carries sound (a camera without a microphone, or
    /// with one the gateway cannot relay, does not).
    @Published private(set) var hasAudio = false

    let quality: CameraQuality
    let player = AVPlayer()
    var plays: Bool { phase == .playing }
    /// Where it is drawn.
    weak var layer: AVPlayerLayer?

    /// How many times a stream that ended is started again without asking.
    nonisolated static let automaticRetries = 3

    private var proxy: CameraStreamProxy?
    private var observations: [NSKeyValueObservation] = []
    /// Raised by every start and stop, so answers for an older stream are
    /// dropped.
    private var generation = 0
    private let retries: Int
    private var retriesLeft: Int
    private var retry: Task<Void, Never>?
    private var wasPlaying = false

    init(quality: CameraQuality = .standard, retries: Int = CameraLivePlayer.automaticRetries) {
        self.quality = quality
        self.retries = retries
        retriesLeft = retries
        player.isMuted = true
        player.allowsExternalPlayback = false
        player.automaticallyWaitsToMinimizeStalling = true
    }

    /// Opens the stream. Safe to call again: the previous one is closed.
    func start(model: AppModel, camera: String, userAsked: Bool = true) async {
        close()
        if userAsked { retriesLeft = retries }
        generation += 1
        let mine = generation
        phase = .starting
        hasAudio = false
        size = .zero
        picture = false
        let quality = self.quality
        guard model.cameraHub.available else {
            phase = .failed(model.connection == .online ? .unsupported : .notConnected)
            return
        }
        let proxy = CameraStreamProxy(
            fetch: { [weak model] file, query in
                guard let model else { throw CameraFailure.notConnected }
                return try await model.cameraLiveFile(camera: camera, quality: quality, file: file, query: query)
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

    /// Closes the stream. The gateway stops its relay by itself once
    /// nothing asks for the stream any more.
    func stop() {
        generation += 1
        close()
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
                self.size = size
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
                    self.retriesLeft = self.retries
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
        // stopped) is opened again by itself a few times. So is one there was
        // no room for: the relay of a camera left just now makes room in a
        // few seconds.
        guard failure == .upstream || failure == .busy || isPlayerError(failure), retriesLeft > 0 else { return }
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

/// What a video surface shows.
@MainActor
protocol CameraVideoSource: AnyObject, Sendable {
    var player: AVPlayer { get }
    var layer: AVPlayerLayer? { get set }
    var picture: Bool { get set }
    var plays: Bool { get }
}

/// The video itself, with no controls.
struct CameraVideoSurface {
    let live: any CameraVideoSource

    /// Tells the player when its first frame is there.
    @MainActor
    final class Watcher {
        private var ready: NSKeyValueObservation?

        func attach(_ layer: AVPlayerLayer, to live: any CameraVideoSource) {
            layer.videoGravity = .resizeAspect
            layer.player = live.player
            live.layer = layer
            ready = layer.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak live] layer, _ in
                let now = layer.isReadyForDisplay
                Task { @MainActor [weak live] in
                    guard let live, live.picture != now else { return }
                    #if os(macOS)
                    // The layer is empty while the video is in a window of
                    // its own. It comes back to a player that goes on.
                    if !now, live.plays { return }
                    #endif
                    live.picture = now
                }
            }
        }
    }

    @MainActor func makeCoordinator() -> Watcher { Watcher() }
}

#if os(macOS)
import AppKit

extension CameraVideoSurface: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        let layer = AVPlayerLayer()
        view.layer = layer
        view.wantsLayer = true
        context.coordinator.attach(layer, to: live)
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {}
}
#else
import UIKit

extension CameraVideoSurface: UIViewRepresentable {
    final class Surface: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
    }

    func makeUIView(context: Context) -> Surface {
        let view = Surface()
        if let layer = view.layer as? AVPlayerLayer { context.coordinator.attach(layer, to: live) }
        return view
    }

    func updateUIView(_ view: Surface, context: Context) {}
}
#endif
