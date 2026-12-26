import Foundation

/// What AegisFitness needs from the app around it and cannot reach itself,
/// because the gateway is AegisKit's. AegisKit sets these once at launch,
/// before anything here runs (`HealthSync.start()` and `AppModel`, there).
public enum FitnessHooks {
    /// Whether the app talks to a test gateway (AegisKit's `TestGateway`):
    /// the only case in which made-up health figures may be read.
    nonisolated(unsafe) public static var testGateway: @Sendable () -> Bool = { false }
    /// Aegis Health's sample data: Health sync reads the invented readings
    /// (`HealthFixture`) instead of Apple Health.
    nonisolated(unsafe) public static var sampleHealth = false
}
