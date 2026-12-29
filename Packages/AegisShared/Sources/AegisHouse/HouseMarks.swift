import Foundation
import simd

/// When a device is an icon and when a point, the same in both drawings.
/// Under a mouse, on a Mac, it is always an icon: a small one in the
/// overview, which grows with the zoom.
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

    /// This computer has a pointer that hits a small icon.
    public static let hasPointer: Bool = {
        #if os(macOS)
        true
        #else
        false
        #endif
    }()
    /// Points across an icon in the overview under a pointer.
    public static let small: Float = 26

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

    /// Points across a mark under a pointer: never less than a small icon.
    public static func pointed(_ growth: Float, icon: Float) -> Float { small + (icon - small) * growth }

    /// How far from its middle a finger still means a mark this large. A
    /// pointer means what it is on: the room is next to the icon.
    public static func reach(_ size: Float, icon: Bool, pointer: Bool = false) -> Float {
        pointer ? size / 2 + 2 : icon ? max(24, size / 2 + 4) : max(14, size / 2 + 8)
    }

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

    /// How far icons may be moved from their places, in their own size.
    public static let farthest: Float = 2.5

    /// Icons under a pointer, moved apart from where they were (`from`, or
    /// nil at first). A turning house takes one icon past another: worked
    /// out afresh for each frame, both would jump to the other side at that
    /// moment. So they go on from their last places, round each other, and
    /// are drawn back to their own as soon as there is room. `pull`: how
    /// much of the way back they go this time, 0 to 1.
    public static func settle(at p: [SIMD2<Float>], size: [Float], from: [SIMD2<Float>?], pull: Float) -> [SIMD2<Float>] {
        var offset = p.indices.map { (from[$0] ?? .zero) * (1 - pull) }
        let who = p.indices.filter { p[$0].x.isFinite && p[$0].y.isFinite && size[$0] > 0 }
        for _ in 0..<(from.contains { $0 == nil } ? 60 : 8) {
            var moved = false
            for (n, i) in who.enumerated() {
                for j in who[(n + 1)...] {
                    let want = (size[i] + size[j]) / 2 + 2
                    var d = p[j] + offset[j] - p[i] - offset[i]
                    guard abs(d.x) < want, abs(d.y) < want else { continue }
                    let l = simd_length(d)
                    guard l < want else { continue }
                    d = l > 0.5 ? d / l : SIMD2(cos(Float(n) * 2.4), sin(Float(n) * 2.4))
                    var push = d * (want - l) / 2
                    // On the wrong sides of each other: also sideways, or
                    // they would stay there.
                    let own = p[j] - p[i], wrong = simd_dot(d, own)
                    if wrong < 0 { push += SIMD2(-d.y, d.x) * min(1.5, -wrong * 0.1) }
                    offset[i] -= push
                    offset[j] += push
                    moved = true
                }
            }
            for i in who {
                let l = simd_length(offset[i]), most = size[i] * farthest
                if l > most { offset[i] *= most / l }
            }
            if !moved { break }
        }
        // Squeezed out of a crowd, one slides and does not leap.
        for i in who {
            guard let was = from[i] else { continue }
            let step = offset[i] - was, l = simd_length(step)
            if l > leap { offset[i] = was + step * leap / l }
        }
        return offset
    }
    private static let leap: Float = 5

    private static func ramp(_ v: Float, _ from: Float, _ to: Float) -> Float {
        guard v.isFinite else { return 0 }
        let t = min(1, max(0, (v - from) / (to - from)))
        return t * t * (3 - 2 * t)
    }
}
