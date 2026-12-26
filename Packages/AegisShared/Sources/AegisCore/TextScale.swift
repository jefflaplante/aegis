import Foundation

/// The text sizes the app steps through (1.0 is the designed size) and the
/// arithmetic for moving between them.
public enum TextScale {
    public static let steps: [Double] = [0.85, 1.0, 1.15, 1.3, 1.5, 1.75]
    public static let standard = 1.0
    public static let defaultsKey = "aegis.textScale.v1"

    /// The step closest to `value`, so a stored or odd value still lands on
    /// one of the sizes.
    public static func nearest(_ value: Double) -> Double {
        guard value.isFinite else { return standard }
        return steps.min { abs($0 - value) < abs($1 - value) } ?? standard
    }

    public static func larger(than value: Double) -> Double {
        let current = nearest(value)
        return steps.first { $0 > current + 0.001 } ?? current
    }

    public static func smaller(than value: Double) -> Double {
        let current = nearest(value)
        return steps.last { $0 < current - 0.001 } ?? current
    }
}
