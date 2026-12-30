import AegisCore
import AegisScene
import SwiftUI

// A camera opens out of its thumbnail and goes back into it. The picture
// itself flies: the view of the open camera is there from the click on, and
// its picture is scaled, moved and cut to where the thumbnail is, so the
// stream starts at once and nothing is swapped when it lands. The way is
// AegisCore/CameraFlight.swift. Only transforms, a clip and opacities change
// on the way, nothing is laid out again.

/// Where the open view is on its way.
@MainActor
final class CameraFlight: ObservableObject {
    enum Phase { case gone, locking, opening, open, closing }

    @Published private(set) var phase = Phase.gone
    /// 0 in the thumbnail, 1 in its place.
    @Published private(set) var part: CGFloat = 1
    /// The frame that locks onto the thumbnail: 0 wide around it, 1 on it.
    @Published private(set) var lock: CGFloat = 1
    @Published private(set) var marks: Double = 0
    /// `part` a moment ago: where the smear begins.
    @Published private(set) var tail: CGFloat = 1
    /// The rectangle around the thumbnail, and the one around the picture in
    /// its place: 1 as bright as they get, 0 not there.
    @Published private(set) var flash: Double = 0
    @Published private(set) var arrival: Double = 0
    /// Of the whole view, for the plain way in and out.
    @Published private(set) var shown: Double = 1
    /// The controls are there.
    @Published private(set) var landed = false
    /// The thumbnail in the live view's coordinates.
    @Published private(set) var from = CGRect.zero
    @Published private(set) var cut: CGFloat = 0
    /// How far a finger has pulled the picture down.
    @Published var pull: CGFloat = 0

    private var generation = 0

    /// How long each part takes, in seconds. Opening is the first three.
    enum Time {
        /// A rectangle flashes around the thumbnail.
        static let flash = 0.2
        /// The picture grows, the lines ahead of it.
        static let grow = 0.7
        /// A rectangle flashes around the picture in its place.
        static let arrive = 0.3
        /// How long the smear behind the corners is, in time.
        static let smear = 0.16
        static let close = 0.4
        /// Fading in or out without a flight.
        static let plain = 0.18
    }

    static let opening = Animation.timingCurve(0.45, 0, 0.12, 1, duration: Time.grow)
    static let closing = Animation.spring(duration: Time.close, bounce: 0)

    var flies: Bool { phase == .locking || phase == .opening || phase == .closing }
    /// Whether what is behind it is out of reach.
    var covers: Bool { phase != .gone && phase != .closing }

    /// Opens from `place`, or fades in without one. While it is closing it
    /// turns around where it is.
    func open(from place: CameraPlaces.Place?, reduceMotion: Bool) {
        generation += 1
        let mine = generation
        if phase == .closing {
            if shown < 1 || reduceMotion {
                withAnimation(.easeOut(duration: Time.plain)) { shown = 1 }
                land(mine)
            } else {
                rise(mine)
            }
            return
        }
        pull = 0
        landed = false
        guard let place, !reduceMotion else {
            phase = .opening
            part = 1
            marks = 0
            shown = 0
            // From the next frame on: the view is being put in now.
            Task {
                guard generation == mine else { return }
                withAnimation(.easeOut(duration: Time.plain)) { shown = 1 }
                land(mine)
            }
            return
        }
        from = place.frame
        cut = place.cut
        shown = 1
        part = 0
        tail = 0
        lock = 0
        marks = 0
        flash = 0
        arrival = 0
        phase = .locking
        Task {
            guard generation == mine else { return }
            withAnimation(.easeOut(duration: Time.flash / 2)) {
                lock = 1
                marks = 1
            }
            withAnimation(.easeOut(duration: Time.flash * 0.3)) { flash = 1 }
            try? await Task.sleep(nanoseconds: UInt64(Time.flash * 0.4 * 1_000_000_000))
            guard generation == mine else { return }
            withAnimation(.easeOut(duration: Time.flash)) { flash = 0 }
            try? await Task.sleep(nanoseconds: UInt64(Time.flash * 0.6 * 1_000_000_000))
            guard generation == mine else { return }
            rise(mine)
        }
    }

    /// Another camera opens while one is on its way back.
    func drop() {
        generation += 1
        phase = .gone
    }

    /// Holds it at one moment of its way: for tests, which look at it.
    func pose(_ phase: Phase, part: CGFloat, marks: Double = 0, flash: Double = 0, arrival: Double = 0) {
        generation += 1
        self.phase = phase
        (self.part, tail, lock, shown) = (part, part, 1, 1)
        (self.marks, self.flash, self.arrival) = (marks, flash, arrival)
        landed = phase == .open
    }

