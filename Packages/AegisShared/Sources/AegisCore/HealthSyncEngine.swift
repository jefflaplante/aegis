import Foundation

public struct HealthSyncOptions: Sendable {
    /// History may be sent: the app is in front, or the phone is charging.
    public var backfill: Bool
    /// The owner asked for it ("Upload now"): the server is asked even
    /// when there is nothing new, so what it takes is known.
    public var manual: Bool
    /// The app was woken in the background for this run.
    public var background: Bool
    /// No more history is started after this moment. What is new is
    /// always read.
    public var deadline: Date?
    /// Only these types (wire names). Nil: every type that is on.
    public var only: Set<String>?

    public init(backfill: Bool = false, manual: Bool = false, background: Bool = false, deadline: Date? = nil, only: Set<String>? = nil) {
        self.backfill = backfill
        self.manual = manual
        self.background = background
        self.deadline = deadline
        self.only = only
    }
}

/// What the Health sync screen shows.
public struct HealthSyncStatus: Equatable, Sendable {
    public var state: HealthSyncState
    public var syncing: Bool
    /// Types that still have something to catch up: locked out, not yet
    /// read, or with history left to send.
    public var waiting: Int

    public init(state: HealthSyncState = HealthSyncState(), syncing: Bool = false, waiting: Int = 0) {
        self.state = state
        self.syncing = syncing
        self.waiting = waiting
    }
}

