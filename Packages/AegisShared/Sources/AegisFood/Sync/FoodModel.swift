import AegisCore
import Combine
import Foundation
import SwiftUI

/// Apple Health, as the food log uses it. The app fills this in; the
/// demo and tests leave it out.
public protocol FoodHealth: Sendable {
    /// Writes one entry's or dose's nutrients, tagged with its id. An
    /// earlier write under the same id is replaced. `drinks` is the
    /// number of standard drinks to write beside them for an entry that
    /// is a drink (`Alcohol.standardDrinks`), nil for anything else.
    func write(id: String, at: Date, nutrients: Nutrients, drinks: Double?) async
    func remove(id: String) async
}

/// What the food screens show and do. Everything is read from the store
/// on this phone and written back to it first; the gateway hears about it
/// afterwards, when there is one.
@MainActor
public final class FoodModel: ObservableObject {
    public let store: FoodStore
    /// Whose log it is.
    public let person: RecordsPerson
    /// True for the demo: an invented store in memory.
    public let isDemo: Bool
    public var gateway: FoodGateway?
    /// The log's other end is fuel inside this app (Aegis Health): no
    /// server, and no assistant yet, so their settings and words are not
    /// shown.
    public var inApp = false
    /// Hands a photo to the owner's assistant with a request, in the
    /// conversation, and what the assistant is called. The app fills it
    /// in; nil where a photo cannot be sent.
    public var askAssistant: (name: @MainActor () -> String, send: @MainActor (_ photo: Data, _ request: String) -> Void)?
    /// The coach's sheet, asked why the target changed; it is given what
    /// closes it. The app fills it in while there is a coach.
    public var askCoach: (@MainActor (_ close: @escaping () -> Void) -> AnyView)?
    public var health: FoodHealth?
    /// Whether reminders are scheduled with the system. Off in the demo
    /// and in tests.
    public var schedulesReminders: Bool
    /// The app is signed in as someone without a food log on the gateway (a
    /// household member): nothing is sent and no reminder is pending. The
    /// log itself is not touched.
    public var paused = false

    @Published public private(set) var snapshot = FoodSnapshot() { didSet { counted = nil } }
    /// What is about to be logged.
    @Published public var plate: [PlateItem] = []
    /// Search results: the phone's own at once, the gateway's when they come.
    @Published public private(set) var hits: [Hit] = []
    @Published public private(set) var searching = false
    @Published public private(set) var syncing = false
    /// The last thing that did not work, in words.
    @Published public var problem: String?
    @Published public var reminders: ReminderSettings
    /// Weights and waists typed in on this phone, newest first.
    @Published public private(set) var handReadings: [HandReading] = []
    /// Whether a copy of a day takes its drinks along unless told
    /// otherwise. A choice of this phone's; off until switched on.
    @Published public private(set) var copyIncludesDrinks = false
    /// The entry last removed, so it can be put back. Forgotten when the
    /// sheet closes.
    @Published public private(set) var lastRemoved: Entry?
    /// An earlier day the log sheet adds to, while the owner amends it:
    /// the plate is logged onto it and a copy goes onto it. Nil is today.
    /// Forgotten when the sheet closes.
    @Published public private(set) var logDay: String?
    /// The foods and meals starred on this phone, for the Starred tiles.
    /// A choice of this phone's, like `copyIncludesDrinks`.
    @Published public private(set) var starred: [String] = []
    /// What the last Log put in the log, so it can be taken back. Forgotten
    /// when something else is logged or the sheet closes.
    @Published public private(set) var lastLogged: [Entry] = []
    /// Speech to text for the search box, when the app has it: start
    /// listening, then stop and get what was said.
    public var dictation: (start: @MainActor () async throws -> Void, stop: @MainActor () async -> String?)?
    /// The app's "write to Apple Health" switch, when the app has one:
    /// the food screens cannot reach it themselves.
    public var healthSwitch: (isOn: @MainActor () -> Bool, set: @MainActor (Bool) -> Void)?

    let now: () -> Date
    private var searchTask: Task<Void, Never>?
    private var observer: NSObjectProtocol?

