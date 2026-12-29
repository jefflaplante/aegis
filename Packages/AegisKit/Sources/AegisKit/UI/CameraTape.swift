import AegisCore
import AegisScene
import AVFoundation
import SwiftUI

/// One stream of recorded video: the gateway's session, played through the
/// loopback proxy.
@MainActor
final class CameraTapeStream: Identifiable, CameraVideoSource {
    let info: CameraPlayInfo
    let quality: String
    let player = AVPlayer()
    weak var layer: AVPlayerLayer?
    /// The layer has a picture. It may still be one from before the start.
    var picture = false { didSet { if picture != oldValue { changed?() } } }
    var plays: Bool { player.timeControlStatus == .playing }
    /// The picture asked for is the one on the layer.
    var ready: Bool { picture && sought }
    private(set) var sought = false
    private(set) var size = CGSize.zero
    private(set) var hasAudio = false
    private(set) var finished = false

    var changed: (() -> Void)?
    var failed: ((CameraFootageFailure) -> Void)?

    private var proxy: CameraStreamProxy?
    private var observations: [NSKeyValueObservation] = []
    private var ends: NSObjectProtocol?
    private let end: () -> Void

    init(info: CameraPlayInfo, quality: String, end: @escaping () -> Void) {
        self.info = info
        self.quality = quality
        self.end = end
        size = CGSize(width: info.width, height: info.height)
        hasAudio = info.audio
        player.allowsExternalPlayback = false
    }

    func open(fetch: @escaping CameraStreamProxy.Fetch) async throws {
        let proxy = CameraStreamProxy(fetch: fetch, onFailure: { [weak self] failure in
            Task { @MainActor [weak self] in self?.failed?(.init(failure)) }
        })
        self.proxy = proxy
        let item = AVPlayerItem(url: try await proxy.start())
        guard self.proxy != nil else { throw CancellationError() }
        item.preferredForwardBufferDuration = 6
        observations.append(item.observe(\.status, options: [.new]) { [weak self] item, _ in
            let status = item.status, reason = item.error?.localizedDescription
            Task { @MainActor [weak self] in
                guard let self else { return }
                if status == .readyToPlay { self.seekToStart() }
                if status == .failed { self.failed?(.other(reason ?? "The recording could not be played.")) }
            }
        })
        observations.append(item.observe(\.presentationSize, options: [.new]) { [weak self] item, _ in
            let size = item.presentationSize
            Task { @MainActor [weak self] in
                guard let self, size.width > 0, self.size != size else { return }
                self.size = size
                self.changed?()
            }
        })
        observations.append(player.observe(\.timeControlStatus, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in self?.changed?() }
        })
        ends = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.finished = true
                self?.changed?()
            }
        }
        player.replaceCurrentItem(with: item)
    }

    /// The list begins at the keyframe before the moment asked for.
    private func seekToStart() {
        guard !sought else { return }
        player.seek(to: CMTime(seconds: info.skip, preferredTimescale: 90000), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, !self.sought else { return }
                self.sought = true
                self.changed?()
            }
        }
    }

    /// The moment on the layer.
    var date: Date? { sought ? player.currentItem?.currentDate() : nil }

    /// Goes to `date` if that is in what has been loaded, without a gap in
    /// the recording between.
    func seek(to date: Date) async -> Bool {
        guard sought, let item = player.currentItem, let now = item.currentDate() else { return false }
        let to = CMTimeAdd(item.currentTime(), CMTime(seconds: date.timeIntervalSince(now), preferredTimescale: 90000))
        guard item.loadedTimeRanges.contains(where: { $0.timeRangeValue.containsTime(to) }) else { return false }
        guard await player.seek(to: to, toleranceBefore: .zero, toleranceAfter: .zero), let landed = item.currentDate() else { return false }
        return abs(landed.timeIntervalSince(date)) < 1
    }

    func close() {
        guard proxy != nil || player.currentItem != nil else { return }
        observations.forEach { $0.invalidate() }
        observations = []
        if let ends { NotificationCenter.default.removeObserver(ends) }
        ends = nil
        changed = nil
        failed = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
        proxy?.stop()
        proxy = nil
        end()
    }
}

