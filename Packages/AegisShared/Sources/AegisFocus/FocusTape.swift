import CoreGraphics
import Foundation

/// Where the marks of the timer's tape are: a ruler of minutes that slides
/// under a needle fixed at the centre, 0 to the left. Two scales: at rest
/// a wide one (a mark each minute, a numeral every five), while running a
/// close one (a mark every ten seconds, a numeral each minute), where the
/// movement can be seen. `zoom` goes from one (0) to the other (1).
public struct FocusTape: Equatable, Sendable {
    public struct Mark: Equatable, Sendable {
        /// In minutes from the end.
        public var minutes: Double
        public var x: CGFloat
        /// A tall mark, with a numeral under it.
        public var whole: Bool
    }

    public static let height: CGFloat = 33
    /// How tall the whole marks are; the short ones end at the same line.
    public static let tall: CGFloat = 18
    public static let short: CGFloat = 7
    public static let restScale: CGFloat = 9
    public static let runScale: CGFloat = 36
    /// How much of the width fades out at each end.
    public static let fade: CGFloat = 0.24

    public var minutes: Double
    public var width: CGFloat
    public var zoom: Double

    public init(minutes: Double, width: CGFloat, zoom: Double) {
        self.minutes = max(0, minutes)
        self.width = width
        self.zoom = min(1, max(0, zoom))
    }

    public var pointsPerMinute: CGFloat { Self.restScale + (Self.runScale - Self.restScale) * zoom }

    public func x(of minutes: Double) -> CGFloat { width / 2 + CGFloat(minutes - self.minutes) * pointsPerMinute }

    public var marks: [Mark] {
        guard width > 0 else { return [] }
        let fine = zoom > 0.5
        // Counted in whole steps, so a mark stays the same mark as it moves.
        let perMinute = fine ? 6 : 1, each = fine ? 6 : 5
        let reach = Double(width / 2 / pointsPerMinute)
        let first = max(0, Int(((minutes - reach) * Double(perMinute)).rounded(.up)))
        let last = Int(((minutes + reach) * Double(perMinute)).rounded(.down))
        guard first <= last else { return [] }
        return (first...last).map { step in
            let at = Double(step) / Double(perMinute)
            return Mark(minutes: at, x: x(of: at), whole: step % each == 0)
        }
    }

    /// The scale on its way to `target`, `seconds` after it was at `start`.
    public static func eased(from start: Double, to target: Double, seconds: TimeInterval) -> Double {
        guard seconds < settling else { return target }
        return target + (start - target) * exp(-5 * max(0, seconds))
    }

    /// When the scale has arrived.
    public static let settling: TimeInterval = 1.2
}
