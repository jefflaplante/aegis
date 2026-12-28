import AegisCore
import AVFoundation
import AVKit
import Combine
import SwiftUI

/// The live picture of one camera, from the stream that suits the size it is
/// drawn at. Where that takes the camera's own resolution, that stream is
/// opened at once: a new stream waits for the camera's next keyframe, and one
/// after the other would wait twice. When the picture is enlarged later, a
/// second player is opened behind the first and takes its place once it has a
/// picture, so there is no gap. When the better one does not play here, or
/// the connection cannot keep up with it, the standard one takes over the
/// same way, and `note` says so.
@MainActor
final class CameraLiveFeed: ObservableObject {
    @Published private(set) var shown = CameraLivePlayer()
    /// Opened behind `shown`, to take its place.
    @Published private(set) var coming: CameraLivePlayer?
    /// Why this is not the camera's own resolution.
    @Published private(set) var note: String?
    /// A live view starts silent: sound is the viewer's choice, each time.
    @Published private(set) var muted = true
    /// The standard stream's width in pixels, once known.
    @Published private(set) var standardWidth: Double = CameraZoom.usualStandard
    /// The video is in a window of its own.
    @Published private(set) var floating = false

    /// How long a better stream may take to show a picture.
    static let patience: TimeInterval = 20
    /// The same for one that was opened first: nothing else shows meanwhile.
    static let firstPatience: TimeInterval = 14
    /// How long it may wait for more before the standard one is preferred.
    static let stall: TimeInterval = 8
    /// When a better stream is asked for again after there was no room.
    static let busyPause: TimeInterval = 20

    private var model: AppModel?
    private var camera = ""
    private var running = false
    private var offered = false
    private var wantsHigh = false
    private var highWorks = true
    private var highAfter = Date.distantPast
    /// The better stream was opened first and has shown nothing yet.
    private var first = false
    private var held = false
    private var watches: Set<AnyCancellable> = []
    private var timer: Task<Void, Never>?
    #if os(macOS)
    private var floater: CameraFloater?
    #endif

    init() { watch() }

    var phase: CameraLivePlayer.Phase { shown.phase }
    var hasAudio: Bool { shown.hasAudio }
    /// Whether asking for a better picture can bring one.
    var canSharpen: Bool {
        offered && highWorks && shown.quality == .standard && (coming != nil || highAfter <= Date())
    }

    /// Opens a camera, or the same one again.
    func start(model: AppModel, camera: String, high: Bool) async {
        stopPlayers()
        self.model = model
        self.camera = camera
        offered = high
        highWorks = true
        highAfter = .distantPast
        note = nil
        standardWidth = model.cameraHub.standardWidths[camera] ?? CameraZoom.usualStandard
        running = true
        // Quiet before the first sample: watching a muted camera must not
        // stop the music.
        if muted { CameraAudio.quiet() }
        first = high && wantsHigh
        shown = first ? CameraLivePlayer(quality: .high, retries: 0) : CameraLivePlayer()
        watch()
        hear()
        let opened = shown
        if first {
            after(Self.firstPatience) { feed in
                guard feed.shown === opened, !opened.picture else { return }
                feed.fall(.other("It showed no picture."))
            }
        }
        await opened.start(model: model, camera: camera)
    }

    /// Closes the streams. The gateway stops its relays by itself once
    /// nothing asks for them any more.
    /// - Parameter forRecording: a recording is played instead, which may
    ///   have the sound now.
    func stop(forRecording: Bool = false) {
        stopPlayers()
        running = false
        guard !forRecording else { return }
        muted = true
        CameraAudio.done()
    }

    private func stopPlayers() {
        #if os(macOS)
        floater?.stop()
        floater = nil
        #endif
        floating = false
        timer?.cancel()
        timer = nil
        watches = []
        shown.stop()
        coming?.stop()
        coming = nil
    }

    /// Whether the picture is drawn larger than the standard stream is.
    func want(high: Bool) {
        guard wantsHigh != high else { return }
        wantsHigh = high
        if high, running, offered, highWorks, !first, coming == nil, shown.quality == .standard, !shown.picture,
           shown.phase == .starting, let model {
            // It has nothing to show yet, so there is nothing to keep.
            Task { [camera] in
                guard running, self.camera == camera, shown.quality == .standard, !shown.picture else { return }
                await start(model: model, camera: camera, high: true)
            }
            return
        }
        look()
    }

    func setMuted(_ muted: Bool) {
        self.muted = muted
        if !muted { CameraAudio.unmuted() }
        hear()
        if muted { CameraAudio.quiet() }
    }

    /// While something else than the live picture is looked at there is no
    /// sound with it.
    func hold(_ held: Bool) {
        self.held = held
        hear()
    }

    private func hear() { shown.player.isMuted = muted || held }

    // MARK: One stream after the other

    private func watch() {
        watches = []
        for player in [shown, coming].compactMap({ $0 }) {
            player.objectWillChange
                .receive(on: RunLoop.main)
                .sink { [weak self] _ in
                    self?.objectWillChange.send()
                    self?.look()
                }
                .store(in: &watches)
        }
    }

