import Foundation

// A list whose rows are the bullets of a journal (conduit
// surface/list_gestures.go): each row has a bullet drawn as a glyph, marks
// before it, and more ways to run its actions than a swipe. A tap on the
// bullet runs the row's `tap` action, a held row's menu has the list's
// `menu` actions too, and the bullet can be dragged along the row to one
// of the list's `slider` stops. An action may ask for one of its `options`
// first, and its `pending_icon` is the bullet its row shows while it runs.
//
// Plain data and arithmetic, like ListNode.swift. The glyphs are drawn by
// ListGlyphView and the row by ListNodeView, both in AegisKit.

/// One choice of an action that asks which (`options`). The gateway holds
/// the arguments; this device sends the index.
public struct ListOption: Equatable, Sendable {
    public var label: String

    public init(label: String) { self.label = label }
}

extension ListSpec {
    /// The most actions a `menu` adds, stops a slider has and marks a row
    /// shows: the gateway's limits.
    public static let maxMenu = 8
    public static let maxSliderStops = 5
    public static let maxSignifiers = 3
    public static let maxIndent = 2

    private func named(_ ids: [String], for item: ListItem, limit: Int) -> [ListAction] {
        var seen = Set<String>()
        var found: [ListAction] = []
        for id in ids where seen.insert(id).inserted {
            if let action = actions.first(where: { $0.id == id }) { found.append(action.resolved(for: item)) }
            if found.count == limit { break }
        }
        return found
    }

    /// The action a tap on the row's bullet runs.
    public func tapAction(for item: ListItem) -> ListAction? {
        guard let id = item.tap else { return nil }
        return actions.first { $0.id == id }?.resolved(for: item)
    }

    /// The actions the held row's menu adds to those of its sides: the
    /// row's own `menu`, else the list's.
    public func menuActions(for item: ListItem) -> [ListAction] {
        named(item.menu ?? menu, for: item, limit: Self.maxMenu)
    }

    /// The stops of the row's slider, in the slider's order: those of its
    /// actions the row offers some other way (a side, its tap, its menu).
    /// Empty when the list has no slider or the row offers none of them.
    public func sliderStops(for item: ListItem) -> [ListAction] {
        guard !slider.isEmpty else { return [] }
        let offered = Set(allActions(for: item).map(\.id))
        return named(slider.filter(offered.contains), for: item, limit: Self.maxSliderStops)
    }

    /// Whether any row is drawn as a journal bullet: the rows then keep a
    /// slot for marks so their bullets line up.
    public var isJournal: Bool {
        items.contains { ListGlyph.named($0.icon) != nil || !$0.signifiers.isEmpty || $0.indent > 0 }
    }
}

// MARK: Glyphs

/// The drawing of one journal icon in an 18 by 18 box: a bullet that is
/// there from the start (`base`) and the mark put on it (`mark`), which is
/// drawn on when a row turns into it. A closed set, like `ListIcon`.
public struct ListGlyph: Equatable, Sendable {
    public struct Point: Equatable, Sendable {
        public var x: Double
        public var y: Double
        public init(_ x: Double, _ y: Double) {
            self.x = x
            self.y = y
        }
    }

    public enum Part: Equatable, Sendable {
        /// A filled circle.
        case dot(center: Point, radius: Double)
        /// A circle's outline.
        case ring(center: Point, radius: Double)
        /// Straight strokes through the points, in order.
        case line([Point])
        /// The outline of an eye across the box.
        case eye
    }

    /// How the mark is coloured when the row gives no tone of its own.
    public enum Ink: String, Sendable {
        /// The text's colour.
        case plain
        case done, migrated, scheduled, priority
        /// Faint: the row is over.
        case struck
    }

    /// The side of the box the parts are placed in.
    public static let box: Double = 18

    public var base: [Part]
    public var mark: [Part]
    public var ink: Ink
    /// The width of the strokes, in the box's units.
    public var stroke: Double

    public init(base: [Part] = [], mark: [Part] = [], ink: Ink = .plain, stroke: Double = 2) {
        self.base = base
        self.mark = mark
        self.ink = ink
        self.stroke = stroke
    }

