#if canImport(RealityKit) && canImport(Metal) && !os(watchOS) && !os(visionOS) && !os(tvOS)
import CoreGraphics
import Metal
import RealityKit
import simd

/// The house in RealityKit: its meshes, what the devices do to them, and the
/// camera. Draws a frame when told to, into a texture; nothing runs between.
@available(macOS 15, iOS 18, *)
@MainActor
public final class HouseStage {
    public let model: HouseModel
    public private(set) var walker: HouseWalker?
    public var camera = HouseCamera()
    public private(set) var show = HouseShow()

    private let renderer: RealityRenderer
    private let eye = Entity()
    private let device: MTLDevice, queue: MTLCommandQueue
    private let paint: HousePaint
    private var floors: [HouseFloorEntity] = []
    private let things = Entity()
    private var badges: [String: (entity: ModelEntity, badge: HouseShow.Badge)] = [:]
    private var pictures: [HouseShow.Look: UnlitMaterial] = [:]
    private var fans: [String: (entity: Entity, fan: HouseShow.Fan, speed: Float)] = [:]
    private var pulses: [String: (rings: [ModelEntity], pulse: HouseShow.Pulse)] = [:]
    private var arcs: [HouseArcEntity] = []
    private var levels: [String: Float] = [:]
    private var clock: Float = 0
    private var burst: Float = 0
    private var dirty = true
    private var lit = true
    /// Points across a badge.
    public static let badgeSize: Float = 34
    /// The picture of a badge, square, by the host.
    public var picture: ((HouseShow.Look) -> CGImage?)?
    /// A tour reached this room.
    public var reached: ((Int) -> Void)?

    public init(_ model: HouseModel) throws {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { throw Failure.noMetal }
        self.model = model
        (self.device, self.queue) = (device, queue)
        renderer = try RealityRenderer()
        paint = try HousePaint(model, device: device)
        renderer.cameraSettings.colorBackground = .color(CGColor(srgbRed: 4 / 255, green: 7 / 255, blue: 12 / 255, alpha: 1))
        renderer.cameraSettings.isToneMappingEnabled = false
        renderer.cameraSettings.antialiasing = .multisample4X
        eye.components.set(PerspectiveCameraComponent(near: 0.05, far: 900, fieldOfViewInDegrees: 42, fieldOfViewOrientation: .vertical))
        renderer.entities.append(contentsOf: [eye, things])
        renderer.activeCamera = eye
        for f in model.floors {
            let e = try HouseFloorEntity(f, model: model, paint: paint, range: paint.floors[f.index])
            floors.append(e)
            renderer.entities.append(contentsOf: [e.root])
        }
    }

    enum Failure: Error { case noMetal }

    /// What walking needs; made off the main thread.
    public func adopt(_ walker: HouseWalker) { self.walker = walker }

    // MARK: What is shown

    public func apply(_ next: HouseShow) {
        guard next != show else { return }
        let was = show
        show = next
        dirty = true
        if next.lamps != was.lamps || next.room != was.room { lit = true }
        if next.walking != was.walking {
            // On foot a wall hides what is behind it.
            pictures = [:]
            for held in badges.values { held.entity.model?.materials = [material(held.badge.look)] }
        }
        if next.badges != was.badges { applyBadges() }
        if next.fans != was.fans { applyFans() }
        if next.pulses != was.pulses { applyPulses() }
        if next.arcs != was.arcs {
            arcs.forEach { $0.root.removeFromParent() }
            arcs = next.arcs.compactMap { HouseArcEntity($0) }
            arcs.forEach { things.addChild($0.root) }
        }
        if next.runs != was.runs, !next.arcs.isEmpty { burst = 3.3 }
        for i in floors.indices { floors[i].apply(next, count: floors.count) }
    }

    /// Something else changed (the camera, the size): draw again.
    public func touch() {
        dirty = true
        wake?()
    }

    /// Set by the view: the clock may have to start again.
    var wake: (() -> Void)?

