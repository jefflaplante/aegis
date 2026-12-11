import AegisCore
import AegisDesign
import SwiftUI

/// A small text control in the session bar: a label that lights up under
/// the pointer and fires on release.
struct BarChip: View {
    let title: String
    var detail: String?
    var tint: Color = Theme.accent
    var active = false
    var accessibilityName: String
    let action: () -> Void

    @State private var pressed = false
    @State private var hovering = false

    var body: some View {
        let lit = pressed || hovering || active
        HStack(spacing: 5) {
            Text(title.uppercased())
                .font(Theme.label(10))
                .tracking(1.2)
                .foregroundStyle(active ? Theme.void : tint)
                .lineLimit(1)
            if let detail {
                Text(detail)
                    .font(Theme.label(9))
                    .foregroundStyle(active ? Theme.void.opacity(0.8) : tint.opacity(0.7))
            }
        }
        // A chip is never squeezed: the bar drops the meter first.
        .fixedSize()
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .frame(minHeight: max(Theme.scaled(24), Theme.minTarget))
        .background(ChamferedRect(cut: 5).fill(active ? tint : tint.opacity(lit ? 0.2 : 0.07)))
        .overlay(ChamferedRect(cut: 5).strokeBorder(tint.opacity(lit ? 0.8 : 0.4), lineWidth: 1))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in pressed = true }
                .onEnded { _ in
                    let fire = pressed
                    pressed = false
                    if fire { action() }
                }
        )
        .accessibilityElement()
        .accessibilityLabel(accessibilityName)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { action() }
    }
}

/// The line above the message box: which model the conversation runs on,
/// how full its context is, the command menu, and Stop while a turn runs.
struct SessionBar: View {
    let status: SessionStatus
    let busy: Bool
    /// Kiosk: show the model and the meter, no controls.
    var readOnly = false
    var modelsOpen = false
    var commandsOpen = false
    var onModels: () -> Void = {}
    var onCommands: () -> Void = {}
    var onStop: () -> Void = {}

    private var meterTint: Color {
        switch status.contextPressure {
        case 2: return Theme.crit
        case 1: return Theme.warn
        default: return Theme.accent
        }
    }

    private enum Detail { case full, numbers, none }

    var body: some View {
        // A narrow column or large text: keep the controls, shed the meter
        // (first its bar, then its numbers).
        ViewThatFits(in: .horizontal) {
            row(.full)
            row(.numbers)
            row(.none)
        }
    }

    private func row(_ detail: Detail) -> some View {
        HStack(spacing: 8) {
            if readOnly {
                HUDLabel(text: status.modelLabel, color: Theme.dim, size: 9).fixedSize()
            } else {
                BarChip(
                    title: status.modelLabel, detail: "\u{25BE}", active: modelsOpen,
                    accessibilityName: "Model: \(status.modelLabel). Change model", action: onModels)
            }
            if detail != .none { meter(bar: detail == .full) }
            Spacer(minLength: 4)
            if !readOnly {
                if busy {
                    BarChip(title: "Stop", tint: Theme.crit, accessibilityName: "Stop the current operation", action: onStop)
                }
                BarChip(title: "/", active: commandsOpen, accessibilityName: "Commands", action: onCommands)
            }
        }
    }

    /// Context use: a bar and "42k / 200k". Before the gateway has said
    /// anything there is nothing to show.
    @ViewBuilder
    private func meter(bar: Bool) -> some View {
        if let fraction = status.contextFraction {
            HStack(spacing: 7) {
                if bar {
                    SegmentedBar(fraction: fraction, tint: meterTint, cells: 14)
                        .frame(width: Theme.scaled(64), height: 6)
                }
                Text(status.contextLabel)
                    .font(Theme.mono(10))
                    .foregroundStyle(status.contextPressure > 0 ? meterTint : Theme.dim)
                    .lineLimit(1)
                    .fixedSize()
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Context")
            .accessibilityValue("\(Int((fraction * 100).rounded())) percent, \(status.contextLabel) tokens")
        } else if !status.contextLabel.isEmpty {
            Text(status.contextLabel).font(Theme.mono(10)).foregroundStyle(Theme.dim).fixedSize()
        }
    }
}

extension ChatMenu {
    fileprivate var list: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(rows) { row in
                MenuRowView(row: row, confirming: confirming == row.id) { onPick(row) }
            }
        }
    }
}

