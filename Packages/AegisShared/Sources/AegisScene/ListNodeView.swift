import AegisDesign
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
//
// A list of journal bullets (ListJournal in AegisCore) has more: a tap on
// a row's bullet runs its `tap` action, the bullet can be dragged along the
// row to one of the list's `slider` stops, an action with `options` asks
// which before it is sent, and a row waiting on an action shows that
// action's `pending_icon` as its bullet.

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
    @Environment(\.sceneListInSheet) private var inSheet
    @Environment(\.decisionCenter) private var decisionCenter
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
        live == nil ? local.visible(spec.items + logged) : ListItemState.visible(spec.items, states: states)
    }

    /// The label of the action a row waits on. Nil when the action shows
    /// on the row's bullet instead (`pendingIcon`).
    private func pending(_ item: ListItem, spec: ListSpec) -> String? {
        guard live != nil else { return local.pending[item.id] }
        guard let id = states[item.id]?.pending else { return nil }
        let action = spec.actions.first { $0.id == id }
        return action?.pendingIcon == nil ? action?.label ?? id : nil
    }

    /// The bullet of a row waiting on an action that has one for the wait.
    private func pendingIcon(_ item: ListItem, spec: ListSpec) -> String? {
        guard live != nil, let id = states[item.id]?.pending else { return nil }
        return spec.actions.first { $0.id == id }?.pendingIcon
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
    /// The row whose bullet is out on its track.
    @State private var slide: ActiveSlide?
    /// The row whose menu is up: its actions, drawn by the app.
    @State private var menu: String?
    /// The action waiting for one of its options to be picked.
    @State private var choosing: ListChoice?
    /// The same, picked in the details sheet: asked once the sheet is gone.
    @State private var chooseAfterDetail: ListChoice?
    /// The action waiting for a line of text, and what is typed so far.
    @State private var typing: ListChoice?
    @State private var typed = ""
    /// The same, picked in the details sheet.
    @State private var typeAfterDetail: ListChoice?
    /// Rows logged from the compose line in the demo, on this device only.
    @State private var logged: [ListItem] = []
    /// The option picked, and the line typed, for the action that is
    /// waiting for a yes.
    @State private var askingText: String?
    @State private var askingOption: Int?
    @State private var askingForm: [String: String]?
    /// The form an action asks for before it runs (ActionFormSheet), and
    /// the same picked in the details sheet.
    @State private var formAsk: ActionFormAsk?
    @State private var formAfterDetail: ListChoice?
    /// The action waiting for a yes, and the row it is for.
    @State private var asking: ListConfirmation?
    /// An action picked in the details sheet that needs a yes: it is asked
    /// once the sheet is gone, since two sheets cannot be up at once.
    @State private var askAfterDetail: ListConfirmation?
    #if os(macOS)
    @State private var trackpad = ListTrackpad()
    #endif

    /// The height the list last measured, and whether that was a box of
    /// its first rows.
    private struct HeldHeight: Equatable {
        var height: CGFloat
        var boxed: Bool
    }
    @State private var held: HeldHeight?

    private struct OpenRow: Equatable {
        var id: String
        var edge: ListEdge
    }

    private struct ActiveSlide: Equatable {
        var id: String
        var travel: Double
        /// The stop the bullet is nearest; 0 is where it started.
        var stop: Int
    }

    /// An action that asks which of its options, and the row it is for.
    private struct ListChoice: Equatable {
        var itemID: String
        var subject: String
        var action: ListAction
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
        let _ = HangTrail.shared.drawn("ListNodeView")
        let spec = ListSpec(node)
        let rows = visible(spec)
        let journal = spec.isJournal
        let slots = rows.map(\.signifiers.count).max() ?? 0
        let leadSlot = ListSpec.leadSlot(rows)
        VStack(alignment: .leading, spacing: 0) {
          VStack(alignment: .leading, spacing: 0) {
            // A list that is only a line to type into says nothing of its
            // being empty unless the node gives the words.
            if rows.isEmpty, spec.compose == nil || spec.empty != nil || !enabled {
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
            let box = !fixed && !inSheet
                ? ListSpec.boxHeight(rowHeights: rows.map { Double(heights[$0.id] ?? 0) }, maxRows: spec.rowLimit(narrow: narrow))
                : nil
            // A row that has just arrived is not measured yet. For that
            // one pass the list keeps the height it had: left to its own
            // ideal height it was every row tall for a frame, and the page
            // it is on jumped.
            let known = box.map { CGFloat($0) } ?? (fixed ? nil : measured(rows))
            let height = known ?? (fixed || rows.isEmpty ? nil : held?.height)
            let boxed = box != nil || (known == nil && height != nil && held?.boxed == true)
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, item in
                        row(item, spec: spec, last: index == rows.count - 1, journal: journal, slots: slots, leadSlot: leadSlot)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { Measure.set(&heights[item.id], to: $0, site: "list row height", id: item.id) }
                            .transition(.opacity)
                    }
                }
            }
            // With every row on show there is nothing to scroll, and a drag
            // goes straight to the page.
            .scrollDisabled(!boxed)
            // Unboxed, the list is as tall as its rows measure, and that
            // sum is given outright once it is known. Left to the scroll
            // view's own ideal height, a tile was seen a few points short
            // after a line about an action appeared under a row, with its
            // last row cut at the border.
            .frame(height: height)
            .fixedSize(horizontal: false, vertical: !boxed && (fixed || height == nil))
            .modifier(ListEdgeFade(active: boxed))
            .onChange(of: HeldHeight(height: known ?? 0, boxed: box != nil), initial: true) { _, now in
                if now.height > 0 { held = now }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // The Undo strip lies over the bottom of the list's own box: the
        // list is as tall with it as without, so nothing below moves when
        // it comes or goes and a tap aimed there never lands elsewhere.
        .overlay(alignment: .bottom) {
            if inSheet {
                // The sheet shows it, where it stays in view.
            } else if let live, let nodeID {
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
          if let compose = spec.compose, enabled, let nodeID {
              let state = states[ListInput.composeItemID]
              ListComposeField(
                  placeholder: compose.placeholder ?? "Log a task",
                  icon: compose.icon,
                  sending: live?.composing(nodeID),
                  failed: state?.failed == nil ? nil : (state?.reason ?? "It did not go through")
              ) { text in
                  if let live { return live.compose(nodeID, text) }
                  return logLocally(text, icon: compose.icon)
              }
              .padding(.top, 8)
          }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { Measure.set(&width, to: $0, site: "list width") }
        .keepsHomePage(local != ListLocalState() || !logged.isEmpty)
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
                choosing = chooseAfterDetail
                chooseAfterDetail = nil
                if let next = typeAfterDetail {
                    typed = rows.first { $0.id == next.itemID }?.inputText ?? next.subject
                    typing = next
                    typeAfterDetail = nil
                }
                if let next = formAfterDetail {
                    formAfterDetail = nil
                    if let item = rows.first(where: { $0.id == next.itemID }) { askForm(next.action, on: item) }
                }
            }
        ) { item in
            ListDetailSheet(
                item: item, pending: pending(item, spec: spec), done: done(item, spec: spec),
                failed: failed(item, spec: spec).map { ($0, states[item.id]?.reason) },
                actions: enabled ? spec.allActions(for: item) : []
            ) { action in
                detail = nil
                if !action.options.isEmpty, enabled {
                    chooseAfterDetail = ListChoice(itemID: item.id, subject: item.title, action: action)
                } else if action.input != nil, enabled {
                    typeAfterDetail = ListChoice(itemID: item.id, subject: item.title, action: action)
                } else if action.form != nil, enabled {
                    formAfterDetail = ListChoice(itemID: item.id, subject: item.title, action: action)
                } else if let question = action.confirmation(for: item), enabled {
                    askingOption = nil
                    askAfterDetail = question
                } else {
                    run(action, on: item)
                }
            } close: {
                detail = nil
            }
        }
        .decision(question(rows))
        .sheet(item: $formAsk) { ActionFormSheet(ask: $0) }
        #if os(macOS)
        .onAppear { bindTrackpad() }
        .onChange(of: node) { _, _ in bindTrackpad() }
        .onDisappear { trackpad.remove() }
        #endif
    }

    // MARK: Questions

    /// What the list is asking, if anything: a yes to an action, a line
    /// for one, or which of its options. All three are drawn by the app
    /// (DecisionDialog), never as a system alert or menu.
    private func question(_ rows: [ListItem]) -> Decision? {
        let scope = "list:\(nodeID ?? "")"
        if let id = menu, let item = rows.first(where: { $0.id == id }) {
            let spec = ListSpec(node)
            let actions = enabled ? spec.allActions(for: item) : []
            var choices = actions.enumerated().map { index, action in
                Decision.Choice(
                    id: index, label: action.label, symbol: ListIcon.symbol(action.icon), tint: Theme.mark(action.tone)
                ) {
                    menu = nil
                    run(action, on: item)
                }
            }
            if opens(item) {
                choices.insert(Decision.Choice(id: -2, label: "Open", symbol: "rectangle.portrait.on.rectangle.portrait") {
                    menu = nil
                    openSheet(item)
                }, at: 0)
            }
            // Only when the details say more than this card does.
            if item.hasMoreToShow {
                choices.append(Decision.Choice(id: -1, label: "Details", symbol: "info.circle", tint: Theme.dim) {
                    menu = nil
                    detail = item.id
                })
            }
            return Decision(
                id: "\(scope):\(item.id)/menu",
                label: "Row",
                title: item.title,
                message: item.subtitle,
                confirmTitle: "",
                choices: choices,
                confirm: { _ in },
                cancel: { menu = nil })
        }
        if let question = asking {
            return Decision(
                id: "\(scope):\(question.id)",
                label: question.button,
                title: question.title,
                message: question.subject,
                confirmTitle: question.button,
                destructive: question.destructive,
                confirm: { _ in
                    asking = nil
                    if let item = rows.first(where: { $0.id == question.itemID }) {
                        send(question.action, on: item, option: askingOption, text: askingText, form: askingForm)
                    }
                    askingOption = nil
                    askingText = nil
                    askingForm = nil
                },
                cancel: {
                    asking = nil
                    askingOption = nil
                    askingText = nil
                    askingForm = nil
                })
        }
        if let choice = typing {
            return Decision(
                id: "\(scope):\(choice.itemID)/\(choice.action.id)/input",
                label: choice.action.label,
                title: choice.subject,
                confirmTitle: choice.action.label,
                field: Decision.Field(label: choice.action.input?.placeholder ?? "", text: typed),
                confirm: { text in
                    let line = ListInput.clean(text)
                    typing = nil
                    typed = ""
                    if let line, let item = rows.first(where: { $0.id == choice.itemID }) {
                        proceed(choice.action, on: item, option: nil, text: line)
                    }
                },
                cancel: {
                    typing = nil
                    typed = ""
                })
        }
        if let choice = choosing {
            return Decision(
                id: "\(scope):\(choice.itemID)/\(choice.action.id)/options",
                label: choice.action.label,
                title: choice.subject,
                confirmTitle: choice.action.label,
                choices: choice.action.options.enumerated().map { index, option in
                    Decision.Choice(id: index, label: option.label.isEmpty ? "\(index + 1)" : option.label) {
                        choosing = nil
                        if let item = rows.first(where: { $0.id == choice.itemID }) {
                            proceed(choice.action, on: item, option: index)
                        }
                    }
                },
                choiceTint: Theme.mark(choice.action.tone),
                confirm: { _ in },
                cancel: { choosing = nil })
        }
        return nil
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

    /// The track of a row's bullet: from the bullet to short of the row's
    /// far edge, with the row's stops on it.
    private func slider(_ item: ListItem, stops: Int, slots: Int) -> ListSlider {
        let start = ListBullet.center(indent: item.indent, slots: slots)
        return ListSlider(track: Double(width - start - Theme.scaled(26)), stops: stops)
    }

    private func row(
        _ item: ListItem, spec: ListSpec, last: Bool, journal: Bool, slots: Int, leadSlot: String?
    ) -> some View {
        let dragging = drag?.id == item.id ? drag : nil
        let all = enabled ? spec.allActions(for: item) : []
        // At rest only: a row whose buttons are showing is closed first.
        let stops = enabled && journal && open?.id != item.id ? spec.sliderStops(for: item) : []
        let track = slider(item, stops: stops.count, slots: slots)
        let sliding = slide?.id == item.id ? slide : nil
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
            journal: journal,
            slots: slots,
            leadSlot: leadSlot,
            thumbSide: CompactScene.thumbSide(node),
            bullet: pendingIcon(item, spec: spec) ?? item.icon,
            tapAction: enabled ? spec.tapAction(for: item) : nil,
            stops: stops,
            slider: track,
            slideTravel: sliding.map { CGFloat($0.travel) },
            onSlide: { slideChanged(item, track: track, travel: Double($0)) },
            onSlideEnd: { slideEnded(item, track: track, stops: stops, travel: Double($0)) },
            offset: CGFloat(dragging?.offset ?? rest(item, spec: spec)),
            full: dragging?.full ?? false,
            buttonWidth: CGFloat(metrics(item, spec: spec).button),
            showsDivider: !last && failed == nil && done == nil,
            claims: { dx, dy in
                detail == nil && metrics(item, spec: spec).claims(dx: Double(dx), dy: Double(dy), start: rest(item, spec: spec))
            },
            onDrag: { dragChanged(item, spec: spec, translation: Double($0)) },
            onDrop: { dragEnded(item, spec: spec, translation: Double($0), velocity: Double($1)) },
            opens: opens(item),
            onTap: {
                if open != nil {
                    withAnimation(settleAnimation) { open = nil }
                } else if opens(item) {
                    openSheet(item)
                } else if !journal, enabled, let action = spec.tapAction(for: item) {
                    // A plain row has no bullet to tap: a tap anywhere on
                    // it runs the action its `tap` names (a switch).
                    run(action, on: item)
                } else if all.count == 1, let only = all.first,
                          only.input != nil || !only.options.isEmpty || only.confirmation(for: item) != nil {
                    // A row whose one action asks before it does anything
                    // (a line to type, a choice, a confirmation) is a
                    // button for it: the card it opens can be cancelled.
                    run(only, on: item)
                } else {
                    #if os(macOS)
                    detail = item.id
                    #endif
                }
            },
            onHold: {
                Haptics.thump()
                showMenu(item, actions: all)
            },
            onHover: { over in
                #if os(macOS)
                if over { trackpad.hovered = item.id } else if trackpad.hovered == item.id { trackpad.hovered = nil }
                #endif
            },
            run: { run($0, on: item) },
            showDetail: { detail = item.id },
            openSheet: opens(item) ? { openSheet(item) } : nil)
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

    // MARK: Slider

    private func slideChanged(_ item: ListItem, track: ListSlider, travel: Double) {
        let stop = track.stop(travel: travel)
        if let slide, slide.id == item.id {
            if slide.stop != stop { Haptics.tick() }
        } else {
            // The row opens for its track.
            withAnimation(settleAnimation) {
                open = nil
                slide = ActiveSlide(id: item.id, travel: travel, stop: stop)
            }
            return
        }
        slide = ActiveSlide(id: item.id, travel: travel, stop: stop)
    }

    /// Letting go on a stop runs it; back at the start nothing runs.
    private func slideEnded(_ item: ListItem, track: ListSlider, stops: [ListAction], travel: Double) {
        guard slide?.id == item.id else { return }
        let stop = track.stop(travel: travel)
        withAnimation(settleAnimation) { slide = nil }
        guard stop > 0, stop <= stops.count else { return }
        Haptics.thump()
        run(stops[stop - 1], on: item)
    }

    // MARK: Actions

    /// Whether a tap on the row opens its sheet: the row has one and the
    /// gateway opens them. Otherwise the row is as any other.
    private func opens(_ item: ListItem) -> Bool {
        item.opensSheet && sceneEnabled && live?.openSheet != nil
    }

    private func openSheet(_ item: ListItem) {
        guard let live, let nodeID, let open = live.openSheet else { return }
        open(nodeID, item)
    }

    /// A held row, or one clicked with the secondary button: its actions
    /// as a card of the app's own, never a system menu. A row with nothing
    /// to do shows its details.
    private func showMenu(_ item: ListItem, actions: [ListAction]) {
        withAnimation(settleAnimation) { open = nil }
        if actions.isEmpty, !opens(item) {
            detail = item.id
        } else {
            menu = item.id
        }
    }

    /// Every way of running an action comes through here: a swipe, a full
    /// swipe, a button under the pointer, the row's menu, the details
    /// sheet, Retry. An action with a `confirm` text asks first; the row
    /// closes and nothing is sent until the answer is yes.
    private func run(_ action: ListAction, on item: ListItem) {
        guard enabled else { return }
        // An action with options asks which first.
        if !action.options.isEmpty {
            withAnimation(settleAnimation) { if open?.id == item.id { open = nil } }
            choosing = ListChoice(itemID: item.id, subject: item.title, action: action)
            return
        }
        // An action with an input asks for its line first, starting from
        // the row's own words.
        if action.input != nil {
            withAnimation(settleAnimation) { if open?.id == item.id { open = nil } }
            typed = item.inputText ?? item.title
            typing = ListChoice(itemID: item.id, subject: item.title, action: action)
            return
        }
        // An action with a form asks for it on a sheet first.
        if action.form != nil {
            withAnimation(settleAnimation) { if open?.id == item.id { open = nil } }
            askForm(action, on: item)
            return
        }
        proceed(action, on: item, option: nil)
    }

    private func askForm(_ action: ListAction, on item: ListItem) {
        guard let form = action.form else { return }
        formAsk = ActionFormAsk(
            id: "\(nodeID ?? ""):\(item.id)/\(action.id)", form: form, title: action.label,
            button: form.submit ?? action.label
        ) { values in
            proceed(action, on: item, option: nil, form: values)
        }
    }

    /// The action with its option picked, its line typed or its form
    /// filled in, if it has any.
    private func proceed(
        _ action: ListAction, on item: ListItem, option: Int?, text: String? = nil, form: [String: String]? = nil
    ) {
        guard enabled else { return }
        if let question = action.confirmation(for: item) {
            withAnimation(settleAnimation) { if open?.id == item.id { open = nil } }
            askingOption = option
            askingText = text
            askingForm = form
            asking = question
            return
        }
        send(action, on: item, option: option, text: text, form: form)
    }

    /// A line from the compose line in the demo: a row on this device.
    private func logLocally(_ text: String, icon: String?) -> Bool {
        guard let line = ListInput.clean(text) else { return false }
        // Read as the journal would: the bullet the list names, or the
        // one the line starts with, and the marks before the words.
        let capture = ListCapture.read(line + " ", fixed: icon)
        let title = ListCapture.words(line, fixed: icon)
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) {
            logged.append(ListItem(
                id: "logged-\(logged.count + 1)", title: title, icon: capture.icon,
                signifiers: capture.signifiers))
        }
        return true
    }

    /// Runs an action, asked about or not.
    private func send(
        _ action: ListAction, on item: ListItem, option: Int? = nil, text: String? = nil, form: [String: String]? = nil
    ) {
        guard enabled else { return }
        if let live, let nodeID {
            // The gateway's: the row closes, and what it shows next is the
            // model's to say (at once when sent, unchanged when offline).
            withAnimation(settleAnimation) { if open?.id == item.id { open = nil } }
            live.run(nodeID, item, action, option, text, form)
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
        ListStrip(action: action, text: text, button: button, perform: perform)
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
        // The secondary button on a row: its menu, drawn by the app.
        trackpad.onSecondary = { id in
            guard let item = item(id), detail == nil, decisionCenter?.current == nil else { return false }
            showMenu(item, actions: enabled ? spec.allActions(for: item) : [])
            return true
        }
        trackpad.install()
    }
    #endif
}

/// The strip over the bottom of a list: the last action with its Undo, or
/// a word about one that was not taken.
public struct ListStrip: View {
    let action: ListAction?
    let text: String
    let button: String?
    let perform: () -> Void

    public init(action: ListAction?, text: String, button: String?, perform: @escaping () -> Void) {
        self.action = action
        self.text = text
        self.button = button
        self.perform = perform
    }

    public var body: some View {
        HStack(spacing: 10) {
            if let action {
                ListIconView(name: action.icon, tint: Theme.mark(action.tone), size: 16)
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
    /// Whether the list's rows are a journal's bullets.
    var journal = false
    /// How many marks the list keeps room for before a bullet.
    var slots = 0
    /// The longest `lead` of the list: the width every row keeps for its
    /// own. Nil when no row has one.
    var leadSlot: String?
    /// The side of the row's thumbnail.
    var thumbSide: Double = ListThumb.side
    /// The icon drawn as the row's bullet.
    var bullet: String?
    /// The action a tap on the bullet runs.
    var tapAction: ListAction?
    /// The stops of the bullet's slider, and its track.
    var stops: [ListAction] = []
    var slider = ListSlider(track: 0, stops: 0)
    /// How far the bullet has been dragged along its track; nil at rest.
    var slideTravel: CGFloat?
    var onSlide: (CGFloat) -> Void = { _ in }
    var onSlideEnd: (CGFloat) -> Void = { _ in }
    /// How far the row is pulled aside. Positive is to the right.
    let offset: CGFloat
    let full: Bool
    let buttonWidth: CGFloat
    let showsDivider: Bool
    let claims: (CGFloat, CGFloat) -> Bool
    let onDrag: (CGFloat) -> Void
    let onDrop: (CGFloat, CGFloat) -> Void
    /// Whether a tap opens the row's sheet: drawn with a chevron.
    var opens = false
    let onTap: () -> Void
    let onHold: () -> Void
    let onHover: (Bool) -> Void
    let run: (ListAction) -> Void
    let showDetail: () -> Void
    /// Opens the row's sheet; nil for a row without one.
    var openSheet: (() -> Void)?

    @State private var hovering = false
    /// The width the buttons under the pointer take.
    @State private var hoverWidth: CGFloat = 0
    /// Where the bullet is, in the window: a drag that starts there is the
    /// slider's. A reference, so that noting it draws nothing again.
    @State private var bulletZone = Zone()

    private final class Zone {
        var frame = CGRect.null
    }

    /// The stop the bullet is nearest while it is dragged.
    private var slideStop: ListAction? {
        guard let slideTravel else { return nil }
        let near = slider.stop(travel: Double(slideTravel))
        return near > 0 && near <= stops.count ? stops[near - 1] : nil
    }

    /// Whether the buttons under the pointer are showing.
    private var showsHoverButtons: Bool {
        #if os(macOS)
        hovering && offset == 0 && !all.isEmpty
        #else
        false
        #endif
    }

    var body: some View {
        let _ = HangTrail.shared.drawn("ListRowView")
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
            // The secondary button is taken by the list (ListTrackpad) and
            // answered with a card of the app's own: no system menu here.
            #endif
            .onHover { over in
                hovering = over
                onHover(over)
            }
            .modifier(ListRowGestures(
                claims: claims, onDrag: onDrag, onDrop: onDrop, onTap: onTap, onHold: onHold,
                slide: stops.isEmpty || offset != 0 ? nil : ListRowSlide(
                    zone: { [bulletZone] in bulletZone.frame },
                    claims: { [slider] dx, dy in slider.claims(dx: Double(dx), dy: Double(dy)) },
                    onDrag: onSlide, onDrop: onSlideEnd)))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(spoken)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(openSheet == nil ? "Shows the details" : "Opens it")
            .accessibilityAction(.default, openSheet ?? showDetail)
            .accessibilityAction(named: "Details", showDetail)
            .accessibilityActions {
                ForEach(all) { action in
                    Button(action.label) { run(action) }
                }
            }
    }

    /// The width kept for the unread dot.
    private static let gutter: CGFloat = 16

    /// Whether the row is over: done, moved on or struck.
    private var decided: Bool {
        item.struck || ["bujo-done", "bujo-migrated", "bujo-scheduled", "bujo-struck"].contains(bullet ?? "")
    }

    private var spoken: String {
        var parts: [String] = []
        if item.unread { parts.append("Unread") }
        if journal, let kind = ListGlyph.spoken(bullet) { parts.append(kind) }
        parts.append(contentsOf: item.signifiers.compactMap(ListGlyph.spoken))
        if let lead = item.lead { parts.append(lead) }
        parts.append(item.title)
        if let subtitle = item.subtitle { parts.append(subtitle) }
        if let meta = item.meta { parts.append(meta) }
        if let value = item.value { parts.append(value) }
        if let detail = item.valueDetail { parts.append(detail) }
        if item.flagged { parts.append("Flagged") }
        if let badge = item.badge { parts.append(badge) }
        if let pending { parts.append("\(pending), pending") }
        if let done { parts.append(done) }
        if let preview = item.preview { parts.append(preview) }
        if let bar = item.bar?.label { parts.append(bar) }
        return parts.joined(separator: ", ")
    }

    private var content: some View {
      VStack(alignment: .leading, spacing: Theme.scaled(8)) {
        // The track has ground of its own, over the row's words: nothing
        // of it is drawn across them.
        if journal, let slideTravel {
            ListSliderTrack(slider: slider, travel: slideTravel, stops: stops, rest: bullet)
                .padding(.leading, ListBullet.center(indent: item.indent, slots: slots))
                .padding(.top, 2)
                .transition(.opacity)
        }
        HStack(alignment: .top, spacing: 0) {
            if journal {
                // The bullet's box is taller than the title's first line:
                // it is raised so their middles meet.
                ListBullet(
                    item: item, icon: bullet, slots: slots, lifted: slideTravel != nil,
                    onTap: tapAction.map { action in { run(action) } },
                    onFrame: { [bulletZone] in bulletZone.frame = $0 })
                    .padding(.top, -Theme.scaled(2.5))
                    .padding(.trailing, 4)
            } else {
                Circle()
                    .fill(Theme.accent)
                    .frame(width: 8, height: 8)
                    .shadow(color: Theme.accent.opacity(0.7), radius: 4)
                    .opacity(item.unread ? 1 : 0)
                    .frame(width: Self.gutter, alignment: .leading)
                    .padding(.top, Theme.scaled(5))
            }
            // A time in its own column, then the picture (ListRichViews.swift).
            if let leadSlot {
                ListLeadColumn(lead: item.lead, slot: leadSlot)
                    .padding(.top, Theme.scaled(1.5))
                    .padding(.trailing, 10)
            }
            if let thumb = item.image {
                ListThumbnail(thumb: thumb, points: thumbSide).padding(.trailing, 10)
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if !journal, let symbol = RichIcon.listSymbol(item.icon) {
                        Image(systemName: symbol)
                            .font(.system(size: Theme.scaled(11)))
                            .foregroundStyle(Theme.mark(item.tone))
                            .accessibilityHidden(true)
                    }
                    Text(verbatim: item.title)
                        .font(.system(
                            size: Theme.scaled(item.mono ? 13 : 14),
                            weight: item.unread ? .bold : (journal ? .medium : .semibold),
                            design: item.mono ? .monospaced : .default))
                        .strikethrough(item.struck, color: Theme.faint)
                        .foregroundStyle(
                            item.struck ? Theme.faint : Theme.text.opacity(item.unread ? 1 : (decided ? 0.5 : 0.82)))
                        .lineLimit(journal ? max(2, TextSize.lines) : TextSize.lines)
                    Spacer(minLength: 6)
                    if item.flagged {
                        Image(systemName: "flag.fill")
                            .font(.system(size: Theme.scaled(10)))
                            .foregroundStyle(Theme.warn)
                    }
                    if slideTravel != nil {
                        // What letting go now would do, where no finger
                        // covers it.
                        Text(verbatim: slideStop?.label ?? "Leave it")
                            .font(Theme.label(10))
                            .tracking(1.1)
                            .textCase(.uppercase)
                            .foregroundStyle(slideStop.map { Theme.mark($0.tone) } ?? Theme.dim)
                            .lineLimit(TextSize.lines)
                            .fixedSize()
                    } else if let meta = item.meta, item.value == nil {
                        Text(verbatim: meta).font(Theme.mono(11)).foregroundStyle(Theme.dim).lineLimit(1).fixedSize()
                    }
                    if opens, slideTravel == nil, item.value == nil {
                        Image(systemName: "chevron.right")
                            .font(.system(size: Theme.scaled(10), weight: .semibold))
                            .foregroundStyle(Theme.faint)
                            .accessibilityHidden(true)
                    }
                }
                if item.subtitle != nil || item.badge != nil || pending != nil {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        if let subtitle = item.subtitle {
                            Text(verbatim: subtitle).font(Theme.body(12)).foregroundStyle(Theme.text.opacity(0.9)).lineLimit(TextSize.lines)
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
            // The words step back, still readable, while the bullet is
            // out on its track.
            .opacity(slideTravel == nil ? 1 : 0.6)
            // A figure at the far end, with the row's meta over it; the
            // chevron of a row that opens a sheet comes after it.
            if let value = item.value {
                ListValueColumn(meta: item.meta, value: value, detail: item.valueDetail, tone: item.tone)
                    .padding(.leading, 8)
                    .opacity(slideTravel == nil ? 1 : 0.6)
                if opens, slideTravel == nil {
                    Image(systemName: "chevron.right")
                        .font(.system(size: Theme.scaled(10), weight: .semibold))
                        .foregroundStyle(Theme.faint)
                        .padding(.leading, 6)
                        .padding(.top, Theme.scaled(4))
                        .accessibilityHidden(true)
                }
            }
        }
        // As wide as the row in every row, so that bars can be compared.
        if let bar = item.bar { ListBarView(bar: bar).padding(.leading, journal ? 0 : Self.gutter).padding(.top, -Theme.scaled(3)) }
      }
        .padding(.vertical, journal ? 7 : 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(hovering ? Theme.accent.opacity(0.05) : Color.clear)
        .contentShape(Rectangle())
    }

    private func chip(_ text: String, tint: Color) -> some View {
        Text(text.capitals)
            .font(Theme.label(9))
            .tracking(1.1)
            .lineLimit(TextSize.lines)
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
                            face(action).frame(width: buttonWidth).fixedSize(horizontal: true, vertical: false)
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

    /// Icon over label, dark on the tone's color. A row of one line (a
    /// journal bullet) is too low for both: there the icon alone, or the
    /// label when the action has no icon.
    private func face(_ action: ListAction) -> some View {
        let label = Text(verbatim: action.label)
            .font(.system(size: Theme.scaled(10), weight: .semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
        return ViewThatFits(in: .vertical) {
            VStack(spacing: 4) {
                ListIconView(name: action.icon, tint: Theme.void, size: 24)
                label
            }
            if ListGlyph.named(action.icon) != nil || ListIcon.symbol(action.icon) != nil {
                ListIconView(name: action.icon, tint: Theme.void, size: 20)
            } else {
                label
            }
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
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { Measure.set(&hoverWidth, to: $0, site: "list hover bar width") }
    }
    #endif
}

// MARK: Details

/// Everything about one row, with its actions as buttons.
struct ListDetailSheet: View {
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
    /// How tall all of it is, once measured.
    @State private var contentHeight: CGFloat?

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
                            if let lead = item.lead { Text(verbatim: lead).font(Theme.mono(11)).foregroundStyle(Theme.dim) }
                            if let meta = item.meta { Text(verbatim: meta).font(Theme.mono(11)).foregroundStyle(Theme.dim) }
                            if let value = item.value {
                                Text(verbatim: [value, item.valueDetail].compactMap { $0 }.joined(separator: " \u{00B7} "))
                                    .font(Theme.mono(11)).foregroundStyle(Theme.text.opacity(0.9))
                            }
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
                    MarkdownView(text: detail, size: 14).readingWidth()
                } else if let preview = item.preview {
                    Text(verbatim: preview)
                        .font(Theme.body(14))
                        .foregroundStyle(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .readingWidth()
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
                            HUDTileButton(
                                title: action.label, symbol: ListIcon.symbol(action.icon), tint: Theme.mark(action.tone)
                            ) { run(action) }
                        }
                    }
                    .padding(.top, 4)
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { Measure.set(&contentHeight, to: $0, site: "list details height") }
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(Theme.void.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .detailSheet(content: contentHeight)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Details: \(item.title)")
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