    private func rise(_ mine: Int) {
        phase = .opening
        marks = 1
        // The same way, begun later.
        Task {
            try? await Task.sleep(nanoseconds: UInt64(Time.smear * 1_000_000_000))
            guard generation == mine else { return }
            withAnimation(Self.opening) { tail = 1 }
        }
        withAnimation(Self.opening, completionCriteria: .logicallyComplete) {
            part = 1
            pull = 0
        } completion: {
            guard self.generation == mine else { return }
            self.land(mine)
            withAnimation(.easeOut(duration: Time.arrive * 0.2)) { self.arrival = 1 }
            Task {
                try? await Task.sleep(nanoseconds: UInt64(Time.arrive * 0.25 * 1_000_000_000))
                // Also when it closes by now: it must not stay.
                withAnimation(.easeOut(duration: Time.arrive * 0.75)) { self.arrival = 0 }
            }
        }
    }

    private func land(_ mine: Int) {
        guard generation == mine else { return }
        phase = .open
        landed = true
        withAnimation(.easeOut(duration: 0.25)) { marks = 0 }
    }

    /// Goes back to `place`, or fades out without one; then calls `done`.
    func close(to place: CameraPlaces.Place?, reduceMotion: Bool, done: @escaping () -> Void) {
        guard phase != .gone, phase != .closing else { return }
        generation += 1
        let mine = generation
        let waiting = phase == .locking
        phase = .closing
        landed = false
        withAnimation(.easeOut(duration: 0.1)) {
            flash = 0
            arrival = 0
        }
        let end = {
            guard self.generation == mine else { return }
            self.phase = .gone
            self.pull = 0
            done()
        }
        guard let place, !reduceMotion else {
            withAnimation(.easeOut(duration: Time.plain), completionCriteria: .logicallyComplete) {
                shown = 0
                marks = 0
            } completion: { end() }
            return
        }
        from = place.frame
        cut = place.cut
        if waiting {
            // It never left the thumbnail.
            withAnimation(.easeOut(duration: Time.flash / 2), completionCriteria: .logicallyComplete) { marks = 0 } completion: { end() }
            return
        }
        marks = 1
        withAnimation(Self.closing, completionCriteria: .logicallyComplete) {
            part = 0
            tail = 0
            pull = 0
        } completion: { end() }
    }
}

/// Draws the picture's room on the way: `path` in the coordinates of the
/// room's own space, `room` the room in the same.
struct CameraFlightEffect: ViewModifier, Animatable {
    var part: CGFloat
    var pull: CGFloat
    var path: CameraFlightPath
    var room: CGRect
    /// It goes over into the thumbnail at the very end.
    var fades: Bool

    nonisolated var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(part, pull) }
        set { (part, pull) = (newValue.first, newValue.second) }
    }

    func body(content: Content) -> some View {
        let part = path.isEmpty ? 1 : min(max(part, 0), 1), rests = part > 0.9995
        let seen = path.rect(part), scale = rests ? 1 : path.scale(part)
        // In its place nothing is cut off, whatever `room` was last: the
        // stage keeps within its bounds itself.
        let window = rests ? CGRect(x: -10_000, y: -10_000, width: 30_000, height: 30_000) : CGRect(
            x: (room.width - seen.width / scale) / 2, y: (room.height - seen.height / scale) / 2,
            width: seen.width / scale, height: seen.height / scale)
        let shrink = rests ? max(0.7, 1 - pull / 1600) : 1
        // The same modifiers in every state: the video's layer stays what
        // it is.
        content
            .overlay { if !rests { CameraScanLine(part: part, window: window).allowsHitTesting(false) } }
            .clipShape(CameraFlightWindow(rect: window, cut: rests ? 0 : path.corner(part) / scale))
            .scaleEffect(scale * shrink)
            .offset(x: rests ? 0 : seen.midX - room.midX, y: (rests ? 0 : seen.midY - room.midY) + pull)
            .opacity(fades && part < 0.12 ? part / 0.12 : 1)
    }
}

private struct CameraFlightWindow: Shape {
    let rect: CGRect
    let cut: CGFloat

    func path(in _: CGRect) -> Path { cut < 0.5 ? Path(rect) : ChamferedRect(cut: cut).path(in: rect) }
}

/// A faint line that passes over the picture while it grows.
private struct CameraScanLine: View {
    let part: CGFloat
    let window: CGRect

    var body: some View {
        LinearGradient(colors: [.clear, Theme.accent.opacity(0.22), .clear], startPoint: .top, endPoint: .bottom)
            .frame(width: window.width, height: window.height * 0.16)
            .position(x: window.midX, y: window.minY + window.height * part)
            .opacity(Double(1 - abs(2 * part - 1)))
    }
}