    public init(
        store: FoodStore, person: RecordsPerson = .original, isDemo: Bool = false, gateway: FoodGateway? = nil, health: FoodHealth? = nil,
        schedulesReminders: Bool = false, now: @escaping () -> Date = Date.init
    ) {
        self.store = store
        self.person = person
        self.isDemo = isDemo
        self.gateway = gateway
        self.health = health
        self.schedulesReminders = schedulesReminders
        self.now = now
        reminders = ReminderSettings.load(store)
        handReadings = HandReading.load(store)
        copyIncludesDrinks = (try? store.text(Self.copyDrinksKey)) == "on"
        starred = Self.decodeStarred((try? store.text(Self.starredKey)) ?? nil)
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
    public static func standard(demo: Bool, person: RecordsPerson = .original) -> FoodModel {
        if demo, let store = try? FoodStore() {
            try? FoodDemo.load(into: store)
            return FoodModel(store: store, isDemo: true)
        }
        if let url = try? FoodStore.defaultURL(for: person), let store = try? FoodStore(url: url) {
            // Supplement reminders come from the phone: a Mac reminding
            // too would say everything twice.
            #if os(iOS)
            return FoodModel(store: store, person: person, schedulesReminders: true)
            #else
            return FoodModel(store: store, person: person)
            #endif
        }
        let model = FoodModel(store: (try? FoodStore()) ?? { fatalError("no SQLite") }(), person: person)
        model.problem = "The food log could not be opened on this phone. What you log now is kept until the app closes."
        return model
    }

    /// No one's log: the gateway has not said who is signed in. Empty, in
    /// memory and put away; it takes down whatever reminders are pending.
    public static func nobody() -> FoodModel {
        let model = FoodModel(store: (try? FoodStore()) ?? { fatalError("no SQLite") }(), person: .nobody)
        #if os(iOS)
        model.schedulesReminders = true
        #endif
        model.paused = true
        return model
    }

    /// Someone else is signed in and has a model of their own. What this
    /// one still has under way finishes into its own store; it sends
    /// nothing more and leaves the reminders alone.
    public func retire() {
        paused = true
        schedulesReminders = false
        gateway = nil
    }

    // MARK: Reading

    /// When a day of the log ends, in minutes after midnight (fuel's
    /// `day_end`).
    public var dayEnd: Int { snapshot.settings.dayEndMinutes }
    /// The day of the log it is now: the date, or the one before it
    /// while the clock reads earlier than the day's end.
    public var today: String { FoodTime.logDay(now(), dayEnd: dayEnd) }
    public var todayEntries: [Entry] { snapshot.entries(on: today) }
    public var todayTotals: DayTotals { snapshot.totals(on: today) }
    public var units: String { snapshot.settings.units }

    /// Today's target, worked from the stored target and whether today
    /// is a training day.
    public var todayTarget: DayTarget? { target(on: today) }

    /// A day's target, worked from the stored target and whether that
    /// day is a training day.
    public func target(on day: String) -> DayTarget? {
        guard let t = snapshot.target else { return nil }
        let training = Due.isTraining(day, settings: snapshot.settings)
        let shifted = (t.trainingKcal ?? 0) > 0 && (t.restKcal ?? 0) > 0
        let kcal = shifted ? (training ? t.trainingKcal! : t.restKcal!) : t.avgKcal
        let carbs = shifted
            ? (training ? t.carbsTrainingG : t.carbsRestG) ?? 0
            : max(0, (kcal - 4 * t.proteinG - 9 * t.fatG) / 4)
        return DayTarget(kcal: kcal, proteinG: t.proteinG, fatG: t.fatG, carbsG: carbs.rounded(), training: training)
    }

    /// What the Home Screen and Lock Screen widgets draw from, as of
    /// `at` (now, when nil): the caffeine of the last two days, and the
    /// targets and totals of today and the days after it.
    public func glance(at: Date? = nil) -> FoodGlance {
        let moment = at ?? now()
        let first = FoodTime.logDay(moment, dayEnd: dayEnd)
        var glance = FoodGlance(dayEnd: dayEnd, doses: Caffeine.doses(in: snapshot, now: moment))
        glance.person = person.tag
        glance.water = waterGlance
        for n in 0..<FoodGlance.days {
            let day = FoodTime.addDays(first, n)
            if let target = target(on: day) {
                let room = n == 0 ? todayRoom : nil
                glance.targets[day] = MacroFigures(
                    kcal: target.kcal, protein: target.proteinG, carbs: room?.carbsG ?? target.carbsG, fat: room?.fatG ?? target.fatG)
            }
            let logged = MacroFigures(snapshot.totals(on: day).totals)
            if logged != .zero { glance.logged[day] = logged }
        }
        return glance
    }

    /// The plate against what a meal eaten at `at` (now, when nil) can
    /// hold of its day's targets, with what to add or halve to get
    /// closer. Nil while there is no target.
    public func mealPlan(at: Date? = nil) -> MealPlan? {
        let moment = at ?? plateMoment
        let day = FoodTime.logDay(moment, dayEnd: dayEnd)
        guard let target = target(on: day) else { return nil }
        let room = day == today ? todayRoom : nil
        let goal = MacroFigures(
            kcal: target.kcal, protein: target.proteinG, carbs: room?.carbsG ?? target.carbsG, fat: room?.fatG ?? target.fatG)
        let logged = MacroFigures(snapshot.totals(on: day).totals)
        let part = DayPart.at(moment, dayEnd: dayEnd)
        let shares = MealBudget.shares(entries: snapshot.entries, days: snapshot.days, today: day)
        let budget = MealBudget.budget(target: goal, logged: logged, part: part, shares: shares)
        return MealPlan(
            target: goal, logged: logged, plate: MacroFigures(Plate.total(plate)), part: part, budget: budget,
            suggestions: MealSuggest.suggestions(plate: plate, budget: budget, snapshot: snapshot))
    }

    /// Does what a suggestion says: puts its item on the plate, or
    /// halves the one it names.
    public func apply(_ suggestion: MealSuggestion) {
        switch suggestion.action {
        case .add(var item):
            item.id = FoodID.new()
            plate.append(item)
        case .halve(let id):
            guard let index = plate.firstIndex(where: { $0.id == id }) else { return }
            plate[index] = Plate.scaled(plate[index], by: 0.5, foods: snapshot.foods)
        }
    }

    /// Today's alcohol.
    public var todayDrinks: Drinks.Day { snapshot.drinks(on: today) }

    /// Today's carbohydrate and fat targets as fuel shows them with room
    /// made for the alcohol: only when its answer is for today and for
    /// the alcohol the phone holds now. Anything logged since waits for
    /// the next sync.
    public var todayRoom: DayRoom? {
        let alcohol = todayDrinks
        guard let room = snapshot.room, room.day == today, alcohol.alcoholG > 0, snapshot.settings.makesRoom,
            abs(room.alcoholKcal - alcohol.alcoholKcal) < 1
        else { return nil }
        return room
    }

    /// The drinks logged lately, newest first, each with today's count.
    public var recentDrinks: [Drinks.Recent] { Drinks.recent(in: snapshot.entries, today: today) }

    /// Supplements due today, by slot.
    public var dueToday: [Due.Line] {
        Due.lines(on: today, supplements: snapshot.supplements, doses: snapshot.doses, settings: snapshot.settings)
    }

    /// The lines to offer at the top of the log sheet: this slot's and
    /// any earlier one's still open.
    public var dueNow: [Due.Line] {
        let slot = Due.slot(at: now(), dayEnd: dayEnd)
        let upTo = Slot.all.prefix((Slot.all.firstIndex(of: slot) ?? 0) + 1)
        return dueToday.filter { upTo.contains($0.slot) }
    }

    public func isComplete(_ day: String) -> Bool { snapshot.days[day]?.complete ?? false }

    // MARK: Amending an earlier day

    /// The day the log sheet adds to: today, or the earlier day chosen.
    public var targetDay: String {
        guard let logDay, logDay < today else { return today }
        return logDay
    }

    /// Whether the sheet adds to an earlier day, not today.
    public var amending: Bool { targetDay != today }

    /// The earliest day this phone can amend: it keeps entries this far
    /// back, so an older day would look empty when it may not be.
    public var oldestAmendable: String { FoodTime.addDays(today, -FoodStore.keepDays) }

    /// Makes the log sheet add to a day: an earlier one this phone holds,
    /// or today (nil, or today's date). A day not begun is today.
    public func addTo(_ day: String?) {
        guard let day, day < today, day >= oldestAmendable else {
            logDay = nil
            return
        }
        logDay = day
    }

    /// When something logged now counts: now for today; on an earlier
    /// day, its date at the present clock time, or noon while the clock
    /// reads earlier than the day's end (so early a time would count
    /// toward the day before).
    public var plateMoment: Date { FoodTime.moment(on: targetDay, now: now(), dayEnd: dayEnd) }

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

    /// Whether a food or meal is on the plate.
    public func onPlate(_ id: String) -> Bool { plate.contains { $0.sourceID == id } }

    /// A tile or a found food tapped: onto the plate at its amount, or
    /// off it when it is already there.
    public func toggle(_ pick: FoodPick) {
        if onPlate(pick.id) {
            plate.removeAll { $0.sourceID == pick.id }
        } else {
            plate.append(pick.item)
        }
    }

    /// A search hit tapped: as a tile, at its usual amount. A reference
    /// food becomes the owner's the first time it is used.
    public func toggle(_ hit: Hit) {
        if onPlate(hit.id) || hit.food.map({ onPlate($0.id) }) == true {
            plate.removeAll { $0.sourceID == hit.id || $0.sourceID == hit.food?.id }
            return
        }
        if let pick = pick(hit.food?.id ?? hit.id) {
            plate.append(pick.item)
        } else {
            add(hit)
        }
    }

    /// The hour of the clock now, for what is usually eaten at it.
    public var hourNow: Int { FoodTime.calendar().component(.hour, from: now()) }

    /// How often each food and meal was eaten, counted once for as long as
    /// the log and the hour stay the same.
    private var counted: (hour: Int, usage: [String: FoodPicks.Usage])?

    var usage: [String: FoodPicks.Usage] {
        let hour = hourNow
        if let counted, counted.hour == hour { return counted.usage }
        let usage = FoodPicks.usage(snapshot, hour: hour)
        counted = (hour, usage)
        return usage
    }

    /// A food or meal of the owner's at its usual amount at this hour.
    func pick(_ id: String) -> FoodPick? { FoodPicks.pick(id, in: snapshot, usage: usage) }

    /// A search hit as a tile would have it.
    func pick(_ hit: Hit) -> FoodPick? {
        if let pick = pick(hit.food?.id ?? hit.id) { return pick }
        if let food = hit.food { return FoodPicks.pick(food: food, usage: nil) }
        return hit.meal.map { FoodPicks.pick(meal: $0, usage: nil, foods: snapshot.foods) }
    }

    /// What is on the plate for a food or meal.
    func plateItem(_ id: String) -> PlateItem? { plate.first { $0.sourceID == id } }

    /// Changes one line of the plate.
    func change(_ id: String, _ edit: (PlateItem) -> PlateItem) {
        guard let index = plate.firstIndex(where: { $0.id == id }) else { return }
        plate[index] = edit(plate[index])
    }

    public func isStarred(_ id: String) -> Bool { starred.contains(id) }

    public func toggleStar(_ id: String) {
        if let index = starred.firstIndex(of: id) { starred.remove(at: index) } else { starred.append(id) }
        let text = (try? JSONEncoder().encode(starred)).flatMap { String(data: $0, encoding: .utf8) }
        write { try store.setText(Self.starredKey, text) }
    }

    static let starredKey = "starred_picks"

    static func decodeStarred(_ text: String?) -> [String] {
        guard let data = text?.data(using: .utf8), let ids = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return ids
    }

    /// The plate's foods and meals as a meal of the owner's, one serving
    /// of what is on it now. A quick line has no food and is left out;
    /// a meal on the plate goes in as its ingredients. Nil when nothing
    /// is left to save.
    @discardableResult
    public func savePlateAsMeal(named name: String) -> Meal? {
        let title = name.trimmingCharacters(in: .whitespaces)
        var grams: [String: Double] = [:]
        var order: [String] = []
        for item in plate {
            switch item.what {
            case .food(let food, let g):
                if snapshot.foods[food.id] == nil { write { try store.save(food, now: now()) } }
                if grams[food.id] == nil { order.append(food.id) }
                grams[food.id, default: 0] += g
            case .meal(_, _, let parts):
                for part in parts {
                    if grams[part.foodID] == nil { order.append(part.foodID) }
                    grams[part.foodID, default: 0] += part.grams
                }
            case .quick: continue
            }
        }
        guard !title.isEmpty, !order.isEmpty else { return nil }
        let meal = Meal(name: title, items: order.map { MealItem(foodID: $0, grams: FoodMath.round2(grams[$0] ?? 0)) })
        save(meal)
        return meal
    }

    /// Takes back what the last Log put in the log.
    public func undoLog() {
        let entries = lastLogged
        lastLogged = []
        guard !entries.isEmpty else { return }
        // The plate comes back as it was, to fix and log again.
        if plate.isEmpty { plate = loggedPlate }
        loggedPlate = []
        write {
            for entry in entries { try store.removeEntry(id: entry.id, now: now()) }
        }
        if let health { Task { for entry in entries { await health.remove(id: entry.id) } } }
        syncSoon()
    }

    /// Forgets the last Log: there is nothing to undo.
    public func forgetLogged() {
        lastLogged = []
        loggedPlate = []
    }

    /// The plate the last Log took, for Undo to put back.
    private var loggedPlate: [PlateItem] = []

    /// Logs the plate now and clears it.
    public func logPlate(at: Date? = nil) {
        guard !plate.isEmpty else { return }
        let entries = Plate.entries(plate, at: at ?? plateMoment, dayEnd: dayEnd)
        lastLogged = entries
        loggedPlate = plate
        // A food made for this plate (the drink builder's) becomes one
        // of the owner's the first time it is logged.
        for item in plate {
            if case .food(let food, _) = item.what, snapshot.foods[food.id] == nil { write { try store.save(food, now: now()) } }
        }
        plate = []
        log(entries)
    }

    public func log(_ entries: [Entry]) {
        guard !entries.isEmpty else { return }
        write { try store.save(entries, now: now()) }
        for entry in entries { toHealth(entry) }
        syncSoon()
    }

    /// Copies a day's entries onto the day the sheet adds to (or another
    /// day). What the day already holds stays; an entry copied once is
    /// not copied again. Drinks are left out unless `includeDrinks` is set.
    @discardableResult
    public func copy(from day: String, to target: String? = nil, hours: ClosedRange<Int>? = nil, includeDrinks: Bool = false) -> Int {
        let target = target ?? targetDay
        let copies = CopyDay.copies(
            of: snapshot.entries(on: day), onto: target, already: snapshot.entries(on: target), hours: hours,
            includeDrinks: includeDrinks, now: now())
        log(copies)
        return copies.count
    }

    /// How many drinks a copy of a day (or a meal window of it) onto the
    /// day the sheet adds to leaves out.
    public func drinksLeftOut(from day: String, hours: ClosedRange<Int>? = nil) -> Int {
        let target = targetDay
        func count(_ drinks: Bool) -> Int {
            CopyDay.copies(
                of: snapshot.entries(on: day), onto: target, already: snapshot.entries(on: target), hours: hours, includeDrinks: drinks,
                now: now()
            ).count
        }
        return count(true) - count(false)
    }

    public func again(_ entry: Entry) { log([CopyDay.again(entry, now: now(), dayEnd: dayEnd)]) }

    /// One more of a recent drink, now.
    public func oneMore(_ drink: Drinks.Recent) { log([Drinks.another(drink.entry, now: now(), dayEnd: dayEnd)]) }

    /// Removes the latest one of a drink logged today.
    public func oneLess(_ drink: Drinks.Recent) {
        guard let last = recentDrinks.first(where: { $0.id == drink.id })?.today.last else { return }
        remove(last)
    }

    /// Logs a drink from the builder now (or onto the day being
    /// amended). Its food is saved the first time.
    public func log(drink draft: DrinkDraft) {
        guard let item = draft.plateItem(in: snapshot.foods), case .food(let food, _) = item.what else { return }
        if snapshot.foods[food.id] == nil { write { try store.save(food, now: now()) } }
        log(Plate.entries([item], at: plateMoment, dayEnd: dayEnd))
    }

    /// Logs one of the coffee orders now. Its food is saved the first
    /// time, and one the owner has since edited is used as it now is.
    /// `at` and `id` are for a tap on the widget: when it was made, and
    /// the id its entry takes.
    public func log(coffee order: Coffee.Order, at: Date? = nil, id: String? = nil) {
        let food = snapshot.foods[order.id] ?? order.food
        if snapshot.foods[food.id] == nil { write { try store.save(food, now: now()) } }
        var entries = Plate.entries(
            [PlateItem(.food(food, grams: food.serving.first?.grams ?? order.grams))], at: at ?? plateMoment, dayEnd: dayEnd)
        if let id { entries[0].id = id }
        log(entries)
    }

    /// Logs the coffees tapped on the widget, each at the time of its
    /// tap. One already logged (the same id) is not logged again.
    public func take(_ taps: [CoffeeTap]) {
        for tap in taps {
            guard let order = Coffee.orders.first(where: { $0.id == tap.order }),
                !snapshot.entries.contains(where: { $0.id == tap.id })
            else { continue }
            log(coffee: order, at: tap.at, id: tap.id)
        }
    }

    public func remove(_ entry: Entry) {
        write { try store.removeEntry(id: entry.id, now: now()) }
        if let health { Task { await health.remove(id: entry.id) } }
        lastRemoved = entry
        syncSoon()
    }

    /// Puts back the entry last removed, as it was.
    public func undoRemove() {
        guard var entry = lastRemoved else { return }
        entry.deleted = nil
        lastRemoved = nil
        log([entry])
    }

    /// Forgets the entry last removed: there is nothing to undo.
    public func forgetRemoved() { lastRemoved = nil }

    /// Moves an entry to another time. Its day follows, by when a day of
    /// the log ends.
    public func setTime(_ entry: Entry, at: Date) {
        var e = entry
        e.at = FoodTime.stamp(at)
        e.day = FoodTime.logDay(at, dayEnd: dayEnd)
        log([e])
    }

    /// Renames an entry. Its food or meal keeps its own name.
    public func rename(_ entry: Entry, to name: String) {
        let text = name.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, text != entry.name else { return }
        var e = entry
        e.name = text
        log([e])
    }

    /// How many times a meal is in the log this phone holds.
    public func uses(of meal: Meal) -> Int {
        snapshot.entries.filter { !$0.isDeleted && $0.mealID == meal.id }.count
    }

    /// Saves a meal and logs one serving of it now (or onto the day
    /// being amended).
    public func saveAndLog(_ meal: Meal) {
        save(meal)
        let saved = snapshot.meals.first { $0.id == meal.id } ?? meal
        log(Plate.entries([Plate.plateItem(saved, foods: snapshot.foods)], at: plateMoment, dayEnd: dayEnd))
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

    /// Saves a drink food and logs one pour of it now (or onto the day
    /// being amended).
    public func saveAndLog(drink food: Food) {
        write { try store.save(food, now: now()) }
        let grams = food.serving.first?.grams ?? 100
        log(Plate.entries([PlateItem(.food(food, grams: grams))], at: plateMoment, dayEnd: dayEnd))
    }

    /// The kinds a drink food can be built as: fuel's last list, or the
    /// bundled copy of it.
    public var bottleKinds: [BottleKind] { BottleKind.cached(try? store.text(BottleKind.cacheKey)) }

    /// Asks fuel for its kinds and keeps them. Without a gateway, or when
    /// it does not answer, what the phone has stays.
    public func refreshBottleKinds() async -> [BottleKind] {
        guard let sync = syncer else { return bottleKinds }
        return (try? await sync.bottleKinds()) ?? bottleKinds
    }

    /// Whether a found product is already one of the owner's foods: the
    /// phone holds it, or the gateway found it among theirs.
    /// An archived food is kept for the days it was logged on and for the
    /// meals it is in, and is no longer offered.
    public func archive(_ food: Food) {
        var f = food
        f.archived = true
        save(f)
    }

    public func restore(_ food: Food) {
        var f = food
        f.archived = nil
        save(f)
    }

    public func restore(_ meal: Meal) {
        var m = meal
        m.archived = nil
        save(m)
    }

    public func restore(_ supplement: Supplement) {
        var s = supplement
        s.archived = nil
        save(s)
    }

    public func inLibrary(_ hit: Hit) -> Bool {
        guard let food = hit.food else { return hit.kind == "food" }
        return snapshot.foods[food.id] != nil || hit.kind == "food"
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
        write { try store.save(supplement, now: now(), today: today) }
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
        for dose in doses { toHealth(dose) }
        syncSoon()
        Task { await rescheduleReminders() }
    }

    public func setReminders(_ value: ReminderSettings) {
        reminders = value
        try? value.save(store)
        Task { await rescheduleReminders() }
    }

    /// Brings the supplement and water reminders pending with the system
    /// in line with the log.
    ///
    /// One at a time, whichever model asks: the pending reminders are the
    /// phone's, and a plan half made for one person must not land among
    /// the next one's.
    public func rescheduleReminders() async {
        guard schedulesReminders else { return }
        let before = Self.rescheduling
        let work = Task { @MainActor in
            await before?.value
            await self.replaceReminders()
        }
        Self.rescheduling = work
        await work.value
    }

    private static var rescheduling: Task<Void, Never>?

    private func replaceReminders() async {
        // Retired while it waited: the next person's plan is behind it.
        guard schedulesReminders else { return }
        guard !paused else {
            await SupplementReminders.reschedule([])
            await WaterNudges.reschedule([], settings: waterSettings)
            return
        }
        await SupplementReminders.reschedule(
            ReminderPlan.schedule(from: now(), snapshot: snapshot, settings: reminders), person: person.tag)
        await WaterNudges.reschedule(waterPlan, settings: waterSettings, person: person.tag)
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

    /// `style` is coached (a weekly check-in proposes the target) or
    /// manual; `fatFloorG` the least fat a day. Left nil, fuel keeps its own.
    public func setPhase(
        kind: String, goalKg: Double?, ratePctWeek: Double, shiftTraining: Bool, proteinG: Double?, style: String? = nil,
        fatFloorG: Double? = nil
    ) {
        var args: [String: Any] = ["kind": kind, "shift_training": shiftTraining]
        if let style, style == "coached" || style == "manual" { args["style"] = style }
        if let fatFloorG, fatFloorG > 0 { args["fat_floor_g"] = fatFloorG.rounded() }
        if let goalKg, goalKg > 0 { args["goal_kg"] = FoodMath.round2(goalKg) }
        if kind == "cut" || kind == "bulk" { args["rate_pct_week"] = ratePctWeek }
        if let proteinG, proteinG > 0 { args["protein_g"] = proteinG.rounded() }
        write { try store.queue(action: "phase_set", args: args, now: now()) }
        syncSoon()
    }

    /// Ends the phase in force as of yesterday. The target stays.
    public func endPhase() {
        write { try store.queue(action: "phase_end", args: [:], now: now()) }
        syncSoon()
    }

    /// Sets the daily target by hand, from today. Energy is needed;
    /// what is left nil fuel works out or keeps.
    public func setTarget(avgKcal: Double, proteinG: Double? = nil, fatG: Double? = nil, trainingKcal: Double? = nil, restKcal: Double? = nil) {
        guard avgKcal > 0 else { return }
        var args: [String: Any] = ["avg_kcal": avgKcal.rounded()]
        if let proteinG, proteinG > 0 { args["protein_g"] = proteinG.rounded() }
        if let fatG, fatG > 0 { args["fat_g"] = fatG.rounded() }
        if let trainingKcal, trainingKcal > 0 { args["training_kcal"] = trainingKcal.rounded() }
        if let restKcal, restKcal > 0 { args["rest_kcal"] = restKcal.rounded() }
        write { try store.queue(action: "target_set", args: args, now: now()) }
        syncSoon()
    }

    // MARK: Weight and waist by hand

    /// Records a weight (kg) or a waist (cm) typed in here, or changes
    /// one: the same id replaces the reading in fuel. False when the
    /// figure is outside what fuel takes.
    @discardableResult
    public func save(_ reading: HandReading) -> Bool {
        guard HandReading.allowed(reading.kind).contains(reading.value) else { return false }
        var r = reading
        r.value = FoodMath.round2(reading.value)
        write {
            switch r.kind {
            case .weight: try store.send(.weight, id: r.id, r.weight, now: now())
            case .waist: try store.send(.waist, id: r.id, r.waist, now: now())
            }
            try HandReading.save(handReadings.filter { $0.id != r.id } + [r], store)
        }
        handReadings = HandReading.load(store)
        syncSoon()
        return true
    }

    /// Takes a typed reading back, here and in fuel.
    public func remove(_ reading: HandReading) {
        write {
            switch reading.kind {
            case .weight:
                try store.send(.weight, id: reading.id, WeightReading(id: reading.id, at: reading.at, kg: 0, source: "manual", deleted: true), now: now())
            case .waist: try store.send(.waist, id: reading.id, WaistReading(id: reading.id, at: reading.at, cm: 0, deleted: true), now: now())
            }
            try HandReading.save(handReadings.filter { $0.id != reading.id }, store)
        }
        handReadings = HandReading.load(store)
        syncSoon()
    }

    // MARK: This phone's own choices

    static let copyDrinksKey = "copy_includes_drinks"

    public func setCopyIncludesDrinks(_ on: Bool) {
        copyIncludesDrinks = on
        write { try store.setText(Self.copyDrinksKey, on ? "on" : "off") }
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

    // MARK: Drinks and the day's end (settings fuel keeps)

    /// Grams of alcohol in a standard drink, 5 to 30.
    public func setStdDrink(_ grams: Double) {
        let g = min(Alcohol.stdDrinkRange.upperBound, max(Alcohol.stdDrinkRange.lowerBound, grams.rounded()))
        set("std_drink_g", g) { $0.stdDrinkG = g }
    }

    /// Whether a day's carbohydrate and fat targets are shown lower to
    /// make room for its alcohol.
    public func setMakesRoom(_ on: Bool) {
        let value = on ? "carbs_then_fat" : "off"
        set("alcohol_room", value) { $0.alcoholRoom = value }
    }

    /// When a day of the log ends, from 00:00 to 12:00. Days already
    /// logged stay where they are.
    public func setDayEnd(minutes: Int) {
        let value = DayEnd.format(min(DayEnd.range.upperBound, max(DayEnd.range.lowerBound, minutes)))
        set("day_end", value) { $0.dayEnd = value }
        Task { await rescheduleReminders() }
    }

    public func setAgentReadDrinks(_ on: Bool) { set("agent_read_drinks", on) { $0.agentReadDrinks = on } }

    public func setAgentMentionDrinks(_ on: Bool) { set("agent_mention_drinks", on) { $0.agentMentionDrinks = on } }

    /// What the assistant may do with the log: read it, add to it, read
    /// it in turns nobody is watching. Each goes to fuel as an
    /// `access_set` with the next sync.
    public func setAgentRead(_ on: Bool) { access("agent_read", on) { $0.agentRead = on } }

    public func setAgentLog(_ on: Bool) { access("agent_log", on) { $0.agentLog = on } }

    public func setUnattended(_ on: Bool) { access("unattended", on) { $0.unattended = on } }

    private func access(_ key: String, _ on: Bool, _ edit: (inout FoodSettings) -> Void) {
        var s = snapshot.settings
        edit(&s)
        write {
            try store.setSettings(s)
            try store.queue(action: "access_set", args: [key: on], now: now())
        }
        syncSoon()
    }

    func set(_ key: String, _ value: Any, _ edit: (inout FoodSettings) -> Void) {
        var s = snapshot.settings
        edit(&s)
        write {
            try store.setSettings(s)
            try store.queue(setting: key, value: value, now: now())
        }
        syncSoon()
    }

    // MARK: Sex, height and birth year (from Apple Health)

    /// Reads the source and sends fuel what it should hear (see `apply`).
    @discardableResult
    public func takeBodyFacts(from source: BodyFactsSource) async -> Int {
        apply(await source.bodyFacts())
    }

    /// Queues for fuel the body facts it should hear, and says how many.
    /// A fact goes when fuel's settings have nothing for it, or when it
    /// differs from the one Health gave the last time one was sent. So a
    /// figure the owner set in fuel by hand is not sent over again and
    /// again, and a change in Health follows through. A fact Health does
    /// not give sends nothing. Nothing here asks for permission.
    @discardableResult
    public func apply(_ facts: BodyFacts) -> Int {
        guard !isDemo else { return 0 }
        var settings = snapshot.settings
        let thisYear = Calendar(identifier: .gregorian).component(.year, from: now())
        var sent: [(key: String, value: Any, text: String)] = []
        for fact in facts.settings(thisYear: thisYear) {
            let last = (try? store.text(Self.bodyKey(fact.key))).flatMap { $0 }
            let held: Bool
            switch fact.key {
            case "sex": held = !(settings.sex ?? "").isEmpty
            case "height_cm": held = (settings.heightCm ?? 0) > 0
            default: held = (settings.birthYear ?? 0) > 0
            }
            guard !held || (last != nil && last != fact.text) else { continue }
            switch fact.key {
            case "sex": settings.sex = fact.value as? String
            case "height_cm": settings.heightCm = fact.value as? Double
            default: settings.birthYear = fact.value as? Int
            }
            sent.append(fact)
        }
        guard !sent.isEmpty else { return 0 }
        write {
            try store.setSettings(settings)
            for fact in sent {
                try store.queue(setting: fact.key, value: fact.value, now: now())
                try store.setText(Self.bodyKey(fact.key), fact.text)
            }
        }
        syncSoon()
        return sent.count
    }

    /// Where the last fact sent from Health is remembered, by setting.
    static func bodyKey(_ setting: String) -> String { "hk_body_\(setting)" }

    // MARK: Search and scan

    /// What fuel answered to the searches of this visit to the sheet, by
    /// what was typed. Typing on, or back, shows from here at once.
    private var answers: [String: [Hit]] = [:]

    /// How long after a keystroke fuel is asked. In this app it answers in
    /// a few milliseconds; a gateway takes five questions a second, so a
    /// fast typist's letters are gathered a little.
    private var searchPause: UInt64 { inApp ? 20_000_000 : 120_000_000 }

    /// Searches the phone's own meals and foods at once, and fuel's
    /// reference foods a moment after the last keystroke.
    public func search(_ q: String) {
        searchTask?.cancel()
        let text = q.trimmingCharacters(in: .whitespaces)
        let key = text.lowercased()
        let local = LocalSearch.hits(text, in: snapshot)
        guard text.count >= 2, let sync = syncer else {
            hits = local
            if searching { searching = false }
            return
        }
        if let known = answers[key] {
            hits = LocalSearch.merge(local: local, remote: known)
            if searching { searching = false }
            return
        }
        // Until the answer comes: what the longest search before it found
        // that fits this one too.
        let before = answers.keys.filter { key.hasPrefix($0) }.max { $0.count < $1.count }.flatMap { answers[$0] } ?? []
        hits = LocalSearch.merge(local: local, remote: LocalSearch.narrowed(before, to: text))
        if !searching { searching = true }
        let pause = searchPause
        searchTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: pause)
            if Task.isCancelled { return }
            var remote: [Hit]?
            do {
                remote = try await sync.search(text)
            } catch FoodSyncError.refused {
                // Most likely asked too often: once more, a second later.
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled { return }
                remote = try? await sync.search(text)
            } catch {}
            guard !Task.isCancelled, let self else { return }
            if let remote {
                self.answers[key] = remote
                self.hits = LocalSearch.merge(local: local, remote: remote)
            }
            self.searching = false
        }
    }

    /// Forgets the searches of this visit: the sheet closed.
    public func forgetSearches() {
        searchTask?.cancel()
        answers = [:]
        hits = []
        searching = false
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

    var syncer: FoodSync? { gateway.map { FoodSync(store: store, gateway: $0) } }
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
        guard !paused, let sync = syncer, !syncing else { return }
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

    /// A sync that starts now: one already under way, which may have
    /// missed what was just written, is waited for first.
    public func syncAfresh() async {
        while syncing { try? await Task.sleep(nanoseconds: 20_000_000) }
        await sync()
    }

    /// fuel in this app was written to directly (a tap on a tile, the
    /// coach). The phone's own log takes that over now, and with it the
    /// widgets and the reminders; and what is new, changed or removed goes
    /// to Apple Health as if it had been logged here. Only for `inApp`:
    /// with a server, the device that logged something writes it.
    public func takeOver() async {
        let before = snapshot
        await syncAfresh()
        guard inApp, let health else { return }
        let entries = Dictionary(before.entries.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
        for entry in snapshot.entries {
            let old = entries[entry.id]
            if entry.isDeleted {
                if let old, !old.isDeleted { Task { await health.remove(id: entry.id) } }
            } else if old == nil || old?.isDeleted == true || old?.at != entry.at || old?.nutrients != entry.nutrients {
                toHealth(entry)
            }
        }
        let doses = Dictionary(before.doses.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
        for dose in snapshot.doses {
            let old = doses[dose.id]
            if dose.isDeleted {
                if let old, !old.isDeleted { Task { await health.remove(id: dose.id) } }
            } else if old == nil || old?.isDeleted == true || old?.at != dose.at || old?.count != dose.count {
                toHealth(dose)
            }
        }
        let waters = Dictionary(before.waters.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
        for water in snapshot.waters {
            let old = waters[water.id]
            if water.isDeleted {
                if let old, !old.isDeleted { Task { await health.remove(id: water.id) } }
            } else if old == nil || old?.isDeleted == true || old?.at != water.at || old?.ml != water.ml {
                toHealth(water)
            }
        }
    }

    // MARK: Helpers

    func write(_ work: () throws -> Void) {
        do {
            try work()
            reload()
        } catch {
            problem = "That could not be saved on this phone."
        }
    }

    private func toHealth(_ dose: Dose) {
        guard let health, let n = snapshot.supplementsByID[dose.supplementID]?.perDose(on: dose.day), !n.isEmpty,
              let at = FoodTime.date(stamp: dose.at) else { return }
        Task { await health.write(id: dose.id, at: at, nutrients: n.finely(dose.count), drinks: nil) }
    }

    private func toHealth(_ entry: Entry) {
        guard let health, let at = FoodTime.date(stamp: entry.at) else { return }
        let drinks = Alcohol.standardDrinks(of: entry, stdDrinkG: snapshot.settings.standardDrinkG)
        Task { await health.write(id: entry.id, at: at, nutrients: entry.nutrients, drinks: drinks) }
    }
}
