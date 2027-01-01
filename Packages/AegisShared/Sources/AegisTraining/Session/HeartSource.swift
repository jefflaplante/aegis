import AegisCore
import Foundation

/// Where a Training session's heart rate comes from on an iPhone: the
/// watch first (its workout mirrored here, this iPhone taking over when
/// no watch answers), or this iPhone's own workout from the start, which
/// AirPods with a heart rate sensor measure. Kept on the device: the
/// choice is about what is in reach of this iPhone, not the training log.
public enum HeartRateSource: String, CaseIterable, Sendable {
    case watch
    case phone

    public static let defaultsKey = "training.heartRateSource"

    /// No watch is paired with an iPad, so none is asked there.
    public static let hasChoice = HostApp.device != "iPad"

    /// The choice saved in `defaults`; the watch where none is.
    public static func saved(in defaults: UserDefaults = .standard) -> HeartRateSource {
        guard hasChoice else { return .phone }
        return defaults.string(forKey: defaultsKey).flatMap(HeartRateSource.init(rawValue:)) ?? .watch
    }

    public func save(in defaults: UserDefaults = .standard) {
        defaults.set(rawValue, forKey: Self.defaultsKey)
    }

    public var label: String {
        switch self {
        case .watch: return "Watch"
        case .phone: return "AirPods (iPhone)"
        }
    }

    /// Open Aegis on the watch and wait for it before this iPhone keeps
    /// the record itself.
    public var asksWatch: Bool { self == .watch }
}

/// The beats a session measured, from the live workout and from Health.
///
/// A workout this iPhone runs saves its samples to Health, so the same
/// beat reaches here twice: once from the workout as it is measured and
/// again from Health's query. A beat within `tolerance` of one already
/// kept is the same beat and is dropped, so averages are not counted
/// twice. Once the live workout has measured, Health only fills gaps:
/// readings from it older than the latest live beat are dropped too.
public struct HeartReadings: Sendable {
    public private(set) var beats: [(at: Date, bpm: Double)] = []
    /// When the live workout last measured.
    private var lastLive: Date?

    public static let tolerance: TimeInterval = 1

    public init() {}

    /// Adds what was read. True when anything was kept.
    @discardableResult
    public mutating func add(_ read: [(at: Date, bpm: Double)], live: Bool) -> Bool {
        var kept = false
        for beat in read.sorted(by: { $0.at < $1.at }) {
            if !live, let lastLive, beat.at <= lastLive.addingTimeInterval(Self.tolerance) { continue }
            if beats.contains(where: { abs($0.at.timeIntervalSince(beat.at)) < Self.tolerance }) { continue }
            beats.append(beat)
            kept = true
            if live { lastLive = max(lastLive ?? beat.at, beat.at) }
        }
        return kept
    }

    /// The latest beat, if there is one.
    public var latest: (at: Date, bpm: Double)? {
        beats.max(by: { $0.at < $1.at })
    }
}
