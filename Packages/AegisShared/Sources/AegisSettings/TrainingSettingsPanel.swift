import AegisCore
import AegisFitness
import AegisScene
import AegisTraining
import SwiftUI

/// Settings > Training, in both apps: the unit new sets are entered in and the rest that
/// follows a set when neither the routine nor the exercise says. Kept in
/// the training store and applied at once: not part of what Save stores.
public struct TrainingSettingsPanel: View {
    @ObservedObject var training: TrainingModel
    #if os(iOS)
    /// Kept on this iPhone (HeartRateSource), read when a session starts.
    @AppStorage(HeartRateSource.defaultsKey) private var heartSource = HeartRateSource.watch.rawValue
    #endif

    public init(training: TrainingModel) { self.training = training }

    public var body: some View {
        HUDPanel(title: "Training") {
            HUDLabel(text: "Units")
            HUDSegments(
                options: [(value: WeightUnit.lb, label: "Pounds (lb)"), (value: WeightUnit.kg, label: "Kilograms (kg)")],
                selection: Binding(
                    get: { training.settings.units },
                    set: { unit in
                        var settings = training.settings
                        settings.units = unit
                        training.save(settings)
                    }))
            HUDLabel(text: "Default rest")
            HStack(spacing: 10) {
                HUDButton(title: "-15 s", tint: Theme.dim) { setRest(training.settings.defaultRestS - 15) }
                Text(Fmt.clock(training.settings.defaultRestS))
                    .font(Theme.display(24)).foregroundStyle(Theme.text).monospacedDigit()
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel("Default rest, \(training.settings.defaultRestS) seconds")
                HUDButton(title: "+15 s", tint: Theme.dim) { setRest(training.settings.defaultRestS + 15) }
            }
            Text("New exercises start in these units; a set already logged keeps the unit it was entered in. The rest applies where neither the routine nor the exercise names one."
                + (HostApp.isLocal ? "" : " Both apply at once and are not part of what Save stores."))
                .font(Theme.body(11)).foregroundStyle(Theme.dim)
                .fixedSize(horizontal: false, vertical: true)
            #if os(iOS)
            HUDLabel(text: "Heart rate from")
            if HeartRateSource.hasChoice {
                HUDSegments(
                    options: HeartRateSource.allCases.map { (value: $0, label: $0.label) },
                    selection: Binding(
                        get: { HeartRateSource(rawValue: heartSource) ?? .watch },
                        set: { heartSource = $0.rawValue }))
            }
            Text(heartSourceLine)
                .font(Theme.body(11)).foregroundStyle(Theme.dim)
                .fixedSize(horizontal: false, vertical: true)
            #endif
            if training.canSync, !training.syncInApp {
                HUDSwitch(
                    title: "Sync with the reps plugin on your gateway",
                    isOn: Binding(
                        get: { training.settings.syncEnabled },
                        set: { enabled in
                            var settings = training.settings
                            settings.syncEnabled = enabled
                            training.save(settings)
                        }))
                Text(syncLine)
                    .font(Theme.body(11)).foregroundStyle(training.syncStatus.problem == nil ? Theme.dim : Theme.warn)
                    .fixedSize(horizontal: false, vertical: true)
                if training.settings.syncEnabled {
                    HUDButton(title: training.isSyncing ? "Syncing" : "Sync now", tint: Theme.dim) {
                        training.requestSync(byHand: true)
                    }
                    .disabled(training.isSyncing)
                }
            }
        }
    }

    /// Where the sync stands, from the store: nothing is called synced
    /// that the server has not acknowledged.
    private var syncLine: String {
        let status = training.syncStatus
        guard status.enabled else { return "Off: sessions stay on this \(HostApp.device). Logging works the same either way." }
        var parts: [String] = []
        if let last = status.lastSyncedAt {
            parts.append("Last synced \(last.formatted(date: .abbreviated, time: .shortened)).")
        } else {
            parts.append("Not synced yet.")
        }
        parts.append("\(status.pending) waiting, \(status.refused.count) refused.")
        if !status.conflicts.isEmpty { parts.append("\(status.conflicts.count) changed in two places: choose in Training.") }
        if let problem = status.problem { parts.append(problem) }
        return parts.joined(separator: " ")
    }

    #if os(iOS)
    private var heartSourceLine: String {
        guard HeartRateSource.hasChoice else {
            return "AirPods with a heart rate sensor, while they are in. An Apple Watch is paired with an iPhone and cannot be used from an iPad. Needs iPadOS 26."
        }
        switch HeartRateSource(rawValue: heartSource) ?? .watch {
        case .watch:
            return "A session opens \(HostApp.name) on your watch, which measures heart rate. With no watch answering in ten seconds, this iPhone runs the workout and AirPods with a heart rate sensor measure it."
        case .phone:
            return "This iPhone runs the workout from the start and the watch is not asked: AirPods with a heart rate sensor measure it while they are in. Needs iOS 26."
        }
    }
    #endif

    private func setRest(_ seconds: Int) {
        var settings = training.settings
        settings.defaultRestS = min(600, max(15, seconds))
        training.save(settings)
    }
}
