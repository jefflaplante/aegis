import AegisCore
import AegisScene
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
    /// The page wheel (see `HomePageWheelOverlay`). Held here and
    /// watched by the pill, the wheel and the title, not by this view.
    @State private var wheel = HomePageWheelModel()
    /// Counts the pages opened from the wheel: each has its tiles come in.
    @State private var wheelArrivals = 0
    /// The visible height of a page of tiles (every page is as tall). On a
    /// phone-width board a tile that scrolls is held to part of it.
    @State private var pageHeight: CGFloat?
    /// The pages drawn with their tiles. The others hold their place in the
    /// pager and nothing else (`keepPagesBuilt`).
    @State private var builtPages: Set<String> = []
    /// A page being built ahead of its turn, and how many of its tiles are
    /// in so far.
    @State private var underWay: (page: String, tiles: Int)?
    /// Pages with something on them that would be lost with their views
    /// (`HomePageStaysKey`): never taken down.
    @State private var stayingPages: Set<String> = []
    private var pinned: [SurfaceWidget] { HomeBoard.pinned(widgets: model.surface.widgets) }

    var body: some View {
        let _ = HangTrail.shared.drawn("HomeView")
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
                refreshBar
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
                    #if os(macOS)
                    // The Mac has the room for every page in the strip, and
                    // the wheel at the right edge as well.
                    HomePageStrip(
                        pages: board, current: model.homePageInView.id,
                        select: { id in model.showHomePage(id) },
                        resettable: model.homePagesPlacedByHand,
                        reset: { id in model.resetHomePage(id) })
                    #else
                    // The page in view is the title, the rest are on the
                    // wheel at the right edge.
                    HomePageTitle(pages: board, current: model.homePageInView.id, wheel: wheel)
                        .anchorPreference(key: HomePageWheelFramesKey.self, value: .bounds) {
                            HomePageWheelFrames(title: $0)
                        }
                    #endif
                    pager(board, now: now)
                        .modifier(HomePageArrival(count: wheelArrivals, reduceMotion: reduceMotion))
                        .anchorPreference(key: HomePageWheelFramesKey.self, value: .bounds) {
                            HomePageWheelFrames(tiles: $0)
                        }
                } else {
                    // One page: exactly the home screen from before pages.
                    page(
                        board.first?.tiles ?? [], id: board.first?.id ?? model.homePageInView.id,
                        layout: board.first?.page.layout, targets: [], showsPinned: true, now: now)
                }
            }
            .overlayPreferenceValue(HomePageWheelFramesKey.self) { frames in
                if board.count > 1, let tiles = frames.tiles {
                    GeometryReader { geo in
                        HomePageWheelOverlay(
                            pages: board, current: model.homePageInView.id, wheel: wheel,
                            title: frames.title.map { geo[$0] }, tiles: geo[tiles],
                            toScreenEdge: wheelToScreenEdge,
                            demo: model.demoMode ? HomePageWheelDemo.parse(ProcessInfo.processInfo.arguments) : nil
                        ) { id in
                            openFromWheel(id)
                        }
                    }
                }
            }
        }
        // Pinned widgets are small: scenes inside them get two columns.
        .environment(\.sceneMaxColumns, 2)
    }

    /// Whether the home screen reaches across the screen, with a margin
    /// (a phone, a narrow iPad): the wheel then comes from the screen's
    /// edge. Otherwise it is the tiles' column's (a wide iPad, a Mac).
    private var wheelToScreenEdge: Bool {
        #if os(iOS)
        PhoneLayout.applies || widthClass == .compact
        #else
        false
        #endif
    }

    /// The wheel let go on a page. The pager is put on it at once: turning
    /// there would run through every page between. The tiles come in
    /// instead (`HomePageArrival`).
    private func openFromWheel(_ id: String) {
        guard id != model.homePageInView.id else { return }
        PagerLog.note("wheel: picked \(id)")
        var now = Transaction()
        now.disablesAnimations = true
        withTransaction(now) { scrolledPage = id }
        model.showHomePage(id)
        wheelArrivals += 1
    }

    // MARK: Pages

    /// The pages side by side, one in view: swipe (touch, or two fingers on
    /// a trackpad) or use the strip or the keys to move. A page scrolls
    /// vertically by itself. Controls in a tile that follow a drag from its
    /// first touch (sliders, steppers, buttons) keep the touches that start
    /// on them, as they do inside the vertical scroll; a swipe that starts
    /// anywhere else turns the page.
    private func pager(_ board: [HomePageTiles], now: Date) -> some View {
        ScrollViewReader { proxy in
            pagerScroll(board, now: now)
                // The model's page in view is the one drawn. A pager that
                // changes width (the window, the conversation or the canvas
                // beside it) keeps its offset in points, which is another
                // page at the new width, and says nothing about it: it is
                // put back on the model's page once it has its new size.
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                    PagerLog.note("pager: width now \(String(format: "%.1f", width)), back to \(model.homePageInView.id)")
                    DispatchQueue.main.async {
                        let wanted = model.homePageInView.id
                        if scrolledPage != wanted { scrolledPage = wanted }
                        proxy.scrollTo(wanted, anchor: .leading)
                    }
                }
                // The page drawn is the page the strip marks whenever the
                // pager is at rest. A turn it was told to make can end early
                // (a touch on the pager stops it) with `scrolledPage` already
                // naming the new page and nothing reported: the strip marked
                // one page over the tiles of another until the next turn.
                .modifier(PagerAtRest(rested: { drawn, byHand in
                    let wanted = model.homePageInView.id
                    switch HomePages.atRest(drawn: drawn, wanted: wanted, pages: board.map(\.id), byHand: byHand) {
                    case .inStep: break
                    case .show(let id):
                        scrolledPage = id
                        model.showHomePage(id)
                    case .scroll(let id):
                        if scrolledPage != id { scrolledPage = id }
                        proxy.scrollTo(id, anchor: .leading)
                    }
                }, caught: { nearest in
                    guard board.indices.contains(nearest) else { return }
                    let id = board[nearest].id
                    withAnimation(.snappy(duration: 0.3)) { proxy.scrollTo(id, anchor: .leading) }
                    if scrolledPage != id { scrolledPage = id }
                    if model.homePageInView.id != id { model.showHomePage(id) }
                }, count: board.count))
        }
    }

    private func pagerScroll(_ board: [HomePageTiles], now: Date) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 0) {
                ForEach(board) { entry in
                    Group {
                        if isBuilt(entry.id) {
                            // Pinned widgets are not home tiles: they stay
                            // with the first page.
                            page(
                                isWhole(entry.id) ? entry.tiles : Array(entry.tiles.prefix(underWay?.tiles ?? 0)),
                                id: entry.id, layout: entry.page.layout,
                                targets: targets(from: entry, in: board), showsPinned: entry.number == 1, now: now)
                                .onPreferenceChange(HomePageStaysKey.self) { stays in
                                    // Handed on: the change is told in the
                                    // middle of an update of the views.
                                    DispatchQueue.main.async {
                                        if stays { stayingPages.insert(entry.id) } else { stayingPages.remove(entry.id) }
                                    }
                                }
                        } else {
                            Color.clear
                        }
                    }
                        .containerRelativeFrame(.horizontal)
                        // Nothing of one page drawn over another.
                        .clipped()
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .scrollView) } action: { frame in
                            PagerLog.note(
                                "page \(entry.number): x \(String(format: "%.1f", frame.minX))"
                                + " width \(String(format: "%.1f", frame.width))")
                        }
                        // The pages beside the one shown are laid out and
                        // have "appeared" too: this is how a tile knows it
                        // is not on the one shown.
                        // The pager's own position decides, so a page
                        // it landed on by itself is not taken for hidden.
                        .environment(\.homePageInView, HomePages.shows(
                            entry.id, scrolled: scrolledPage, wanted: model.homePageInView.id,
                            pages: board.map(\.id)))
                        .accessibilityElement(children: .contain)
                        .accessibilityLabel(entry.spokenName)
                        // The Nutrition page has the food log's way in. It
                        // takes its own strip under the tiles, which scroll
                        // clear of it: floating over them it hid the corner
                        // of whichever tile was last.
                        .safeAreaInset(edge: .bottom, alignment: .trailing, spacing: 0) {
                            if entry.page.name.caseInsensitiveCompare("Nutrition") == .orderedSame, !model.kiosk, model.foodOffered {
                                // A bar across the page with its own ground:
                                // tiles pass behind it and are never half
                                // covered by a button floating on them.
                                HStack {
                                    Spacer(minLength: 0)
                                    HUDButton(title: "Log food", prominent: true) { model.openFoodLog() }
                                        .fixedSize()
                                        .accessibilityLabel("Log food")
                                }
                                .padding(.top, 8)
                                .padding(.bottom, 10)
                                .padding(.trailing, 12)
                                .frame(maxWidth: .infinity)
                                .background(Theme.void)
                                .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
                            }
                        }
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $scrolledPage)
        .onAppear { scrolledPage = model.homePageInView.id }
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
            // Further than the next page: there at once, with the tiles
            // coming in as from the wheel. The pages between are not built,
            // and turning past them would show them empty.
            if HomePages.isJump(from: scrolledPage, to: wanted, pages: board.map(\.id)) {
                var now = Transaction()
                now.disablesAnimations = true
                withTransaction(now) { scrolledPage = wanted }
                wheelArrivals += 1
                return
            }
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.3)) { scrolledPage = wanted }
        }
        .task(id: PagesWanted(shown: scrolledPage ?? model.homePageInView.id, pages: board.map(\.id))) {
            await keepPagesBuilt(around: scrolledPage ?? model.homePageInView.id, pages: board)
        }
    }

    private struct PagesWanted: Equatable {
        let shown: String
        let pages: [String]
    }

    /// Whether a page is drawn with its tiles: the one shown always is,
    /// from the moment the pager or the model names it.
    private func isBuilt(_ id: String) -> Bool {
        isWhole(id) || underWay?.page == id
    }

    /// Built, and not one still taking its tiles in.
    private func isWhole(_ id: String) -> Bool {
        id == scrolledPage || id == model.homePageInView.id || builtPages.contains(id) || stayingPages.contains(id)
    }

    /// Builds the pages beside the one shown once the turn is over, a tile
    /// at a time, and takes down the ones far from it when no page has been
    /// turned for a few seconds.
    ///
    /// Every page used to stay built. A dozen pages of tiles were then laid
    /// out for each step of a resize, and held memory, for the one that is
    /// seen. Built whole, a page is a fifth of a second in which the window
    /// does not answer, right when the next turn may come.
    private func keepPagesBuilt(around shown: String, pages: [HomePageTiles]) async {
        builtPages.insert(shown)
        underWay = nil
        let beside = HomePages.neighbours(of: shown, pages: pages.map(\.id))
        do {
            try await Task.sleep(nanoseconds: 350_000_000)
            for next in beside where !isWhole(next) {
                let count = pages.first { $0.id == next }?.tiles.count ?? 0
                for tiles in 0..<count {
                    underWay = (next, tiles)
                    // Longer than a frame: what the reader does comes first.
                    try await Task.sleep(nanoseconds: 25_000_000)
                }
                builtPages.insert(next)
                underWay = nil
            }
            try await Task.sleep(nanoseconds: 5_000_000_000)
        } catch { return }
        let near = builtPages.intersection([shown] + beside)
        if builtPages != near { builtPages = near }
    }

    /// One page of tiles, scrolling vertically when they do not fit.
    /// `id` is the page's, `layout` its own layout (nil for the grid),
    /// `targets` are the pages a tile on this one can be moved to.
    private func page(
        _ all: [HomeTile], id: String, layout: PageLayout?, targets: [HomePageTiles], showsPinned: Bool, now: Date
    ) -> some View {
        let compact = widthClass == .compact
        // A tile the gateway leaves out on a phone-width board.
        let tiles = compact ? all.filter { !$0.size.hidesWhenCompact } : all
        return ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 16) {
                // As many columns as fit at a width that shows a small
                // table or a few lines without cutting them off; a
                // tile takes the columns the agent gave it. No gaps:
                // a row that is not full is widened to the edge, and
                // every tile is as tall as the tallest in its row.
                // A wide page of one plugin's tiles that each name a
                // column is stacked in columns instead (a music page).
                // A page with a layout of its own is drawn in it, and is
                // never held to the one-plugin page's two columns.
                HomePageLayout(
                    grid: SpanGridLayout(
                        wanted: nil, minCell: Theme.scaled(CGFloat(HomeBoard.minTileWidth)), cap: 12, spacing: 14,
                        spans: tiles.map { Optional($0.span) },
                        maxColumns: layout == nil ? HomeBoard.maxColumns(tileIDs: tiles.map(\.id)) : nil,
                        fixed: tiles.map(\.size.fixed), maxWidths: tiles.map(\.size.maxWidth)),
                    tileIDs: tiles.map(\.id), columns: tiles.map(\.column), pageLayout: layout,
                    sizes: tiles.map(\.size)
                ) {
                    ForEach(tiles) { tile in
                        HomeTileView(model: model, inputs: tileInputs(tile, now: now, targets: targets))
                            .equatable()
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
                let addable = model.kiosk || model.memberAccess.isMember ? [] : HomeBoard.addable.filter { item in
                    !model.homeTiles.contains { $0.id == item.id }
                }
                // With a gateway that keeps drags, the page's own reset
                // takes the place of this device's order.
                let byGateway = model.homePlacedByGateway
                let ownOrder = !byGateway && !model.homeOrder.isEmpty
                let placedByHand = model.canResetHomeLayout && all.contains { !$0.overridden.isEmpty }
                if !model.kiosk, !model.homeDismissedBuiltIns.isEmpty || ownOrder || placedByHand || !addable.isEmpty {
                    HStack(spacing: 10) {
                        ForEach(addable, id: \.id) { item in
                            HUDButton(title: "Add \(item.title)", tint: Theme.dim) { model.addHomeTile(item.id) }
                                .fixedSize()
                        }
                        if !model.homeDismissedBuiltIns.isEmpty {
                            HUDButton(title: "Show closed tiles (\(model.homeDismissedBuiltIns.count))", tint: Theme.dim) {
                                model.restoreDismissedHomeTiles()
                            }
                            .fixedSize()
                        }
                        if ownOrder {
                            HUDButton(title: "Reset tile order", tint: Theme.dim) { model.resetHomeOrder() }
                                .fixedSize()
                        }
                        if placedByHand {
                            HUDButton(title: "Reset page layout", tint: Theme.dim) { model.resetHomePage(id) }
                                .fixedSize()
                                .help("Put the tiles you placed by hand back where the rules put them")
                        }
                    }
                }
                if showsPinned, !pinned.isEmpty {
                    HUDLabel(text: "Pinned", color: Theme.faint)
                        .padding(.top, 4)
                    SpanGridLayout(wanted: nil, minCell: 250, cap: 6, spacing: 14, spans: []) {
                        ForEach(pinned) { widget in
                            HUDPanel(title: widget.title ?? widget.id, padding: 12, fillHeight: true) {
                                HomeTileScene(
                                    model: model, widget: widget, shared: false, demo: model.demoActive,
                                    onGateway: model.home.widgets.contains { $0.id == widget.id },
                                    listsOffered: model.listActionsOffered,
                                    busyActions: Set(model.pluginButtons.waiting.values
                                        .filter { $0.widgetID == widget.id }.map(\.actionID)),
                                    lists: model.listOutbox, itemStates: model.home.itemStates)
                            }
                            .transition(.opacity.combined(with: .scale(scale: 0.96)))
                        }
                    }
                }
            }
            .padding(.bottom, 12)
            // Never wider than the page: a scroll view centres content
            // wider than itself, so one tile that would not narrow (a
            // long line that does not wrap) pushed the whole page part
            // way off the screen and under the next, which looked like
            // a pager stopped between pages.
            .modifier(PageWidth())
            .environment(\.homeCompactPageHeight, compact ? pageHeight : nil)
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
            Measure.set(&pageHeight, to: height, site: "home page height")
        }
        // A tile's capture line keeps the keyboard up between lines;
        // scrolling the page puts it away.
        .scrollDismissesKeyboard(.immediately)
        #if os(iOS)
        // Pull down and let go: the tiles of this page are drawn again
        // by the gateway (the Mac's Command-R). Not on a wall display.
        .modifier(PullToRefreshTiles(model: model, page: id, enabled: !model.kiosk))
        #endif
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

    /// What a refresh of the tiles is doing (Command-R, a pull), then what
    /// it came to for a few seconds. A pull has its own spinner while it
    /// waits, so only the outcome is shown for one.
    @ViewBuilder
    private var refreshBar: some View {
        let refresh = model.tileRefresh
        if let waiting = refresh.waiting {
            if Self.showsRefreshWait {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                        .tint(Theme.accent)
                    HUDLabel(text: TileRefresh.waitingText(waiting.scope), color: Theme.dim, size: 10)
                    Spacer(minLength: 0)
                }
                .transition(.opacity)
                .accessibilityElement(children: .combine)
            }
        } else if let outcome = refresh.outcome {
            HStack(spacing: 8) {
                HUDLabel(text: outcome.text, color: outcome.failed ? Theme.warn : Theme.dim, size: 10)
                Spacer(minLength: 0)
            }
            .transition(.opacity)
        }
    }

    /// Whether the wait is drawn as a line: where there is no pull.
    private static var showsRefreshWait: Bool {
        #if os(macOS)
        true
        #else
        false
        #endif
    }

    // MARK: Header

    @ViewBuilder
    private func header(now: Date) -> some View {
        // A phone has the date in the window's header, the household space
        // and the canvas in the conversation's bar: no header here.
        if PhoneLayout.applies {
            EmptyView()
        } else if widthClass == .compact {
            compactHeader(now: now)
        } else {
            // Where the clock ends: the Mac's Ridgeline band reaches down to it.
            wideHeader(now: now)
                .background(GeometryReader { box in
                    Color.clear.preference(
                        key: HomeClockBottomKey.self, value: box.frame(in: .global).maxY)
                })
        }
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

    /// What one tile shows, for `HomeTileView` to compare.
    func tileInputs(_ tile: HomeTile, now: Date, targets: [HomePageTiles]) -> HomeTileInputs {
        let shared = tile.widget != nil && model.isSharedHomeTile(tile)
        return HomeTileInputs(
            tile: tile,
            freshness: tile.widget.flatMap { freshness($0, now: now) },
            folded: model.homeCollapsed.contains(tile.id),
            kiosk: model.kiosk,
            shared: shared,
            notice: model.tileNotices[tile.id],
            busyActions: Set(model.pluginButtons.waiting.values.filter { $0.widgetID == tile.id }.map(\.actionID)),
            targets: targets.map { HomeTileInputs.Target(id: $0.id, label: "\($0.number)  \($0.page.name)") },
            assistant: model.assistantName,
            demo: model.demoActive,
            onGateway: tile.widget.map { widget in model.home.widgets.contains { $0.id == widget.id } } ?? false,
            listsOffered: model.listActionsOffered,
            sheetsOffered: model.sheetsOffered,
            sheetButtonsOffered: model.sheetButtonsOffered,
            // This tile's rows only: with every tile's, one row's change
            // built every tile again.
            lists: model.listOutbox.only { $0 == tile.id },
            itemStates: model.home.itemStates.filter { $0.key.widgetID == tile.id },
            flapSound: tile.widget.map { SceneTree.contains(type: FlapBoardSpec.nodeType, in: $0.root) } == true
                ? model.settings.flapSound : nil,
            canReset: model.canResetHomeLayout && !tile.overridden.isEmpty,
            canRefresh: !shared && model.canRefreshTile(tile.id))
    }

    /// The pages a tile on `here` can be moved to: the others, and only
    /// with a live connection (or the demo), not on a wall display.
    private func targets(from here: HomePageTiles, in board: [HomePageTiles]) -> [HomePageTiles] {
        guard model.canMoveHomeTiles else { return [] }
        return board.filter { $0.id != here.id }
    }

}