    private func applyBadges() {
        let now = Dictionary(show.badges.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for (id, held) in badges where now[id] == nil {
            held.entity.removeFromParent()
            badges[id] = nil
        }
        for (id, badge) in now {
            if var held = badges[id] {
                if held.badge.look != badge.look { held.entity.model?.materials = [material(badge.look)] }
                held.badge = badge
                badges[id] = held
            } else {
                let e = ModelEntity(mesh: Self.square, materials: [material(badge.look)])
                things.addChild(e)
                badges[id] = (e, badge)
            }
        }
    }

    private static let square = MeshResource.generatePlane(width: 1, height: 1)

    private func material(_ look: HouseShow.Look) -> UnlitMaterial {
        if let made = pictures[look] { return made }
        var m = UnlitMaterial(applyPostProcessToneMap: false)
        if let image = picture?(look),
           let texture = try? TextureResource(image: image, options: .init(semantic: .color, mipmapsMode: .allocateAndGenerateAll)) {
            m.color = .init(tint: .white, texture: .init(texture))
        }
        m.blending = .transparent(opacity: .init(floatLiteral: 1))
        m.writesDepth = false
        m.readsDepth = show.walking
        pictures[look] = m
        return m
    }

    private func applyFans() {
        let now = Dictionary(show.fans.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for (id, held) in fans where now[id] == nil {
            held.entity.removeFromParent()
            fans[id] = nil
        }
        for (id, fan) in now {
            if fans[id] == nil {
                let e = Entity()
                var m = UnlitMaterial(applyPostProcessToneMap: false)
                m.color = .init(tint: .init(red: 0.81, green: 0.89, blue: 1, alpha: 1))
                for k in 0..<4 {
                    let blade = ModelEntity(mesh: .generateBox(size: SIMD3(0.52, 0.015, 0.12)), materials: [m])
                    let a = Float(k) * .pi / 2
                    blade.orientation = simd_quatf(angle: a, axis: SIMD3(0, 1, 0)) * simd_quatf(angle: 0.2, axis: SIMD3(1, 0, 0))
                    blade.position = SIMD3(cos(a), 0, -sin(a)) * 0.32
                    e.addChild(blade)
                }
                things.addChild(e)
                fans[id] = (e, fan, 0)
            } else {
                fans[id]?.fan = fan
            }
        }
    }

    private func applyPulses() {
        let now = Dictionary(show.pulses.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for (id, held) in pulses where now[id] == nil {
            held.rings.forEach { $0.removeFromParent() }
            pulses[id] = nil
        }
        for (id, pulse) in now {
            if pulses[id] == nil, let mesh = HouseShapes.ring {
                let rings = (0..<3).map { _ in ModelEntity(mesh: mesh, materials: [HouseShapes.glow(SIMD3(0.56, 0.89, 1), 1)]) }
                rings.forEach { things.addChild($0) }
                pulses[id] = (rings, pulse)
            } else {
                pulses[id]?.pulse = pulse
            }
        }
    }

    // MARK: Time

    /// Moves everything on. False: nothing moves any more, and the frame
    /// drawn after this call is the last one needed.
    public func step(_ dt: Float) -> Bool {
        var moving = false
        clock += dt
        if camera.isMoving {
            if let room = camera.step(dt, model: model, walker: walker) { reached?(room) }
            (moving, dirty) = (true, true)
        }
        for lamp in show.lamps {
            let now = levels[lamp.id] ?? 0, next = show.still ? lamp.level : HouseStage.near(now, lamp.level, dt * 7)
            if now != next {
                levels[lamp.id] = next
                (moving, dirty, lit) = (true, true, true)
            }
        }
        for i in floors.indices where floors[i].step(dt, still: show.still) { (moving, dirty) = (true, true) }
        for (id, held) in fans {
            let next = show.still ? 0 : HouseStage.near(held.speed, held.fan.speed * 14, dt * 2)
            fans[id]?.speed = next
            if next > 0.01 {
                held.entity.orientation *= simd_quatf(angle: next * dt, axis: SIMD3(0, 1, 0))
                (moving, dirty) = (true, true)
            }
        }
        if !pulses.isEmpty, !show.still { (moving, dirty) = (true, true) }
        if burst > 0 {
            burst -= dt
            (moving, dirty) = (true, true)
        }
        return moving
    }

    static func near(_ a: Float, _ b: Float, _ k: Float) -> Float {
        let next = a + (b - a) * min(1, k)
        return abs(next - b) < 0.004 ? b : next
    }

    /// Whether a frame would look different from the last one.
    public var needsFrame: Bool { dirty }

    /// How far the floor with this index is lifted now.
    public func lift(_ floor: Int) -> SIMD3<Float> {
        SIMD3(0, floors.indices.contains(floor) ? floors[floor].lift : 0, 0)
    }

    public func isShown(_ floor: Int) -> Bool { floors.indices.contains(floor) && floors[floor].alpha > 0.5 }

    // MARK: Drawing

    /// Draws into `target`; `points` is the view's size in points.
    /// `scheduled` runs on any thread, when the picture may be presented.
    public func draw(
        into target: MTLTexture, points: SIMD2<Float>, dt: Float, scheduled: @escaping @Sendable () -> Void = {},
        done: @escaping @Sendable () -> Void = {}
    ) throws {
        reshape(points.x / max(1, points.y))
        dirty = false
        let transform = camera.transform
        eye.transform = Transform(matrix: transform)
        eye.components.set(PerspectiveCameraComponent(
            near: camera.isWalking ? 0.05 : max(0.05, camera.pose.distance * 0.02), far: 900,
            fieldOfViewInDegrees: camera.fieldOfView, fieldOfViewOrientation: .vertical))
        if lit {
            lit = false
            let lamps = show.lamps.compactMap { l -> HousePaint.Lamp? in
                let level = levels[l.id] ?? 0
                return level > 0.003 ? .init(at: SIMD4(l.at, Float(l.room)), color: SIMD4(l.color * level, 0)) : nil
            }
            paint.draw(lamps, hot: show.room, queue: queue)
        }
        place(Transform(matrix: transform).rotation, height: points.y)
        let output = try RealityRenderer.CameraOutput(.singleProjection(colorTexture: target))
        try renderer.updateAndRender(
            deltaTime: TimeInterval(dt), cameraOutput: output, whenScheduled: { _ in scheduled() }, onComplete: { _ in done() })
    }

    private func place(_ turn: simd_quatf, height: Float) {
        let from = camera.eye, ahead = camera.forward
        let k = 2 * tan(camera.fieldOfView * .pi / 360) * Self.badgeSize / max(1, height)
        for held in badges.values {
            let at = held.badge.at + lift(held.badge.floor), depth = simd_dot(at - from, ahead)
            let on = depth > 0.2 && isShown(held.badge.floor)
            held.entity.isEnabled = on
            guard on else { continue }
            // A little towards the eye, off the wall it sits on.
            held.entity.position = at - ahead * min(0.1, depth * 0.2)
            held.entity.orientation = turn
            held.entity.scale = SIMD3(repeating: k * depth * (camera.isWalking ? min(1, 2.5 / depth + 0.35) : 1))
        }
        for held in fans.values {
            held.entity.position = held.fan.at + lift(held.fan.floor) + SIMD3(0, 0.12, 0)
            held.entity.isEnabled = isShown(held.fan.floor)
        }
        for held in pulses.values {
            for (i, ring) in held.rings.enumerated() {
                let t = show.still ? Float(i + 1) / 4 : (clock * 0.55 + Float(i) / 3).truncatingRemainder(dividingBy: 1)
                ring.isEnabled = isShown(held.pulse.floor)
                ring.position = held.pulse.at + lift(held.pulse.floor)
                ring.scale = SIMD3(repeating: 0.15 + t * 1.5)
                ring.components.set(OpacityComponent(opacity: (1 - t) * 0.8))
            }
        }
        for arc in arcs { arc.place(from: lift(arc.arc.fromFloor), to: lift(arc.arc.toFloor), dots: burst > 0 ? 3.3 - burst : nil) }
    }

    // MARK: Picking

    /// The badge under a point of the view.
    public func badge(at p: SIMD2<Float>, in size: SIMD2<Float>, reach: Float = 24) -> String? {
        badges.values.compactMap { held -> (id: String, d: Float)? in
            guard held.entity.isEnabled, isShown(held.badge.floor),
                  let at = camera.project(held.badge.at + lift(held.badge.floor), in: size) else { return nil }
            let d = simd_length(at.at - p)
            return d <= reach ? (held.badge.id, d + at.depth * 0.02) : nil
        }.min { $0.d < $1.d }?.id
    }

    /// The point of a floor under a point of the view, and its room.
    public func ground(at p: SIMD2<Float>, in size: SIMD2<Float>, height: Float = 0) -> (floor: Int, point: PlanPoint, room: Int?)? {
        let ray = camera.ray(p, in: size)
        var best: (t: Float, floor: Int, point: PlanPoint, room: Int?)?
        for f in model.floors where isShown(f.index) {
            for r in f.rooms {
                let room = model.rooms[r], y = Float(room.z.lowerBound) + lift(f.index).y + height
                guard abs(ray.along.y) > 1e-4 else { continue }
                let t = (y - ray.from.y) / ray.along.y
                guard t > 0.05, t < (best?.t ?? .infinity) else { continue }
                let w = HouseFrame.plan(ray.from + ray.along * t), q = PlanPoint(w.x, w.y)
                if room.contains(q) { best = (t, f.index, q, r) }
            }
        }
        return best.map { ($0.floor, $0.point, $0.room) }
    }

    /// The corners of the floors shown, at their foot and where they are cut.
    func corners() -> [SIMD3<Float>] {
        model.floors.flatMap { f -> [SIMD3<Float>] in
            let l = show.layout(of: f.index, count: model.floors.count)
            guard l.shown > 0.5 else { return [] }
            let top = l.cut.map { min(Float(f.top), Float(f.base) + $0) } ?? Float(f.top)
            let rings = f.outline.isEmpty ? f.rooms.map { model.rooms[$0].ring } : f.outline.map(\.outer)
            return rings.joined().flatMap { p in
                let a = HouseFrame.world(p, f.base) + SIMD3(0, l.lift, 0)
                return [a, SIMD3(a.x, top + l.lift, a.z)]
            }
        }
    }

    /// What the camera was last told to show whole. A hand on the camera
    /// ends it.
    enum Fitted { case house, room(Int) }
    var fitted: Fitted?
    /// It turns by itself, in a tile: it has to fit from every side.
    var turns = false {
        didSet { if turns != oldValue, case .house = fitted { frame(animated: false) } }
    }

    /// The drawing has another shape (a turned phone, a resized window):
    /// what was shown whole still is, unless someone has moved the camera.
    func reshape(_ aspect: Float) {
        guard abs(aspect - camera.aspect) > 0.001 else { return }
        camera.aspect = aspect
        dirty = true
        guard !camera.isWalking else { return }
        switch fitted {
        case .house: frame(animated: false)
        case .room(let r): frame(room: r, animated: false)
        case nil: break
        }
    }

    public func frame(animated: Bool) {
        fitted = .house
        let pitch: Float = show.floor == nil ? 0.52 : 0.86
        camera.show(
            turns ? camera.framingAllRound(corners(), yaw: camera.pose.yaw, pitch: pitch) : camera.framing(corners(), pitch: pitch),
            animated: animated)
        dirty = true
    }

    /// Straight from above, for the plan's sake.
    public func frame(room: Int, animated: Bool) {
        guard model.rooms.indices.contains(room) else { return }
        fitted = .room(room)
        let r = model.rooms[room], up = lift(r.floor)
        var a = HouseFrame.world(r.low, r.z.lowerBound) + up, b = HouseFrame.world(r.high, r.z.lowerBound + 1.2) + up
        (a, b) = (simd_min(a, b), simd_max(a, b))
        var pose = camera.framing(low: a, high: b, yaw: camera.pose.yaw, pitch: 0.8)
        pose.distance *= 1.35
        camera.show(pose, animated: animated)
        dirty = true
    }
}
#endif