/// One row of a chat menu.
struct ChatMenuRow: Identifiable, Equatable {
    var id: String
    var title: String
    var detail: String
    var note: String?
    var selected = false
    var enabled = true
    var destructive = false
}

/// A list that opens above the message box: slash commands or models.
struct ChatMenu: View {
    let heading: String
    let rows: [ChatMenuRow]
    /// The row waiting for a second tap, if any.
    var confirming: String?
    let onPick: (ChatMenuRow) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HUDLabel(text: heading, color: Theme.faint, size: 9)
                .padding(.horizontal, 10)
                .padding(.top, 8)
                .padding(.bottom, 4)
            // As tall as its rows when there is room; otherwise it scrolls
            // in whatever height the conversation can spare.
            ViewThatFits(in: .vertical) {
                list
                ScrollView(.vertical, showsIndicators: true) { list }
            }
            .frame(maxHeight: Theme.scaled(260))
        }
        .padding(.bottom, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ChamferedRect(cut: 8).fill(Theme.void.opacity(0.92)))
        .overlay(ChamferedRect(cut: 8).strokeBorder(Theme.accent.opacity(0.45), lineWidth: 1))
        .transition(.opacity.combined(with: .move(edge: .bottom)))
    }
}

private struct MenuRowView: View {
    let row: ChatMenuRow
    let confirming: Bool
    let action: () -> Void

    @State private var hovering = false

    /// Notes longer than this many characters get their own line.
    private static let longNote = 16

    var body: some View {
        let tint = row.destructive ? Theme.warn : Theme.accent
        // A long note (a command's arguments spelled out) would push the
        // row wider than the conversation: it goes on a line of its own,
        // cut short if it has to be.
        let longNote = (row.note?.count ?? 0) > Self.longNote
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(row.title)
                    .font(Theme.mono(12))
                    .foregroundStyle(row.enabled ? (row.selected ? Theme.ok : tint) : Theme.faint)
                    .lineLimit(1)
                    .fixedSize()
                Text(confirming ? "Tap again to confirm" : row.detail)
                    .font(Theme.body(12))
                    .foregroundStyle(confirming ? Theme.warn : Theme.dim)
                    .lineLimit(1)
                Spacer(minLength: 6)
                if let note = row.note, !longNote {
                    HUDLabel(text: note, color: row.selected ? Theme.ok : Theme.faint, size: 8).fixedSize()
                }
            }
            if let note = row.note, longNote {
                HUDLabel(text: note, color: row.selected ? Theme.ok : Theme.faint, size: 8)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, minHeight: Theme.minTarget, alignment: .leading)
        .background(hovering && row.enabled ? tint.opacity(0.12) : Color.clear)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        // A tap, not a press gesture: the list has to stay scrollable.
        .onTapGesture { if row.enabled { action() } }
        .accessibilityElement()
        .accessibilityLabel("\(row.title). \(row.detail)")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { if row.enabled { action() } }
    }
}

/// The open threads, above the conversation: one chip each, the one on
/// screen lit. A pulsing dot means the thread is working, a solid one that
/// it has an answer you have not seen.
/// What can be done to a thread from its chip's menu (and its
/// accessibility actions).
struct ThreadChipActions {
    /// The gateway keeps the list: keep and the archive exist.
    let synced: Bool
    let rename: (String) -> Void
    let keep: (String, Bool) -> Void
    let move: (String, Int) -> Void
    let openArchived: () -> Void
    /// Opens the thread's menu over the window (its chip was held).
    var openMenu: (String) -> Void = { _ in }
}

