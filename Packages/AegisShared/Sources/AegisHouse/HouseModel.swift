import Foundation
import simd

/// A plan at given parameter values, as solid geometry: rooms, walls with
/// their openings, stairs, furniture, and the triangles to draw them.
public struct HouseModel: Sendable {
    public struct Room: Sendable, Identifiable, Equatable {
        /// Index into `rooms`.
        public var id: Int
        public var name: String
        /// Index into `floors`.
        public var floor: Int
        public var ring: [PlanPoint]
        public var low: PlanPoint, high: PlanPoint // its box
        /// Floor and ceiling.
        public var z: ClosedRange<Double>
        public var slope: PlanPoint?
        public var quiet: Bool
        public var area: Double
        /// Where its name goes, and where a visitor stands.
        public var label: PlanPoint

        public var size: PlanPoint { high - low }
        public func contains(_ p: PlanPoint) -> Bool { PlaneMath.contains(ring, p) }
        public func ground(at p: PlanPoint) -> Double {
            guard let s = slope, high.y > low.y else { return z.lowerBound }
            return s.x + (s.y - s.x) * min(1, max(0, (p.y - low.y) / (high.y - low.y)))
        }
    }

    public struct Window: Sendable, Equatable {
        public var ring: [PlanPoint], z: ClosedRange<Double>, middle: PlanPoint
        public var room: Int?
    }

    /// An outside door, drawn closed. An overhead door (a garage's) is left
    /// out of the mesh, so that it can move.
    public struct Panel: Sendable, Equatable {
        public var ring: [PlanPoint], z: ClosedRange<Double>
        public var width: Double
        public var middle: PlanPoint
        /// Points outside.
        public var normal: PlanPoint
        public var room: Int?
        public var isOverhead: Bool
    }

    public struct Step: Sendable, Equatable {
        public var ring: [PlanPoint], z: ClosedRange<Double>
    }

    public struct Object: Sendable, Equatable {
        public var type: String, ring: [PlanPoint], z: ClosedRange<Double>
        /// The side it looks to, along one of its sides.
        public var front: PlanPoint?
        public var isRound = false
        public var traits: Set<HousePlan.Trait> = [], glass: [PlanPoint] = []
    }

    /// A path of the blueprint: a thing from above, or a railing.
    public struct Symbol: Sendable, Equatable {
        public var points: [PlanPoint], closed: Bool
        /// Drawn thinner: inside it, or overhead.
        public var faint = false
    }

    public struct Floor: Sendable, Identifiable {
        public var id: String
        public var index: Int
        public var name: String
        /// Indices into `HouseModel.rooms`.
        public var rooms: [Int] = []
        /// The lowest floor and the highest ceiling of its rooms.
        public var base = 0.0, top = 0.0
        /// The walls without doors and openings.
        public var solid: [PlanePolygon] = []
        /// The outer edge of the walls, holes filled.
        public var outline: [PlanePolygon] = []
        /// The hole in this floor over the stairs from below, and the stairs
        /// that start here.
        public var well: [PlanePolygon] = [], run: [PlanePolygon] = []
        public var steps: [Step] = []
        /// Outside doors.
        public var panels: [Panel] = []
        public var doors: [Door] = []
        public var windows: [Window] = []
        public var objects: [Object] = []
        public var symbols: [Symbol] = []
        /// The tip of a pointed roof, when this floor has one.
        public var peak: Double?
        public var mesh = HouseMesh(), glass = HouseMesh()
    }

    public var rooms: [Room]
    public var floors: [Floor]
    /// The plan's outlines and paths at the same values, for the blueprint.
    public var entities: [HousePlan.Entity]
    public var fingerprint: String

    // MARK: Asking

    public func room(at p: PlanPoint, floor: Int) -> Room? {
        guard floors.indices.contains(floor) else { return nil }
        return floors[floor].rooms.first { rooms[$0].contains(p) }.map { rooms[$0] }
    }
    public func room(named name: String, floor: String? = nil) -> Room? {
        rooms.first { $0.name == name && (floor == nil || floors[$0.floor].id == floor) }
    }
    public func ground(at p: PlanPoint, floor: Int) -> Double {
        room(at: p, floor: floor)?.ground(at: p) ?? (floors.indices.contains(floor) ? floors[floor].base : 0)
    }
    public func entities(floor: String, layer: String) -> [HousePlan.Entity] {
        entities.filter { $0.floor == floor && $0.layer == layer }
    }

