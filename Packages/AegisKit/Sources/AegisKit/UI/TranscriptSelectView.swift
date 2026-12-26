import AegisCore
import AegisScene
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// A conversation as one run of text, so that a selection can start in one
/// message and end in another. The transcript itself is one view per
/// paragraph, and the system selects inside one such view at a time.
enum TranscriptText {
    /// What was said, oldest first: each message under who said it, a
    /// blank line between messages. Notices and faults are the app's own
    /// lines, not the conversation, and are left out.
    static func plain(_ items: [ChatItem], assistant: String) -> String {
        items.compactMap { item -> String? in
            let text = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            switch item.role {
            case .user: return "You:\n\(text)"
            case .assistant: return "\(assistant):\n\(text)"
            case .notice, .fault: return nil
            }
        }
        .joined(separator: "\n\n")
    }

    @MainActor
    static func copy(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }
}

/// The conversation in place of the transcript, as text to select from:
/// drag (or hold, then move the handles) across as many messages as
/// wanted and copy. The text is the one taken when this opened; a reply
/// still arriving does not move a selection.
struct TranscriptSelectView: View {
    let text: String
    let done: () -> Void

    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                HUDLabel(text: "Select text", color: Theme.accent, size: 10).fixedSize()
                Spacer(minLength: 8)
                BarChip(title: copied ? "Copied" : "Copy all", accessibilityName: "Copy the whole conversation") {
                    TranscriptText.copy(text)
                    copied = true
                }
                BarChip(title: "Done", accessibilityName: "Back to the conversation", action: done)
            }
            SelectableTextView(text: text)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(ChamferedRect(cut: 8).fill(Theme.void.opacity(0.5)))
                .overlay(ChamferedRect(cut: 8).strokeBorder(Theme.line, lineWidth: 1))
                .accessibilityLabel("The conversation as text")
        }
        .padding(.vertical, 6)
    }
}

#if os(macOS)
/// The system's own text view, read-only: its selection runs across
/// everything it holds.
private struct SelectableTextView: NSViewRepresentable {
    let text: String

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        guard let view = scroll.documentView as? NSTextView else { return scroll }
        view.isEditable = false
        view.isSelectable = true
        view.drawsBackground = false
        view.textContainerInset = NSSize(width: 8, height: 8)
        view.font = .systemFont(ofSize: Theme.scaled(14))
        view.textColor = NSColor(Theme.text)
        view.string = text
        // Open at the newest message, as the transcript does.
        DispatchQueue.main.async { view.scrollToEndOfDocument(nil) }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? NSTextView, view.string != text else { return }
        view.string = text
    }
}
#else
private struct SelectableTextView: UIViewRepresentable {
    let text: String

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.isSelectable = true
        view.backgroundColor = .clear
        view.alwaysBounceVertical = true
        view.dataDetectorTypes = []
        view.textContainerInset = UIEdgeInsets(top: 10, left: 8, bottom: 10, right: 8)
        view.font = .systemFont(ofSize: Theme.scaled(14))
        view.textColor = UIColor(Theme.text)
        view.text = text
        // Open at the newest message, as the transcript does.
        DispatchQueue.main.async {
            let length = (view.text as NSString).length
            if length > 0 { view.scrollRangeToVisible(NSRange(location: length - 1, length: 1)) }
        }
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        if view.text != text { view.text = text }
    }
}
#endif
