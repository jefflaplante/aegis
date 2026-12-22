import Foundation
import UserNotifications

// Plain water: logged here, from a widget or the Lock Screen (taps the
// app takes in), or from a reminder's button; synced with fuel as records
// of their own; written to Apple Health as dietary water.

extension FoodModel {
    /// The water settings, with fuel's defaults until it has sent them.
    public var waterSettings: WaterSettings { snapshot.settings.water }
    /// Today's water in ml.
    public var todayWater: Double { snapshot.water(on: today) }
    public var waterGoal: Double { waterSettings.goalMl }
    public var waterGlass: Double { waterSettings.glassMl }
    /// Today's water, as the widgets draw it.
    public var todayWaterState: WaterState {
        let s = waterSettings
        return WaterState(ml: todayWater, goalMl: s.goalMl, glassMl: s.glassMl, paceMl: s.pace(at: now()), metric: s.metric)
    }

    /// Logs water. `at` and `id` are for a glass tapped on a widget: when
    /// it was tapped, and the id its record takes. `asks` is true when the
    /// owner logged it here, the moment to ask to send reminders.
    public func logWater(ml: Double, at: Date? = nil, id: String? = nil, asks: Bool = false) {
        let ml = FoodMath.round2(min(Water.maxMl, ml))
        guard ml > 0 else { return }
        let moment = at ?? now()
        let water = Water(id: id ?? FoodID.new(), day: FoodTime.logDay(moment, dayEnd: dayEnd), at: FoodTime.stamp(moment), ml: ml)
        write { try store.save([water], now: now()) }
        wroteWater(water)
        syncSoon()
        Task {
            if asks, schedulesReminders, waterSettings.nudge { await Self.askOnce() }
            await rescheduleReminders()
        }
    }

    /// Takes back today's latest water: it goes to fuel as removed.
    public func undoWater() {
        guard var water = snapshot.waters(on: today).last else { return }
        water.deleted = true
        write { try store.save([water], now: now()) }
        if let health { Task { await health.remove(id: water.id) } }
        syncSoon()
        Task { await rescheduleReminders() }
    }

    /// Logs the glasses tapped on a widget, each at its tap. One already
    /// logged (the same id) is not logged again.
    public func take(_ taps: [WaterTap]) {
        for tap in taps where !snapshot.waters.contains(where: { $0.id == tap.id }) {
            logWater(ml: tap.ml, at: tap.at, id: tap.id)
        }
    }

    /// Water logged outside the model (a reminder's button, into the
    /// store on disk): written to Apple Health like the rest.
    public func took(_ water: Water) {
        reload()
        wroteWater(water)
        syncSoon()
        Task { await rescheduleReminders() }
    }

    private func wroteWater(_ water: Water) {
        guard let health, let at = FoodTime.date(stamp: water.at) else { return }
        Task { await health.write(id: water.id, at: at, nutrients: ["water": water.ml], drinks: nil) }
    }

    /// The water reminders to keep pending as of now.
    public var waterPlan: [WaterNudge] {
        let last = snapshot.waters(on: today).last.flatMap { FoodTime.date(stamp: $0.at) }
        return WaterNudgePlan.schedule(now: now(), loggedToday: todayWater, lastLog: last, settings: waterSettings)
    }

    /// The water part of what the widgets draw from.
    var waterGlance: WaterGlance {
        var byDay: [String: Double] = [:]
        let since = FoodTime.addDays(today, -1)
        for w in snapshot.waters where !w.isDeleted && w.day >= since { byDay[w.day, default: 0] += w.ml }
        let last = snapshot.waters.filter { !$0.isDeleted }.compactMap { FoodTime.date(stamp: $0.at) }.max()
        return WaterGlance(byDay: byDay, lastAt: last, settings: waterSettings)
    }

    /// Asks to send notifications, if it has not been asked.
    static func askOnce() async {
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        if status == .notDetermined { _ = await SupplementReminders.askPermission() }
    }

    // MARK: Settings (fuel keeps them; each goes as a settings_set)

    public func setWaterGoal(ml: Double) {
        let v = min(WaterSettings.goalRange.upperBound, max(WaterSettings.goalRange.lowerBound, ml.rounded()))
        set("water_goal_ml", v) { $0.waterGoalMl = v }
        Task { await rescheduleReminders() }
    }

    public func setWaterGlass(ml: Double) {
        let v = min(WaterSettings.glassRange.upperBound, max(WaterSettings.glassRange.lowerBound, ml.rounded()))
        set("water_glass_ml", v) { $0.waterGlassMl = v }
        Task { await rescheduleReminders() }
    }

    public func setWaterNudge(_ on: Bool) {
        set("water_nudge", on) { $0.waterNudge = on }
        Task {
            if on, schedulesReminders { await Self.askOnce() }
            await rescheduleReminders()
        }
    }

    /// The reminder window, kept at least an hour long. Both ends go to
    /// fuel, which checks them together.
    public func setWaterWindow(from: Int, to: Int) {
        let from = min(max(0, from), 23 * 60 + 59 - WaterSettings.shortestWindow)
        let to = min(23 * 60 + 59, max(from + WaterSettings.shortestWindow, to))
        let f = WaterSettings.clock(from), t = WaterSettings.clock(to)
        var s = snapshot.settings
        s.waterNudgeFrom = f
        s.waterNudgeTo = t
        write {
            try store.setSettings(s)
            try store.queue(action: "settings_set", args: ["water_nudge_from": f, "water_nudge_to": t], now: now())
        }
        syncSoon()
        Task { await rescheduleReminders() }
    }

    public func setWaterEvery(minutes: Int) {
        let v = min(WaterSettings.everyRange.upperBound, max(WaterSettings.everyRange.lowerBound, minutes))
        set("water_nudge_every_min", v) { $0.waterNudgeEveryMin = v }
        Task { await rescheduleReminders() }
    }
}
