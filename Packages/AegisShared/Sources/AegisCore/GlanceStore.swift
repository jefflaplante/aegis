import Foundation

/// The small files the iPhone app leaves for its Home Screen and Lock
/// Screen widgets. A widget runs in a process of its own and cannot open
/// the app's stores, so the app writes what a widget draws from into the
/// container the two share (an App Group) each time it changes.
///
/// The group's name is in each bundle's Info.plist (`AegisAppGroup`),
/// because it hangs off the bundle prefix. Without the key, or without the
/// entitlement that goes with it, there is no directory: the app writes
/// nothing and the widgets say to open the app.
public enum GlanceStore {
    public static let groupKey = "AegisAppGroup"

    /// The URLs a widget opens the app with: `<the app's scheme>://widget/<name>`.
    public static var scheme: String { HostApp.urlScheme }
    public static let host = "widget"

    public static func url(_ name: String) -> URL? { URL(string: "\(scheme)://\(host)/\(name)") }

    /// The name in a widget's URL, nil for any other URL.
    public static func name(in url: URL) -> String? {
        guard url.scheme == scheme, url.host == host else { return nil }
        return url.pathComponents.first { $0 != "/" }
    }

    public static var directory: URL? {
        guard let group = Bundle.main.object(forInfoDictionaryKey: groupKey) as? String, !group.isEmpty else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?
            .appendingPathComponent("Glance", isDirectory: true)
    }

    public static func read<T: Decodable>(_ type: T.Type, name: String, in directory: URL? = GlanceStore.directory) -> T? {
        guard let directory, let data = try? Data(contentsOf: directory.appendingPathComponent(name)) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    /// Writes the value. True when the file is now different from what
    /// was there, which is when the widgets need telling.
    @discardableResult
    public static func write<T: Encodable>(_ value: T, name: String, in directory: URL? = GlanceStore.directory) -> Bool {
        guard let directory else { return false }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(value) else { return false }
        let file = directory.appendingPathComponent(name)
        if (try? Data(contentsOf: file)) == data { return false }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            // Aegis Health keeps its data out of the iPhone's own backups.
            if HostApp.isLocal { leaveOutOfBackups(directory) }
            try data.write(to: file, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    /// Takes a widget's file away: the widget says to open the app.
    public static func remove(_ name: String, in directory: URL? = GlanceStore.directory) {
        guard let directory else { return }
        try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
    }

    /// Marks a folder, with all it will ever hold, as not for iCloud and
    /// computer backups.
    public static func leaveOutOfBackups(_ folder: URL) {
        var folder = folder
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
    }
}