/// A hold on a thread chip, as the bar hears of it.
private enum ChipHold {
    /// A finger has settled on the chip, whose middle is here in the bar,
    /// since the given moment.
    case began(CGPoint, since: Date)
    /// The chip was tapped.
    case tapped(CGPoint)
    case fired
    case ended
}

struct ThreadBar: View {
    let threads: [ThreadInfo]
    let active: String
    let canAdd: Bool
    let onSelect: (String) -> Void
    let onClose: (String) -> Void
    let onAdd: () -> Void
    var actions: ThreadChipActions?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The embers of a held chip. Drawn over the whole bar: inside the
    /// scrolling row they would be cut off at its edge.
    @State private var spark = PressSpark()

    private static let space = "thread-bar"

    var body: some View {
        HStack(spacing: 6) {
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Array(threads.enumerated()), id: \.element.id) { index, thread in
                            let items = ThreadMenu.items(for: thread, in: threads, synced: actions?.synced, at: index)
                            ThreadChip(
                                thread: thread, active: thread.id == active,
                                items: items, space: Self.space, actions: actions,
                                onSelect: { onSelect(thread.id) }, onClose: { onClose(thread.id) },
                                onHold: { hold($0, thread: thread.id) })
                                .id(thread.id)
                        }
                    }
                    .padding(.vertical, 1)
                }
                // The chip of the thread on screen is always whole: the
                // row scrolls just far enough to bring it out from under
                // the edge beside the + button, and stays put otherwise.
                .onAppear {
                    reveal(proxy, animated: false)
                    // Once more when the row has been laid out.
                    DispatchQueue.main.async { reveal(proxy, animated: false) }
                }
                .onChange(of: active) { reveal(proxy, animated: true) }
                // A new thread's chip can arrive after it became active,
                // and a title that grows can push the chip out again.
                .onChange(of: threads.map { "\($0.id)\u{0}\($0.title)" }) { reveal(proxy, animated: true) }
            }
            // Outside the scrolling row, so it is always within reach.
            if canAdd {
                ThreadAddChip(action: onAdd)
            }
            if let actions, actions.synced {
                ThreadArchiveChip(action: actions.openArchived)
            }
        }
        .coordinateSpace(.named(Self.space))
        .overlay { if !reduceMotion { PressSparkView(spark: spark) } }
    }

    /// Scrolls the active chip fully into view if any of it is hidden.
    private func reveal(_ proxy: ScrollViewProxy, animated: Bool) {
        guard threads.contains(where: { $0.id == active }) else { return }
        // No anchor: the least movement that shows the whole chip.
        if animated, !reduceMotion {
            withAnimation(.easeInOut(duration: 0.3)) { proxy.scrollTo(active) }
        } else {
            proxy.scrollTo(active)
        }
    }

    private func hold(_ phase: ChipHold, thread: String) {
        switch phase {
        case .began(let point, let since):
            spark = PressSpark(origin: point, seed: UInt64.random(in: 0...UInt64.max), began: since, charges: true)
        case .tapped(let point):
            // A tap is over when it is known: one puff, already fading.
            spark = PressSpark(origin: point, seed: UInt64.random(in: 0...UInt64.max), began: Date(), charges: false)
            endSpark()
        case .fired:
            spark.fired = Date()
            Haptics.thump()
            actions?.openMenu(thread)
        case .ended:
            endSpark()
        }
    }

    /// The press is over: the embers finish, then the drawing stops.
    private func endSpark() {
        guard spark.isActive, spark.ended == nil else { return }
        let ended = Date()
        spark.ended = ended
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(PressSpark.afterglow * 1_000_000_000))
            if spark.ended == ended { spark = PressSpark() }
        }
    }
}

private struct ThreadChip: View {
    let thread: ThreadInfo
    let active: Bool
    /// What the chip's menu offers; empty, there is no menu to hold for.
    let items: [ThreadMenu.Item]
    /// The bar's coordinate space, where the embers are drawn.
    let space: String
    let actions: ThreadChipActions?
    let onSelect: () -> Void
    let onClose: () -> Void
    let onHold: (ChipHold) -> Void

