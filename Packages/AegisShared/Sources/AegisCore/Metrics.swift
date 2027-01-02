import Dispatch
import Foundation

// Performance metrics: counters and duration or size histograms, kept in
// memory since launch (or since the last reset) and read by the
// diagnostics view and its text export. Every metric and every label is
// declared here; nothing is named by a string where it is recorded, so
// nothing a user wrote or owns (text, ids, names, addresses) can end up in
// a metric. Only sizes, counts, durations and these fixed labels do.

/// What a metric's numbers are.
public enum MetricUnit: String, Sendable, CaseIterable {
    /// Occurrences (a counter).
    case count
    case milliseconds = "ms"
    case bytes
    /// Things counted per observation: rows, deltas, devices.
    case items
}

public enum MetricKind: String, Sendable {
    case counter
    case histogram
}

/// The part of the app a metric belongs to. Also the signpost categories.
public enum MetricArea: String, Sendable, CaseIterable {
    case connection, decode, stream, render, history, media, entities, home, ui
}

/// The fixed labels a metric's series can carry. A metric declares which
/// of them it uses (`Metric.labels`); one recorded with any other label is
/// dropped.
public enum MetricLabel: Int, Sendable, CaseIterable {
    /// The one series of a metric without labels.
    case none
    // Frame types (frame decode).
    case streamStart, streamDelta, streamEnd, toolEvent, entityState, surfaceOp, threadHistory, threadOp, sessionInfo
    case otherFrame
    /// Bytes that are no frame this app reads.
    case invalidFrame
    // Where a picture came from.
    case memory, disk, network
    /// Waited for a load already under way for the same picture.
    case joined
    case failed
    // History pages and catch-up; an entity_state.
    case read, skipped, readAfterList, applied
    // How a thread came on screen.
    case select, swipe
    // A Markdown block still streaming in, or one that is whole.
    case growing, settled
    // Who said it changed; whose body was run.
    case model, transcript, entities, cameras, voice
    case interface, home, tile, canvas, chat
    // How the opening of a sheet ended (`failed` too).
    case opened, noAnswer, closed
    // The way to the gateway a connection took (`failed` too).
    case direct, tailnet, lan, lanPlain

    /// The label as the export writes it.
    public var name: String {
        switch self {
        case .none: return "none"
        case .streamStart: return "stream_start"
        case .streamDelta: return "stream_delta"
        case .streamEnd: return "stream_end"
        case .toolEvent: return "tool_event"
        case .entityState: return "entity_state"
        case .surfaceOp: return "surface_op"
        case .threadHistory: return "thread_history"
        case .threadOp: return "thread_op"
        case .sessionInfo: return "session_info"
        case .otherFrame: return "other"
        case .invalidFrame: return "invalid"
        case .memory: return "memory"
        case .disk: return "disk"
        case .network: return "network"
        case .joined: return "joined"
        case .failed: return "failed"
        case .read: return "read"
        case .skipped: return "skipped"
        case .readAfterList: return "read_after_list"
        case .applied: return "applied"
        case .select: return "select"
        case .swipe: return "swipe"
        case .growing: return "growing"
        case .settled: return "settled"
        case .model: return "model"
        case .transcript: return "transcript"
        case .entities: return "entities"
        case .cameras: return "cameras"
        case .voice: return "voice"
        case .interface: return "interface"
        case .home: return "home"
        case .tile: return "tile"
        case .canvas: return "canvas"
        case .chat: return "chat"
        case .opened: return "opened"
        case .noAnswer: return "no_answer"
        case .closed: return "closed"
        case .direct: return "direct"
        case .tailnet: return "tailnet"
        case .lan: return "lan"
        case .lanPlain: return "lan_plain"
        }
    }

    static let frameTypes: [MetricLabel] = [
        .streamStart, .streamDelta, .streamEnd, .toolEvent, .entityState, .surfaceOp, .threadHistory, .threadOp,
        .sessionInfo, .otherFrame, .invalidFrame,
    ]
    public static let routes: [MetricLabel] = [.direct, .tailnet, .lan, .lanPlain]
}

