import AegisCore
import Foundation

/// Pictures fetched from the gateway, kept in the Caches folder so a
/// launch does not fetch again what the last run already had. A media id
/// names its bytes (it is a hash of them), so a file never goes stale.
///
/// One folder per identity (AppModel+Identity): another gateway or token
/// reads only its own. The whole cache is held under a size; past it the
/// files used longest ago go (`DiskCacheBudget`). The system may empty the
/// Caches folder at any time, which only means fetching again.
actor MediaDiskCache {
    /// The app's cache, or nil where there is no Caches folder.
    static let shared: MediaDiskCache? = {
        guard let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        // Outside an app sandbox the Caches folder is shared by every app.
        let folder = caches.appendingPathComponent(Bundle.main.bundleIdentifier ?? "aegis", isDirectory: true)
        return MediaDiskCache(root: folder.appendingPathComponent("media", isDirectory: true))
    }()

    static let defaultCap = 256 << 20

    private let root: URL
    private let cap: Int
    /// The bytes held, once they have been counted.
    private var total: Int?

    init(root: URL, capBytes: Int = MediaDiskCache.defaultCap) {
        self.root = root
        self.cap = capBytes
    }

    /// The stored bytes of `id`, if this identity has them. A file written
    /// before `notBefore` does not count (the display was refreshed since:
    /// the picture is fetched again and written over it).
    func read(_ id: String, scope: String, notBefore: Date = .distantPast) -> Data? {
        guard let url = fileURL(id, scope: scope),
              let written = (try? url.resourceValues(forKeys: [.creationDateKey]))?.creationDate,
              written >= notBefore,
              let data = try? Data(contentsOf: url) else { return nil }
        // Used now: among the last to go.
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
        return data
    }

    func write(_ data: Data, id: String, scope: String) {
        guard let url = fileURL(id, scope: scope), data.count <= cap else { return }
        let files = FileManager.default
        var held = total ?? listed().reduce(0) { $0 + $1.bytes }
        let before = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        do {
            try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        } catch {
            total = nil
            return
        }
        // Writing over a file can keep its dates: say when this one is from.
        let now = Date()
        try? files.setAttributes([.creationDate: now, .modificationDate: now], ofItemAtPath: url.path)
        held += data.count - before
        total = held
        guard held > cap else { return }
        let all = listed()
        for name in DiskCacheBudget.evictions(all, cap: cap) {
            try? files.removeItem(at: root.appendingPathComponent(name))
        }
        total = listed().reduce(0) { $0 + $1.bytes }
    }

    /// The bytes held now, counted from the folder.
    func size() -> Int {
        listed().reduce(0) { $0 + $1.bytes }
    }

    /// Where `id` is kept for `scope`. Nil unless both have the shape
    /// expected: they become a file name and a folder name.
    private func fileURL(_ id: String, scope: String) -> URL? {
        guard MediaID.isValid(id), Self.isFolderName(scope) else { return nil }
        return root.appendingPathComponent(scope, isDirectory: true).appendingPathComponent(id, isDirectory: false)
    }

    /// An identity as a folder name: letters and digits only (it is a hex
    /// digest, or `none`).
    static func isFolderName(_ scope: String) -> Bool {
        !scope.isEmpty && scope.utf8.count <= 64 && scope.utf8.allSatisfy {
            ($0 >= 48 && $0 <= 57) || ($0 >= 65 && $0 <= 90) || ($0 >= 97 && $0 <= 122)
        }
    }

    /// Every cached file, named by its path under the cache's folder.
    private func listed() -> [DiskCacheBudget.File] {
        let files = FileManager.default
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        guard let scopes = try? files.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return [] }
        var found: [DiskCacheBudget.File] = []
        for scope in scopes {
            guard let entries = try? files.contentsOfDirectory(at: scope, includingPropertiesForKeys: keys) else { continue }
            for entry in entries {
                guard let values = try? entry.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
                found.append(DiskCacheBudget.File(
                    name: scope.lastPathComponent + "/" + entry.lastPathComponent,
                    bytes: values.fileSize ?? 0,
                    lastUsed: values.contentModificationDate ?? .distantPast))
            }
        }
        return found
    }
}