    @State private var hovering = false
    @State private var holding = false
    /// Waits out the start of a touch before the chip reacts to it.
    @State private var settling: Task<Void, Never>?

    /// How long a finger rests on a chip before it counts as a hold. A
    /// drag that scrolls the row starts as a touch too, and is under way
    /// well inside this.
    private static let settle: TimeInterval = 0.18
    @State private var middle = CGPoint.zero

    private var marker: Color? {
        if thread.busy || thread.runningSubAgents > 0 { return Theme.info }
        if thread.unread { return Theme.ok }
        return nil
    }

    private var synced: Bool { actions?.synced == true && !thread.localOnly }

    private func has(_ item: ThreadMenu.Item) -> Bool { items.contains(item) }

    private func perform(_ item: ThreadMenu.Item) {
        guard let actions else { return }
        ThreadMenu.perform(item, on: thread, actions: actions, close: onClose)
    }

    var body: some View {
        // In steps: one long chain is too much for the type checker.
        let closeName = synced ? "Archive" : "Close"
        let keepName = thread.keep ? "Let it expire" : "Keep forever"
        return chip
            .accessibilityElement(children: .contain)
            .accessibilityLabel(label)
            .accessibilityAddTraits(active ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction(named: Text("Rename")) { if has(.rename) { perform(.rename) } }
            .accessibilityAction(named: Text("Move left")) { if has(.moveLeft) { perform(.moveLeft) } }
            .accessibilityAction(named: Text("Move right")) { if has(.moveRight) { perform(.moveRight) } }
            .accessibilityAction(named: Text(closeName)) { if !thread.isMain { onClose() } }
            .accessibilityAction(named: Text(keepName)) { if has(.keep) { perform(.keep) } }
    }

    private var chip: some View {
        let tint = active ? Theme.accent : Theme.dim
        return HStack(spacing: 6) {
            if let marker {
                TimelineView(.animation(minimumInterval: 1.0 / 20, paused: !thread.busy)) { timeline in
                    let phase = thread.busy ? (sin(timeline.date.timeIntervalSinceReferenceDate * 4) + 1) / 2 : 1
                    Circle().fill(marker).frame(width: 6, height: 6)
                        .opacity(0.45 + 0.55 * phase)
                        .shadow(color: marker.opacity(0.8), radius: 3)
                }
            }
            Text(thread.title)
                .font(Theme.label(10))
                .tracking(0.6)
                .foregroundStyle(active ? Theme.text : Theme.dim)
                .lineLimit(1)
                .frame(maxWidth: Theme.scaled(150))
                .fixedSize()
            if thread.localOnly {
                // Not synced: the gateway did not take it.
                Text("LOCAL")
                    .font(Theme.label(8))
                    .foregroundStyle(Theme.warn)
                    .accessibilityHidden(true)
            }
            // The thread on screen can be closed (archived, when synced)
            // from its own chip; the main thread never.
            if active, !thread.isMain {
                Text("\u{00D7}")
                    .font(Theme.mono(12))
                    .foregroundStyle(hovering ? Theme.warn : Theme.faint)
                    .padding(.horizontal, 2)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onClose)
                    .accessibilityLabel("\(synced ? "Archive" : "Close") thread \(thread.title)")
                    .accessibilityAddTraits(.isButton)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .frame(minHeight: max(Theme.scaled(24), Theme.minTarget))
        // Held, the chip lights up as a touched button does.
        .background(ChamferedRect(cut: 5).fill(tint.opacity(holding ? 0.4 : (active ? 0.16 : (hovering ? 0.1 : 0.04)))))
        .overlay(ChamferedRect(cut: 5).strokeBorder(tint.opacity(holding || active ? 0.8 : 0.3), lineWidth: 1))
        .shadow(color: Theme.accent.opacity(holding ? 0.6 : 0), radius: 10)
        .animation(.pressGlow(holding), value: holding)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onGeometryChange(for: CGPoint.self) { geometry in
            let frame = geometry.frame(in: .named(space))
            return CGPoint(x: frame.midX, y: frame.midY)
        } action: { middle = $0 }
        .onTapGesture {
            onHold(.tapped(middle))
            onSelect()
        }
        // Holding opens the menu. A long-press gesture and not the press
        // tracking the buttons use: that one would take the drag that
        // scrolls the row.
        .onLongPressGesture(minimumDuration: PressSpark.holdDuration) {
            guard !items.isEmpty else { return }
            holding = false
            onHold(.fired)
        } onPressingChanged: { pressing in
            settling?.cancel()
            settling = nil
            guard pressing else {
                holding = false
                onHold(.ended)
                return
            }
            guard !items.isEmpty else { return }
            // Nothing shows until the finger has stayed put: a scroll
            // that starts on a chip lights nothing up.
            let touched = Date()
            settling = Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(Self.settle * 1_000_000_000))
                guard !Task.isCancelled else { return }
                holding = true
                onHold(.began(middle, since: touched))
            }
        }
        #if os(macOS)
        // A right click on the Mac gets the system's menu, as elsewhere.
        .contextMenu {
            ForEach(items) { item in
                if item == .close { Divider() }
                Button(item.title(for: thread, synced: synced), role: item == .close ? .destructive : nil) { perform(item) }
            }
        }
        #endif
    }

