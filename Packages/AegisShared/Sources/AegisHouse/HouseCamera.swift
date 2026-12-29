import Foundation
import simd

/// Where the house is seen from: around it, or from inside on foot. Holds
/// no drawing; `step` moves it on in time, so it can be tested.
public struct HouseCamera: Sendable {
    public struct Pose: Equatable, Sendable {
        /// Around: the point looked at, in the world's frame.
        public var target = SIMD3<Float>(0, 0, 0)
        public var yaw: Float = 0.62, pitch: Float = 0.62, distance: Float = 20
    }

    struct Flight: Sendable {
        var from: Pose, to: Pose, time: Float = 0, length: Float
    }

    struct Walk: Sendable {
        /// The eye, in the world's frame.
        var eye: SIMD3<Float>
        var floor: Int
        var yaw: Float, pitch: Float = 0
        /// What is left of the way, in the plan's frame.
        var path: [SIMD3<Double>] = []
        var speed: Float = 0
        /// Seconds since the visitor looked around by hand.
        var sinceLook: Float = 10
        /// Rooms still to visit, and the pause before the next.
        var tour: [Int] = []
        var pause: Float = 0
        var touring = false
    }

    public static let eyeHeight = 1.6
    static let pitches: ClosedRange<Float> = 0.03...1.55
    static let distances: ClosedRange<Float> = 3...400

    public private(set) var pose = Pose()
    /// Width over height of the view.
    public var aspect: Float = 1.6
    var flight: Flight?
    var walk: Walk?
    /// Steps held on the keys or the pad: right, ahead.
    public var push = SIMD2<Float>(0, 0)
    public var hurry = false

    public init() {}

    public var isWalking: Bool { walk != nil }
    public var isTouring: Bool { walk?.touring ?? false }
    public var walkFloor: Int? { walk?.floor }
    public var isMoving: Bool {
        if flight != nil { return true }
        guard let walk else { return false }
        return !walk.path.isEmpty || walk.touring || push != .zero || walk.speed > 0.01
    }

    public var fieldOfView: Float { isWalking ? (aspect < 1 ? 84 : 68) : 42 }