    // MARK: Building

    /// Off the calling actor. Floors are built side by side. nil when the
    /// task was cancelled.
    public static func build(_ plan: HousePlan, values: [String: Double] = [:]) async -> HouseModel? {
        let entities = plan.entities(at: values)
        let bare = rooms(plan, entities)
        return await withTaskGroup(of: Floor.self) { group -> HouseModel? in
            for i in bare.floors.indices {
                group.addTask(priority: .userInitiated) { Self.floor(i, plan, entities, bare, values) }
            }
            var model = bare
            for await f in group { model.floors[f.index] = f }
            return Task.isCancelled ? nil : model
        }
    }

    /// On this thread.
    public init(_ plan: HousePlan, values: [String: Double] = [:]) {
        let entities = plan.entities(at: values), bare = Self.rooms(plan, entities)
        self = bare
        floors = bare.floors.indices.map { Self.floor($0, plan, entities, bare, values) }
    }

    private init(rooms: [Room], floors: [Floor], entities: [HousePlan.Entity], fingerprint: String) {
        self.rooms = rooms
        self.floors = floors
        self.entities = entities
        self.fingerprint = fingerprint
    }

    private static func rooms(_ plan: HousePlan, _ entities: [HousePlan.Entity]) -> HouseModel {
        var floors = plan.floors.enumerated().map { Floor(id: $1.id, index: $0, name: $1.name) }
        var rooms: [Room] = []
        for e in entities where e.layer == HousePlan.Layer.rooms && e.kind == .area {
            guard let f = floors.firstIndex(where: { $0.id == e.floor }), let z = e.z else { continue }
            let ring = e.ring
            var low = ring[0], high = ring[0]
            for p in ring {
                low = simd_min(low, p)
                high = simd_max(high, p)
            }
            floors[f].rooms.append(rooms.count)
            rooms.append(Room(id: rooms.count, name: e.name ?? "", floor: f, ring: ring, low: low, high: high, z: z,
                              slope: e.slope, quiet: e.quiet, area: abs(PlaneMath.signedArea(ring)),
                              label: low + (e.label ?? PlanPoint(0.5, 0.5)) * (high - low)))
        }
        for f in floors.indices {
            let z = floors[f].rooms.map { rooms[$0].z }
            // A floor without rooms stands where its walls do.
            let w = z.isEmpty ? entities.filter { $0.floor == floors[f].id }.compactMap(\.z) : z
            floors[f].base = w.map(\.lowerBound).min() ?? 0
            floors[f].top = w.map(\.upperBound).max() ?? 0
        }
        return HouseModel(rooms: rooms, floors: floors, entities: entities, fingerprint: plan.fingerprint)
    }

