import AegisCore
import AegisScene
import SwiftUI

// The `camera_timeline` node: what the cameras recognized over a day, a lane
// per camera, with a picture of the detection that is selected. Where the
// marks go is AegisCore/CameraTimeline.swift; what is held and kept up to
// date is App/CameraEventLog.swift.

/// A home tile that is a camera timeline.
struct CameraTimelineTile: View {
    let spec: CameraTimelineSpec
    let title: String
    let detail: String?
    let shared: Bool
    let notice: String?
    let model: AppModel
    @ObservedObject var hub: CameraHub
    let kiosk: Bool
    let onClose: (() -> Void)?
    let collapsed: Bool
    let onToggle: (() -> Void)?
    let dragID: String?
    let menu: PanelMenu?

    var body: some View {
        HUDPanel(
            title: title, trailing: shared ? "shared" : nil, detail: detail, tint: shared ? Theme.info : Theme.accent,
            padding: 12, fillHeight: true, onClose: onClose, collapsed: collapsed, onToggle: onToggle, dragID: dragID,
            menu: menu
        ) {
            VStack(alignment: .leading, spacing: 8) {
                if let notice {
                    Text(verbatim: notice)
                        .font(Theme.body(11))
                        .foregroundStyle(Theme.warn)
                        .fixedSize(horizontal: false, vertical: true)
                }
                CameraTimelineView(spec: spec, model: model, hub: hub, events: hub.events)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(shared ? "\(title), shared by the owner" : title)
    }
}

/// A camera timeline in a canvas, a saved view or among other nodes.
struct CameraTimelineNodeView: View {
    let node: SceneNode

    @Environment(\.entityModel) private var model

    var body: some View {
        if let model, let spec = CameraTimelineSpec(node) {
            CameraTimelineView(spec: spec, model: model, hub: model.cameraHub, events: model.cameraHub.events)
        } else {
            CameraNotice(title: CameraFailure.notConnected.title, message: "Not connected to a gateway.", warn: false)
                .frame(maxWidth: .infinity, minHeight: 90)
        }
    }
}

struct CameraTimelineView: View {
    let spec: CameraTimelineSpec
    let model: AppModel
    @ObservedObject var hub: CameraHub
    @ObservedObject var events: CameraEventLog

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.homePageInView) private var pageInView
    @Environment(\.windowInView) private var windowInView
    @State private var onScreen = false
    @State private var width: CGFloat = 0
    /// Nil: today, also after midnight.
    @State private var picked: Date?
    /// Nil until a chip is used: the kinds the node names.
    @State private var chosen: Set<CameraDetection.Kind>?
    /// Nil: the latest detection.
    @State private var selected: Int64?

    /// From here the selected detection stands beside the lanes.
    private static let wideFrom: CGFloat = 640
    private static let previewWidth: CGFloat = 232
    /// Rows in the list under the lanes on a narrow tile.
    private static let latest = 5

    /// - Parameter day: the day shown first; nil for today.
    init(spec: CameraTimelineSpec, model: AppModel, hub: CameraHub, events: CameraEventLog, day: Date? = nil) {
        self.spec = spec
        self.model = model
        self.hub = hub
        self.events = events
        _picked = State(initialValue: day)
    }

    private var wide: Bool { width >= Self.wideFrom }
    private var kinds: Set<CameraDetection.Kind> { chosen ?? spec.kinds }
    private var reading: Bool {
        CameraRefresh.fetches(
            onScreen: onScreen, pageInView: pageInView,
            appShowing: AppShowing.now(windowInView: windowInView, scenePhase: scenePhase), liveOpen: false)
    }

    private struct Watch: Equatable { var day: DateInterval; var generation: Int; var reading: Bool; var keeps: Bool }

    var body: some View {
        // The line at the present moves, and at midnight the day does.
        TimelineView(.periodic(from: .now, by: reading ? 30 : 3600)) { context in
            let now = context.date, day = CameraDayLog.day(of: picked ?? now)
            content(day: day, now: now)
                .task(id: Watch(day: day, generation: events.generation, reading: reading, keeps: hub.keepsEvents)) {
                    guard reading else { return }
                    await model.followCameraDay(day)
                }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onAppear { onScreen = true }
        .onDisappear { onScreen = false }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private func content(day: DateInterval, now: Date) -> some View {
        let held = events.days[day.start]
        if !hub.keepsEvents, held?.known != true {
            let offline = model.connection != .online
            CameraNotice(
                title: offline ? CameraFailure.notConnected.title : "No detections kept",
                message: offline ? CameraFailure.notConnected.message
                    : "This gateway does not store what the cameras recognize, or this token may not see it.",
                warn: false)
                .frame(maxWidth: .infinity, minHeight: 90)
        } else {
            let lanes = spec.wall.shown(hub.cameras)
            let shown = held?.log.events(cameras: Set(lanes.map(\.camera)), kinds: kinds) ?? []
            let current = shown.first { $0.id == selected } ?? shown.first
            VStack(alignment: .leading, spacing: 10) {
                controls(day: day, now: now, counts: held?.log.events(cameras: Set(lanes.map(\.camera)), kinds: Set(CameraDetection.Kind.allCases)) ?? [])
                if wide {
                    HStack(alignment: .top, spacing: 14) {
                        VStack(alignment: .leading, spacing: 6) {
                            chart(lanes: lanes, held: held, day: day, shown: shown, current: current, now: now)
                            notes(held, day: day, now: now)
                        }
                        preview(current, held: held, day: day, now: now).frame(width: Self.previewWidth)
                    }
                } else {
                    chart(lanes: lanes, held: held, day: day, shown: shown, current: current, now: now)
                    notes(held, day: day, now: now)
                    preview(current, held: held, day: day, now: now)
                    if shown.count > 1 {
                        CameraEventList(
                            events: Array(shown.prefix(Self.latest)), current: current?.id, name: name, now: now
                        ) { selected = $0.id }
                    }
                }
            }
        }
    }

    private func name(_ camera: String) -> String {
        spec.wall.cameras.first { $0.camera == camera }?.label ?? hub.cameras[camera]?.name ?? "Camera"
    }

    // MARK: Day and kinds

    private func controls(day: DateInterval, now: Date, counts: [CameraEvent]) -> some View {
        let picker = CameraDayPicker(day: day, now: now, keeps: events.keeps) { date in
            picked = Calendar.current.isDate(date, inSameDayAs: now) ? nil : date
            selected = nil
        }
        let chips = CameraKindChips(counts: counts, chosen: kinds) { chosen = $0 }
        return Group {
            if wide {
                HStack(spacing: 10) {
                    picker
                    Spacer(minLength: 0)
                    chips
                }
            } else {
                // On a phone each row is a touch target high already.
                VStack(alignment: .leading, spacing: Theme.minTarget > 0 ? 0 : 8) {
                    picker
                    chips
                }
            }
        }
    }

    // MARK: Lanes

    @ViewBuilder
    private func chart(
        lanes: [CameraWallSpec.Entry], held: CameraEventLog.Day?, day: DateInterval, shown: [CameraEvent],
        current: CameraEvent?, now: Date
    ) -> some View {
        let names: CGFloat = wide ? 112 : 76
        let gaps = held?.known == true ? held?.log.gaps(now: now) ?? [] : []
        VStack(alignment: .leading, spacing: 2) {
            ForEach(lanes, id: \.camera) { lane in
                HStack(spacing: 8) {
                    Text(verbatim: name(lane.camera))
                        .font(Theme.body(11).weight(.semibold))
                        .foregroundStyle(hub.cameras[lane.camera]?.online == false ? Theme.faint : Theme.text)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(width: names, alignment: .leading)
                        .accessibilityHidden(true)
                    CameraLaneView(
                        name: name(lane.camera), day: day, events: shown.filter { $0.camera == lane.camera }, kinds: kinds,
                        gaps: gaps, current: current, now: now) { selected = $0.id }
                }
            }
            CameraHourScale(day: day).padding(.leading, names + 8)
        }
        .opacity(held?.known == true ? 1 : 0.5)
    }

    /// What is not on the lanes, and why.
    @ViewBuilder
    private func notes(_ held: CameraEventLog.Day?, day: DateInterval, now: Date) -> some View {
        if let held {
            if let failure = held.failure {
                HStack(spacing: 8) {
                    note("The detections could not be read. \(failure.message)", symbol: "exclamationmark.triangle.fill", color: Theme.warn)
                    if failure.retries {
                        HUDButton(title: "Try again") { Task { await model.loadCameraDay(day) } }.fixedSize()
                    }
                }
            } else if held.known {
                if day.contains(now), !held.log.listening {
                    note("The gateway does not hear from Protect now. What happens is not recorded.", symbol: "exclamationmark.triangle.fill", color: Theme.warn)
                } else if !held.log.gaps(now: now).isEmpty {
                    CameraGapLegend()
                }
                if !held.log.complete {
                    note("Only the latest \(CameraEventLog.maxPages * 1000) of this day are shown.", symbol: "ellipsis", color: Theme.dim)
                }
            }
        }
    }

    private func note(_ text: String, symbol: String, color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol).font(.system(size: Theme.scaled(9))).accessibilityHidden(true)
            Text(verbatim: text).font(Theme.body(11)).fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(color)
    }

    // MARK: The selected detection

    @ViewBuilder
    private func preview(_ event: CameraEvent?, held: CameraEventLog.Day?, day: DateInterval, now: Date) -> some View {
        if let event {
            CameraEventCard(event: event, name: name(event.camera), now: now, model: model) { place in
                model.openCamera(CameraNodeSpec(camera: event.camera, label: name(event.camera)), at: event, from: place)
            }
        } else {
            let known = held?.known == true
            let blind = known && held?.log.watched.isEmpty == true
            CameraNotice(
                title: !known ? (held?.failure == nil ? "Loading detections" : "Not read") : blind ? "Not recorded" : "No detections",
                message: blind ? "Conduit did not listen on this day, so it cannot say what happened."
                    : known && !kinds.isSuperset(of: CameraDetection.Kind.allCases) ? "None of the chosen kinds." : nil,
                warn: false)
                .frame(maxWidth: .infinity, minHeight: 90)
        }
    }
}

/// Which day: back, forward, and a menu of the latest ones.
struct CameraDayPicker: View {
    let day: DateInterval
    let now: Date
    /// How many days there are to look back at.
    let keeps: Int
    let onPick: (Date) -> Void

    private var isToday: Bool { day.contains(now) }

    private func day(_ offset: Int, from date: Date) -> Date {
        Calendar.current.date(byAdding: .day, value: offset, to: date) ?? date
    }

    static func name(_ date: Date, now: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDate(date, inSameDayAs: now) { return "Today" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return "Yesterday"
        }
        return date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }

    var body: some View {
        // Noon, so a day of 23 hours is not skipped.
        let noon = day.start.addingTimeInterval(12 * 3600)
        let first = CameraDayLog.day(of: day(-keeps, from: now)).start
        HStack(spacing: 2) {
            arrow("chevron.left", "Previous day", enabled: day.start > first) { onPick(day(-1, from: noon)) }
            Menu {
                ForEach(0...max(keeps, 1), id: \.self) { back in
                    let date = day(-back, from: now)
                    Button(Self.name(date, now: now)) { onPick(date) }
                }
            } label: {
                Text(verbatim: Self.name(noon, now: now))
                    .font(Theme.body(12).weight(.semibold))
                    .foregroundStyle(Theme.text)
                    .frame(minWidth: Theme.scaled(84), minHeight: max(Theme.minTarget, 24))
                    .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("Day: \(Self.name(noon, now: now))")
            arrow("chevron.right", "Next day", enabled: !isToday) { onPick(day(1, from: noon)) }
        }
    }

    private func arrow(_ symbol: String, _ label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: Theme.scaled(11), weight: .semibold))
                .foregroundStyle(enabled ? Theme.accent : Theme.ghost)
                .frame(width: max(Theme.minTarget, 26), height: max(Theme.minTarget, 24))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }
}

/// A chip per kind, on or off, with how many there are of it.
struct CameraKindChips: View {
    let counts: [CameraEvent]
    let chosen: Set<CameraDetection.Kind>
    let onChange: (Set<CameraDetection.Kind>) -> Void

