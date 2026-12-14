import AegisCore
import SwiftUI

/// The default screen: the time, a board of tiles, and anything else the
/// agent has pinned. The app ships the tiles; the agent fills, redesigns,
/// reorders, adds and hides them (see `HomeBoard`), so the screen is
/// customized by asking.
///
/// It does not watch the model. The model says it changed for every tool
/// call, every thread's state and every notice, and a home screen of many
/// tiles built and laid out again for each of those kept the main thread
/// from anything else while a reply streamed. It is built again when what
/// it shows changes (`HomeInputs`), when its own state does, and every
/// minute. Tiles that follow something by themselves (a device, a camera)
/// watch that themselves.
struct HomeView: View, Equatable {
    /// Read when the view is built, and asked to do things. Not watched.
    let model: AppModel
    /// What of the model this view shows, as it was when the view was
    /// made: the view is built again when it differs.
    private let inputs: HomeInputs

    init(model: AppModel) {
        self.model = model
        inputs = HomeInputs(model)
    }

    nonisolated static func == (lhs: HomeView, rhs: HomeView) -> Bool {
        lhs.model === rhs.model && lhs.inputs == rhs.inputs
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Compact on a phone (and a narrow iPad split): the header is drawn
    /// small there, to leave the height to the tiles.
    @Environment(\.horizontalSizeClass) private var widthClass

    /// The tile a dragged one is over.
    @State private var dropTarget: String?
    /// The page the pager is scrolled to (more than one page only). Kept in
    /// step with the model's page in view both ways: a swipe sets the
    /// model's, the strip and the keys set the model's and this follows.
    @State private var scrolledPage: String?
    private var pinned: [SurfaceWidget] { HomeBoard.pinned(widgets: model.surface.widgets) }

    var body: some View {
        // The clock is this device's own: the view is built again at the
        // top of every minute, with or without a gateway, so the time
        // changes exactly when the minute does. Tile ages are recomputed on
        // the same tick. Not a TimelineView: see Ticking.
        Ticking(every: 60) { now in
            let _ = Perf.count(.viewBodies, label: .home)
            let board = model.homeBoard
            // The time and date stay put; only the tiles scroll under them,
            // and with pages, only the tiles move sideways.
            VStack(alignment: .leading, spacing: widthClass == .compact ? 10 : 16) {
                header(now: now)
                homeUndoBar
                if !model.memberAccess.homeScreen {
                    // A household member the owner gave no home screen.
                    memberNote(MemberHome.unavailableText)
                    Spacer(minLength: 0)
                } else if model.memberAccess.isMember, board.allSatisfy({ $0.tiles.isEmpty }), pinned.isEmpty {
                    // A member's home is only their own tiles and shared
                    // ones; an empty snapshot clears it.
                    memberNote(MemberHome.emptyText(assistant: model.assistantName))
                    Spacer(minLength: 0)
                } else if board.count > 1 {
                    HomePageStrip(pages: board, current: model.homePageInView.id) { id in
                        model.showHomePage(id)
                    }
                    pager(board, now: now)
                } else {
                    // One page: exactly the home screen from before pages.
                    page(board.first?.tiles ?? [], targets: [], showsPinned: true, now: now)
                }
            }
        }
        // Pinned widgets are small: scenes inside them get two columns.
        .environment(\.sceneMaxColumns, 2)
    }

    // MARK: Pages

    /// The pages side by side, one in view: swipe (touch, or two fingers on
    /// a trackpad) or use the strip or the keys to move. A page scrolls
    /// vertically by itself. Controls in a tile that follow a drag from its
    /// first touch (sliders, steppers, buttons) keep the touches that start
    /// on them, as they do inside the vertical scroll; a swipe that starts
    /// anywhere else turns the page.
    private func pager(_ board: [HomePageTiles], now: Date) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 0) {
                ForEach(board) { entry in
                    // Pinned widgets are not home tiles: they stay with the
                    // first page.
                    page(entry.tiles, targets: targets(from: entry, in: board), showsPinned: entry.number == 1, now: now)
                        .containerRelativeFrame(.horizontal)
                        // Every page is laid out and has "appeared": this
                        // is how a tile knows it is not the one shown.
                        // The pager's own position decides, so a page
                        // it landed on by itself is not taken for hidden.
                        .environment(\.homePageInView, HomePages.shows(
                            entry.id, scrolled: scrolledPage, wanted: model.homePageInView.id,
                            pages: board.map(\.id)))
                        .accessibilityElement(children: .contain)
                        .accessibilityLabel(entry.spokenName)
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $scrolledPage)
        .onAppear { scrolledPage = model.homePageInView.id }
        // A window or display that changed size can leave the pager naming
        // no page: it goes back to the one this device means to show.
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { _ in
            if scrolledPage == nil { scrolledPage = model.homePageInView.id }
        }
        .onChange(of: scrolledPage) { _, shown in
            if let shown { return model.showHomePage(shown) }
            // Naming no page for any other reason: put back once the
            // pager has finished what it was doing, so that every page
            // does not go on counting as in view.
            DispatchQueue.main.async {
                if scrolledPage == nil { scrolledPage = model.homePageInView.id }
            }
        }
        .onChange(of: model.homePageInView.id) { _, wanted in
            if let entry = board.first(where: { $0.id == wanted }) { HomePageStrip.announce(entry) }
            guard scrolledPage != wanted else { return }
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.3)) { scrolledPage = wanted }
        }
    }

    /// One page of tiles, scrolling vertically when they do not fit.
    /// `targets` are the pages a tile on this one can be moved to.
    private func page(_ tiles: [HomeTile], targets: [HomePageTiles], showsPinned: Bool, now: Date) -> some View {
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
                        tileView(tile, now: now, menu: pageMenu(for: tile, targets: targets))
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
                                // Only another tile's header, and only one
                                // on this page: any text can be dropped here,
                                // and a drag does not cross pages.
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
                if showsPinned, !pinned.isEmpty {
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

    private func memberNote(_ text: String) -> some View {
        Text(verbatim: text)
            .font(Theme.body(12))
            .foregroundStyle(Theme.faint)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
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

    @ViewBuilder
    private func header(now: Date) -> some View {
        if widthClass == .compact { compactHeader(now: now) } else { wideHeader(now: now) }
    }

    /// The header on a phone: the status bar already shows the time, so
    /// the clock is small, with a short date under it and the buttons
    /// beside it, all in one row as tall as a button.
    private func compactHeader(now: Date) -> some View {
        let time = Text(now, format: .dateTime.hour().minute())
            .font(Theme.display(24))
            .foregroundStyle(Theme.text)
            .monospacedDigit()
            .lineLimit(1)
            .fixedSize()
        let date = HUDLabel(
            text: now.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()),
            color: Theme.dim, size: 10)
            .fixedSize()
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 1) {
                    time
                    date
                }
                Spacer(minLength: 8)
                canvasButton
            }
            // A small phone or a large text size: the buttons get their
            // own line.
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .lastTextBaseline, spacing: 10) {
                    time
                    date
                }
                canvasButton
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func wideHeader(now: Date) -> some View {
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

    /// The Canvas button (when the agent drew a canvas and it is closed,
    /// or the gateway lists saved views) and the household space (when the
    /// gateway offers it). No canvas button on a wall display.
    @ViewBuilder
    private var canvasButton: some View {
        let canvas = CanvasButton.shown(model)
        let household = model.householdAvailable
        if canvas || household {
            HStack(spacing: 8) {
                if household { HouseholdButton(model: model) }
                if canvas { CanvasButton(model: model) }
            }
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
    private func tileView(_ tile: HomeTile, now: Date, menu: PanelMenu?) -> some View {
        let _ = Perf.count(.viewBodies, label: .tile)
        let folded = model.homeCollapsed.contains(tile.id)
        // Click the title to fold a tile, drag it to move the tile. Kiosk
        // mode has no controls.
        let toggle: (() -> Void)? = model.kiosk ? nil : { model.toggleHomeTile(tile.id) }
        let drag: String? = model.kiosk ? nil : tile.id
        if tile.id == "system" {
            HUDPanel(
                title: tile.title, padding: 12, fillHeight: true, collapsed: folded, onToggle: toggle, dragID: drag,
                menu: menu
            ) {
                // Connection details are behind the status badges by the
                // assistant's name; this tile is the agent's to fill.
                if let widget = tile.widget {
                    scene(widget)
                } else {
                    Text("Ask \(model.assistantName) to show the gateway host here: version, uptime, load, memory, disk. Connection details are behind the status badges.")
                        .font(Theme.body(12))
                        .foregroundStyle(Theme.faint)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, minHeight: 54, alignment: .topLeading)
                }
            }
        } else if let widget = tile.widget, model.isSharedHomeTile(tile) {
            // The owner's tile, shared with this member: read-only, marked
            // as shared. Closing it hides it on this device only.
            HUDPanel(
                title: tile.title, trailing: ["shared", freshness(widget, now: now)].compactMap { $0 }.joined(separator: " "),
                tint: Theme.info, padding: 12, fillHeight: true,
                onClose: closer(tile), collapsed: folded, onToggle: toggle, dragID: drag, menu: nil
            ) {
                VStack(alignment: .leading, spacing: 8) {
                    // The gateway refused a change to this tile.
                    if let notice = model.tileNotices[tile.id] {
                        Text(verbatim: notice)
                            .font(Theme.body(11))
                            .foregroundStyle(Theme.warn)
                            .fixedSize(horizontal: false, vertical: true)
                            .transition(.opacity)
                    }
                    scene(widget, shared: true)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("\(tile.title), shared by the owner, read-only")
        } else if let widget = tile.widget {
            HUDPanel(
                title: tile.title, trailing: freshness(widget, now: now), padding: 12, fillHeight: true,
                onClose: closer(tile), collapsed: folded, onToggle: toggle, dragID: drag, menu: menu
            ) { scene(widget) }
        } else {
            HUDPanel(
                title: tile.title, trailing: "empty", tint: Theme.dim, padding: 12, fillHeight: true,
                onClose: closer(tile), collapsed: folded, onToggle: toggle, dragID: drag, menu: menu
            ) {
                Text("Nothing here yet. Ask \(model.assistantName) to fill this tile and keep it up to date, or to replace it.")
                    .font(Theme.body(12))
                    .foregroundStyle(Theme.faint)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: 54, alignment: .topLeading)
            }
        }
    }

    /// The pages a tile on `here` can be moved to: the others, and only
    /// with a live connection (or the demo), not on a wall display.
    private func targets(from here: HomePageTiles, in board: [HomePageTiles]) -> [HomePageTiles] {
        guard model.canMoveHomeTiles else { return [] }
        return board.filter { $0.id != here.id }
    }

    /// A tile's "Move to page" menu. Built-in tiles too: the gateway
    /// records where they go.
    private func pageMenu(for tile: HomeTile, targets: [HomePageTiles]) -> PanelMenu? {
        guard !targets.isEmpty else { return nil }
        let items = targets.map { target in
            PanelMenu.Item(id: target.id, label: "\(target.number)  \(target.page.name)") {
                model.moveHomeTile(tile.id, toPage: target.id)
            }
        }
        return PanelMenu(title: "Move to page", items: items)
    }

    /// The x on a tile. None in kiosk mode, which has no controls, and
    /// none on the tile that always stays.
    private func closer(_ tile: HomeTile) -> (() -> Void)? {
        guard !model.kiosk, HomeBoard.canDismiss(tile) else { return nil }
        return { model.closeHomeTile(tile) }
    }

    /// A tile's scene. On a shared tile (`shared`) checklists cannot be
    /// ticked and actions are disabled: the gateway refuses both. A list's
    /// actions run on the owner's tiles when the gateway takes them
    /// (`sceneListLive`), and on this device only in the demo.
    @ViewBuilder
    private func scene(_ widget: SurfaceWidget, shared: Bool = false) -> some View {
        if let root = SceneNode(widget.root) {
            SceneNodeView(node: root)
                .equatable()
                .environment(\.sceneAction, shared ? nil : SceneAction(model: model, widgetID: widget.id))
            // Checklists can be ticked on the gateway's home tiles.
            .environment(\.sceneCheck, !shared && model.home.widgets.contains { $0.id == widget.id }
                ? { itemID, done in model.checkHomeItem(widgetID: widget.id, itemID: itemID, done: done) }
                : nil)
            .environment(\.sceneActionsEnabled, !shared)
            .environment(\.sceneListActions, model.demoActive && !shared)
            .environment(\.sceneListLive, !shared && model.listActionsOffered
                && model.home.widgets.contains { $0.id == widget.id } ? model.listLive(widgetID: widget.id) : nil)
        }
    }
}

private struct HomePageInViewKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    /// Whether the home page a view is on is the one the pager shows (see
    /// `HomePages.shows`). The
    /// pager keeps every page laid out side by side, so the tiles of a
    /// page scrolled away have appeared like any other: work that repeats
    /// (a camera's pictures, an animation) asks this as well. True for the
    /// only page of a home screen and for anything not on a home page (the
    /// canvas, a sheet).
    var homePageInView: Bool {
        get { self[HomePageInViewKey.self] }
        set { self[HomePageInViewKey.self] = newValue }
    }
}

/// Everything of the model that the home screen shows. A view of the home
/// screen that reads something else of the model's must add it here, or it
/// will show the old value until something listed changes.
struct HomeInputs: Equatable {
    let home: SurfaceState
    let board: [HomePageTiles]
    let pageInView: HomePage
    let pinned: [SurfaceWidget]
    let order: [String]
    let collapsed: Set<String>
    let dismissed: Set<String>
    let undo: HomeUndo?
    let notices: [String: String]
    let lists: ListOutbox
    let listActions: Bool
    let canMove: Bool
    let access: MemberAccess
    let household: Bool
    let assistant: String
    let kiosk: Bool
    let demo: Bool

    @MainActor
    init(_ model: AppModel) {
        home = model.home
        board = model.homeBoard
        pageInView = model.homePageInView
        pinned = HomeBoard.pinned(widgets: model.surface.widgets)
        order = model.homeOrder
        collapsed = model.homeCollapsed
        dismissed = model.homeDismissedBuiltIns
        undo = model.homeUndo
        notices = model.tileNotices
        lists = model.listOutbox
        listActions = model.listActionsOffered
        canMove = model.canMoveHomeTiles
        access = model.memberAccess
        household = model.householdAvailable
        assistant = model.assistantName
        kiosk = model.kiosk
        demo = model.demoActive
    }
}
