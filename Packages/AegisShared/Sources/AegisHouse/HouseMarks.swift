import Foundation
import simd

/// When a device is an icon and when a point, the same in both drawings.
///
/// The change follows the zoom and nothing else: it has no moment at which
/// it flips, so it cannot flicker, and a pinch grows the icons by hand.
public enum HouseMarks {
    /// Points across an icon on a phone, and a plain point.
    public static let icon: Float = 34, dot: Float = 10
    /// The limits of an icon on a large screen, and how small a crowd may
    /// make it.
    public static let large: ClosedRange<Float> = 40...64
    public static let crowded: Float = 30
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

    /// Points across an icon where a metre is `scale` points: as large as
    /// half a metre of the room, between limits. `view` is the longer side
    /// of the drawing, which tells a phone (it keeps its own size) from a
    /// tablet with a panel beside the drawing.
    public static func icon(scale: Float, view: Float) -> Float {
        let wide = ramp(view, 600, 720), k = scale.isFinite ? scale : 0
        return icon + (min(large.upperBound, max(large.lowerBound, k * 0.5)) - icon) * wide
    }

    /// Points across a mark. A point grows with the icons.
    public static func size(_ growth: Float, dot: Float, icon: Float = icon) -> Float {
        let dot = icon > Self.icon ? dot * min(1.6, 1 + (icon - Self.icon) / 15) : dot
        return dot + (icon - dot) * growth
    }

    /// How far from its middle a finger still means a mark this large.
    public static func reach(_ size: Float, icon: Bool) -> Float { icon ? max(24, size / 2 + 4) : max(14, size / 2 + 8) }

    /// Icons that would lie on each other: smaller first, then moved apart.
    /// `at` and `size` in points; `growth` 0 for what is no icon. Phones
    /// (`icon` at its least) keep theirs. The same marks in the same order
    /// always end in the same places.
    public static func spread(at p: [SIMD2<Float>], size: [Float], growth: [Float], move: Bool = true) -> (offset: [SIMD2<Float>], size: [Float]) {
        var offset = [SIMD2<Float>](repeating: .zero, count: p.count), size = size
        let who = p.indices.filter { growth[$0] > 0 && size[$0] > icon * growth[$0] && p[$0].x.isFinite && p[$0].y.isFinite }
        guard who.count > 1 else { return (offset, size) }
        let full = size
        for i in who {
            var gap = Float.infinity
            for j in who where j != i { gap = min(gap, simd_distance(p[i], p[j]) / max(0.01, growth[j])) }
            size[i] = min(full[i], max(min(full[i], crowded), gap - 3))
        }
        guard move else { return (offset, size) }
        for _ in 0..<12 {
            var moved = false
            for (n, i) in who.enumerated() {
                for j in who[(n + 1)...] {
                    let want = (size[i] + size[j]) / 2 * min(growth[i], growth[j]) + 2
                    var d = p[j] + offset[j] - p[i] - offset[i]
                    let l = simd_length(d)
                    guard l < want else { continue }
                    // On the very same spot: apart in a direction of their own.
                    d = l > 0.5 ? d / l : SIMD2(cos(Float(n) * 2.4), sin(Float(n) * 2.4))
                    let k = d * (want - l) / 2
                    offset[i] -= k
                    offset[j] += k
                    moved = true
                }
            }
            if !moved { break }
        }
        return (offset, size)
    }

    private static func ramp(_ v: Float, _ from: Float, _ to: Float) -> Float {
        guard v.isFinite else { return 0 }
        let t = min(1, max(0, (v - from) / (to - from)))
        return t * t * (3 - 2 * t)
    }
}
