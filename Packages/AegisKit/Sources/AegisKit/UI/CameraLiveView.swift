import AegisCore
import AegisScene
import SwiftUI

// A camera over the whole window: its live picture, as large as there is room
// for up to every pixel it has, and what it recognized. Sizes and steps are
// AegisCore/CameraView.swift; the streams are CameraLiveFeed.

struct CameraLiveView: View {
    let model: AppModel
    @ObservedObject var hub: CameraHub
    @ObservedObject var events: CameraEventLog
    let camera: LiveCamera
    /// How it comes and goes.
    @ObservedObject var flight: CameraFlight

    @StateObject private var feed = CameraLiveFeed()
    @StateObject private var tape: CameraTape
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.windowInView) private var windowInView
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    @State private var stage: CameraStage
    @State private var kinds = Set(CameraDetection.Kind.allCases)
    /// Nil: today, also after midnight.
    @State private var picked: Date?
    @State private var panel: Bool
    @State private var zoom: CameraZoom.Mode = .fit
    @State private var offset: CGSize = .zero
    /// The camera's sound is on, live or recorded.
    @State private var sound = false
    /// The part of the day the timeline shows.
    @State private var stretch = CameraTimeWindow(day: CameraDayLog.day(of: Date()))
    /// It plays on when the finger lets go of the timeline.
    @State private var resumes = true
    /// A part of the recording is being saved.
    @State private var clip: CameraClipRange?
    /// The handle the keys move.
    @State private var clipPart = CameraClipRange.Part.start
    @StateObject private var saver = CameraClipSaver()
    /// What the timeline showed before.
    @State private var wider: CameraTimeWindow?
    @State private var resting: Task<Void, Never>?
    /// 100% was chosen, and the stream that has it is on its way.
    @State private var sharpening = false
    /// The size it is drawn at, as a part of its own.
    @State private var percent = 100
    @State private var controls = true
    @State private var touched = Date()
    /// A still picture until the stream has its first frame, and instead of
    /// one in demo mode.
    @State private var poster: CGImage?
    /// When `poster` was taken: it must not be taken for the live picture.
    @State private var posterAt: Date?
    /// How many pixels across the whole picture is drawn.
    @State private var pixels: Double = 0
    /// Where the picture's room is, by whether the view is stacked. A phone
    /// that is turned swaps one layout for the other, and the one that goes
    /// still tells its place after the new one has.
    @State private var rooms: [Bool: CGRect] = [:]
    @State private var upright = false
    @Environment(\.decisionCenter) private var decisions
    #if os(macOS)
    /// Full screen was turned on here, so Escape turns it off first.
    @State private var wentFull = false
    #endif

    private static let panelWidth: CGFloat = 300
    /// How long the controls stay after the last touch.
    private static let linger: TimeInterval = 3.5

    init(model: AppModel, hub: CameraHub, camera: LiveCamera, flight: CameraFlight, tape: CameraTape? = nil) {
        _tape = StateObject(wrappedValue: tape ?? CameraTape())
        self.model = model
        self.hub = hub
        events = hub.events
        self.camera = camera
        self.flight = flight
        _stage = State(initialValue: camera.event.map { Self.stage(for: $0, hub: hub) } ?? .live)
        _picked = State(initialValue: Self.otherDay(camera.event))
        _panel = State(initialValue: camera.event != nil)
    }

    /// The day of `event` unless that is today.
    private static func otherDay(_ event: CameraEvent?) -> Date? {
        event.flatMap { Calendar.current.isDateInToday($0.start) ? nil : $0.start }
    }

    /// Its video, or its still where nothing was recorded.
    private static func stage(for event: CameraEvent, hub: CameraHub) -> CameraStage {
        guard hub.plays else { return .detection(event) }
        let start = DateInterval(start: event.start, duration: 1)
        let missing = hub.footage?.cameras[event.camera]?.missing(in: start, now: Date()) ?? []
        return missing.isEmpty ? .recording(event) : .detection(event)
    }

    private var plays: Bool { hub.plays && keeps }
    private var demo: Bool { model.demoActive }
    private var keeps: Bool { hub.keepsEvents }
    private var appShowing: Bool { AppShowing.now(windowInView: windowInView, scenePhase: scenePhase) }
    private var runs: Bool { ((appShowing && !stage.isRecording) || feed.floating) && !demo }

    private struct PosterKey: Equatable { var camera: String; var live: Bool }

    private struct StreamKey: Equatable { var camera: String; var runs: Bool; var high: Bool }
    private struct StripKey: Equatable { var camera: String; var range: DateInterval; var day: Date?; var ready: Bool; var step: TimeInterval? }
    private struct DayKey: Equatable { var day: DateInterval; var generation: Int; var reading: Bool }

    var body: some View {
        // The line at the present moves, and at midnight the day does.
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let now = context.date, day = CameraDayLog.day(of: picked ?? now)
            GeometryReader { geometry in
                let layout = CameraViewLayout(geometry.size)
                ZStack {
                    Color.black
                        .opacity((flight.flies ? flight.part : 1) * max(0.3, 1 - flight.pull / 500))
                        .ignoresSafeArea()
                    if flight.flies || flight.marks > 0 {
                        CameraTrailing(tail: flight.tail) { CameraFlightLines(part: flight.part, tail: $0, path: path) }
                            .opacity(flight.marks)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                    switch layout {
                    case .wide, .bare:
                        HStack(spacing: 0) {
                            filled(layout, day: day, now: now)
                            if panel, keeps, layout == .wide {
                                side(day: day, now: now).frame(width: Self.panelWidth).modifier(landing(0.12))
                            }
                        }
                    case .stacked:
                        stacked(geometry.size, day: day, now: now)
                    }
                }
                .onChange(of: layout == .stacked, initial: true) { _, now in upright = now }
            }
            .task(id: DayKey(day: day, generation: events.generation, reading: appShowing && keeps)) {
                if appShowing, hub.servesFootage { model.refreshCameraFootage() }
                if appShowing, keeps { await model.followCameraDay(day) }
            }
        }
        .overlay { marks }
        .overlay { flashes }
        .modifier(CameraClipSheet(saver: saver))
        .coordinateSpace(.named(CameraLiveHost.space))
        .background(keys)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(flight.covers ? .isModal : [])
        .accessibilityHidden(!flight.covers)
        .onChange(of: flight.phase) { _, now in
            guard now == .closing else { return }
            feed.hold(true)
            tape.setMuted(true)
            endClip()
            withAnimation(CameraFlight.closing) {
                zoom = .fit
                offset = .zero
            }
        }
        .task(id: PosterKey(camera: camera.id, live: !stage.isRecording)) {
            if !stage.isRecording || poster == nil { await loadPoster() }
        }
        .task { if case .recording(let event?) = stage { watch(event) } }
        .onChange(of: tape.time) { _, time in
            guard !tape.scrubbing, stage.isRecording else { return }
            if let clip, stretch.range.start <= clip.start, stretch.range.end >= clip.end { return }
            stretch.follow(time)
        }
        .onChange(of: tape.phase) { _, now in
            // It has caught up with the present.
            if now == .ended, clip == nil, stage.isRecording, Date().timeIntervalSince(tape.time) < 60 { show(.live) }
            if case .failed(.nothing) = now { model.refreshCameraFootage(maxAge: 3) }
        }
        .onChange(of: tape.note) { _, note in if note != nil { model.refreshCameraFootage(maxAge: 3) } }
        .onChange(of: tape.canSharpen) { settle() }
        // Small pictures of the stretch shown, for the finger to go over.
        // They come after the camera's own picture.
        .task(id: StripKey(camera: camera.id, range: stretch.range, day: picked, ready: appShowing && plays && flight.landed, step: hub.footage?.strip)) {
            guard appShowing, plays, flight.landed, let step = hub.footage?.strip else { return }
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            let day = CameraDayLog.day(of: picked ?? Date()), range = stretch.day == day ? stretch.range : day
            await tape.loadStrip(
                source: CameraTapeSource(model), camera: camera.id, range: range, step: step, missing: missing(range, now: Date()))
        }
        .onChange(of: appShowing) { _, showing in
            if !showing, tape.running, !tape.scrubbing { tape.toggle() }
        }
        // The streams run only while they can be seen. Behind another app on
        // a phone, or in a Mac window that is in the Dock or wholly covered,
        // they would keep the gateway relaying for nobody.
        .task(id: StreamKey(camera: camera.id, runs: runs, high: hub.servesHigh)) {
            guard runs else {
                feed.stop(forRecording: stage.isRecording)
                return
            }
            feed.setMuted(!sound)
            // The room is measured first: it decides which stream to open.
            for _ in 0..<20 where pixels == 0 { try? await Task.sleep(nanoseconds: 5_000_000) }
            guard !Task.isCancelled else { return }
            await feed.start(model: model, camera: camera.id, high: hub.servesHigh)
        }
        .task(id: touched) {
            guard controls else { return }
            try? await Task.sleep(nanoseconds: UInt64(Self.linger * 1_000_000_000))
            guard !Task.isCancelled, mayFade else { return }
            controls = false
            #if os(macOS)
            NSCursor.setHiddenUntilMouseMoves(true)
            #endif
        }
        .onChange(of: camera) { _, now in
            show(now.event.map { Self.stage(for: $0, hub: hub) } ?? .live)
            picked = Self.otherDay(now.event) ?? picked
            touch()
        }
        .onChange(of: saver.kept) { touch() }
        .onChange(of: feed.canSharpen) { settle() }
        .onChange(of: feed.shown.quality) { settle() }
        .onDisappear {
            tape.stop()
            feed.stop()
        }
    }

    // MARK: What happened on this camera

    /// This camera's detections of the day, newest first.
    private func shownEvents(_ day: DateInterval) -> [CameraEvent] {
        events.days[day.start]?.log.events(cameras: [camera.id], kinds: kinds) ?? []
    }

    private func show(_ next: CameraStage) {
        endClip()
        stage = next
        zoom = .fit
        offset = .zero
        sharpening = false
        feed.hold(next != .live)
        if case .recording(let event) = next {
            if let event { watch(event) }
        } else {
            tape.stop()
        }
        touch()
    }

    private func neighbor(_ shown: [CameraEvent], later: Bool) -> CameraStage? {
        if stage.isRecording {
            return CameraStage.next(from: tape.time, in: shown, later: later).map { Self.stage(for: $0, hub: hub) } ?? (later ? .live : nil)
        }
        guard let next = stage.next(in: shown, later: later) else { return nil }
        return next.event.map { Self.stage(for: $0, hub: hub) } ?? next
    }

    private func step(later: Bool) {
        let day = CameraDayLog.day(of: picked ?? Date())
        if let next = neighbor(shownEvents(day), later: later) { show(next) }
    }

    // MARK: Recorded video

    /// How long before a detection its video begins.
    private static let lead: TimeInterval = 3

    private func watch(_ event: CameraEvent) {
        guard !demo else { return }
        tape.setMuted(!sound)
        tape.play(source: CameraTapeSource(model), camera: camera.id, at: event.start.addingTimeInterval(-Self.lead), picture: events.still(event.id))
    }

    private func go(to date: Date) {
        guard Date().timeIntervalSince(date) > CameraScrubber.delay + 0.5 else { return show(.live) }
        if stage.isRecording {
            stage = .recording(nil)
            tape.go(to: date)
        } else {
            tape.setMuted(!sound)
            show(.recording(nil))
            tape.play(source: CameraTapeSource(model), camera: camera.id, at: date)
        }
        touch()
    }

    private func jump(_ seconds: TimeInterval) {
        go(to: (stage.isRecording ? tape.time : Date().addingTimeInterval(-CameraScrubber.delay)).addingTimeInterval(seconds))
    }

    private func scrub(to date: Date) {
        if !tape.scrubbing {
            resumes = !stage.isRecording || tape.running
            tape.prepare(source: CameraTapeSource(model), camera: camera.id)
            tape.setMuted(!sound)
        }
        if stage != .recording(nil) {
            if !stage.isRecording {
                zoom = .fit
                offset = .zero
                sharpening = false
                feed.hold(true)
            }
            stage = .recording(nil)
        }
        let day = CameraDayLog.day(of: picked ?? Date())
        let near = shownEvents(day).filter { abs($0.start.timeIntervalSince(date)) < 600 }
            .compactMap { event in events.still(event.id).map { CameraTape.Still(date: event.start, image: $0) } }
        tape.scrub(to: date, pictures: near, width: 640)
        touch()
    }

    private func release(at date: Date) {
        guard Date().timeIntervalSince(date) > CameraScrubber.delay + 0.5 else { return show(.live) }
        tape.release(source: CameraTapeSource(model), camera: camera.id, play: resumes)
        touch()
    }

    private func setSound(_ on: Bool) {
        sound = on
        feed.setMuted(!on)
        tape.setMuted(!on)
    }

    // MARK: Choosing a part to save

    private func beginClip(day: DateInterval, now: Date, shown: [CameraEvent]) {
        let time = tape.time, near = CameraClipRange.around
        func covers(_ event: CameraEvent) -> Bool {
            time >= event.start.addingTimeInterval(-near) && time <= (event.end ?? now).addingTimeInterval(near)
        }
        let event = stage.event.flatMap { covers($0) ? $0 : nil } ?? shown.first(where: covers)
        guard let range = CameraClipRange(
            around: time, event: event, longest: hub.footage?.longestClip ?? 300, day: day, missing: missing(day, now: now), now: Date())
        else { return }
        tape.rest()
        if tape.fast { tape.toggleFast() }
        wider = stretch.day == day ? stretch : CameraTimeWindow(day: day)
        stretch = range.window(day: day)
        clipPart = .start
        clip = range
        if tape.phase == .paused || tape.phase == .waiting, range.interval.contains(time) {
            touch()
        } else {
            place(at: range.start)
        }
    }

    private func endClip() {
        guard clip != nil else { return }
        clip = nil
        saver.reset()
        resting?.cancel()
        if tape.scrubbing { restClip() }
        tape.loop = nil
        if let wider, wider.day == stretch.day { stretch = wider }
        wider = nil
        touch()
    }

    private func setClip(_ range: CameraClipRange) {
        clip = range
        saver.reset()
        if tape.loop != nil { tape.loop = range.interval }
        touch()
    }

    /// Shows the moment under a handle.
    private func watchClip(_ part: CameraClipRange.Part) {
        guard let clip else { return }
        resting?.cancel()
        clipPart = part == .whole ? clipPart : part
        // Where the video ends there is no picture of the very end.
        scrub(to: clip.moment(part).addingTimeInterval(part == .end && clip.stop(.end) == .recorded ? -0.25 : 0))
    }

    /// The finger let go: it stays there, paused.
    private func restClip() {
        tape.release(source: CameraTapeSource(model), camera: camera.id, play: false)
        touch()
    }

    private func nudgeClip(_ part: CameraClipRange.Part, _ seconds: TimeInterval) {
        guard var range = clip else { return }
        range.grow(now: Date())
        range.move(part, to: range.moment(part).addingTimeInterval(seconds))
        if range != clip { setClip(range) }
        watchClip(part)
        resting = Task {
            try? await Task.sleep(nanoseconds: 400_000_000)
            if !Task.isCancelled { restClip() }
        }
    }

    private func markClip(_ part: CameraClipRange.Part) {
        guard var range = clip else { return }
        range.grow(now: Date())
        range.mark(part, at: tape.time)
        clipPart = part
        setClip(range)
    }

    private func playClip() {
        guard let clip else { return }
        resting?.cancel()
        if tape.running, !tape.scrubbing {
            tape.toggle()
        } else {
            tape.loop = clip.interval
            let inside = tape.time >= clip.start && tape.time < clip.end.addingTimeInterval(-0.5)
            tape.play(from: inside ? tape.time : clip.start)
        }
        touch()
    }

    private func saveClip() {
        guard let clip else { return }
        tape.rest()
        saver.save(api: model.mediaAPI, camera: camera, range: clip) { endClip() }
        touch()
    }

    private func clipEdit(_ range: CameraClipRange, shown: [CameraEvent], now: Date) -> CameraClipEdit {
        CameraClipEdit(
            range: Binding(get: { clip ?? range }, set: { if clip != nil { setClip($0) } }), selected: clipPart,
            marks: shown.flatMap { [$0.start, $0.end ?? now] } + [tape.time],
            moved: { watchClip($0) }, done: { ran in
                // Both handles are in view again.
                if ran, let clip, clip.start < stretch.range.start || clip.end > stretch.range.end {
                    stretch.show(max(clip.length * 1.3, stretch.range.duration), with: clip.start.addingTimeInterval(clip.length / 2))
                }
                restClip()
            }, nudge: { nudgeClip($0, $1) })
    }

    private func clipControls(_ range: CameraClipRange) -> some View {
        CameraClipBar(saver: saver, playing: tape.running && !tape.scrubbing, onPlay: { playClip() }, onSave: { saveClip() }, onCancel: { endClip() })
    }

    private func touch() {
        controls = true
        touched = Date()
    }

    /// The controls go only from a live picture that plays.
    private var mayFade: Bool {
        guard !voiceOver, !sharpening, clip == nil, saver.kept == nil else { return false }
        if stage.isRecording { return tape.phase == .playing && !tape.scrubbing }
        return stage == .live && (demo || feed.phase == .playing)
    }

    // MARK: Layouts

    /// The picture over all there is, with the controls on it.
    private func filled(_ layout: CameraViewLayout, day: DateInterval, now: Date) -> some View {
        ZStack {
            // The way is measured and drawn on the picture's whole room, the
            // part under the title bar or the notch included.
            flying(stageView, upright: false).ignoresSafeArea()
            VStack(spacing: 0) {
                topBar(layout)
                    .modifier(landing(0))
                    .padding(.horizontal, 12)
                    .padding(.bottom, 24)
                    .background(shade(.top))
                Spacer(minLength: 0)
                VStack(spacing: 8) {
                    if layout == .wide, clip == nil, others.count > 1 { switcher }
                    if keeps { dayBar(day: day, now: now, scale: layout == .wide) }
                }
                .padding(.horizontal, 12)
                .padding(.top, 24)
                .padding(.bottom, 8)
                .background(shade(.bottom))
                .modifier(landing(0.06))
            }
            .opacity(controls ? 1 : 0)
            .allowsHitTesting(controls)
            .accessibilityHidden(!controls)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: controls)
        }
        #if os(macOS)
        .onContinuousHover { phase in
            if case .active = phase, !controls || Date().timeIntervalSince(touched) > 0.5 { touch() }
        }
        #endif
    }

    private func shade(_ edge: VerticalEdge) -> some View {
        LinearGradient(
            colors: [.black.opacity(0.75), .black.opacity(0)],
            startPoint: edge == .top ? .top : .bottom, endPoint: edge == .top ? .bottom : .top)
            .ignoresSafeArea()
            .allowsHitTesting(false)
    }

    /// A phone held upright: the picture, and under it what is there to do.
    private func stacked(_ size: CGSize, day: DateInterval, now: Date) -> some View {
        let shape = videoSize
        return VStack(spacing: 0) {
            topBar(.stacked).padding(.horizontal, 4).modifier(landing(0))
            flying(
                stageView
                    .frame(height: min(size.width * shape.height / max(shape.width, 1), size.height * 0.5))
                    .clipped(),
                upright: true)
                .zIndex(1)
            VStack(spacing: 0) {
                if others.count > 1 { switcher.padding(.horizontal, 12).padding(.top, 10) }
                if keeps {
                    dayBar(day: day, now: now, scale: true).padding(.horizontal, 4).padding(.top, 6)
                    detections(day: day, now: now)
                } else {
                    Spacer(minLength: 0)
                }
            }
            .modifier(landing(0.08))
        }
    }

    private func side(day: DateInterval, now: Date) -> some View {
        detections(day: day, now: now)
            .background(Theme.void.ignoresSafeArea())
            .overlay(alignment: .leading) { Rectangle().fill(Theme.line).frame(width: 1).ignoresSafeArea() }
    }

    // MARK: Coming and going

    private var room: CGRect { rooms[upright] ?? .zero }

    private var path: CameraFlightPath {
        let size = CameraZoom(video: videoSize, room: room.size, density: 1).fitted
        return CameraFlightPath(from: flight.from, cut: flight.cut, to: room.width < 1 ? .zero : CGRect(
            x: room.midX - size.width / 2, y: room.midY - size.height / 2, width: size.width, height: size.height))
    }

    /// The picture on its way between its thumbnail and its place.
    private func flying(_ stage: some View, upright: Bool) -> some View {
        stage
            .modifier(CameraFlightEffect(
                part: flight.part, pull: flight.pull, path: path, room: room, fades: flight.phase == .closing))
            // Read outside of the effect, which would move what is read.
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(CameraLiveHost.space)) } action: { rooms[upright] = $0 }
            .opacity(flight.phase == .locking ? 0 : 1)
    }

    @ViewBuilder
    private var marks: some View {
        if flight.flies || flight.marks > 0 {
            CameraTrailing(tail: flight.tail) { CameraFlightMarks(part: flight.part, tail: $0, lock: flight.lock, path: path) }
                .opacity(flight.marks)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    /// The rectangles that flash at both ends of the way.
    @ViewBuilder
    private var flashes: some View {
        if !path.isEmpty {
            Group {
                if flight.flash > 0 { CameraFlash(rect: path.from.insetBy(dx: -3, dy: -3), cut: max(path.cut, 8), amount: flight.flash) }
                if flight.arrival > 0 { CameraFlash(rect: path.to, cut: 16, amount: flight.arrival) }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    /// The controls come once the picture is there, and go at once.
    private func landing(_ delay: Double) -> CameraLanding { CameraLanding(landed: flight.landed, delay: delay) }

    // MARK: The large picture

    /// The size in pixels of what is drawn.
    private var videoSize: CGSize {
        if stage.isRecording, tape.size.width > 0 { return tape.size }
        if feed.shown.picture, feed.shown.size.width > 0, !demo { return feed.shown.size }
        if let event = stage.event, let still = events.still(event.id) {
            return CGSize(width: still.width, height: still.height)
        }
        if let poster = poster ?? hub.shot(camera.id).image { return CGSize(width: poster.width, height: poster.height) }
        return CGSize(width: 1280, height: 720)
    }

    private var stageView: some View {
        CameraStageView(
            video: videoSize, standardWidth: stage.isRecording ? CameraZoom.usualStandard : feed.standardWidth,
            zooms: stage == .live || stage.isRecording, mode: $zoom, offset: $offset,
            onNeed: { need($0) },
            onPercent: { percent = $0 },
            onPixels: { pixels = $0 },
            onPull: { flight.pull = $0 },
            onPulled: {
                if flight.pull > 90 { model.closeCamera() } else { withAnimation(.spring(duration: 0.25, bounce: 0)) { flight.pull = 0 } }
            },
            onTap: {
                // The second click of a double click that opened it.
                guard flight.landed else { return }
                if controls, mayFade { controls = false } else { touch() }
            },
            onDoubleTap: toggleSize
        ) {
            ZStack {
                if let poster = poster ?? hub.shot(camera.id).image, demo || !feed.shown.picture {
                    // As sharp as the live picture will be, or nearly, so it
                    // is not dimmed. The line under the name says what it is.
                    Image(decorative: poster, scale: 1).resizable()
                        .opacity(stage.isRecording ? 0.35 : 1)
                }
                if stage.isRecording {
                    recorded
                } else if !demo {
                    // The one that is coming lies behind the one shown. Each
                    // keeps its view when they trade places, and with it the
                    // picture on its layer.
                    ForEach([feed.coming, feed.shown].compactMap { $0 }, id: \.id) { live in
                        CameraVideoSurface(live: live)
                            .opacity(live.picture ? 1 : 0)
                            .zIndex(live === feed.shown ? 1 : 0)
                            .accessibilityHidden(true)
                    }
                }
            }
            .accessibilityElement()
            .accessibilityLabel(stage.isRecording ? "\(camera.title), recording" : "\(camera.title), live picture")
            .accessibilityValue(status.text)
        } cover: {
            if stage.isRecording {
                tapeCover
            } else if let event = stage.event {
                CameraStillView(event: event, model: model, whole: true)
                    .accessibilityElement()
                    .accessibilityLabel("Picture of the detection: \(event.title), \(CameraClock.text(event.start))")
            } else {
                notice
            }
        }
    }

    /// Recorded video, the new place's behind the old one's until it has a
    /// picture, and a still over both while there is none.
    private var recorded: some View {
        ZStack {
            ForEach([tape.coming, tape.shown].compactMap { $0 }, id: \.id) { stream in
                CameraVideoSurface(live: stream)
                    .opacity(stream === tape.shown ? 1 : 0.01)
                    .zIndex(stream === tape.shown ? 1 : 0)
                    .accessibilityHidden(true)
            }
            if let still = tape.still {
                Image(decorative: still.image, scale: 1).resizable().zIndex(2)
            }
        }
    }

    @ViewBuilder
    private var tapeCover: some View {
        if case .failed(let failure) = tape.phase {
            VStack(spacing: 10) {
                CameraNotice(title: failure.title, message: failure.message, warn: true)
                HUDButton(title: "Try again") { tape.toggle() }
            }
        } else if case .recording(let event?) = stage, tape.phase == .starting || tape.phase == .idle, tape.still == nil {
            CameraStillView(event: event, model: model, whole: true).allowsHitTesting(false)
        } else if tape.scrubbing {
            VStack {
                VStack(spacing: 2) {
                    Text(verbatim: tape.time.formatted(date: .omitted, time: .standard))
                        .font(Theme.mono(22)).monospacedDigit().foregroundStyle(.white)
                    if let away = tape.away {
                        Text(verbatim: "Picture from \(away.formatted(date: .omitted, time: .standard))")
                            .font(Theme.mono(11)).monospacedDigit().foregroundStyle(Theme.text.opacity(0.7))
                    }
                }
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(.black.opacity(0.6), in: ChamferedRect(cut: 6))
                    .padding(.top, 64)
                Spacer()
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        } else if tape.phase == .starting || tape.phase == .waiting {
            ProgressView().controlSize(.small).tint(Theme.accent)
                .padding(10).background(.black.opacity(0.5), in: Circle())
                .allowsHitTesting(false)
        } else if tape.phase == .ended {
            CameraNotice(title: "End of the recording", message: nil, warn: false)
        }
    }

    @ViewBuilder
    private var notice: some View {
        if feed.floating {
            CameraNotice(title: "In its own window", message: nil, warn: false).allowsHitTesting(false)
        } else if !demo {
            switch feed.phase {
            case .starting where feed.shown.picture:
                EmptyView()
            case .starting:
                VStack(spacing: 10) {
                    ProgressView().controlSize(.small).tint(Theme.accent)
                    CameraNotice(title: "Starting stream", message: nil, warn: false)
                }
                .opacity(poster == nil ? 1 : 0)
                .allowsHitTesting(false)
            case .failed(let failure):
                VStack(spacing: 10) {
                    CameraNotice(title: failure.title, message: failure.message, warn: true)
                    if failure.retries {
                        HUDButton(title: "Try again") {
                            Task { await feed.start(model: model, camera: camera.id, high: hub.servesHigh) }
                        }
                    }
                }
            case .playing, .stalled:
                EmptyView()
            }
        }
    }

    // MARK: Size

    private func need(_ high: Bool) {
        let large = high || sharpening || zoom == .native
        feed.want(high: large)
        tape.want(high: large, enlarged: sharpening || zoom != .fit)
    }

    private var canSharpen: Bool { stage.isRecording ? tape.canSharpen : feed.canSharpen }

    private func toggleSize() {
        guard flight.landed else { return }
        touch()
        guard stage == .live || stage.isRecording else { return }
        if sharpening || zoom != .fit {
            sharpening = false
            animated { zoom = .fit; offset = .zero }
        } else if canSharpen {
            sharpening = true
            need(true)
        } else {
            animated { zoom = .native }
        }
    }

    /// 100% was waiting for the better stream, which is here or not to be had.
    private func settle() {
        guard sharpening, !canSharpen else { return }
        sharpening = false
        animated { zoom = .native }
        touch()
    }

    private func animated(_ change: () -> Void) {
        if reduceMotion { change() } else { withAnimation(.easeInOut(duration: 0.2), change) }
    }

    private var sizeName: String {
        if sharpening { return "100%…" }
        return zoom == .fit ? "Fit" : "\(percent)%"
    }

    // MARK: Bars

    @ViewBuilder
    private var statusText: some View {
        let font = Theme.body(11).monospacedDigit()
        if stage.isRecording, status.color == Theme.accent {
            // Without the day where there is no room: the list names it.
            ViewThatFits(in: .horizontal) {
                Text(verbatim: status.text).lineLimit(1)
                Text(verbatim: "Recording, \(tape.time.formatted(date: .omitted, time: .standard))").lineLimit(1)
                Text(verbatim: status.text)
            }
            .font(font).foregroundStyle(status.color).accessibilityLabel(status.text)
        } else {
            Text(verbatim: status.text).font(font).foregroundStyle(status.color)
        }
    }

    private var status: (text: String, color: Color) {
        if stage.isRecording {
            if case .failed(let failure) = tape.phase { return (failure.title, Theme.warn) }
            let time = tape.time.formatted(date: .omitted, time: .standard)
            let when = Calendar.current.isDateInToday(tape.time) ? time
                : "\(tape.time.formatted(.dateTime.month(.abbreviated).day())), \(time)"
            return ("Recording, \(when)", Theme.accent)
        }
        if case .detection(let event) = stage {
            let time = event.start.formatted(date: .omitted, time: .standard)
            let when = Calendar.current.isDateInToday(event.start) ? time
                : "\(event.start.formatted(.dateTime.month(.abbreviated).day())), \(time)"
            return ("\(event.title), \(when), \(event.length(now: Date()))", event.kind.color)
        }
        if demo { return ("Demo picture", Theme.dim) }
        switch feed.phase {
        case .starting:
            guard poster != nil, let at = posterAt else { return ("Starting live", Theme.warn) }
            return ("Starting live, picture from \(at.formatted(date: .omitted, time: .standard))", Theme.warn)
        case .playing: return ("Live", Theme.ok)
        case .stalled: return ("Waiting for the camera", Theme.warn)
        case .failed(let failure): return (failure.title, Theme.warn)
        }
    }

    private func topBar(_ layout: CameraViewLayout) -> some View {
        HStack(alignment: .center, spacing: 0) {
            CameraControl(symbol: "xmark", label: "Close camera") { model.closeCamera() }
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: camera.title).font(Theme.body(14).weight(.semibold)).foregroundStyle(Theme.text)
                HStack(spacing: 5) {
                    Circle().fill(status.color).frame(width: 6, height: 6).accessibilityHidden(true)
                    statusText
                }
                if let note = stage.isRecording ? tape.note : stage == .live ? feed.note : nil {
                    Text(verbatim: note).font(Theme.body(10)).foregroundStyle(Theme.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .lineLimit(2)
            .padding(.leading, 6)
            .accessibilityElement(children: .combine)
            Spacer(minLength: 6)
            if stage != .live {
                HUDButton(title: "Live", symbol: "dot.radiowaves.left.and.right", tint: Theme.ok) { show(.live) }
                    .fixedSize()
                    .frame(minHeight: 44)
                    .accessibilityLabel("Back to the live picture")
            }
            if stage == .live || stage.isRecording { pictureControls }
            if keeps, layout == .wide {
                CameraControl(symbol: "list.bullet.rectangle", label: panel ? "Hide detections" : "Show detections", on: panel) {
                    if reduceMotion { panel.toggle() } else { withAnimation(.easeInOut(duration: 0.2)) { panel.toggle() } }
                    touch()
                }
            }
            fullScreenControl
        }
    }

    @ViewBuilder
    private var pictureControls: some View {
        if !demo, stage.isRecording ? tape.hasAudio : feed.hasAudio {
            CameraControl(
                symbol: sound ? "speaker.wave.2.fill" : "speaker.slash.fill",
                label: sound ? "Turn camera sound off" : "Turn camera sound on", on: sound
            ) {
                setSound(!sound)
                touch()
            }
        }
        Button(action: toggleSize) {
            Text(verbatim: sizeName)
                .font(Theme.mono(12)).monospacedDigit()
                .foregroundStyle(zoom == .fit && !sharpening ? Theme.text : Theme.accent)
                .frame(minWidth: 48, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(zoom == .fit ? "Show at 100%" : "Fit")
        .accessibilityLabel("Picture size")
        .accessibilityValue(sizeName)
        .accessibilityHint(zoom == .fit ? "Shows every pixel" : "Shows the whole picture")
        #if os(macOS)
        if !demo, !stage.isRecording, feed.canFloat {
            CameraControl(symbol: feed.floating ? "pip.exit" : "pip.enter", label: "Picture in picture", on: feed.floating) {
                feed.toggleFloating()
                touch()
            }
        }
        #endif
    }

    @ViewBuilder
    private var fullScreenControl: some View {
        #if os(macOS)
        CameraControl(symbol: "arrow.up.left.and.arrow.down.right", label: "Full screen") {
            if let window = NSApp.keyWindow ?? NSApp.mainWindow {
                wentFull = !window.styleMask.contains(.fullScreen)
                window.toggleFullScreen(nil)
            }
            touch()
        }
        #else
        // The view covers all of an iPad already. A phone turns the picture
        // on its side.
        if UIDevice.current.userInterfaceIdiom == .phone {
            CameraControl(symbol: "arrow.up.left.and.arrow.down.right", label: "Full screen") {
                Self.turnPhone()
                touch()
            }
        }
        #endif
    }

    #if os(iOS)
    private static func turnPhone() {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }) else { return }
        let upright = scene.interfaceOrientation.isPortrait
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: upright ? .landscapeRight : .portrait))
    }
    #endif

    // MARK: Other cameras

    private var others: [CameraWallSpec.Entry] { CameraWallSpec().shown(hub.cameras) }

    private var switcher: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(others, id: \.camera) { entry in
                    let name = hub.cameras[entry.camera]?.name ?? "Camera", current = entry.camera == camera.id
                    Button {
                        if !current { model.openCamera(CameraNodeSpec(camera: entry.camera, label: name)) }
                        touch()
                    } label: {
                        CameraThumb(model: model, shot: hub.shot(entry.camera), camera: entry.camera, name: name, current: current)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(name)
                    .accessibilityAddTraits(current ? .isSelected : [])
                }
            }
            .padding(1)
        }
        .scrollIndicators(.hidden)
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityLabel("Cameras")
    }

    // MARK: Detections

    @ViewBuilder
    private func dayBar(day: DateInterval, now: Date, scale: Bool) -> some View {
        if plays { tapeBar(day: day, now: now) } else { stillsBar(day: day, now: now, scale: scale) }
    }

    private func missing(_ day: DateInterval, now: Date) -> [DateInterval] {
        hub.footage?.cameras[camera.id]?.missing(in: day, now: now) ?? []
    }

    /// The timeline of recorded video and what plays it.
    private func tapeBar(day: DateInterval, now: Date) -> some View {
        let held = events.days[day.start], shown = shownEvents(day), head = stage.isRecording ? tape.time : stage.event?.start
        let window = Binding(get: { stretch.day == day ? stretch : CameraTimeWindow(day: day) }, set: { stretch = $0 })
        return VStack(spacing: 0) {
            if let kept = saver.kept {
                CameraClipNotice(kept: kept) { saver.dismiss() }.frame(maxWidth: 560).padding(.horizontal, 10).padding(.bottom, 8)
            }
            if let clip { CameraClipTimes(range: clip, selected: clipPart, day: day).padding(.horizontal, 10).padding(.bottom, 4) }
            CameraScrubber(
                name: camera.title, window: window, events: shown, kinds: kinds, missing: missing(day, now: now),
                unheard: held?.known == true ? held?.log.gaps(now: now) ?? [] : [], current: stage.event, head: head, now: now,
                onSelect: { show(Self.stage(for: $0, hub: hub)) },
                onGo: { if clip == nil { go(to: $0) } else { place(at: $0) } }, onScrub: { scrub(to: $0) },
                onRelease: { if clip == nil { release(at: $0) } else { restClip() } },
                clip: clip.map { clipEdit($0, shown: shown, now: now) })
                .padding(.horizontal, 10)
            if let clip { clipControls(clip) } else { transport(day: day, now: now, shown: shown, head: head, window: window) }
        }
    }

    /// The playhead, while a part is chosen.
    private func place(at date: Date) {
        resting?.cancel()
        scrub(to: date)
        restClip()
    }

    private func transport(
        day: DateInterval, now: Date, shown: [CameraEvent], head: Date?, window: Binding<CameraTimeWindow>
    ) -> some View {
        HStack(spacing: 0) {
            CameraControl(symbol: "backward.end.fill", label: "Previous detection", enabled: neighbor(shown, later: false) != nil) {
                step(later: false)
            }
            CameraControl(symbol: "gobackward.10", label: "Back 10 seconds") { jump(-10) }
            CameraControl(symbol: tape.running ? "pause.fill" : "play.fill", label: tape.running ? "Pause" : "Play", enabled: stage.isRecording) {
                tape.toggle()
                touch()
            }
            CameraControl(symbol: "goforward.10", label: "Forward 10 seconds", enabled: stage.isRecording) { jump(10) }
            CameraControl(symbol: "forward.end.fill", label: "Next detection", enabled: neighbor(shown, later: true) != nil) {
                step(later: true)
            }
            Spacer(minLength: 0)
            textControl(tape.fast ? "2x" : "1x", label: "Speed", value: tape.fast ? "Double" : "Normal", on: tape.fast, enabled: stage.isRecording) {
                tape.toggleFast()
                touch()
            }
            CameraControl(symbol: "scissors", label: "Save clip", enabled: stage.isRecording) {
                beginClip(day: day, now: now, shown: shown)
            }
            textControl(window.wrappedValue.name, label: "Part of the day", value: window.wrappedValue.name, on: !window.wrappedValue.whole) {
                // Closer with each press, and from the closest back to all.
                var next = window.wrappedValue
                let before = next
                next.step(closer: true, about: head ?? now)
                window.wrappedValue = next == before ? CameraTimeWindow(day: day) : next
                touch()
            }
        }
    }

    private func textControl(
        _ text: String, label: String, value: String, on: Bool, enabled: Bool = true, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(verbatim: text).font(Theme.mono(12)).lineLimit(1).minimumScaleFactor(0.7)
                .foregroundStyle(!enabled ? Theme.ghost : on ? Theme.accent : Theme.text)
                .frame(width: 46, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityValue(value)
    }

    private func stillsBar(day: DateInterval, now: Date, scale: Bool) -> some View {
        let held = events.days[day.start], shown = shownEvents(day)
        return HStack(alignment: .top, spacing: 4) {
            CameraControl(symbol: "backward.end.fill", label: "Previous detection", enabled: stage.next(in: shown, later: false) != nil) {
                step(later: false)
            }
            VStack(spacing: 0) {
                CameraLaneView(
                    name: camera.title, day: day, events: shown, kinds: kinds,
                    gaps: held?.known == true ? held?.log.gaps(now: now) ?? [] : [], current: stage.event, now: now
                ) { show(.detection($0)) }
                    .frame(height: 44)
                if scale { CameraHourScale(day: day) }
            }
            .opacity(held?.known == true ? 1 : 0.5)
            CameraControl(symbol: "forward.end.fill", label: "Next detection", enabled: stage.next(in: shown, later: true) != nil) {
                step(later: true)
            }
        }
    }

    private func detections(day: DateInterval, now: Date) -> some View {
        let held = events.days[day.start], shown = shownEvents(day)
        return VStack(alignment: .leading, spacing: 8) {
            CameraDayPicker(day: day, now: now, keeps: events.keeps) { date in
                picked = Calendar.current.isDate(date, inSameDayAs: now) ? nil : date
                show(.live)
            }
            CameraKindChips(
                counts: held?.log.events(cameras: [camera.id], kinds: Set(CameraDetection.Kind.allCases)) ?? [], chosen: kinds
            ) { kinds = $0 }
                .padding(.horizontal, 8)
            if plays {
                let unheard = held?.known == true && held?.log.gaps(now: now).isEmpty == false, none = !missing(day, now: now).isEmpty
                if unheard || none { CameraFootageLegend(missing: none, unheard: unheard).padding(.horizontal, 8) }
            } else if let held, held.known, !held.log.gaps(now: now).isEmpty {
                CameraGapLegend().padding(.horizontal, 8)
            }
            if hub.servesFootage, let trouble = hub.footage?.trouble {
                Text(verbatim: trouble).font(Theme.body(11)).foregroundStyle(Theme.warn)
                    .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 8)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    if shown.isEmpty {
                        let known = held?.known == true
                        CameraNotice(
                            title: known ? "No detections" : held?.failure == nil ? "Loading detections" : "Not read",
                            message: known && kinds.count < CameraDetection.Kind.allCases.count ? "None of the chosen kinds."
                                : held?.failure?.message,
                            warn: held?.failure != nil)
                            .frame(maxWidth: .infinity, minHeight: 90)
                    } else {
                        CameraEventList(events: shown, current: stage.event?.id, name: nil, now: now) { show(Self.stage(for: $0, hub: hub)) }
                    }
                }
                .onChange(of: stage) {
                    if let id = stage.event?.id { proxy.scrollTo(id) }
                }
            }
        }
        .padding(.top, 8)
    }

    // MARK: Keys and the still picture

    @ViewBuilder
    private var keys: some View {
        #if os(macOS)
        CameraKeys { key, window in
            // A question over the camera is answered first.
            guard flight.covers, decisions?.asking != true, model.entityHub.queue.prompt == nil else { return false }
            switch key {
            case .close where clip != nil: endClip()
            case .close where wentFull && window.styleMask.contains(.fullScreen):
                wentFull = false
                window.toggleFullScreen(nil)
            case .close: model.closeCamera()
            // The arrows go through the video where there is some, with Shift
            // through the detections.
            case .play where clip != nil: playClip()
            case .earlier where clip != nil: nudgeClip(clipPart, -1)
            case .later where clip != nil: nudgeClip(clipPart, 1)
            case .markIn where clip != nil: markClip(.start)
            case .markOut where clip != nil: markClip(.end)
            case .save where clip != nil: saveClip()
            case _ where clip != nil: return false
            case .markIn, .markOut, .save: return false
            case .play:
                guard stage.isRecording else { return false }
                tape.toggle()
                touch()
            case .earlier where plays: jump(-10)
            case .later where plays: if stage.isRecording { jump(10) }
            case .earlier, .earlierDetection: if keeps { step(later: false) }
            case .later, .laterDetection: if keeps { step(later: true) }
            }
            return true
        }
        #else
        ZStack {
            Button("Close") { if clip != nil { endClip() } else { model.closeCamera() } }.keyboardShortcut(.cancelAction)
            if clip != nil {
                Button("Play or pause the clip") { playClip() }.keyboardShortcut(.space, modifiers: [])
                Button("Start here") { markClip(.start) }.keyboardShortcut("i", modifiers: [])
                Button("End here") { markClip(.end) }.keyboardShortcut("o", modifiers: [])
                Button("1 second earlier") { nudgeClip(clipPart, -1) }.keyboardShortcut(.leftArrow, modifiers: [])
                Button("1 second later") { nudgeClip(clipPart, 1) }.keyboardShortcut(.rightArrow, modifiers: [])
                Button("Save clip") { saveClip() }.keyboardShortcut(.return, modifiers: [])
            } else if plays {
                Button("Play or pause") { if stage.isRecording { tape.toggle() } }.keyboardShortcut(.space, modifiers: [])
                Button("Back 10 seconds") { jump(-10) }.keyboardShortcut(.leftArrow, modifiers: [])
                Button("Forward 10 seconds") { if stage.isRecording { jump(10) } }.keyboardShortcut(.rightArrow, modifiers: [])
                Button("Previous detection") { step(later: false) }.keyboardShortcut(.leftArrow, modifiers: .shift)
                Button("Next detection") { step(later: true) }.keyboardShortcut(.rightArrow, modifiers: .shift)
            } else if keeps {
                Button("Previous detection") { step(later: false) }.keyboardShortcut(.leftArrow, modifiers: [])
                Button("Next detection") { step(later: true) }.keyboardShortcut(.rightArrow, modifiers: [])
            }
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
        .disabled(!flight.covers)
        #endif
    }

    /// One still picture to look at while the stream starts; in demo mode
    /// a new one every second, since there is no stream.
    private func loadPoster() async {
        // The tile's picture is here already. A sharp one of this moment
        // takes its place, and the video that one's.
        let shot = hub.shot(camera.id)
        poster = shot.image
        posterAt = shot.takenAt
        repeat {
            let width = CameraRefresh.sharpWidth(pixels: pixels > 0 ? pixels : 1920)
            if case .success(let picture) = await model.cameraPicture(camera.id, width: width, sharp: true),
               // Decoded away from the main thread: a full camera frame
               // would hold up the interface while it is read.
               let image = await Task.detached(priority: .userInitiated, operation: {
                   ImagePrep.decode(picture.data, maxSide: width)
               }).value, !Task.isCancelled {
                poster = image
                posterAt = picture.takenAt
            }
            guard demo else { return }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        } while !Task.isCancelled
    }
}

/// The picture in its room: fitted, or larger and moved about by pinch,
/// scroll wheel and drag. `cover` lies over it and does not zoom.
private struct CameraStageView<Picture: View, Cover: View>: View {
    let video: CGSize
    let standardWidth: Double
    let zooms: Bool
    @Binding var mode: CameraZoom.Mode
    @Binding var offset: CGSize
    /// Whether it is drawn larger than the standard stream is.
    let onNeed: (Bool) -> Void
    let onPercent: (Int) -> Void
    let onPixels: (Double) -> Void
    /// A finger pulls the whole picture down, and lets go of it.
    let onPull: (CGFloat) -> Void
    let onPulled: () -> Void
    let onTap: () -> Void
    let onDoubleTap: () -> Void
    @ViewBuilder let picture: () -> Picture
    @ViewBuilder let cover: () -> Cover

    @Environment(\.displayScale) private var density
    /// What a pinch or drag started from.
    @State private var pinch: (scale: Double, offset: CGSize)?
    @State private var drag: CGSize?
    @State private var pulling = false

    var body: some View {
        GeometryReader { geometry in
            let zoom = CameraZoom(video: video, room: geometry.size, density: Double(density))
            let scale = zoom.scale(mode), size = zoom.size(scale), place = zoom.clamped(offset, scale: scale)
            ZStack {
                Color.black
                picture()
                    .frame(width: size.width, height: size.height)
                    .offset(place)
                cover()
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipped()
            .contentShape(Rectangle())
            .onTapGesture(count: 2, perform: onDoubleTap)
            .onTapGesture(perform: onTap)
            .gesture(pan(zoom, scale: scale, place: place), including: zooms && scale > 1 ? .all : .subviews)
            .simultaneousGesture(magnify(zoom, scale: scale, place: place), including: zooms ? .all : .subviews)
            #if os(iOS)
            .simultaneousGesture(pullDown, including: scale <= 1.001 ? .all : .subviews)
            #endif
            #if os(macOS)
            .background(CameraWheel { factor, at in
                guard zooms else { return }
                let anchor = CGPoint(x: at.x - geometry.size.width / 2, y: at.y - geometry.size.height / 2)
                take(zoom.zoomed(by: factor, at: anchor, scale: scale, offset: place))
            })
            #endif
            .accessibilityZoomAction { action in
                guard zooms else { return }
                take(zoom.zoomed(by: action.direction == .zoomIn ? 1.5 : 1 / 1.5, at: .zero, scale: scale, offset: place))
            }
            .onChange(of: zoom.needsHigh(scale, standard: standardWidth), initial: true) { _, need in onNeed(need) }
            .onChange(of: zoom.percent(scale), initial: true) { _, now in onPercent(now) }
            .onChange(of: Double(zoom.fitted.width) * zoom.density, initial: true) { _, now in onPixels(now) }
        }
    }

    private func take(_ next: (scale: Double, offset: CGSize)) {
        // Back at the whole picture, it is that again.
        mode = abs(next.scale - 1) < 0.01 ? .fit : .free(next.scale)
        offset = next.offset
    }

    private func pan(_ zoom: CameraZoom, scale: Double, place: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { value in
                let from = drag ?? place
                drag = from
                offset = zoom.clamped(
                    CGSize(width: from.width + value.translation.width, height: from.height + value.translation.height), scale: scale)
            }
            .onEnded { _ in drag = nil }
    }

    #if os(iOS)
    private var pullDown: some Gesture {
        DragGesture(minimumDistance: 14, coordinateSpace: .global)
            .onChanged { value in
                let down = value.translation.height
                if down > abs(value.translation.width) || pulling { pulling = true; onPull(max(0, down)) }
            }
            .onEnded { _ in
                if pulling { onPulled() }
                pulling = false
            }
    }
    #endif

    private func magnify(_ zoom: CameraZoom, scale: Double, place: CGSize) -> some Gesture {
        MagnifyGesture()
            .onChanged { value in
                let from = pinch ?? (scale, place)
                pinch = from
                let anchor = CGPoint(
                    x: (value.startAnchor.x - 0.5) * zoom.room.width, y: (value.startAnchor.y - 0.5) * zoom.room.height)
                take(zoom.zoomed(by: value.magnification, at: anchor, scale: from.scale, offset: from.offset))
            }
            .onEnded { _ in pinch = nil }
    }
}

#if os(macOS)
import AppKit

/// The scroll wheel over a view, as a zoom about the pointer. A scroll that
/// goes sideways is left to what is there.
struct CameraWheel: NSViewRepresentable {
    /// A scroll that goes sideways, in points.
    var onPan: ((Double) -> Void)?
    let onZoom: (_ factor: Double, _ at: CGPoint) -> Void

    final class Catcher: NSView {
        var onZoom: ((Double, CGPoint) -> Void)?
        var onPan: ((Double) -> Void)?
        private var monitor: Any?

        override var isFlipped: Bool { true }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = window == nil ? nil : NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, event.window === self.window else { return event }
                let at = self.convert(event.locationInWindow, from: nil)
                let up = event.scrollingDeltaY
                if self.bounds.contains(at), let pan = self.onPan, abs(event.scrollingDeltaX) >= abs(up) {
                    pan(Double(event.scrollingDeltaX) * (event.hasPreciseScrollingDeltas ? 1 : 10))
                    return nil
                }
                guard self.bounds.contains(at), abs(up) > abs(event.scrollingDeltaX) else { return event }
                // A wheel's step is one line, a trackpad's one point.
                self.onZoom?(exp(up * (event.hasPreciseScrollingDeltas ? 0.004 : 0.06)), at)
                return nil
            }
        }
    }

    func makeNSView(context: Context) -> Catcher { Catcher() }
    func updateNSView(_ view: Catcher, context: Context) {
        view.onZoom = onZoom
        view.onPan = onPan
    }
}
#else
import UIKit
#endif

/// A round-the-picture control: a symbol, 44 points to touch.
struct CameraControl: View {
    let symbol: String
    let label: String
    var on = false
    var enabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: Theme.scaled(15), weight: .semibold))
                .foregroundStyle(!enabled ? Theme.ghost : on ? Theme.accent : Theme.text)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .help(label)
        .accessibilityLabel(label)
    }
}