/// Everything of the model that the home screen shows. A view of the home
/// screen that reads something else of the model's must add it here, or it
/// will show the old value until something listed changes.
struct HomeInputs: Equatable {
    /// Without the open sheets: opening one, and what it says, is not the
    /// home screen's.
    let home: SurfaceState
    let board: [HomePageTiles]
    let pageInView: HomePage
    let pinned: [SurfaceWidget]
    let order: [String]
    let collapsed: Set<String>
    let dismissed: Set<String>
    let undo: HomeUndo?
    let refresh: TileRefresh
    /// Whether drags and resets go to the gateway, and can be reset now.
    let placedByGateway: Bool
    let canReset: Bool
    let notices: [String: String]
    /// The plugin buttons whose tap is not yet answered: drawn busy.
    let buttons: PluginButtons
    let lists: ListOutbox
    let listActions: Bool
    let sheets: Bool
    let sheetButtons: Bool
    let canMove: Bool
    let access: MemberAccess
    let household: Bool
    /// Whether there is a Canvas button, and a Log food one.
    let canvasButton: Bool
    let food: Bool
    let assistant: String
    let kiosk: Bool
    let demo: Bool

    @MainActor
    init(_ model: AppModel) {
        home = model.home.withoutSheets
        board = model.homeBoard
        pageInView = model.homePageInView
        pinned = HomeBoard.pinned(widgets: model.surface.widgets)
        order = model.homeOrder
        collapsed = model.homeCollapsed
        dismissed = model.homeDismissedBuiltIns
        undo = model.homeUndo
        refresh = model.tileRefresh
        placedByGateway = model.homePlacedByGateway
        canReset = model.canResetHomeLayout
        notices = model.tileNotices
        buttons = model.pluginButtons
        lists = model.listOutbox.only { !PluginSheet.isSheet($0) }
        listActions = model.listActionsOffered
        sheets = model.sheetsOffered
        sheetButtons = model.sheetButtonsOffered
        canMove = model.canMoveHomeTiles
        access = model.memberAccess
        household = model.householdAvailable
        canvasButton = CanvasButton.shown(model)
        food = model.foodOffered
        assistant = model.assistantName
        kiosk = model.kiosk
        demo = model.demoActive
    }
}

