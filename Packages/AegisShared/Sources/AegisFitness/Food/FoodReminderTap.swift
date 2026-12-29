#if os(iOS) || os(macOS)
import AegisFood
import Foundation
import UserNotifications

/// A tap on a button of a food reminder: "Taken" on a supplement's records
/// the doses, a water reminder's the water, also when the tap is what
/// started the app; they are sent on when they can be.
public enum FoodReminderTap {
    public static func handle(_ response: UNNotificationResponse, then done: @escaping () -> Void) {
        if let water = WaterNudges.handle(
            action: response.actionIdentifier, userInfo: response.notification.request.content.userInfo)
        {
            let person = SupplementReminders.person(of: response.notification.request.content.userInfo)
            // "+8 oz" or "+16 oz" on a water reminder: logged on disk at
            // once, then the model takes it (Apple Health, the next
            // reminders) and sends it on. The widgets are told before the
            // system is: the app may be suspended as soon as it is, before
            // the widgets' own watch on the log gets its turn.
            Task { @MainActor in
                // The reminder of someone no longer signed in: the glass
                // is in their log and waits there.
                guard person == FoodBridge.shared.person else { return done() }
                let model = FoodBridge.shared.model
                model.took(water)
                #if os(iOS)
                if !FoodBridge.launchedAsDemo { GlanceWriter.shared.write(food: model) }
                #endif
                FoodBridge.shared.app?.refreshFood()
                done()
            }
            return
        }
        if response.actionIdentifier == ReminderPlan.takenAction {
            SupplementReminders.handle(
                action: response.actionIdentifier, userInfo: response.notification.request.content.userInfo,
                delivered: response.notification.date)
            Task { @MainActor in FoodBridge.shared.app?.refreshFood() }
        }
        done()
    }
}
#endif
