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
            FoodBridge.shared.makeGateway = { FoodGatewayClient() }
        }
    }
}

extension HealthSync {
    /// Starts Health sync with uploads to the gateway's vitals plugin.
    public func start() {
        FitnessSetup.configure()
        start(uploader: GatewayHealthUploader())
    }
}

extension AppModel: FoodLogPresenter {}