/// Everything one home tile shows. A tile that reads something else of
/// the model's must have it added here, or it will show the old value until
/// something listed changes.
struct HomeTileInputs: Equatable {
    /// A page the tile can be moved to.
    struct Target: Equatable {
        let id: String
        let label: String
    }

    let tile: HomeTile
    /// "3 min ago / 5m", as the home screen's clock has it now.
    let freshness: String?
    let folded: Bool
    let kiosk: Bool
    /// The owner's tile, shared with this member: its buttons do nothing
    /// here, the devices granted to the member work.
    let shared: Bool
    /// The gateway refused a change to this (shared) tile.
    let notice: String?
    /// The plugin buttons on the tile whose tap is not yet answered. An
    /// input, so the tile is drawn again when the answer comes.
    let busyActions: Set<String>
    let targets: [Target]
    let assistant: String
    let demo: Bool
    /// The tile is one of the gateway's home tiles (not a built-in one
    /// the agent has not filled).
    let onGateway: Bool
    let listsOffered: Bool
    /// Whether rows and buttons that carry a sheet open it.
    let sheetsOffered: Bool
    let sheetButtonsOffered: Bool
    /// What lists in the tile show before the gateway has answered, and the
    /// gateway's states of their rows: this tile's, not the others'.
    let lists: ListOutbox
    let itemStates: [ListRowKey: ListItemState]
    /// Whether the flap sound is on, for a tile with a split-flap board on
    /// it; nil for any other tile.
    let flapSound: Bool?
    /// The tile was placed by hand and can be given back to the gateway's
    /// rules ("Reset to default").
    let canReset: Bool
    /// A plugin draws the tile and the gateway can be asked to again.
    let canRefresh: Bool
}