/// Where recorded video comes from.
@MainActor
struct CameraTapeSource {
    /// Asked anew each time: the connection may have changed.
    let api: () -> MediaAPI?
    let hub: CameraHub

    init(hub: CameraHub, api: @escaping () -> MediaAPI?) {
        self.hub = hub
        self.api = api
    }

    init(_ model: AppModel) {
        self.init(hub: model.cameraHub) { [weak model] in model?.mediaAPI }
    }
}

/// Plays what a camera recorded: from any moment, on from there, forwards
/// and back, and still pictures while somebody drags along the timeline. The
/// old picture stays until the new one is there, so it is never black.
@MainActor
final class CameraTape: ObservableObject {
    enum Phase: Equatable {
        case idle
        /// Waits for the first picture of a new place.
        case starting
        case playing
        case paused
        /// Waits for more of the recording.
        case waiting
        /// Nothing more was recorded.
        case ended
        case failed(CameraFootageFailure)
    }

    struct Still: Equatable {
        var date: Date
        var image: CGImage
    }

    @Published private(set) var phase = Phase.idle
    /// The moment shown, or the one under the finger.
    @Published private(set) var time = Date()
    @Published private(set) var shown: CameraTapeStream?
    @Published private(set) var coming: CameraTapeStream?
    /// The picture that covers the video: while dragging, and until the
    /// video of a new place is there.
    @Published private(set) var still: Still?
    @Published private(set) var scrubbing = false
    @Published private(set) var fast = false
    /// It began later than asked, where the next recording begins.
    @Published private(set) var note: String?

    /// It plays only this, over and over.
    var loop: DateInterval?

    private var source: CameraTapeSource?
    private var camera = ""
    private let client = String(UUID().uuidString.filter(\.isHexDigit).prefix(12))
    private var wantsPlay = false
    private var muted = true
    private var high = false
    private var enlarged = false
    /// Raised by every new place, so answers for an older one are dropped.
    private var generation = 0
    /// It is on its way to another moment of the stream that is shown.
    private var going = false
    private var ticker: Task<Void, Never>?
    private var opening: Task<Void, Never>?
    private var stills: [Still] = []
    private var wanted: Date?
    /// The requests for pictures on their way.
    private var lanes: [Task<Void, Never>?] = [nil, nil, nil]
    private var pause: Task<Void, Never>?
    private var asked = Date.distantPast
    private var tries = 0
    /// Small pictures from all over the day.
    private(set) var strip: [Still] = []

    /// How far apart the requests are: the gateway asks the camera system
    /// for about four pictures a second.
    private static let apart: TimeInterval = 0.27
    private static let maxStills = 80
    private static let maxStrip = 200

    var size: CGSize {
        if let shown, shown.size.width > 0 { return shown.size }
        return still.map { CGSize(width: $0.image.width, height: $0.image.height) } ?? .zero
    }
    var hasAudio: Bool { shown?.hasAudio ?? false }
    var running: Bool { wantsPlay }
    var canSharpen: Bool {
        guard let source, let shown else { return false }
        return shown.quality != "high" && !source.hub.tooLarge.contains(camera)
    }

    /// Looks as it does at `time`, for pictures of the view.
    func pose(_ phase: Phase, at time: Date, still: CGImage?, scrubbing: Bool = false) {
        self.phase = phase
        self.time = time
        self.still = still.map { Still(date: time, image: $0) }
        self.scrubbing = scrubbing
        wantsPlay = phase == .playing
    }

    // MARK: Going somewhere

    /// Plays `camera` from `date`. `picture` is shown until the video is there.
    func play(source: CameraTapeSource, camera: String, at date: Date, picture: CGImage? = nil, paused: Bool = false) {
        if self.camera != camera { forget() }
        self.source = source
        self.camera = camera
        wantsPlay = !paused
        scrubbing = false
        time = date
        if let picture { still = Still(date: date, image: picture) }
        open(date)
    }

    private func forget() {
        stop()
        stills = []
        strip = []
    }