    private static func dot(_ x: Double, _ y: Double, _ r: Double) -> Part { .dot(center: Point(x, y), radius: r) }
    private static func line(_ points: (Double, Double)...) -> Part { .line(points.map { Point($0.0, $0.1) }) }

    public static let all: [String: ListGlyph] = [
        "bujo-task": ListGlyph(base: [dot(9, 9, 2.6)]),
        // The task's dot stays under the cross and the chevrons.
        "bujo-done": ListGlyph(
            base: [dot(9, 9, 2)], mark: [line((4, 4), (14, 14)), line((14, 4), (4, 14))], ink: .done),
        "bujo-migrated": ListGlyph(
            base: [dot(7, 9, 2)], mark: [line((6, 3.5), (13, 9), (6, 14.5))], ink: .migrated),
        "bujo-scheduled": ListGlyph(
            base: [dot(11, 9, 2)], mark: [line((12, 3.5), (5, 9), (12, 14.5))], ink: .scheduled),
        "bujo-struck": ListGlyph(base: [dot(9, 9, 2.6)], mark: [line((2.5, 9), (15.5, 9))], ink: .struck),
        "bujo-event": ListGlyph(base: [.ring(center: Point(9, 9), radius: 4.6)]),
        "bujo-note": ListGlyph(base: [line((4, 9), (14, 9))]),
        "bujo-priority": ListGlyph(
            base: [line((9, 3.5), (9, 14.5)), line((4.2, 6.2), (13.8, 11.8)), line((13.8, 6.2), (4.2, 11.8))],
            ink: .priority),
        "bujo-inspiration": ListGlyph(base: [line((9, 3), (9, 10.5)), dot(9, 14.4, 1.2)], ink: .priority),
        "bujo-explore": ListGlyph(base: [.eye, .ring(center: Point(9, 9), radius: 1.8)], stroke: 1.6),
    ]

    /// Nil for a name that is not a journal icon.
    public static func named(_ name: String?) -> ListGlyph? {
        guard let name else { return nil }
        return all[name]
    }

    /// What the icon is called aloud.
    public static func spoken(_ name: String?) -> String? {
        switch name {
        case "bujo-task": return "Task"
        case "bujo-done": return "Done"
        case "bujo-migrated": return "Migrated"
        case "bujo-scheduled": return "Scheduled"
        case "bujo-struck": return "Struck"
        case "bujo-event": return "Event"
        case "bujo-note": return "Note"
        case "bujo-priority": return "Priority"
        case "bujo-inspiration": return "Inspiration"
        case "bujo-explore": return "Explore"
        default: return nil
        }
    }
}

// MARK: Slider

/// Where the bullet is on its way along the row. The bullet starts at the
/// row's leading edge (stop 0, "as it is") and the row's actions are
/// spread over the rest of the track, the last at its far end. Letting go
/// runs the stop the bullet is nearest; back at the start runs nothing.
public struct ListSlider: Equatable, Sendable {
    /// The length the bullet can travel.
    public var track: Double
    /// The actions on the track, not counting the start.
    public var stops: Int

    public init(track: Double, stops: Int) {
        self.track = max(0, track)
        self.stops = max(0, stops)
    }

    /// The distance between two stops.
    public var gap: Double { stops > 0 ? track / Double(stops) : 0 }

    /// Where a stop sits along the track; 0 is the start.
    public func position(_ stop: Int) -> Double { gap * Double(min(max(stop, 0), stops)) }

    /// Where the bullet is drawn for a drag of `travel`: never before the
    /// start, never past the last stop.
    public func offset(travel: Double) -> Double { min(max(travel, 0), track) }

    /// The stop nearest a drag of `travel`: 0 for the start, 1 for the
    /// first action.
    public func stop(travel: Double) -> Int {
        guard gap > 0 else { return 0 }
        return min(stops, max(0, Int((offset(travel: travel) / gap).rounded())))
    }

    /// Whether a drag that starts moving by (`dx`, `dy`) is the slider's:
    /// clearly sideways and away from the start. Anything else is left to
    /// the row's swipe and the scroll views around the list.
    public func claims(dx: Double, dy: Double) -> Bool {
        stops > 0 && dx > 0 && abs(dx) > abs(dy) * 1.25
    }
}
