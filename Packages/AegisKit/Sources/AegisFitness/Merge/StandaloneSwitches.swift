import AegisCore
import Foundation

/// Standalone's Apple Health switches as a merge sees them. What is off is
/// not read into the copy on this iPhone, so it is not merged into it
/// either. Readings that are there already stay.
public enum StandaloneSwitches {
    /// fuel's name for the amounts other apps wrote to Apple Health.
    static let otherApps = "other_apps"

    /// What is off, by the names the plugin keeps it under. `food` is the
    /// switch "Write what I eat to Apple Health", which also reads other
    /// apps' vitamins and minerals, and body weight (`FoodHealthKit.refresh`).
    /// Lab results have no switch, and typed weights need none.
    static func closed(_ plugin: MergePlugin, state: HealthSyncState, food: Bool) -> [String] {
        let off = HealthCategory.allCases.filter { !state.enabled || !state.isOn($0) }
        switch plugin {
        case .vitals: return off.map(\.rawValue)
        case .fuel: return food ? [] : (off.contains(.body) ? [HealthCategory.body.rawValue] : []) + [otherApps]
        case .reps: return []
        }
    }

    /// The same as they are now, whichever mode the app is in. A copy that
    /// never read Apple Health has all of them off.
    public static func closed(_ plugin: MergePlugin) -> [String] {
        let state = (try? StandaloneFiles.root()).map { HealthStateFile(url: $0.appendingPathComponent(HealthStateFile.path)).load() }
        return closed(plugin, state: state ?? HealthSyncState(), food: FoodHealthLink.isOn)
    }
}