    public var eye: SIMD3<Float> {
        if let walk { return walk.eye }
        return pose.target + pose.distance * Self.back(pose.yaw, pose.pitch)
    }
    public var forward: SIMD3<Float> {
        if let walk { return -Self.back(walk.yaw, -walk.pitch) }
        return -Self.back(pose.yaw, pose.pitch)
    }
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
        let f = size.y / 2 / tan(fieldOfView * .pi / 360)
        return (SIMD2(size.x / 2 + x / z * f, size.y / 2 - y / z * f), z)
    }

    /// The line of sight through a point of the view.
    public func ray(_ at: SIMD2<Float>, in size: SIMD2<Float>) -> (from: SIMD3<Float>, along: SIMD3<Float>) {
        let m = transform, f = max(1, size.y) / 2 / tan(fieldOfView * .pi / 360)
        let d = m.columns.0.xyz * (at.x - size.x / 2) - m.columns.1.xyz * (at.y - size.y / 2) - m.columns.2.xyz * f
        return (eye, simd_normalize(d))
    }

    // MARK: Around the house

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
        let t = tan(Float(42) * .pi / 360) * 0.9, tx = t * max(0.2, aspect)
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
        let t = tan(Float(42) * .pi / 360) * 0.94, tx = t * max(0.2, aspect)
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
        walk = nil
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
        let k = 2 * pose.distance * tan(fieldOfView * .pi / 360) / max(1, height), m = transform
        pose.target -= m.columns.0.xyz * d.x * k
        pose.target += m.columns.1.xyz * d.y * k
    }

    /// Above 1 comes closer.
    public mutating func zoom(by factor: Float) {
        guard factor > 0, factor.isFinite else { return }
        flight = nil
        pose.distance = min(Self.distances.upperBound, max(Self.distances.lowerBound, pose.distance / factor))
    }

    // MARK: On foot

    /// Puts the visitor down at a place where one can stand.
    public mutating func enter(at p: SIMD3<Double>, floor: Int) {
        flight = nil
        push = .zero
        var eye = HouseFrame.world(p)
        eye.y += Float(Self.eyeHeight)
        walk = Walk(eye: eye, floor: floor, yaw: pose.yaw)
    }

    public mutating func enter(at p: PlanPoint, floor: Int, model: HouseModel) {
        enter(at: SIMD3(p.x, p.y, model.ground(at: p, floor: floor)), floor: floor)
    }

    /// Back outside, looking from where one looked before.
    public mutating func leave() {
        walk = nil
        push = .zero
        hurry = false
    }

    public mutating func look(by d: SIMD2<Float>) {
        walk?.yaw += d.x * 0.0042
        let pitch = (walk?.pitch ?? 0) + d.y * 0.0042
        walk?.pitch = min(1.3, max(-1.3, pitch))
        walk?.sinceLook = 0
    }

    /// Walks to a place, by the doors and the stairs. False: no way there.
    @discardableResult
    public mutating func go(to p: PlanPoint, floor: Int, walker: HouseWalker) -> Bool {
        guard let here = standing, let path = walker.route(from: here.at, floor: here.floor, to: p, floor: floor) else { return false }
        walk?.path = Array(path.dropFirst())
        walk?.tour = []
        walk?.touring = false
        return !path.isEmpty
    }

    /// Through every room that can be reached.
    public mutating func tour(_ rooms: [Int]) {
        walk?.tour = rooms
        walk?.touring = true
        walk?.path = []
        walk?.pause = 0.3
    }

    public mutating func stop() {
        walk?.path = []
        walk?.tour = []
        walk?.touring = false
    }

    public var standing: (at: PlanPoint, floor: Int)? {
        guard let walk else { return nil }
        let p = HouseFrame.plan(walk.eye)
        return (PlanPoint(p.x, p.y), walk.floor)
    }

    // MARK: Time

    /// Moves on by `dt` seconds. The room the visitor just reached on the
    /// tour, if any.
    @discardableResult
    public mutating func step(_ dt: Float, model: HouseModel, walker: HouseWalker?) -> Int? {
        let dt = min(0.1, max(0, dt))
        if var f = flight {
            f.time += dt
            let t = min(1, f.time / f.length), e = t < 0.5 ? 4 * t * t * t : 1 - pow(-2 * t + 2, 3) / 2
            pose = Pose(
                target: f.from.target + (f.to.target - f.from.target) * e,
                yaw: f.from.yaw + (f.to.yaw - f.from.yaw) * e,
                pitch: f.from.pitch + (f.to.pitch - f.from.pitch) * e,
                distance: f.from.distance * pow(f.to.distance / f.from.distance, e))
            flight = t < 1 ? f : nil
        }
        guard walk != nil, let walker else { return nil }
        walk!.sinceLook += dt
        if push != .zero { steer(dt, model: model, walker: walker) } else { follow(dt, model: model) }
        return visit(dt, model: model, walker: walker)
    }

    /// By hand: slides along what is in the way.
    private mutating func steer(_ dt: Float, model: HouseModel, walker: HouseWalker) {
        stop()
        guard var w = walk else { return }
        let ahead = SIMD2(-sin(w.yaw), -cos(w.yaw)), right = SIMD2(cos(w.yaw), -sin(w.yaw))
        let length = max(1, simd_length(push)), step = (right * push.x + ahead * push.y) / length * (hurry ? 6 : 2.6) * dt
        for part in [SIMD2(step.x, 0), SIMD2(0, step.y)] {
            var next = w.eye
            next.x += part.x
            next.z += part.y
            let p = HouseFrame.plan(next)
            if let at = walker.step(to: PlanPoint(p.x, p.y), floor: w.floor, feet: p.z - Self.eyeHeight) {
                w.eye = SIMD3(next.x, w.eye.y, next.z)
                w.floor = at.floor
                w.eye.y += (Float(at.z + Self.eyeHeight) - w.eye.y) * min(1, dt * 12)
            }
        }
        walk = w
    }

    private mutating func follow(_ dt: Float, model: HouseModel) {
        guard var w = walk else { return }
        guard !w.path.isEmpty else {
            w.speed = 0
            walk = w
            return
        }
        let top: Float = w.touring ? 2.3 : 2.8
        var left = Float(0), last = HouseFrame.plan(w.eye) - SIMD3(0, 0, Self.eyeHeight)
        for p in w.path {
            left += Float(simd_length(p - last))
            last = p
        }
        w.speed += (min(top, 0.5 + left * 1.6) - w.speed) * min(1, dt * 4.2)
        var step = Double(w.speed * dt), at = HouseFrame.plan(w.eye) - SIMD3(0, 0, Self.eyeHeight)
        while step > 0, let next = w.path.first {
            let d = next - at, l = simd_length(d)
            if l <= step {
                at = next
                step -= l
                w.path.removeFirst()
            } else {
                at += d / l * step
                step = 0
            }
        }
        w.eye = HouseFrame.world(at + SIMD3(0, 0, Self.eyeHeight))
        w.floor = Self.floor(at.z, model: model, was: w.floor)
        if w.sinceLook > 1.8 {
            // Looks a little ahead on the way.
            var ahead = 1.1, aim = at
            for p in w.path {
                let l = simd_length(p - aim)
                if l >= ahead {
                    aim += (p - aim) / l * ahead
                    break
                }
                ahead -= l
                aim = p
            }
            let d = HouseFrame.world(aim) - HouseFrame.world(at)
            if simd_length(SIMD2(d.x, d.z)) > 0.1 {
                let k = min(1, dt * 3.2)
                w.yaw += remainder(atan2(-d.x, -d.z) - w.yaw, 2 * .pi) * k
                w.pitch += (max(-0.5, min(0.5, atan2(d.y, simd_length(SIMD2(d.x, d.z))))) - w.pitch) * k
            }
        }
        walk = w
    }

    private mutating func visit(_ dt: Float, model: HouseModel, walker: HouseWalker) -> Int? {
        guard var w = walk, w.touring, w.path.isEmpty else { return nil }
        w.pause -= dt
        guard w.pause <= 0 else {
            walk = w
            return nil
        }
        let here = HouseFrame.plan(w.eye), reached = model.room(at: PlanPoint(here.x, here.y), floor: w.floor)?.id
        while let next = w.tour.first {
            w.tour.removeFirst()
            guard next != reached, model.rooms.indices.contains(next) else { continue }
            let room = model.rooms[next]
            guard let stand = walker.standing(near: room.label, floor: room.floor),
                  let path = walker.route(
                    from: PlanPoint(here.x, here.y), floor: w.floor, to: PlanPoint(stand.x, stand.y), floor: room.floor)
            else { continue }
            w.path = Array(path.dropFirst())
            w.pause = 0.5
            break
        }
        if w.path.isEmpty { w.touring = false }
        walk = w
        return reached
    }

    static func floor(_ z: Double, model: HouseModel, was: Int) -> Int {
        // The floor whose level is nearest; on the stairs the last one holds.
        let best = model.floors.indices.min { abs(model.floors[$0].base - z) < abs(model.floors[$1].base - z) } ?? was
        guard best != was, model.floors.indices.contains(was) else { return best }
        return abs(model.floors[best].base - z) + 0.4 < abs(model.floors[was].base - z) ? best : was
    }
}

extension SIMD4 where Scalar == Float {
    var xyz: SIMD3<Float> { SIMD3(x, y, z) }
}
