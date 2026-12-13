import AegisCore
import SwiftUI

// A `list` node: rows like a mail list. Swipe a row sideways for its
// actions (a short swipe shows the buttons, a long one runs the first);
// hold a row for everything about it. On the Mac the same actions are in
// the row's right-click menu and appear as buttons under the pointer, a
// click opens the details, and two fingers on a trackpad swipe the row.
//
// A list longer than `max_rows` (unless the node says: 6, or 4 on a screen
// as narrow as a phone's) keeps the height
// of that many rows and scrolls the rest in its own box, faded at an edge
// that has more beyond it. A node with a `height` is sized and scrolled by
// the layout instead, like any other.
//
// On the owner's home tiles, against a gateway that takes row actions, an
// action is sent to the gateway (`sceneListLive`): the row changes at once,
// the gateway's answer is what is shown from then on, the last action can
// be undone while the gateway still holds it, and a row whose action failed
// says so and offers it again. Offline a swipe springs back and nothing is
// sent. In the demo the actions run on this device only (ListLocalState).
// Anywhere else a list is read-only: no swipe, buttons or menu, and a hold
// or a click still opens the details.

struct ListNodeView: View {
    let node: SceneNode

    /// The width of one swipe button, before the text-size setting.
    static let buttonWidth: CGFloat = 68
    /// How long the last action can be taken back.
    static let undoSeconds: Double = 5

    @Environment(\.sceneActionsEnabled) private var sceneEnabled
    @Environment(\.sceneListActions) private var listActions
    @Environment(\.sceneListLive) private var liveContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif

    /// The gateway's side of this list, when its actions go there: the
    /// node needs an id for a row to be named by.
    private var live: SceneListLive? { nodeID == nil ? nil : liveContext }
    private var nodeID: String? { node.raw["id"]?.stringValue }

    /// Whether the rows' actions are offered at all.
    private var enabled: Bool { sceneEnabled && (listActions || live != nil) }

    /// How the gateway says each row stands, with what this device has
    /// sent since on top. Empty without a gateway.
    private var states: [String: ListItemState] {
        guard let live, let nodeID else { return [:] }
        return live.states(nodeID)
    }

    private func visible(_ spec: ListSpec) -> [ListItem] {
        live == nil ? local.visible(spec.items) : ListItemState.visible(spec.items, states: states)
    }

    /// The label of the action a row waits on.
    private func pending(_ item: ListItem, spec: ListSpec) -> String? {
        guard live != nil else { return local.pending[item.id] }
        guard let id = states[item.id]?.pending else { return nil }
        return spec.actions.first { $0.id == id }?.label ?? id
    }

    /// The height of these rows together, once each has been measured.
    private func measured(_ rows: [ListItem]) -> CGFloat? {
        var total: CGFloat = 0
        for row in rows {
            guard let height = heights[row.id], height > 0 else { return nil }
            total += height
        }
        return rows.isEmpty ? nil : total
    }

    /// The action that failed on a row, as the row offers it now.
    private func failed(_ item: ListItem, spec: ListSpec) -> ListAction? {
        guard live != nil, let id = states[item.id]?.failed else { return nil }
        return spec.actions.first { $0.id == id }?.resolved(for: item)
    }

    /// What a finished action left on a row: the action as the row names
    /// it, with what the agent said it did.
    private func done(_ item: ListItem, spec: ListSpec) -> String? {
        guard live != nil, let state = states[item.id], let id = state.done else { return nil }
        let label = spec.actions.first { $0.id == id }?.label ?? id
        return ListItemState.outcome(label: label, note: state.note)
    }

    /// A screen as narrow as a phone's.
    private var narrow: Bool {
        #if os(iOS)
        sizeClass == .compact
        #else
        false
        #endif
    }

