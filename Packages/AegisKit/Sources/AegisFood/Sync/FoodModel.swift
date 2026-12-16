import Combine
import Foundation
import SwiftUI

/// Apple Health, as the food log uses it. The app fills this in; the
/// demo and tests leave it out.
public protocol FoodHealth: Sendable {
    /// Writes one entry's or dose's nutrients, tagged with its id. An
    /// earlier write under the same id is replaced.
    func write(id: String, at: Date, nutrients: Nutrients) async
    func remove(id: String) async
}

/// What the food screens show and do. Everything is read from the store
/// on this phone and written back to it first; the gateway hears about it
/// afterwards, when there is one.
@MainActor
public final class FoodModel: ObservableObject {
    public let store: FoodStore
    /// True for the demo: an invented store in memory.
    public let isDemo: Bool
    public var gateway: FoodGateway?
    public var health: FoodHealth?
    /// Whether reminders are scheduled with the system. Off in the demo
    /// and in tests.
    public var schedulesReminders: Bool

    @Published public private(set) var snapshot = FoodSnapshot()
    /// What is about to be logged.
    @Published public var plate: [PlateItem] = []
    /// Search results: the phone's own at once, the gateway's when they come.
    @Published public private(set) var hits: [Hit] = []
    @Published public private(set) var searching = false
    @Published public private(set) var syncing = false
    /// The last thing that did not work, in words.
    @Published public var problem: String?
    @Published public var reminders: ReminderSettings

    private let now: () -> Date
    private var searchTask: Task<Void, Never>?
    private var observer: NSObjectProtocol?

    public init(
        store: FoodStore, isDemo: Bool = false, gateway: FoodGateway? = nil, health: FoodHealth? = nil,
        schedulesReminders: Bool = false, now: @escaping () -> Date = Date.init
    ) {
        self.store = store
        self.isDemo = isDemo
        self.gateway = gateway
        self.health = health
        self.schedulesReminders = schedulesReminders
        self.now = now
        reminders = ReminderSettings.load(store)
        reload()
        observer = NotificationCenter.default.addObserver(forName: .foodStoreChanged, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.reload()
                self?.syncSoon()
            }
        }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    /// The store the app uses: a file in Application Support, or, for the
    /// demo, invented content in memory.
    public static func standard(demo: Bool) -> FoodModel {
        if demo, let store = try? FoodStore() {
            try? FoodDemo.load(into: store)
            return FoodModel(store: store, isDemo: true)
        }
        if let url = try? FoodStore.defaultURL(), let store = try? FoodStore(url: url) {
            return FoodModel(store: store, schedulesReminders: true)
        }
        let model = FoodModel(store: (try? FoodStore()) ?? { fatalError("no SQLite") }())
        model.problem = "The food log could not be opened on this phone. What you log now is kept until the app closes."
        return model
    }

    // MARK: Reading

    public var today: String { FoodTime.day(now()) }
    public var todayEntries: [Entry] { snapshot.entries(on: today) }
    public var todayTotals: DayTotals { snapshot.totals(on: today) }
    public var units: String { snapshot.settings.units }

    /// Today's target, worked from the stored target and whether today
    /// is a training day.
    public var todayTarget: DayTarget? {
        guard let t = snapshot.target else { return nil }
        let training = Due.isTraining(today, settings: snapshot.settings)
        let shifted = (t.trainingKcal ?? 0) > 0 && (t.restKcal ?? 0) > 0
        let kcal = shifted ? (training ? t.trainingKcal! : t.restKcal!) : t.avgKcal
        let carbs = shifted
            ? (training ? t.carbsTrainingG : t.carbsRestG) ?? 0
            : max(0, (kcal - 4 * t.proteinG - 9 * t.fatG) / 4)
        return DayTarget(kcal: kcal, proteinG: t.proteinG, fatG: t.fatG, carbsG: carbs.rounded(), training: training)
    }

    /// Supplements due today, by slot.
    public var dueToday: [Due.Line] {
        Due.lines(on: today, supplements: snapshot.supplements, doses: snapshot.doses, settings: snapshot.settings)
    }

    /// The lines to offer at the top of the log sheet: this slot's and
    /// any earlier one's still open.
    public var dueNow: [Due.Line] {
        let slot = Due.slot(at: now())
        let upTo = Slot.all.prefix((Slot.all.firstIndex(of: slot) ?? 0) + 1)
        return dueToday.filter { upTo.contains($0.slot) }
    }

    public func isComplete(_ day: String) -> Bool { snapshot.days[day]?.complete ?? false }

    public func reload() {
        do {
            snapshot = try store.snapshot()
        } catch {
            problem = "The food log could not be read."
        }
    }

    // MARK: Logging

    public func add(_ item: PlateItem) { plate.append(item) }

