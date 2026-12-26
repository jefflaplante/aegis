import CoreGraphics
import Foundation

/// The one way a view keeps a size or a place it measured (`onGeometryChange`)
/// in its state.
///
/// A measurement written to state lays the view out again, and the new
/// layout is measured again. When the second measurement differs from the
/// first, by a fraction of a point from rounding or by a line that wraps
/// one way and then the other, the two never settle: SwiftUI runs one
/// update after another inside a single run-loop pass, the main thread
/// never gets back to its events, and memory climbs by about a gigabyte a
/// minute. That is the Mac freeze of 0.31.0 (556) on the Journal page.
///
/// So a measurement is kept only when it moves by half a point or more, and
/// one place that changes more than `burst` times inside a second is held at
/// its last value for the rest of that second. A window being resized moves
/// a place about once a frame, well under the limit. Each kept write is
/// noted in the hang report's trail by its site, so a loop that gets past
/// both shows there by name.
@MainActor
public enum Measure {
    /// The smallest change that is kept.
    static var tolerance: CGFloat { MeasureGate.tolerance }
    /// Writes to one place in one second before it is held.
    static let burst = 240

    static var gate = MeasureGate(burst: burst)
    /// Writes kept since launch (the tests).
    static private(set) var writes = 0

    /// Writes `new` to `value` when it moved by `tolerance` or more and the
    /// place is not being held. `site` names the kind of measurement for
    /// the trail (no ids, nothing a person wrote); `id` tells apart the
    /// places of one site, such as the rows of a list.
    public static func set(_ value: inout CGFloat, to new: CGFloat, site: StaticString, id: String = "") {
        guard differs(value, new), admit(site, id) else { return }
        value = new
    }

    public static func set(_ value: inout CGFloat?, to new: CGFloat, site: StaticString, id: String = "") {
        guard differs(value, new), admit(site, id) else { return }
        value = new
    }

    public static func set(_ value: inout CGPoint, to new: CGPoint, site: StaticString, id: String = "") {
        guard differs(value.x, new.x) || differs(value.y, new.y), admit(site, id) else { return }
        value = new
    }

    nonisolated static func differs(_ old: CGFloat?, _ new: CGFloat) -> Bool {
        guard let old else { return true }
        return abs(old - new) >= MeasureGate.tolerance
    }

    private static func admit(_ site: StaticString, _ id: String, now: Date = Date()) -> Bool {
        let name = "\(site)"
        switch gate.admit(name + "|" + id, now: now) {
        case .write:
            writes += 1
            HangTrail.shared.note("measured \(name)", now: now)
            return true
        case .held(let first):
            if first { HangTrail.shared.note("measured \(name) held: it did not settle", now: now) }
            return false
        }
    }
}

/// Counts writes to each place within a second, and holds a place that goes
/// past `burst` until the second is over. Kept apart from `Measure` so the
/// tests can give it the time.
struct MeasureGate {
    enum Verdict: Equatable {
        case write
        /// Not written. `first` is true for the first refusal of a hold.
        case held(first: Bool)
    }

    static let tolerance: CGFloat = 0.5

    let burst: Int
    private var window = Date.distantPast
    private var counts: [String: Int] = [:]

    init(burst: Int) {
        self.burst = burst
    }

    mutating func admit(_ key: String, now: Date) -> Verdict {
        if now.timeIntervalSince(window) >= 1 || now < window {
            window = now
            counts = [:]
        }
        let count = counts[key, default: 0] + 1
        counts[key] = count
        if count <= burst { return .write }
        return .held(first: count == burst + 1)
    }
}
