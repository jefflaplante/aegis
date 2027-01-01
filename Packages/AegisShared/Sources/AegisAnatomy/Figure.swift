import Foundation
import simd

/// The body as triangles on joints, and the numbers of its muscle areas.
struct Figure {
    struct Index: Decodable {
        let vertices: Int
        let indices: Int
        /// The corner positions are counted from, and the size of a count.
        let low: [Float]
        let step: Float
        /// The largest distance kept from a vertex to its area's border.
        let reach: Float
        let joints: [String]
        let parents: [Int]
        let rest: [[Float]]
        let areas: [String]
        /// An area's number on the left is this much above the right one's.
        let left: Int
        /// An area of several parts has a number for each.
        let blocks: [String: [Int]]
        /// Areas the standing drawing leaves without a line down the middle.
        let whole: [Int]
        let block: [Int]

        func numbers(of area: String) -> [Int] {
            if let several = blocks[area] { return several }
            guard let i = areas.firstIndex(of: area), i > 0 else { return [] }
            return [i, i + left]
        }
    }

    /// As the shader reads it: 20 bytes.
    static let stride = 20
    let vertices: Data
    let indices: [UInt32]

    init(_ raw: Data, _ index: Index) throws {
        let n = index.vertices, m = index.indices
        guard raw.count == n * 19 + m * 3 else { throw ExerciseGuide.Failure.damaged }
        var out = Data(count: n * Self.stride)
        var list = [UInt32](repeating: 0, count: m)
        var sound = true
        raw.withUnsafeBytes { (from: UnsafeRawBufferPointer) in
            out.withUnsafeMutableBytes { (to: UnsafeMutableRawBufferPointer) in
                /// A run of 16-bit numbers kept as differences.
                func number(_ at: Int, _ place: Int) {
                    var value: Int16 = 0
                    for i in 0..<n {
                        value = value &+ Packed.unzigzag(UInt16(from[at + i]) | UInt16(from[at + n + i]) << 8)
                        to.storeBytes(of: UInt16(bitPattern: value).littleEndian, toByteOffset: i * Self.stride + place, as: UInt16.self)
                    }
                }
                func byte(_ at: Int, _ place: Int) {
                    for i in 0..<n { to[i * Self.stride + place] = from[at + i] }
                }
                for k in 0..<3 { number(k * 2 * n, k * 2) }
                for k in 0..<3 { byte((6 + k) * n, 8 + k) }
                byte(9 * n, 11)
                number(10 * n, 6)
                for k in 0..<4 { byte((12 + k) * n, 12 + k) }
                for k in 0..<3 { byte((16 + k) * n, 16 + k) }
                for i in 0..<n {
                    let at = i * Self.stride + 16
                    to[at + 3] = UInt8(truncatingIfNeeded: 255 - Int(to[at]) - Int(to[at + 1]) - Int(to[at + 2]))
                }
            }
            // Counted back from the next vertex not used yet.
            let at = 19 * n
            var top = 0
            for i in 0..<m {
                let back = Int(from[at + i]) | Int(from[at + m + i]) << 8 | Int(from[at + 2 * m + i]) << 16
                let value = top - back
                guard value >= 0, value < n else { sound = false; return }
                list[i] = UInt32(value)
                if back == 0 { top += 1 }
            }
        }
        guard sound else { throw ExerciseGuide.Failure.damaged }
        vertices = out
        indices = list
    }
}

enum Packed {
    static func unzigzag(_ v: UInt16) -> Int16 { Int16(bitPattern: v >> 1) ^ -Int16(bitPattern: v & 1) }
}

/// One exercise's repetition: where every joint and every piece of the
/// equipment is, at any time of it.
struct FigureMotion {
    struct Part: Decodable {
        let t: String
        let s: [Float]
        let p: [Float]?
        let q: [Float]?
        /// The moving thing it belongs to.
        let k: Int?
        /// The two ends of a cable.
        let a: Int?
        let b: Int?
        /// Always clear: it stands before the body.
        let glass: Int?

        var place: SIMD3<Float> { p.map { SIMD3($0[0], $0[1], $0[2]) } ?? .zero }
        var turn: simd_quatf { q.map { simd_quatf(vector: SIMD4($0[0], $0[1], $0[2], $0[3])) } ?? simd_quatf(ix: 0, iy: 0, iz: 0, r: 1) }
    }

    private struct Detail: Decodable {
        let joints: [String]
        let still: [String: [Float]]
        let parts: [Part]
        let tracks: Int
        let points: Int
    }

    struct Pose {
        /// What carries a vertex of the standing figure to where it is now.
        var bones: [simd_float4x4]
        /// Where each part of the equipment is.
        var parts: [simd_float4x4]
    }

    let move: ExerciseGuide.Move
    let parts: [Part]
    private let moving: [Int]
    private let still: [simd_quatf]
    private let parents: [Int]
    private let rest: [SIMD3<Float>]
    private let origin: [SIMD3<Float>]
    private let root: Int
    private let tracks: Int
    private let width: Int
    private let rows: [Float]

