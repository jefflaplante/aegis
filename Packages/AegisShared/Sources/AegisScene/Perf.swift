import AegisCore
import Foundation
import os

/// Performance tracing: one call where something is measured feeds both
/// the metrics registry (AegisCore `MetricsRegistry`, read in the app's
/// Diagnostics) and a signpost (read in Instruments; docs/performance.md).
///
/// Signposts cost a check of whether anyone is recording when no one is:
/// every use is behind `isEnabled`, so no interval state or message is
/// made otherwise. What they carry is what the metrics carry: a fixed
/// name, a fixed label, sizes, counts and durations. Never text, ids,
/// names or addresses.
public enum Perf {
    /// The signposts' subsystem. A constant, so a recording is filtered
    /// the same way whatever the build's bundle identifier is.
    static let subsystem = "aegis.performance"

    public static let registry = MetricsRegistry.shared
    /// The requests that wait for an answer, timed in parts.
    public static let requests = RequestPhases()
    /// The sheet being opened, timed in parts.
    public static let sheets = SheetPhases()

    // One signposter per category (the metric areas).
    static let connection = OSSignposter(subsystem: subsystem, category: MetricArea.connection.rawValue)
    static let decode = OSSignposter(subsystem: subsystem, category: MetricArea.decode.rawValue)
    public static let stream = OSSignposter(subsystem: subsystem, category: MetricArea.stream.rawValue)
    static let render = OSSignposter(subsystem: subsystem, category: MetricArea.render.rawValue)
    public static let history = OSSignposter(subsystem: subsystem, category: MetricArea.history.rawValue)
    static let media = OSSignposter(subsystem: subsystem, category: MetricArea.media.rawValue)
    static let entities = OSSignposter(subsystem: subsystem, category: MetricArea.entities.rawValue)
    static let home = OSSignposter(subsystem: subsystem, category: MetricArea.home.rawValue)
    public static let ui = OSSignposter(subsystem: subsystem, category: MetricArea.ui.rawValue)

    /// Something timed from a start to an end in one place: a signpost
    /// interval, a duration histogram and, for most, a size histogram.
    public struct Span {
        let signposter: OSSignposter
        let name: StaticString
        let duration: Metric
        let size: Metric?
        /// Whether the size is kept per label like the duration.
        let sizeLabelled: Bool

        init(_ signposter: OSSignposter, _ name: StaticString, _ duration: Metric, size: Metric? = nil) {
            self.signposter = signposter
            self.name = name
            self.duration = duration
            self.size = size
            self.sizeLabelled = size.map { $0.descriptor.labels != [MetricLabel.none] } ?? false
        }

        public static let frameDecode = Span(Perf.decode, "FrameDecode", .frameDecode, size: .frameBytes)
        public static let streamFlush = Span(Perf.stream, "StreamFlush", .streamFlushApply, size: .streamFlushBytes)
        static let markdownBlocks = Span(Perf.render, "MarkdownBlocks", .markdownBlocks, size: .markdownBlocksBytes)
        static let markdownInline = Span(Perf.render, "MarkdownInline", .markdownInline, size: .markdownInlineBytes)
        public static let mediaLoad = Span(Perf.media, "MediaLoad", .mediaLoad, size: .mediaLoadBytes)
        static let imageDecode = Span(Perf.media, "ImageDecode", .imageDecode, size: .imageDecodeBytes)
        public static let cameraSnapshot = Span(Perf.media, "CameraSnapshot", .cameraSnapshot, size: .cameraSnapshotBytes)
        public static let entityState = Span(Perf.entities, "EntityState", .entityState, size: .entityStateEntities)
        public static let homeCacheWrite = Span(Perf.home, "HomeCacheWrite", .homeCacheWrite, size: .homeCacheBytes)
    }

    /// A span under way.
    public struct Token {
        let span: Span
        public let start: UInt64
        let state: OSSignpostIntervalState?
    }

    public static func begin(_ span: Span) -> Token {
        var state: OSSignpostIntervalState?
        if span.signposter.isEnabled {
            state = span.signposter.beginInterval(span.name, id: span.signposter.makeSignpostID())
        }
        return Token(span: span, start: registry.now(), state: state)
    }

    /// Ends a span: its duration and size are recorded under `label`, and
    /// the signpost interval closes with the same numbers. `count` goes
    /// to the signpost only. `measured: false` closes the interval without
    /// recording (the work failed).
    @discardableResult
    public static func end(
        _ token: Token, label: MetricLabel = .none, size: Int = 0, count: Int = 0, measured: Bool = true
    ) -> Double {
        var elapsed = 0.0
        if measured {
            elapsed = registry.record(token.span.duration, since: token.start, label: label)
            if let metric = token.span.size {
                registry.record(metric, Double(size), label: token.span.sizeLabelled ? label : .none)
            }
        }
        if let state = token.state {
            token.span.signposter.endInterval(
                token.span.name, state, "label=\(label.name, privacy: .public) size=\(size) count=\(count)")
        }
        return elapsed
    }

    /// A point in time on a category's track, with numbers.
    public static func event(_ signposter: OSSignposter, _ name: StaticString, ms: Double = 0, count: Int = 0) {
        guard signposter.isEnabled else { return }
        signposter.emitEvent(name, "ms=\(ms) count=\(count)")
    }

