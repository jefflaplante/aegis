import AegisBackup
import AegisCore
import AegisDesign
import AegisFitness
import AegisTraining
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
    /// The data folder could not be settled after a restore. Nothing is
    /// opened then: opening would make an empty store beside the owner's.
    @Published private(set) var problem: String?
    let folders = DataFolders.standard()
    /// A programme that was opened before there was a store to add it to.
    private var waiting: Result<SharedProgramme, SharedProgramme.Failure>?

    /// A programme someone sent, opened from Messages or Files. True when
    /// the file is one. It waits until the owner has begun.
    func openProgramme(_ url: URL) -> Bool {
        guard SharedProgramme.isProgramme(url) else { return false }
        waiting = SharedProgramme.read(url)
        return showWaiting()
    }

    /// True when there was one and it is in Training now.
    @discardableResult
    func showWaiting() -> Bool {
        guard let waiting, let home, !home.restarting else { return false }
        self.waiting = nil
        home.trainingModel().receive(waiting)
        return true
    }

    public func start(defaults: UserDefaults = .standard) {
        guard settle() else { return }
        if SampleData.isOn(defaults: defaults) || defaults.bool(forKey: Self.begunKey) { open(defaults) }
    }

    private func settle() -> Bool {
        do {
            try folders.settle()
            return true
        } catch {
            problem = "Your data could not be put in place, and is not lost. Restart the \(HostApp.device) and open the app again. (\(error.localizedDescription))"
            return false
        }
    }

    /// The welcome's other way to begin: a file was tried and chosen. No
    /// store is open yet, so it is put in place at once.
    func beginRestored() {
        guard settle() else { return }
        begin(sample: false)
    }

    /// The welcome's choice.
    func begin(sample: Bool, defaults: UserDefaults = .standard) {
        SampleData.set(sample, defaults: defaults)
        defaults.set(true, forKey: Self.begunKey)
        open(defaults)
    }

    private func open(_ defaults: UserDefaults) {
        guard home == nil else { return }
        BackupReminder(defaults: defaults).begin()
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
        content.followsTextSize()
    }

    @ViewBuilder private var content: some View {
        if let home = launch.home {
            HealthRoot(home: home)
        } else if let problem = launch.problem {
            Text(problem).padding(24)
        } else {
            WelcomeView(
                backup: HealthBackup(folders: launch.folders, stores: HealthHome.stores),
                begin: { launch.begin(sample: $0) }, restored: { launch.beginRestored() })
                .onOpenURL { url in _ = launch.openProgramme(url) || ProgressInbox.shared.open(url) }
        }
    }
}
