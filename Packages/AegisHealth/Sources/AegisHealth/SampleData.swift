import AegisFitness
import Foundation

/// Whether the app shows invented data, kept in a folder of its own,
/// instead of the owner's. Read only at launch.
public enum SampleData {
    static let key = "aegis.sample"

    public static func isOn(defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: key) || ProcessInfo.processInfo.arguments.contains("--sample-data")
    }

    public static func set(_ on: Bool, defaults: UserDefaults = .standard) {
        defaults.set(on, forKey: key)
    }
}
