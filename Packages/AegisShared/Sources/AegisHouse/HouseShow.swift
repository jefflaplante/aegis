import Foundation
import simd

/// What is to be seen in the house: the drawing's whole input besides the
/// plan and the camera. Points are in the scene's frame, floors together.
public struct HouseShow: Equatable, Sendable {
    /// A light. It lights its own room and no other, or, with `room`
    /// `outside`, the outer walls and the ground.
    public struct Lamp: Equatable, Sendable {
        public var id: String, room: Int, at: SIMD3<Float>
        public var color: SIMD3<Float>
        /// 0 off, 1 full.
        public var level: Float
        /// In place of a room.
        public static let outside = -2
        public init(id: String, room: Int, at: SIMD3<Float>, color: SIMD3<Float>, level: Float) {
            (self.id, self.room, self.at, self.color, self.level) = (id, room, at, color, level)
        }
    }

    /// A device's round mark: an icon near its room, a point from afar
    /// (`HouseMarks`).
    public struct Badge: Equatable, Sendable {
        public var id: String, floor: Int, at: SIMD3<Float>, look: Look
        /// The point: its look, with no symbol, and points across.
        public var dot: Look, dotSize: Float
        /// The side of a square as large as its room, in metres.
        public var room: Float
        /// An icon however far away.
        public var near: Bool
        /// Always an icon, small from afar: there is a pointer to hit it.
        public var pointer: Bool
        /// It is outside the house, next to this room.
        public var beside: Int?
        public init(
            id: String, floor: Int, at: SIMD3<Float>, look: Look, dot: Look? = nil, dotSize: Float = HouseMarks.dot, room: Float = 3,
            near: Bool = false, beside: Int? = nil, pointer: Bool = false
        ) {
            (self.id, self.floor, self.at, self.look) = (id, floor, at, look)
            (self.dot, self.dotSize, self.room, self.near) = (dot ?? look.point(look.border), dotSize, room, near)
            (self.beside, self.pointer) = (beside, pointer)
        }
    }

    public struct Look: Hashable, Sendable {
        /// An SF Symbol; empty for a point.
        public var symbol: String
        /// 0xRRGGBB.
        public var glyph: UInt32, fill: UInt32, border: UInt32
        public var heavy: Bool
        public var opacity: Double
        public init(symbol: String, glyph: UInt32, fill: UInt32, border: UInt32, heavy: Bool = false, opacity: Double = 1) {
            (self.symbol, self.glyph, self.fill) = (symbol, glyph, fill)
            (self.border, self.heavy, self.opacity) = (border, heavy, opacity)
        }
        /// The same device as a point in one colour.
        public func point(_ color: UInt32) -> Look {
            Look(symbol: "", glyph: color, fill: color, border: color, heavy: heavy, opacity: opacity)
        }
    }

    public struct Fan: Equatable, Sendable {
        public var id: String, floor: Int, at: SIMD3<Float>, speed: Float
        public init(id: String, floor: Int, at: SIMD3<Float>, speed: Float) {
            (self.id, self.floor, self.at, self.speed) = (id, floor, at, speed)
        }
    }

    public struct Pulse: Equatable, Sendable {
        public var id: String, floor: Int, at: SIMD3<Float>
        public init(id: String, floor: Int, at: SIMD3<Float>) { (self.id, self.floor, self.at) = (id, floor, at) }
    }

    /// An overhead door (`HouseModel.Panel`) or a blind before a window.
    public struct Cover: Equatable, Sendable {
        public var floor: Int
        /// Into the floor's `panels` or `windows`.
        public var index: Int
        public var isDoor: Bool
        /// 0 closed, 1 open.
        public var open: Float
        /// Its state is not known: drawn faint.
        public var faint: Bool
        public init(floor: Int, index: Int, isDoor: Bool, open: Float, faint: Bool = false) {
            (self.floor, self.index, self.isDoor, self.open, self.faint) = (floor, index, isDoor, open, faint)
        }
    }

    /// A doorway to be seen: its door is not locked, stands open, or both.
    public struct Doorway: Hashable, Sendable {
        public var floor: Int
        /// Into the floor's `doors`.
        public var index: Int
        public var unlocked: Bool, open: Bool
        public init(floor: Int, index: Int, unlocked: Bool = false, open: Bool = false) {
            (self.floor, self.index, self.unlocked, self.open) = (floor, index, unlocked, open)
        }
        /// 0xRRGGBB.
        public static let red: UInt32 = 0xFF5A78, amber: UInt32 = 0xFFB85C
        /// Not locked weighs more than open.
        public var color: UInt32 { unlocked ? Self.red : Self.amber }
    }

    /// From a trigger to a target of the automation looked at.
    public struct Arc: Equatable, Sendable {
        public var from: SIMD3<Float>, fromFloor: Int, to: SIMD3<Float>, toFloor: Int
        public init(from: SIMD3<Float>, fromFloor: Int, to: SIMD3<Float>, toFloor: Int) {
            (self.from, self.fromFloor, self.to, self.toFloor) = (from, fromFloor, to, toFloor)
        }
    }

    /// From a device outside to its wall, while devices are being moved.
    public struct Tether: Equatable, Sendable {
        public var floor: Int, from: SIMD3<Float>, to: SIMD3<Float>
        public init(floor: Int, from: SIMD3<Float>, to: SIMD3<Float>) { (self.floor, self.from, self.to) = (floor, from, to) }
    }

    public var lamps: [Lamp] = []
    public var tethers: [Tether] = []
    public var badges: [Badge] = []
    public var fans: [Fan] = []
    public var pulses: [Pulse] = []
    public var covers: [Cover] = []
    public var doorways: [Doorway] = []
    public var arcs: [Arc] = []
    /// Counts the runs of that automation: a change sends the dots along.
    public var runs = 0
    /// The room picked.
    public var room: Int?
    /// The floor looked at; nil for all.
    public var floor: Int?
    /// 0 one on the other, 1 far apart.
    public var apart: Float = 0
    /// Marks stay right where their devices are, also on top of each other:
    /// they are being moved.
    public var holdsMarks = false
    /// Nothing moves by itself.
    public var still = false

    public init() {}

    /// How far a floor is lifted, and where its walls are cut (above its own
    /// base; nil: whole). `shown` 0 hidden, 1 whole, between: a ghost.
    public func layout(of floor: Int, count: Int) -> (lift: Float, cut: Float?, shown: Float) {
        if let chosen = self.floor {
            if floor == chosen { return (0, 1.35, 1) }
            return (0, 1.2, floor == chosen - 1 ? 0.13 : 0)
        }
        let lift = (Float(floor) - Float(count - 1) / 2) * apart * 3.1
        return (lift, apart <= 0.04 ? nil : 1.25 + (1 - apart) * 2.2, 1)
    }
}
