import AegisCore
import AegisScene
import SwiftUI

// The timeline of one camera's recordings: the day or a part of it, what
// was recorded and what was recognized, and the moment that is shown. A tap
// goes to a detection or a moment, a drag looks through the time.

struct CameraScrubber: View {
    let name: String
    @Binding var window: CameraTimeWindow
    /// Newest first.
    let events: [CameraEvent]
    let kinds: Set<CameraDetection.Kind>
    /// Without video, and with video nobody at Conduit listened to.
    let missing: [DateInterval]
    let unheard: [DateInterval]
    let current: CameraEvent?
    /// The moment that is shown; nil while it is live.
    let head: Date?
    let now: Date
    let onSelect: (CameraEvent) -> Void
    let onGo: (Date) -> Void
    /// The finger is at a moment, and has let go of it.
    let onScrub: (Date) -> Void
    let onRelease: (Date) -> Void
    /// The part to save, while it is chosen.
    var clip: CameraClipEdit?

    private struct Grab {
        var part: CameraClipRange.Part
        /// How far from the handle the finger took it.
        var offset: Double
        var marks: [Date]
        var ran = false
    }

    @State private var grab: Grab?
    /// Raised when a handle catches on something or can go no further.
    @State private var caught = 0
    @State private var held: Date?
    @State private var finger: Double?
    @State private var pinch: Double?
    @State private var edge: Task<Void, Never>?

    #if os(iOS)
    static let reach: Double = 22
    static let handle: Double = 44
    #else
    static let reach: Double = 6
    static let handle: Double = 24
    #endif
    static let height: CGFloat = 44

