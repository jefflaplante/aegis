import Foundation

/// One tile on the home screen.
public struct HomeTile: Identifiable, Equatable, Sendable {
    public var id: String
    public var title: String
    /// The agent's content for this tile, when it has supplied any.
    public var widget: SurfaceWidget?
    /// True for a tile the app ships with.
    public var builtIn: Bool
}

/// Works out what the home screen shows. The app ships a fixed set of
/// tiles; the agent rearranges the screen with widgets in the `home` slot:
/// same id as a built-in tile fills or redesigns it, a new id adds a tile,
/// `order` moves tiles, `hidden` takes one away.
public enum HomeBoard {
    public static let slot = "home"

    public static let builtIns: [(id: String, title: String)] = [
        ("weather", "Weather"),
        ("calendar", "Calendar"),
        ("markets", "Markets"),
        ("news", "News"),
        ("system", "System"),
    ]

    public static func tiles(widgets: [SurfaceWidget]) -> [HomeTile] {
        let home = widgets.filter { $0.slot == slot }
        var byID: [String: SurfaceWidget] = [:]
        for widget in home { byID[widget.id] = widget }

        // (sort key, tie-break, tile)
        var entries: [(order: Int, rank: Int, tile: HomeTile)] = []
        for (index, builtIn) in builtIns.enumerated() {
            let widget = byID.removeValue(forKey: builtIn.id)
            if widget?.hidden == true { continue }
            let title = widget?.title.flatMap { $0.isEmpty ? nil : $0 } ?? builtIn.title
            entries.append((
                widget?.order ?? (index + 1) * 10, index,
                HomeTile(id: builtIn.id, title: title, widget: widget, builtIn: true)))
        }
        let extras = byID.values.sorted { $0.id < $1.id }
        for (index, widget) in extras.enumerated() where widget.hidden != true {
            let title = widget.title.flatMap { $0.isEmpty ? nil : $0 } ?? widget.id
            entries.append((
                widget.order ?? 1000, builtIns.count + index,
                HomeTile(id: widget.id, title: title, widget: widget, builtIn: false)))
        }
        return entries
            .sorted { ($0.order, $0.rank) < ($1.order, $1.rank) }
            .map(\.tile)
    }

    /// Widgets pinned outside the home tiles.
    public static func pinned(widgets: [SurfaceWidget]) -> [SurfaceWidget] {
        widgets
            .filter { $0.slot != slot && $0.hidden != true }
            .sorted { ($0.order ?? 1000, $0.id) < ($1.order ?? 1000, $1.id) }
    }
}