    func stop() {
        generation += 1
        ticker?.cancel()
        ticker = nil
        opening?.cancel()
        opening = nil
        for lane in lanes.indices {
            lanes[lane]?.cancel()
            lanes[lane] = nil
        }
        pause?.cancel()
        pause = nil
        wanted = nil
        coming?.close()
        coming = nil
        shown?.close()
        shown = nil
        still = nil
        scrubbing = false
        wantsPlay = false
        note = nil
        loop = nil
        phase = .idle
    }

    private func open(_ date: Date) {
        guard let source, let api = source.api() else {
            phase = .failed(.other(CameraFailure.notConnected.message))
            return
        }
        generation += 1
        let mine = generation, camera = self.camera
        going = false
        phase = .starting
        note = nil
        coming?.close()
        coming = nil
        opening?.cancel()
        let phone = Self.isPhone
        let quality = CameraFootage.quality(
            needsHigh: high, enlarged: enlarged, phone: phone, tooLarge: source.hub.tooLarge.contains(camera))
        opening = Task { [weak self, client] in
            do {
                let info = try await api.cameraPlay(id: camera, at: date, quality: quality, client: client)
                guard let self, self.generation == mine, !Task.isCancelled else {
                    // A newer stream of this client ends it anyway.
                    return
                }
                if quality == "high", info.width > CameraFootage.widest {
                    source.hub.tooLarge.insert(camera)
                    self.open(date)
                    return
                }
                let stream = CameraTapeStream(info: info, quality: quality) {
                    Task { await api.cameraPlayEnd(id: camera, session: info.session) }
                }
                stream.changed = { [weak self, weak stream] in
                    guard let self, let stream else { return }
                    self.look(at: stream, mine)
                }
                stream.failed = { [weak self] failure in self?.fail(failure, mine, date: date, quality: quality) }
                stream.player.isMuted = true
                self.coming = stream
                try await stream.open { file, query in
                    guard let api = await source.api() else { throw CameraFailure.notConnected }
                    return try await api.cameraPlayFile(id: camera, session: info.session, file: file, query: query)
                }
                if info.start.timeIntervalSince(date) > 20 {
                    self.note = "Nothing was recorded at that time. This is the next recording."
                }
            } catch {
                guard let self, !(error is CancellationError), !Task.isCancelled else { return }
                self.fail(.init(error), mine, date: date, quality: quality)
            }
        }
    }

    private static var isPhone: Bool {
        #if os(iOS)
        return UIDevice.current.userInterfaceIdiom == .phone
        #else
        return false
        #endif
    }

    private func fail(_ failure: CameraFootageFailure, _ mine: Int, date: Date, quality: String) {
        guard generation == mine, failure != .superseded else { return }
        if failure == .ended {
            // Nobody asked for more for a while, as when paused. It is opened
            // again when it is wanted.
            if !wantsPlay { return }
            open(time)
            return
        }
        if case .other = failure, quality == "high", shown?.quality != "high", let source, !source.hub.tooLarge.contains(camera), coming != nil {
            // The full size does not play here; the smaller one may.
            source.hub.tooLarge.insert(camera)
            open(date)
            return
        }
        coming?.close()
        coming = nil
        ticker?.cancel()
        ticker = nil
        shown?.player.pause()
        phase = .failed(failure)
    }

    /// Something about a stream changed.
    private func look(at stream: CameraTapeStream, _ mine: Int) {
        if stream === coming, stream.ready, generation == mine {
            let old = shown
            shown = stream
            coming = nil
            still = scrubbing ? still : nil
            phase = .waiting
            old?.close()
            // The session of the new stream has ended the old one's already.
            if let date = stream.date, !scrubbing { time = date }
            run()
        }
        guard stream === shown, coming == nil, !scrubbing, !going else { return }
        // What was shown before a new place failed is only paused.
        if case .failed = phase { return }
        objectWillChange.send()
        if stream.finished {
            if wantsPlay, let loop {
                go(to: loop.start)
                return
            }
            phase = .ended
            return
        }
        switch stream.player.timeControlStatus {
        case .playing: phase = .playing
        case .paused: phase = wantsPlay ? .waiting : .paused
        default: phase = .waiting
        }
    }

