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
    public var camera = HouseCamera()
    public private(set) var show = HouseShow()

    private let renderer: RealityRenderer
    private let eye = Entity()
    private let device: MTLDevice, queue: MTLCommandQueue
    private let paint: HousePaint
    private var floors: [HouseFloorEntity] = []
    private let things = Entity()
    private let ground: ModelEntity?
    private var tethers: [ModelEntity] = []
    private var badges: [String: Mark] = [:]
    /// A device's mark, and how far it has grown from a point to an icon.
    private struct Mark {
        let entity: ModelEntity
        var badge: HouseShow.Badge
        var growth: Float?, goal: Float = 0
        /// Points across it as drawn last, and how far it had to move aside.
        var size: Float = 0, aside = SIMD2<Float>()
        /// It has been moved aside before, so `aside` is where it was.
        var settled = false
        var isIcon: Bool { badge.pointer || HouseMarks.isIcon(goal) }
        var look: HouseShow.Look { badge.pointer || HouseMarks.isIcon(growth ?? goal) ? badge.look : badge.dot }
    }
    private var pictures: [HouseShow.Look: UnlitMaterial] = [:]
    private var fans: [String: (entity: Entity, fan: HouseShow.Fan, speed: Float)] = [:]
    private var pulses: [String: (rings: [ModelEntity], pulse: HouseShow.Pulse)] = [:]
    private var arcs: [HouseArcEntity] = []
    private var levels: [String: Float] = [:]
    private var clock: Float = 0
    private var burst: Float = 0
    private var dirty = true
    private var lit = true
    /// The picture of a badge, square, by the host.
    public var picture: ((HouseShow.Look) -> CGImage?)?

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
        if paint.land.isEmpty {
            ground = nil
        } else {
            let paint = paint, first = paint.ground.lowerBound
            let mesh = try HouseFlatMesh(paint.land, uv: paint.land.indices.map { paint.corner(first + $0 / 3, $0 % 3) }, topology: .triangle)
            ground = ModelEntity(mesh: try mesh.resource(), materials: [paint.groundMaterial(alpha: 1)])
            ground?.isEnabled = false
            renderer.entities.append(ground!)
        }
        for f in model.floors {
            let e = try HouseFloorEntity(f, model: model, paint: paint, range: paint.floors[f.index])
            floors.append(e)
            renderer.entities.append(contentsOf: [e.root])
        }
    }

    enum Failure: Error { case noMetal }

    // MARK: What is shown

    public func apply(_ next: HouseShow) {
        guard next != show else { return }
        let was = show
        show = next
        dirty = true
        if next.lamps != was.lamps || next.room != was.room { lit = true }
        if next.badges != was.badges { applyBadges() }
        if next.fans != was.fans { applyFans() }
        if next.tethers != was.tethers { applyTethers() }
        if next.pulses != was.pulses { applyPulses() }
        if next.arcs != was.arcs {
            arcs.forEach { $0.root.removeFromParent() }
            arcs = next.arcs.compactMap { HouseArcEntity($0) }
            arcs.forEach { things.addChild($0.root) }
        }
        if next.runs != was.runs, !next.arcs.isEmpty { burst = 3.3 }
        for i in floors.indices { floors[i].apply(next, count: floors.count) }
        // A device came or went outside: the house as a whole has another
        // size. Not under a hand that is moving one.
        if case .house = fitted, !next.holdsMarks, outside() != framed { frame(animated: !next.still && !turns) }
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
                let was = held.look
                held.badge = badge
                if held.look != was { held.entity.model?.materials = [material(held.look)] }
                badges[id] = held
            } else {
                let held = Mark(entity: ModelEntity(mesh: Self.square, materials: [material(badge.pointer ? badge.look : badge.dot)]), badge: badge)
                things.addChild(held.entity)
                badges[id] = held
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
        m.readsDepth = false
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

    private func applyTethers() {
        tethers.forEach { $0.removeFromParent() }
        tethers = show.tethers.compactMap { t in
            let d = t.to - t.from, l = simd_length(d)
            guard l > 0.01 else { return nil }
            let e = ModelEntity(mesh: .generateBox(size: SIMD3(0.035, 0.035, l)), materials: [HouseShapes.glow(SIMD3(1, 0.72, 0.36), 0.9)])
            e.orientation = simd_quatf(from: SIMD3(0, 0, 1), to: d / l)
            things.addChild(e)
            return e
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
            camera.step(dt)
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
        for (id, held) in badges {
            guard let growth = held.growth, growth != held.goal else { continue }
            grow(id, to: show.still ? held.goal : HouseStage.near(growth, held.goal, dt * 9))
            (moving, dirty) = (true, true)
        }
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
            near: near, far: 900,
            fieldOfViewInDegrees: HouseCamera.fieldOfView, fieldOfViewOrientation: .vertical))
        if lit {
            lit = false
            let lamps = show.lamps.compactMap { l -> HousePaint.Lamp? in
                let level = levels[l.id] ?? 0
                return level > 0.003 ? .init(at: SIMD4(l.at, Float(l.room)), color: SIMD4(l.color * level, 0)) : nil
            }
            paint.draw(lamps, hot: show.room, queue: queue)
        }
        // What has yet to grow or shrink does so in the frames after this.
        if mark(points) { dirty = true }
        if place(Transform(matrix: transform).rotation, points, dt) { dirty = true }
        let output = try RealityRenderer.CameraOutput(.singleProjection(colorTexture: target))
        try renderer.updateAndRender(
            deltaTime: TimeInterval(dt), cameraOutput: output, whenScheduled: { _ in scheduled() }, onComplete: { _ in done() })
    }

    /// How far away the camera is when the floors shown just fit: kept until
    /// one of these changes.
    private struct Far: Equatable { var aspect: Float, apart: Float, floor: Int?, outside: [SIMD3<Float>] }
    private var far: (of: Far, distance: Float)?

    /// How much closer the camera is than the overview.
    private var zoom: Float {
        if case .house = fitted, !camera.isMoving { return 1 }
        let now = Far(aspect: camera.aspect, apart: show.apart, floor: show.floor, outside: outside())
        if far?.of != now { far = (now, camera.framing(corners(), pitch: overlook).distance) }
        return far!.distance / max(0.1, camera.pose.distance)
    }

    /// Decides for each device whether it is a point or an icon. True: some
    /// are on their way.
    private func mark(_ size: SIMD2<Float>) -> Bool {
        let from = camera.eye, ahead = camera.forward, zoom = zoom, view = min(size.x, size.y)
        let k = size.y / 2 / tan(HouseCamera.fieldOfView * .pi / 360)
        var moving = false
        for (id, held) in badges {
            let depth = simd_dot(held.badge.at + lift(held.badge.floor) - from, ahead)
            let goal = held.badge.near ? 1 : HouseMarks.growth(room: held.badge.room * k / max(0.1, depth), view: view, zoom: zoom)
            badges[id]?.goal = goal
            if held.growth == nil || show.still { grow(id, to: goal) } else if held.growth != goal { moving = true }
        }
        return moving
    }

    private func grow(_ id: String, to growth: Float) {
        guard var held = badges[id], held.growth != growth else { return }
        // It starts out drawn as a point.
        let was = held.growth == nil && !held.badge.pointer ? held.badge.dot : held.look
        held.growth = growth
        if held.look != was { held.entity.model?.materials = [material(held.look)] }
        badges[id] = held
    }

    /// Nothing nearer to the eye is drawn.
    private var near: Float { max(0.05, camera.pose.distance * 0.02) }

    /// What the icons moved apart for last, and for how many frames since.
    private var crowd: [SIMD2<Float>] = [], calm = 0
    /// So many frames after the last movement they stay where they are,
    /// come what may: a house at rest is not drawn again.
    static let settling = 90

    /// True: the icons are still making room for each other.
    private func place(_ turn: simd_quatf, _ view: SIMD2<Float>, _ dt: Float) -> Bool {
        let from = camera.eye, ahead = camera.forward
        let k = 2 * tan(HouseCamera.fieldOfView * .pi / 360) / max(1, view.y)
        // The nearest first, and the same ones in the same order each time.
        let pointer = show.badges.contains { $0.pointer }
        let shown = badges.values.compactMap { held -> (id: String, at: SIMD2<Float>, depth: Float, size: Float, growth: Float)? in
            guard isShown(held.badge.floor), let at = camera.project(held.badge.at + lift(held.badge.floor), in: view), at.depth > 0.2
            else { return nil }
            let icon = HouseMarks.icon(scale: 1 / (k * at.depth), view: max(view.x, view.y)), growth = held.growth ?? 0
            let size = pointer ? HouseMarks.pointed(growth, icon: icon) : HouseMarks.size(growth, dot: held.badge.dotSize, icon: icon)
            return (held.badge.id, at.at, at.depth, size, growth)
        }.sorted { $0.id < $1.id }
        let at = shown.map(\.at)
        var apart = HouseMarks.spread(
            at: at, size: shown.map(\.size), growth: shown.map { pointer ? 1 : $0.growth }, move: !show.holdsMarks && !pointer)
        var moving = false
        if pointer, !show.holdsMarks {
            calm = at == crowd ? calm + 1 : 0
            crowd = at
            let was = shown.map { s in badges[s.id].flatMap { $0.settled ? $0.aside : nil } }
            if calm < Self.settling || was.contains(where: { $0 == nil }) {
                apart.offset = HouseMarks.settle(at: at, size: apart.size, from: was, pull: 1 - exp(-min(0.1, dt) * 5))
                moving = zip(apart.offset, was).contains { simd_distance($0, $1 ?? .zero) > 0.05 }
            } else {
                apart.offset = was.map { $0 ?? .zero }
            }
        }
        for (i, s) in shown.enumerated() {
            badges[s.id]?.size = apart.size[i]
            badges[s.id]?.aside = apart.offset[i]
            badges[s.id]?.settled = pointer && !show.holdsMarks
        }
        let right = turn.act(SIMD3<Float>(1, 0, 0)), up = turn.act(SIMD3<Float>(0, 1, 0))
        for held in badges.values {
            let at = held.badge.at + lift(held.badge.floor), depth = simd_dot(at - from, ahead)
            let on = depth > 0.2 && isShown(held.badge.floor)
            held.entity.isEnabled = on
            guard on else { continue }
            // Seen in the same place and size, but close before the eye, the
            // nearest first: else the glass of a window in front of it, or
            // of one floor up, is drawn over it and takes its colour.
            let close = min(depth, near * (2 + depth / (depth + 20))), seen = at + (right * held.aside.x - up * held.aside.y) * k * depth
            held.entity.position = from + (seen - from) * close / depth
            held.entity.orientation = turn
            held.entity.scale = SIMD3(repeating: k * close * held.size)
        }
        // The ground goes with the lowest floor, which stands in it. The
        // light on it is that of the house as it stands, also with the
        // floors apart.
        let on = show.lamps.contains { $0.room == HouseShow.Lamp.outside && (levels[$0.id] ?? 0) > 0.003 }
        ground?.isEnabled = on && (show.floor.map { $0 <= model.entrance + 1 } ?? true)
        ground?.position = lift(0)
        for (e, t) in zip(tethers, show.tethers) {
            e.position = (t.from + t.to) / 2 + lift(t.floor)
            e.isEnabled = isShown(t.floor)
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
        return moving
    }

    // MARK: Picking

    /// The device under a point of the view: one drawn as an icon, or
    /// (`icons` false) one drawn as a point.
    public func badge(at p: SIMD2<Float>, in size: SIMD2<Float>, icons: Bool = true) -> String? {
        badges.values.compactMap { held -> (id: String, d: Float)? in
            guard held.isIcon == icons, held.entity.isEnabled, isShown(held.badge.floor),
                  let at = camera.project(held.badge.at + lift(held.badge.floor), in: size) else { return nil }
            let d = simd_length(at.at + held.aside - p)
            return d <= HouseMarks.reach(held.size, icon: icons, pointer: held.badge.pointer) ? (held.badge.id, d + at.depth * 0.02) : nil
        }.min { $0.d < $1.d }?.id
    }

    /// Where the devices are drawn, in points, and how far each had to move
    /// aside.
    func marksShown(in size: SIMD2<Float>) -> [(id: String, at: SIMD2<Float>, size: Float, moved: Float)] {
        badges.values.compactMap { held in
            guard held.entity.isEnabled, let at = camera.project(held.badge.at + lift(held.badge.floor), in: size) else { return nil }
            return (held.badge.id, at.at + held.aside, held.size, simd_length(held.aside))
        }.sorted { $0.id < $1.id }
    }

    /// Where a device is drawn in the view, and points across; nil: it does
    /// not show.
    public func mark(_ id: String, in size: SIMD2<Float>) -> (at: SIMD2<Float>, size: Float)? {
        marksShown(in: size).first { $0.id == id }.map { ($0.at, $0.size) }
    }

    /// The point of a floor under a point of the view, and its room; with
    /// `height`, where something that far above the floor is seen there, as
    /// `HouseModel.mark` has it. Where there is no room, the point at the
    /// height of the floor `outside`.
    public func ground(
        at p: SIMD2<Float>, in size: SIMD2<Float>, height: Float = 0, outside: Int? = nil
    ) -> (floor: Int, point: PlanPoint, room: Int?)? {
        let ray = camera.ray(p, in: size)
        var best: (t: Float, floor: Int, point: PlanPoint, room: Int?)?
        for f in model.floors where isShown(f.index) {
            for r in f.rooms {
                let room = model.rooms[r], up = lift(f.index).y
                guard let t = Self.meets(ray, room, height, lift: up), t > 0.05, t < (best?.t ?? .infinity) else { continue }
                let w = HouseFrame.plan(ray.from + ray.along * t), q = PlanPoint(w.x, w.y)
                if room.contains(q) { best = (t, f.index, q, r) }
            }
        }
        if best == nil, let outside, isShown(outside), abs(ray.along.y) > 1e-4 {
            let t = (Float(model.floors[outside].base) + lift(outside).y + height - ray.from.y) / ray.along.y
            let w = HouseFrame.plan(ray.from + ray.along * t), q = PlanPoint(w.x, w.y)
            // Towards the horizon everything is far away.
            if t > 0.05, let edge = model.nearestEdge(q, floor: outside), simd_distance(edge.point, q) < 3 * HouseModel.farthest {
                return (outside, q, nil)
            }
        }
        return best.map { ($0.floor, $0.point, $0.room) }
    }

    /// How far along a ray the points `height` above a room's floor are,
    /// which may slope to the west, or those under its ceiling.
    private static func meets(_ ray: (from: SIMD3<Float>, along: SIMD3<Float>), _ room: HouseModel.Room, _ height: Float, lift: Float) -> Float? {
        /// With the plane y = level + rise * (west of the room's east edge).
        func plane(_ level: Float, _ rise: Float) -> Float? {
            let k = ray.along.y + rise * ray.along.z
            guard abs(k) > 1e-4 else { return nil }
            return (level + lift + rise * (-ray.from.z - Float(room.low.y)) - ray.from.y) / k
        }
        guard let s = room.slope, room.high.y > room.low.y else { return plane(Float(room.z.lowerBound) + height, 0) }
        guard let t = plane(Float(s.x) + height, Float((s.y - s.x) / (room.high.y - room.low.y))) else { return nil }
        let top = Float(room.z.upperBound - HouseModel.markClear)
        return height > 0 && ray.from.y + ray.along.y * t - lift > top ? plane(top, 0) : t
    }

    /// The room seen under a point of the view: its floor, or a wall of it as
    /// high as the walls are drawn. In a small room most of what shows is wall.
    public func room(at p: SIMD2<Float>, in size: SIMD2<Float>) -> Int? {
        let ray = camera.ray(p, in: size), a = HouseFrame.plan(ray.from), d = HouseFrame.plan(ray.along)
        var best: (t: Double, room: Int)?
        for f in model.floors where isShown(f.index) {
            let l = show.layout(of: f.index, count: model.floors.count)
            for r in f.rooms {
                let room = model.rooms[r]
                let low = room.z.lowerBound + Double(l.lift)
                let high = l.cut.map { min(room.z.upperBound, f.base + Double($0)) } ?? room.z.upperBound
                guard abs(d.z) > 1e-6 else { continue }
                let ends = [(low - a.z) / d.z, (max(room.z.lowerBound, high) + Double(l.lift) - a.z) / d.z].sorted()
                let from = max(0.05, ends[0]), to = ends[1]
                guard to > from, from < (best?.t ?? .infinity) else { continue }
                if room.contains(PlanPoint(a.x + d.x * from, a.y + d.y * from)) { best = (from, r); continue }
                for (i, u) in room.ring.enumerated() {
                    let v = room.ring[(i + 1) % room.ring.count], ex = v.x - u.x, ey = v.y - u.y
                    let k = d.x * ey - d.y * ex
                    guard abs(k) > 1e-12 else { continue }
                    let t = ((u.x - a.x) * ey - (u.y - a.y) * ex) / k
                    let s = ((u.x - a.x) * d.y - (u.y - a.y) * d.x) / k
                    if t >= from, t <= to, s >= 0, s <= 1, t < (best?.t ?? .infinity) { best = (t, r) }
                }
            }
        }
        return best?.room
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
        } + outside()
    }

    /// The devices outside, on the floors shown, in the places they have
    /// when the floors have come to rest.
    private func outside() -> [SIMD3<Float>] {
        show.badges.filter { $0.beside != nil }.compactMap { b in
            let l = show.layout(of: b.floor, count: model.floors.count)
            return l.shown > 0.5 ? b.at + SIMD3(0, l.lift, 0) : nil
        }.sorted { ($0.x, $0.y, $0.z) < ($1.x, $1.y, $1.z) }
    }
    /// Those of the last `frame`.
    private var framed: [SIMD3<Float>] = []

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
        switch fitted {
        case .house: frame(animated: false)
        case .room(let r): frame(room: r, animated: false)
        case nil: break
        }
    }

    private var overlook: Float { show.floor == nil ? 0.52 : 0.86 }

    public func frame(animated: Bool) {
        fitted = .house
        framed = outside()
        let pitch = overlook
        camera.show(
            turns ? camera.framingAllRound(corners(), yaw: camera.pose.yaw, pitch: pitch) : camera.framing(corners(), pitch: pitch),
            animated: animated)
        dirty = true
    }

    /// Close to a room, from high enough to see into it.
    public func frame(room: Int, animated: Bool) {
        guard model.rooms.indices.contains(room) else { return }
        fitted = .room(room)
        let r = model.rooms[room], up = lift(r.floor)
        var a = HouseFrame.world(r.low, r.z.lowerBound) + up, b = HouseFrame.world(r.high, r.z.lowerBound + 1.2) + up
        (a, b) = (simd_min(a, b), simd_max(a, b))
        // With the devices outside its walls.
        for badge in show.badges where badge.beside == room {
            (a, b) = (simd_min(a, badge.at + up), simd_max(b, badge.at + up))
        }
        var pose = camera.framing(low: a, high: b, yaw: camera.pose.yaw, pitch: 0.8)
        pose.distance *= 1.35
        // A little low in the view: the room's name is at the top.
        pose.target.y += pose.distance * 0.1
        camera.show(pose, animated: animated)
        dirty = true
    }
}
#endif