/// Every metric the app keeps.
public enum Metric: Int, Sendable, CaseIterable {
    case connectionAttempts
    case connectionReconnects
    case connectionHandshake
    case connectionFirstFrame
    case connectionReady
    case connectionLANCheck
    case frameDecode
    case frameBytes
    case streamSendToStart
    case streamFirstText
    case streamDuration
    case streamGatewayDuration
    case streamDeltasPerTurn
    case streamFlushWait
    case streamFlushLate
    case streamFlushApply
    case streamFlushBytes
    case streamFlushDeltas
    case streamJitter
    case streamJitterWorst
    case streamClockResets
    case markdownBlocks
    case markdownBlocksBytes
    case markdownInline
    case markdownInlineBytes
    case historyPage
    case historyPageQueue
    case historyPageRoundTrip
    case historyPageApply
    case historyPageMerge
    case historyPageRows
    case historyCatchUpThreads
    case historyOwnTurnPage
    case mediaLoads
    case mediaLoad
    case mediaLoadBytes
    case imageDecode
    case imageDecodeBytes
    case cameraSnapshot
    case cameraSnapshotBytes
    case cameraSnapshotFailures
    case entityState
    case entityStateEntities
    case homeCacheWrite
    case homeCacheBytes
    case sheetOpens
    case sheetOpen
    case sheetOpenTapWait
    case sheetOpenQueue
    case sheetOpenRoundTrip
    case sheetOpenMainWait
    case sheetOpenBuild
    case sheetOpenDraw
    case sheetOpenBytes
    case threadSwitch
    case mainHitch
    case mainHitchStreaming
    case mainPass
    case publishes
    case viewBodies
    case ridgelineFrame
    case ridgelineGPU
    case ridgelineSpectrum

    public struct Descriptor: Sendable {
        public let name: String
        public let area: MetricArea
        public let kind: MetricKind
        public let unit: MetricUnit
        public let help: String
        public let labels: [MetricLabel]

        fileprivate init(
            _ name: String, _ area: MetricArea, _ unit: MetricUnit, _ help: String, labels: [MetricLabel] = [.none]
        ) {
            self.name = name
            self.area = area
            self.kind = unit == .count ? .counter : .histogram
            self.unit = unit
            self.help = help
            self.labels = labels
        }
    }

    public var descriptor: Descriptor { Self.descriptors[rawValue] }
    public var name: String { descriptor.name }

    private static let descriptors: [Descriptor] = allCases.map(\.declared)