    /// What there is to do now that something changed.
    private func look() {
        guard running else { return }
        if shown.quality == .standard, shown.size.width > 0, standardWidth != Double(shown.size.width) {
            standardWidth = Double(shown.size.width)
            model?.cameraHub.standardWidths[camera] = standardWidth
        }
        // The layer in the floating window is the one to keep.
        guard !floating else { return }
        if let coming {
            if coming.phase == .playing, coming.picture, coming.size.width > 0 {
                take(coming)
            } else if case .failed(let failure) = coming.phase {
                giveUp(coming, failure)
            }
            return
        }
        switch (shown.quality, shown.phase) {
        case (.high, .failed(let failure)):
            fall(failure)
        case (.high, _) where first && !shown.picture:
            break // its time to begin runs
        case (.high, .stalled):
            first = false
            if timer == nil {
                after(Self.stall) { feed in
                    guard feed.shown.quality == .high, feed.shown.phase == .stalled else { return }
                    feed.highWorks = false
                    feed.note = "The connection does not keep up with the full resolution, so this is the standard picture."
                    feed.open(.standard)
                }
            }
        case (.high, _):
            first = false
            timer?.cancel()
            timer = nil
        case (.standard, .playing):
            if wantsHigh, canSharpen, shown.size.width > 0 { open(.high) }
        default:
            break
        }
    }

    /// The better stream ended or never began. The standard one starts over,
    /// and tries again itself.
    private func fall(_ failure: CameraFailure) {
        first = false
        timer?.cancel()
        timer = nil
        refuse(failure)
        shown.stop()
        shown = CameraLivePlayer()
        watch()
        hear()
        if let model { Task { [shown, camera] in await shown.start(model: model, camera: camera) } }
    }

    private func open(_ quality: CameraQuality) {
        guard let model, coming == nil else { return }
        let next = CameraLivePlayer(quality: quality, retries: 0)
        next.player.isMuted = true
        coming = next
        watch()
        Task { [camera] in await next.start(model: model, camera: camera) }
        after(Self.patience) { feed in
            guard let coming = feed.coming, coming === next else { return }
            feed.giveUp(coming, .other("It showed no picture."))
        }
    }

    private func take(_ next: CameraLivePlayer) {
        timer?.cancel()
        timer = nil
        let old = shown
        coming = nil
        shown = next
        watch()
        hear()
        old.stop()
        if next.quality == .high { note = nil }
        look()
    }

    private func giveUp(_ player: CameraLivePlayer, _ failure: CameraFailure) {
        timer?.cancel()
        timer = nil
        player.stop()
        coming = nil
        watch()
        if player.quality == .high { refuse(failure) }
    }

    private func refuse(_ failure: CameraFailure) {
        switch failure {
        case .busy:
            highAfter = Date().addingTimeInterval(Self.busyPause)
            note = "All live streams are in use, so this is the standard picture."
            after(Self.busyPause) { $0.look() }
        case .notConnected, .offline, .upstream:
            highAfter = Date().addingTimeInterval(Self.busyPause)
            after(Self.busyPause) { $0.look() }
        default:
            highWorks = false
            note = "The full-resolution stream does not play on this device, so this is the standard picture."
        }
    }

    private func after(_ seconds: TimeInterval, _ then: @escaping @MainActor (CameraLiveFeed) -> Void) {
        timer?.cancel()
        timer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            self.timer = nil
            then(self)
        }
    }

    // MARK: A window of its own

    #if os(macOS)
    var canFloat: Bool { AVPictureInPictureController.isPictureInPictureSupported() && (floating || shown.picture) }

    func toggleFloating() {
        if floating {
            floater?.stop()
            return
        }
        guard let layer = shown.layer, let floater = CameraFloater(layer: layer, change: { [weak self] on in
            guard let self else { return }
            guard self.floating != on else { return }
            self.floating = on
            if !on { self.look() }
        }) else { return }
        coming?.stop()
        coming = nil
        watch()
        self.floater = floater
        floater.start()
    }
    #endif
}

#if os(macOS)
import AppKit

/// Picture in picture for a player's layer.
@MainActor
private final class CameraFloater: NSObject, @preconcurrency AVPictureInPictureControllerDelegate {
    private let controller: AVPictureInPictureController
    private let change: (Bool) -> Void

    init?(layer: AVPlayerLayer, change: @escaping (Bool) -> Void) {
        guard let controller = AVPictureInPictureController(playerLayer: layer) else { return nil }
        self.controller = controller
        self.change = change
        super.init()
        controller.delegate = self
    }

    func start() {
        // Whether it is possible is known a moment after the controller is
        // made.
        Task {
            for _ in 0..<20 where !controller.isPictureInPicturePossible {
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
            controller.startPictureInPicture()
        }
    }

    func stop() { controller.stopPictureInPicture() }

    func pictureInPictureControllerWillStartPictureInPicture(_ controller: AVPictureInPictureController) { change(true) }
    func pictureInPictureControllerWillStopPictureInPicture(_ controller: AVPictureInPictureController) { change(false) }
    func pictureInPictureControllerDidStopPictureInPicture(_ controller: AVPictureInPictureController) { change(false) }
    func pictureInPictureController(
        _ controller: AVPictureInPictureController, failedToStartPictureInPictureWithError error: any Error
    ) { change(false) }
    func pictureInPictureController(
        _ controller: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler done: @escaping (Bool) -> Void
    ) {
        NSApp.activate()
        done(true)
    }
}
#endif