    private static func floor(_ index: Int, _ plan: HousePlan, _ entities: [HousePlan.Entity],
                              _ model: HouseModel, _ values: [String: Double]) -> Floor {
        typealias Clip = PlaneClipper
        typealias Layer = HousePlan.Layer
        var F = model.floors[index]
        let base = F.base
        let own = F.rooms.map { model.rooms[$0] }
        func areas(_ layer: String, _ kind: HousePlan.Kind = .area) -> [HousePlan.Entity] {
            entities.filter { $0.floor == F.id && $0.layer == layer && $0.kind == kind }
        }
        func union(_ e: [HousePlan.Entity]) -> [PlanePolygon] { Clip.union(e.map(\.ring)) }
        func steps(_ floor: String) -> [Step] {
            entities.filter { $0.floor == floor && $0.layer == Layer.stairs && $0.kind == .area }
                .compactMap { e in e.z.map { Step(ring: e.ring, z: $0) } }
        }
        let roomAt = { (p: PlanPoint) in own.first { $0.contains(p) }?.id }
        var mesh = HouseMesher(roomAt: roomAt), glass = HouseMesher(roomAt: roomAt)

        let walls = areas(Layer.walls).filter { $0.z != nil }
        let W = Clip.subtract(union(areas(Layer.walls, .hole)), from: union(walls))
        // A thin door outline is the leaf itself, standing open.
        let thin = { (e: HousePlan.Entity) in (PlaneMath.sides(e.ring).min() ?? 0) < 0.05 }
        let leaves = areas(Layer.doors).filter { $0.z != nil && thin($0) }
        let doors = areas(Layer.doors).filter { $0.z != nil && !thin($0) }
        let windows = areas(Layer.windows).filter { $0.z != nil }
        let openings = areas(Layer.openings).filter { $0.z != nil }
        F.steps = steps(F.id)
        F.run = Clip.union(F.steps.map(\.ring))
        if index > 0 {
            F.well = Clip.union(steps(model.floors[index - 1].id).filter { $0.z.upperBound > base - 2.05 }.map(\.ring))
        }
        F.solid = Clip.subtract(union(doors + openings), from: W)
        F.outline = Clip.union(W.map(\.outer))
        F.objects = areas(Layer.objects).compactMap { e in e.z.map { Object(type: e.type ?? "", ring: e.ring, z: $0, front: e.front, isRound: e.isRound, traits: e.traits, glass: e.glass) } }
        F.windows = windows.map { e in
            let m = PlaneMath.middle(e.ring)
            return Window(ring: e.ring, z: e.z!, middle: m, room: beside(e.ring, roomAt).compactMap { $0 }.first)
        }

        // Walls of different height are raised one height at a time, tallest
        // first, each where no taller one stands.
        let cuts = doors + windows + openings
        let full = Clip.subtract(F.run, from: Clip.subtract(union(cuts), from: W))
        let tops = Dictionary(grouping: walls) { ($0.z!.upperBound * 1000).rounded() / 1000 }
        var taller: [PlanePolygon] = []
        for (top, l) in tops.sorted(by: { $0.key > $1.key }) {
            let here = Clip.subtract(taller, from: union(l))
            mesh.prism(Clip.intersection(full, here), base, top, .wall)
            for e in cuts {
                let c = Clip.intersection(Clip.intersection(W, Clip.union([e.ring])), here), z = e.z!
                if c.isEmpty { continue }
                if z.lowerBound > base + 0.02 { mesh.prism(c, base, min(top, z.lowerBound), .wall) }
                if top > z.upperBound + 0.02 { mesh.prism(c, z.upperBound, top, .wall, .init(under: true)) }
                if e.layer == Layer.windows { glass.prism(c, z.lowerBound, min(top, z.upperBound), .glass) }
            }
            taller = Clip.union(taller, here)
        }
        // A wall under the stairs reaches up to the step above it.
        for s in F.steps where s.z.upperBound > base + 0.4 {
            mesh.prism(Clip.intersection(W, Clip.union([s.ring])), base, s.z.upperBound - 0.2, .wall, .init(edges: false))
        }

        if own.count == 1, let p = plan.parameters.first(where: { $0.id == F.id + "_peak" }) {
            F.peak = base + (plan.settled(values)[p.id] ?? p.value)
        }
        for r in own {
            let ring = Clip.union([r.ring])
            for p in Clip.subtract(F.well, from: ring) { mesh.cap(p, up: true, .floor, room: r.id) { r.ground(at: $0) } }
            if let peak = F.peak {
                let c = PlaneMath.middle(r.ring), tip = SIMD3(c, peak)
                let corners = PlaneMath.signedArea(r.ring) > 0 ? r.ring : r.ring.reversed()
                for i in corners.indices {
                    let a = SIMD3(corners[i], r.z.upperBound), b = SIMD3(corners[(i + 1) % corners.count], r.z.upperBound)
                    guard simd_length(simd_cross(a - b, tip - b)) > 0 else { continue }
                    mesh.line(a, tip)
                    mesh.line(a, b)
                }
            }
        }
        for s in F.steps {
            mesh.prism(Clip.union([s.ring]), s.z.upperBound - 0.2, s.z.upperBound, .stair, .init(under: true, foot: false))
        }
        var open = leaves.map { ($0.ring, $0.z!) }
        for e in leaves { mesh.prism(Clip.union([e.ring]), e.z!.lowerBound + 0.01, e.z!.upperBound - 0.02, .door) }
        // Leaves the plan has only as a drawn outline.
        for e in areas(Layer.doors, .line) where e.points.count == 5 && e.isClosed {
            let s = PlaneMath.sides(e.ring), m = PlaneMath.middle(e.ring)
            guard s.min()! < 0.04, s.max()! > 0.2,
                  !leaves.contains(where: { PlaneMath.length(PlaneMath.middle($0.ring) - m) < 0.1 }) else { continue }
            mesh.prism(Clip.union([e.ring]), base + 0.01, base + 2.1, .door)
            open.append((Array(e.ring.prefix(4)), base...base + 2.1))
        }
        rail(&mesh, &F, entities.filter { $0.floor == F.id && $0.layer == Layer.railing }, roomAt)
        furnish(&mesh, &glass, &F, own)

        for e in doors {
            let c = PlaneMath.middle(e.ring), sides = beside(e.ring, roomAt)
            guard let k = longest(e.ring) else { continue }
            let r = e.ring, d = r[(k + 1) % r.count] - r[k], l = PlaneMath.length(d)
            let u = d / l * (l / 2), n = PlanPoint(-d.y, d.x) / l, t = n * 0.025
            guard sides[0] == nil || sides[1] == nil else {
                // Its leaf hangs at one of its ends.
                let leaf = open.first { leaf, _ in
                    leaf.count == 4 && abs((PlaneMath.sides(leaf).max() ?? 0) - l) < 0.3
                        && leaf.contains { p in min(PlaneMath.length(p - c - u), PlaneMath.length(p - c + u)) < 0.15 }
                }
                F.doors.append(Door(
                    kind: .hinged, ring: leaf?.0 ?? [c - u - t, c + u - t, c + u + t, c - u + t], z: leaf?.1 ?? e.z!, from: c - u, to: c + u, sides: sides,
                    stands: leaf != nil, inwards: n))
                continue
            }
            F.doors.append(Door(
                kind: l > 3 ? .overhead : .hinged, ring: [c - u - t, c + u - t, c + u + t, c - u + t], z: e.z!,
                from: sides[0] == nil ? c + u : c - u, to: sides[0] == nil ? c - u : c + u, sides: sides, panel: F.panels.count, inwards: sides[0] == nil ? -n : n))
            F.panels.append(Panel(ring: [c - u - t, c + u - t, c + u + t, c - u + t], z: e.z!, width: l, middle: c,
                                  normal: sides[0] == nil ? n : -n, room: sides[0] ?? sides[1], isOverhead: l > 3))
        }
        for e in openings where e.z!.lowerBound < base + 0.3 {
            let c = PlaneMath.middle(e.ring), sides = beside(e.ring, roomAt)
            guard let k = longest(e.ring), sides.contains(where: { $0 != nil }) else { continue }
            let d = e.ring[(k + 1) % e.ring.count] - e.ring[k], l = PlaneMath.length(d)
            F.doors.append(Door(
                kind: .opening, ring: e.ring, z: e.z!, from: c - d / 2, to: c + d / 2, sides: sides, inwards: PlanPoint(-d.y, d.x) / l))
        }
        for p in F.panels where !p.isOverhead {
            mesh.prism(Clip.union([p.ring]), p.z.lowerBound + 0.01, p.z.upperBound - 0.01, .door)
        }
        F.mesh = mesh.mesh()
        F.glass = glass.mesh()
        return F
    }

