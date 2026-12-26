import SwiftUI

/// The colors every Aegis surface draws from, shared by the Mac, iPhone and
/// watch apps. Thin luminous lines on a near-black blue field; color carries
/// meaning, never decoration.
public enum Palette {
    public static let void = Color(hex: 0x04070C)
    public static let deep = Color(hex: 0x0A111B)
    public static let line = Color(hex: 0x1D3346)
    public static let text = Color(hex: 0xD9ECF7)
    public static let dim = Color(hex: 0x6F8799)
    /// Tertiary text. The darkest shade that still clears 4.5:1 against the
    /// panel and window backgrounds, so it is safe for small labels.
    public static let faint = Color(hex: 0x66809A)
    /// Decoration only (inactive marks, the offline avatar). Too dark for text.
    public static let ghost = Color(hex: 0x3A4E5F)

    public static let accent = Color(hex: 0x5BE1FF)
    public static let ok = Color(hex: 0x4FF2B8)
    public static let warn = Color(hex: 0xFFB85C)
    public static let crit = Color(hex: 0xFF5A78)
    public static let info = Color(hex: 0x93A9FF)

    /// Avatar-only hues: thinking, a reply being written, speech.
    public static let violet = Color(hex: 0xB58CFF)
    public static let blue = Color(hex: 0x6FA8FF)
    public static let pink = Color(hex: 0xFF8FD0)
}

public extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: opacity)
    }
}

/// What the avatar should express right now.
public enum CorePhase: Equatable, Sendable, CaseIterable {
    /// No connection to the gateway.
    case offline
    /// A connection is being made.
    case connecting
    case idle
    /// The microphone is open.
    case listening
    /// The model is working out what to do: nothing has come back yet.
    case thinking
    /// A tool is running.
    case working
    /// The reply is arriving.
    case writing
    /// The reply is being read aloud.
    case speaking
    /// Something just failed.
    case fault

    /// One word for the phase, for a label and for accessibility.
    public var statusText: String {
        switch self {
        case .offline: return "Offline"
        case .connecting: return "Connecting"
        case .idle: return "Ready"
        case .listening: return "Listening"
        case .thinking: return "Thinking"
        case .working: return "Working"
        case .writing: return "Writing"
        case .speaking: return "Speaking"
        case .fault: return "Something failed"
        }
    }

    /// The color the avatar takes in this phase, for anything shown with it.
    public var tint: Color {
        switch self {
        case .offline: return Palette.ghost
        case .connecting: return Palette.dim
        case .idle: return Palette.accent
        case .listening: return Palette.ok
        case .thinking: return Palette.violet
        case .working: return Palette.warn
        case .writing: return Palette.blue
        case .speaking: return Palette.pink
        case .fault: return Palette.crit
        }
    }
}

/// Something that just happened, which the avatar marks with a ring that
/// runs outward once.
public struct CorePulse: Equatable, Sendable {
    public enum Kind: Sendable {
        /// A turn, or a sub-agent, finished.
        case done
        case fault
        /// A tool started.
        case tool
        /// The agent drew on the canvas.
        case draw
        /// Something was noted: a message folded into the running turn.
        case note

        var color: Color {
            switch self {
            case .done: return Palette.ok
            case .fault: return Palette.crit
            case .tool: return Palette.warn
            case .draw: return Palette.accent
            case .note: return Palette.violet
            }
        }
    }

    /// How long the ring takes to run out, in seconds.
    public static let duration = 1.1

    public var kind: Kind
    /// When it happened, as `Date.timeIntervalSinceReferenceDate`.
    public var at: Double

    public init(kind: Kind, at: Double = Date().timeIntervalSinceReferenceDate) {
        self.kind = kind
        self.at = at
    }
}