    @State private var local = ListLocalState()
    /// The row whose buttons are showing. One at a time.
    @State private var open: OpenRow?
    /// The row under a finger (or the pointer, or two fingers on a trackpad).
    @State private var drag: ActiveDrag?
    /// The row whose details are up.
    @State private var detail: String?
    @State private var width: CGFloat = 0
    /// How tall each row is drawn, for the height of a box of `max_rows`.
    @State private var heights: [String: CGFloat] = [:]
    @State private var undoTimer: Task<Void, Never>?
    /// The action waiting for a yes, and the row it is for.
    @State private var asking: ListConfirmation?
    /// An action picked in the details sheet that needs a yes: it is asked
    /// once the sheet is gone, since two sheets cannot be up at once.
    @State private var askAfterDetail: ListConfirmation?
    #if os(macOS)
    @State private var trackpad = ListTrackpad()
    #endif

    private struct OpenRow: Equatable {
        var id: String
        var edge: ListEdge
    }

    private struct ActiveDrag: Equatable {
        var id: String
        /// Where the row was when the drag began.
        var start: Double
        var offset: Double
        /// Past the point where letting go runs the first action.
        var full: Bool
    }

    var body: some View {
        let spec = ListSpec(node)
        let rows = visible(spec)
        VStack(alignment: .leading, spacing: 0) {
            if rows.isEmpty {
                Text(spec.empty ?? "Nothing here.")
                    .font(Theme.body(12))
                    .foregroundStyle(Theme.faint)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                    .transition(.opacity)
            }
            // A node with its own `height` is boxed and scrolled by the
            // layout; a second box inside that one would be one too many.
            let fixed = node.number("height") != nil
            let box = !fixed
                ? ListSpec.boxHeight(rowHeights: rows.map { Double(heights[$0.id] ?? 0) }, maxRows: spec.rowLimit(narrow: narrow))
                : nil
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, item in
                        row(item, spec: spec, last: index == rows.count - 1)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { heights[item.id] = $0 }
                            .transition(.opacity)
                    }
                }
            }
            // With every row on show there is nothing to scroll, and a drag
            // goes straight to the page.
            .scrollDisabled(box == nil)
            // Unboxed, the list is as tall as its rows measure, and that
            // sum is given outright once it is known. Left to the scroll
            // view's own ideal height, a tile was seen a few points short
            // after a line about an action appeared under a row, with its
            // last row cut at the border.
            .frame(height: box.map { CGFloat($0) } ?? (fixed ? nil : measured(rows)))
            .fixedSize(horizontal: false, vertical: box == nil && (fixed || measured(rows) == nil))
            .modifier(ListEdgeFade(active: box != nil))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // The Undo strip lies over the bottom of the list's own box: the
        // list is as tall with it as without, so nothing below moves when
        // it comes or goes and a tap aimed there never lands elsewhere.
        .overlay(alignment: .bottom) {
            if let live, let nodeID {
                if let sent = live.undoable(nodeID) {
                    bar(action: sent.action, text: "\(sent.action.label): \(sent.itemTitle)", button: "Undo") {
                        live.undo(sent.opID)
                    }
                } else if let notice = live.notice(nodeID) {
                    bar(action: nil, text: notice, button: nil) {}
                }
            } else if let undo = local.undo {
                bar(action: undo.action, text: "\(undo.action.label): \(undo.itemTitle)", button: "Undo") {
                    undoTimer?.cancel()
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) { local.undoLast() }
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        // What the gateway sends is the truth: drop what was done here.
        .onChange(of: node.raw["items"]) { _, _ in
            undoTimer?.cancel()
            local = ListLocalState()
            open = nil
            drag = nil
        }
        .sheet(item: Binding(
            get: { rows.first { $0.id == detail } },
            set: { if $0 == nil { detail = nil } }),
            onDismiss: {
                asking = askAfterDetail
                askAfterDetail = nil
            }
        ) { item in
            ListDetailSheet(
                item: item, pending: pending(item, spec: spec), done: done(item, spec: spec),
                failed: failed(item, spec: spec).map { ($0, states[item.id]?.reason) },
                actions: enabled ? spec.allActions(for: item) : []
            ) { action in
                detail = nil
                if let question = action.confirmation(for: item), enabled {
                    askAfterDetail = question
                } else {
                    run(action, on: item)
                }
            } close: {
                detail = nil
            }
        }
        .confirmationDialog(
            asking?.title ?? "",
            isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }),
            titleVisibility: .visible,
            presenting: asking
        ) { question in
            Button(question.button, role: question.destructive ? .destructive : nil) {
                asking = nil
                if let item = rows.first(where: { $0.id == question.itemID }) {
                    send(question.action, on: item)
                }
            }
            Button("Cancel", role: .cancel) { asking = nil }
        } message: { question in
            Text(verbatim: question.subject)
        }
        #if os(macOS)
        .onAppear { bindTrackpad() }
        .onChange(of: node) { _, _ in bindTrackpad() }
        .onDisappear { trackpad.remove() }
        #endif
    }

    // MARK: Rows

    private func metrics(_ item: ListItem, spec: ListSpec) -> ListSwipe {
        let leading = enabled ? spec.actions(for: item, edge: .leading).count : 0
        let trailing = enabled ? spec.actions(for: item, edge: .trailing).count : 0
        let button = ListSwipe.buttonWidth(
            preferred: Double(Theme.scaled(Self.buttonWidth)), rowWidth: Double(width), count: max(leading, trailing))
        return ListSwipe(width: Double(width), button: button, leadingCount: leading, trailingCount: trailing)
    }

    /// Where a row sits when nothing is dragging it.
    private func rest(_ item: ListItem, spec: ListSpec) -> Double {
        guard let open, open.id == item.id else { return 0 }
        return metrics(item, spec: spec).restOffset(.open(open.edge))
    }

    private func row(_ item: ListItem, spec: ListSpec, last: Bool) -> some View {
        let dragging = drag?.id == item.id ? drag : nil
        let all = enabled ? spec.allActions(for: item) : []
        let failed = failed(item, spec: spec)
        let done = failed == nil ? done(item, spec: spec) : nil
        return VStack(alignment: .leading, spacing: 0) {
          ListRowView(
            item: item,
            leading: enabled ? spec.actions(for: item, edge: .leading) : [],
            trailing: enabled ? spec.actions(for: item, edge: .trailing) : [],
            all: all,
            pending: pending(item, spec: spec),
            done: done,
            offset: CGFloat(dragging?.offset ?? rest(item, spec: spec)),
            full: dragging?.full ?? false,
            buttonWidth: CGFloat(metrics(item, spec: spec).button),
            showsDivider: !last && failed == nil && done == nil,
            claims: { dx, dy in
                detail == nil && metrics(item, spec: spec).claims(dx: Double(dx), dy: Double(dy), start: rest(item, spec: spec))
            },
            onDrag: { dragChanged(item, spec: spec, translation: Double($0)) },
            onDrop: { dragEnded(item, spec: spec, translation: Double($0), velocity: Double($1)) },
            onTap: {
                if open != nil {
                    withAnimation(settleAnimation) { open = nil }
                } else {
                    #if os(macOS)
                    detail = item.id
                    #endif
                }
            },
            onHold: {
                Haptics.thump()
                withAnimation(settleAnimation) { open = nil }
                detail = item.id
            },
            onHover: { over in
                #if os(macOS)
                if over { trackpad.hovered = item.id } else if trackpad.hovered == item.id { trackpad.hovered = nil }
                #endif
            },
            run: { run($0, on: item) },
            showDetail: { detail = item.id })
          if let failed {
              failedBar(failed, reason: states[item.id]?.reason, on: item, divider: !last)
          } else if let done {
              doneBar(done, divider: !last)
          }
        }
    }

    /// Under a row whose action did not go through: what failed, why, and
    /// the same action again.
    private func failedBar(_ action: ListAction, reason: String?, on item: ListItem, divider: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: Theme.scaled(10), weight: .semibold))
                .foregroundStyle(Theme.crit)
                .accessibilityHidden(true)
            Text(verbatim: "\(action.label): \(reason ?? "It did not go through")")
                .font(Theme.body(11))
                .foregroundStyle(Theme.crit)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 6)
            if reason == ListOutbox.needsApprovalReason, let ask = live?.askApproval, let nodeID {
                // Trying again would only be refused again.
                HUDButton(title: "Ask to approve", tint: Theme.crit) { ask(nodeID, item, action) }
                    .fixedSize()
            } else {
                HUDButton(title: "Retry", tint: Theme.crit) { run(action, on: item) }
                    .fixedSize()
            }
        }
        .padding(.leading, 16)
        .padding(.bottom, 6)
        .overlay(alignment: .bottom) {
            if divider { Rectangle().fill(Theme.line.opacity(0.7)).frame(height: 1).padding(.leading, 16) }
        }
        .transition(.opacity)
        .accessibilityElement(children: .contain)
    }

    /// Under a row whose action was carried out elsewhere: what was done.
    private func doneBar(_ text: String, divider: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: Theme.scaled(10), weight: .semibold))
                .foregroundStyle(Theme.ok)
                .accessibilityHidden(true)
            Text(verbatim: text)
                .font(Theme.body(11))
                .foregroundStyle(Theme.dim)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 6)
        }
        .padding(.leading, 16)
        .padding(.bottom, 6)
        .overlay(alignment: .bottom) {
            if divider { Rectangle().fill(Theme.line.opacity(0.7)).frame(height: 1).padding(.leading, 16) }
        }
        .transition(.opacity)
        .accessibilityHidden(true) // the row itself says it
    }

    private var settleAnimation: Animation? {
        reduceMotion ? nil : .snappy(duration: 0.28)
    }

    // MARK: Swipe

    private func dragChanged(_ item: ListItem, spec: ListSpec, translation: Double) {
        let metrics = metrics(item, spec: spec)
        var next: ActiveDrag
        if let drag, drag.id == item.id {
            next = drag
        } else {
            // A new row: the one that was open closes.
            let start = rest(item, spec: spec)
            if let open, open.id != item.id { withAnimation(settleAnimation) { self.open = nil } }
            next = ActiveDrag(id: item.id, start: start, offset: start, full: false)
        }
        next.offset = metrics.offset(start: next.start, translation: translation)
        let full: Bool
        if case .full = metrics.phase(offset: next.offset) { full = true } else { full = false }
        if full != next.full {
            // Crossing the line, either way, can be felt.
            if full { Haptics.thump() } else { Haptics.tick() }
            next.full = full
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { drag = next }
        } else {
            drag = next
        }
    }

    private func dragEnded(_ item: ListItem, spec: ListSpec, translation: Double, velocity: Double) {
        guard let current = drag, current.id == item.id else { return }
        let metrics = metrics(item, spec: spec)
        let offset = metrics.offset(start: current.start, translation: translation)
        let settle = metrics.settle(offset: offset, velocity: velocity)
        withAnimation(settleAnimation) {
            drag = nil
            switch settle {
            case .close, .run: if open?.id == item.id { open = nil }
            case .open(let edge): open = OpenRow(id: item.id, edge: edge)
            }
        }
        if case .run(let edge) = settle, let first = spec.actions(for: item, edge: edge).first {
            run(first, on: item)
        }
    }

    // MARK: Actions

    /// Every way of running an action comes through here: a swipe, a full
    /// swipe, a button under the pointer, the row's menu, the details
    /// sheet, Retry. An action with a `confirm` text asks first; the row
    /// closes and nothing is sent until the answer is yes.
    private func run(_ action: ListAction, on item: ListItem) {
        guard enabled else { return }
        if let question = action.confirmation(for: item) {
            withAnimation(settleAnimation) { if open?.id == item.id { open = nil } }
            asking = question
            return
        }
        send(action, on: item)
    }

    /// Runs an action, asked about or not.
    private func send(_ action: ListAction, on item: ListItem) {
        guard enabled else { return }
        if let live, let nodeID {
            // The gateway's: the row closes, and what it shows next is the
            // model's to say (at once when sent, unchanged when offline).
            withAnimation(settleAnimation) { if open?.id == item.id { open = nil } }
            live.run(nodeID, item, action)
            return
        }
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) {
            local.apply(action, to: item)
            if open?.id == item.id { open = nil }
        }
        let stamp = local.undo
        undoTimer?.cancel()
        undoTimer = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(Self.undoSeconds * 1_000_000_000))
            guard !Task.isCancelled, local.undo == stamp else { return }
            withAnimation(.easeInOut(duration: 0.2)) { local.forgetUndo() }
        }
    }

    /// The strip under the list: the last action with its Undo, or a word
    /// about one that was not taken.
    private func bar(action: ListAction?, text: String, button: String?, perform: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            if let action, let symbol = ListIcon.symbol(action.icon) {
                Image(systemName: symbol)
                    .font(.system(size: Theme.scaled(11), weight: .semibold))
                    .foregroundStyle(Theme.mark(action.tone))
                    .accessibilityHidden(true)
            }
            Text(verbatim: text)
                .font(Theme.body(12))
                .foregroundStyle(Theme.dim)
                .lineLimit(button == nil ? 2 : 1)
            Spacer(minLength: 6)
            if let button {
                HUDButton(title: button, action: perform).fixedSize()
            }
        }
        .padding(.leading, 10)
        .padding(.vertical, button == nil ? 8 : 4)
        // It lies over rows, so it is solid: nothing shows through.
        .background {
            ChamferedRect(cut: 7).fill(Theme.deep)
            ChamferedRect(cut: 7).fill(Theme.line.opacity(0.35))
        }
        .transition(.opacity)
        .accessibilityElement(children: .contain)
    }

    // MARK: Trackpad (Mac)

    #if os(macOS)
    /// Two fingers sideways on a row swipe it, as a finger does on a phone.
    /// The handlers read the node as it is now, so they are set again when
    /// it changes.
    private func bindTrackpad() {
        let spec = ListSpec(node)
        func item(_ id: String) -> ListItem? { visible(spec).first { $0.id == id } }
        trackpad.claims = { id, dx, dy in
            guard let item = item(id), detail == nil else { return false }
            return metrics(item, spec: spec).claims(dx: Double(dx), dy: Double(dy), start: rest(item, spec: spec))
        }
        trackpad.onChanged = { id, total in
            if let item = item(id) { dragChanged(item, spec: spec, translation: Double(total)) }
        }
        trackpad.onEnded = { id, total in
            if let item = item(id) { dragEnded(item, spec: spec, translation: Double(total), velocity: 0) }
        }
        trackpad.install()
    }
    #endif
}

