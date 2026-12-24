import AegisCore
import SwiftUI

/// What the app has measured of itself since launch (or since Reset):
/// every metric with how often it was recorded and its median, 95th
/// percentile and largest value, and the last few turns with the
/// gateway's trace ids. Opened from Config and laid over the window like
/// it.
///
/// It reads the registry once a second while it is open and holds what it
/// read in its own state: nothing is published by the model for it, and
/// nothing runs for it while it is closed.
struct DiagnosticsView: View {
    /// Not observed: the model publishing something redraws nothing here.
    let model: AppModel

    /// Nil until the first reading (the task below): the view is made
    /// again whenever the window is drawn, and must not read the registry
    /// each time.
    @State private var snapshot: MetricsSnapshot?
    @State private var turns: [TurnRecord] = []
    @State private var underWay: [TurnRecord] = []
    @State private var copied = false
    /// Metrics nothing was recorded in are left out until asked for.
    @State private var showEmpty = false

    /// Seconds between readings while open.
    private static let refresh: UInt64 = 1_000_000_000

    var body: some View {
        ZStack {
            // Rows of small figures, not panels of controls: nothing of
            // the conversation shows through behind them.
            Theme.void.ignoresSafeArea()
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        HUDLabel(text: "Diagnostics", color: Theme.accent, size: 12)
                        Spacer()
                        HUDButton(title: "Close", tint: Theme.dim) { close() }
                    }
                    Text("Measured on this device since \(Self.window(snapshot?.window ?? 0)) ago. Durations are in milliseconds. Only sizes, counts and durations are kept: no text, names or addresses.")
                        .font(Theme.body(11)).foregroundStyle(Theme.dim)
                        .fixedSize(horizontal: false, vertical: true)
                    actions
                    HUDSwitch(title: "Show metrics with nothing recorded", isOn: $showEmpty)
                    ForEach(MetricArea.allCases, id: \.self) { area in
                        let shown = rows(in: area)
                        if !shown.isEmpty {
                            HUDPanel(title: area.rawValue, trailing: "n · p50 · p95 · max") {
                                ForEach(shown) { row in MetricRow(row: row) }
                            }
                        }
                    }
                    if snapshot != nil, !showEmpty, MetricArea.allCases.allSatisfy({ rows(in: $0).isEmpty }) {
                        Text("Nothing has been recorded yet.")
                            .font(Theme.body(11)).foregroundStyle(Theme.dim)
                    }
                    turnsPanel
                    #if canImport(AegisPlugins)
                    LocalPluginsPanel()
                    #endif
                    HUDButton(title: "Open Config", tint: Theme.dim) {
                        close()
                        model.showSettings = true
                    }
                }
                .padding(20)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
                // A drag that starts on a switch or a button scrolls too.
                .environment(\.pressesLetScroll, true)
            }
            // Escape closes it.
            .background(
                Button("Close") { close() }
                    .keyboardShortcut(.cancelAction)
                    .opacity(0)
                    .frame(width: 0, height: 0)
                    .accessibilityHidden(true))
        }
        .transition(.opacity)
        // Read now and at a low rate while this is open; the task ends
        // when it closes.
        .task {
            while !Task.isCancelled {
                read()
                try? await Task.sleep(nanoseconds: Self.refresh)
            }
        }
    }

    private var actions: some View {
        HStack(spacing: 10) {
            HUDButton(title: "Reset", tint: Theme.warn) {
                model.resetDiagnostics()
                read()
            }
            .accessibilityHint("Forgets every measurement and starts again")
            HUDButton(title: copied ? "Copied" : "Copy as text") {
                TranscriptText.copy(text)
                copied = true
            }
            .accessibilityHint("Copies every metric as plain text")
            ShareLink(item: text) {
                Text("SHARE")
                    .font(Theme.label(11))
                    .tracking(1.8)
                    .foregroundStyle(Theme.accent)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .frame(minHeight: Theme.minTarget)
                    .background(ChamferedRect(cut: 7).fill(Theme.accent.opacity(0.06)))
                    .overlay(ChamferedRect(cut: 7).strokeBorder(Theme.accent.opacity(0.5), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Share as text")
        }
    }

    @ViewBuilder
    private var turnsPanel: some View {
        HUDPanel(title: "Last turns", trailing: "newest first") {
            if turns.isEmpty, underWay.isEmpty {
                Text("No reply has streamed since launch or the last reset.")
                    .font(Theme.body(11)).foregroundStyle(Theme.dim)
                    .fixedSize(horizontal: false, vertical: true)
            } else if !turns.isEmpty {
                Text("The trace id is the gateway's own id for the turn: search its logs for it. It is kept here for the last \(StreamTimeline.recentLimit) turns only.")
                    .font(Theme.body(11)).foregroundStyle(Theme.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // A hitch while any reply streams is counted on that reply: one
            // in another thread, or one still going, has its share here.
            ForEach(Array(underWay.enumerated()), id: \.offset) { _, turn in
                VStack(alignment: .leading, spacing: 3) {
                    Text("streaming now")
                        .font(Theme.mono(11)).foregroundStyle(Theme.info)
                    Text(Self.summary(turn))
                        .font(Theme.mono(10)).foregroundStyle(Theme.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
            ForEach(Array(turns.enumerated()), id: \.offset) { _, turn in
                VStack(alignment: .leading, spacing: 3) {
                    Text(turn.traceID ?? "no trace id from this gateway")
                        .font(Theme.mono(11))
                        .foregroundStyle(turn.traceID == nil ? Theme.faint : Theme.text)
                        .textSelection(.enabled)
                    Text(Self.summary(turn))
                        .font(Theme.mono(10)).foregroundStyle(Theme.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    // MARK: Reading

    private func read() {
        snapshot = Perf.registry.snapshot()
        turns = model.diagnosticTurns
        underWay = model.diagnosticTurnsUnderWay
        copied = false
    }

    private func close() { model.showDiagnostics = false }

    /// What Copy and Share give: as read last, so it matches the screen.
    private var text: String { snapshot.map { AppModel.diagnosticsText($0, turns: turns, underWay: underWay) } ?? "" }

    struct Row: Identifiable {
        let series: MetricSeries
        var id: String { "\(series.metric.rawValue)/\(series.label.rawValue)" }
    }

    /// The series that have something in them. With "show empty", also a
    /// metric nothing was recorded in (once, whatever its labels).
    private func rows(in area: MetricArea) -> [Row] {
        guard let snapshot else { return [] }
        var rows: [Row] = []
        for metric in Metric.allCases where metric.descriptor.area == area {
            let own = snapshot.series.filter { $0.metric == metric }
            let used = own.filter { $0.count > 0 }
            rows += (used.isEmpty && showEmpty ? Array(own.prefix(1)) : used).map(Row.init)
        }
        return rows
    }

    // MARK: Words

    static func window(_ seconds: TimeInterval) -> String {
        let whole = Int(seconds)
        if whole < 60 { return "\(whole) s" }
        if whole < 3600 { return "\(whole / 60) min \(whole % 60) s" }
        return "\(whole / 3600) h \(whole % 3600 / 60) min"
    }

    /// A number short enough for a column: "0.04", "3.2", "148", "12.4k".
    static func short(_ value: Double) -> String {
        switch value {
        case ..<10: return String(format: "%.2f", value)
        case ..<100: return String(format: "%.1f", value)
        case ..<10_000: return String(format: "%.0f", value)
        case ..<1_000_000: return String(format: "%.1fk", value / 1000)
        default: return String(format: "%.1fM", value / 1_000_000)
        }
    }

    static func summary(_ turn: TurnRecord) -> String {
        var parts = ["\(turn.deltas) deltas"]
        if let ms = turn.firstTextMS { parts.append("first text \(short(ms)) ms") }
        if let ms = turn.clientMS { parts.append("here \(short(ms)) ms") }
        if let ms = turn.gatewayMS { parts.append("gateway \(short(ms)) ms") }
        if let ms = turn.worstJitterMS { parts.append("worst jitter \(short(ms)) ms") }
        if turn.clockReset { parts.append("gateway restarted") }
        if turn.hitches > 0 {
            parts.append("\(turn.hitches) \(turn.hitches == 1 ? "hitch" : "hitches"), worst \(short(turn.worstHitchMS ?? 0)) ms")
        }
        return parts.joined(separator: " · ")
    }
}

/// One series: its name (and label), then its numbers.
private struct MetricRow: View {
    let row: DiagnosticsView.Row

    var body: some View {
        let series = row.series
        let descriptor = series.metric.descriptor
        let empty = series.count == 0
        let labelled = series.label != MetricLabel.none && !empty
        let name = Text(labelled ? "\(descriptor.name) · \(series.label.name)" : descriptor.name)
            .font(Theme.mono(11))
            .foregroundStyle(empty ? Theme.faint : Theme.text)
            .lineLimit(1)
        let figures = Text(numbers)
            .font(Theme.mono(11).monospacedDigit())
            .foregroundStyle(empty ? Theme.faint : Theme.accent)
            .lineLimit(1)
        // One line where the name and the figures fit side by side; the
        // figures under the name on a narrow screen or at a large text
        // size.
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                name
                Spacer(minLength: 12)
                figures
            }
            VStack(alignment: .leading, spacing: 2) {
                name.minimumScaleFactor(0.7)
                figures.minimumScaleFactor(0.7).frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .help(descriptor.help)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    private var numbers: String {
        let series = row.series
        guard series.count > 0 else { return "none yet" }
        guard series.metric.descriptor.kind == .histogram else { return Trace.count(Int(clamping: series.count)) }
        let unit = series.metric.descriptor.unit.rawValue
        return "\(Trace.count(Int(clamping: series.count))) · \(DiagnosticsView.short(series.p50)) · \(DiagnosticsView.short(series.p95)) · \(DiagnosticsView.short(series.max)) \(unit)"
    }

    private var spoken: String {
        let series = row.series
        let descriptor = series.metric.descriptor
        let name = series.label == MetricLabel.none || series.count == 0
            ? descriptor.help : "\(descriptor.help) \(series.label.name.replacingOccurrences(of: "_", with: " "))."
        guard series.count > 0 else { return "\(name) Nothing recorded yet." }
        guard descriptor.kind == .histogram else { return "\(name) Count \(series.count)." }
        let unit: String
        switch descriptor.unit {
        case .milliseconds: unit = "milliseconds"
        case .bytes: unit = "bytes"
        case .items, .count: unit = ""
        }
        return "\(name) \(series.count) samples. Median \(DiagnosticsView.short(series.p50)), 95th percentile \(DiagnosticsView.short(series.p95)), largest \(DiagnosticsView.short(series.max)) \(unit)"
    }
}
