import AegisCore
import AegisDesign
import AegisScene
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
            Text(title.capitals)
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
        .frame(minHeight: max(Theme.scaled(24), Theme.pillTarget))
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
    /// Chips before "/": on a phone, the household space and the canvas.
    var extras: AnyView?

    private var meterTint: Color {
        switch status.contextPressure {
        case 2: return Theme.crit
        case 1: return Theme.warn
        default: return Theme.accent
        }
    }

    private enum Detail { case full, numbers, none }

    var body: some View {
        let _ = HangTrail.shared.drawn("SessionBar")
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
                if let extras { extras }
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

/// Follows a touch on a chip: resting, held, dragged while held, let go.
/// A scroll of the row that starts on the chip is never a hold.
private struct ChipHoldGesture: ViewModifier {
    /// The bar's coordinate space.
    let space: String
    let changed: (_ before: ChipPress, _ now: ChipPress) -> Void

    #if os(macOS)
    /// Back to idle by itself when the press ends.
    @GestureState private var press = ChipPress.idle

    // The pointer does not scroll the row by dragging, so a long press
    // followed by a drag takes nothing from it.
    func body(content: Content) -> some View {
        content
            .gesture(
                LongPressGesture(minimumDuration: PressSpark.holdDuration)
                    .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named(space)))
                    .updating($press) { value, state, _ in
                        switch value {
                        case .first(true): state = .pressing
                        case .second(true, let drag): state = .held(drag?.translation.width ?? 0)
                        default: break
                        }
                    })
            .onChange(of: press) { before, now in changed(before, now) }
    }
    #else
    @State private var press = ChipPress.idle

    private func set(_ now: ChipPress) {
        let before = press
        guard before != now else { return }
        press = now
        changed(before, now)
    }

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content
                // Only to know a finger is down before the hold takes: it
                // never fires (the recognizer below is sooner).
                .onLongPressGesture(minimumDuration: PressSpark.holdDuration + 1) {
                } onPressingChanged: { pressing in
                    if pressing {
                        if press == .idle { set(.pressing) }
                    } else if press == .pressing {
                        set(.idle)
                    }
                }
                // UIKit's long press: a drag in SwiftUI, even after a
                // long press, takes the touches that scroll the row.
                .gesture(HoldDragRecognizer { set($0) })
        } else {
            // Before iOS 18 a hold opens the menu and there is no drag.
            content
                .onLongPressGesture(minimumDuration: PressSpark.holdDuration) {
                    set(.held(0))
                    set(.idle)
                } onPressingChanged: { pressing in
                    if pressing {
                        if press == .idle { set(.pressing) }
                    } else if press == .pressing {
                        set(.idle)
                    }
                }
        }
    }
    #endif
}

#if os(iOS)
/// A long press that then follows the finger sideways. Once it has begun
/// the row's own scrolling cannot start; a scroll that starts first makes
/// it fail.
@available(iOS 18.0, *)
private struct HoldDragRecognizer: UIGestureRecognizerRepresentable {
    let changed: (ChipPress) -> Void

    final class Coordinator {
        var start: CGFloat = 0
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let recognizer = UILongPressGestureRecognizer()
        recognizer.minimumPressDuration = PressSpark.holdDuration
        return recognizer
    }

    func handleUIGestureRecognizerAction(_ recognizer: UILongPressGestureRecognizer, context: Context) {
        // In the window: the chip itself moves as it is dragged.
        let x = recognizer.location(in: nil).x
        switch recognizer.state {
        case .began:
            context.coordinator.start = x
            changed(.held(0))
        case .changed:
            changed(.held(x - context.coordinator.start))
        case .ended, .cancelled, .failed:
            changed(.idle)
        default:
            break
        }
    }
}
#endif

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
    /// The hold took: the chip is picked up.
    case fired
    /// The held chip was dragged this far along the row.
    case dragged(CGFloat)
    /// The held chip was let go.
    case released
    /// The touch ended before it became a hold.
    case ended
}

/// What a touch on a chip has come to.
private enum ChipPress: Equatable {
    case idle
    case pressing
    /// Held, and dragged this far along the row since.
    case held(CGFloat)
}