    private var declared: Descriptor {
        switch self {
        case .connectionAttempts:
            return Descriptor("connection_attempts_total", .connection, .count, "Socket connects started.")
        case .connectionReconnects:
            return Descriptor(
                "connection_reconnects_total", .connection, .count,
                "Connects started after an earlier one of the same connection dropped or failed.")
        case .connectionHandshake:
            return Descriptor(
                "connection_handshake_ms", .connection, .milliseconds,
                "Connect start to the WebSocket being open (name lookup, TCP, TLS, upgrade), by route.",
                labels: MetricLabel.routes)
        case .connectionFirstFrame:
            return Descriptor(
                "connection_first_frame_ms", .connection, .milliseconds,
                "Connect start to the gateway's first frame, which is when the app is online, by route.",
                labels: MetricLabel.routes)
        case .connectionReady:
            return Descriptor(
                "connection_ready_ms", .connection, .milliseconds,
                "The app setting out to connect to being online: the local network check, the tailnet node and the connect, by route.",
                labels: MetricLabel.routes)
        case .connectionLANCheck:
            return Descriptor(
                "connection_lan_check_ms", .connection, .milliseconds,
                "Looking for the gateway on the local network and having it prove itself, by what was found.",
                labels: [.lan, .lanPlain, .failed])
        case .frameDecode:
            return Descriptor(
                "frame_decode_ms", .decode, .milliseconds, "JSON decode of one inbound frame, by frame type.",
                labels: MetricLabel.frameTypes)
        case .frameBytes:
            return Descriptor(
                "frame_bytes", .decode, .bytes, "Size of one inbound frame, by frame type.",
                labels: MetricLabel.frameTypes)
        case .streamSendToStart:
            return Descriptor(
                "stream_send_to_start_ms", .stream, .milliseconds,
                "A message handed to the socket to its stream_start.")
        case .streamFirstText:
            return Descriptor(
                "stream_first_text_ms", .stream, .milliseconds,
                "A message handed to the socket to the first stream_delta frame: time to first text as this device sees it.")
        case .streamDuration:
            return Descriptor(
                "stream_duration_ms", .stream, .milliseconds, "stream_start to stream_end on this device's clock.")
        case .streamGatewayDuration:
            return Descriptor(
                "stream_gateway_duration_ms", .stream, .milliseconds,
                "The same turn on the gateway's clock: the last t_ms minus the first.")
        case .streamDeltasPerTurn:
            return Descriptor("stream_deltas_per_turn", .stream, .items,
                "stream_delta frames in one turn (frames, not tokens: a gateway may put several of the model's deltas in one).")
        case .streamFlushWait:
            return Descriptor(
                "stream_flush_wait_ms", .stream, .milliseconds,
                "The first streamed text of a batch arriving to its flush into the transcript beginning: what is left of the 40 ms redraw interval, plus stream_flush_late_ms. Only text starts it.")
        case .streamFlushLate:
            return Descriptor(
                "stream_flush_late_ms", .stream, .milliseconds,
                "A flush of streamed text beginning after it was due: its timer ran late or the main thread was busy. 0 for one on time, or asked for early by another frame.")
        case .streamFlushApply:
            return Descriptor(
                "stream_flush_apply_ms", .stream, .milliseconds,
                "One flush: gathered text into its rows and the transcript published.")
        case .streamFlushBytes:
            return Descriptor("stream_flush_bytes", .stream, .bytes, "UTF-8 bytes of text in one flush.")
        case .streamFlushDeltas:
            return Descriptor("stream_flush_deltas", .stream, .items, "stream_delta frames gathered into one flush.")
        case .streamJitter:
            return Descriptor(
                "stream_jitter_ms", .stream, .milliseconds,
                "Between consecutive frames of a turn: this device's receive interval minus the gateway's send interval, when later (delivery delay and queueing).")
        case .streamJitterWorst:
            return Descriptor("stream_jitter_worst_ms", .stream, .milliseconds, "The largest stream_jitter_ms of each turn.")
        case .streamClockResets:
            return Descriptor(
                "stream_clock_resets_total", .stream, .count,
                "A turn's t_ms went backwards (the gateway restarted); that interval was not measured.")
        case .markdownBlocks:
            return Descriptor(
                "render_markdown_blocks_ms", .render, .milliseconds,
                "A text split into Markdown blocks, each time its view is drawn (a streaming reply: at every flush).")
        case .markdownBlocksBytes:
            return Descriptor("render_markdown_blocks_bytes", .render, .bytes, "Size of the text split into blocks.")
        case .markdownInline:
            return Descriptor(
                "render_markdown_inline_ms", .render, .milliseconds,
                "Inline Markdown of one block read into attributed text: the block still growing as a reply streams (read each time it is drawn), or a whole one (read once, then kept).",
                labels: [.growing, .settled])
        case .markdownInlineBytes:
            return Descriptor(
                "render_markdown_inline_bytes", .render, .bytes, "Size of the block read.", labels: [.growing, .settled])
        case .historyPage:
            return Descriptor(
                "history_page_ms", .history, .milliseconds,
                "A history page asked for to its rows being in the transcript: the three parts below together.")
        case .historyPageQueue:
            return Descriptor(
                "history_page_queue_ms", .history, .milliseconds,
                "A history page asked for to its request written to the socket: time on this device before it left.")
        case .historyPageRoundTrip:
            return Descriptor(
                "history_page_round_trip_ms", .history, .milliseconds,
                "A history request written to the socket to its answer read from it: the network both ways and the gateway, its queue included.")
        case .historyPageApply:
            return Descriptor(
                "history_page_apply_ms", .history, .milliseconds,
                "A history page read from the socket to its rows being in the transcript: decoding, waiting for the main thread, the merge.")
        case .historyPageMerge:
            return Descriptor(
                "history_page_merge_ms", .history, .milliseconds,
                "The work of putting one history page's rows in the transcript, once the main thread took it up: no waiting in it.")
        case .historyPageRows:
            return Descriptor("history_page_rows", .history, .items, "Messages on one history page.")
        case .historyCatchUpThreads:
            return Descriptor(
                "history_catch_up_threads_total", .history, .count,
                "Threads after a reconnect: read again, or skipped because the list said nothing moved.",
                labels: [.read, .skipped])
        case .historyOwnTurnPage:
            return Descriptor(
                "history_own_turn_page_total", .history, .count,
                "The page after this device's own turn: read, skipped, or read once the list disagreed.",
                labels: [.read, .skipped, .readAfterList])
        case .mediaLoads:
            return Descriptor(
                "media_loads_total", .media, .count, "Pictures asked for, by where they came from.",
                labels: [.memory, .disk, .network, .joined, .failed])
        case .mediaLoad:
            return Descriptor(
                "media_load_ms", .media, .milliseconds, "A picture read from disk or fetched from the gateway.",
                labels: [.disk, .network])
        case .mediaLoadBytes:
            return Descriptor(
                "media_load_bytes", .media, .bytes, "Size of a picture read or fetched.", labels: [.disk, .network])
        case .imageDecode:
            return Descriptor("media_image_decode_ms", .media, .milliseconds, "A picture decoded for the place it is drawn in.")
        case .imageDecodeBytes:
            return Descriptor("media_image_decode_bytes", .media, .bytes, "Encoded size of a picture decoded.")
        case .cameraSnapshot:
            return Descriptor("camera_snapshot_ms", .media, .milliseconds, "A camera snapshot fetched from the gateway.")
        case .cameraSnapshotBytes:
            return Descriptor("camera_snapshot_bytes", .media, .bytes, "Size of a camera snapshot.")
        case .cameraSnapshotFailures:
            return Descriptor("camera_snapshot_failures_total", .media, .count, "Camera snapshots that could not be fetched.")
        case .entityState:
            return Descriptor(
                "entity_state_ms", .entities, .milliseconds,
                "An entity_state applied to the store and published, or skipped because it changed nothing.",
                labels: [.applied, .skipped])
        case .entityStateEntities:
            return Descriptor("entity_state_entities", .entities, .items, "Devices in one entity_state.")
        case .homeCacheWrite:
            return Descriptor("home_cache_write_ms", .home, .milliseconds, "The home screen encoded and written to its file.")
        case .homeCacheBytes:
            return Descriptor("home_cache_bytes", .home, .bytes, "Size of the home screen file written.")
        case .sheetOpens:
            return Descriptor(
                "sheet_opens_total", .home, .count,
                "Sheets asked for, by how it ended: drawn, refused, not answered in time, or closed before it was drawn.",
                labels: [.opened, .failed, .noAnswer, .closed])
        case .sheetOpen:
            return Descriptor(
                "sheet_open_ms", .home, .milliseconds,
                "The tap on a row or button handled to its sheet being drawn: queue, round trip, main wait and draw together.")
        case .sheetOpenTapWait:
            return Descriptor(
                "sheet_open_tap_wait_ms", .home, .milliseconds,
                "Mac only: the click or key that opened a sheet to the app handling it. Not part of sheet_open_ms.")
        case .sheetOpenQueue:
            return Descriptor(
                "sheet_open_queue_ms", .home, .milliseconds, "The tap handled to the request written to the socket.")
        case .sheetOpenRoundTrip:
            return Descriptor(
                "sheet_open_round_trip_ms", .home, .milliseconds,
                "The request written to the socket to its answer read from it: the network both ways and the gateway.")
        case .sheetOpenMainWait:
            return Descriptor(
                "sheet_open_main_wait_ms", .home, .milliseconds,
                "The answer read from the socket to the main thread taking it up: decoding and waiting.")
        case .sheetOpenBuild:
            return Descriptor(
                "sheet_open_build_ms", .home, .milliseconds,
                "The main thread taking the answer up to the sheet's view being built with it. Inside sheet_open_draw_ms.")
        case .sheetOpenDraw:
            return Descriptor(
                "sheet_open_draw_ms", .home, .milliseconds,
                "The main thread taking the answer up to the end of the run-loop pass that put the contents in the window.")
        case .sheetOpenBytes:
            return Descriptor("sheet_open_bytes", .home, .bytes, "Size of the answer's frame.")
        case .threadSwitch:
            return Descriptor(
                "thread_switch_ms", .ui, .milliseconds,
                "A thread chosen (chip, menu or key; or a swipe) to the first frame of its transcript being committed.",
                labels: [.select, .swipe])
        case .mainHitch:
            return Descriptor(
                "main_hitch_ms", .ui, .milliseconds,
                "One pass of the main run loop that kept the main thread for 50 ms or more.")
        case .mainHitchStreaming:
            return Descriptor(
                "main_hitch_streaming_ms", .ui, .milliseconds,
                "Those of main_hitch_ms whose pass overlaps a reply streaming: between a stream_start and its stream_end.")
        case .mainPass:
            return Descriptor(
                "main_pass_ms", .ui, .milliseconds,
                "Every pass of the main run loop that did work. Its sum against the time measured is how much of the time the main thread was busy.")
        case .publishes:
            return Descriptor(
                "publishes_total", .ui, .count,
                "Times one of the app's observed objects said it changed, by which. Every view that watches it is run again.",
                labels: [.model, .transcript, .entities, .cameras, .voice])
        case .viewBodies:
            return Descriptor(
                "view_bodies_total", .ui, .count,
                "Times a view's body was run, by which: the whole interface, the home screen, one home tile, the canvas, the conversation.",
                labels: [.interface, .home, .tile, .canvas, .chat])
        case .ridgelineFrame:
            return Descriptor(
                "ridgeline_frame_ms", .render, .milliseconds,
                "CPU time of one Ridgeline frame on the main thread: its rows taken from the feed and three draws encoded. Waiting for a drawable is not counted.")
        case .ridgelineGPU:
            return Descriptor(
                "ridgeline_gpu_ms", .render, .milliseconds,
                "GPU time of one Ridgeline frame, from the command buffer's own start and end.")
        case .ridgelineSpectrum:
            return Descriptor(
                "ridgeline_spectrum_ms", .render, .milliseconds,
                "CPU time of one Ridgeline spectrum on the audio thread: FFT, bands and shaping (about 30 a second while listening).")
        }
    }
}