// MARK: One row

private struct ListRowView: View {
    let item: ListItem
    let leading: [ListAction]
    let trailing: [ListAction]
    /// Every action the row offers, for the menu and assistive technology.
    let all: [ListAction]
    /// The label of the action the row waits on.
    let pending: String?
    /// What a finished action left on the row, for assistive technology
    /// (it is drawn under the row).
    var done: String? = nil
    /// How far the row is pulled aside. Positive is to the right.
    let offset: CGFloat
    let full: Bool
    let buttonWidth: CGFloat
    let showsDivider: Bool
    let claims: (CGFloat, CGFloat) -> Bool
    let onDrag: (CGFloat) -> Void
    let onDrop: (CGFloat, CGFloat) -> Void
    let onTap: () -> Void
    let onHold: () -> Void
    let onHover: (Bool) -> Void
    let run: (ListAction) -> Void
    let showDetail: () -> Void

    @State private var hovering = false
    /// The width the buttons under the pointer take.
    @State private var hoverWidth: CGFloat = 0

    /// Whether the buttons under the pointer are showing.
    private var showsHoverButtons: Bool {
        #if os(macOS)
        hovering && offset == 0 && !all.isEmpty
        #else
        false
        #endif
    }

    var body: some View {
        content
            #if os(macOS)
            // The row fades out before the buttons under the pointer, so
            // they sit on clear ground and never on top of text.
            .mask {
                HStack(spacing: 0) {
                    Color.black
                    if showsHoverButtons, hoverWidth > 0 {
                        LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                            .frame(width: 28)
                        Color.clear.frame(width: max(0, hoverWidth - 8))
                    }
                }
            }
            #endif
            .offset(x: offset)
            .background(alignment: .leading) {
                if offset > 0 { buttons(leading, edge: .leading).frame(width: offset) }
            }
            .background(alignment: .trailing) {
                if offset < 0 { buttons(trailing, edge: .trailing).frame(width: -offset) }
            }
            .clipped()
            .overlay(alignment: .bottom) {
                if showsDivider {
                    Rectangle().fill(Theme.line.opacity(0.7)).frame(height: 1).padding(.leading, Self.gutter)
                }
            }
            #if os(macOS)
            .overlay(alignment: .trailing) {
                if showsHoverButtons { hoverButtons }
            }
            .contextMenu {
                ForEach(all) { action in
                    Button { run(action) } label: {
                        if let symbol = ListIcon.symbol(action.icon) {
                            Label(action.label, systemImage: symbol)
                        } else {
                            Text(action.label)
                        }
                    }
                }
                if !all.isEmpty { Divider() }
                Button("Show details", action: showDetail)
            }
            #endif
            .onHover { over in
                hovering = over
                onHover(over)
            }
            .modifier(ListRowGestures(claims: claims, onDrag: onDrag, onDrop: onDrop, onTap: onTap, onHold: onHold))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("Shows the details")
            .accessibilityAction(.default, showDetail)
            .accessibilityActions {
                ForEach(all) { action in
                    Button(action.label) { run(action) }
                }
            }
    }

