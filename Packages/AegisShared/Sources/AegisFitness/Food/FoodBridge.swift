import AegisCore
import AegisFood
import Foundation

/// What shows the food log and syncs it: the app's model (AegisKit).
@MainActor
public protocol FoodLogPresenter: AnyObject {
    func openFoodLog(start: String?, route: String?)
    func refreshFood()
}

/// A request to show the log sheet: which tab, or which screen.
public struct FoodLogRequest: Identifiable, Equatable {
    public let id = UUID()
    /// copy, meals, search, scan or quick; nil for the sheet's own choice.
    public var start: String?
    /// A screen to open instead (the demo's `--demo-food=goal`).
    public var route: String?
    /// A state of the sheet to open in (the demo's `--demo-food=picked`).
    public var demo: String? = nil

    public init(start: String? = nil, route: String? = nil, demo: String? = nil) {
        self.start = start
        self.route = route
        self.demo = demo
    }
}

/// The one food model over the store on disk, shared by the app model, the
/// Health sync (weights) and the Home Screen quick action, which have no
/// way to each other.
@MainActor
public final class FoodBridge {
    public static let shared = FoodBridge()

    /// The process was started as the demo: nothing here reads the real
    /// store, the gateway or Apple Health.
    nonisolated public static let launchedAsDemo = ProcessInfo.processInfo.arguments.contains("--demo")

    /// Makes the client that carries the log to fuel on the gateway
    /// (AegisKit's `FoodGatewayClient`), set before the model is first used.
    public var makeGateway: ((RecordsPerson) -> FoodGateway?)?

    /// The food log of the person signed in, made on first use.
    public var model: FoodModel {
        if let made { return made }
        let model: FoodModel
        if let person {
            model = FoodModel.standard(demo: false, person: person)
            model.paused = paused
            model.gateway = makeGateway?(person)
            #if os(iOS) && canImport(HealthKit)
            if let health = FoodHealthKit.health { model.health = FoodHealthWriter(health: health, person: person) }
            #endif
        } else {
            model = .nobody()
        }
        made = model
        return model
    }

    private var made: FoodModel?
    /// Whose log it is. Nil: the gateway has not said who is signed in.
    public private(set) var person: RecordsPerson? = .original

    /// Someone else is signed in: their log takes the place of the one
    /// before, whose model finishes what it is doing and then rests. Taps
    /// waiting on the widgets are logged first, to the person they are of.
    public static func setPerson(_ person: RecordsPerson?) {
        guard !launchedAsDemo, shared.person != person else { return }
        let old = shared.made
        #if os(iOS)
        if let old { GlanceWriter.shared.write(food: old) }
        // At launch the widgets already show this person's.
        if old != nil || FoodGlance.stored()?.person != person?.tag { GlanceWriter.shared.leaveFood() }
        #endif
        old?.retire()
        shared.made = nil
        shared.person = person
        FoodHealthLink.shared.setPerson(person)
        guard old != nil else { return }
        let model = shared.model
        Task {
            #if os(iOS)
            await SupplementReminders.clearDelivered()
            #endif
            await model.rescheduleReminders()
        }
        #if os(iOS)
        GlanceWriter.shared.follow(food: model)
        #endif
    }

    /// The food log is put away: `FoodModel.paused`, and the Home Screen's
    /// quick action and widgets with it.
    private var paused = false

    /// Puts the food log away for a household member who has none, or
    /// brings it back. The first call always applies: the quick action is
    /// not in Info.plist, which could not take it away.
    public static func setPaused(_ paused: Bool) {
        guard !launchedAsDemo else { return }
        #if os(iOS)
        FoodShortcut.offer(!paused)
        GlanceWriter.shared.setFoodPaused(paused)
        #endif
        guard shared.paused != paused else { return }
        shared.paused = paused
        guard shared.made != nil || paused else { return }
        let model = shared.model
        model.paused = paused || shared.person == nil
        #if os(iOS)
        if !paused { GlanceWriter.shared.write(food: model) }
        #endif
        Task { await model.rescheduleReminders() }
    }

    /// What the food screens show and do the same way in both apps: their
    /// own "write to Apple Health" switch is the one in the settings.
    public static func wire(_ model: FoodModel, demo: Bool) {
        guard model.healthSwitch == nil else { return }
        model.healthSwitch = (
            isOn: { FoodHealthLink.shared.enabled }, set: { FoodHealthLink.shared.setEnabled($0, demo: demo) }
        )
    }

    /// The app is in front: what changed in Apple Health for the food log
    /// (other apps' vitamins, weight, waist, height) is read.
    public static func readHealth() async {
        #if os(iOS) && canImport(HealthKit)
        await FoodHealthKit.refresh()
        #endif
    }

    public weak var app: (any FoodLogPresenter)?
    public var activeObserver: NSObjectProtocol?
    /// "Log food" was chosen on the Home Screen before there was a model
    /// to tell.
    public var logRequested = false

    /// The Home Screen quick action.
    public func requestLog() {
        if let app { app.openFoodLog(start: nil, route: nil) } else { logRequested = true }
    }

    /// Body weights the Health sync just read for `person`, on their way to
    /// that person's fuel: a read may end after someone else signed in.
    nonisolated public static func took(weights readings: [HealthReading], deleted: [String], person: RecordsPerson = .original) {
        guard !launchedAsDemo, !readings.isEmpty || !deleted.isEmpty else { return }
        Task { @MainActor in
            let model = shared.model
            let current = shared.person == person
            guard let store = current ? model.store : try? FoodStore(url: FoodStore.defaultURL(for: person)) else { return }
            let now = Date()
            for reading in readings {
                guard let kg = reading.value, kg > 0 else { continue }
                let id = reading.uuid.lowercased()
                try? store.send(
                    .weight, id: id, WeightReading(id: id, at: FoodTime.stamp(reading.start), kg: kg, source: "health"), now: now)
            }
            for uuid in deleted {
                let id = uuid.lowercased()
                try? store.send(
                    .weight, id: id, WeightReading(id: id, at: FoodTime.stamp(now), kg: 0, source: "health", deleted: true), now: now)
            }
            guard current else { return }
            model.syncSoon()
            // A wake in the background is a chance to bring the
            // reminders in line with what has been recorded.
            await model.rescheduleReminders()
        }
    }
}
