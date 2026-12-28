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
    /// The picture's room in the window.
    @State private var room = CGRect.zero
    @Environment(\.decisionCenter) private var decisions
    #if os(macOS)
    /// Full screen was turned on here, so Escape turns it off first.
    @State private var wentFull = false
    #endif

    private static let panelWidth: CGFloat = 300
    /// How long the controls stay after the last touch.
    private static let linger: TimeInterval = 3.5

    init(model: AppModel, hub: CameraHub, camera: LiveCamera, flight: CameraFlight) {
        self.model = model
        self.hub = hub
        events = hub.events
        self.camera = camera
        self.flight = flight
        _stage = State(initialValue: camera.event.map(CameraStage.detection) ?? .live)
        _picked = State(initialValue: Self.otherDay(camera.event))
        _panel = State(initialValue: camera.event != nil)
    }

    /// The day of `event` unless that is today.
    private static func otherDay(_ event: CameraEvent?) -> Date? {
        event.flatMap { Calendar.current.isDateInToday($0.start) ? nil : $0.start }
    }

    private var demo: Bool { model.demoActive }
    private var keeps: Bool { hub.keepsEvents }
    private var appShowing: Bool { AppShowing.now(windowInView: windowInView, scenePhase: scenePhase) }
    private var runs: Bool { (appShowing || feed.floating) && !demo }

    private struct StreamKey: Equatable { var camera: String; var runs: Bool; var high: Bool }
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
                        CameraFlightLines(part: flight.part, path: path)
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
            }
            .task(id: DayKey(day: day, generation: events.generation, reading: appShowing && keeps)) {
                if appShowing, keeps { await model.followCameraDay(day) }
            }
        }
        .overlay { marks }
        .coordinateSpace(.named(CameraLiveHost.space))
        .background(keys)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(flight.covers ? .isModal : [])
        .accessibilityHidden(!flight.covers)
        .onChange(of: flight.phase) { _, now in
            guard now == .closing else { return }
            feed.hold(true)
            withAnimation(CameraFlight.closing) {
                zoom = .fit
                offset = .zero
            }
        }
        .task(id: camera.id) { await loadPoster() }
        // The streams run only while they can be seen. Behind another app on
        // a phone, or in a Mac window that is in the Dock or wholly covered,
        // they would keep the gateway relaying for nobody.
        .task(id: StreamKey(camera: camera.id, runs: runs, high: hub.servesHigh)) {
            guard runs else {
                feed.stop()
                return
            }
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
            show(now.event.map(CameraStage.detection) ?? .live)
            picked = Self.otherDay(now.event) ?? picked
            touch()
        }
        .onChange(of: feed.canSharpen) { settle() }
        .onChange(of: feed.shown.quality) { settle() }
        .onDisappear { feed.stop() }
    }

    // MARK: What happened on this camera

    /// This camera's detections of the day, newest first.
    private func shownEvents(_ day: DateInterval) -> [CameraEvent] {
        events.days[day.start]?.log.events(cameras: [camera.id], kinds: kinds) ?? []
    }

    private func show(_ next: CameraStage) {
        stage = next
        zoom = .fit
        offset = .zero
        sharpening = false
        feed.hold(next != .live)
        touch()
    }

    private func step(later: Bool) {
        let day = CameraDayLog.day(of: picked ?? Date())
        if let next = stage.next(in: shownEvents(day), later: later) { show(next) }
    }

    private func touch() {
        controls = true
        touched = Date()
    }

    /// The controls go only from a live picture that plays.
    private var mayFade: Bool {
        guard !voiceOver, stage == .live, !sharpening else { return false }
        return demo || feed.phase == .playing
    }

    // MARK: Layouts

    /// The picture over all there is, with the controls on it.
    private func filled(_ layout: CameraViewLayout, day: DateInterval, now: Date) -> some View {
        ZStack {
            flying(stageView.ignoresSafeArea())
            VStack(spacing: 0) {
                topBar(layout)
                    .modifier(landing(0))
                    .padding(.horizontal, 12)
                    .padding(.bottom, 24)
                    .background(shade(.top))
                Spacer(minLength: 0)
                VStack(spacing: 8) {
                    if layout == .wide, others.count > 1 { switcher }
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
                    .clipped())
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

    private var path: CameraFlightPath {
        let size = CameraZoom(video: videoSize, room: room.size, density: 1).fitted
        return CameraFlightPath(from: flight.from, cut: flight.cut, to: room.width < 1 ? .zero : CGRect(
            x: room.midX - size.width / 2, y: room.midY - size.height / 2, width: size.width, height: size.height))
    }

    /// The picture on its way between its thumbnail and its place.
    private func flying(_ stage: some View) -> some View {
        stage
            .modifier(CameraFlightEffect(
                part: flight.part, pull: flight.pull, path: path, room: room, fades: flight.phase == .closing))
            // Read outside of the effect, which would move what is read.
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(CameraLiveHost.space)) } action: { room = $0 }
            .opacity(flight.phase == .locking ? 0 : 1)
    }

    @ViewBuilder
    private var marks: some View {
        if flight.flies || flight.marks > 0 {
            CameraFlightMarks(part: flight.part, lock: flight.lock, path: path)
                .opacity(flight.marks)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    /// The controls come once the picture is there, and go at once.
    private func landing(_ delay: Double) -> CameraLanding { CameraLanding(landed: flight.landed, delay: delay) }

    // MARK: The large picture

    /// The size in pixels of what is drawn.
    private var videoSize: CGSize {
        if feed.shown.picture, feed.shown.size.width > 0, !demo { return feed.shown.size }
        if let event = stage.event, let still = events.still(event.id) {
            return CGSize(width: still.width, height: still.height)
        }
        if let poster = poster ?? hub.shot(camera.id).image { return CGSize(width: poster.width, height: poster.height) }
        return CGSize(width: 1280, height: 720)
    }

    private var stageView: some View {
        CameraStageView(
            video: videoSize, standardWidth: feed.standardWidth, zooms: stage == .live, mode: $zoom, offset: $offset,
            onNeed: { feed.want(high: $0 || sharpening || zoom == .native) },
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
                }
                if !demo {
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
            .accessibilityLabel("\(camera.title), live picture")
            .accessibilityValue(status.text)
        } cover: {
            if let event = stage.event {
                CameraStillView(event: event, model: model, whole: true)
                    .accessibilityElement()
                    .accessibilityLabel("Picture of the detection: \(event.title), \(CameraClock.text(event.start))")
            } else {
                notice
            }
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

    private func toggleSize() {
        guard flight.landed else { return }
        touch()
        guard stage == .live else { return }
        if sharpening || zoom != .fit {
            sharpening = false
            animated { zoom = .fit; offset = .zero }
        } else if feed.canSharpen {
            sharpening = true
            feed.want(high: true)
        } else {
            animated { zoom = .native }
        }
    }

    /// 100% was waiting for the better stream, which is here or not to be had.
    private func settle() {
        guard sharpening, !feed.canSharpen else { return }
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

    private var status: (text: String, color: Color) {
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
                    Text(verbatim: status.text).font(Theme.body(11)).foregroundStyle(status.color)
                }
                if let note = feed.note, stage == .live {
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
            } else {
                liveControls
            }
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
    private var liveControls: some View {
        if !demo, feed.hasAudio {
            CameraControl(
                symbol: feed.muted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                label: feed.muted ? "Turn camera sound on" : "Turn camera sound off", on: !feed.muted
            ) {
                feed.setMuted(!feed.muted)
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
        if !demo, feed.canFloat {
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

    private func dayBar(day: DateInterval, now: Date, scale: Bool) -> some View {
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
            if let held, held.known, !held.log.gaps(now: now).isEmpty {
                CameraGapLegend().padding(.horizontal, 8)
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
                        CameraEventList(events: shown, current: stage.event?.id, name: nil, now: now) { show(.detection($0)) }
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
            case .close where wentFull && window.styleMask.contains(.fullScreen):
                wentFull = false
                window.toggleFullScreen(nil)
            case .close: model.closeCamera()
            case .earlier: if keeps { step(later: false) }
            case .later: if keeps { step(later: true) }
            }
            return true
        }
        #else
        ZStack {
            Button("Close") { model.closeCamera() }.keyboardShortcut(.cancelAction)
            if keeps {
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
private struct CameraWheel: NSViewRepresentable {
    let onZoom: (_ factor: Double, _ at: CGPoint) -> Void

    final class Catcher: NSView {
        var onZoom: ((Double, CGPoint) -> Void)?
        private var monitor: Any?

        override var isFlipped: Bool { true }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = window == nil ? nil : NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, event.window === self.window else { return event }
                let at = self.convert(event.locationInWindow, from: nil)
                let up = event.scrollingDeltaY
                guard self.bounds.contains(at), abs(up) > abs(event.scrollingDeltaX) else { return event }
                // A wheel's step is one line, a trackpad's one point.
                self.onZoom?(exp(up * (event.hasPreciseScrollingDeltas ? 0.004 : 0.06)), at)
                return nil
            }
        }
    }

    func makeNSView(context: Context) -> Catcher { Catcher() }
    func updateNSView(_ view: Catcher, context: Context) { view.onZoom = onZoom }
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