/// The fixed bucket edges. A value goes in the first bucket whose edge is
/// not below it; one above every edge goes in the overflow bucket.
public enum MetricBuckets {
    public static let milliseconds: [Double] = [
        0.05, 0.1, 0.25, 0.5, 1, 2, 4, 8, 16, 33, 50, 100, 250, 500, 1000, 2500, 5000, 10000, 30000, 60000,
    ]
    public static let sizes: [Double] = [
        1, 2, 5, 10, 20, 50, 100, 200, 500, 1000, 2000, 5000, 10000, 20000, 50000, 100_000, 200_000, 500_000,
        1_000_000, 2_000_000, 5_000_000, 10_000_000,
    ]

    public static func edges(for unit: MetricUnit) -> [Double] {
        switch unit {
        case .milliseconds: return milliseconds
        case .bytes, .items: return sizes
        case .count: return []
        }
    }

    /// Buckets kept per series: room for the longest edge list and the
    /// overflow bucket.
    static let stride = max(milliseconds.count, sizes.count) + 1

    /// The bucket of `value`: the number of edges below it.
    static func index(of value: Double, in edges: [Double]) -> Int {
        var low = 0
        var high = edges.count
        while low < high {
            let middle = (low + high) / 2
            if edges[middle] < value { low = middle + 1 } else { high = middle }
        }
        return low
    }
}

