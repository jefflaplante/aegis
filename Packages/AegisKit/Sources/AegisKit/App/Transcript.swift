import AegisScene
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
            // Rows put in whole (history merged while a reply streams)
            // can carry more of the reply than has streamed here.
            if let id = live.id, let row = rows.last(where: { $0.id == id }), row.streaming,
               row.text.utf8.count != live.text.utf8.count {
                live.show(row.text, of: id)
            }
        }
    }

    /// How many rows the conversation column last put on screen, set by
    /// the column once the system has taken its rows: a test's way to see
    /// that a change here reached the view. Nothing is drawn from it.
    var rowsShown = 0

    /// Where the row last streamed into was, so the next piece of text
    /// does not search for it again.
    private var streamedAt = 0

    /// The reply streaming in, for the one row that shows it.
    let live = LiveText()

    /// Adds streamed text to the end of row `id`, in place: neither the
    /// rows nor the reply so far are copied. Neither the model nor the
    /// transcript is published: the rows are the same rows, and only the
    /// row the text belongs to is told (`live`). Nil when there is no such
    /// row; otherwise the text so far, and whether these were the row's
    /// first words.
    func appendStreamed(_ text: String, to id: String) -> (text: String, started: Bool)? {
        if !(streamedAt < rows.count && rows[streamedAt].id == id) {
            guard let index = rows.lastIndex(where: { $0.id == id }) else { return nil }
            streamedAt = index
        }
        let started = rows[streamedAt].text.isEmpty && !text.isEmpty
        // A row that is not marked streaming watches nothing (`LiveText`
        // is for the row a reply streams into): text that still arrives
        // for it would be in the transcript and not on screen until
        // something else had the rows drawn again. Such a row is rare (its
        // stream was taken for ended), so the rows are published for it.
        if !rows[streamedAt].streaming, !text.isEmpty {
            onRowsChange?()
            objectWillChange.send()
        }
        rows[streamedAt].text.append(text)
        Perf.count(.publishes, label: .transcript)
        live.show(rows[streamedAt].text, of: id)
        return (rows[streamedAt].text, started)
    }
}

/// The text of the reply streaming into a transcript, published by itself.
///
/// A flush of streamed text changes one row. Published by the transcript,
/// it had the whole conversation gone over each time (every row is
/// compared, and the system walks all of them to find what moved), and
/// with a long conversation that took longer than the interval between
/// flushes. Here the one row that shows the reply watches this, and the
/// rows above it are not looked at.
@MainActor
final class LiveText: ObservableObject {
    /// The row streamed into last.
    private(set) var id: String?
    private(set) var text = ""

    nonisolated init() {}

    /// Watched by rows nothing streams into: it never changes.
    static let idle = LiveText()

    func show(_ text: String, of id: String) {
        objectWillChange.send()
        self.id = id
        self.text = text
    }

    /// `item` as its row shows it: with what has streamed so far while it
    /// is the row streamed into, and as it is otherwise (a reply that ended
    /// has its text from the gateway).
    func shown(_ item: ChatItem) -> ChatItem {
        guard item.streaming, item.id == id else { return item }
        var copy = item
        copy.text = text
        return copy
    }
}