/// A line that glows: a few strokes over each other. A blur would be drawn
/// anew in every frame, over the video.
private struct CameraGlow<S: Shape>: View {
    let shape: S
    var strength: Double = 1

    var body: some View {
        ZStack {
            shape.stroke(Theme.accent.opacity(0.07 * strength), style: Self.style(16))
            shape.stroke(Theme.accent.opacity(0.13 * strength), style: Self.style(9))
            shape.stroke(Theme.accent.opacity(0.30 * strength), style: Self.style(4.5))
            shape.stroke(Theme.accent.opacity(strength), style: Self.style(1.6))
        }
    }

    private static func style(_ width: CGFloat) -> StrokeStyle { StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round) }
}

/// The rectangle that flashes: around the thumbnail before it opens, and
/// around the picture when it is in its place.
struct CameraFlash: View {
    let rect: CGRect
    let cut: CGFloat
    /// 0 to 1.
    let amount: Double

    var body: some View {
        ZStack {
            CameraFlashShape(rect: rect, cut: cut).fill(Theme.accent.opacity(0.12))
            CameraGlow(shape: CameraFlashShape(rect: rect.insetBy(dx: 1, dy: 1), cut: cut), strength: 1.4)
        }
        .opacity(amount)
    }
}

private struct CameraFlashShape: Shape {
    let rect: CGRect
    let cut: CGFloat

    func path(in _: CGRect) -> Path { ChamferedRect(cut: cut).path(in: rect) }
}

/// Draws `content` with a value that is animated by itself. The values one
/// view animates share their animation: a second one that sets out later
/// would pull the first off its way.
struct CameraTrailing<Content: View>: View, Animatable {
    var tail: CGFloat
    @ViewBuilder let content: (CGFloat) -> Content

    nonisolated var animatableData: CGFloat {
        get { tail }
        set { tail = newValue }
    }

    var body: some View { content(tail) }
}

/// The frame on the picture and its corners, and the frames it had just
/// before, which fade behind it.
struct CameraFlightMarks: View, Animatable {
    var part: CGFloat
    var tail: CGFloat
    var lock: CGFloat
    var path: CameraFlightPath

    // Not `tail`, see `CameraTrailing`.
    nonisolated var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(part, lock) }
        set { (part, lock) = (newValue.first, newValue.second) }
    }

    var body: some View {
        let part = min(max(part, 0), 1), tail = min(max(tail, 0), 1), rect = path.rect(part)
        let wide = (1 - lock) * min(rect.width, rect.height) * 0.12
        ZStack {
            if abs(part - tail) > 0.004 {
                ForEach(1..<5) { i in
                    let past = part + (tail - part) * CGFloat(i) / 4
                    ChamferedRect(cut: path.corner(past)).path(in: path.rect(past))
                        .stroke(Theme.accent.opacity(0.42 - 0.09 * Double(i)), lineWidth: 1.5)
                }
            }
            ChamferedRect(cut: path.corner(part)).path(in: rect)
                .stroke(Theme.accent.opacity(0.5), lineWidth: 1)
            CameraGlow(shape: CameraFixedPath(path: CameraBrackets(length: 10 + 14 * part).path(in: rect.insetBy(dx: -wide, dy: -wide))))
        }
    }
}

private struct CameraFixedPath: Shape {
    let path: Path

    func path(in _: CGRect) -> Path { path }
}

/// The lines from the thumbnail's corners, each with a bright end that leaves
/// a smear. They lie behind the picture and run ahead of it.
struct CameraFlightLines: View, Animatable {
    var part: CGFloat
    var tail: CGFloat
    var path: CameraFlightPath

    // Not `tail`, see `CameraTrailing`.
    nonisolated var animatableData: CGFloat {
        get { part }
        set { part = newValue }
    }

    var body: some View {
        let now = path.lines(min(max(part, 0), 1)), past = path.lines(min(max(tail, 0), 1))
        ZStack {
            CameraGlow(shape: CameraFixedPath(path: Path { lines in
                for (start, end) in now {
                    lines.move(to: start)
                    lines.addLine(to: end)
                }
            }), strength: 0.75)
            ForEach(0..<3) { layer in
                Path { smear in
                    for (a, b) in zip(past, now) { Self.taper(from: a.1, to: b.1, width: [18, 10, 4][layer], into: &smear) }
                }
                .fill(Theme.accent.opacity([0.16, 0.28, 0.75][layer]))
            }
        }
    }

