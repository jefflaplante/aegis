import Foundation

/// Which of the two apps this code runs in. Aegis (the assistant's client)
/// keeps its records on a gateway; Aegis Health keeps them in itself and
/// has none. The screens both share take their words and names from here.
///
/// It is read from the Info.plist of the app, its widgets and its watch
/// app alike (project.yml), so no process has to be told.
public enum HostApp {
    /// In place of the Info.plist, for tests.
    nonisolated(unsafe) public static var override: (name: String, isLocal: Bool)?

    /// The app's name as its owner sees it.
    public static var name: String { override?.name ?? declaredName }

    /// Everything is kept in this app: there is no gateway to name.
    public static var isLocal: Bool { override?.isLocal ?? declaredLocal }

    private static let declaredLocal = Bundle.main.object(forInfoDictionaryKey: "AegisLocal") as? Bool ?? false
    private static let declaredName = Bundle.main.object(forInfoDictionaryKey: "AegisLocal") == nil
        ? "Aegis" : (Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Aegis Health")

    /// The scheme of the URLs that open this app. Both apps can be on one
    /// phone, so each has its own.
    public static let urlScheme = Bundle.main.object(forInfoDictionaryKey: "AegisURLScheme") as? String ?? "aegis"

    /// What to say, depending on where the records are.
    public static func words(_ gateway: @autoclosure () -> String, local: @autoclosure () -> String) -> String {
        isLocal ? local() : gateway()
    }

    /// The device in the owner's hand, as it is called: what is kept "on this
    /// iPhone" is kept on this iPad there. The model and not the idiom, which
    /// only the main thread may ask for.
    public static let device: String = {
        #if os(macOS)
        return "Mac"
        #elseif os(watchOS)
        return "Apple Watch"
        #else
        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] {
            return simulated.hasPrefix("iPad") ? "iPad" : "iPhone"
        }
        var system = utsname()
        uname(&system)
        let model = withUnsafeBytes(of: &system.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return model.hasPrefix("iPad") ? "iPad" : "iPhone"
        #endif
    }()

    /// Who else may have written a record: the assistant behind the
    /// gateway, or Aegis Health's coach.
    public static var agent: String { words("the assistant", local: "the coach") }

    /// Whether a record in Apple Health was written by one of the two apps
    /// (or a watch app or widget of theirs), given this app's own bundle
    /// identifier. Their identifiers differ in what follows the prefix:
    /// `<prefix>.ios` and `<prefix>.health`.
    public static func isOurs(source: String, own: String?) -> Bool {
        guard let own else { return false }
        if source == own { return true }
        guard let dot = own.lastIndex(of: ".") else { return false }
        let prefix = own[..<dot]
        return ["ios", "health"].contains { app in
            source == "\(prefix).\(app)" || source.hasPrefix("\(prefix).\(app).")
        }
    }
}
