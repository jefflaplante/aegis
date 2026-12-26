import Foundation

/// Keeping a folder of cached files under a size: which files go when it
/// has grown past its cap. The files themselves are the caller's
/// (AegisKit's `MediaDiskCache`); this only decides.
public enum DiskCacheBudget {
    /// A cached file: where it is (any name the caller can find it by), its
    /// size and when it was last used.
    public struct File: Equatable, Sendable {
        public var name: String
        public var bytes: Int
        public var lastUsed: Date

        public init(name: String, bytes: Int, lastUsed: Date) {
            self.name = name
            self.bytes = bytes
            self.lastUsed = lastUsed
        }
    }

    /// The part of the cap that is left after an eviction, so the next few
    /// writes do not each start another one.
    public static let keptShare = 0.8

    /// The files to delete, least recently used first, when `files` hold
    /// more than `cap` bytes: enough of them to come down to `keptShare`
    /// of the cap. Nothing while the cap holds. Files used at the same
    /// moment go in name order, so the answer does not depend on the order
    /// the folder was listed in.
    public static func evictions(_ files: [File], cap: Int) -> [String] {
        var total = files.reduce(0) { $0 + max(0, $1.bytes) }
        guard total > max(0, cap) else { return [] }
        let target = Int(Double(max(0, cap)) * keptShare)
        var gone: [String] = []
        for file in files.sorted(by: { ($0.lastUsed, $0.name) < ($1.lastUsed, $1.name) }) {
            guard total > target else { break }
            total -= max(0, file.bytes)
            gone.append(file.name)
        }
        return gone
    }
}