    private var label: String {
        var parts = ["Thread \(thread.title)"]
        if thread.busy { parts.append("working") }
        if thread.unread { parts.append("new reply") }
        if thread.keep { parts.append("kept") }
        if thread.localOnly { parts.append("kept on this device only") }
        return parts.joined(separator: ", ")
    }
}

/// Opens the archived threads (thread sync only).
private struct ThreadArchiveChip: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Text("ARCHIVED")
            .font(Theme.label(9))
            .tracking(1)
            .foregroundStyle(Theme.dim)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .frame(minHeight: max(Theme.scaled(24), Theme.minTarget))
            .background(ChamferedRect(cut: 5).fill(Theme.dim.opacity(hovering ? 0.14 : 0.04)))
            .overlay(ChamferedRect(cut: 5).strokeBorder(Theme.dim.opacity(0.35), lineWidth: 1))
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .onTapGesture(perform: action)
            .accessibilityElement()
            .accessibilityLabel("Archived threads")
            .accessibilityAddTraits(.isButton)
    }
}

private struct ThreadAddChip: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Text("+")
            .font(Theme.mono(13))
            .foregroundStyle(Theme.accent)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .frame(minHeight: max(Theme.scaled(24), Theme.minTarget))
            .background(ChamferedRect(cut: 5).fill(Theme.accent.opacity(hovering ? 0.18 : 0.06)))
            .overlay(ChamferedRect(cut: 5).strokeBorder(Theme.accent.opacity(0.4), lineWidth: 1))
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .onTapGesture(perform: action)
            .accessibilityElement()
            .accessibilityLabel("New thread")
            .accessibilityAddTraits(.isButton)
    }
}

/// The sub-agents the thread on screen has spawned: running ones pulse,
/// finished ones show how they ended.
struct SubAgentStrip: View {
    let subagents: [SessionSubAgent]
    /// The sub-agent whose transcript is open, if any.
    var openID: String?
    let onOpen: (SessionSubAgent) -> Void
    /// Takes the sub-agent off the list (stopping it first if it runs).
    var onClose: ((SessionSubAgent) -> Void)?

