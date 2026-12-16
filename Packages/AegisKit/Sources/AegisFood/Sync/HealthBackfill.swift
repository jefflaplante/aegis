import Foundation

/// Body weight and waist from Apple Health, on their way to fuel: the
/// whole history the first time, what changed after that.
///
/// Health is read a page at a time from an anchor kept in the store. A
/// page's readings are queued for fuel before its anchor is saved, so a
/// read that is cut short starts again at the page it was on; a reading
/// queued twice is the same record to fuel, which knows each by its
/// Health sample id. A sample deleted in Health is sent as a removal.
public enum HealthBackfill {
    public enum Kind: Sendable {
        case weight, waist

        /// Where the anchor is kept in the store.
        public var anchorKey: String {
            switch self {
            case .weight: return "hk_anchor_weight"
            case .waist: return "hk_anchor_waist"
            }
        }
    }

    public struct Reading: Equatable, Sendable {
        public var id: String
        public var at: Date
        /// kg for a weight, cm for a waist.
        public var value: Double
        public init(id: String, at: Date, value: Double) {
            self.id = id
            self.at = at
            self.value = value
        }
    }

    public struct Page: Sendable {
        public var added: [Reading]
        public var deleted: [String]
        /// The anchor after this page, as text.
        public var anchor: String?
        public init(added: [Reading] = [], deleted: [String] = [], anchor: String? = nil) {
            self.added = added
            self.deleted = deleted
            self.anchor = anchor
        }
    }

    /// Readings in one page.
    public static let batch = 500

    /// Reads pages from the saved anchor until one comes back empty, and
    /// queues what they hold. Returns how many records were queued. An
    /// error stops it where it is; the next run goes on from there.
    @discardableResult
    public static func run(
        _ kind: Kind, into store: FoodStore, batch: Int = HealthBackfill.batch, now: Date = Date(), zone: TimeZone = .current,
        fetch: (_ anchor: String?, _ limit: Int) async throws -> Page
    ) async -> Int {
        var queued = 0
        while true {
            do {
                let anchor = try store.text(kind.anchorKey)
                let page = try await fetch(anchor, batch)
                for reading in page.added where reading.value > 0 {
                    let id = reading.id.lowercased()
                    let at = FoodTime.stamp(reading.at, zone: zone)
                    switch kind {
                    case .weight:
                        try store.send(.weight, id: id, WeightReading(id: id, at: at, kg: FoodMath.round2(reading.value)), now: now)
                    case .waist:
                        try store.send(.waist, id: id, WaistReading(id: id, at: at, cm: FoodMath.round2(reading.value)), now: now)
                    }
                    queued += 1
                }
                for gone in page.deleted {
                    let id = gone.lowercased()
                    let at = FoodTime.stamp(now, zone: zone)
                    switch kind {
                    case .weight:
                        try store.send(.weight, id: id, WeightReading(id: id, at: at, kg: 0, deleted: true), now: now)
                    case .waist:
                        try store.send(.waist, id: id, WaistReading(id: id, at: at, cm: 0, deleted: true), now: now)
                    }
                    queued += 1
                }
                // Only once the page is queued: a failure reads it again.
                if let next = page.anchor { try store.setText(kind.anchorKey, next) }
                if page.added.isEmpty && page.deleted.isEmpty { break }
                // An anchor that did not move would give the same page for ever.
                if page.anchor == nil || page.anchor == anchor { break }
            } catch {
                break
            }
        }
        return queued
    }
}