/// One tile of the home screen. A view of its own, compared by what it
/// shows: a change to one tile, a notice or the minute's tick builds the
/// tiles whose inputs differ, not all of them.
struct HomeTileView: View, Equatable {
    let model: AppModel
    let inputs: HomeTileInputs
    /// Ridgeline along the bottom of the now-playing tile, on this device.
    @AppStorage(RidgelineTile.nowPlayingKey) private var ridgelineInNowPlaying = true

    nonisolated static func == (lhs: HomeTileView, rhs: HomeTileView) -> Bool {
        lhs.model === rhs.model && lhs.inputs == rhs.inputs
    }

    var body: some View {
        let _ = HangTrail.shared.drawn("HomeTileView")
        let _ = Perf.count(.viewBodies, label: .tile)
        let tile = inputs.tile
        let folded = inputs.folded
        // Click the title to fold a tile, drag it to move the tile. Kiosk
        // mode has no controls.
        let toggle: (() -> Void)? = inputs.kiosk ? nil : { model.toggleHomeTile(tile.id) }
        let drag: String? = inputs.kiosk ? nil : tile.id
        if tile.id == "system" {
            HUDPanel(
                title: tile.title, padding: 12, fillHeight: true, collapsed: folded, onToggle: toggle, dragID: drag,
                menu: menu
            ) {
                // Connection details are behind the status badges by the
                // assistant's name; this tile is the agent's to fill.
                if let widget = tile.widget {
                    capped(widget) { scene(widget) }
                } else {
                    Text("Ask \(inputs.assistant) to show the gateway host here: version, uptime, load, memory, disk. Connection details are behind the status badges.")
                        .font(Theme.body(12))
                        .foregroundStyle(Theme.faint)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, minHeight: 54, alignment: .topLeading)
                }
            }
        } else if tile.id == RidgelineTile.id, tile.widget == nil {
            // Drawn on this device from what it hears: nothing of the
            // gateway's, unless the agent fills the tile with its own.
            HUDPanel(
                title: tile.title, padding: 12, fillHeight: true,
                onClose: closer, collapsed: folded, onToggle: toggle, dragID: drag, menu: menu
            ) {
                RidgelineTileView()
            }
        } else if let widget = tile.widget, let root = SceneNode(widget.root), let spec = CameraWallSpec.filling(root) {
            // Cameras from edge to edge, with a heading of their own.
            CameraWallTile(
                spec: spec, key: tile.id, title: tile.title, detail: widget.detail, shared: inputs.shared,
                notice: inputs.notice, model: model, hub: model.cameraHub, kiosk: inputs.kiosk, onClose: closer,
                collapsed: folded, onToggle: toggle, dragID: drag, menu: inputs.shared ? nil : menu)
        } else if let widget = tile.widget, let root = SceneNode(widget.root), let spec = HouseSpec.filling(root) {
            HouseTile(
                spec: spec, title: tile.title, detail: widget.detail, shared: inputs.shared, notice: inputs.notice,
                model: model, hub: model.houseHub, kiosk: inputs.kiosk, onClose: closer, collapsed: folded,
                onToggle: toggle, dragID: drag, menu: inputs.shared ? nil : menu)
        } else if let widget = tile.widget, let root = SceneNode(widget.root), let spec = CameraTimelineSpec.filling(root) {
            CameraTimelineTile(
                spec: spec, title: tile.title, detail: widget.detail, shared: inputs.shared, notice: inputs.notice,
                model: model, hub: model.cameraHub, kiosk: inputs.kiosk, onClose: closer, collapsed: folded,
                onToggle: toggle, dragID: drag, menu: inputs.shared ? nil : menu)
        } else if let widget = tile.widget, inputs.shared {
            // The owner's tile, shared with this member and marked as such:
            // no buttons, but devices the owner granted work. Closing it hides it on this device only.
            HUDPanel(
                title: tile.title, trailing: ["shared", inputs.freshness].compactMap { $0 }.joined(separator: " "),
                detail: widget.detail, tint: Theme.info, padding: 12, fillHeight: true,
                onClose: closer, collapsed: folded, onToggle: toggle, dragID: drag, menu: nil, accessory: sound
            ) {
                capped(widget) {
                    VStack(alignment: .leading, spacing: 8) {
                        // The gateway refused a change to this tile.
                        if let notice = inputs.notice {
                            Text(verbatim: notice)
                                .font(Theme.body(11))
                                .foregroundStyle(Theme.warn)
                                .fixedSize(horizontal: false, vertical: true)
                                .transition(.opacity)
                        }
                        scene(widget, shared: true)
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("\(tile.title), shared by the owner")
        } else if let widget = tile.widget {
            let nowPlaying = RidgelineTile.isNowPlaying(id: tile.id, title: tile.title)
            HUDPanel(
                title: tile.title, trailing: inputs.freshness, detail: widget.detail, padding: 12, fillHeight: true,
                onClose: closer, collapsed: folded, onToggle: toggle, dragID: drag, menu: menu,
                accessory: sound ?? (nowPlaying ? ridgelineSwitch : nil)
            ) {
                capped(widget) {
                    VStack(alignment: .leading, spacing: 8) {
                        // A button on this tile was refused, or did not work.
                        if let notice = inputs.notice {
                            Text(verbatim: notice)
                                .font(Theme.body(11))
                                .foregroundStyle(Theme.warn)
                                .fixedSize(horizontal: false, vertical: true)
                                .transition(.opacity)
                        }
                        scene(widget)
                        #if !os(watchOS)
                        if nowPlaying, ridgelineInNowPlaying {
                            RidgelineTileView(height: 110, fadesWhenSilent: true)
                                .transition(.opacity)
                        }
                        #endif
                    }
                }
            }
        } else {
            HUDPanel(
                title: tile.title, trailing: "empty", tint: Theme.dim, padding: 12, fillHeight: true,
                onClose: closer, collapsed: folded, onToggle: toggle, dragID: drag, menu: menu
            ) {
                Text("Nothing here yet. Ask \(inputs.assistant) to fill this tile and keep it up to date, or to replace it.")
                    .font(Theme.body(12))
                    .foregroundStyle(Theme.faint)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, minHeight: 54, alignment: .topLeading)
            }
        }
    }

    /// The tile's "Move to page" menu. Built-in tiles too: the gateway
    /// records where they go. "Refresh" for a plugin's tile, "Reset to
    /// default" for one placed by hand.
    private var menu: PanelMenu? {
        let id = inputs.tile.id
        let items = inputs.targets.map { target in
            PanelMenu.Item(id: target.id, label: target.label) { model.moveHomeTile(id, toPage: target.id) }
        }
        var actions: [PanelMenu.Item] = []
        if inputs.canRefresh {
            let title = inputs.tile.title
            actions.append(.init(id: "refresh", label: "Refresh") { model.refreshTile(id, title: title) })
        }
        if inputs.canReset {
            actions.append(.init(id: "reset", label: "Reset to default") { model.resetHomeTile(id) })
        }
        guard !items.isEmpty || !actions.isEmpty else { return nil }
        return PanelMenu(title: "Move to page", items: items, actions: actions)
    }

    /// The speaker on a tile with a split-flap board: the flap sound on or
    /// off, on this device. None in kiosk mode, which has no controls.
    private var sound: PanelAccessory? {
        guard let on = inputs.flapSound, !inputs.kiosk else { return nil }
        return PanelAccessory(
            symbol: on ? "speaker.wave.2" : "speaker.slash",
            label: on ? "Mute the flap sound" : "Play the flap sound"
        ) { model.setFlapSound(!on) }
    }

    /// The waveform on the now-playing tile: Ridgeline's lines along its
    /// bottom on or off, on this device. None in kiosk mode.
    private var ridgelineSwitch: PanelAccessory? {
        guard !inputs.kiosk else { return nil }
        let on = ridgelineInNowPlaying
        return PanelAccessory(
            symbol: on ? "waveform" : "waveform.slash",
            label: on ? "Hide the Ridgeline lines" : "Show the Ridgeline lines"
        ) { withAnimation(.easeInOut(duration: 0.2)) { ridgelineInNowPlaying.toggle() } }
    }

    /// The x on the tile. None in kiosk mode, which has no controls, and
    /// none on the tile that always stays.
    private var closer: (() -> Void)? {
        let tile = inputs.tile
        guard !inputs.kiosk, HomeBoard.canDismiss(tile) else { return nil }
        return { model.closeHomeTile(tile) }
    }

    /// The tile's body, held to its height (`CappedTileBody`).
    private func capped<Body: View>(_ widget: SurfaceWidget, @ViewBuilder _ body: @escaping () -> Body) -> some View {
        CappedTileBody(
            maxHeight: inputs.tile.size.maxHeight, mostlyList: TileHeight.isMostlyList(widget.root), content: body)
    }

    private func scene(_ widget: SurfaceWidget, shared: Bool = false) -> some View {
        HomeTileScene(
            model: model, widget: widget, shared: shared, demo: inputs.demo, onGateway: inputs.onGateway,
            listsOffered: inputs.listsOffered, busyActions: inputs.busyActions,
            lists: inputs.lists, itemStates: inputs.itemStates)
    }
}

/// A tile's scene. On a shared tile (`shared`) checklists cannot be ticked
/// and actions are disabled: the gateway refuses both. Home devices are not
/// touched by that: an entity node sends through the model, and the gateway
/// shows a member only the ones they may use. A list's actions run
/// on the owner's tiles when the gateway takes them (`sceneListLive`), and
/// on this device only in the demo.
struct HomeTileScene: View {
    let model: AppModel
    let widget: SurfaceWidget
    let shared: Bool
    let demo: Bool
    let onGateway: Bool
    let listsOffered: Bool
    let busyActions: Set<String>
    /// The row actions on their way and the gateway's row states. The
    /// lists read both through the model (`sceneListLive`); they are
    /// fields here so that the scene is drawn again when either changes.
    /// Without them a pending row and its Undo strip showed only once
    /// something else redrew the tile.
    let lists: ListOutbox
    let itemStates: [ListRowKey: ListItemState]