    /// Nothing is recorded yet of the last seconds.
    static let delay: TimeInterval = 15

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geometry in
                let lane = CameraLane(range: window.range, width: Double(geometry.size.width))
                Canvas { context, size in draw(context, size, lane) }
                    .contentShape(Rectangle())
                    .gesture(SpatialTapGesture().onEnded { tap in
                        let x = Double(tap.location.x)
                        if clip == nil, let event = lane.event(at: x, in: visible, now: now, reach: Self.reach) {
                            onSelect(event)
                        } else {
                            onGo(allowed(lane.date(x)))
                        }
                    })
                    .gesture(drag(width: Double(geometry.size.width)))
                    .simultaneousGesture(magnify)
                    #if os(macOS)
                    .background(CameraWheel(onPan: { points in
                        window.move(by: -points / Double(geometry.size.width) * window.range.duration)
                    }) { factor, at in
                        window.zoom(by: factor, at: lane.date(Double(at.x)))
                    })
                    #endif
            }
            .frame(height: Self.height)
            CameraTickScale(window: window)
        }
        .sensoryFeedback(.selection, trigger: caught)
        .accessibilityElement()
        .accessibilityLabel("\(name), recordings")
        .accessibilityValue(head.map { "\($0.formatted(date: .omitted, time: .standard)), showing \(window.name)" } ?? "Live, showing \(window.name)")
        .accessibilityHint("Swipe up or down to move by \(Int(spokenStep / 60) > 0 ? "\(Int(spokenStep / 60)) minutes" : "\(Int(spokenStep)) seconds")")
        .accessibilityAdjustableAction { way in
            onGo(allowed((head ?? now).addingTimeInterval(way == .increment ? spokenStep : -spokenStep)))
        }
        .accessibilityZoomAction { action in
            window.step(closer: action.direction == .zoomIn, about: head ?? now)
        }
        .overlay { if let clip { spoken(clip) } }
    }

    /// The handles for VoiceOver.
    private func spoken(_ clip: CameraClipEdit) -> some View {
        GeometryReader { geometry in
            ForEach([CameraClipRange.Part.start, .end], id: \.self) { part in
                let date = clip.range.wrappedValue.moment(part)
                Color.clear
                    .frame(width: 44, height: Self.height)
                    .position(x: CameraLane(range: window.range, width: Double(geometry.size.width)).x(date), y: Self.height / 2)
                    .accessibilityElement()
                    .accessibilityLabel(part == .start ? "Start of the clip" : "End of the clip")
                    .accessibilityValue(date.formatted(date: .omitted, time: .standard))
                    .accessibilityHint("Swipe up or down to move by 1 second")
                    .accessibilityAdjustableAction { way in clip.nudge(part, way == .increment ? 1 : -1) }
            }
        }
        .allowsHitTesting(false)
    }

    private var spokenStep: TimeInterval {
        window.range.duration > 7200 ? 600 : window.range.duration > 1200 ? 60 : 10
    }

    private var visible: [CameraEvent] {
        events.filter { $0.start < window.range.end && ($0.end ?? now) > window.range.start }
    }

    private func allowed(_ date: Date) -> Date {
        max(min(date, now.addingTimeInterval(-Self.delay)), window.day.start)
    }

    // MARK: Gestures

    private func drag(width: Double) -> some Gesture {
        DragGesture(minimumDistance: 3)
            .onChanged { value in
                let x = Double(value.location.x)
                if finger == nil { grab = take(Double(value.startLocation.x), width: width) }
                finger = x
                follow(x, width: width)
                // At the edge of a part of the day it goes on beyond it.
                if !window.whole, x < 8 || x > width - 8 { run(width: width) } else { halt() }
            }
            .onEnded { value in
                halt()
                finger = nil
                held = nil
                if let grab {
                    self.grab = nil
                    clip?.done(grab.ran)
                    return
                }
                onRelease(allowed(CameraLane(range: window.range, width: width).date(Double(value.location.x))))
            }
    }

    private func run(width: Double) {
        guard edge == nil else { return }
        edge = Task { @MainActor in
            while !Task.isCancelled, let x = finger {
                let before = window, range = clip?.range.wrappedValue
                window.move(by: (x < width / 2 ? -1 : 1) * window.range.duration * 0.02)
                follow(x, width: width)
                // Not past a handle that has stopped.
                if grab != nil, clip?.range.wrappedValue.interval == range?.interval { window = before } else { grab?.ran = true }
                try? await Task.sleep(nanoseconds: 33_000_000)
            }
        }
    }

    private func follow(_ x: Double, width: Double) {
        if grab == nil { onScrub(allowed(CameraLane(range: window.range, width: width).date(x))) } else { pull(x, width: width) }
    }

    /// Where `date` is on the bar, also beyond its ends.
    private func place(_ date: Date, width: Double) -> Double {
        date.timeIntervalSince(window.range.start) / max(window.range.duration, 1) * width
    }

    private func take(_ x: Double, width: Double) -> Grab? {
        guard let clip else { return nil }
        let range = clip.range.wrappedValue
        let start = place(range.start, width: width), end = place(range.end, width: width)
        guard let part = CameraClipRange.part(at: x, start: start, end: end, handle: Self.handle) else { return nil }
        let own = range.moment(part)
        return Grab(part: part, offset: x - (part == .end ? end : start), marks: clip.marks.filter { abs($0.timeIntervalSince(own)) > 0.05 })
    }

    private func pull(_ x: Double, width: Double) {
        guard let grab, let clip else { return }
        let second = width / max(window.range.duration, 1), reach = 6 / second
        let wanted = window.range.start.addingTimeInterval((x - grab.offset) / second)
        var range = clip.range.wrappedValue
        let old = range, length = range.length
        var to = wanted
        // It does not catch while the timeline runs under it.
        if edge == nil {
            to = CameraClipRange.snap(wanted, to: grab.marks, reach: reach)
            if grab.part == .whole, to == wanted {
                to = CameraClipRange.snap(wanted.addingTimeInterval(length), to: grab.marks, reach: reach).addingTimeInterval(-length)
            }
        }
        range.grow(now: Date())
        range.move(grab.part, to: to)
        guard range.interval != old.interval else { return }
        let now = to != wanted ? to : range.stop(grab.part) != nil ? range.moment(grab.part) : nil
        if let now, now != held { caught += 1 }
        held = now
        clip.range.wrappedValue = range
        clip.moved(grab.part)
    }

    private func halt() {
        edge?.cancel()
        edge = nil
    }

    private var magnify: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                let from = pinch ?? window.range.duration
                pinch = from
                let at = window.range.start.addingTimeInterval(window.range.duration * Double(value.startAnchor.x))
                window.show(from / value.magnification, with: at, at: Double(value.startAnchor.x))
            }
            .onEnded { _ in pinch = nil }
    }

    // MARK: Drawing

    /// No video: an empty outline, not to be taken for the hatching of a time
    /// nobody listened in.
    static func blank(_ context: GraphicsContext, _ rect: CGRect) {
        context.fill(Path(rect), with: .color(Theme.void))
        context.stroke(Path(rect.insetBy(dx: 0.5, dy: 0.5)), with: .color(Theme.faint.opacity(0.7)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
    }

    private func draw(_ context: GraphicsContext, _ size: CGSize, _ lane: CameraLane) {
        let icon = 9.0, bar = CGRect(x: 0, y: size.height / 2 + 2, width: size.width, height: 11)
        func part(_ range: DateInterval) -> CGRect? {
            guard range.end > window.range.start, range.start < window.range.end else { return nil }
            let from = lane.x(range.start), to = lane.x(range.end)
            return CGRect(x: from, y: bar.minY, width: max(to - from, 2), height: bar.height)
        }
        context.fill(Path(bar), with: .color(Theme.line.opacity(0.18)))
        if now > window.range.start, let past = part(DateInterval(start: window.range.start, end: min(now, window.range.end))) {
            context.fill(Path(past), with: .color(Theme.accent.opacity(0.28)))
        }
        for rect in unheard.compactMap(part) {
            // There is video, but no detections: the hatching lies in it.
            var over = context
            over.opacity = 0.55
            CameraLaneView.hatch(over, rect.insetBy(dx: 0, dy: 2.5))
        }
        for rect in missing.compactMap(part) { Self.blank(context, rect) }
        for mark in lane.marks(visible, kinds: kinds, now: now, iconWidth: Double(Theme.scaled(icon)) + 3) {
            let rect = CGRect(x: mark.x, y: bar.minY - 1, width: mark.width, height: bar.height + 2)
            context.fill(Path(rect), with: .color(mark.kind.color))
            if mark.icon {
                let image = context.resolve(
                    Text(Image(systemName: mark.kind.symbol)).font(.system(size: Theme.scaled(icon), weight: .semibold)).foregroundStyle(mark.kind.color))
                let half = image.measure(in: size).width / 2
                context.draw(image, at: CGPoint(x: min(max(rect.midX, half), size.width - half), y: bar.minY - Theme.scaled(icon) / 2 - 4))
            }
        }
        if let current, visible.contains(where: { $0.id == current.id }) {
            let from = lane.x(current.start), to = max(lane.x(current.end ?? now), from + CameraLane.thinnest)
            context.stroke(
                Path(CGRect(x: from - 1.5, y: bar.minY - 2.5, width: to - from + 3, height: bar.height + 5)), with: .color(.white), lineWidth: 1)
        }
        if let clip { draw(clip, context, size) }
        if window.range.contains(now) {
            context.fill(Path(CGRect(x: lane.x(now) - 0.5, y: 4, width: 1, height: size.height - 8)), with: .color(Theme.ok.opacity(0.8)))
        }
        if let head, window.range.contains(head) {
            let x = min(max(lane.x(head), 1), size.width - 1)
            context.fill(Path(CGRect(x: x - 1, y: 2, width: 2, height: size.height - 4)), with: .color(.white))
            var grip = Path()
            grip.move(to: CGPoint(x: x - 5, y: 0))
            grip.addLine(to: CGPoint(x: x + 5, y: 0))
            grip.addLine(to: CGPoint(x: x, y: 7))
            grip.closeSubpath()
            context.fill(grip, with: .color(.white))
        }
    }

    /// The chosen part in a frame, its handles outside of it, the rest dark.
    private func draw(_ clip: CameraClipEdit, _ context: GraphicsContext, _ size: CGSize) {
        let range = clip.range.wrappedValue, width = Double(size.width)
        let from = place(range.start, width: width), to = place(range.end, width: width)
        for (a, b) in [(0, min(from, width)), (max(to, 0), width)] where b > a {
            context.fill(Path(CGRect(x: a, y: 0, width: b - a, height: size.height)), with: .color(.black.opacity(0.55)))
        }
        let frame = CGRect(x: from, y: 1, width: max(to - from, 1), height: size.height - 2)
        context.fill(Path(frame), with: .color(Theme.accent.opacity(0.12)))
        for y in [frame.minY, frame.maxY - 2] {
            context.fill(Path(CGRect(x: from, y: y, width: frame.width, height: 2)), with: .color(Theme.accent))
        }
        for part in [CameraClipRange.Part.start, .end] {
            let bar = CGRect(x: part == .start ? from - 12 : to, y: 1, width: 12, height: size.height - 2)
            let corners = part == .start ? RectangleCornerRadii(topLeading: 5, bottomLeading: 5) : RectangleCornerRadii(bottomTrailing: 5, topTrailing: 5)
            context.fill(UnevenRoundedRectangle(cornerRadii: corners).path(in: bar), with: .color(clip.selected == part ? .white : Theme.accent))
            context.fill(Path(CGRect(x: bar.midX - 1, y: bar.midY - 7, width: 2, height: 14)), with: .color(Theme.void))
        }
    }
}

/// How the part to save is chosen on the timeline.
struct CameraClipEdit {
    let range: Binding<CameraClipRange>
    let selected: CameraClipRange.Part
    /// What the handles catch on.
    let marks: [Date]
    /// A finger moved a part, and has let go of it, maybe after the timeline
    /// ran on under it.
    let moved: (CameraClipRange.Part) -> Void
    let done: (Bool) -> Void
    let nudge: (CameraClipRange.Part, TimeInterval) -> Void
}

/// The times under it.
private struct CameraTickScale: View {
    let window: CameraTimeWindow

    var body: some View {
        Canvas { context, size in
            let lane = CameraLane(range: window.range, width: Double(size.width))
            let seconds = window.tickStep(width: Double(size.width), apart: Double(Theme.scaled(52))) < 60
            let hours = window.range.duration > 6 * 3600 + 1
            for tick in window.ticks(width: Double(size.width), apart: Double(Theme.scaled(hours ? 34 : 52))) {
                let x = lane.x(tick.date)
                context.fill(Path(CGRect(x: x, y: 0, width: 1, height: tick.named ? 4 : 2)), with: .color(Theme.faint.opacity(tick.named ? 1 : 0.6)))
                guard tick.named else { continue }
                let text = hours ? tick.date.formatted(.dateTime.hour(.defaultDigits(amPM: .narrow)))
                    : seconds ? tick.date.formatted(.dateTime.hour(.defaultDigits(amPM: .omitted)).minute().second())
                    : tick.date.formatted(.dateTime.hour(.defaultDigits(amPM: .omitted)).minute())
                context.draw(
                    Text(verbatim: text).font(Theme.mono(9)).foregroundStyle(Theme.faint),
                    at: CGPoint(x: x, y: 5), anchor: x < 14 ? .topLeading : x > size.width - 14 ? .topTrailing : .top)
            }
        }
        .frame(height: Theme.scaled(18))
        .accessibilityHidden(true)
    }
}

/// What the parts of the timeline mean, for those that are there.
struct CameraFootageLegend: View {
    let missing: Bool
    let unheard: Bool

    var body: some View {
        HStack(spacing: 14) {
            if missing {
                item("No video") { context, size in CameraScrubber.blank(context, CGRect(origin: .zero, size: size)) }
            }
            if unheard {
                item("Video, not watched by Conduit") { context, size in
                    context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Theme.accent.opacity(0.28)))
                    context.opacity = 0.55
                    CameraLaneView.hatch(context, CGRect(origin: .zero, size: size).insetBy(dx: 0, dy: 2))
                }
            }
        }
    }

    private func item(_ text: String, _ draw: @escaping (inout GraphicsContext, CGSize) -> Void) -> some View {
        HStack(spacing: 6) {
            Canvas { context, size in draw(&context, size) }.frame(width: 20, height: 10).accessibilityHidden(true)
            Text(verbatim: text).font(Theme.body(11)).foregroundStyle(Theme.dim).lineLimit(1)
        }
    }
}
