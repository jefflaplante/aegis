import Foundation

/// When a device is an icon and when a point, the same in both drawings.
///
/// The change follows the zoom and nothing else: it has no moment at which
/// it flips, so it cannot flicker, and a pinch grows the icons by hand.
public enum HouseMarks {
    /// Points across an icon, and a plain point.
    public static let icon: Float = 34, dot: Float = 10
    /// Points across the point of something to look at: an open lock, motion.
    public static let alarm: Float = 17

    /// 0 a point, 1 an icon. `room` is how large the room is on screen,
    /// `view` the shorter side of the drawing, and `zoom` how much closer it
    /// is than the overview, where every device is a point.
    public static func growth(room: Float, view: Float, zoom: Float) -> Float {
        min(ramp(room / max(1, view), 0.32, 0.42), ramp(zoom, 1.15, 1.35))
    }

    /// Large enough for a finger to mean the device and not its room.
    public static func isIcon(_ growth: Float) -> Bool { growth > 0.5 }

    public static func size(_ growth: Float, dot: Float) -> Float { dot + (icon - dot) * growth }

    private static func ramp(_ v: Float, _ from: Float, _ to: Float) -> Float {
        guard v.isFinite else { return 0 }
        let t = min(1, max(0, (v - from) / (to - from)))
        return t * t * (3 - 2 * t)
    }
}