    init(_ move: ExerciseGuide.Move, in guide: ExerciseGuide) throws {
        let index = guide.figure
        let detail = try JSONDecoder().decode(Detail.self, from: guide.block(move.detail))
        let numbers = Dictionary(index.joints.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { a, _ in a })
        self.move = move
        parts = detail.parts
        moving = detail.joints.compactMap { numbers[$0] }
        tracks = detail.tracks
        width = moving.count * 4 + 3 + tracks * 7 + detail.points * 3
        still = index.joints.map { name in
            detail.still[name].map { simd_quatf(vector: SIMD4($0[0], $0[1], $0[2], $0[3])) } ?? simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
        }
        parents = index.parents
        rest = index.rest.map { SIMD3($0[0], $0[1], $0[2]) }
        var origin = rest
        for (i, parent) in parents.enumerated() where parent >= 0 { origin[i] += origin[parent] }
        self.origin = origin
        root = numbers["root"] ?? 0
        let raw = try guide.block(move.rows), n = move.frames
        // Copies, for the closures below run before all of it is set.
        let width = width, tracks = tracks
        guard n > 3, moving.count == detail.joints.count, raw.count == n * width * 2 else { throw ExerciseGuide.Failure.damaged }
        for part in parts {
            guard part.k.map({ $0 < tracks }) ?? true, max(part.a ?? 0, part.b ?? 0) < max(1, detail.points) else {
                throw ExerciseGuide.Failure.damaged
            }
        }
        // A column a number, kept as differences of differences.
        var rows = [Float](repeating: 0, count: n * width)
        raw.withUnsafeBytes { (from: UnsafeRawBufferPointer) in
            for column in 0..<width {
                var speed: Int16 = 0, value: Int16 = 0
                for i in 0..<n {
                    let at = column * n + i
                    speed = speed &+ Packed.unzigzag(UInt16(from[at]) | UInt16(from[n * width + at]) << 8)
                    value = value &+ speed
                    rows[i * width + column] = Float(value)
                }
            }
        }
        self.rows = rows
    }

    /// The pose at a time in seconds; the repetition goes round.
    func pose(at time: Double) -> Pose {
        let n = move.frames
        let turns = time / move.secs
        let u = (turns - turns.rounded(.down)) * Double(n)
        let i = min(n - 1, Int(u)), f = Float(u - Double(i))
        let a = ((i + n - 1) % n) * width, b = i * width, c = ((i + 1) % n) * width, d = ((i + 2) % n) * width
        // A curve through four frames, so nothing changes speed in a step.
        func value(_ j: Int) -> Float {
            let A = rows[a + j], B = rows[b + j], C = rows[c + j], D = rows[d + j]
            let bend = 2 * A - 5 * B + 4 * C - D + f * (3 * (B - C) + D - A)
            return B + 0.5 * f * (C - A + f * bend)
        }
        func point(_ j: Int) -> SIMD3<Float> { SIMD3(value(j), value(j + 1), value(j + 2)) * 1e-4 }
        func turn(_ j: Int) -> simd_quatf { simd_normalize(simd_quatf(vector: SIMD4(value(j), value(j + 1), value(j + 2), value(j + 3)))) }

        var turnsNow = still
        for (k, joint) in moving.enumerated() { turnsNow[joint] = turn(k * 4) }
        var k = moving.count * 4
        let stand = point(k)
        k += 3
        let first = k, ends = k + tracks * 7

        var world = [simd_float4x4](repeating: matrix_identity_float4x4, count: rest.count)
        for j in rest.indices {
            let own = Self.matrix(j == root ? stand : rest[j], turnsNow[j])
            world[j] = parents[j] < 0 ? own : world[parents[j]] * own
        }
        let bones = zip(world, origin).map { matrix, at in
            matrix * simd_float4x4(columns: (SIMD4(1, 0, 0, 0), SIMD4(0, 1, 0, 0), SIMD4(0, 0, 1, 0), SIMD4(-at, 1)))
        }
        let parts = self.parts.map { part -> simd_float4x4 in
            if part.t == "link", let a = part.a, let b = part.b {
                let from = point(ends + a * 3), to = point(ends + b * 3), way = to - from, length = simd_length(way)
                let turn = length > 1e-6 ? Self.turn(toward: way / length) : simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
                var matrix = Self.matrix((from + to) / 2, turn)
                matrix.columns.0 *= max(length, 1e-4)
                return matrix
            }
            guard let k = part.k else { return Self.matrix(part.place, part.turn) }
            return Self.matrix(point(first + k * 7), turn(first + k * 7 + 3)) * Self.matrix(part.place, part.turn)
        }
        return Pose(bones: bones, parts: parts)
    }

    static func matrix(_ place: SIMD3<Float>, _ turn: simd_quatf) -> simd_float4x4 {
        var m = simd_float4x4(turn)
        m.columns.3 = SIMD4(place, 1)
        return m
    }

    /// The turn that carries +X to a direction, also to the one against it.
    static func turn(toward way: SIMD3<Float>) -> simd_quatf {
        way.x < -0.99999 ? simd_quatf(angle: .pi, axis: SIMD3(0, 1, 0)) : simd_quatf(from: SIMD3(1, 0, 0), to: way)
    }
}
