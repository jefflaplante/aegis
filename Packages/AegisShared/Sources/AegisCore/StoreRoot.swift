import Foundation

/// Where the on-device stores (training, food, the health sync's state)
/// keep their files: Application Support, or, in standalone mode and in
/// its sample data, a folder of their own under it, so that a mode never
/// moves the files or the sync positions of another. Set once at launch,
/// before any store is opened.
public enum StoreRoot {
    nonisolated(unsafe) public static var override: URL?

    /// The folder the stores' own folders go in.
    public static func support() throws -> URL {
        if let override {
            try FileManager.default.createDirectory(at: override, withIntermediateDirectories: true)
            return override
        }
        return try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
    }
}