    var body: some View {
        let _ = HangTrail.shared.drawn("HomeTileScene")
        if let root = SceneNode(widget.root) {
            let id = widget.id
            SceneNodeView(node: root)
                .equatable()
                .environment(\.sceneAction, shared ? nil : SceneAction(model: model, widgetID: id))
                // Checklists can be ticked on the gateway's home tiles.
                .environment(\.sceneCheck, !shared && onGateway
                    ? { itemID, done in model.checkHomeItem(widgetID: id, itemID: itemID, done: done) }
                    : nil)
                .environment(\.sceneActionsEnabled, !shared)
                .environment(\.sceneBusyActions, busyActions)
                .environment(\.sceneListActions, demo && !shared)
                // In the demo a board's compose field writes on the demo board.
                .environment(\.sceneBoardDemo, demo && !shared
                    ? SceneBoardDemo { action, cells, text, form in
                        model.demoBoardAction(action, cells: cells, text: text, form: form)
                    }
                    : nil)
                .environment(\.sceneListLive, !shared && listsOffered && onGateway ? model.listLive(widgetID: id) : nil)
        }
    }
}

/// Tells the pager's owner which page is at its offset each time it comes
/// to rest, and whether a swipe or a move it was told to make left it there.
private struct PagerAtRest: ViewModifier {
    /// The index of the page drawn, and whether the user's hand put it there.
    let rested: (Int, Bool) -> Void
    /// Caught between two pages at rest: the index of the nearest.
    let caught: (Int) -> Void
    /// Pages in the pager.
    let count: Int

