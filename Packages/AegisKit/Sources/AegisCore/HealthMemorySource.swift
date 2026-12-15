import Foundation

/// A health store held in memory, filled with invented readings: what the
/// tests read from, and what a simulator run uploads to a test gateway.
/// An anchor is how many changes had been made when it was taken.
public final class HealthMemorySource: HealthSource, @unchecked Sendable {
    private struct Entry {
        var sequence: Int
        var type: String
        var reading: HealthReading
        var workout: HealthWorkoutReading?
    }

    private let lock = NSLock()
    private let calendar: Calendar
    private var entries: [Entry] = []
    private var deletions: [(sequence: Int, type: String, uuid: String)] = []
    private var sequence = 0
    private var serial = 0

    /// False to answer as the iPhone's health store does: totals that do
    /// not say when their newest reading was.
    public var reportsLatest = true

    /// Types that answer as a locked phone does.
    public var locked: Set<String> = []
    /// The types asked for, in order.
    public var asked: [String] = []
    public var ringDays: [HealthBatch.Rings] = []
    public var oldest: Date?

    public init(calendar: Calendar = .current) {
        self.calendar = calendar
    }

    private func nextID() -> String {
        serial += 1
        return String(format: "00000000-0000-4000-8000-%012d", serial)
    }

    @discardableResult
    public func add(
        _ type: String, _ start: Date, _ end: Date? = nil,
        value: Double? = nil, stage: String? = nil, source: String? = nil
    ) -> String {
        lock.withLock {
            sequence += 1
            let id = nextID()
            entries.append(Entry(
                sequence: sequence, type: type,
                reading: HealthReading(uuid: id, start: start, end: end ?? start, value: value, stage: stage, source: source)))
            return id
        }
    }

    public func addWorkout(_ activity: String, _ start: Date, minutes: Double, energy: Double) {
        lock.withLock {
            sequence += 1
            let id = nextID()
            let end = start.addingTimeInterval(minutes * 60)
            entries.append(Entry(
                sequence: sequence, type: "workouts",
                reading: HealthReading(uuid: id, start: start, end: end),
                workout: HealthWorkoutReading(
                    uuid: id, activity: activity, start: start, end: end, duration: minutes * 60, energyKcal: energy)))
        }
    }

    public func delete(_ uuid: String) {
        lock.withLock {
            guard let index = entries.firstIndex(where: { $0.reading.uuid == uuid }) else { return }
            sequence += 1
            deletions.append((sequence, entries[index].type, uuid))
            entries.remove(at: index)
        }
    }

    public func changes(of type: HealthType, since anchor: Data?, from start: Date) async throws -> HealthChanges {
        try lock.withLock {
            asked.append(type.name)
            if locked.contains(type.name) { throw HealthSourceError.locked }
            let after = anchor.flatMap { String(data: $0, encoding: .utf8) }.flatMap(Int.init) ?? 0
            let added = entries.filter { $0.type == type.name && $0.sequence > after && $0.reading.start >= start }
            var changes = HealthChanges(anchor: Data(String(sequence).utf8), added: added.count)
            if let first = added.map(\.reading.start).min(), let last = added.map(\.reading.end).max() {
                changes.span = first...last
            }
            changes.deleted = deletions.filter { $0.type == type.name && $0.sequence > after }.map(\.uuid)
            if type.shape == .workout {
                changes.workouts = added.compactMap(\.workout)
            } else if type.isSampled {
                changes.readings = added.map(\.reading)
            }
            return changes
        }
    }

    public func buckets(of type: HealthType, from start: Date, to end: Date, hourly: Bool) async throws -> [HealthBucket] {
        try lock.withLock {
            if locked.contains(type.name) { throw HealthSourceError.locked }
            var groups: [Date: [HealthReading]] = [:]
            let parts: Set<Calendar.Component> = hourly ? [.year, .month, .day, .hour] : [.year, .month, .day]
            for entry in entries where entry.type == type.name && entry.reading.start >= start && entry.reading.start < end {
                guard let key = calendar.date(from: calendar.dateComponents(parts, from: entry.reading.start)) else { continue }
                groups[key, default: []].append(entry.reading)
            }
            return groups.keys.sorted().map { key in
                let readings = groups[key] ?? []
                let values = readings.compactMap(\.value)
                return HealthBucket(
                    start: key, sum: values.reduce(0, +), min: values.min(),
                    avg: values.isEmpty ? nil : values.reduce(0, +) / Double(values.count), max: values.max(),
                    latest: reportsLatest ? readings.map(\.end).max() : nil)
            }
        }
    }

    public func rings(from start: Date, to end: Date) async throws -> [HealthBatch.Rings] {
        let zone = calendar.timeZone
        let first = HealthStamp.day(start, offsetSeconds: zone.secondsFromGMT(for: start))
        let last = HealthStamp.day(end, offsetSeconds: zone.secondsFromGMT(for: end))
        // Up to `end`: its own day counts only when `end` is inside it.
        let whole = calendar.startOfDay(for: end) == end
        return lock.withLock {
            ringDays.filter { $0.day >= first && (whole ? $0.day < last : $0.day <= last) }
        }
    }

    public func earliest() async -> Date? { lock.withLock { oldest } }
}