    var body: some View {
        HStack(spacing: 6) {
            ForEach(CameraDetection.Kind.allCases, id: \.self) { kind in
                let on = chosen.contains(kind), count = counts.filter { $0.kinds.contains(kind) }.count
                Button {
                    var next = chosen
                    if on { next.remove(kind) } else { next.insert(kind) }
                    // None at all shows nothing: the last one off is all on.
                    onChange(next.isEmpty ? Set(CameraDetection.Kind.allCases) : next)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: kind.symbol).font(.system(size: Theme.scaled(10), weight: .semibold))
                        Text(verbatim: "\(count)").font(Theme.mono(11)).monospacedDigit()
                    }
                    .foregroundStyle(on ? kind.color : Theme.faint)
                    .padding(.horizontal, 9)
                    .frame(minWidth: Theme.minTarget, minHeight: 26)
                    .background(on ? kind.color.opacity(0.14) : .clear, in: ChamferedRect(cut: 5))
                    .overlay(ChamferedRect(cut: 5).strokeBorder(on ? kind.color.opacity(0.5) : Theme.line, lineWidth: 1))
                    .frame(minHeight: Theme.minTarget)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(kind.plural)
                .accessibilityLabel(kind.plural)
                .accessibilityValue("\(count), \(on ? "shown" : "hidden")")
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}

/// One camera's day: its detections as marks, what was not recorded
/// hatched, what is still to come left dark.
struct CameraLaneView: View {
    let name: String
    let day: DateInterval
    /// Newest first.
    let events: [CameraEvent]
    let kinds: Set<CameraDetection.Kind>
    let gaps: [DateInterval]
    /// The selected detection, of this camera or another.
    let current: CameraEvent?
    let now: Date
    let onSelect: (CameraEvent) -> Void

    #if os(iOS)
    static let height: CGFloat = 44
    static let reach: Double = 22
    #else
    static let height: CGFloat = 32
    static let reach: Double = 8
    #endif

    var body: some View {
        GeometryReader { geometry in
            let lane = CameraLane(range: day, width: Double(geometry.size.width))
            Canvas { context, size in draw(context, size, lane) }
                .contentShape(Rectangle())
                .gesture(SpatialTapGesture().onEnded { tap in
                    if let event = lane.event(at: Double(tap.location.x), in: events, now: now, reach: Self.reach) { onSelect(event) }
                })
        }
        .frame(height: Self.height)
        .accessibilityElement()
        .accessibilityLabel("\(name), detections")
        .accessibilityValue(spoken)
        .accessibilityHint("Swipe up or down to go through them")
        .accessibilityAdjustableAction { direction in
            let mine = current.flatMap { current in events.first { $0.id == current.id } }
            let next = mine.map { CameraDayLog.neighbor(of: $0.id, in: events, later: direction == .increment) } ?? events.first
            if let next { onSelect(next) }
        }
    }

    private var spoken: String {
        guard let first = events.first else { return "None" }
        let count = events.count == 1 ? "1 detection" : "\(events.count) detections"
        if let current, events.contains(where: { $0.id == current.id }) {
            return "\(count). \(current.title), \(CameraClock.text(current.start, now: now)), \(current.length(now: now))"
        }
        return "\(count), latest \(first.title.lowercased()), \(CameraClock.text(first.start, now: now))"
    }

    /// A time nobody listened in.
    static func hatch(_ context: GraphicsContext, _ rect: CGRect) {
        context.fill(Path(rect), with: .color(Theme.void))
        var clipped = context
        clipped.clip(to: Path(rect))
        var lines = Path()
        for x in stride(from: rect.minX - rect.height, to: rect.maxX, by: 4) {
            lines.move(to: CGPoint(x: x, y: rect.maxY))
            lines.addLine(to: CGPoint(x: x + rect.height, y: rect.minY))
        }
        clipped.stroke(lines, with: .color(Theme.dim.opacity(0.8)), lineWidth: 1)
    }

    private func draw(_ context: GraphicsContext, _ size: CGSize, _ lane: CameraLane) {
        let icon = 9.0
        let bar = CGRect(x: 0, y: size.height / 2 + 2, width: size.width, height: 9)
        let present = lane.x(now)
        let past = CGRect(x: 0, y: bar.minY, width: day.end <= now ? size.width : present, height: bar.height)
        context.fill(Path(bar), with: .color(Theme.line.opacity(0.22)))
        context.fill(Path(past), with: .color(Theme.line.opacity(0.6)))
        for gap in gaps {
            let from = lane.x(gap.start), to = lane.x(gap.end)
            Self.hatch(context, CGRect(x: from, y: bar.minY, width: max(to - from, 2), height: bar.height))
        }
        for mark in lane.marks(events, kinds: kinds, now: now, iconWidth: Double(Theme.scaled(icon)) + 3) {
            let rect = CGRect(x: mark.x, y: bar.minY - 1, width: mark.width, height: bar.height + 2)
            context.fill(Path(rect), with: .color(mark.kind.color))
            if mark.icon {
                let image = context.resolve(
                    Text(Image(systemName: mark.kind.symbol)).font(.system(size: Theme.scaled(icon), weight: .semibold)).foregroundStyle(mark.kind.color))
                let half = image.measure(in: size).width / 2
                let x = min(max(rect.midX, half), size.width - half)
                context.draw(image, at: CGPoint(x: x, y: bar.minY - Theme.scaled(icon) / 2 - 4))
            }
        }
        if let current, events.contains(where: { $0.id == current.id }) {
            let from = lane.x(current.start), to = max(lane.x(current.end ?? now), from + CameraLane.thinnest)
            context.stroke(
                Path(CGRect(x: from - 1.5, y: bar.minY - 2.5, width: to - from + 3, height: bar.height + 5)),
                with: .color(.white), lineWidth: 1.5)
        }
        if day.contains(now) {
            context.fill(Path(CGRect(x: present - 0.5, y: 4, width: 1, height: size.height - 8)), with: .color(Theme.accent.opacity(0.7)))
        }
    }
}

/// What the hatched parts of a lane are.
struct CameraGapLegend: View {
    var body: some View {
        HStack(spacing: 6) {
            Canvas { context, size in CameraLaneView.hatch(context, CGRect(origin: .zero, size: size)) }
                .frame(width: 20, height: 9)
                .accessibilityHidden(true)
            Text("Not recorded by Conduit").font(Theme.body(11)).foregroundStyle(Theme.dim)
        }
    }
}

/// The hours under a lane.
struct CameraHourScale: View {
    let day: DateInterval

    private static func text(_ date: Date) -> String { date.formatted(.dateTime.hour(.defaultDigits(amPM: .narrow))) }

    var body: some View {
        Canvas { context, size in
            let lane = CameraLane(range: day, width: Double(size.width))
            for hour in lane.hours(apart: Double(Theme.scaled(34))) {
                let x = lane.x(hour)
                context.fill(Path(CGRect(x: x, y: 0, width: 1, height: 3)), with: .color(Theme.faint))
                context.draw(
                    Text(verbatim: Self.text(hour)).font(Theme.mono(9)).foregroundStyle(Theme.faint),
                    at: CGPoint(x: x, y: 5), anchor: x < 8 ? .topLeading : .top)
            }
        }
        .frame(height: Theme.scaled(18))
        .accessibilityHidden(true)
    }
}

/// The still of a detection. The place keeps its shape while it loads.
struct CameraStillView: View {
    let event: CameraEvent
    let model: AppModel
    /// All of the picture in whatever room there is, not cut to the shape of
    /// a tile.
    var whole = false

    @State private var image: CGImage?
    @State private var failed = false

    private struct Wanted: Equatable { var id: Int64; var still: Bool }

    var body: some View {
        shaped
            .overlay {
                if let image = image ?? model.cameraHub.events.still(event.id) {
                    Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: whole ? .fit : .fill)
                } else if !event.still || failed {
                    CameraNotice(title: "No picture", message: nil, warn: false)
                } else {
                    CameraNotice(title: "Loading picture", message: nil, warn: false)
                }
            }
            .clipped()
            .task(id: Wanted(id: event.id, still: event.still)) {
                image = model.cameraHub.events.still(event.id)
                failed = false
                guard image == nil, event.still else { return }
                let result = await model.cameraStill(event)
                guard !Task.isCancelled else { return }
                switch result {
                case .success(let picture): image = picture
                case .failure: failed = true
                }
            }
    }

    @ViewBuilder
    private var shaped: some View {
        if whole {
            Theme.void
        } else {
            Theme.void.opacity(0.5).aspectRatio(CameraFrameShape.standard, contentMode: .fit)
        }
    }
}

/// The selected detection: its still, what and when, and the way to the
/// camera.
struct CameraEventCard: View {
    let event: CameraEvent
    let name: String
    let now: Date
    let model: AppModel
    /// Is given the picture's place.
    let onOpen: (UUID) -> Void