    private func color(_ status: String) -> Color {
        switch status {
        case "running": return Theme.info
        case "completed": return Theme.ok
        case "failed": return Theme.crit
        default: return Theme.dim // canceled
        }
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                HUDLabel(text: "Sub-agents", color: Theme.faint, size: 8).fixedSize()
                ForEach(subagents.prefix(8)) { agent in
                    HStack(spacing: 0) {
                        StatusPill(
                            label: agent.isRunning ? agent.name : "\(agent.name) \u{00B7} \(agent.status)",
                            color: color(agent.status), pulsing: agent.isRunning)
                            .overlay(ChamferedRect(cut: 5).strokeBorder(Theme.accent.opacity(openID == agent.id ? 0.9 : 0), lineWidth: 1))
                            .help(agent.task ?? agent.name)
                            .contentShape(Rectangle())
                            .onTapGesture { onOpen(agent) }
                            .accessibilityAddTraits(.isButton)
                            .accessibilityHint("Opens this sub-agent's transcript")
                        if let onClose {
                            SubAgentCloseMark(running: agent.isRunning, name: agent.name) { onClose(agent) }
                        }
                    }
                }
            }
        }
        .frame(height: Theme.scaled(24))
    }
}

/// The x beside a sub-agent: closes it, as the x on a thread chip closes a
/// thread. A running sub-agent is stopped first.
private struct SubAgentCloseMark: View {
    let running: Bool
    let name: String
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Text("\u{00D7}")
            .font(Theme.mono(12))
            .foregroundStyle(hovering ? Theme.warn : Theme.faint)
            .padding(.horizontal, 5)
            .frame(minWidth: Theme.minTarget > 30 ? Theme.minTarget : 18, maxHeight: .infinity)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .onTapGesture(perform: action)
            .help(running ? "Stop \(name) and take it off the list" : "Take \(name) off the list")
            .accessibilityElement()
            .accessibilityLabel(running ? "Stop and close sub-agent \(name)" : "Close sub-agent \(name)")
            .accessibilityAddTraits(.isButton)
    }
}

/// A sub-agent's own conversation, shown in place of the thread's while
/// it is open: what it was asked, what it has answered, and controls to
/// stop it, fetch it again or go back.
struct SubAgentPanel<Rows: View>: View {
    let transcript: SubAgentTranscript
    let onStop: () -> Void
    let onRefresh: () -> Void
    let onClose: () -> Void
    @ViewBuilder var rows: () -> Rows

    private var statusColor: Color {
        switch transcript.agent.status {
        case "running": return Theme.info
        case "completed": return Theme.ok
        case "failed": return Theme.crit
        default: return Theme.dim
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { title; Spacer(minLength: 4); controls }
                VStack(alignment: .leading, spacing: 6) { title; controls }
            }
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    if transcript.items.isEmpty {
                        HUDLabel(
                            text: transcript.loading ? "Fetching the transcript" : "Nothing stored yet",
                            color: Theme.faint)
                    }
                    rows()
                    if transcript.agent.isRunning {
                        // A sub-agent's answer is stored when it finishes.
                        Text("Still working. Its answer appears here when it finishes.")
                            .font(Theme.body(11))
                            .foregroundStyle(Theme.faint)
                    }
                }
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .defaultScrollAnchor(.bottom)
        }
        .padding(8)
        .background(ChamferedRect(cut: 8).fill(Theme.void.opacity(0.35)))
        .overlay(ChamferedRect(cut: 8).strokeBorder(statusColor.opacity(0.45), lineWidth: 1))
    }

    private var title: some View {
        HStack(spacing: 8) {
            StatusPill(label: transcript.agent.status, color: statusColor, pulsing: transcript.agent.isRunning)
            Text(transcript.agent.name)
                .font(Theme.label(11))
                .foregroundStyle(Theme.text)
                .lineLimit(1)
        }
    }

    private var controls: some View {
        HStack(spacing: 6) {
            if transcript.agent.isRunning {
                BarChip(title: "Stop", tint: Theme.crit, accessibilityName: "Stop this sub-agent", action: onStop)
            }
            BarChip(title: "Refresh", accessibilityName: "Fetch the transcript again", action: onRefresh)
            BarChip(title: "Back", accessibilityName: "Back to the conversation", action: onClose)
        }
    }
}
