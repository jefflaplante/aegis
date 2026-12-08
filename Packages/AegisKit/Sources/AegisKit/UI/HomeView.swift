import AegisCore
import SwiftUI

/// The default screen: the time, a board of tiles, and anything else the
/// agent has pinned. The app ships the tiles; the agent fills, redesigns,
/// reorders, adds and hides them (see `HomeBoard`), so the screen is
/// customized by asking.
struct HomeView: View {
    @ObservedObject var model: AppModel

    private var tiles: [HomeTile] { model.homeTiles }
    /// The tile a dragged one is over.
    @State private var dropTarget: String?
    private var pinned: [SurfaceWidget] { HomeBoard.pinned(widgets: model.surface.widgets) }

    var body: some View {
        // The clock is this device's own: the view is re-evaluated by the
        // system at the top of every minute, with or without a gateway, so
        // the time changes exactly when the minute does. Tile ages are
        // recomputed on the same tick.
        TimelineView(.everyMinute) { context in
            // The time and date stay put; only the tiles scroll under them.
            VStack(alignment: .leading, spacing: 16) {
                header(now: context.date)
                homeUndoBar
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 16) {
                        // As many columns as fit at a width that shows a small
                        // table or a few lines without cutting them off; a
                        // tile takes the columns the agent gave it. No gaps:
                        // a row that is not full is widened to the edge, and
                        // every tile is as tall as the tallest in its row.
                        SpanGridLayout(
                            wanted: nil, minCell: Theme.scaled(CGFloat(HomeBoard.minTileWidth)), cap: 12, spacing: 14,
                            spans: tiles.map { Optional($0.span) }
                        ) {
                            ForEach(tiles) { tile in
                                tileView(tile, now: context.date)
                                    // Scenes inside a tile get two columns per
                                    // column of the board the tile covers.
                                    .environment(\.sceneMaxColumns, 2 * tile.span)
                                    .overlay(
                                        ChamferedRect(cut: 12)
                                            .strokeBorder(Theme.accent, lineWidth: 2)
                                            .opacity(dropTarget == tile.id ? 1 : 0)
                                            .allowsHitTesting(false))
                                    .dropDestination(for: String.self) { dropped, _ in
                                        dropTarget = nil
                                        // Only another tile's header: any text
                                        // can be dropped here.
                                        guard !model.kiosk, let id = dropped.first, id != tile.id,
                                              tiles.contains(where: { $0.id == id })
                                        else { return false }
                                        model.moveHomeTile(id, onto: tile.id)
                                        return true
                                    } isTargeted: { over in
                                        if over { dropTarget = tile.id } else if dropTarget == tile.id { dropTarget = nil }
                                    }
                                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
                            }
                        }
                        if !model.kiosk, !model.homeDismissedBuiltIns.isEmpty || !model.homeOrder.isEmpty {
                            HStack(spacing: 10) {
                                if !model.homeDismissedBuiltIns.isEmpty {
                                    HUDButton(title: "Show closed tiles (\(model.homeDismissedBuiltIns.count))", tint: Theme.dim) {
                                        model.restoreDismissedHomeTiles()
                                    }
                                    .fixedSize()
                                }
                                if !model.homeOrder.isEmpty {
                                    HUDButton(title: "Reset tile order", tint: Theme.dim) { model.resetHomeOrder() }
                                        .fixedSize()
                                }
                            }
                        }
                        if !pinned.isEmpty {
                            HUDLabel(text: "Pinned", color: Theme.faint)
                                .padding(.top, 4)
                            SpanGridLayout(wanted: nil, minCell: 250, cap: 6, spacing: 14, spans: []) {
                                ForEach(pinned) { widget in
                                    HUDPanel(title: widget.title ?? widget.id, padding: 12, fillHeight: true) {
                                        scene(widget)
                                    }
                                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
                                }
                            }
                        }
                    }
                    .padding(.bottom, 12)
                }
            }
        }
        // Pinned widgets are small: scenes inside them get two columns.
        .environment(\.sceneMaxColumns, 2)
    }

    @ViewBuilder
    private var homeUndoBar: some View {
        if let undo = model.homeUndo {
            HStack(spacing: 10) {
                HUDLabel(
                    text: undo.returns ? "Closed \(undo.title) until its next update" : "Closed \(undo.title)",
                    color: Theme.dim, size: 10)
                HUDButton(title: "Undo") { model.undoHomeClose() }
                    .fixedSize()
                Spacer(minLength: 0)
            }
            .transition(.opacity)
        }
    }

    // MARK: Header

    private func header(now: Date) -> some View {
        let time = Text(now, format: .dateTime.hour().minute())
            .font(Theme.display(46))
            .foregroundStyle(Theme.text)
            .monospacedDigit()
            .lineLimit(1)
            .fixedSize()
        let date = HUDLabel(
            text: now.formatted(.dateTime.weekday(.wide).month(.wide).day()),
            color: Theme.dim, size: 11)
            .fixedSize()
        // Use the widest arrangement that fits. The column can get narrow
        // (a phone, a large text size, the activity pane open), and the
        // canvas button must never be the thing that gets pushed out of
        // view, so the last arrangement puts everything on its own line.
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .lastTextBaseline, spacing: 14) {
                time
                date
                Spacer(minLength: 8)
                canvasButton
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .center, spacing: 12) {
                    time
                    Spacer(minLength: 8)
                    canvasButton
                }
                date
            }
            VStack(alignment: .leading, spacing: 6) {
                time
                date
                canvasButton
            }
        }
    }

    @ViewBuilder
    private var canvasButton: some View {
        if model.surface.canvas != nil, !model.canvasPresented, !model.kiosk {
            HUDButton(title: "Open canvas") { model.canvasPresented = true }
                .fixedSize()
        }
    }

    // MARK: Tiles

    /// What a filled tile says about its freshness: how long ago it
    /// changed and, when the gateway refreshes it, how often.
    private func freshness(_ widget: SurfaceWidget, now: Date) -> String? {
        let age = HomeBoard.age(updatedAt: widget.updatedAt, now: now)
        guard let every = widget.refresh?.every, !every.isEmpty else { return age }
        // An interval reads well as is; a cron expression does not.
        let cadence = every.contains(" ") ? "auto" : "/ \(every)"
        return [age, cadence].compactMap { $0 }.joined(separator: " ")
    }

    @ViewBuilder
    private func tileView(_ tile: HomeTile, now: Date) -> some View {
        let folded = model.homeCollapsed.contains(tile.id)
        // Click the title to fold a tile, drag it to move the tile. Kiosk
        // mode has no controls.
        let toggle: (() -> Void)? = model.kiosk ? nil : { model.toggleHomeTile(tile.id) }
        let drag: String? = model.kiosk ? nil : tile.id
        if tile.id == "system" {
            HUDPanel(title: tile.title, padding: 12, fillHeight: true, collapsed: folded, onToggle: toggle, dragID: drag) {
                VStack(alignment: .leading, spacing: 10) {
                    systemRows
                    if let widget = tile.widget {
                        Rectangle().fill(Theme.line).frame(height: 1)
                        scene(widget)
                    }
                }
            }
        } else if let widget = tile.widget {
            HUDPanel(
                title: tile.title, trailing: freshness(widget, now: now), padding: 12, fillHeight: true,
                onClose: closer(tile), collapsed: folded, onToggle: toggle, dragID: drag
            ) { scene(widget) }
        } else {
            HUDPanel(
                title: tile.title, trailing: "empty", tint: Theme.dim, padding: 12, fillHeight: true,
                onClose: closer(tile), collapsed: folded, onToggle: toggle, dragID: drag
            ) {
                Text("Nothing here yet. Ask \(model.assistantName) to fill this tile and keep it up to date, or to replace it.")
                    .font(Theme.body(12))
                    .foregroundStyle(Theme.faint)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: 54, alignment: .topLeading)
            }
        }
    }

    /// The x on a tile. None in kiosk mode, which has no controls, and
    /// none on the tile that always stays.
    private func closer(_ tile: HomeTile) -> (() -> Void)? {
        guard !model.kiosk, HomeBoard.canDismiss(tile) else { return nil }
        return { model.closeHomeTile(tile) }
    }

    @ViewBuilder
    private func scene(_ widget: SurfaceWidget) -> some View {
        if let root = SceneNode(widget.root) {
            SceneNodeView(node: root) { actionID in
                model.activate(actionID: actionID, widgetID: widget.id)
            }
            // Checklists can be ticked on the gateway's home tiles.
            .environment(\.sceneCheck, model.home.widgets.contains { $0.id == widget.id }
                ? { itemID, done in model.checkHomeItem(widgetID: widget.id, itemID: itemID, done: done) }
                : nil)
        }
    }

    // MARK: System tile (known to this device, no gateway needed)

    private var systemRows: some View {
        VStack(alignment: .leading, spacing: 7) {
            systemRow("Gateway", gateway.text, gateway.color)
            systemRow("Tailnet", tailnet.text, tailnet.color)
            systemRow("Home", homeStatus, Theme.dim)
            systemRow("Canvas", canvasStatus, Theme.dim)
        }
    }

    private func systemRow(_ key: String, _ value: String, _ color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            HUDLabel(text: key, color: Theme.faint, size: 9)
            Spacer(minLength: 8)
            Text(value)
                .font(Theme.mono(11))
                .foregroundStyle(color)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .accessibilityElement(children: .combine)
    }

    /// Whether the tiles on screen are the gateway's current ones or the
    /// copy this device kept from last time.
    private var homeStatus: String {
        if model.home.rev > 0 { return "in sync" }
        return model.home.widgets.isEmpty ? "nothing saved yet" : "from last session"
    }

    /// Whether there is a canvas to open. The gateway keeps a canvas in
    /// memory with the conversation, so restarting the gateway or starting
    /// a new conversation leaves none until the agent draws again.
    private var canvasStatus: String {
        guard model.surface.canvas != nil else { return "nothing drawn" }
        return model.canvasPresented ? "open" : "closed"
    }

    private var gateway: (text: String, color: Color) {
        switch model.connection {
        case .online: return ("online", Theme.ok)
        case .connecting: return ("connecting", Theme.info)
        case .retrying(let reason): return (reason, Theme.warn)
        case .failed(let reason): return (reason, Theme.crit)
        case .idle: return ("standby", Theme.dim)
        }
    }

    private var tailnet: (text: String, color: Color) {
        switch model.tailnet {
        case .off: return ("off", Theme.dim)
        case .unavailable: return ("not in this build", Theme.dim)
        case .starting: return ("starting", Theme.info)
        case .needsLogin: return ("needs approval", Theme.warn)
        case .running(let address): return (address ?? "connected", Theme.accent)
        case .failed(let reason): return (reason, Theme.crit)
        }
    }
}