    /// From nothing at `a` to `width` at `b`, with a round end.
    private static func taper(from a: CGPoint, to b: CGPoint, width: CGFloat, into path: inout Path) {
        let x = b.x - a.x, y = b.y - a.y, length = (x * x + y * y).squareRoot()
        guard length > 1 else { return }
        let side = CGPoint(x: -y / length * width / 2, y: x / length * width / 2)
        path.move(to: a)
        path.addLine(to: CGPoint(x: b.x + side.x, y: b.y + side.y))
        path.addLine(to: CGPoint(x: b.x + x / length * width / 2, y: b.y + y / length * width / 2))
        path.addLine(to: CGPoint(x: b.x - side.x, y: b.y - side.y))
        path.closeSubpath()
    }
}

/// Four corners.
struct CameraBrackets: Shape {
    var length: CGFloat = 16

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let ways: [(x: CGFloat, y: CGFloat)] = [(1, 1), (-1, 1), (-1, -1), (1, -1)]
        for (corner, (x, y)) in zip(CameraFlightPath.corners(rect), ways) {
            path.move(to: CGPoint(x: corner.x + x * length, y: corner.y))
            path.addLine(to: corner)
            path.addLine(to: CGPoint(x: corner.x, y: corner.y + y * length))
        }
        return path
    }
}

// MARK: Where thumbnails are

/// The thumbnails of cameras on the screen. Asked only when a camera opens or
/// closes, so scrolling costs nothing.
@MainActor
final class CameraProbes {
    private struct Entry {
        weak var view: CameraProbeView?
        var camera: String
        var cut: CGFloat
        var inView: Bool
    }

    private var entries: [UUID: Entry] = [:]

    fileprivate func note(_ id: UUID, view: CameraProbeView, camera: String, cut: CGFloat, inView: Bool) {
        entries[id] = Entry(view: view, camera: camera, cut: cut, inView: inView)
        if entries.count > 200 { entries = entries.filter { $0.value.view != nil } }
    }

    /// The thumbnails of one camera.
    func ids(of camera: String) -> [UUID] { entries.filter { $0.value.camera == camera && $0.value.view != nil }.map(\.key) }

    /// Where they are now in the coordinates of `host`, which must be in the
    /// same window.
    func places(in host: CameraProbeView?) -> CameraPlaces {
        var out = CameraPlaces()
        guard let host, let window = host.window else { return out }
        let origin = host.inWindow.origin
        for (id, entry) in entries {
            guard let view = entry.view, view.window === window else { continue }
            let frame = view.inWindow
            out[id] = .init(
                camera: entry.camera, frame: frame.offsetBy(dx: -origin.x, dy: -origin.y), cut: entry.cut,
                seen: entry.inView && view.mostlySeen)
        }
        return out
    }
}

extension CameraProbeView {
    /// All of the window, in this view's coordinates.
    var wholeWindow: CGRect {
        #if os(macOS)
        let size = window?.contentView?.bounds.size ?? .zero
        #else
        let size = window?.bounds.size ?? .zero
        #endif
        let origin = inWindow.origin
        return CGRect(x: -origin.x, y: -origin.y, width: size.width, height: size.height)
    }
}

extension View {
    /// Says that a camera's thumbnail is here.
    func cameraPlace(_ id: UUID, camera: String, cut: CGFloat, in probes: CameraProbes) -> some View {
        modifier(CameraPlaceNote(id: id, camera: camera, cut: cut, probes: probes))
    }
}

private struct CameraPlaceNote: ViewModifier {
    let id: UUID
    let camera: String
    let cut: CGFloat
    let probes: CameraProbes
    @Environment(\.homePageInView) private var pageInView

    func body(content: Content) -> some View {
        content.background {
            CameraProbe { probes.note(id, view: $0, camera: camera, cut: cut, inView: pageInView) }
                .accessibilityHidden(true)
        }
    }
}

/// An empty view that knows where it is in its window.
struct CameraProbe {
    let note: (CameraProbeView) -> Void
}

#if os(macOS)
import AppKit

final class CameraProbeView: NSView {
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// From the top left of the window's content.
    var inWindow: CGRect {
        guard let content = window?.contentView else { return .zero }
        let rect = convert(bounds, to: content)
        return content.isFlipped ? rect
            : CGRect(x: rect.minX, y: content.bounds.height - rect.maxY, width: rect.width, height: rect.height)
    }

    var mostlySeen: Bool {
        guard !isHiddenOrHasHiddenAncestor else { return false }
        let seen = visibleRect
        return seen.width * seen.height > bounds.width * bounds.height * 0.5
    }
}

