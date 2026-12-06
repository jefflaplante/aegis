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
public enum CorePhase: Equatable, Sendable {
    case offline, idle, listening, thinking, speaking
}
