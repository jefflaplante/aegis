import Foundation

/// How far one plugin's part of a merge is.
public enum MergePartState: String, Codable, Sendable {
    case waiting, copying, planned, failed, applying
    /// The apply or undo was sent and no answer says how it ended.
    case unknown
    case applied, undoing, undone
}

/// The last merge as this iPhone knows it, for an app that was closed in
/// the middle. What a store says of it (its receipts) goes before this.
public struct MergeRecord: Codable, Equatable, Sendable {
    public struct Part: Codable, Equatable, Sendable {
        public var state: MergePartState = .waiting
        public var choices = MergeChoices()
        /// The source's digest when it was applied: the same later means
        /// nothing was written there since.
        public var digest: String?
        public var peer: String?
        public var peerState: String?
        /// The name of the merge or undo that was sent and has no answer.
        public var attempt: String?
        /// It was an undo.
        public var undoing = false
        /// What only the source still holds after the merge: records by
        /// kind, Health readings that differ, and readings of categories
        /// that are off at the destination.
        public var left: [String: Int] = [:]
        public var differing = 0
        public var omitted = 0
        /// Those categories. Nil in notes from before they were kept.
        public var omittedIn: [String]?

        public init() {}
    }

    public var id: String
    public var from: MergeSide
    public var startedAt: Date
    public var parts: [String: Part] = [:]

    public func part(_ plugin: MergePlugin) -> Part { parts[plugin.rawValue] ?? Part() }

    /// Something was written, or may have been.
    public var touched: Bool {
        parts.values.contains { [.applying, .unknown, .applied, .undoing].contains($0.state) }
    }
}

public struct MergeNotes: Codable, Equatable, Sendable {
    public var last: MergeRecord?
    /// The modes whose store a merge wrote while the app was in the other
    /// one: each reads Apple Health and its stores again when it starts.
    public var reread: Set<MergeSide> = []

    public init() {}
}

/// The notes in one file, outside both modes' own folders.
public struct MergeNotesFile: Sendable {
    public let url: URL?

    public init(url: URL?) { self.url = url }

    public static func standard() -> MergeNotesFile {
        MergeNotesFile(url: (try? StandaloneFiles.support())?.appendingPathComponent("Aegis/merge/state.json"))
    }

    public func load() -> MergeNotes {
        guard let url, let data = try? Data(contentsOf: url),
              let notes = try? JSONDecoder().decode(MergeNotes.self, from: data) else { return MergeNotes() }
        return notes
    }

    /// Throws when it cannot be written: a merge that could not be found
    /// again after a crash is not started.
    public func save(_ notes: MergeNotes) throws {
        guard let url else { throw CocoaError(.fileNoSuchFile) }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        #if os(iOS)
        try JSONEncoder().encode(notes).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try JSONEncoder().encode(notes).write(to: url, options: .atomic)
        #endif
    }

    /// Whether a merge wrote this mode's store while the app was in the
    /// other one. Asked once: the answer is forgotten.
    public func takeReread(_ side: MergeSide) -> Bool {
        var notes = load()
        guard notes.reread.remove(side) != nil else { return false }
        try? save(notes)
        return true
    }
}