    /// Makes the player do what is wanted of it.
    private func run() {
        guard let shown else { return }
        going = false
        hear()
        if wantsPlay, !scrubbing { shown.player.play() } else { shown.player.pause() }
        ticker?.cancel()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                self.tick()
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
        }
        look(at: shown, generation)
    }

    private func tick() {
        guard let shown, !scrubbing, !going, coming == nil else { return }
        if phase != .starting, let date = shown.date, abs(date.timeIntervalSince(time)) > 0.05 { time = date }
        if wantsPlay, phase == .playing, let loop, time > loop.end.addingTimeInterval(-0.1) {
            go(to: loop.start)
            return
        }
        // Near the end of what is loaded AVPlayer goes back to 1x by itself.
        let rate: Float = fast ? 2 : 1
        if wantsPlay, shown.player.timeControlStatus == .playing, shown.player.rate != rate { shown.player.rate = rate }
    }

    func setMuted(_ muted: Bool) {
        self.muted = muted
        hear()
    }

    private func hear() { shown?.player.isMuted = muted || scrubbing }

    // MARK: Controls

    func toggle() {
        if case .failed = phase {
            wantsPlay = true
            open(time)
            return
        }
        if phase == .ended { return }
        wantsPlay.toggle()
        guard shown != nil, coming == nil else { return }
        if wantsPlay, Date().timeIntervalSince(pausedAt ?? .distantFuture) > 30 {
            // The gateway has closed it by now.
            open(time)
            return
        }
        pausedAt = wantsPlay ? nil : Date()
        run()
    }

    private var pausedAt: Date?

    /// Stops playing, and does not try again what has failed.
    func rest() {
        switch phase {
        case .failed, .ended, .idle: wantsPlay = false
        default: if wantsPlay { toggle() }
        }
    }

    /// Plays from `date`, whatever it did before.
    func play(from date: Date) {
        scrubbing = false
        wantsPlay = true
        pausedAt = nil
        go(to: date)
    }

    func toggleFast() {
        fast.toggle()
        tick()
    }

    func go(to date: Date) {
        note = nil
        time = date
        guard let shown, coming == nil, !shown.finished else {
            open(date)
            return
        }
        if case .failed = phase {
            open(date)
            return
        }
        generation += 1
        let mine = generation
        going = true
        phase = .waiting
        rebind(shown, mine)
        Task {
            let done = await shown.seek(to: date)
            guard generation == mine else { return }
            if done {
                still = nil
                run()
            } else {
                open(date)
            }
        }
    }

    private func rebind(_ stream: CameraTapeStream, _ mine: Int) {
        let date = time, quality = stream.quality
        stream.changed = { [weak self, weak stream] in
            guard let self, let stream else { return }
            self.look(at: stream, mine)
        }
        stream.failed = { [weak self] failure in self?.fail(failure, mine, date: date, quality: quality) }
    }

    /// Whether the picture is drawn larger than the smaller size has pixels,
    /// and whether somebody enlarged it.
    func want(high: Bool, enlarged: Bool) {
        guard self.high != high || self.enlarged != enlarged else { return }
        self.high = high
        self.enlarged = enlarged
        guard let source, let shown, coming == nil, !scrubbing else { return }
        let quality = CameraFootage.quality(
            needsHigh: high, enlarged: enlarged, phone: Self.isPhone, tooLarge: source.hub.tooLarge.contains(camera))
        // It goes over while the other one goes on.
        if quality == "high", shown.quality != "high" { open(time.addingTimeInterval(wantsPlay ? 1 : 0)) }
    }

    // MARK: Dragging

    func scrub(to date: Date, pictures: [Still], width: Int) {
        if !scrubbing {
            scrubbing = true
            generation += 1
            opening?.cancel()
            coming?.close()
            coming = nil
            if phase != .idle { phase = .paused }
            shown?.player.pause()
            hear()
        }
        note = nil
        time = date
        nearest(date, among: pictures)
        want(date, width: width)
    }

    /// The picture nearest to `date` of all at hand. However far it is, it is
    /// better than one that never changes: `away` says when it is from.
    private func nearest(_ date: Date, among more: [Still]) {
        guard let best = [stills, strip, more].joined().min(by: {
            abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date))
        }) else { return }
        if let video = shown?.date, abs(video.timeIntervalSince(date)) < abs(best.date.timeIntervalSince(date)) {
            still = nil
        } else if still != best {
            still = best
        }
    }

    /// When the picture is from, where that is not the time the finger is at.
    var away: Date? {
        guard scrubbing, let date = still?.date ?? shown?.date, abs(date.timeIntervalSince(time)) >= 5 else { return nil }
        return date
    }

    /// A few pictures are on their way at a time, each asked for where the
    /// finger was then. When one is here the next is for where it is now.
    private func want(_ date: Date, width: Int) {
        wanted = date
        tries = 0
        fetch(width: width)
    }

    private func fetch(width: Int) {
        guard let date = wanted, let api = source?.api() else { return }
        if stills.contains(where: { abs($0.date.timeIntervalSince(date)) < 0.9 }) {
            wanted = nil
            return
        }
        guard let lane = lanes.indices.first(where: { lanes[$0] == nil }) else { return }
        // Not all at once, or they would show the same place.
        let rest = Self.apart - Date().timeIntervalSince(asked)
        guard rest <= 0 else {
            if pause == nil {
                pause = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: UInt64(rest * 1_000_000_000))
                    guard !Task.isCancelled, let self else { return }
                    self.pause = nil
                    self.fetch(width: width)
                }
            }
            return
        }
        wanted = nil
        asked = Date()
        // The gateway drops a client's older wish for its newer one, so each
        // lane has a name of its own.
        let camera = self.camera, client = self.client + String(lane)
        lanes[lane] = Task { [weak self] in
            var got: Still?
            if let (data, taken) = try? await api.cameraFootageStill(id: camera, at: date, width: width, client: client),
               let image = await Task.detached(priority: .userInitiated, operation: { ImagePrep.decode(data, maxSide: width) }).value {
                got = Still(date: taken, image: image)
            } else {
                try? await Task.sleep(nanoseconds: 400_000_000)
            }
            guard !Task.isCancelled, let self else { return }
            self.lanes[lane] = nil
            if let got {
                self.stills.append(got)
                if self.stills.count > Self.maxStills { self.stills.removeFirst() }
                if self.scrubbing || self.phase == .starting { self.nearest(self.time, among: []) }
            } else if self.wanted == nil, self.scrubbing, self.time == date, self.tries < 3 {
                // The finger still waits there.
                self.tries += 1
                self.wanted = date
            }
            self.fetch(width: width)
        }
    }

    // MARK: Small pictures of the day

    /// Fetches the small pictures of `range`, a few all over it first and then
    /// what lies between them, one after the other. Ends when cancelled.
    func loadStrip(source: CameraTapeSource, camera: String, range: DateInterval, step: TimeInterval, missing: [DateInterval]) async {
        prepare(source: source, camera: camera)
        var fails = 0
        for date in CameraStrip.dates(in: range, step: step, missing: missing, now: Date()) {
            guard !strip.contains(where: { abs($0.date.timeIntervalSince(date)) < 1 }) else { continue }
            guard !Task.isCancelled, self.camera == camera, let api = source.api() else { return }
            if let (data, taken) = try? await api.cameraFootageStrip(id: camera, at: date),
               let image = await Task.detached(priority: .utility, operation: { ImagePrep.decode(data, maxSide: 320) }).value {
                guard !Task.isCancelled, self.camera == camera else { return }
                fails = 0
                strip.append(Still(date: taken, image: image))
                if strip.count > Self.maxStrip { strip.removeFirst() }
                if scrubbing { nearest(time, among: []) }
            } else {
                fails += 1
                guard fails < 5 else { return }
                try? await Task.sleep(nanoseconds: UInt64(fails) * 2_000_000_000)
            }
        }
    }

    /// The finger let go: it plays on from there, or stays paused.
    func release(source: CameraTapeSource, camera: String, play: Bool) {
        let date = time
        scrubbing = false
        wantsPlay = play
        self.source = source
        self.camera = camera
        // The still stays until the video is there.
        go(to: date)
    }

    /// Sets it up for dragging before anything was played.
    func prepare(source: CameraTapeSource, camera: String) {
        if self.camera != camera { forget() }
        self.source = source
        self.camera = camera
    }
}
