import AegisCore
import AegisFood
import Foundation
import UserNotifications
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

// The food log (AegisFood) on the iPhone and the Mac. Like Training it has a store of
// its own on this device and the log sheet reads only that: it opens at
// once, with or without the gateway. What was logged goes to fuel (the
// Conduit plugin) afterwards, through `FoodGatewayClient`.

/// A request to show the log sheet: which tab, or which screen.
struct FoodLogRequest: Identifiable, Equatable {
    let id = UUID()
    /// copy, meals, search, scan or quick; nil for the sheet's own choice.
    var start: String?
    /// A screen to open instead (the demo's `--demo-food=goal`).
    var route: String?
    /// A state of the sheet to open in (the demo's `--demo-food=picked`).
    var demo: String? = nil
}

/// The one food model over the store on disk, shared by the app model, the
/// Health sync (weights) and the Home Screen quick action, which have no
/// way to each other.
@MainActor
final class FoodBridge {
    static let shared = FoodBridge()

    /// The process was started as the demo: nothing here reads the real
    /// store, the gateway or Apple Health.
    nonisolated static let launchedAsDemo = ProcessInfo.processInfo.arguments.contains("--demo")

    private(set) lazy var model: FoodModel = {
        let model = FoodModel.standard(demo: false)
        model.gateway = FoodGatewayClient()
        #if os(iOS) && canImport(HealthKit)
        if let health = FoodHealthKit.health { model.health = FoodHealthWriter(health: health) }
        #endif
        return model
    }()

    weak var app: AppModel?
    var activeObserver: NSObjectProtocol?
    /// "Log food" was chosen on the Home Screen before there was a model
    /// to tell.
    var logRequested = false

    /// The Home Screen quick action.
    func requestLog() {
        if let app { app.openFoodLog() } else { logRequested = true }
    }

    /// Body weights the Health sync just read, on their way to fuel.
    nonisolated static func took(weights readings: [HealthReading], deleted: [String]) {
        guard !launchedAsDemo, !readings.isEmpty || !deleted.isEmpty else { return }
        Task { @MainActor in
            let model = shared.model
            let now = Date()
            for reading in readings {
                guard let kg = reading.value, kg > 0 else { continue }
                let id = reading.uuid.lowercased()
                try? model.store.send(
                    .weight, id: id, WeightReading(id: id, at: FoodTime.stamp(reading.start), kg: kg, source: "health"), now: now)
            }
            for uuid in deleted {
                let id = uuid.lowercased()
                try? model.store.send(
                    .weight, id: id, WeightReading(id: id, at: FoodTime.stamp(now), kg: 0, source: "health", deleted: true), now: now)
            }
            model.syncSoon()
            // A wake in the background is a chance to bring the
            // reminders in line with what has been recorded.
            await model.rescheduleReminders()
        }
    }
}

extension AppModel {
    static let foodTabs = ["copy", "meals", "search", "scan", "quick"]
    /// The states of the sheet the demo opens in: `FoodLogDemo`.
    static let foodStates = ["picked", "units", "typing", "line", "scan", "logged", "more"]
    static let foodRoutes = ["goal", "mealBuilder", "supplements", "supplementEditor", "supplementScan", "supplementPhoto", "supplementChange", "reminders", "day", "drinkBuilder", "foodSettings", "foods", "body", "target", "bottleEditor", "days", "amend"]

    private var foodIsDemo: Bool { demoMode || FoodBridge.launchedAsDemo }

    /// The food model: the store in Application Support, with the gateway
    /// and Apple Health behind it, or, in the demo, invented days in
    /// memory with neither.
    func food() -> FoodModel {
        let demo = foodIsDemo
        let model: FoodModel
        if !demo {
            model = FoodBridge.shared.model
        } else if let made = demoFoodModel {
            model = made
        } else {
            model = FoodModel.standard(demo: true)
            demoFoodModel = model
        }
        // The food screens' own "write to Apple Health" switch is the
        // one in Config.
        if model.healthSwitch == nil {
            model.healthSwitch = (
                isOn: { FoodHealthLink.shared.enabled }, set: { FoodHealthLink.shared.setEnabled($0, demo: demo) }
            )
        }
        // Only where this gateway takes pictures in the conversation.
        if !attachmentsOffered {
            model.askAssistant = nil
        } else if model.askAssistant == nil {
            model.askAssistant = (
                name: { [weak self] in self?.assistantName ?? "the assistant" },
                send: { [weak self] photo, request in self?.askFromFood(photo: photo, request) }
            )
        }
        // Saying it into the log sheet's box: the app's own speech, on
        // this device, as push-to-talk hears it. Not in the demo.
        if model.dictation == nil, !demo {
            let voice = self.voice
            model.dictation = (
                start: { try await voice.startListening(mode: .onDevice) },
                stop: {
                    if case .text(let said) = await voice.stopListening() { return said }
                    return nil
                }
            )
        }
        return model
    }

