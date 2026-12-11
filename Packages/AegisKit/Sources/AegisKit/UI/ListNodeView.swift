import AegisCore
import SwiftUI

// A `list` node: rows like a mail list. Swipe a row sideways for its
// actions (a short swipe shows the buttons, a long one runs the first);
// hold a row for everything about it. On the Mac the same actions are in
// the row's right-click menu and appear as buttons under the pointer, and
// a click opens the details.
//
// Prototype: actions change the list on this device only (ListLocalState),
// and each can be undone for a few seconds. Nothing is sent to the gateway.

struct ListNodeView: View {
    let node: SceneNode

    /// The width of one swipe button, before the text-size setting.
    static let buttonWidth: CGFloat = 68
    /// How long the last action can be taken back.
    static let undoSeconds: Double = 5

    @Environment(\.sceneActionsEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var local = ListLocalState()
    /// The row whose buttons are showing. One at a time.
    @State private var open: OpenRow?
    /// The row under a finger (or the pointer, or two fingers on a trackpad).
    @State private var drag: ActiveDrag?
    /// The row whose details are up.
    @State private var detail: String?
    @State private var width: CGFloat = 0
    @State private var undoTimer: Task<Void, Never>?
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
        let rows = local.visible(spec.items)
        VStack(alignment: .leading, spacing: 0) {
            if rows.isEmpty {
                Text(spec.empty ?? "Nothing here.")
                    .font(Theme.body(12))
                    .foregroundStyle(Theme.faint)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                    .transition(.opacity)
            }
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, item in
                row(item, spec: spec, last: index == rows.count - 1)
                    .transition(.opacity)
            }
            if let undo = local.undo { undoBar(undo) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
            set: { if $0 == nil { detail = nil } })
        ) { item in
            ListDetailSheet(
                item: item, pending: local.pending[item.id],
                actions: enabled ? spec.allActions(for: item) : []
            ) { action in
                detail = nil
                run(action, on: item)
            } close: {
                detail = nil
            }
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
        return ListRowView(
            item: item,
            leading: enabled ? spec.actions(for: item, edge: .leading) : [],
            trailing: enabled ? spec.actions(for: item, edge: .trailing) : [],
            all: all,
            pending: local.pending[item.id],
            offset: CGFloat(dragging?.offset ?? rest(item, spec: spec)),
            full: dragging?.full ?? false,
            buttonWidth: CGFloat(metrics(item, spec: spec).button),
            showsDivider: !last,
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

    private func run(_ action: ListAction, on item: ListItem) {
        guard enabled else { return }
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

    private func undoBar(_ undo: ListLocalState.Undo) -> some View {
        HStack(spacing: 10) {
            if let symbol = ListIcon.symbol(undo.action.icon) {
                Image(systemName: symbol)
                    .font(.system(size: Theme.scaled(11), weight: .semibold))
                    .foregroundStyle(Theme.mark(undo.action.tone))
                    .accessibilityHidden(true)
            }
            Text(verbatim: "\(undo.action.label): \(undo.itemTitle)")
                .font(Theme.body(12))
                .foregroundStyle(Theme.dim)
                .lineLimit(1)
            Spacer(minLength: 6)
            HUDButton(title: "Undo") {
                undoTimer?.cancel()
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) { local.undoLast() }
            }
            .fixedSize()
        }
        .padding(.leading, 10)
        .padding(.vertical, 4)
        .background(ChamferedRect(cut: 7).fill(Theme.line.opacity(0.35)))
        .padding(.top, 8)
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
        func item(_ id: String) -> ListItem? { local.visible(spec.items).first { $0.id == id } }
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

    var body: some View {
        content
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
                if hovering, offset == 0, !all.isEmpty { hoverButtons }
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
                        if let badge = item.badge { chip(badge, tint: Theme.accent) }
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
                    symbol: ListIcon.symbol(action.icon) ?? "ellipsis", label: action.label,
                    tint: Theme.mark(action.tone)
                ) { run(action) }
            }
        }
        .padding(.leading, 14)
        .padding(.vertical, 4)
        .background(
            LinearGradient(
                stops: [.init(color: Theme.deep.opacity(0), location: 0), .init(color: Theme.deep, location: 0.12)],
                startPoint: .leading, endPoint: .trailing))
    }
    #endif
}

// MARK: Details

/// Everything about one row, with its actions as buttons.
private struct ListDetailSheet: View {
    let item: ListItem
    let pending: String?
    let actions: [ListAction]
    let run: (ListAction) -> Void
    let close: () -> Void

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
                            if let badge = item.badge { HUDLabel(text: badge, color: Theme.accent, size: 9) }
                            if let pending { HUDLabel(text: "\(pending)\u{2026}", color: Theme.info, size: 9) }
                        }
                    }
                    Spacer(minLength: 8)
                    HUDButton(title: "Close", tint: Theme.dim, action: close)
                        .fixedSize()
                        // Escape closes it.
                        .background(Button("Close", action: close).keyboardShortcut(.cancelAction).opacity(0))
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
                if !actions.isEmpty {
                    FillRowsLayout(minCell: Theme.scaled(110), spacing: 8) {
                        ForEach(actions) { action in
                            HUDButton(title: action.label, tint: Theme.mark(action.tone)) { run(action) }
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