    @State private var place = UUID()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { onOpen(place) } label: {
                CameraStillView(event: event, model: model)
                    .cameraPlace(place, camera: event.camera, cut: 6, in: model.cameraHub.probes)
                    .clipShape(ChamferedRect(cut: 6))
                    .overlay(ChamferedRect(cut: 6).strokeBorder(event.kind.color.opacity(0.5), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .accessibilityHidden(true)
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: event.kind.symbol)
                    .font(.system(size: Theme.scaled(13), weight: .semibold))
                    .foregroundStyle(event.kind.color)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: "\(event.title), \(name)")
                        .font(Theme.body(12).weight(.semibold))
                        .foregroundStyle(Theme.text)
                        .lineLimit(2)
                    Text(verbatim: "\(event.start.formatted(date: .omitted, time: .standard)), \(event.length(now: now))")
                        .font(Theme.mono(10))
                        .foregroundStyle(Theme.dim)
                        .lineLimit(1)
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 0)
            }
            HUDButton(title: "Open camera", symbol: "video.fill") { onOpen(place) }
                .accessibilityLabel("Open \(name) at this detection")
        }
    }
}

/// Detections as rows, newest first.
struct CameraEventList: View {
    let events: [CameraEvent]
    let current: Int64?
    /// Nil where all are of one camera.
    let name: ((String) -> String)?
    let now: Date
    let onSelect: (CameraEvent) -> Void