    private static func longest(_ ring: [PlanPoint]) -> Int? {
        let s = PlaneMath.sides(ring)
        return s.indices.max { s[$0] < s[$1] }
    }

    /// The rooms on the two sides of a door or window: left of its longest
    /// side, then right.
    private static func beside(_ ring: [PlanPoint], _ roomAt: (PlanPoint) -> Int?) -> [Int?] {
        guard let k = longest(ring) else { return [nil, nil] }
        let d = ring[(k + 1) % ring.count] - ring[k], c = PlaneMath.middle(ring)
        let n = PlanPoint(-d.y, d.x) / PlaneMath.length(d) * 0.4
        return [roomAt(c + n), roomAt(c - n)]
    }

    private static func rail(_ m: inout HouseMesher, _ F: inout Floor, _ entities: [HousePlan.Entity], _ roomAt: (PlanPoint) -> Int?) {
        let railing = HouseRailing(entities, walls: F.solid)
        guard let first = railing.paths.first ?? railing.posts.first.map({ [$0] }) else { return }
        let steps = F.steps, base = F.base
        let solids = railing.solids { p in
            // Beside a stair it stands on the step next to it.
            steps.filter { s in
                PlaneMath.contains(s.ring, p) || s.ring.indices.contains { PlaneMath.length(PlaneMath.nearest(p, s.ring[$0], s.ring[($0 + 1) % s.ring.count]) - p) < 0.12 }
            }.map(\.z.upperBound).max() ?? base
        }
        m.add(solids, .plan, room: roomAt(first[0]) ?? first.last.flatMap(roomAt))
        for path in railing.paths { F.symbols.append(.init(points: path, closed: false)) }
        for p in railing.posts {
            let r = HouseRailing.post / 2
            F.symbols.append(.init(points: HouseSolids.rect(p.x - r, p.y - r, p.x + r, p.y + r), closed: true))
        }
    }

