import Foundation
import simd

/// The equipment's shapes: boxes, rods, balls, rings and cables, each a
/// closed surface whose corners are shared, so that an outline drawn a
/// little outside of it has no gaps.
struct FigureShape {
    var points: [SIMD3<Float>] = []
    var triangles: [UInt32] = []

    /// A part of the equipment, lying along X.
    init(_ part: FigureMotion.Part) {
        let s = part.s + [0, 0, 0]
        switch part.t {
        case "box": box(s[0], s[1], s[2])
        case "rod": rod(s[0], s[1], sides: s[0] > 0.04 ? 64 : 20)
        case "ball": ball(s[0], flat: s[1])
        case "ring": ring(s[0], s[1], degrees: s[2])
        // A cable is a metre long here; its pose stretches it.
        default: rod(s[0], 1, sides: 20)
        }
    }

    /// The longest side, for what is too big to stand before the body.
    static func extent(_ part: FigureMotion.Part) -> Float { part.s.max() ?? 0 }

    private mutating func box(_ x: Float, _ y: Float, _ z: Float) {
        for i in 0..<8 {
            points.append(SIMD3(i & 1 == 0 ? -x : x, i & 2 == 0 ? -y : y, i & 4 == 0 ? -z : z) / 2)
        }
        // Each side's corners, counter-clockwise from outside.
        for q in [[1, 3, 7, 5], [0, 4, 6, 2], [2, 6, 7, 3], [0, 1, 5, 4], [4, 5, 7, 6], [0, 2, 3, 1]] as [[UInt32]] {
            triangles += [q[0], q[1], q[2], q[0], q[2], q[3]]
        }
    }

    private mutating func rod(_ r: Float, _ length: Float, sides n: Int) {
        for x in [-length / 2, length / 2] {
            for i in 0..<n {
                let a = Float(i) / Float(n) * 2 * .pi
                points.append(SIMD3(x, r * cos(a), r * sin(a)))
            }
        }
        points += [SIMD3(-length / 2, 0, 0), SIMD3(length / 2, 0, 0)]
        let m = UInt32(n)
        for i in 0..<m {
            let j = (i + 1) % m
            triangles += [i, j, m + j, i, m + j, m + i]
            triangles += [2 * m, j, i, 2 * m + 1, m + i, m + j]
        }
    }

    private mutating func ball(_ r: Float, flat: Float) {
        let n = 40, rows = 28
        points.append(SIMD3(0, r * flat, 0))
        for k in 1..<rows {
            let a = Float(k) / Float(rows) * .pi
            for i in 0..<n {
                let b = Float(i) / Float(n) * 2 * .pi
                points.append(SIMD3(r * sin(a) * cos(b), r * flat * cos(a), r * sin(a) * sin(b)))
            }
        }
        points.append(SIMD3(0, -r * flat, 0))
        let last = UInt32(points.count - 1), m = UInt32(n)
        for i in 0..<m {
            let j = (i + 1) % m
            triangles += [0, 1 + j, 1 + i]
            for k in 0..<UInt32(rows - 2) {
                let a = 1 + k * m, b = a + m
                triangles += [a + i, a + j, b + j, a + i, b + j, b + i]
            }
            let b = last - m
            triangles += [last, b + i, b + j]
        }
    }

    private mutating func ring(_ r: Float, _ tube: Float, degrees: Float) {
        let n = 12, closed = degrees >= 359.9, steps = 56, rows = closed ? steps : steps + 1
        for k in 0..<rows {
            let u = Float(k) / Float(steps) * degrees * .pi / 180
            for i in 0..<n {
                let v = Float(i) / Float(n) * 2 * .pi, d = r + tube * cos(v)
                points.append(SIMD3(d * cos(u), d * sin(u), tube * sin(v)))
            }
        }
        for k in 0..<UInt32(steps) {
            let a = k * UInt32(n), b = (k + 1) % UInt32(rows) * UInt32(n)
            for i in 0..<UInt32(n) {
                let j = (i + 1) % UInt32(n)
                triangles += [a + i, b + i, b + j, a + i, b + j, a + j]
            }
        }
    }

    /// Pointing out, larger faces counting for more.
    var normals: [SIMD3<Float>] {
        var out = [SIMD3<Float>](repeating: .zero, count: points.count)
        for i in stride(from: 0, to: triangles.count, by: 3) {
            let (a, b, c) = (Int(triangles[i]), Int(triangles[i + 1]), Int(triangles[i + 2]))
            let n = simd_cross(points[b] - points[a], points[c] - points[a])
            out[a] += n
            out[b] += n
            out[c] += n
        }
        return out.map { simd_length_squared($0) > 0 ? simd_normalize($0) : SIMD3(0, 1, 0) }
    }
}