/// One series as read: a counter's total, or a histogram's numbers.
public struct MetricSeries: Equatable, Sendable {
    public let metric: Metric
    public let label: MetricLabel
    public let count: UInt64
    public let sum: Double
    public let min: Double
    public let max: Double
    public let p50: Double
    public let p95: Double
}

/// Everything the registry holds at one moment.
public struct MetricsSnapshot: Equatable, Sendable {
    /// Seconds since launch or the last reset.
    public let window: TimeInterval
    /// In declaration order; a labelled metric's series in its labels'
    /// order.
    public let series: [MetricSeries]

    public func series(_ metric: Metric, _ label: MetricLabel = .none) -> MetricSeries? {
        series.first { $0.metric == metric && $0.label == label }
    }

    /// The export: one line per series, with the metric's help and type
    /// above its first. A labelled series nothing was recorded in is left
    /// out. Holds only declared names, fixed labels and numbers.
    public var text: String {
        var lines = [
            "# aegis client metrics v1",
            "# window_s \(Self.number(window))",
            "# durations in ms on this device's clock; sizes in bytes or items; fixed labels only",
        ]
        var last: Metric?
        for one in series {
            let descriptor = one.metric.descriptor
            if one.label != .none, one.count == 0 { continue }
            if last != one.metric {
                last = one.metric
                lines.append("# HELP \(descriptor.name) \(descriptor.help)")
                lines.append("# TYPE \(descriptor.name) \(descriptor.kind.rawValue) \(descriptor.unit.rawValue)")
            }
            let name = one.label == .none ? descriptor.name : "\(descriptor.name){label=\"\(one.label.name)\"}"
            switch descriptor.kind {
            case .counter:
                lines.append("\(name) \(one.count)")
            case .histogram:
                lines.append(
                    "\(name) count=\(one.count) sum=\(Self.number(one.sum)) p50=\(Self.number(one.p50))"
                        + " p95=\(Self.number(one.p95)) max=\(Self.number(one.max))")
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Three decimals, whatever the locale.
    static func number(_ value: Double) -> String {
        String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), value)
    }
}

/// Monotonic nanoseconds. Never the wall clock: it can be set.
public typealias MetricsClock = @Sendable () -> UInt64

/// Holds every metric's numbers.
///
/// Recording is an addition and a bucket increment in arrays allocated
/// once, found by the metric's and the label's own numbers: no string, no
/// dictionary, no allocation. One `NSLock` guards them. Frames are decoded
/// on the connection's task, pictures and the home cache are handled on
/// background queues and the stream on the main actor, so confining the
/// registry to the main actor would cost a hop (and an allocation) on every
/// frame; an uncontended lock is tens of nanoseconds and needs nothing
/// beyond Foundation.
public final class MetricsRegistry: @unchecked Sendable {
    public static let shared = MetricsRegistry()