    /// The width kept for the unread dot.
    private static let gutter: CGFloat = 16

    private var spoken: String {
        var parts: [String] = []
        if item.unread { parts.append("Unread") }
        parts.append(item.title)
        if let subtitle = item.subtitle { parts.append(subtitle) }
        if let meta = item.meta { parts.append(meta) }
        if item.flagged { parts.append("Flagged") }
        if let badge = item.badge { parts.append(badge) }
        if let pending { parts.append("\(pending), pending") }
        if let done { parts.append(done) }
        if let preview = item.preview { parts.append(preview) }
        return parts.joined(separator: ", ")
    }

    private var content: some View {
        HStack(alignment: .top, spacing: 0) {
            Circle()
                .fill(Theme.accent)
                .frame(width: 8, height: 8)
                .shadow(color: Theme.accent.opacity(0.7), radius: 4)
                .opacity(item.unread ? 1 : 0)
                .frame(width: Self.gutter, alignment: .leading)
                .padding(.top, Theme.scaled(5))
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if let symbol = ListIcon.symbol(item.icon) {
                        Image(systemName: symbol)
                            .font(.system(size: Theme.scaled(11)))
                            .foregroundStyle(Theme.mark(item.tone))
                            .accessibilityHidden(true)
                    }
                    Text(verbatim: item.title)
                        .font(.system(size: Theme.scaled(14), weight: item.unread ? .bold : .semibold))
                        .foregroundStyle(Theme.text.opacity(item.unread ? 1 : 0.82))
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    if item.flagged {
                        Image(systemName: "flag.fill")
                            .font(.system(size: Theme.scaled(10)))
                            .foregroundStyle(Theme.warn)
                    }
                    if let meta = item.meta {
                        Text(verbatim: meta).font(Theme.mono(11)).foregroundStyle(Theme.dim).lineLimit(1).fixedSize()
                    }
                }
                if item.subtitle != nil || item.badge != nil || pending != nil {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        if let subtitle = item.subtitle {
                            Text(verbatim: subtitle).font(Theme.body(12)).foregroundStyle(Theme.text.opacity(0.9)).lineLimit(1)
                        }
                        Spacer(minLength: 6)
                        if let badge = item.badge { chip(badge, tint: Theme.mark(item.tone)) }
                        if let pending { chip("\(pending)\u{2026}", tint: Theme.info) }
                    }
                }
                if let preview = item.preview {
                    Text(verbatim: preview)
                        .font(Theme.body(12))
                        .foregroundStyle(Theme.dim)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(hovering ? Theme.accent.opacity(0.05) : Color.clear)
        .contentShape(Rectangle())
    }