/// Reads what changed in the health store, sends it to the gateway, and
/// moves each type's anchor only when the server has acknowledged the
/// upload. Nothing read is written to disk on the way.
public actor HealthSyncEngine {
    /// A batch is cut to stay under the gateway's 1 MiB body limit.
    public static let maxBatchBytes = 900_000
    /// The name the rings' history is tracked under.
    static let ringsKey = "rings"

    private let source: HealthSource
    private let uploader: HealthUploader
    private let store: HealthStateStore
    private let calendar: Calendar
    private let metric: Bool
    private let now: @Sendable () -> Date
    private let pause: @Sendable (Double) async -> Void

    private var state: HealthSyncState
    private var syncing = false
    private var retired = false
    /// The floor the last run worked to, for counting what is left.
    private var lastFloor: Date?
    private var tail: Task<Void, Never>?
    private var listener: (@Sendable (HealthSyncStatus) -> Void)?

    public init(
        source: HealthSource, uploader: HealthUploader, store: HealthStateStore,
        calendar: Calendar = .current, metric: Bool = false,
        now: @escaping @Sendable () -> Date = { Date() },
        pause: @escaping @Sendable (Double) async -> Void = { try? await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) }
    ) {
        self.source = source
        self.uploader = uploader
        self.store = store
        self.calendar = calendar
        self.metric = metric
        self.now = now
        self.pause = pause
        self.state = store.load()
    }

    // MARK: What the screen reads and sets

    public func onChange(_ listener: @escaping @Sendable (HealthSyncStatus) -> Void) {
        self.listener = listener
        listener(status)
    }

    public var status: HealthSyncStatus {
        HealthSyncStatus(state: state, syncing: syncing, waiting: waiting)
    }

    public func setEnabled(_ on: Bool) {
        state.enabled = on
        persist()
    }

    public func setCategory(_ category: HealthCategory, on: Bool) {
        if on { state.categories.insert(category.rawValue) } else { state.categories.remove(category.rawValue) }
        persist()
    }

    public func setHistory(_ history: HealthHistory) {
        guard history != state.history else { return }
        let before = state.history.start(from: now()) ?? .distantPast
        let after = history.start(from: now()) ?? .distantPast
        state.history = history
        if after < before {
            // Readings are fetched from the floor in one read: a lower
            // floor means reading them again (the server keeps one copy).
            for type in HealthCatalog.types where type.isSampled { state.anchors[type.name] = nil }
        }
        persist()
    }

    /// Forgets every anchor, so everything is sent again.
    public func forgetAll() {
        resetAll()
        state.storeID = ""
        state.epochs = [:]
        persist()
    }

    /// Someone else is signed in: no further run starts. One under way
    /// ends by itself, since nothing more of this person's can be sent.
    public func retire() {
        retired = true
        listener = nil
    }

    // MARK: Running

    /// Runs one sync. Runs never overlap: one asked for while another is
    /// going starts when that one ends.
    @discardableResult
    public func sync(_ options: HealthSyncOptions = HealthSyncOptions()) async -> HealthSyncStatus {
        let previous = tail
        let task = Task { [weak self] in
            await previous?.value
            await self?.run(options)
        }
        tail = task
        await task.value
        return status
    }

    /// Reads again the types that were locked out.
    @discardableResult
    public func retryPending(_ options: HealthSyncOptions = HealthSyncOptions()) async -> HealthSyncStatus {
        guard !state.pending.isEmpty else { return status }
        var options = options
        options.only = state.pending
        return await sync(options)
    }

    private struct Totals {
        var records = 0
        var uploads = 0
        var connect = 0.0
        var upload = 0.0
    }

    private func run(_ options: HealthSyncOptions) async {
        guard !retired, state.enabled, !state.categories.isEmpty else { return }
        syncing = true
        listener?(status)
        var totals = Totals()
        do {
            var passes = 0
            var again = true
            while again, passes < 3 {
                passes += 1
                again = try await incremental(options, &totals)
                if !again, options.backfill { again = try await backfill(options, &totals) }
            }
            state.lastError = nil
        } catch let error as HealthUploadError {
            state.lastError = error.message
        } catch {
            state.lastError = "The upload could not be prepared."
        }
        if totals.uploads > 0 {
            let run = HealthSyncRun(
                at: now(), records: totals.records, connectSeconds: totals.connect,
                uploadSeconds: totals.upload, background: options.background)
            state.lastUpload = run
            state.recent = Array(([run] + state.recent).prefix(3))
        }
        syncing = false
        persist()
    }

    private func persist() {
        try? store.save(state)
        listener?(status)
    }

    // MARK: What is read

    private func types(_ options: HealthSyncOptions) -> [HealthType] {
        let active = Set(state.activeCategories)
        return HealthCatalog.types.filter { type in
            active.contains(type.category) && (options.only?.contains(type.name) ?? true)
        }
    }

    /// The oldest moment anything is sent from, at the start of a day.
    private func floor() async -> Date {
        let current = now()
        var floor = state.history.start(from: current) ?? .distantPast
        // With no limit asked for and none from the store, twenty years.
        let earliest = await source.earliest() ?? current.addingTimeInterval(-20 * 365 * 86_400)
        if earliest > floor { floor = earliest }
        let day = calendar.startOfDay(for: floor)
        lastFloor = day
        return day
    }

    private var hourlyFloor: Date {
        calendar.startOfDay(for: now().addingTimeInterval(-Double(HealthCatalog.hourlyDays) * 86_400))
    }

    private var waiting: Int {
        guard state.enabled else { return 0 }
        let active = Set(state.activeCategories)
        return HealthCatalog.types.filter { type in
            guard active.contains(type.category) else { return false }
            if state.pending.contains(type.name) || state.anchors[type.name] == nil { return true }
            if let floor = lastFloor, let cursor = state.backfill[type.name], cursor > floor { return true }
            return false
        }.count
    }

    // MARK: New and changed

    /// Sends what changed since each type's anchor. True when the server's
    /// answer means starting over (a new store, or a wiped category).
    private func incremental(_ options: HealthSyncOptions, _ totals: inout Totals) async throws -> Bool {
        let current = now()
        let floor = await floor()
        var batch = HealthBatch(localeUnits: metric ? "metric" : "us")
        var anchors: [String: Data] = [:]
        var cursors: [String: Date] = [:]
        var seen: [String: Date] = [:]
        var read: [String] = []
        var ringsFrom: Date?

        for type in types(options) {
            var anchor = state.anchors[type.name]
            // An anchor taken while nothing could be read (iOS answers a
            // type it has not been allowed with "no readings", not with an
            // error) would hide everything recorded before it. Until a
            // reading of the type has been seen, its history is read again.
            if type.isSampled, state.lastSeen[type.name] == nil { anchor = nil }
            do {
                if type.isSampled {
                    // A first read fetches the whole history: only when
                    // history may be sent.
                    if anchor == nil, !options.backfill { continue }
                    var from = floor
                    if type.shape == .sleep, hourlyFloor > from { from = hourlyFloor }
                    let changes = try await source.changes(of: type, since: anchor, from: from)
                    append(changes, of: type, to: &batch, seen: &seen)
                    if changes.added > 0 || state.lastSeen[type.name] != nil {
                        anchors[type.name] = changes.anchor ?? Data()
                    }
                } else if anchor == nil {
                    // Yesterday and today now; the backfill takes the rest.
                    var from = calendar.startOfDay(for: current.addingTimeInterval(-86_400))
                    if floor > from { from = floor }
                    let changes = try await source.changes(of: type, since: nil, from: from)
                    // Noted first: today's figure is stamped with it.
                    note(changes, of: type, in: &seen)
                    try await aggregate(type, from: from, to: current, clears: false, into: &batch, seen: &seen)
                    anchors[type.name] = changes.anchor ?? Data()
                    cursors[type.name] = from
                    if type.category == .activity { ringsFrom = Swift.min(ringsFrom ?? from, from) }
                } else {
                    let changes = try await source.changes(of: type, since: anchor, from: floor)
                    anchors[type.name] = changes.anchor ?? anchor
                    if !changes.isEmpty {
                        note(changes, of: type, in: &seen)
                        var from = changes.span?.lowerBound ?? current
                        var to = changes.span?.upperBound ?? current
                        if !changes.deleted.isEmpty {
                            // A deleted reading does not say when it was:
                            // the last week is totalled again.
                            from = Swift.min(from, current.addingTimeInterval(-7 * 86_400))
                            to = current
                        }
                        from = calendar.startOfDay(for: Swift.max(from, floor))
                        let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: to)) ?? to
                        try await aggregate(type, from: from, to: Swift.min(end, current), clears: true, into: &batch, seen: &seen)
                        if type.category == .activity { ringsFrom = Swift.min(ringsFrom ?? from, from) }
                    }
                }
                read.append(type.name)
            } catch HealthSourceError.locked {
                state.pending.insert(type.name)
                anchors[type.name] = nil
                cursors[type.name] = nil
            } catch {
                anchors[type.name] = nil
                cursors[type.name] = nil
            }
        }

        if let from = ringsFrom, let rings = try? await source.rings(from: from, to: current) {
            batch.rings = rings
            if state.backfill[Self.ringsKey] == nil { cursors[Self.ringsKey] = from }
        }

        // Asked even with nothing to send, when the owner asked or while
        // the server refuses a category: its answer says what it takes.
        let ask = options.manual || (!options.background && !state.serverOff.isEmpty)
        if !batch.isEmpty || ask {
            if try await send(batch, options, &totals) { return true }
        }

        // Acknowledged (or nothing to acknowledge): the anchors move.
        for (name, anchor) in anchors { state.anchors[name] = anchor }
        for (name, cursor) in cursors where state.backfill[name] == nil { state.backfill[name] = cursor }
        for (name, date) in seen where date > (state.lastSeen[name] ?? .distantPast) { state.lastSeen[name] = date }
        for name in read { state.pending.remove(name) }
        persist()
        return false
    }

    /// When the newest added reading ended, for the screen.
    private func note(_ changes: HealthChanges, of type: HealthType, in seen: inout [String: Date]) {
        // A stand hour ends at the end of its hour, which may not have come
        // yet: nothing was seen later than now.
        guard let end = changes.span?.upperBound else { return }
        let last = Swift.min(end, now())
        guard last > (seen[type.name] ?? .distantPast) else { return }
        seen[type.name] = last
    }

    private func append(_ changes: HealthChanges, of type: HealthType, to batch: inout HealthBatch, seen: inout [String: Date]) {
        let zone = calendar.timeZone
        func stamp(_ date: Date) -> String { HealthStamp.string(date, offsetSeconds: zone.secondsFromGMT(for: date)) }
        // Newest first, so a cut batch sends the recent ones first.
        for reading in changes.readings.sorted(by: { $0.start > $1.start }) {
            batch.samples.append(HealthBatch.Sample(
                uuid: reading.uuid, type: type.name, start: stamp(reading.start), end: stamp(reading.end),
                value: reading.value.map(Self.rounded), stage: reading.stage, source: reading.source))
            if reading.end > (seen[type.name] ?? .distantPast) { seen[type.name] = reading.end }
        }
        for workout in changes.workouts.sorted(by: { $0.start > $1.start }) {
            batch.workouts.append(HealthBatch.Workout(
                uuid: workout.uuid, activity: workout.activity, start: stamp(workout.start), end: stamp(workout.end),
                durationS: Self.rounded(workout.duration), energyKcal: workout.energyKcal.map(Self.rounded),
                distanceM: workout.distanceM.map(Self.rounded), avgHR: workout.avgHR.map(Self.rounded),
                maxHR: workout.maxHR.map(Self.rounded)))
            if workout.end > (seen[type.name] ?? .distantPast) { seen[type.name] = workout.end }
        }
        batch.deleted.append(contentsOf: changes.deleted)
    }

    // MARK: Hourly and daily figures

    /// Adds a type's daily figures (and hourly, inside the days hourly
    /// figures are kept for) from the start of `from`'s day up to `to`.
    /// With `clears`, an hour or day that now has no readings is sent as
    /// cleared.
    private func aggregate(
        _ type: HealthType, from: Date, to: Date, clears: Bool,
        into batch: inout HealthBatch, seen: inout [String: Date]
    ) async throws {
        let zone = calendar.timeZone
        let start = calendar.startOfDay(for: from)
        guard start < to else { return }

        var days = Set<String>()
        for bucket in try await source.buckets(of: type, from: start, to: to, hourly: false) {
            let offset = zone.secondsFromGMT(for: bucket.start)
            var record = HealthBatch.Daily(type: type.name, day: HealthStamp.day(bucket.start, offsetSeconds: offset))
            guard Self.fill(type, bucket, sum: &record.sum, min: &record.min, avg: &record.avg, max: &record.max) else { continue }
            if let latest = bucket.latest {
                record.at = HealthStamp.string(latest, offsetSeconds: zone.secondsFromGMT(for: latest))
                if latest > (seen[type.name] ?? .distantPast) { seen[type.name] = latest }
            } else if let newest = seen[type.name], newest >= bucket.start,
                      calendar.isDate(newest, inSameDayAs: bucket.start) {
                // The health store's totals do not say when their newest
                // reading was. For the day that reading fell in, it is the
                // one this run just saw: without it a tile's "as of" would
                // fall back to the start of the hour.
                record.at = HealthStamp.string(newest, offsetSeconds: zone.secondsFromGMT(for: newest))
            }
            days.insert(record.day)
            batch.daily.append(record)
        }
        if clears {
            var day = start
            while day < to {
                let name = HealthStamp.day(day, offsetSeconds: zone.secondsFromGMT(for: day))
                if !days.contains(name) { batch.daily.append(HealthBatch.Daily(type: type.name, day: name, clear: true)) }
                guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
                day = next
            }
        }

        guard type.hasHourly else { return }
        let first = Swift.max(start, hourlyFloor)
        guard first < to else { return }
        var hours = Set<Date>()
        for bucket in try await source.buckets(of: type, from: first, to: to, hourly: true) {
            let offset = zone.secondsFromGMT(for: bucket.start)
            var record = HealthBatch.Hourly(
                type: type.name, start: HealthStamp.string(bucket.start, offsetSeconds: offset), offsetMin: offset / 60)
            guard Self.fill(type, bucket, sum: &record.sum, min: &record.min, avg: &record.avg, max: &record.max) else { continue }
            hours.insert(bucket.start)
            batch.hourly.append(record)
        }
        if clears {
            var hour = first
            while hour < to {
                if !hours.contains(hour) {
                    let offset = zone.secondsFromGMT(for: hour)
                    batch.hourly.append(HealthBatch.Hourly(
                        type: type.name, start: HealthStamp.string(hour, offsetSeconds: offset), offsetMin: offset / 60, clear: true))
                }
                hour = hour.addingTimeInterval(3600)
            }
        }
    }

    /// The figures the type's shape needs, from a bucket. False when the
    /// bucket does not have them.
    private static func fill(
        _ type: HealthType, _ bucket: HealthBucket,
        sum: inout Double?, min: inout Double?, avg: inout Double?, max: inout Double?
    ) -> Bool {
        switch type.shape {
        case .sum:
            guard let value = bucket.sum, value.isFinite, value >= 0 else { return false }
            sum = rounded(value)
        case .stat:
            guard let low = bucket.min, let mean = bucket.avg, let high = bucket.max,
                  low.isFinite, mean.isFinite, high.isFinite else { return false }
            // Rounding must not put the average outside the range.
            let l = rounded(low), h = rounded(high)
            min = Swift.min(l, h)
            max = Swift.max(l, h)
            avg = Swift.min(Swift.max(rounded(mean), min ?? l), max ?? h)
        case .dailyAverage:
            guard let mean = bucket.avg, mean.isFinite else { return false }
            avg = rounded(mean)
        case .sample, .sleep, .workout:
            return false
        }
        return true
    }

    static func rounded(_ value: Double) -> Double {
        (value * 1000).rounded() / 1000
    }

    // MARK: History

    /// Sends history, newest first, a stretch at a time, until it reaches
    /// the floor or the deadline. Each stretch is acknowledged before the
    /// next, so it resumes where it stopped. True to start over.
    private func backfill(_ options: HealthSyncOptions, _ totals: inout Totals) async throws -> Bool {
        let floor = await floor()
        let active = Set(state.activeCategories)
        let names = HealthCatalog.types.filter { !$0.isSampled && active.contains($0.category) }
        while true {
            if let deadline = options.deadline, now() >= deadline { return false }
            var batch = HealthBatch(localeUnits: metric ? "metric" : "us")
            var moves: [String: Date] = [:]
            var unseen: [String: Date] = [:]
            let hourFloor = hourlyFloor
            for type in names {
                guard let cursor = state.backfill[type.name], cursor > floor else { continue }
                // Ninety days where hours are sent too, a year of days.
                let hourly = type.hasHourly && cursor > hourFloor
                var start = calendar.startOfDay(for: cursor.addingTimeInterval(-(hourly ? 90 : 365) * 86_400))
                if hourly, start < hourFloor { start = hourFloor }
                if start < floor { start = floor }
                do {
                    try await aggregate(type, from: start, to: cursor, clears: false, into: &batch, seen: &unseen)
                    moves[type.name] = start
                } catch HealthSourceError.locked {
                    state.pending.insert(type.name)
                } catch {
                    continue
                }
            }
            if active.contains(.activity), let cursor = state.backfill[Self.ringsKey], cursor > floor {
                var start = calendar.startOfDay(for: cursor.addingTimeInterval(-365 * 86_400))
                if start < floor { start = floor }
                if let rings = try? await source.rings(from: start, to: cursor) {
                    batch.rings = rings
                    moves[Self.ringsKey] = start
                }
            }
            if moves.isEmpty { return false }
            if !batch.isEmpty, try await send(batch, options, &totals) { return true }
            for (name, start) in moves { state.backfill[name] = start }
            persist()
        }
    }

    // MARK: Sending

    /// Posts the batch, in pieces that fit. True when the server's answer
    /// means everything (or a category) must be sent again.
    private func send(_ batch: HealthBatch, _ options: HealthSyncOptions, _ totals: inout Totals) async throws -> Bool {
        for piece in try batch.split(maxBytes: Self.maxBatchBytes) {
            let body = try piece.encoded()
            let receipt: HealthReceipt
            do {
                receipt = try await uploader.upload(body)
            } catch HealthUploadError.busy(let wait) {
                if let deadline = options.deadline, now().addingTimeInterval(wait) >= deadline { throw HealthUploadError.busy(retryAfter: wait) }
                await pause(wait)
                receipt = try await uploader.upload(body)
            }
            totals.uploads += 1
            totals.records += piece.count
            totals.connect += receipt.connectSeconds
            totals.upload += receipt.uploadSeconds
            if apply(receipt.ack) { return true }
        }
        return false
    }

    /// Takes in what the server said about itself. True when anchors were
    /// dropped.
    private func apply(_ ack: HealthAck) -> Bool {
        var reset = false
        if state.storeID.isEmpty {
            state.storeID = ack.store
        } else if !ack.store.isEmpty, ack.store != state.storeID {
            // Another store (or this one wiped and made again): it has
            // nothing, so everything is sent again.
            resetAll()
            state.storeID = ack.store
            state.epochs = [:]
            reset = true
        }
        for (name, epoch) in ack.epochs {
            if let known = state.epochs[name], epoch > known, let category = HealthCategory(rawValue: name) {
                forget(category)
                reset = true
            }
            state.epochs[name] = epoch
        }
        for (name, taken) in ack.categories {
            guard let category = HealthCategory(rawValue: name) else { continue }
            if taken {
                if state.serverOff.remove(name) != nil {
                    // Taken again: what was dropped meanwhile is sent.
                    forget(category)
                    reset = true
                }
            } else {
                state.serverOff.insert(name)
            }
        }
        if reset { persist() }
        return reset
    }

    private func forget(_ category: HealthCategory) {
        state.forget(HealthCatalog.types(in: category))
        if category == .activity { state.backfill[Self.ringsKey] = nil }
    }

    private func resetAll() {
        state.forget(HealthCatalog.types)
        state.backfill[Self.ringsKey] = nil
    }
}
