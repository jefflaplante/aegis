import AegisTraining
import Foundation

/// The one client a trainer's conversation is about. It is all that such a
/// conversation gets from the app: a folder that is that client's, their
/// training as it is now, and a place for a day the trainer accepted. It
/// knows nothing of the owner or of another client.
@MainActor
final class CoachClient {
    let id: String
    /// The conversations, and the copy of their training the coach reads.
    let folder: URL
    private let desk: TrainerModel

    init(_ id: String, desk: TrainerModel) {
        (self.id, self.desk) = (id, desk)
        folder = desk.store.coachFolder(of: id)
    }

    var talks: URL { folder.appendingPathComponent("Talks", isDirectory: true) }

    /// Nil: deleted.
    var name: String? { desk.client(id)?.title }
    var firstName: String { name?.split(separator: " ").first.map(String.init) ?? "the client" }

    /// What the coach reads, and the name that is kept back.
    func training() -> Data? { desk.coaching(id) }

    /// A day of the program, as the trainer accepted it.
    @discardableResult
    func take(_ program: String) -> Bool { desk.take(Data(program.utf8), for: id) }
}
