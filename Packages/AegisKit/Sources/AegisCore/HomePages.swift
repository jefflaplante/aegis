import Foundation

// Home pages (Conduit's home pages contract v1, part A). The gateway owns
// the list of pages and which page each tile is on; this app lays the pages
// side by side, shows one, and remembers on this device which one. Pages are
// referred to by id on the wire and by number (1-based position) by people.

extension Capability {
    /// This client lays the home screen out in pages and wants `pages`,
    /// each tile's `page` and the `home.pages` op.
    public static let surfaceHomePagesV1 = "surface.home.pages.v1"
}

/// One page of the home screen.
public struct HomePage: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    /// How the page lays out its tiles (`surface.layout.v1`); nil for the
    /// grid, as every page was before.
    public var layout: PageLayout?

    public init(id: String, name: String, layout: PageLayout? = nil) {
        self.id = id
        self.name = name
        self.layout = layout
    }

    enum CodingKeys: String, CodingKey {
        case id, name, layout
    }

    // Written out so that a layout is kept between runs in the gateway's
    // own form and read as leniently as the gateway's: one this build
    // cannot use is the grid, never a page that fails to load.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        layout = PageLayout.lenient((try? c.decodeIfPresent(JSONValue.self, forKey: .layout)) ?? nil)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(name, forKey: .name)
        try c.encodeIfPresent(layout?.json, forKey: .layout)
    }
}

/// One page as the home screen shows it: its number and its tiles in order.
public struct HomePageTiles: Equatable, Sendable, Identifiable {
    public var page: HomePage
    /// 1-based position in the list.
    public var number: Int
    public var tiles: [HomeTile]

    public var id: String { page.id }

    /// How the page is named to people and to VoiceOver: "Page 2, Energy".
    public var spokenName: String { "Page \(number), \(page.name)" }
}

public enum HomePages {
    /// The op that carries a changed page list (scope home).
    public static let op = "home.pages"
    /// The one page of a home screen whose gateway sent no pages.
    public static let defaultPage = HomePage(id: "main", name: "Home")
    /// Pages the digit keys reach (Option-Command-1 to 9). The gateway
    /// decides how many pages there are, and there may be more: the rest
    /// are reached from the strip, the View menu, a swipe, or
    /// Option-Command-Left and Right.
    public static let keyed = 9

