import Foundation

/// The page wheel on a phone: touch and hold the pill at the right edge of
/// the home screen and the pages fan out on a wheel whose centre is just
/// off the screen. Dragging up and down turns it; the page level with the
/// pill (nine o'clock, the slot) is the one a release opens.
///
/// This is the wheel's arithmetic only: where a page sits for a rotation,
/// how visible and how large it is, and what a drag does. `rotation` is in
/// pages: 0 has the first page in the slot, 2.5 is half way between the
/// third and the fourth.
public enum HomePageWheel {
    /// Degrees between one page and the next.
    public static let step = 22.0
    /// From the wheel's centre to the middle of a page's icon, in points.
    public static let radius = 156.0
    /// How far past the screen's right edge the centre is.
    public static let centreOutset = 14.0
    /// Points of drag that turn the wheel by one page.
    public static let dragPerStep = 44.0
    /// How far past the first and the last page the wheel gives, in pages.
    public static let overshoot = 0.35
    /// The angle from the slot at which a page is no longer drawn.
    public static let fadeAngle = 88.0
    /// How much larger the page in the slot is drawn.
    public static let slotScale = 1.28
    /// The side of a page's icon.
    public static let iconSide = 44.0

    /// A rotation kept on the wheel: no further than the overshoot past
    /// either end. One page (or none) does not turn.
    public static func clamped(_ rotation: Double, count: Int) -> Double {
        guard count > 1, rotation.isFinite else { return 0 }
        return min(max(rotation, -overshoot), Double(count - 1) + overshoot)
    }

    /// The rotation for a drag of `drag` points (down is positive) that
    /// began with page `start` in the slot. Dragging down carries the icons
    /// down with the finger, which brings earlier pages to the slot.
    public static func rotation(start: Int, drag: Double, count: Int) -> Double {
        clamped(Double(start) - drag / dragPerStep, count: count)
    }

    /// The page a release opens: the one nearest the slot.
    public static func selected(rotation: Double, count: Int) -> Int {
        guard count > 0, rotation.isFinite else { return 0 }
        return min(max(Int(rotation.rounded()), 0), count - 1)
    }

    /// Degrees from the slot to a page; later pages are below (positive).
    public static func angle(of index: Int, rotation: Double) -> Double {
        (Double(index) - rotation) * step
    }

    /// Where a page's icon is, from the wheel's centre, in points: x grows
    /// to the right and y down, as on screen. The slot is at (-radius, 0).
    public static func offset(of index: Int, rotation: Double) -> (x: Double, y: Double) {
        let radians = angle(of: index, rotation: rotation) * .pi / 180
        return (-radius * cos(radians), radius * sin(radians))
    }

    /// 1 in the slot, falling away faster the further round, 0 from the
    /// fade angle on.
    public static func opacity(of index: Int, rotation: Double) -> Double {
        let part = abs(angle(of: index, rotation: rotation)) / fadeAngle
        return part >= 1 ? 0 : 1 - part * part
    }

    /// `slotScale` in the slot, 1 from one step away.
    public static func scale(of index: Int, rotation: Double) -> Double {
        let part = min(abs(Double(index) - rotation), 1)
        return 1 + (slotScale - 1) * (1 - part)
    }

    /// How many pages a page is from the selected one: the pages nearest
    /// it come out of the pill first.
    public static func stagger(of index: Int, selected: Int) -> Int {
        abs(index - selected)
    }
}

/// What the wheel draws for a page: an SF Symbol by name, or one of
/// Aegis's own drawings where no symbol fits.
public enum HomePageGlyph: Equatable, Sendable {
    case symbol(String)
    /// One flap of a split-flap board, as the board's preview draws it.
    case splitFlap
    /// A fleur-de-lis in outline.
    case fleurDeLis
}

/// The icon drawn for a home page on the wheel. Pages carry no icon: it is
/// read off the page's id and name. Nil when neither says anything this
/// knows, and the wheel draws the page's number instead.
public enum HomePageIcon {
    /// Words that count wherever they stand: a page renamed "Maison" gets
    /// its flower whatever its id says.
    static let first: [String: HomePageGlyph] = ["maison": .fleurDeLis]

    /// Words that name a page drawn with something other than a symbol.
    static let drawn: [String: HomePageGlyph] = [
        "vestaboard": .splitFlap, "vesta": .splitFlap, "flapboard": .splitFlap,
        "splitflap": .splitFlap, "flaps": .splitFlap,
        // The board plugin's page (the demo's Board) is the split-flap board.
        "board": .splitFlap,
    ]

    /// SF Symbol names by a word of the page's id or name.
    static let symbols: [String: String] = [
        "home": "house", "main": "house",
        "house": "lightbulb", "rooms": "lightbulb", "lights": "lightbulb", "devices": "lightbulb",
        "energy": "bolt", "power": "bolt", "solar": "bolt",
        "journal": "book.closed", "notes": "book.closed", "diary": "book.closed",
        "tasks": "rectangle.split.3x1", "todo": "rectangle.split.3x1",
        "health": "heart", "body": "heart",
        "music": "music.note", "audio": "music.note",
        "nutrition": "fork.knife", "food": "fork.knife", "meals": "fork.knife", "kitchen": "fork.knife",
        "training": "dumbbell", "gym": "dumbbell", "workout": "dumbbell", "fitness": "dumbbell",
        "styles": "paintpalette", "style": "paintpalette",
        "desk": "desktopcomputer", "work": "desktopcomputer", "office": "desktopcomputer",
        "calendar": "calendar", "schedule": "calendar", "agenda": "calendar",
        "mail": "envelope", "inbox": "envelope",
        "weather": "cloud.sun",
        "cameras": "video", "camera": "video", "security": "video",
        "media": "play.rectangle", "tv": "play.rectangle",
        "portfolio": "dollarsign", "stocks": "dollarsign", "investments": "dollarsign", "investing": "dollarsign",
        "environment": "thermometer.medium", "env": "thermometer.medium", "climate": "thermometer.medium",
        "air": "thermometer.medium", "indoor": "thermometer.medium", "sensors": "thermometer.medium",
        "money": "dollarsign.circle", "finance": "dollarsign.circle", "budget": "dollarsign.circle",
        "family": "person.2", "household": "person.2",
        "travel": "airplane", "trips": "airplane",
        "car": "car", "garage": "car",
        "garden": "leaf", "yard": "leaf",
        "system": "cpu", "status": "cpu",
    ]

    /// The id is asked first (it is the stabler of the two: a page renamed
    /// "Casa" with the id "house" keeps its icon), then the name, each word
    /// by word in order.
    public static func glyph(id: String, name: String) -> HomePageGlyph? {
        for word in words(name) + words(id) {
            if let glyph = first[word] { return glyph }
        }
        for text in [id, name] {
            for word in words(text) {
                if let drawing = drawn[word] { return drawing }
                if let symbol = symbols[word] { return .symbol(symbol) }
            }
        }
        return nil
    }

    /// The symbol's name, when the page's icon is a symbol.
    public static func symbol(id: String, name: String) -> String? {
        if case .symbol(let name) = glyph(id: id, name: name) { return name }
        return nil
    }

    private static func words(_ text: String) -> [String] {
        text.lowercased().split { !($0.isLetter || $0.isNumber) }.map(String.init)
    }
}
