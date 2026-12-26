import AegisFitness
import Foundation
import SwiftUI

/// What the app does first. Until its owner has chosen how to begin, no
/// store is opened and Apple Health is not touched; from then on they are
/// opened before anything else, because the system may have started the app
/// in the background for a change in Apple Health, and delivers that only
/// to observers already in place.
@MainActor
public final class HealthLaunch: ObservableObject {
    public static let shared = HealthLaunch()
    static let begunKey = "aegis.health.begun"

    @Published private(set) var home: HealthHome?

    public func start(defaults: UserDefaults = .standard) {
        if SampleData.isOn(defaults: defaults) || defaults.bool(forKey: Self.begunKey) { open(defaults) }
    }

    /// The welcome's choice.
    func begin(sample: Bool, defaults: UserDefaults = .standard) {
        SampleData.set(sample, defaults: defaults)
        defaults.set(true, forKey: Self.begunKey)
        open(defaults)
    }

    private func open(_ defaults: UserDefaults) {
        guard home == nil else { return }
        let made = HealthHome.launch(sample: SampleData.isOn(defaults: defaults))
        made.startHealth()
        home = made
    }
}

/// The window's root.
public struct AegisHealthRoot: View {
    @ObservedObject private var launch = HealthLaunch.shared

    public init() {}

    public var body: some View {
        if let home = launch.home {
            HealthRoot(home: home)
        } else {
            WelcomeView { launch.begin(sample: $0) }
        }
    }
}
