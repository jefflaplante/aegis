import Foundation
import simd

/// Where the house is seen from. Holds no drawing; `step` moves it on in
/// time, so it can be tested.
public struct HouseCamera: Sendable {
    public struct Pose: Equatable, Sendable {
        /// The point looked at, in the world's frame.
        public var target = SIMD3<Float>(0, 0, 0)
        public var yaw: Float = 0.62, pitch: Float = 0.62, distance: Float = 20
    }

    struct Flight: Sendable {
        var from: Pose, to: Pose, time: Float = 0, length: Float
    }

    static let pitches: ClosedRange<Float> = 0.03...1.55
    static let distances: ClosedRange<Float> = 3...400

    public private(set) var pose = Pose()
    /// Width over height of the view.
    public var aspect: Float = 1.6
    var flight: Flight?
    public init() {}

    public var isMoving: Bool { flight != nil }

    public static let fieldOfView: Float = 42

    public var eye: SIMD3<Float> { pose.target + pose.distance * Self.back(pose.yaw, pose.pitch) }
    public var forward: SIMD3<Float> { -Self.back(pose.yaw, pose.pitch) }
    private static func back(_ yaw: Float, _ pitch: Float) -> SIMD3<Float> {
        SIMD3(cos(pitch) * sin(yaw), sin(pitch), cos(pitch) * cos(yaw))
    }

    /// The camera's own axes and place: right, up, back, eye.
    public var transform: simd_float4x4 {
        let b = -forward
        let r = simd_normalize(simd_cross(SIMD3<Float>(0, 1, 0), b)), u = simd_cross(b, r)
        return simd_float4x4(SIMD4(r, 0), SIMD4(u, 0), SIMD4(b, 0), SIMD4(eye, 1))
    }

    // MARK: Points

    /// Where a point is in a view of `size`, from the top left, and how far
    /// ahead. nil when it is behind.
    public func project(_ p: SIMD3<Float>, in size: SIMD2<Float>) -> (at: SIMD2<Float>, depth: Float)? {
        let m = transform, d = p - eye
        let x = simd_dot(d, m.columns.0.xyz), y = simd_dot(d, m.columns.1.xyz), z = -simd_dot(d, m.columns.2.xyz)
        guard z > 0.05, size.y > 0 else { return nil }
        let f = size.y / 2 / tan(Self.fieldOfView * .pi / 360)
        return (SIMD2(size.x / 2 + x / z * f, size.y / 2 - y / z * f), z)
    }

    /// The line of sight through a point of the view.
    public func ray(_ at: SIMD2<Float>, in size: SIMD2<Float>) -> (from: SIMD3<Float>, along: SIMD3<Float>) {
        let m = transform, f = max(1, size.y) / 2 / tan(Self.fieldOfView * .pi / 360)
        let d = m.columns.0.xyz * (at.x - size.x / 2) - m.columns.1.xyz * (at.y - size.y / 2) - m.columns.2.xyz * f
        return (eye, simd_normalize(d))
    }

    // MARK: Moving

    /// The pose that shows the box whole.
    public func framing(low: SIMD3<Float>, high: SIMD3<Float>, yaw: Float = 0.42, pitch: Float) -> Pose {
        framing((0..<8).map { i in
            SIMD3(i & 1 == 0 ? low.x : high.x, i & 2 == 0 ? low.y : high.y, i & 4 == 0 ? low.z : high.z)
        }, yaw: yaw, pitch: pitch)
    }