    public static let uptime: MetricsClock = { DispatchTime.now().uptimeNanoseconds }

    private let clock: MetricsClock
    private let lock = NSLock()
    /// A series' place for a metric and a label, or -1 when the metric
    /// does not declare the label.
    private let slots: [Int32]
    private let labelCount = MetricLabel.allCases.count
    private let edges: [[Double]]
    private let owners: [(metric: Metric, label: MetricLabel)]
    private var counts: [UInt64]
    private var sums: [Double]
    private var minimums: [Double]
    private var maximums: [Double]
    private var buckets: [UInt64]
    private var since: UInt64

    public init(clock: @escaping MetricsClock = MetricsRegistry.uptime) {
        self.clock = clock
        var slots = [Int32](repeating: -1, count: Metric.allCases.count * MetricLabel.allCases.count)
        var owners: [(Metric, MetricLabel)] = []
        for metric in Metric.allCases {
            for label in metric.descriptor.labels {
                slots[metric.rawValue * MetricLabel.allCases.count + label.rawValue] = Int32(owners.count)
                owners.append((metric, label))
            }
        }
        self.slots = slots
        self.owners = owners
        self.edges = Metric.allCases.map { MetricBuckets.edges(for: $0.descriptor.unit) }
        counts = Array(repeating: 0, count: owners.count)
        sums = Array(repeating: 0, count: owners.count)
        minimums = Array(repeating: 0, count: owners.count)
        maximums = Array(repeating: 0, count: owners.count)
        buckets = Array(repeating: 0, count: owners.count * MetricBuckets.stride)
        since = clock()
    }

    /// The clock's reading now, to measure from.
    public func now() -> UInt64 { clock() }

    /// Milliseconds from `start` to `end` (0 when `end` is not later).
    public static func milliseconds(from start: UInt64, to end: UInt64) -> Double {
        end > start ? Double(end - start) / 1_000_000 : 0
    }

