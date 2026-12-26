import AegisCore
import AegisScene
import SwiftUI

/// The detail behind the activity chips: every request, each tool call with
/// its arguments, result and duration, and how each turn ended (model,
/// tokens, cost). Newest at the bottom. Long payloads are folded to a few
/// lines; activate a row to unfold it.
struct ActivityView: View {
    @ObservedObject var model: AppModel
    @State private var expanded: Set<String> = []

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 10) {
                    if model.trace.isEmpty {
                        Text("Nothing yet. Tool calls, their arguments and results, and each turn's token use appear here as \(model.assistantName) works.")
                            .font(Theme.body(12))
                            .foregroundStyle(Theme.faint)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(model.trace) { entry in
                        ActivityRow(entry: entry, open: expanded.contains(entry.id)) {
                            if expanded.contains(entry.id) { expanded.remove(entry.id) } else { expanded.insert(entry.id) }
                        }
                            .equatable()
                            .id(entry.id)
                    }
                    Color.clear.frame(height: 1).id("activity-end")
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .padding(.vertical, 4)
            }
            .defaultScrollAnchor(.bottom)
            .onChange(of: model.trace.count) {
                withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("activity-end", anchor: .bottom) }
            }
        }
    }
}

/// One entry of the log. Its own view, equal while its entry and its fold
/// are, so a log that grew by one line does not lay out the other rows
/// again.
private struct ActivityRow: View, Equatable {
    let entry: TraceEntry
    let open: Bool
    /// Folds or unfolds this entry. Made anew each time the log is drawn
    /// and always does the same thing, so it is left out of `==`; a
    /// binding to the whole set would draw every row again on any fold.
    let toggle: () -> Void

    static func == (lhs: ActivityRow, rhs: ActivityRow) -> Bool {
        lhs.entry == rhs.entry && lhs.open == rhs.open
    }

    private static let clock: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    private func tint(_ entry: TraceEntry) -> Color {
        switch entry.kind {
        case .request: return Theme.accent
        case .summary: return Theme.dim
        case .note: return Theme.info
        case .tool:
            switch entry.status {
            case .running: return Theme.info
            case .done: return Theme.ok
            case .failed: return Theme.crit
            }
        }
    }

    var body: some View {
        let color = tint(entry)
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Rectangle().fill(color).frame(width: 3, height: 9)
                HUDLabel(text: entry.title, color: color, size: 10)
                if entry.kind == .tool, entry.status == .running {
                    HUDLabel(text: "running", color: Theme.info, size: 9)
                } else if entry.kind == .tool, entry.status == .failed {
                    HUDLabel(text: "failed", color: Theme.crit, size: 9)
                }
                Spacer(minLength: 6)
                if let duration = Trace.duration(entry.duration) {
                    HUDLabel(text: duration, color: Theme.faint, size: 9)
                }
                HUDLabel(text: Self.clock.string(from: entry.time), color: Theme.faint, size: 9)
            }
            if !entry.detail.isEmpty {
                payload(
                    entry.shownDetail,
                    mono: entry.kind == .tool, color: Theme.text.opacity(0.85), open: open)
            }
            if !entry.output.isEmpty {
                payload(entry.output, mono: true, color: entry.status == .failed ? Theme.crit : Theme.dim, open: open)
            }
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ChamferedRect(cut: 6).fill(Theme.void.opacity(entry.kind == .request ? 0.55 : 0.3)))
        .contentShape(Rectangle())
        .onTapGesture {
            toggle()
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { toggle() }
        .accessibilityHint(open ? "Folds this entry" : "Shows all of this entry")
    }

    private func payload(_ text: String, mono: Bool, color: Color, open: Bool) -> some View {
        Text(text)
            .font(mono ? Theme.mono(11) : Theme.body(12))
            .foregroundStyle(color)
            .lineLimit(open ? nil : 4)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .textSelection(.enabled)
    }
}
