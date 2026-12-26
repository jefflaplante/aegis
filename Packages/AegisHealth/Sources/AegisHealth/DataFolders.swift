import AegisCore
import Foundation

/// Where the owner's data is, and how a restored set takes its place.
///
/// The data is one folder, `Health`. A restore is prepared in a folder of
/// its own; giving that folder its name (`Health-Incoming`) is the moment
/// it is decided. The next launch, before any store is opened, moves the
/// old folder aside and the new one in. Each step is one rename, and every
/// state between two steps says what is left to do, so being killed at any
/// point leaves one complete set, and the next launch goes on from there.
/// The old set is deleted once the new one has been opened.
struct DataFolders {
    let base: URL

    /// Before each change on disk; a test throws here, as a kill would
    /// stop the app there.
    var beforeStep: () throws -> Void = {}

    init(base: URL) { self.base = base }

    static func standard() -> DataFolders {
        DataFolders(base: (try? FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? FileManager.default.temporaryDirectory)
    }

    var live: URL { folder("Health") }
    var sample: URL { folder("Health-Sample") }
    /// A file being tried. Never used as it is; emptied at launch.
    var checking: URL { folder("Health-Checking") }
    /// Tried, and confirmed by the owner.
    var incoming: URL { folder("Health-Incoming") }
    /// What the restored set replaced.
    var previous: URL { folder("Health-Previous") }
    /// The restored set could not be opened: the next launch goes back.
    private var goBack: URL { folder("Health-Go-Back") }
    private var refused: URL { folder("Health-Refused") }
    /// The coach's conversations: beside the data, so a restore leaves them,
    /// and in no backup file. Made when there is a first one.
    var coach: URL { folder("Health-Coach") }
    var coachSample: URL { folder("Health-Coach-Sample") }
    private var trash: URL { folder("Health-Trash") }

    private func folder(_ name: String) -> URL { base.appendingPathComponent(name, isDirectory: true) }
    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }
    private func rename(_ from: URL, _ to: URL) throws {
        try beforeStep()
        try FileManager.default.moveItem(at: from, to: to)
    }
    /// Gone in one step: deleting a folder takes many, and half a set must
    /// never be found under a name that means a whole one.
    private func remove(_ url: URL) throws {
        guard exists(url) else { return }
        let gone = trash.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        try rename(url, gone)
        try beforeStep()
        try FileManager.default.removeItem(at: gone)
    }

    /// First thing at launch: finishes what a restore began. Every folder
    /// here is kept out of the iPhone's backups, again at each launch.
    func settle() throws {
        if exists(trash) { try? FileManager.default.removeItem(at: trash) }
        try? remove(checking)
        if exists(goBack) {
            if exists(previous) {
                if exists(live) {
                    try remove(refused)
                    try rename(live, refused)
                }
                try rename(previous, live)
            }
            try remove(goBack)
            try? remove(refused)
        }
        if exists(incoming) {
            if exists(live) {
                try remove(previous)
                try rename(live, previous)
            }
            try rename(incoming, live)
        } else if !exists(live), exists(previous) {
            try rename(previous, live)
        }
        leaveOutOfBackups()
    }

    func leaveOutOfBackups() {
        try? FileManager.default.createDirectory(at: live, withIntermediateDirectories: true)
        for url in [live, sample, checking, incoming, previous, refused, trash, coach, coachSample] where exists(url) { GlanceStore.leaveOutOfBackups(url) }
    }

    /// The owner has confirmed the set in `checking`. After this it is what
    /// the next launch opens.
    func commit() throws {
        try remove(incoming)
        GlanceStore.leaveOutOfBackups(checking)
        try rename(checking, incoming)
    }

    /// A restored set was opened and the old one is not yet deleted.
    var isTrying: Bool { exists(previous) }

    /// The stores opened: the old set can go. Or they did not: the next
    /// launch brings the old set back.
    func opened(_ well: Bool) {
        guard isTrying else { return }
        if well {
            try? remove(previous)
        } else {
            try? FileManager.default.createDirectory(at: goBack, withIntermediateDirectories: true)
        }
    }
}