    /// The pages in a frame, read leniently: entries without a string id are
    /// skipped, a missing or blank name is the id, a repeated id keeps its
    /// first place, a layout that cannot be used is the grid. Nil when the
    /// frame has no list, or none that can be read, which the home screen
    /// treats as one page.
    public static func lenient(_ value: JSONValue?) -> [HomePage]? {
        guard case .array(let entries)? = value else { return nil }
        var seen = Set<String>()
        var out: [HomePage] = []
        for entry in entries {
            guard case .object(let fields) = entry, case .string(let rawID)? = fields["id"] else { continue }
            let id = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !id.isEmpty, !seen.contains(id) else { continue }
            seen.insert(id)
            var name = ""
            if case .string(let raw)? = fields["name"] {
                name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            out.append(HomePage(id: id, name: name.isEmpty ? id : name, layout: PageLayout.lenient(fields["layout"])))
        }
        return out.isEmpty ? nil : out
    }

    /// The pages to lay out: what the gateway sent, or the one default page.
    /// Never empty.
    public static func normalized(_ pages: [HomePage]?) -> [HomePage] {
        guard let pages, !pages.isEmpty else { return [defaultPage] }
        return pages
    }

    /// The home screen page by page. A tile goes on the page it names when
    /// that page exists, otherwise on the first page (a tile with no page,
    /// a built-in tile never placed, a page this app has not heard of yet).
    /// `tiles` are already in order (`HomeBoard.tiles`, then `arranged`);
    /// each page keeps that order. A tile in `moving` (being moved by the
    /// user, not confirmed yet) is shown at the end of the page it is going
    /// to, once, as the gateway will put it there.
    public static func board(
        _ tiles: [HomeTile], pages: [HomePage]?, moving: [String: String] = [:]
    ) -> [HomePageTiles] {
        let list = normalized(pages)
        let known = Set(list.map(\.id))
        let first = list[0].id
        var placed: [String: [HomeTile]] = [:]
        var arriving: [String: [HomeTile]] = [:]
        for tile in tiles {
            if let target = moving[tile.id], known.contains(target) {
                arriving[target, default: []].append(tile)
                continue
            }
            let page = tile.page.flatMap { known.contains($0) ? $0 : nil } ?? first
            placed[page, default: []].append(tile)
        }
        return list.enumerated().map { entry in
            HomePageTiles(
                page: entry.element, number: entry.offset + 1,
                tiles: (placed[entry.element.id] ?? []) + (arriving[entry.element.id] ?? []))
        }
    }

    /// Page ids that home tiles name and the page list lacks. Empty when the
    /// gateway sent no pages: then every tile is on the one page by design.
    public static func unknownPageIDs(widgets: [SurfaceWidget], pages: [HomePage]?) -> Set<String> {
        guard let pages else { return [] }
        let known = Set(pages.map(\.id))
        return Set(widgets.compactMap(\.page).filter { !known.contains($0) })
    }

    /// The page to show: the one this device last showed, or the first page
    /// when that one is gone (or none was saved).
    public static func inView(_ stored: String?, pages: [HomePage]?) -> HomePage {
        let list = normalized(pages)
        return list.first { $0.id == stored } ?? list[0]
    }

    /// Whether `page` counts as the one the pager shows, for work that
    /// repeats only on a page somebody can see (a camera's pictures, an
    /// animation). The pager's own scroll position decides; the page this
    /// device means to show counts as well, because the two differ while
    /// one follows the other (a swipe, the strip, the keys) and could
    /// differ for longer after the window or the display changes size.
    /// When the pager names no page, or one that is not in the list, every
    /// page counts: a tile that fetches unseen costs a little, one that
    /// goes stale in view is wrong.
    /// - Parameters:
    ///   - scrolled: the page the pager says it is scrolled to.
    ///   - wanted: the page in view as this device keeps it (`inView`).
    ///   - pages: the ids of the pages the pager lays out.
    public static func shows(_ page: String, scrolled: String?, wanted: String, pages: [String]) -> Bool {
        guard let scrolled, pages.contains(scrolled) else { return true }
        return page == scrolled || page == wanted
    }

    /// The pages next to `page` in the pager, the later one first: a swipe
    /// can reach them, so they are built before one starts.
    public static func neighbours(of page: String, pages: [String]) -> [String] {
        guard let index = pages.firstIndex(of: page) else { return [] }
        return [index + 1, index - 1].filter(pages.indices.contains).map { pages[$0] }
    }

    /// Whether a turn from one page to another passes pages between them.
    public static func isJump(from: String?, to: String, pages: [String]) -> Bool {
        guard let from, let a = pages.firstIndex(of: from), let b = pages.firstIndex(of: to) else { return false }
        return abs(a - b) > 1
    }

    /// What a pager that has come to rest does about the page it draws.
    public enum PagerRest: Equatable, Sendable {
        /// The page drawn is the page in view: nothing to do.
        case inStep
        /// The page in view becomes the one drawn (the user put it there).
        case show(String)
        /// The pager goes to the page in view (it never got there).
        case scroll(to: String)
    }

    /// Keeps the page drawn and the page in view (the one the strip marks)
    /// the same whenever the pager is at rest. The pager is told where to
    /// go and reports where a swipe left it, but a move it was told to make
    /// can stop short without a word: a touch on the pager while it turns
    /// the page ends the turn where it is, and it reports nothing because
    /// it is still on the page it last reported. So the page drawn is read
    /// from the pager's offset each time it stops, not taken on trust.
    /// - Parameters:
    ///   - drawn: the index of the page at the pager's offset.
    ///   - wanted: the page in view as this device keeps it.
    ///   - pages: the ids of the pages the pager lays out, in order.
    ///   - byHand: whether a swipe brought the pager to rest (the user's
    ///     choice of page) and not a move it was told to make.
    public static func atRest(drawn: Int, wanted: String, pages: [String], byHand: Bool) -> PagerRest {
        guard pages.indices.contains(drawn), pages.contains(wanted), pages[drawn] != wanted else { return .inStep }
        return byHand ? .show(pages[drawn]) : .scroll(to: wanted)
    }

    /// Where a pager that has come to rest at `offset` points should be:
    /// the index of the nearest page when it is caught between two, or nil
    /// when it is on one (within half a point). A touch that stops a page
    /// turn without becoming a swipe of the pager's own (a tap, or a touch
    /// another gesture held and let go) leaves it where it stopped, with
    /// part of each page showing.
    public static func settle(offset: Double, width: Double, count: Int) -> Int? {
        guard width > 0, count > 0, offset.isFinite else { return nil }
        let nearest = min(max(Int((offset / width).rounded()), 0), count - 1)
        return abs(offset - Double(nearest) * width) > 0.5 ? nearest : nil
    }

    /// The page with this number, or nil when there is none.
    public static func page(number: Int, in pages: [HomePage]?) -> HomePage? {
        let list = normalized(pages)
        guard number >= 1, number <= list.count else { return nil }
        return list[number - 1]
    }

    /// The page `delta` places after (or before) the one in view; nil past
    /// either end (no wrapping).
    public static func step(from stored: String?, by delta: Int, in pages: [HomePage]?) -> HomePage? {
        let list = normalized(pages)
        let current = list.firstIndex { $0.id == inView(stored, pages: pages).id } ?? 0
        return page(number: current + 1 + delta, in: pages)
    }

    /// The entry to store when the user moves tile `id` to `page` and there
    /// is no gateway to do it (demo mode): what the gateway does with
    /// `surface_place`. The tile goes to the end of that page: one past the
    /// highest order there. A built-in tile the gateway holds nothing for
    /// gets a placement-only entry. Nil for any other unknown tile, or for a
    /// page that does not exist.
    public static func placement(
        of id: String, on page: String, widgets: [SurfaceWidget], pages: [HomePage]?
    ) -> SurfaceWidget? {
        let list = normalized(pages)
        guard list.contains(where: { $0.id == page }) else { return nil }
        let known = Set(list.map(\.id))
        let first = list[0].id
        func pageOf(_ widget: SurfaceWidget) -> String {
            widget.page.flatMap { known.contains($0) ? $0 : nil } ?? first
        }
        let home = widgets.filter { $0.slot == nil || $0.slot == HomeBoard.slot }
        var highest = 0
        for widget in home where widget.id != id && pageOf(widget) == page {
            highest = max(highest, widget.order ?? HomeBoard.defaultOrder(for: widget.id))
        }
        let held = Set(home.map(\.id))
        if page == first {
            for builtIn in HomeBoard.builtIns where builtIn.id != id && !held.contains(builtIn.id) {
                highest = max(highest, HomeBoard.defaultOrder(for: builtIn.id))
            }
        }
        if var existing = home.first(where: { $0.id == id }) {
            existing.page = page
            existing.order = highest + 1
            return existing
        }
        guard HomeBoard.isBuiltIn(id) else { return nil }
        return SurfaceWidget(id: id, slot: HomeBoard.slot, order: highest + 1, page: page, root: .null)
    }
}

/// Asks for the home screen again when a tile names a page the list lacks,
/// once per such page: if the fresh snapshot still has it, the tile stays
/// on the first page and nothing more is asked.
public struct HomePageResync: Equatable, Sendable {
    /// Unknown pages already asked about.
    public private(set) var asked: Set<String> = []

