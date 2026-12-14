import Foundation

/// The home screen as this device keeps it between runs: the tiles and the
/// pages they are on, so a launch shows the last home screen before the
/// gateway has sent the current one. One per identity (`IdentityScope`).
public struct HomeCacheSnapshot: Codable, Equatable, Sendable {
    public var widgets: [SurfaceWidget]
    /// Nil when the gateway sent no pages (an older one).
    public var pages: [HomePage]?

    public init(widgets: [SurfaceWidget], pages: [HomePage]?) {
        self.widgets = widgets
        self.pages = pages
    }

    public func encoded() -> Data? {
        try? JSONEncoder().encode(self)
    }

    public static func decode(_ data: Data) -> HomeCacheSnapshot? {
        try? JSONDecoder().decode(HomeCacheSnapshot.self, from: data)
    }

    /// The home screen as it was kept before it had a file of its own: two
    /// defaults values, the tiles and the pages, each a JSON array. Nil
    /// when there are no tiles to read.
    public static func legacy(widgets: Data?, pages: Data?) -> HomeCacheSnapshot? {
        guard let widgets, let tiles = try? JSONDecoder().decode([SurfaceWidget].self, from: widgets) else { return nil }
        let pages = pages.flatMap { try? JSONDecoder().decode([HomePage].self, from: $0) }
        return HomeCacheSnapshot(widgets: tiles, pages: pages)
    }

    /// The snapshot as the `snapshot` op that shows it, or nil when it has
    /// no tiles (nothing worth showing).
    public var op: SurfaceOp? {
        guard !widgets.isEmpty else { return nil }
        return SurfaceOp(
            scope: HomeBoard.slot, op: "snapshot", rev: 0, widgets: widgets,
            pages: (pages ?? []).isEmpty ? nil : pages)
    }
}

extension IdentityScope {
    /// Whether `identity` can name a file or a folder as it is: letters
    /// and digits only. An identity is a hex digest or `none`; anything
    /// else is not put in a path.
    public static func isFileName(_ identity: String) -> Bool {
        !identity.isEmpty && identity.utf8.count <= 64 && identity.utf8.allSatisfy {
            ($0 >= 48 && $0 <= 57) || ($0 >= 65 && $0 <= 90) || ($0 >= 97 && $0 <= 122)
        }
    }
}

/// When the cached home screen is written: not for every op (a home screen
/// of refreshing tiles gets several a second), but once things have been
/// quiet for a moment, and at the latest a while after the first change
/// not yet written.
public enum HomeCacheTiming {
    /// Quiet for this long: write.
    public static let quiet: TimeInterval = 1
    /// Changes that never pause are still written this long after the
    /// first of them.
    public static let ceiling: TimeInterval = 10

    /// How long to wait from `now` before writing, when the oldest change
    /// not yet written was made at `firstChange`.
    public static func wait(firstChange: Date, now: Date, quiet: TimeInterval = quiet, ceiling: TimeInterval = ceiling) -> TimeInterval {
        let left = ceiling - now.timeIntervalSince(firstChange)
        return max(0, min(quiet, left))
    }
}