    private static func furnish(_ m: inout HouseMesher, _ glass: inout HouseMesher, _ F: inout Floor, _ rooms: [Room]) {
        let given = F.objects
        func room(_ p: PlanPoint) -> Room? { rooms.first { $0.contains(p) } }
        for i in given.indices {
            let at = room(PlaneMath.middle(given[i].ring))
            F.objects[i].front = HouseFurniture.front(of: given[i], among: given, walls: F.solid, middle: at?.label)
        }
        let counters = HouseCounters(F.objects, walls: F.solid)
        counters.build(&m) { room($0)?.id }
        for r in counters.runs {
            for p in r.outline { F.symbols += p.rings.map { .init(points: $0, closed: true) } }
        }
        for o in F.objects where !HouseCounters.isCounter(o) {
            let middle = PlaneMath.middle(o.ring), at = room(middle)
            var o = o
            let worktop = HouseFurniture.Kind(o.type, height: 1) == .sink ? HouseCounters.worktop(under: o, given) : nil
            if let worktop { o.z = min(o.z.lowerBound, worktop - 0.1)...worktop }
            guard let thing = HouseFurniture(o) else {
                m.prism(PlaneClipper.union([o.ring]), o.z.lowerBound, o.z.upperBound, .object, .init(room: at?.id))
                F.symbols.append(.init(points: o.ring, closed: true))
                continue
            }
            let solids = thing.solids(floor: o.z.lowerBound - (at?.ground(at: middle) ?? F.base), sunk: worktop != nil)
            m.add(solids, thing.stand, room: at?.id, cut: .vanish)
            glass.add(glass: solids, thing.stand, room: at?.id)
            if let lid = thing.lid, o.z.upperBound > F.base + 1.1 {
                m.lid(lid, at: o.z.upperBound - 0.004, foot: o.z.lowerBound, room: at?.id)
            }
            F.symbols += thing.symbol
        }
    }
}

/// Built houses by plan and values, so that a tile, the full window and a
/// second visit share one. Two askers for the same house wait for one build.
public actor HouseModelCache {
    public static let shared = HouseModelCache()

    private struct Key: Hashable { var plan: String; var values: [String: Double] }
    private var building: [Key: Task<HouseModel, Never>] = [:]
    private var recent: [Key] = []
    private let limit: Int

    public init(limit: Int = 3) { self.limit = max(1, limit) }

    public func model(_ plan: HousePlan, values: [String: Double] = [:]) async -> HouseModel {
        let key = Key(plan: plan.fingerprint, values: plan.settled(values))
        recent.removeAll { $0 == key }
        recent.append(key)
        while recent.count > limit { building[recent.removeFirst()] = nil }
        if let t = building[key] { return await t.value }
        let t = Task.detached(priority: .userInitiated) {
            await HouseModel.build(plan, values: key.values) ?? HouseModel(plan, values: key.values)
        }
        building[key] = t
        return await t.value
    }

    public func clear() {
        building = [:]
        recent = []
    }
}