    public func add(_ hit: Hit) {
        if let meal = hit.meal ?? snapshot.meals.first(where: { $0.id == hit.id }) {
            plate.append(Plate.plateItem(meal, servings: hit.servings ?? 1, foods: snapshot.foods))
        } else if let food = hit.food ?? snapshot.foods[hit.id] {
            // A reference food becomes the owner's the first time it is used.
            if snapshot.foods[food.id] == nil { write { try store.save(food, now: now()) } }
            plate.append(PlateItem(.food(food, grams: hit.grams ?? food.serving.first?.grams ?? 100)))
        }
    }

    /// Logs the plate now and clears it.
    public func logPlate(at: Date? = nil) {
        guard !plate.isEmpty else { return }
        let entries = Plate.entries(plate, at: at ?? now())
        plate = []
        log(entries)
    }

    public func log(_ entries: [Entry]) {
        guard !entries.isEmpty else { return }
        write { try store.save(entries, now: now()) }
        for entry in entries { toHealth(entry) }
        syncSoon()
    }

    /// Copies a day's entries onto today (or another day). What the day
    /// already holds stays; an entry copied once is not copied again.
    @discardableResult
    public func copy(from day: String, to target: String? = nil, hours: ClosedRange<Int>? = nil) -> Int {
        let target = target ?? today
        let copies = CopyDay.copies(
            of: snapshot.entries(on: day), onto: target, already: snapshot.entries(on: target), hours: hours, now: now())
        log(copies)
        return copies.count
    }

    public func again(_ entry: Entry) { log([CopyDay.again(entry, now: now())]) }

    public func remove(_ entry: Entry) {
        write { try store.removeEntry(id: entry.id, now: now()) }
        if let health { Task { await health.remove(id: entry.id) } }
        syncSoon()
    }

    /// Changes how much of an entry was eaten; its figures scale.
    public func setAmount(_ entry: Entry, factor: Double) {
        guard factor > 0 else { return }
        var e = entry
        e.nutrients = entry.nutrients.scaled(factor)
        e.grams = entry.grams.map { FoodMath.round2($0 * factor) }
        e.servings = entry.servings.map { FoodMath.round2($0 * factor) }
        e.items = entry.items?.map {
            EntryItem(foodID: $0.foodID, name: $0.name, grams: FoodMath.round2($0.grams * factor), nutrients: $0.nutrients.scaled(factor))
        }
        e.estimate = nil
        log([e])
    }

    /// Confirms an estimate the assistant logged.
    public func confirm(_ entry: Entry) {
        var e = entry
        e.estimate = nil
        log([e])
    }

    public func setComplete(_ complete: Bool, day: String? = nil) {
        write { try store.save(DayMark(day: day ?? today, complete: complete), now: now()) }
        syncSoon()
    }

    // MARK: Foods, meals, supplements

    public func save(_ food: Food) {
        write { try store.save(food, now: now()) }
        syncSoon()
    }

    public func save(_ meal: Meal) {
        write { try store.save(meal, now: now()) }
        syncSoon()
    }

    public func archive(_ meal: Meal) {
        var m = meal
        m.archived = true
        save(m)
    }

    public func save(_ supplement: Supplement) {
        let first = snapshot.supplements.isEmpty
        write { try store.save(supplement, now: now()) }
        syncSoon()
        Task {
            // The first supplement is when reminders start to mean
            // something, so that is when the phone asks.
            if first, schedulesReminders { _ = await SupplementReminders.askPermission() }
            await rescheduleReminders()
        }
    }

    public func archive(_ supplement: Supplement) {
        var s = supplement
        s.archived = true
        save(s)
    }

    public func take(_ line: Due.Line) {
        guard !line.taken else { return }
        let dose = Dose(supplementID: line.supplement.id, day: today, slot: line.slot, at: FoodTime.stamp(now()))
        record([dose])
    }

    public func takeAll(slot: String) {
        record(ReminderPlan.doses(takenOn: today, slot: slot, snapshot: snapshot, at: now()))
    }

    public func undo(_ line: Due.Line) {
        guard var dose = line.dose else { return }
        dose.deleted = true
        write { try store.save([dose], now: now()) }
        if let health { Task { await health.remove(id: dose.id) } }
        syncSoon()
        Task { await rescheduleReminders() }
    }

    private func record(_ doses: [Dose]) {
        guard !doses.isEmpty else { return }
        write { try store.save(doses, now: now()) }
        let byID = snapshot.supplementsByID
        if let health {
            for dose in doses {
                guard let n = byID[dose.supplementID]?.perDose, !n.isEmpty, let at = FoodTime.date(stamp: dose.at) else { continue }
                Task { await health.write(id: dose.id, at: at, nutrients: n.scaled(dose.count)) }
            }
        }
        syncSoon()
        Task { await rescheduleReminders() }
    }

