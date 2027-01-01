import AegisCore
import AegisFitness
import AegisTraining
import Foundation

// Training, the food log, Health sync and lab results keep a person's own
// records in plugins on the gateway. The owner has them all; a household
// member has those the gateway names for them (`MemberAccess.uses`). For
// anyone else their screens, icons, widgets, reminders and uploads are off.
// What is stored on this device is not touched, and is back when someone
// who has the plugin is signed in.

//
// The records of each person who signs in here are apart (`RecordsPerson`
// in AegisCore): `records` says whose are open. It changes in one place,
// `openRecords`, which hands Training, the food log, Health sync, the
// widgets, the reminders and the Lock Screen over together.

extension AppModel {
    var trainingOffered: Bool { personal(.training) }
    var foodOffered: Bool { personal(.food) }
    /// Health sync and lab results.
    var healthOffered: Bool { personal(.health) }

    private func personal(_ plugin: DataPlugin) -> Bool {
        (demoMode || records != nil) && memberAccess.uses(plugin)
    }

    /// `gateway_info` said who this is: whose records they are follows.
    func learnRecords(_ info: GatewayInfo) {
        var book = PersonalUploads.book(identity: identity)
        let before = book
        book.learn(
            identity: identity, address: settings.endpoint.normalizedBase?.absoluteString ?? "",
            gateway: info.gatewayID, principal: info.principal)
        if book != before { book.save(UserDefaults.standard) }
    }

    /// Opens the records of whoever this identity is, and puts the ones
    /// open before away.
    private func openRecords() {
        var book = PersonalUploads.book(identity: identity)
        let person = book.person(for: identity)
        if let person, person != book.last {
            book.use(identity)
            book.save(UserDefaults.standard)
        }
        if records != person {
            foodLog = nil
            showHealthSync = false
            showLabEntry = false
            trainerModels[false] = nil
            if let training = trainingModels.removeValue(forKey: false) {
                training.retire()
            } else {
                TrainingModel.clearSurfaces()
            }
            #if os(iOS)
            GlanceWriter.shared.leaveTraining()
            #endif
            records = person
        }
        FoodBridge.setPerson(person)
        HealthSync.shared.setPerson(person)
    }

    /// Brings everything outside the window's own views in line with
    /// `memberAccess`: called whenever that may have changed.
    func applyPersonalAccess() {
        if !demoMode { openRecords() }
        showWaitingProgramme()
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
            PersonalUploads.book(identity: identity).person(for: identity) != nil
                && PersonalSync.decide($0, UserDefaults.standard, accessKey: Self.accessKey, identity: identity) == .allowed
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
    /// Every upload says whose records it holds. The gateway refuses them
    /// when the token is someone else's.
    static let header = "X-Conduit-Principal"

    static func book(identity: String, store: KeyValueStore = UserDefaults.standard) -> RecordsBook {
        RecordsBook.load(store, identity: identity, accessKey: AppModel.accessKey)
    }

    /// Whether the records of `person` may go with this address and token.
    static func state(
        _ plugin: DataPlugin, of person: RecordsPerson, settings: AppSettings, token: String?,
        store: KeyValueStore = UserDefaults.standard
    ) -> PersonalSync {
        let identity = AppModel.identityDigest(endpoint: settings.endpoint.normalizedBase, token: token)
        guard identity != IdentityScope.none,
              let signedIn = book(identity: identity, store: store).person(for: identity) else { return .unknown }
        guard signedIn == person else { return .notOffered }
        return PersonalSync.decide(plugin, store, accessKey: AppModel.accessKey, identity: identity)
    }

    static let waiting = "waiting for the gateway to say who is signed in"
}
