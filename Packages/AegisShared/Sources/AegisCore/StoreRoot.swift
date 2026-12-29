import Foundation

/// Where the on-device stores (training, food, the health sync's state)
/// keep their files: Application Support, or, in Aegis Health, a folder
/// under it (its sample data another), so that they are kept, saved and
/// restored as one. Set once at launch,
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

    /// The same for one person's stores: right here for the owner whose
    /// records this device has always kept, else a folder of their own.
    public static func support(for person: RecordsPerson) throws -> URL {
        let base = try support()
        guard !person.isOriginal else { return base }
        let folder = base.appendingPathComponent(RecordsPerson.folder, isDirectory: true)
            .appendingPathComponent(person.id, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }
}