    public static func count(_ metric: Metric, _ amount: Int = 1, label: MetricLabel = .none) {
        registry.add(metric, amount, label: label)
    }
}

/// From a socket's connect to its WebSocket being open and to its first
/// frame. The open is reported by the session's delegate
/// (`CertificateTrust`), which knows nothing of the connection, so the
/// start is kept here by the task.
public enum ConnectTiming {
    private static let lock = NSLock()
    private static var started: [ObjectIdentifier: (at: UInt64, route: MetricLabel)] = [:]

    /// `route`: the way to the gateway, one of `MetricLabel.routes`.
    public static func began(_ task: URLSessionTask, route: MetricLabel = .direct) {
        let now = Perf.registry.now()
        lock.withLock { started[ObjectIdentifier(task)] = (now, route) }
    }

    /// The upgrade was accepted.
    public static func opened(_ task: URLSessionTask) {
        guard let start = lock.withLock({ started[ObjectIdentifier(task)] }) else { return }
        let elapsed = Perf.registry.record(.connectionHandshake, since: start.at, label: start.route)
        Perf.event(Perf.connection, "Handshake", ms: elapsed)
    }

    /// The gateway's first frame arrived.
    public static func firstFrame(_ task: URLSessionTask) {
        guard let start = lock.withLock({ started[ObjectIdentifier(task)] }) else { return }
        let elapsed = Perf.registry.record(.connectionFirstFrame, since: start.at, label: start.route)
        Perf.event(Perf.connection, "FirstFrame", ms: elapsed)
    }

    public static func ended(_ task: URLSessionTask) {
        lock.withLock { started[ObjectIdentifier(task)] = nil }
    }
}

/// Watches the main run loop: a stretch of work that keeps the main thread
/// for `threshold` or more is recorded as a hitch, and a thread coming on
/// screen is timed to the end of the pass that commits its first frame.
///
/// It is an observer on the run loop, not a display link: three clock
/// readings a pass while the app is doing something, nothing while it
/// sleeps. It sees time spent between two returns to the run loop, which
/// is where a blocked main thread shows; it does not see the render server
/// or whether a frame made its deadline (Instruments' Hitches does).
///
/// Used on the main thread only.
public final class MainThreadWatch {
    public static let shared = MainThreadWatch()

    /// A pass this long is a hitch: three frames at 60 a second.
    static let threshold = 50.0
    /// Longer than this is not counted: the app was suspended, or a run
    /// loop was run inside this one (a menu, a system panel) and its
    /// whole stay would read as one stretch.
    static let ceiling = 5000.0

    private var observer: CFRunLoopObserver?
    /// When the stretch of work under way began; 0 while the loop sleeps.
    private var mark: UInt64 = 0
    /// Told of each hitch: how long, and when its pass began. The model
    /// says whether a reply was streaming (`AppModel.perfHitch`).
    public var onHitch: ((Double, UInt64) -> Void)?
    private var switching: (start: UInt64, label: MetricLabel, state: OSSignpostIntervalState?)?

    public func start() {
        guard observer == nil else { return }
        let activities: CFRunLoopActivity = [.afterWaiting, .beforeTimers, .beforeWaiting]
        // Last in its pass, after the system has committed the frame.
        let observer = CFRunLoopObserverCreateWithHandler(kCFAllocatorDefault, activities.rawValue, true, CFIndex.max) {
            [unowned self] _, activity in
            self.passed(activity)
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        self.observer = observer
    }

    /// A thread was chosen; the next commit shows it.
    public func threadSwitchBegan(_ label: MetricLabel) {
        var state: OSSignpostIntervalState?
        if Perf.ui.isEnabled { state = Perf.ui.beginInterval("ThreadSwitch", id: Perf.ui.makeSignpostID()) }
        if let earlier = switching?.state { Perf.ui.endInterval("ThreadSwitch", earlier, "superseded") }
        switching = (Perf.registry.now(), label, state)
    }

    /// Runs `work` at the end of this pass, once the system has committed
    /// what the pass changed. One at a time: a later one takes its place.
    public func atEndOfPass(_ work: @escaping () -> Void) { ending = work }
    private var ending: (() -> Void)?

    private func passed(_ activity: CFRunLoopActivity) {
        let now = Perf.registry.now()
        if mark != 0 {
            let busy = MetricsRegistry.milliseconds(from: mark, to: now)
            // The ceiling as for a hitch: not a suspension, nor a run loop
            // run inside this one.
            if busy < Self.ceiling { Perf.registry.record(.mainPass, busy) }
            if busy >= Self.threshold, busy < Self.ceiling {
                Perf.registry.record(.mainHitch, busy)
                onHitch?(busy, mark)
                Perf.event(Perf.ui, "MainHitch", ms: busy)
            }
        }
        guard activity == .beforeWaiting else {
            mark = now
            return
        }
        mark = 0
        if let ending {
            self.ending = nil
            ending()
        }
        if let done = switching {
            switching = nil
            let elapsed = Perf.registry.record(.threadSwitch, since: done.start, label: done.label)
            if let state = done.state {
                Perf.ui.endInterval("ThreadSwitch", state, "label=\(done.label.name, privacy: .public) ms=\(elapsed)")
            }
        }
    }
}