    var body: some View {
        LazyVStack(spacing: 0) {
            ForEach(events) { event in
                Button { onSelect(event) } label: {
                    HStack(spacing: 10) {
                        Image(systemName: event.kind.symbol)
                            .font(.system(size: Theme.scaled(11), weight: .semibold))
                            .foregroundStyle(event.kind.color)
                            .frame(width: Theme.scaled(18))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: event.title).font(Theme.body(12).weight(.semibold)).foregroundStyle(Theme.text)
                            if let name { Text(verbatim: name(event.camera)).font(Theme.body(10)).foregroundStyle(Theme.dim) }
                        }
                        .lineLimit(1)
                        Spacer(minLength: 4)
                        VStack(alignment: .trailing, spacing: 1) {
                            Text(verbatim: event.start.formatted(date: .omitted, time: .shortened))
                                .font(Theme.mono(11)).foregroundStyle(Theme.text)
                            Text(verbatim: event.length(now: now)).font(Theme.mono(9)).foregroundStyle(Theme.dim)
                        }
                        .lineLimit(1)
                        .fixedSize()
                    }
                    .padding(.horizontal, 8)
                    .frame(minHeight: max(Theme.minTarget, 34))
                    .background(event.id == current ? Theme.accent.opacity(0.10) : .clear)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(event.id == current ? [.isButton, .isSelected] : .isButton)
                if event.id != events.last?.id { Rectangle().fill(Theme.line.opacity(0.5)).frame(height: 1) }
            }
        }
    }
}

extension CameraDetection.Kind {
    var plural: String {
        switch self {
        case .person: return "People"
        case .vehicle: return "Vehicles"
        case .animal: return "Animals"
        case .package: return "Packages"
        }
    }
}
