import AegisCore
import AegisScene
import Foundation

/// The pictures this device has fetched from the gateway, by media id
/// (AppModel+Media): a few dozen in memory, more on disk
/// (`MediaDiskCache`), and the fetches under way, so that views asking for
/// one picture at the same moment share one request.
@MainActor
final class MediaStore {
    typealias Entry = (data: Data, mediaType: String)

    /// A few dozen megabytes at most: the oldest beyond this many are
    /// dropped from memory.
    static let memoryLimit = 40

    private var memory: [String: Entry] = [:]
    private var order: [String] = []
    private var running: [String: Task<Entry, Error>] = [:]
    /// Moves when what is held was dropped: a fetch started before does
    /// not put its answer back.
    private var generation = 0
    /// Files written to disk before this are not used (`refetch`).
    private var notBefore = Date.distantPast
    private let disk: MediaDiskCache?

    init(disk: MediaDiskCache? = MediaDiskCache.shared) {
        self.disk = disk
    }

    /// A picture held in memory.
    func cached(_ id: String) -> Entry? { memory[id] }

    /// The picture `id`: from memory, from `scope`'s folder on disk, or
    /// with `fetch`. While one of those is under way for an id, everyone
    /// else asking for it waits for the same answer.
    func load(_ id: String, scope: String, fetch: @escaping @Sendable () async throws -> Entry) async throws -> Entry {
        if let cached = memory[id] {
            Perf.count(.mediaLoads, label: .memory)
            return cached
        }
        if let task = running[id] {
            Perf.count(.mediaLoads, label: .joined)
            return try await task.value
        }
        let generation = generation
        let disk = disk
        let notBefore = notBefore
        let task = Task { [weak self] () throws -> Entry in
            do {
                let entry = try await Self.obtain(id, scope: scope, disk: disk, notBefore: notBefore, fetch: fetch)
                self?.finished(id, generation: generation, entry: entry)
                return entry
            } catch {
                self?.finished(id, generation: generation, entry: nil)
                throw error
            }
        }
        running[id] = task
        return try await task.value
    }

    /// Another identity: nothing held for the previous one is shown to it,
    /// and what was being fetched is given up.
    func forget() {
        generation += 1
        memory.removeAll()
        order.removeAll()
        running.values.forEach { $0.cancel() }
        running.removeAll()
    }

    /// The display is being refreshed: every picture is fetched from the
    /// gateway again, whatever is in memory or on disk.
    func refetch() {
        generation += 1
        memory.removeAll()
        order.removeAll()
        running.removeAll()
        notBefore = Date()
    }

    private func finished(_ id: String, generation: Int, entry: Entry?) {
        guard generation == self.generation else { return }
        running[id] = nil
        guard let entry else { return }
        if memory.updateValue(entry, forKey: id) == nil { order.append(id) }
        while order.count > Self.memoryLimit {
            memory.removeValue(forKey: order.removeFirst())
        }
    }

    private nonisolated static func obtain(
        _ id: String, scope: String, disk: MediaDiskCache?, notBefore: Date,
        fetch: @Sendable () async throws -> Entry
    ) async throws -> Entry {
        // Only pictures whose bytes say what they are go to disk, so the
        // type is known again when they are read back.
        let reading = Perf.begin(.mediaLoad)
        if let stored = await disk?.read(id, scope: scope, notBefore: notBefore), let kind = ImageKind.sniff(stored) {
            Perf.count(.mediaLoads, label: .disk)
            Perf.end(reading, label: .disk, size: stored.count)
            return (stored, kind.mediaType)
        }
        Perf.end(reading, measured: false)
        let fetching = Perf.begin(.mediaLoad)
        let fetched: Entry
        do {
            fetched = try await fetch()
        } catch {
            Perf.count(.mediaLoads, label: .failed)
            Perf.end(fetching, measured: false)
            throw error
        }
        Perf.count(.mediaLoads, label: .network)
        Perf.end(fetching, label: .network, size: fetched.data.count)
        // The header can be missing or generic; the bytes say what it is.
        let sniffed = ImageKind.sniff(fetched.data)
        if sniffed != nil, let disk {
            let data = fetched.data
            Task.detached(priority: .utility) { await disk.write(data, id: id, scope: scope) }
        }
        let kind = sniffed ?? ImageKind(mediaType: fetched.mediaType)
        return (fetched.data, kind?.mediaType ?? fetched.mediaType)
    }
}