extension CameraProbe: NSViewRepresentable {
    func makeNSView(context: Context) -> CameraProbeView { CameraProbeView() }
    func updateNSView(_ view: CameraProbeView, context: Context) { note(view) }
}

/// Keys for the open camera, before anything behind it hears of them. A
/// button's shortcut would do if no text field had the keyboard.
struct CameraKeys: NSViewRepresentable {
    enum Key { case close, earlier, later, play, earlierDetection, laterDetection, markIn, markOut, save }
    /// Returns whether it took the key.
    let press: (Key, NSWindow) -> Bool

    final class Listener: NSView {
        var press: ((Key, NSWindow) -> Bool)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = window == nil ? nil : NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                // A menu, a popover and a sheet have windows of their own and
                // hear their keys first.
                guard let self, let window = self.window, event.window === window, window.attachedSheet == nil,
                      !(window.childWindows ?? []).contains(where: { $0.isVisible && $0.className.contains("Popover") }),
                      event.modifierFlags.intersection([.command, .option, .control]).isEmpty else { return event }
                let shift = event.modifierFlags.contains(.shift)
                let key: Key
                switch event.keyCode {
                case 53 where !shift: key = .close
                case 49 where !shift: key = .play
                case 123: key = shift ? .earlierDetection : .earlier
                case 124: key = shift ? .laterDetection : .later
                case 36 where !shift, 76 where !shift: key = .save
                default:
                    // By the letter, wherever it is on the keyboard.
                    switch event.charactersIgnoringModifiers {
                    case "i": key = .markIn
                    case "o": key = .markOut
                    default: return event
                    }
                }
                return self.press?(key, window) == true ? nil : event
            }
        }
    }

    func makeNSView(context: Context) -> Listener { Listener() }
    func updateNSView(_ view: Listener, context: Context) { view.press = press }
}
#else
import UIKit

final class CameraProbeView: UIView {
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool { false }

    var inWindow: CGRect { convert(bounds, to: nil) }

    var mostlySeen: Bool {
        guard let window else { return false }
        var seen = inWindow.intersection(window.bounds), above = superview
        while let view = above, view !== window {
            if view.isHidden { return false }
            if view.clipsToBounds { seen = seen.intersection(view.convert(view.bounds, to: nil)) }
            above = view.superview
        }
        return !seen.isNull && seen.width * seen.height > bounds.width * bounds.height * 0.5
    }
}

extension CameraProbe: UIViewRepresentable {
    func makeUIView(context: Context) -> CameraProbeView {
        let view = CameraProbeView()
        view.isUserInteractionEnabled = false
        return view
    }
    func updateUIView(_ view: CameraProbeView, context: Context) { note(view) }
}
#endif

// MARK: The host

/// Hosts the live view over the window while one is open or on its way back.
/// Watches the camera hub only.
struct CameraLiveHost: View {
    let model: AppModel
    @ObservedObject var hub: CameraHub
    @StateObject private var flight: CameraFlight
    /// The camera that is drawn: it stays until it is back in its place.
    @State private var camera: LiveCamera?
    @State private var room = Room()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(model: AppModel, hub: CameraHub, flight: CameraFlight? = nil) {
        _flight = StateObject(wrappedValue: flight ?? CameraFlight())
        self.model = model
        self.hub = hub
    }

    final class Room { weak var view: CameraProbeView? }

    static let space = "camera-live"

    var body: some View {
        ZStack {
            // It must lie exactly where the live view does, whose space the
            // way is drawn in: within the safe area. A probe that reached
            // under the title bar put everything lower by that bar's height.
            CameraProbe { [room] in room.view = $0 }.accessibilityHidden(true)
            if let camera {
                CameraLiveView(model: model, hub: hub, camera: camera, flight: flight)
                    .opacity(flight.shown)
                    .allowsHitTesting(flight.covers)
            }
        }
        .onChange(of: hub.live) { _, now in turn(now) }
    }

    private func turn(_ now: LiveCamera?) {
        let places = hub.probes.places(in: room.view)
        if let now {
            let same = camera?.id == now.id, idle = flight.phase == .gone || (flight.phase == .closing && !same)
            #if os(iOS)
            UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            #endif
            camera = now
            if idle, flight.phase == .closing { flight.drop() }
            if idle || flight.phase == .closing {
                flight.open(from: hub.liveFrom.flatMap { places[$0] }, reduceMotion: reduceMotion)
            }
        } else if let camera {
            flight.close(to: places.home(for: camera.id, preferring: hub.liveFrom, in: room.view?.wholeWindow ?? .zero), reduceMotion: reduceMotion) {
                self.camera = nil
            }
        }
    }
}