/// The open threads, above the conversation: one chip each, the one on
/// screen lit. A pulsing dot means the thread is working, a solid one that
/// it has an answer you have not seen. A chip whose edge is lit in the
/// warning color waits on you (an approval, or a reply that asks), and
/// comes into view when it starts to. With more threads than fit, the
/// chips show numbers instead of titles, from the right, one at a time
/// as the row narrows.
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
    /// The chip being dragged to a new place, the row's order while it is
    /// (the list's own order changes when it is let go), and how much of
    /// the drag the places it has already moved account for.
    @State private var draggedID: String?
    @State private var dragOrder: [String]?
    @State private var dragConsumed: CGFloat = 0
    @State private var dragOffset: CGFloat = 0
    /// Each chip's width, to know when a dragged one has passed it.
    @State private var widths: [String: CGFloat] = [:]
    /// The width the row of chips is seen in, once it has been laid out.
    @State private var rowWidth: CGFloat?

    private static let space = "thread-bar"
    private static let spacing: CGFloat = 6

    /// The threads in the order shown: the drag's while there is one.
    private var shown: [ThreadInfo] {
        guard let dragOrder else { return threads }
        let byID = Dictionary(threads.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let ordered = dragOrder.compactMap { byID[$0] }
        return ordered.count == threads.count ? ordered : threads
    }

    /// The threads that wait on the user, in the row's order.
    private var waiting: [String] { threads.filter(\.needsAttention).map(\.id) }

    /// Titles while they fit, then numbers from the right as the row
    /// narrows, one chip at a time (see `CollapsingChipRow`), given the
    /// width the row is seen in: inside its scroll view it is offered any
    /// width. Wider than that even as numbers, it scrolls.
    private var collapsingRow: some View {
        CollapsingChipRow(spacing: Self.spacing, width: rowWidth) { chips() }
            // Room for the glow of a chip that waits on the user.
            .padding(.vertical, 1)
    }

    private func chips() -> some View {
        ForEach(Array(shown.enumerated()), id: \.element.id) { index, thread in
            let lifted = thread.id == draggedID && dragOrder != nil
            ViewThatFits(in: .horizontal) {
                chip(thread, at: index, compact: false).fixedSize(horizontal: true, vertical: false)
                chip(thread, at: index, compact: true).fixedSize(horizontal: true, vertical: false)
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { Measure.set(&widths[thread.id], to: $0, site: "thread chip width", id: thread.id) }
            // The dragged chip follows the finger; the others slide out
            // of its way.
            .offset(x: lifted ? dragOffset : 0)
            .zIndex(lifted ? 1 : 0)
            .animation(lifted || reduceMotion ? nil : .easeInOut(duration: 0.18), value: dragOrder)
            .id(thread.id)
        }
    }

    private func chip(_ thread: ThreadInfo, at index: Int, compact: Bool) -> some View {
        ThreadChip(
            thread: thread, active: thread.id == active, number: index + 1, compact: compact,
            items: ThreadMenu.items(for: thread, in: shown, synced: actions?.synced, at: index),
            space: Self.space, actions: actions,
            onSelect: { onSelect(thread.id) }, onClose: { onClose(thread.id) },
            onHold: { hold($0, thread: thread.id) })
            .chipSizeProbe()
    }

    var body: some View {
        let _ = HangTrail.shared.drawn("ThreadBar")
        HStack(spacing: 6) {
            ScrollViewReader { proxy in
                // Titles on every chip while they fit. When they do not,
                // numbers, as the home pages do, with the title of the
                // thread on screen, one chip at a time from the right.
                // Past that the row scrolls.
                // One row, always in a scroll view that scrolls only when
                // the row is wider than it. Not a `ViewThatFits` of a row
                // and a scrolling row: that measured every chip along
                // both, again for each pass of the stacks around the bar,
                // and a freeze on the Mac (0.29.0) had the main thread
                // there.
                ScrollView(.horizontal, showsIndicators: false) { collapsingRow }
                    .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                    // A picked-up chip moves along the row; the row stays
                    // put.
                    .scrollDisabled(draggedID != nil)
                    // The width the row is seen in. The scroll view takes
                    // the width it is offered whatever the row's, so this
                    // does not feed back into itself.
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                        Measure.set(&rowWidth, to: width, site: "thread bar width")
                    }
                // The + button stays at the far end.
                .frame(maxWidth: .infinity, alignment: .leading)
                // The chip of the thread on screen is always whole: the
                // row scrolls just far enough to bring it out from under
                // the edge beside the + button, and stays put otherwise.
                .onAppear {
                    reveal(proxy, animated: false)
                    // Once more when the row has been laid out.
                    DispatchQueue.main.async {
                        reveal(proxy, animated: false)
                        // A thread already waiting when the bar comes up
                        // is brought into view as one that starts to is.
                        if let id = waiting.first { scroll(proxy, to: id, animated: false) }
                    }
                }
                .onChange(of: active) { reveal(proxy, animated: true) }
                // A new thread's chip can arrive after it became active,
                // and a title that grows can push the chip out again.
                .onChange(of: threads.map { "\($0.id)\u{0}\($0.title)" }) { reveal(proxy, animated: true) }
                // A thread that starts waiting on the user comes into
                // view, wherever the row was. Not under a held chip.
                .onChange(of: waiting) { before, now in
                    guard draggedID == nil, let id = ThreadInfo.newlyWaiting(before: before, now: now) else { return }
                    scroll(proxy, to: id, animated: true)
                }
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
        scroll(proxy, to: active, animated: animated)
    }

    private func scroll(_ proxy: ScrollViewProxy, to id: String, animated: Bool) {
        // No anchor: the least movement that shows the whole chip.
        if animated, !reduceMotion {
            withAnimation(.easeInOut(duration: 0.3)) { proxy.scrollTo(id) }
        } else {
            proxy.scrollTo(id)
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
            draggedID = thread
        case .dragged(let distance):
            drag(thread, by: distance)
        case .released:
            endSpark()
            // Dragged, the chip stays where it was put; let go where it
            // was held, its menu opens.
            if !drop(thread) { actions?.openMenu(thread) }
        case .ended:
            endSpark()
        }
    }

    /// How far a held chip is dragged before it leaves its place.
    private static let slop: CGFloat = 8

    /// The held chip was dragged `distance` along the row: it follows, and
    /// takes the place of each chip whose middle it passes. Only as far as
    /// the menu's Move Left and Move Right would take it.
    private func drag(_ id: String, by distance: CGFloat) {
        if dragOrder == nil {
            guard abs(distance) > Self.slop, let index = threads.firstIndex(where: { $0.id == id }),
                  ThreadMenu.canMove(threads, index, by: -1) || ThreadMenu.canMove(threads, index, by: 1)
            else { return }
            dragOrder = threads.map(\.id)
            dragConsumed = 0
        }
        guard var order = dragOrder else { return }
        // A place is given up at half the neighbor's width plus half the
        // gap, the same going back, so one position never satisfies both.
        // No more steps than there are chips, whatever the widths.
        for _ in order {
            guard let at = order.firstIndex(of: id) else { break }
            let rest = distance - dragConsumed
            let list = shownOrder(order)
            if rest > 0, ThreadMenu.canMove(list, at, by: 1), let width = widths[order[at + 1]], rest > (width + Self.spacing) / 2 {
                order.swapAt(at, at + 1)
                dragConsumed += width + Self.spacing
            } else if rest < 0, ThreadMenu.canMove(list, at, by: -1), let width = widths[order[at - 1]], -rest > (width + Self.spacing) / 2 {
                order.swapAt(at, at - 1)
                dragConsumed -= width + Self.spacing
            } else {
                break
            }
        }
        if order != dragOrder {
            dragOrder = order
            Haptics.tick()
        }
        dragOffset = distance - dragConsumed
    }

    private func shownOrder(_ order: [String]) -> [ThreadInfo] {
        let byID = Dictionary(threads.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return order.compactMap { byID[$0] }
    }

    /// The held chip was let go. False when it had not been dragged.
    private func drop(_ id: String) -> Bool {
        defer {
            draggedID = nil
            dragOrder = nil
            dragOffset = 0
            dragConsumed = 0
        }
        guard let order = dragOrder else { return false }
        if let from = threads.firstIndex(where: { $0.id == id }), let to = order.firstIndex(of: id), from != to {
            actions?.move(id, to - from)
        }
        return true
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
    /// The thread's place in the row, from 1.
    let number: Int
    /// The row has no room for titles: the number, and the title only of
    /// the thread on screen.
    let compact: Bool
    /// What the chip's menu offers; empty, there is no menu to hold for.
    let items: [ThreadMenu.Item]
    /// The bar's coordinate space, where the embers are drawn.
    let space: String
    let actions: ThreadChipActions?
    let onSelect: () -> Void
    let onClose: () -> Void
    let onHold: (ChipHold) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
        if thread.needsAttention { return Theme.warn }
        // Waiting for the model: a still, dim dot.
        if thread.waiting != nil { return Theme.dim }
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
        let _ = HangTrail.shared.drawn("ThreadChip")
        // In steps: one long chain is too much for the type checker.
        let closeName = synced ? "Archive" : "Close"
        let keepName = thread.keep ? "Let it expire" : "Keep forever"
        return chip
            .accessibilityElement(children: .contain)
            .accessibilityLabel(label)
            .accessibilityAddTraits(active ? [.isButton, .isSelected] : .isButton)
            // A tap gesture is not a press to VoiceOver or to anything
            // else that drives the app by its accessibility: the press is
            // said here.
            .accessibilityAction { onSelect() }
            .accessibilityAction(named: Text("Rename")) { if has(.rename) { perform(.rename) } }
            .accessibilityAction(named: Text("Move left")) { if has(.moveLeft) { perform(.moveLeft) } }
            .accessibilityAction(named: Text("Move right")) { if has(.moveRight) { perform(.moveRight) } }
            .accessibilityAction(named: Text(closeName)) { if !thread.isMain { onClose() } }
            .accessibilityAction(named: Text(keepName)) { if has(.keep) { perform(.keep) } }
    }

    private var chip: some View {
        let tint = active ? Theme.accent : Theme.dim
        let waits = thread.needsAttention
        return HStack(spacing: 6) {
            if compact {
                // As a home page's number: filled for the one on screen,
                // and in the warning color for one that waits.
                Text("\(number)")
                    .font(Theme.mono(11))
                    .monospacedDigit()
                    .foregroundStyle(active ? Theme.void : (waits ? Theme.warn : Theme.dim))
                    .frame(minWidth: Theme.scaled(18))
                    .padding(.vertical, 2)
                    .background(ChamferedRect(cut: 4).fill(
                        active ? Theme.accent : (waits ? Theme.warn.opacity(0.18) : Theme.accent.opacity(0.06))))
            }
            if let marker {
                let dot = Circle().fill(marker).frame(width: 6, height: 6)
                    .shadow(color: marker.opacity(0.8), radius: 3)
                if thread.busy, thread.waiting == nil { Breathing(period: .pi / 2, size: CGSize(width: 6, height: 6)) { dot } } else { dot }
            }
            if !compact || active {
                Text(thread.title)
                    .font(Theme.label(10))
                    .tracking(0.6)
                    .foregroundStyle(active ? Theme.text : Theme.dim)
                    .lineLimit(1)
                    .frame(maxWidth: Theme.scaled(150))
                    .fixedSize()
            }
            if thread.localOnly, !compact || active {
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
                    .accessibilityAction { onClose() }
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .frame(minHeight: max(Theme.scaled(24), Theme.pillTarget))
        // Held, the chip lights up as a touched button does.
        .background(ChamferedRect(cut: 5).fill(tint.opacity(holding ? 0.4 : (active ? 0.16 : (hovering ? 0.1 : 0.04)))))
        .overlay(ChamferedRect(cut: 5).strokeBorder(tint.opacity(holding || active ? 0.8 : 0.3), lineWidth: 1))
        // Waiting on the user: the edge lit in the warning color, slowly
        // breathing (steady with Reduce Motion).
        .overlay {
            if waits {
                // The light at its brightest, faded down and back as a
                // whole (see Breathing).
                Breathing(active: !reduceMotion, low: 0.55, period: 2 * .pi / 3, fills: true) {
                    ZStack {
                        // The light also falls inward: the row's scroll view
                        // cuts off most of what falls outside the chip.
                        ChamferedRect(cut: 5)
                            .strokeBorder(Theme.warn.opacity(0.7), lineWidth: 6)
                            .blur(radius: 4)
                            .clipShape(ChamferedRect(cut: 5))
                        ChamferedRect(cut: 5)
                            .strokeBorder(Theme.warn, lineWidth: 1.5)
                            .shadow(color: Theme.warn, radius: 6)
                    }
                }
                .allowsHitTesting(false)
            }
        }
        .shadow(color: Theme.accent.opacity(holding ? 0.6 : 0), radius: 10)
        .animation(.pressGlow(holding), value: holding)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        // Where a pointer can rest, a numbered chip says which thread.
        .help(compact && !active ? thread.title : "")
        .onGeometryChange(for: CGPoint.self) { geometry in
            let frame = geometry.frame(in: .named(space))
            return CGPoint(x: frame.midX, y: frame.midY)
        } action: { Measure.set(&middle, to: $0, site: "thread chip middle") }
        .onTapGesture {
            onHold(.tapped(middle))
            onSelect()
        }
        // Holding picks the chip up: let go, its menu opens; dragged, it
        // moves along the row.
        .modifier(ChipHoldGesture(space: space) { before, now in pressChanged(from: before, to: now) })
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

    private func pressChanged(from before: ChipPress, to now: ChipPress) {
        guard !items.isEmpty else { return }
        switch now {
        case .pressing:
            // Nothing shows until the finger has stayed put: a scroll
            // that starts on a chip lights nothing up.
            let touched = Date()
            settling?.cancel()
            settling = Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(Self.settle * 1_000_000_000))
                guard !Task.isCancelled else { return }
                holding = true
                onHold(.began(middle, since: touched))
            }
        case .held(let distance):
            if case .held = before {
                onHold(.dragged(distance))
            } else {
                settling?.cancel()
                settling = nil
                holding = true
                onHold(.fired)
            }
        case .idle:
            settling?.cancel()
            settling = nil
            holding = false
            if case .held = before { onHold(.released) } else { onHold(.ended) }
        }
    }

    private var label: String {
        var parts = ["Thread \(thread.title)"]
        if thread.needsAttention { parts.append("waiting for you") }
        if let waiting = thread.waiting { parts.append(waiting) } else if thread.busy { parts.append("working") }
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
            .frame(minHeight: max(Theme.scaled(24), Theme.pillTarget))
            .background(ChamferedRect(cut: 5).fill(Theme.dim.opacity(hovering ? 0.14 : 0.04)))
            .overlay(ChamferedRect(cut: 5).strokeBorder(Theme.dim.opacity(0.35), lineWidth: 1))
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .onTapGesture(perform: action)
            .accessibilityElement()
            .accessibilityLabel("Archived threads")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { action() }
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
            .frame(minHeight: max(Theme.scaled(24), Theme.pillTarget))
            .background(ChamferedRect(cut: 5).fill(Theme.accent.opacity(hovering ? 0.18 : 0.06)))
            .overlay(ChamferedRect(cut: 5).strokeBorder(Theme.accent.opacity(0.4), lineWidth: 1))
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .onTapGesture(perform: action)
            .accessibilityElement()
            .accessibilityLabel("New thread")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { action() }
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
                            label: agent.isRunning
                                ? [agent.name, agent.run?.taskCount].compactMap { $0 }.joined(separator: " \u{00B7} ")
                                : "\(agent.name) \u{00B7} \(agent.status)",
                            color: color(agent.status), pulsing: agent.isRunning)
                            .overlay(ChamferedRect(cut: 5).strokeBorder(Theme.accent.opacity(openID == agent.id ? 0.9 : 0), lineWidth: 1))
                            .help(agent.task ?? agent.name)
                            .contentShape(Rectangle())
                            .onTapGesture { onOpen(agent) }
                            .accessibilityAddTraits(.isButton)
                            .accessibilityAction { onOpen(agent) }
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
            .accessibilityAction { action() }
    }
}

/// A sub-agent's own conversation, shown in place of the thread's while
/// it is open: what it was asked, what it has answered, and controls to
/// stop it, fetch it again or go back.
struct SubAgentPanel<Rows: View>: View {
    let transcript: SubAgentTranscript
    let onStop: () -> Void
    /// Sends the running sub-agent a message; false when it was not sent.
    var onTell: ((String) -> Bool)?
    let onRefresh: () -> Void
    let onClose: () -> Void
    @ViewBuilder var rows: () -> Rows

    @State private var message = ""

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
            if let run = transcript.agent.run, run.worthShowing {
                RunStrip(run: run, running: transcript.agent.isRunning, startsOpen: true)
            }
            if transcript.agent.isRunning, let onTell {
                HStack(spacing: 8) {
                    TextField("Message \(transcript.agent.name)", text: $message, prompt: Text("Message \(transcript.agent.name)").foregroundStyle(Theme.faint))
                        .textFieldStyle(.plain)
                        .font(Theme.body(13))
                        .foregroundStyle(Theme.text)
                        .tint(Theme.accent)
                        .padding(.horizontal, 10)
                        .frame(minHeight: max(32, Theme.minTarget))
                        .background(ChamferedRect(cut: 6).fill(Theme.void.opacity(0.65)))
                        .overlay(ChamferedRect(cut: 6).strokeBorder(Theme.line, lineWidth: 1))
                        .onSubmit { tell(onTell) }
                    BarChip(title: "Send", accessibilityName: "Send to this sub-agent") { tell(onTell) }
                }
            }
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

    private func tell(_ send: (String) -> Bool) {
        if send(message) { message = "" }
    }
}
