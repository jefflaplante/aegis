import Foundation

/// A progress file that was opened from outside the app, until Training
/// has taken it. Both apps put theirs here; the desk shows it, or offers
/// to turn the trainer tools on when they are off.
@MainActor
public final class ProgressInbox: ObservableObject {
    public static let shared = ProgressInbox()

    @Published public internal(set) var file: Result<Data, ProgressFile.Failure>?

    public init() {}

    /// True when the file is one. It is read at once: what the system
    /// lends the app may be gone later.
    @discardableResult
    public func open(_ url: URL) -> Bool {
        guard ProgressMark.isProgress(url) else { return false }
        file = ProgressFile.read(url)
        return true
    }
}