    public func setReminders(_ value: ReminderSettings) {
        reminders = value
        try? value.save(store)
        Task { await rescheduleReminders() }
    }

    public func rescheduleReminders() async {
        guard schedulesReminders else { return }
        await SupplementReminders.reschedule(ReminderPlan.schedule(from: now(), snapshot: snapshot, settings: reminders))
    }

    // MARK: Goals (the owner's decisions; fuel applies them)

    public func decideCheckin(accept: Bool) {
        guard let checkin = snapshot.checkin else { return }
        write {
            try store.queue(action: "checkin_decide", args: ["id": checkin.id, "decision": accept ? "accept" : "keep"], now: now())
            try store.setCheckin(nil)
        }
        syncSoon()
    }

    public func setPhase(kind: String, goalKg: Double?, ratePctWeek: Double, shiftTraining: Bool, proteinG: Double?) {
        var args: [String: Any] = ["kind": kind, "shift_training": shiftTraining]
        if let goalKg, goalKg > 0 { args["goal_kg"] = FoodMath.round2(goalKg) }
        if kind == "cut" || kind == "bulk" { args["rate_pct_week"] = ratePctWeek }
        if let proteinG, proteinG > 0 { args["protein_g"] = proteinG.rounded() }
        write { try store.queue(action: "phase_set", args: args, now: now()) }
        syncSoon()
    }

    public func setDiet(_ diet: String) {
        var s = snapshot.settings
        s.diet = diet
        write {
            try store.setSettings(s)
            try store.queue(action: "settings_set", args: ["diet": diet], now: now())
        }
        syncSoon()
    }

    public func setProteinPerKg(_ value: Double) {
        var s = snapshot.settings
        s.proteinGPerKg = value
        write {
            try store.setSettings(s)
            try store.queue(action: "settings_set", args: ["protein_g_per_kg": value], now: now())
        }
        syncSoon()
    }

    // MARK: Search and scan

    /// Searches the phone's own meals and foods at once, and the gateway
    /// a quarter of a second after the last keystroke.
    public func search(_ q: String) {
        searchTask?.cancel()
        let text = q.trimmingCharacters(in: .whitespaces)
        let local = LocalSearch.hits(text, in: snapshot)
        hits = local
        guard text.count >= 2, let sync = syncer else {
            searching = false
            return
        }
        searching = true
        searchTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            if Task.isCancelled { return }
            let remote = (try? await sync.search(text)) ?? []
            if Task.isCancelled { return }
            self?.hits = LocalSearch.merge(local: local, remote: remote)
            self?.searching = false
        }
    }

    public enum ScanResult: Equatable, Sendable {
        case found(Hit)
        case notFound
        case offline
    }

    /// A product by barcode: the phone's own foods first, then fuel.
    public func scan(_ code: String) async -> ScanResult {
        if let food = snapshot.foods.values.first(where: { $0.barcode == code && !($0.archived ?? false) }) {
            let grams = food.serving.first?.grams ?? 100
            return .found(Hit(
                kind: "food", id: food.id, name: food.name, food: food, meal: nil, nutrients: food.nutrients(grams: grams), grams: grams,
                servings: nil, uses: nil, conflicts: snapshot.settings.conflicts(food.flags)))
        }
        guard let sync = syncer else { return .offline }
        do {
            if let hit = try await sync.barcode(code) { return .found(hit) }
            return .notFound
        } catch {
            return .offline
        }
    }

    // MARK: Sync

    private var syncer: FoodSync? { gateway.map { FoodSync(store: store, gateway: $0) } }
    private var syncPending = false

    /// Syncs shortly, so several changes in a row make one request.
    public func syncSoon() {
        guard gateway != nil, !syncPending else { return }
        syncPending = true
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 800_000_000)
            self?.syncPending = false
            await self?.sync()
        }
    }

    public func sync() async {
        guard let sync = syncer, !syncing else { return }
        syncing = true
        defer { syncing = false }
        do {
            let outcome = try await sync.run(now: now())
            reload()
            if let first = outcome.refused.first { problem = "fuel did not take a change: \(first)" }
            await rescheduleReminders()
        } catch FoodSyncError.refused(let reason) {
            problem = reason
        } catch {
            // Offline is not a problem to show: the queue waits.
        }
    }

    // MARK: Helpers

    private func write(_ work: () throws -> Void) {
        do {
            try work()
            reload()
        } catch {
            problem = "That could not be saved on this phone."
        }
    }

    private func toHealth(_ entry: Entry) {
        guard let health, let at = FoodTime.date(stamp: entry.at) else { return }
        Task { await health.write(id: entry.id, at: at, nutrients: entry.nutrients) }
    }
}