    private func chip(_ text: String, tint: Color) -> some View {
        Text(text.uppercased())
            .font(Theme.label(9))
            .tracking(1.1)
            .lineLimit(1)
            .foregroundStyle(tint)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(tint.opacity(0.16)))
            .overlay(Capsule().strokeBorder(tint.opacity(0.35), lineWidth: 1))
            .fixedSize()
    }

    /// The buttons one side uncovers, the first at the outer edge. Past the
    /// full-swipe line the first takes the whole width.
    private func buttons(_ actions: [ListAction], edge: ListEdge) -> some View {
        // Laid out from the left: the trailing side's first action is last.
        let ordered = edge == .leading ? actions : actions.reversed()
        return HStack(spacing: 0) {
            ForEach(ordered) { action in
                let first = action.id == actions.first?.id
                // The buttons share whatever width is uncovered, so all of
                // them show from the first point of a swipe.
                Button { run(action) } label: {
                    Theme.mark(action.tone)
                        .overlay(alignment: full ? (edge == .leading ? .trailing : .leading) : .center) {
                            face(action).frame(width: buttonWidth).fixedSize()
                        }
                        .frame(maxWidth: full && !first ? 0 : .infinity, maxHeight: .infinity)
                        .clipped()
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(action.label)
            }
        }
    }

    /// Icon over label, dark on the tone's color.
    private func face(_ action: ListAction) -> some View {
        VStack(spacing: 4) {
            if let symbol = ListIcon.symbol(action.icon) {
                Image(systemName: symbol).font(.system(size: Theme.scaled(16), weight: .semibold))
            }
            Text(verbatim: action.label)
                .font(.system(size: Theme.scaled(10), weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .foregroundStyle(Theme.void)
        .padding(.horizontal, 4)
    }

    #if os(macOS)
    /// The actions as small buttons at the row's end, while the pointer is
    /// over it. The first few; the menu has them all.
    private var hoverButtons: some View {
        HStack(spacing: 5) {
            ForEach(all.prefix(4)) { action in
                HUDIconButton(
                    symbol: ListIcon.buttonSymbol(icon: action.icon, id: action.id, label: action.label), label: action.label,
                    tint: Theme.mark(action.tone)
                ) { run(action) }
            }
        }
        .padding(.leading, 8)
        .padding(.vertical, 4)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { hoverWidth = $0 }
    }
    #endif
}

// MARK: Details

/// Everything about one row, with its actions as buttons.
private struct ListDetailSheet: View {
    let item: ListItem
    let pending: String?
    /// What a finished action left on the row.
    var done: String? = nil
    /// The action that did not go through, and why.
    var failed: (ListAction, String?)?
    let actions: [ListAction]
    let run: (ListAction) -> Void
    let close: () -> Void

    @Environment(\.openURL) private var openURL

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 10) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: item.title)
                            .font(Theme.heading(18))
                            .foregroundStyle(Theme.text)
                            .fixedSize(horizontal: false, vertical: true)
                        if let subtitle = item.subtitle {
                            Text(verbatim: subtitle)
                                .font(Theme.body(13))
                                .foregroundStyle(Theme.text.opacity(0.9))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        HStack(spacing: 8) {
                            if let meta = item.meta { Text(verbatim: meta).font(Theme.mono(11)).foregroundStyle(Theme.dim) }
                            if item.unread { HUDLabel(text: "Unread", color: Theme.accent, size: 9) }
                            if item.flagged { HUDLabel(text: "Flagged", color: Theme.warn, size: 9) }
                            if let badge = item.badge { HUDLabel(text: badge, color: Theme.mark(item.tone), size: 9) }
                            if let pending { HUDLabel(text: "\(pending)\u{2026}", color: Theme.info, size: 9) }
                        }
                    }
                    Spacer(minLength: 8)
                    HUDButton(title: "Close", tint: Theme.dim, action: close)
                        .fixedSize()
                        // Escape closes it.
                        .background(Button("Close", action: close).keyboardShortcut(.cancelAction).opacity(0))
                }
                if let done, failed == nil {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: Theme.scaled(11), weight: .semibold))
                            .foregroundStyle(Theme.ok)
                            .accessibilityHidden(true)
                        Text(verbatim: done)
                            .font(Theme.body(12))
                            .foregroundStyle(Theme.text.opacity(0.9))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if let failed {
                    HStack(spacing: 8) {
                        Text(verbatim: "\(failed.0.label): \(failed.1 ?? "It did not go through")")
                            .font(Theme.body(12))
                            .foregroundStyle(Theme.crit)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 6)
                        HUDButton(title: "Retry", tint: Theme.crit) { run(failed.0) }.fixedSize()
                    }
                }
                Rectangle().fill(Theme.line).frame(height: 1)
                if let detail = item.detail {
                    MarkdownView(text: detail)
                } else if let preview = item.preview {
                    Text(verbatim: preview)
                        .font(Theme.body(13))
                        .foregroundStyle(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let url = WebLink.url(item.href) {
                    HUDButton(title: "Open in browser", tint: Theme.info) { openURL(url) }
                        .fixedSize()
                        .help(url.absoluteString)
                }
                if !actions.isEmpty {
                    // Columns of one width, so a short last row lines up
                    // under the first.
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: Theme.scaled(124)), spacing: 8)], alignment: .leading,
                        spacing: 8
                    ) {
                        ForEach(actions) { action in
                            ListSheetButton(action: action) { run(action) }
                        }
                    }
                    .padding(.top, 4)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Theme.void.ignoresSafeArea())
        .preferredColorScheme(.dark)
        #if os(iOS)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        #else
        .frame(minWidth: 440, idealWidth: 520, minHeight: 320, idealHeight: 440)
        #endif
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Details: \(item.title)")
    }
}

