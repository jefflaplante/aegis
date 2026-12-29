import Foundation

/// Which of a conversation's rows are built: the newest ones, up to so many
/// rows and so much text, and more each time earlier ones are asked for.
///
/// The conversation was a lazy stack, which builds the rows near what is in
/// view. The Mac froze in it again and again (docs/performance.md): the
/// stack went on placing its rows inside one turn of the run loop and never
/// came back. Rows that are all built leave nothing to decide, and this
/// keeps them few enough to be cheap.
struct TranscriptWindow: Equatable {
    /// How much is shown at first: rows, and the UTF-8 bytes of their text
    /// (a few long answers are as much to lay out as many short ones). Each
    /// row costs a little for every piece of a reply streaming in below it.
    static let rows = 24
    static let text = 32_000
    /// What one "Earlier messages" adds.
    static let pageRows = 40
    static let pageText = 48_000
    /// How far past that the rows may grow before the oldest leave. Not
    /// nothing: the oldest row would leave each time a new one comes.
    static let spareRows = 12
    static let spareText = 16_000
    /// Rows shown, or added, however long they are.
    static let fewest = 6

    /// The oldest row shown; nil before the conversation has been seen.
    private(set) var first: ChatItem.ID?
    /// What may be shown now: more than at first once earlier rows were
    /// asked for.
    private(set) var rowLimit = TranscriptWindow.rows
    private(set) var textLimit = TranscriptWindow.text

    /// Where the rows shown begin in `items`. Asked again after `keep`, the
    /// answer is the same.
    func start(in items: [ChatItem]) -> Int {
        let usual = Self.back(from: items.count, in: items, rows: rowLimit, text: textLimit)
        guard let first, let index = items.firstIndex(where: { $0.id == first }), index < usual,
              Self.back(
                from: items.count, in: items, rows: rowLimit + Self.spareRows,
                text: textLimit + Self.spareText) <= index
        else { return usual }
        return index
    }

    /// The rows shown begin at this one from now on.
    mutating func keep(_ id: ChatItem.ID?) { first = id }

    /// Earlier rows are wanted above the ones shown.
    mutating func showEarlier(in items: [ChatItem]) {
        let start = Self.back(
            from: start(in: items), in: items, rows: Self.pageRows, text: Self.pageText)
        rowLimit = max(Self.rows, items.count - start)
        textLimit = max(Self.text, items[start...].reduce(0) { $0 + $1.text.utf8.count })
        first = start < items.count ? items[start].id : nil
    }

    /// At the newest message again: as much as at first.
    mutating func reset() {
        rowLimit = Self.rows
        textLimit = Self.text
    }

    /// The row reached going back from `end` over `rows` rows and `text`
    /// bytes at most, and over `fewest` rows in any case.
    private static func back(from end: Int, in items: [ChatItem], rows: Int, text: Int) -> Int {
        var start = end, bytes = 0
        while start > 0, end - start < rows {
            bytes += items[start - 1].text.utf8.count
            if bytes > text, end - start >= fewest { break }
            start -= 1
        }
        return start
    }
}