    public init() {}

    /// Whether to send `surface_sync` (scope home) now.
    public mutating func needsSync(widgets: [SurfaceWidget], pages: [HomePage]?) -> Bool {
        let unknown = HomePages.unknownPageIDs(widgets: widgets, pages: pages)
        // A page that has since turned up may go missing again later and be
        // asked about once more.
        asked.formIntersection(unknown)
        let fresh = unknown.subtracting(asked)
        guard !fresh.isEmpty else { return false }
        asked.formUnion(fresh)
        return true
    }
}

/// Tiles the user moved to another page that the gateway has not confirmed
/// yet. Each is shown on its new page at once; the gateway's next word on
/// the tile settles it, and the tile is then wherever the gateway says (back
/// where it was, if the gateway did not move it).
public struct HomeMoves: Equatable, Sendable {
    /// Tile id to the page it is going to.
    public private(set) var pending: [String: String] = [:]

    public init() {}

    public mutating func begin(_ id: String, to page: String) {
        pending[id] = page
    }

    /// The gateway sent `op` (scope home): moves it speaks for are settled.
    /// Returns the tiles whose move it confirmed (the tile is now on the page
    /// it was moved to), sorted.
    @discardableResult
    public mutating func settle(by op: SurfaceOp) -> [String] {
        var confirmed: [String] = []
        switch op.op {
        case "snapshot":
            let shown = op.widgets ?? []
            for (id, page) in pending where shown.contains(where: { $0.id == id && $0.page == page }) {
                confirmed.append(id)
            }
            pending = [:]
        case "widget.clear":
            pending = [:]
        case "widget.put":
            if let widget = op.widget, let page = pending.removeValue(forKey: widget.id), widget.page == page {
                confirmed.append(widget.id)
            }
        case "widget.remove":
            if let id = op.widgetID { pending.removeValue(forKey: id) }
        default:
            break
        }
        return confirmed.sorted()
    }

    /// No answer came in time: the tile goes back. Only the move to `page`
    /// ends; a later move of the same tile stays.
    public mutating func expire(_ id: String, to page: String) {
        if pending[id] == page { pending.removeValue(forKey: id) }
    }
}