    /// Closes the food sheet and leaves the photo with its request in the
    /// message box, where the owner sends it.
    private func askFromFood(photo: Data, _ request: String) {
        foodLog = nil
        attach(data: photo, name: "supplement label")
        restoreToComposer(request, attachments: [])
    }

    /// Once, when the app starts: the reminders' buttons ("Taken", and
    /// the water reminder's two) and the delegate that hears them, which
    /// must be in place before a notification's action starts the app.
    /// Nothing here asks permission.
    func startFood() {
        #if os(iOS)
        // One app model has the food log: the first (the app's own).
        guard FoodBridge.shared.app == nil else { return }
        FoodBridge.shared.app = self
        UNUserNotificationCenter.current().delegate = SystemNotifier.shared
        SupplementReminders.register(also: [WaterNudges.category(FoodBridge.shared.model.waterSettings)])
        // Not among `lifecycleObservers`: those are added once the window
        // is up, and only when there are none.
        FoodBridge.shared.activeObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { _ in
            Task { @MainActor in
                FoodBridge.shared.app?.refreshFood()
                // The widgets' days move on with the clock.
                if !FoodBridge.launchedAsDemo { GlanceWriter.shared.write(food: FoodBridge.shared.model) }
            }
        }
        // The Home Screen and Lock Screen widgets follow the log.
        if !FoodBridge.launchedAsDemo { GlanceWriter.shared.follow(food: FoodBridge.shared.model) }
        if FoodBridge.shared.logRequested {
            FoodBridge.shared.logRequested = false
            openFoodLog()
        }
        #elseif os(macOS)
        // The Mac keeps a log of its own like the phone's and syncs it with
        // fuel the same way. It has no reminders and no widgets: the phone
        // has those.
        guard !FoodBridge.launchedAsDemo, FoodBridge.shared.app == nil else { return }
        FoodBridge.shared.app = self
        FoodBridge.shared.activeObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { _ in
            Task { @MainActor in FoodBridge.shared.app?.refreshFood() }
        }
        #endif
    }

    /// Whether File > Log Food can open the sheet now: not over Config or
    /// another sheet, and not in kiosk mode.
    public var canLogFood: Bool { foodLog == nil && !showSettings && statusSheet == nil && !kiosk }

    /// Shows the log sheet now, from the store on this phone, and syncs
    /// behind it.
    public func openFoodLog(start: String? = nil, route: String? = nil) {
        foodLog = FoodLogRequest(start: start, route: route)
        refreshFood()
    }

    /// Sends what is waiting, takes what changed elsewhere and brings the
    /// reminders in line. Never waited for. Not in the demo.
    func refreshFood() {
        guard !foodIsDemo else { return }
        let model = food()
        Task {
            #if os(iOS) && canImport(HealthKit)
            await FoodHealthKit.refresh()
            #endif
            await model.sync()
            await model.rescheduleReminders()
        }
    }

    /// A tap on a Home Screen or Lock Screen widget (`aegis://widget/<name>`).
    /// The food widgets open the food log; true for the Training widget,
    /// whose pane the window opens.
    func openWidget(_ url: URL) -> Bool {
        switch GlanceStore.name(in: url) {
        case "training": return true
        case "caffeine", "food", "water": openFoodLog()
        default: break
        }
        return false
    }

    /// Demo only (`--demo-widgets`): leaves the demo's invented food log
    /// and programme for the widgets, for screenshots. The demo otherwise
    /// never writes to them, so trying it on a phone in use leaves the
    /// real figures on the Home Screen.
    func writeDemoWidgets() {
        #if os(iOS)
        guard demoMode else { return }
        GlanceWriter.shared.write(food: food())
        GlanceWriter.shared.write(training: training())
        #endif
    }

    /// Demo only (`--demo-food`, `--demo-food=<tab>`, `--demo-food=<screen>`):
    /// the log sheet on invented data, on a tab or one of its screens.
    func openDemoFood(_ value: String?) {
        guard demoMode else { return }
        // The demo's relay banner would cover the top of the sheet.
        relayInbox.remove("demo-relay")
        foodLog = FoodLogRequest(
            start: value.flatMap { Self.foodTabs.contains($0) ? $0 : nil },
            route: value.flatMap { Self.foodRoutes.contains($0) ? $0 : nil },
            demo: value.flatMap { Self.foodStates.contains($0) ? $0 : nil })
    }
}
