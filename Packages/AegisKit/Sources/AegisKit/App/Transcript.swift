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
            Perf.count(.publishes, label: .transcript)
            objectWillChange.send()
            rows = newValue
        }
    }

    /// Where the row last streamed into was, so the next piece of text
    /// does not search for it again.
    private var streamedAt = 0

    /// Adds streamed text to the end of row `id`, in place: neither the
    /// rows nor the reply so far are copied. Only the transcript is
    /// published, not the model. Nil when there is no such row; otherwise
    /// the text so far, and whether these were the row's first words.
    func appendStreamed(_ text: String, to id: String) -> (text: String, started: Bool)? {
        if !(streamedAt < rows.count && rows[streamedAt].id == id) {
            guard let index = rows.lastIndex(where: { $0.id == id }) else { return nil }
            streamedAt = index
        }
        let started = rows[streamedAt].text.isEmpty && !text.isEmpty
        Perf.count(.publishes, label: .transcript)
        objectWillChange.send()
        rows[streamedAt].text.append(text)
        return (rows[streamedAt].text, started)
    }
}
