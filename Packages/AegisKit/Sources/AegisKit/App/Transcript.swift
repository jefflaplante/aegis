import Foundation

/// One thread's conversation rows, published apart from `AppModel` the way
/// `EntityHub` is for devices: a reply streams into it many times a second,
/// and only the chat column watches it. Every other change to the rows (a
/// message sent, a turn ending, history merged) is also announced to the
/// model through `onRowsChange`, so whatever follows the conversation from
/// there (the avatar, the menu bar) hears of it as it did before.
///
/// A `Conversation` holds its transcript by reference: a copy of the thread
/// is the same thread, and shares it.
@MainActor
final class Transcript: ObservableObject {
    private var rows: [ChatItem] = []
    /// Called before the rows change. Set by the model that keeps the
    /// thread.
    var onRowsChange: (() -> Void)?

    nonisolated init() {}

    var items: [ChatItem] {
        get { rows }
        set {
            onRowsChange?()
            objectWillChange.send()
            rows = newValue
        }
    }
}