/// An action in the detail sheet: icon and name, as wide as its column.
private struct ListSheetButton: View {
    let action: ListAction
    let run: () -> Void

    @State private var hovering = false

    var body: some View {
        let tint = Theme.mark(action.tone)
        Button(action: run) {
            HStack(spacing: 7) {
                if let symbol = ListIcon.symbol(action.icon) {
                    Image(systemName: symbol)
                        .font(.system(size: Theme.scaled(12), weight: .semibold))
                        .accessibilityHidden(true)
                }
                Text(action.label.uppercased())
                    .font(Theme.label(11))
                    .tracking(1.4)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: max(Theme.minTarget, Theme.scaled(34)))
            .background(ChamferedRect(cut: 7).fill(tint.opacity(hovering ? 0.18 : 0.06)))
            .overlay(ChamferedRect(cut: 7).strokeBorder(tint.opacity(hovering ? 1 : 0.5), lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(action.label)
    }
}

// MARK: The box

/// Fades the top or bottom of a scrolling list where rows lie beyond it.
private struct ListEdgeFade: ViewModifier {
    /// Whether the list scrolls at all.
    let active: Bool

    @State private var above = false
    @State private var below = true

    private static let depth: CGFloat = 26

    func body(content: Content) -> some View {
        if #available(iOS 18.0, macOS 15.0, *) {
            content
                .onScrollGeometryChange(for: [Bool].self) { geometry in
                    let top = geometry.contentOffset.y + geometry.contentInsets.top
                    let bottom = geometry.contentSize.height - geometry.containerSize.height
                    return [top > 1, top < bottom - 1]
                } action: { _, edges in
                    above = edges[0]
                    below = edges[1]
                }
                .mask { fade }
        } else {
            // Without the scroll position: the far edge only.
            content.mask { fade }
        }
    }

    private var fade: some View {
        VStack(spacing: 0) {
            LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                .frame(height: active && above ? Self.depth : 0)
            Color.black
            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                .frame(height: active && below ? Self.depth : 0)
        }
        .animation(.easeOut(duration: 0.15), value: above)
        .animation(.easeOut(duration: 0.15), value: below)
    }
}
