@_exported import AegisFitness
@_exported import AegisSettings
import AegisCore
import Foundation

// AegisFitness holds the fitness side of the app without the gateway; the
// pieces that reach the gateway are here and are handed to it once, first
// thing at launch.

enum FitnessSetup {
    /// Idempotent. Called by `HealthSync.start()` (the iPhone app's first
    /// call) and by `AppModel` (the Mac's first use of the food log).
    @MainActor
    static func configure() {
        FitnessHooks.testGateway = { TestGateway.current != nil }
        if FoodBridge.shared.makeGateway == nil {
            FoodBridge.shared.makeGateway = { FoodGatewayClient(person: $0) }
        }
    }
}

extension HealthSync {
    /// Starts Health sync with uploads to the gateway's vitals plugin.
    public func start() {
        FitnessSetup.configure()
        // As saved: Health may have started the app in the background.
        let settings = SettingsStore.shared.load()
        let identity = AppModel.identityDigest(
            endpoint: settings.endpoint.normalizedBase, token: Keychain.read(.gatewayToken))
        start(for: PersonalUploads.book(identity: identity).person(for: identity)) { GatewayHealthUploader(person: $0) }
    }
}

extension AppModel: FoodLogPresenter {}