    /// The pager's last offset and width, and whether a finger is on it.
    @State private var still = StillWatch()

    func body(content: Content) -> some View {
        if #available(iOS 18.0, macOS 15.0, *) {
            content
            // A pager that stops between pages without saying it is at rest
            // (no idle phase: a gesture took its touch, or a turn it was
            // told to make ended early) is caught once it has not moved
            // for a moment, and finishes its turn to the nearest page.
            .onScrollGeometryChange(for: CGSize.self) { geometry in
                CGSize(width: geometry.contentOffset.x, height: geometry.containerSize.width)
            } action: { _, now in
                still.offset = now.width
                still.width = now.height
                still.watch(count: count) { nearest in
                    PagerLog.note(
                        "pager: still between pages at \(String(format: "%.1f", still.offset))"
                        + " (width \(String(format: "%.1f", still.width)), touched \(still.touched)),"
                        + " settling on \(nearest)")
                    caught(nearest)
                }
            }
            .onScrollPhaseChange { old, new, context in
                still.touched = new == .interacting
                let size = context.geometry.containerSize.width
                let g = context.geometry
                PagerLog.note(
                    "pager: \(old) -> \(new) offset \(String(format: "%.1f", g.contentOffset.x))"
                    + " container \(String(format: "%.1f", g.containerSize.width))"
                    + " content \(String(format: "%.1f", g.contentSize.width))"
                    + " insets \(String(format: "%.1f", g.contentInsets.leading))/\(String(format: "%.1f", g.contentInsets.trailing))"
                    + " pages \(count)")
                guard new == .idle, size > 0 else { return }
                let offset = context.geometry.contentOffset.x
                if let nearest = HomePages.settle(offset: offset, width: size, count: count) {
                    PagerLog.note("pager: at rest between pages, settling on \(nearest)")
                    // Stopped part way: finish the turn, to the nearest
                    // page, before anything takes it for the page shown.
                    return caught(nearest)
                }
                let drawn = Int((offset / size).rounded())
                // A swipe ends by coming to rest from a move of the user's.
                // A pager just built says it is at rest having never moved
                // (idle to idle, on its first page): that is no swipe, or
                // building the interface again (Refresh Tiles, a new text
                // size) would turn the home screen back to page one.
                rested(drawn, old != .animating && old != .idle)
            }
        } else {
            content
        }
    }
}

