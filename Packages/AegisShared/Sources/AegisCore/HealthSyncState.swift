import Foundation

/// One upload run, as the Health sync screen lists it. Counts and seconds
/// only: never a reading.
public struct HealthSyncRun: Codable, Equatable, Sendable {
    public var at: Date
    public var records: Int
    /// Seconds bringing the connection up, and seconds uploading.
    public var connectSeconds: Double
    public var uploadSeconds: Double
    /// Whether the app was woken in the background for it.
    public var background: Bool

    public init(at: Date, records: Int, connectSeconds: Double, uploadSeconds: Double, background: Bool) {
        self.at = at
        self.records = records
        self.connectSeconds = connectSeconds
        self.uploadSeconds = uploadSeconds
        self.background = background
    }
}

/// Everything the sync keeps between runs. No reading is in here: only
/// the owner's choices, where each type's next read starts, and when
/// things last happened.
public struct HealthSyncState: Codable, Equatable, Sendable {
    public var enabled = false
    /// The categories the owner switched on (`HealthCategory` names).
    public var categories: Set<String> = []
    public var history: HealthHistory = .month

    /// Categories the server said it does not take: not read until it
    /// says otherwise.
    public var serverOff: Set<String> = []
    /// The id of the store the anchors belong to.
    public var storeID = ""
    public var epochs: [String: Int] = [:]

    /// Per type: where the next read starts. Saved only after the server
    /// acknowledged the upload the read produced.
    public var anchors: [String: Data] = [:]
    /// Per type sent as figures: history is on the server from this moment
    /// on. Moves back as the backfill goes.
    public var backfill: [String: Date] = [:]
    /// Types that could not be read because the phone was locked. Read
    /// again when it is unlocked.
    public var pending: Set<String> = []

    public var lastSeen: [String: Date] = [:]
    public var lastUpload: HealthSyncRun?
    /// The last three runs, newest first.
    public var recent: [HealthSyncRun] = []
    public var lastError: String?

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        categories = try c.decodeIfPresent(Set<String>.self, forKey: .categories) ?? []
        history = try c.decodeIfPresent(HealthHistory.self, forKey: .history) ?? .month
        serverOff = try c.decodeIfPresent(Set<String>.self, forKey: .serverOff) ?? []
        storeID = try c.decodeIfPresent(String.self, forKey: .storeID) ?? ""
        epochs = try c.decodeIfPresent([String: Int].self, forKey: .epochs) ?? [:]
        anchors = try c.decodeIfPresent([String: Data].self, forKey: .anchors) ?? [:]
        backfill = try c.decodeIfPresent([String: Date].self, forKey: .backfill) ?? [:]
        pending = try c.decodeIfPresent(Set<String>.self, forKey: .pending) ?? []
        lastSeen = try c.decodeIfPresent([String: Date].self, forKey: .lastSeen) ?? [:]
        lastUpload = try c.decodeIfPresent(HealthSyncRun.self, forKey: .lastUpload)
        recent = try c.decodeIfPresent([HealthSyncRun].self, forKey: .recent) ?? []
        lastError = try c.decodeIfPresent(String.self, forKey: .lastError)
    }

    /// The categories that are read: switched on here and taken there.
    public var activeCategories: [HealthCategory] {
        guard enabled else { return [] }
        return HealthCategory.allCases.filter { categories.contains($0.rawValue) && !serverOff.contains($0.rawValue) }
    }

    public func isOn(_ category: HealthCategory) -> Bool { categories.contains(category.rawValue) }

    /// Forgets where every read of these types starts, so their history
    /// is sent again.
    public mutating func forget(_ types: [HealthType]) {
        for type in types {
            anchors[type.name] = nil
            backfill[type.name] = nil
            pending.remove(type.name)
            lastSeen[type.name] = nil
        }
    }
}

/// Where the state is kept.
public protocol HealthStateStore: Sendable {
    func load() -> HealthSyncState
    func save(_ state: HealthSyncState) throws
}

/// The state in one file. On the iPhone it stays readable after the first
/// unlock, so a background wake on a locked phone can still read it.
public struct HealthStateFile: HealthStateStore {
    public let url: URL

    /// Where it is in a mode's own folder.
    public static let path = "Aegis/health/state.json"

    public init(url: URL) {
        self.url = url
    }

    /// `Application Support/Aegis/health/state.json`, left out of backups:
    /// an anchor restored on another phone would skip that phone's history.
    public static func standard(for person: RecordsPerson = .original) throws -> HealthStateFile {
        let base = try StoreRoot.support(for: person)
        var dir = base.appendingPathComponent(path, isDirectory: false).deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? dir.setResourceValues(values)
        return HealthStateFile(url: base.appendingPathComponent(path))
    }

    public func load() -> HealthSyncState {
        guard let data = try? Data(contentsOf: url),
              let state = try? JSONDecoder().decode(HealthSyncState.self, from: data) else { return HealthSyncState() }
        return state
    }

    public func save(_ state: HealthSyncState) throws {
        let data = try JSONEncoder().encode(state)
        #if os(iOS) || os(watchOS) || os(tvOS)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: url, options: [.atomic])
        #endif
    }
}

/// The state in memory, for tests and the demo.
public final class HealthStateMemory: HealthStateStore, @unchecked Sendable {
    private let lock = NSLock()
    private var state: HealthSyncState
    public private(set) var saves = 0

    public init(_ state: HealthSyncState = HealthSyncState()) {
        self.state = state
    }

    public func load() -> HealthSyncState { lock.withLock { state } }

    public func save(_ next: HealthSyncState) throws {
        lock.withLock {
            state = next
            saves += 1
        }
    }
}