/// Another camera to go to, with its last picture.
private struct CameraThumb: View {
    let model: AppModel
    @ObservedObject var shot: CameraShot
    let camera: String
    let name: String
    let current: Bool

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Theme.void
            if let image = shot.image {
                Image(decorative: image, scale: 1).resizable().scaledToFill().frame(width: 104, height: 58).clipped()
            }
            Text(verbatim: name)
                .font(Theme.body(10).weight(.semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(.black.opacity(0.6))
        }
        .frame(width: 104, height: 58)
        .clipShape(ChamferedRect(cut: 6))
        .overlay(ChamferedRect(cut: 6).strokeBorder(current ? Theme.accent : Theme.line, lineWidth: current ? 2 : 1))
        .contentShape(Rectangle())
        .task {
            // The tiles do not fetch while a camera is open. Now and then is
            // enough to tell one from another.
            while !Task.isCancelled {
                if shot.takenAt.map({ Date().timeIntervalSince($0) > 30 }) ?? true,
                   case .success(let picture) = await model.cameraPicture(camera, width: 320),
                   let decoded = await DisplayDecode.decode(
                       picture.data, for: .init(width: 104, height: 58, cover: true, scale: 3, cap: 320)) {
                    shot.show(decoded, of: picture, pixels: 320)
                }
                try? await Task.sleep(nanoseconds: 30_000_000_000)
            }
        }
    }
}

/// What fades in after the picture has landed.
private struct CameraLanding: ViewModifier {
    let landed: Bool
    let delay: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(landed ? 1 : 0)
            .offset(y: landed || reduceMotion ? 0 : 6)
            .animation(landed ? .easeOut(duration: 0.22).delay(delay) : .easeOut(duration: 0.1), value: landed)
    }
}