    /// The pose that shows the points as large as they fit, in the middle.
    public func framing(_ points: [SIMD3<Float>], yaw: Float = 0.42, pitch: Float) -> Pose {
        var low = SIMD3<Float>(repeating: .infinity), high = -low
        for p in points { (low, high) = (simd_min(low, p), simd_max(high, p)) }
        var pose = Pose(target: points.isEmpty ? .zero : (low + high) / 2, yaw: yaw, pitch: pitch, distance: 10)
        let b = Self.back(yaw, pitch)
        let r = simd_normalize(simd_cross(SIMD3<Float>(0, 1, 0), b)), u = simd_cross(b, r)
        let t = tan(Self.fieldOfView * .pi / 360) * 0.9, tx = t * max(0.2, aspect)
        // The middle of the picture is not the middle of the box: what is
        // nearer looks larger. A few rounds settle it.
        for _ in 0..<6 {
            var distance: Float = 3
            for p in points {
                let c = p - pose.target, ahead = simd_dot(c, b)
                distance = max(distance, ahead + abs(simd_dot(c, r)) / tx, ahead + abs(simd_dot(c, u)) / t)
            }
            pose.distance = distance
            var from = SIMD2<Float>(repeating: .infinity), to = -from
            for p in points {
                let c = p - pose.target, k = 1 / max(0.1, distance - simd_dot(c, b))
                let at = SIMD2(simd_dot(c, r), simd_dot(c, u)) * k
                (from, to) = (simd_min(from, at), simd_max(to, at))
            }
            guard from.x.isFinite else { break }
            let middle = (from + to) / 2 * distance
            pose.target += r * middle.x + u * middle.y
        }
        // The last move may have pushed a point over the edge.
        for p in points {
            let c = p - pose.target, ahead = simd_dot(c, b)
            pose.distance = max(pose.distance, ahead + abs(simd_dot(c, r)) / tx, ahead + abs(simd_dot(c, u)) / t)
        }
        pose.distance = min(Self.distances.upperBound, pose.distance)
        return pose
    }

    /// The pose that keeps the points in the picture all the way round.
    public func framingAllRound(_ points: [SIMD3<Float>], yaw: Float, pitch: Float) -> Pose {
        var low = SIMD3<Float>(repeating: .infinity), high = -low
        for p in points { (low, high) = (simd_min(low, p), simd_max(high, p)) }
        var pose = Pose(target: points.isEmpty ? .zero : (low + high) / 2, yaw: yaw, pitch: pitch, distance: 3)
        let t = tan(Self.fieldOfView * .pi / 360) * 0.94, tx = t * max(0.2, aspect)
        for k in 0..<24 {
            let b = Self.back(Float(k) * .pi / 12, pitch)
            let r = simd_normalize(simd_cross(SIMD3<Float>(0, 1, 0), b)), u = simd_cross(b, r)
            for p in points {
                let c = p - pose.target, ahead = simd_dot(c, b)
                pose.distance = max(pose.distance, ahead + abs(simd_dot(c, r)) / tx, ahead + abs(simd_dot(c, u)) / t)
            }
        }
        pose.distance = min(Self.distances.upperBound, pose.distance)
        return pose
    }

    public mutating func show(_ to: Pose, animated: Bool) {
        guard animated else {
            pose = to
            flight = nil
            return
        }
        let away = simd_length(to.target - pose.target) + abs(to.distance - pose.distance)
        var to = to
        // The short way round.
        to.yaw = pose.yaw + remainder(to.yaw - pose.yaw, 2 * .pi)
        flight = Flight(from: pose, to: to, length: min(1.6, 0.6 + away * 0.03))
    }

    public mutating func orbit(by d: SIMD2<Float>) {
        flight = nil
        pose.yaw -= d.x * 0.006
        pose.pitch = min(Self.pitches.upperBound, max(Self.pitches.lowerBound, pose.pitch + d.y * 0.006))
    }

    public mutating func turn(_ angle: Float) { pose.yaw += angle }

    public mutating func pan(by d: SIMD2<Float>, height: Float) {
        flight = nil
        let k = 2 * pose.distance * tan(Self.fieldOfView * .pi / 360) / max(1, height), m = transform
        pose.target -= m.columns.0.xyz * d.x * k
        pose.target += m.columns.1.xyz * d.y * k
    }

    /// Above 1 comes closer.
    public mutating func zoom(by factor: Float) {
        guard factor > 0, factor.isFinite else { return }
        flight = nil
        pose.distance = min(Self.distances.upperBound, max(Self.distances.lowerBound, pose.distance / factor))
    }

    // MARK: Time

    /// Moves on by `dt` seconds.
    public mutating func step(_ dt: Float) {
        guard var f = flight else { return }
        f.time += min(0.1, max(0, dt))
        let t = min(1, f.time / f.length), e = t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
        pose = Pose(
            target: f.from.target + (f.to.target - f.from.target) * e,
            yaw: f.from.yaw + (f.to.yaw - f.from.yaw) * e,
            pitch: f.from.pitch + (f.to.pitch - f.from.pitch) * e,
            distance: f.from.distance * pow(f.to.distance / f.from.distance, e))
        flight = t < 1 ? f : nil
    }
}

extension SIMD4 where Scalar == Float {
    var xyz: SIMD3<Float> { SIMD3(x, y, z) }
}
