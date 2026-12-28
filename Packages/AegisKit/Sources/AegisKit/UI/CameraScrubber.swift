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

    @Environment(\.layoutDirection) private var direction
    @State private var finger: Double?
    @State private var pinch: Double?
    @State private var edge: Task<Void, Never>?

    #if os(iOS)
    static let reach: Double = 22
    #else
    static let reach: Double = 6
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
                        if let event = lane.event(at: x, in: visible, now: now, reach: Self.reach) {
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
                finger = x
                onScrub(allowed(CameraLane(range: window.range, width: width).date(x)))
                // At the edge of a part of the day it goes on beyond it.
                if !window.whole, x < 8 || x > width - 8 { run(width: width) } else { halt() }
            }
            .onEnded { value in
                halt()
                finger = nil
                onRelease(allowed(CameraLane(range: window.range, width: width).date(Double(value.location.x))))
            }
    }

    private func run(width: Double) {
        guard edge == nil else { return }
        edge = Task { @MainActor in
            while !Task.isCancelled, let x = finger {
                window.move(by: (x < width / 2 ? -1 : 1) * window.range.duration * 0.02)
                onScrub(allowed(CameraLane(range: window.range, width: width).date(x)))
                try? await Task.sleep(nanoseconds: 33_000_000)
            }
        }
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

// MARK: Saving a part

/// Chooses the part of a recording to save, fetches it and hands it over.
struct CameraClipPanel: View {
    let model: AppModel
    let camera: LiveCamera
    @State var range: CameraClipRange
    let onClose: () -> Void

    private enum Step: Equatable { case choosing, loading, ready(URL), failed(String) }

    @State private var step = Step.choosing
    @State private var work: Task<Void, Never>?
    @State private var sharing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                HUDLabel(text: "Save clip", color: Theme.accent, size: 11)
                Spacer()
                CameraControl(symbol: "xmark", label: "Cancel saving") { close() }
            }
            row("From", range.start, earlier: { range.moveStart(by: -5) }, later: { range.moveStart(by: 5) })
            row("To", range.end, earlier: { range.moveEnd(by: -5, now: Date()) }, later: { range.moveEnd(by: 5, now: Date()) })
            Text(verbatim: "\(Int(range.length.rounded())) seconds, up to \(Int(range.longest / 60)) minutes. It may begin a few seconds earlier.")
                .font(Theme.body(11)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            switch step {
            case .choosing:
                HUDButton(title: "Save", symbol: "square.and.arrow.down", prominent: true) { fetch() }.frame(minHeight: 44)
            case .loading:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small).tint(Theme.accent)
                    Text("Fetching the recording").font(Theme.body(12)).foregroundStyle(Theme.text)
                }
                .frame(minHeight: 44)
            case .ready(let url):
                HUDButton(title: "Save", symbol: "square.and.arrow.up", prominent: true) { hand(url) }.frame(minHeight: 44)
            case .failed(let reason):
                Text(verbatim: reason).font(Theme.body(12)).foregroundStyle(Theme.warn).fixedSize(horizontal: false, vertical: true)
                HUDButton(title: "Try again") { fetch() }.frame(minHeight: 44)
            }
        }
        .padding(14)
        .frame(width: 300)
        .background(Theme.void, in: ChamferedRect(cut: 10))
        .overlay(ChamferedRect(cut: 10).strokeBorder(Theme.accent.opacity(0.6), lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .onDisappear { clean() }
        #if os(iOS)
        .sheet(isPresented: $sharing, onDismiss: { close() }) {
            if case .ready(let url) = step { CameraShareSheet(url: url).presentationDetents([.medium, .large]) }
        }
        #endif
    }

    private func row(_ title: String, _ date: Date, earlier: @escaping () -> Void, later: @escaping () -> Void) -> some View {
        HStack(spacing: 0) {
            Text(verbatim: title).font(Theme.body(12)).foregroundStyle(Theme.dim).frame(width: 44, alignment: .leading)
            CameraControl(symbol: "minus", label: "\(title): 5 seconds earlier", action: earlier)
            Text(verbatim: date.formatted(date: .omitted, time: .standard))
                .font(Theme.mono(13)).monospacedDigit().foregroundStyle(Theme.text).frame(maxWidth: .infinity)
            CameraControl(symbol: "plus", label: "\(title): 5 seconds later", action: later)
        }
        .disabled(step == .loading)
        .onChange(of: range) { if step != .loading { clean(); step = .choosing } }
    }

    /// "Front door 2026-01-31 14.05.09.mp4", without what a file system
    /// does not take.
    static func fileName(_ camera: String, _ date: Date) -> String {
        let safe = String(camera.map { $0.isLetter || $0.isNumber || $0 == " " || $0 == "-" ? $0 : " " }).trimmingCharacters(in: .whitespaces)
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return "\(safe.isEmpty ? "Camera" : String(safe.prefix(60))) \(format.string(from: date)).mp4"
    }

    private func fetch() {
        guard let api = model.mediaAPI else {
            step = .failed(CameraFailure.notConnected.message)
            return
        }
        step = .loading
        let range = self.range
        work = Task {
            do {
                let url = try await api.cameraClip(id: camera.id, from: range.start, to: range.end, name: Self.fileName(camera.title, range.start))
                guard !Task.isCancelled else {
                    try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
                    return
                }
                step = .ready(url)
                hand(url)
            } catch {
                guard !Task.isCancelled else { return }
                step = .failed(CameraFootageFailure(error).message)
            }
        }
    }

    private func hand(_ url: URL) {
        #if os(macOS)
        let panel = NSSavePanel()
        panel.nameFieldStringValue = url.lastPathComponent
        panel.allowedContentTypes = [.mpeg4Movie]
        let done: (NSApplication.ModalResponse) -> Void = { answer in
            guard answer == .OK, let to = panel.url else { return }
            do {
                // The panel has asked whether to replace a file.
                if FileManager.default.fileExists(atPath: to.path) {
                    _ = try FileManager.default.replaceItemAt(to, withItemAt: url)
                } else {
                    try FileManager.default.copyItem(at: url, to: to)
                }
                close()
            } catch {
                step = .failed(error.localizedDescription)
            }
        }
        if let window = NSApp.keyWindow { panel.beginSheetModal(for: window, completionHandler: done) } else { panel.begin(completionHandler: done) }
        #else
        sharing = true
        #endif
    }

    private func clean() {
        if case .ready(let url) = step { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    }

    private func close() {
        work?.cancel()
        onClose()
    }
}

#if os(iOS)
private struct CameraShareSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ sheet: UIActivityViewController, context: Context) {}
}
#else
import AppKit
import UniformTypeIdentifiers
#endif