/// Holds a page's content to the width it is offered, from its leading
/// edge: what will not narrow runs off the trailing edge (and is clipped
/// there) instead of shifting the whole page. Logs content that asked
/// for more, to find it.
private struct PageWidth: ViewModifier {
    func body(content: Content) -> some View {
        PageWidthLayout { content }
    }
}

private struct PageWidthLayout: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let first = subviews.first else { return .zero }
        let wanted = first.sizeThatFits(proposal)
        let width = proposal.width ?? wanted.width
        if let offered = proposal.width, wanted.width > offered + 0.5 {
            PagerLog.note("page content wants \(Int(wanted.width)) of \(Int(offered)) wide")
        }
        return CGSize(width: width, height: wanted.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(
            at: bounds.origin, anchor: .topLeading,
            proposal: ProposedViewSize(width: bounds.width, height: proposal.height))
    }
}

/// See `PagerAtRest`: waits for the pager to be still, then checks it is
/// on a page. A class, so the waiting is not redrawn.
@MainActor
private final class StillWatch {
    var offset: Double = 0
    var width: Double = 0
    /// A finger on the pager: it may rest between pages a while.
    var touched = false
    private var pending: Task<Void, Never>?

    func watch(count: Int, settle: @escaping (Int) -> Void) {
        pending?.cancel()
        pending = Task { @MainActor [weak self] in
            // Longer while a finger holds it there.
            let seconds = (self?.touched ?? false) ? 2.5 : 0.6
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard let self, !Task.isCancelled else { return }
            if let nearest = HomePages.settle(offset: self.offset, width: self.width, count: count) {
                settle(nearest)
            }
        }
    }
}

#if os(iOS)
/// The pull that refreshes one home page's tiles. The spinner stays until
/// the gateway has answered.
private struct PullToRefreshTiles: ViewModifier {
    let model: AppModel
    let page: String
    let enabled: Bool

    func body(content: Content) -> some View {
        if enabled {
            content
                .refreshable { await model.pullTileRefresh(page: page) }
                .tint(Theme.accent)
        } else {
            content
        }
    }
}
#endif
