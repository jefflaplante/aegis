import Foundation

/// How the app runs: against the owner's own server, or on this iPhone
/// alone with the plugins inside the app. Chosen once (the first-run
/// choice, or Settings), kept in the defaults, and read only at launch:
/// the app is started again in the other mode.
public enum AppMode: String, Sendable, CaseIterable {
    case conduit
    case standalone

    static let key = "aegis.mode"
    /// The sample data (`--standalone-sample` or Settings): standalone, in
    /// a data root of its own.
    static let sampleKey = "aegis.mode.sample"

    /// The mode chosen, or nil before the first-run choice. An app that
    /// already has a server set up (everyone before standalone existed) is
    /// in conduit mode without being asked.
    public static func current(defaults: UserDefaults = .standard, hasServer: Bool) -> AppMode? {
        if let raw = defaults.string(forKey: key), let mode = AppMode(rawValue: raw) { return mode }
        return hasServer ? .conduit : nil
    }

    public static func choose(_ mode: AppMode, defaults: UserDefaults = .standard) {
        defaults.set(mode.rawValue, forKey: key)
    }

    /// Whether standalone shows the sample data instead of the owner's.
    public static func sample(defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: sampleKey) || ProcessInfo.processInfo.arguments.contains("--standalone-sample")
    }

    public static func setSample(_ on: Bool, defaults: UserDefaults = .standard) {
        defaults.set(on, forKey: sampleKey)
    }
}