    /// Adds to a counter. Nothing happens for a histogram.
    public func add(_ metric: Metric, _ amount: Int = 1, label: MetricLabel = .none) {
        let slot = Int(slots[metric.rawValue * labelCount + label.rawValue])
        guard slot >= 0, amount > 0, edges[metric.rawValue].isEmpty else { return }
        lock.lock()
        counts[slot] &+= UInt64(amount)
        lock.unlock()
    }

    /// Records one observation in a histogram. A value that is not a
    /// number, or below zero, is dropped; so is one for a counter.
    public func record(_ metric: Metric, _ value: Double, label: MetricLabel = .none) {
        let slot = Int(slots[metric.rawValue * labelCount + label.rawValue])
        guard slot >= 0, value >= 0, value.isFinite, !edges[metric.rawValue].isEmpty else { return }
        let bucket = MetricBuckets.index(of: value, in: edges[metric.rawValue])
        lock.lock()
        if counts[slot] == 0 || value < minimums[slot] { minimums[slot] = value }
        if value > maximums[slot] { maximums[slot] = value }
        counts[slot] &+= 1
        sums[slot] += value
        buckets[slot * MetricBuckets.stride + bucket] &+= 1
        lock.unlock()
    }

    /// Records the milliseconds since `start` (a reading of `now()`), and
    /// returns them.
    @discardableResult
    public func record(_ metric: Metric, since start: UInt64, label: MetricLabel = .none) -> Double {
        let elapsed = Self.milliseconds(from: start, to: clock())
        record(metric, elapsed, label: label)
        return elapsed
    }

    /// Forgets everything recorded; the window starts again.
    public func reset() {
        let now = clock()
        lock.lock()
        for index in counts.indices {
            counts[index] = 0
            sums[index] = 0
            minimums[index] = 0
            maximums[index] = 0
        }
        for index in buckets.indices { buckets[index] = 0 }
        since = now
        lock.unlock()
    }

    public func snapshot() -> MetricsSnapshot {
        let now = clock()
        lock.lock()
        let counts = counts, sums = sums, minimums = minimums, maximums = maximums, buckets = buckets, since = since
        lock.unlock()
        let series = owners.enumerated().map { slot, owner -> MetricSeries in
            let descriptor = owner.metric.descriptor
            let own = Array(buckets[(slot * MetricBuckets.stride)..<((slot + 1) * MetricBuckets.stride)])
            func percentile(_ fraction: Double) -> Double {
                guard descriptor.kind == .histogram else { return 0 }
                return Self.percentile(
                    fraction, buckets: own, edges: edges[owner.metric.rawValue], count: counts[slot],
                    min: minimums[slot], max: maximums[slot])
            }
            return MetricSeries(
                metric: owner.metric, label: owner.label, count: counts[slot], sum: sums[slot], min: minimums[slot],
                max: maximums[slot], p50: percentile(0.5), p95: percentile(0.95))
        }
        return MetricsSnapshot(window: Double(now > since ? now - since : 0) / 1_000_000_000, series: series)
    }

    /// The text export of what is held now.
    public func export() -> String { snapshot().text }

    /// The value at `fraction` of the observations, estimated from the
    /// buckets: the observation of that rank is placed evenly within its
    /// bucket (between the edge below and its own; the overflow bucket
    /// ends at the largest value seen), then kept within the smallest and
    /// largest values seen.
    static func percentile(
        _ fraction: Double, buckets: [UInt64], edges: [Double], count: UInt64, min: Double, max: Double
    ) -> Double {
        guard count > 0 else { return 0 }
        let rank = Swift.max(1, UInt64((fraction * Double(count)).rounded(.up)))
        var before: UInt64 = 0
        for (index, inBucket) in buckets.enumerated() where inBucket > 0 {
            if before + inBucket >= rank {
                let lower = index == 0 ? 0 : edges[Swift.min(index, edges.count) - 1]
                let upper = index < edges.count ? edges[index] : max
                let within = Double(rank - before) / Double(inBucket)
                return Swift.min(max, Swift.max(min, lower + (upper - lower) * within))
            }
            before += inBucket
        }
        return max
    }
}
