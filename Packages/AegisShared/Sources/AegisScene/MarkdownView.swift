import AegisCore
import SwiftUI

/// Markdown typeset in the Aegis style. Block structure comes from
/// `Markdown.blocks`; bold, italic, code and links inside a block are
/// applied by the system's inline Markdown reader. Images are never
/// loaded, and only http and https links can be opened.
public struct MarkdownView: View {
    let text: String
    /// Body text size before the user's text-size setting.
    var size: CGFloat = 13
    var color: Color = Theme.text
    /// Appended to the last paragraph (the streaming caret in chat).
    var trailing: String = ""

    public init(text: String, size: CGFloat = 13, color: Color = Theme.text, trailing: String = "") {
        self.text = text
        self.size = size
        self.color = color
        self.trailing = trailing
    }

    public var body: some View {
        let _ = HangTrail.shared.drawn("MarkdownView")
        let parsing = Perf.begin(.markdownBlocks)
        let blocks = Markdown.blocks(text)
        let _ = Perf.end(parsing, size: text.utf8.count, count: blocks.count)
        VStack(alignment: .leading, spacing: 10) {
            if blocks.isEmpty, !trailing.isEmpty {
                Text(trailing).font(Theme.body(size)).foregroundStyle(Theme.accent)
            }
            ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                view(for: block, isLast: index == blocks.count - 1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .tint(Theme.accent)
        .environment(\.openURL, OpenURLAction { url in
            let scheme = url.scheme?.lowercased()
            return scheme == "https" || scheme == "http" ? .systemAction : .discarded
        })
    }

    /// Inline Markdown as attributed text. Falls back to the raw string,
    /// so text the reader cannot parse is still shown.
    ///
    /// Kept by its source string (nothing else decides the result: fonts
    /// and colours are applied to the text afterwards), so a reply that is
    /// streaming in reads only the block that is growing and not every
    /// block above it on each update. `keep: false` for that growing
    /// block: each of its lengths is seen once and would only push
    /// finished text out.
    static func inline(_ string: String, keep: Bool = true) -> AttributedString {
        guard keep else { return parseInline(string, growing: true) }
        let key = string as NSString
        if let kept = inlineCache.object(forKey: key) { return kept.text }
        let text = parseInline(string)
        inlineCache.setObject(InlineText(text), forKey: key, cost: string.utf8.count)
        return text
    }

    static func parseInline(_ string: String, growing: Bool = false) -> AttributedString {
        let parsing = Perf.begin(.markdownInline)
        defer { Perf.end(parsing, label: growing ? .growing : .settled, size: string.utf8.count) }
        let options = AttributedString.MarkdownParsingOptions(
            interpretedSyntax: .inlineOnlyPreservingWhitespace,
            failurePolicy: .returnPartiallyParsedIfPossible)
        return (try? AttributedString(markdown: string, options: options)) ?? AttributedString(string)
    }

    private final class InlineText {
        let text: AttributedString
        init(_ text: AttributedString) { self.text = text }
    }

    /// Bounded both ways: a transcript is a few hundred rows of a few
    /// blocks each, and the cost is the source's size in bytes.
    private static let inlineCache: NSCache<NSString, InlineText> = {
        let cache = NSCache<NSString, InlineText>()
        cache.countLimit = 4096
        cache.totalCostLimit = 4 << 20
        return cache
    }()

    private func prose(_ string: String, caret: Bool = false) -> Text {
        // The block that carries the caret is the one still growing.
        let base = Text(Self.inline(string, keep: !(caret && !trailing.isEmpty)))
        return caret && !trailing.isEmpty ? base + Text(trailing).foregroundColor(Theme.accent) : base
    }

    @ViewBuilder
    private func view(for block: MarkdownBlock, isLast: Bool) -> some View {
        switch block {
        case .heading(let level, let text):
            let points: CGFloat = level == 1 ? size + 7 : (level == 2 ? size + 4 : (level == 3 ? size + 2 : size))
            prose(text, caret: isLast)
                .font(Theme.heading(points))
                .foregroundStyle(level <= 2 ? Theme.accent : color)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, level <= 2 ? 4 : 0)
                .textSelection(.enabled)
                .accessibilityAddTraits(.isHeader)

        case .paragraph(let text):
            prose(text, caret: isLast)
                .font(Theme.body(size))
                .foregroundStyle(color.opacity(0.94))
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)

        case .list(let items):
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(items.enumerated()), id: \.offset) { offset, item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(item.marker)
                            .font(Theme.mono(size - 1))
                            .foregroundStyle(Theme.accent)
                            .frame(minWidth: Theme.scaled(16), alignment: .trailing)
                        prose(item.text, caret: isLast && offset == items.count - 1)
                            .font(Theme.body(size))
                            .foregroundStyle(color.opacity(0.94))
                            .lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled)
                    }
                    .padding(.leading, CGFloat(item.level) * Theme.scaled(16))
                }
            }

        case .code(let language, let text):
            VStack(alignment: .leading, spacing: 6) {
                if let language { HUDLabel(text: language, color: Theme.faint, size: 9) }
                // Lines as written while they fit; a line too long for
                // the block (one-line JSON, a long command) wraps, so
                // nothing is cut off at the edge or hidden behind a
                // sideways scroll with no sign of it.
                let code = Text(text.isEmpty ? " " : text)
                    .font(Theme.mono(size - 1))
                    .foregroundStyle(color.opacity(0.9))
                    .textSelection(.enabled)
                ViewThatFits(in: .horizontal) {
                    code.fixedSize(horizontal: true, vertical: true)
                    code.fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(ChamferedRect(cut: 6).fill(Theme.void.opacity(0.6)))
            .overlay(ChamferedRect(cut: 6).strokeBorder(Theme.line, lineWidth: 1))

        case .quote(let text):
            HStack(alignment: .top, spacing: 10) {
                Rectangle().fill(Theme.accent.opacity(0.6)).frame(width: 2)
                prose(text, caret: isLast)
                    .font(Theme.body(size))
                    .italic()
                    .foregroundStyle(Theme.dim)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            .fixedSize(horizontal: false, vertical: true)

        case .rule:
            Rectangle().fill(Theme.line).frame(height: 1).padding(.vertical, 2)

        case .table(let header, let rows):
            ScrollView(.horizontal, showsIndicators: false) {
                Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 7) {
                    GridRow {
                        ForEach(Array(header.enumerated()), id: \.offset) { _, cell in
                            HUDLabel(text: cell, color: Theme.dim, size: 9)
                        }
                    }
                    Rectangle().fill(Theme.line).frame(height: 1).gridCellUnsizedAxes(.horizontal)
                    ForEach(Array(rows.enumerated()), id: \.offset) { rowOffset, row in
                        GridRow {
                            ForEach(Array(row.enumerated()), id: \.offset) { cellOffset, cell in
                                // The last cell of a table still streaming
                                // in is the one growing.
                                let growing = isLast && !trailing.isEmpty
                                    && rowOffset == rows.count - 1 && cellOffset == row.count - 1
                                Text(Self.inline(cell, keep: !growing))
                                    .font(Theme.body(size - 1))
                                    .foregroundStyle(color.opacity(0.92))
                                    .textSelection(.enabled)
                            }
                        }
                    }
                }
            }
        }
    }
}
