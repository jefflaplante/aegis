import AegisCore
import AegisFitness
import Foundation

// Training, the food log, Health sync and lab results keep a person's own
// records in plugins on the gateway. The owner has them all; a household
// member has those the gateway names for them (`MemberAccess.uses`). For
// anyone else their screens, icons, widgets, reminders and uploads are off.
// What is stored on this device is not touched, and is back when someone
// who has the plugin is signed in.

extension AppModel {
    var trainingOffered: Bool { memberAccess.uses(.training) }
    var foodOffered: Bool { memberAccess.uses(.food) }
    /// Health sync and lab results.
    var healthOffered: Bool { memberAccess.uses(.health) }

    /// Brings everything outside the window's own views in line with
    /// `memberAccess`: called whenever that may have changed.
    func applyPersonalAccess() {
        if !foodOffered { foodLog = nil }
        if !healthOffered {
            showHealthSync = false
            showLabEntry = false
        }
        guard !demoMode else { return }
        FoodBridge.setPaused(!foodOffered)
        #if os(iOS)
        GlanceWriter.shared.setTrainingPaused(!trainingOffered)
        #endif
    }

    /// The plugins this identity is known to be taken records from.
    var personalUploads: Set<DataPlugin> {
        Set(DataPlugin.allCases.filter {
            PersonalSync.decide($0, UserDefaults.standard, accessKey: Self.accessKey, identity: identity) == .allowed
        })
    }

    /// The gateway just said who this is: what had to wait for that, for
    /// plugins not in `before`, goes now.
    func sendHeldPersonalRecords(before: Set<DataPlugin>) {
        guard !demoMode else { return }
        let now = personalUploads.subtracting(before)
        if now.contains(.training) { syncTraining() }
        #if os(iOS) || os(macOS)
        if now.contains(.food) { FoodBridge.shared.app?.refreshFood() }
        #endif
        if now.contains(.health) { HealthSync.shared.uploadsAllowed() }
    }
}

/// `PersonalSync` for the address and token in use, read from what is
/// saved: uploads run without the app's model.
enum PersonalUploads {
    static func state(
        _ plugin: DataPlugin, settings: AppSettings, token: String?, store: KeyValueStore = UserDefaults.standard
    ) -> PersonalSync {
        PersonalSync.decide(
            plugin, store, accessKey: AppModel.accessKey,
            identity: AppModel.identityDigest(endpoint: settings.endpoint.normalizedBase, token: token))
    }

    static let waiting = "waiting for the gateway to say who is signed in"
}
