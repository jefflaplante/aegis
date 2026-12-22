import AegisCore
import SwiftUI

// The line under a list's rows that the user types a new row into
// (ListInput.swift). The bullet the line will get is drawn as it is typed:
// `.` a task, `o` an event, `-` a note, with `*` `!` `?` before it as
// marks. A list that names the bullet of its lines shows that one, with the
// marks typed before the words. Return sends the line; it is shown on its way under the field and
// is put back if it does not go through.

struct ListComposeField: View {
    let placeholder: String
    /// The bullet every line becomes; nil to read it from the line.
    var icon: String?
    /// The line on its way to the gateway.
    let sending: String?
    /// Why the last line did not go through.
    let failed: String?
    /// Sends a line; false when it was not sent.
    let send: (String) -> Bool

    @State private var text = ""
    /// The last line sent, to put back if it fails.
    @State private var lastSent: String?
    @FocusState private var focused: Bool

    private func submit() {
        guard ListInput.clean(text) != nil else { return }
        let line = text
        if send(line) {
            lastSent = line
            text = ""
        }
        focused = true
    }

    var body: some View {
        let capture = ListCapture.read(text, fixed: icon)
        let count = text.count
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                HStack(spacing: 2) {
                    // A line with a bullet of its own still takes marks.
                    ForEach(Array(capture.signifiers.enumerated()), id: \.offset) { _, name in
                        ListGlyphView(name: name, size: 13)
                    }
                    if let icon {
                        ListIconView(name: icon, size: 18)
                    } else {
                        ListGlyphView(name: capture.icon, size: 18)
                    }
                }
                .opacity(text.isEmpty ? 0.45 : 1)
                .animation(.easeOut(duration: 0.15), value: capture)
                TextField(placeholder, text: $text)
                    .textFieldStyle(.plain)
                    .font(Theme.body(13))
                    .foregroundStyle(Theme.text)
                    .focused($focused)
                    .submitLabel(.done)
                    .onSubmit(submit)
                    .accessibilityLabel(placeholder)
                if sending != nil {
                    ProgressView().controlSize(.small)
                } else if !text.isEmpty {
                    Button(action: submit) {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.system(size: Theme.scaled(18)))
                            .foregroundStyle(count > ListInput.maxLength ? Theme.faint : Theme.accent)
                    }
                    .buttonStyle(.plain)
                    .disabled(count > ListInput.maxLength)
                    .accessibilityLabel("Log")
                }
            }
            .padding(.horizontal, 10)
            .frame(minHeight: Theme.scaled(36))
            .background {
                ChamferedRect(cut: 6).fill(Theme.line.opacity(0.18))
                ChamferedRect(cut: 6).stroke(focused ? Theme.accent.opacity(0.6) : Theme.line, lineWidth: 1)
            }
            if count > ListInput.maxLength - 50 {
                note("\(count) of \(ListInput.maxLength)", tint: count > ListInput.maxLength ? Theme.warn : Theme.faint)
            } else if let sending {
                note("Logging: \(sending)", tint: Theme.faint)
            } else if let failed {
                note(failed, tint: Theme.warn)
            }
        }
        .keepsHomePage(!text.isEmpty || sending != nil)
        .onChange(of: failed) { _, reason in
            // The line that failed is back in the field, unless the user
            // has started another.
            if reason != nil, text.isEmpty, let lastSent { text = lastSent }
        }
    }

    private func note(_ value: String, tint: Color) -> some View {
        Text(verbatim: value)
            .font(Theme.body(11))
            .foregroundStyle(tint)
            .lineLimit(2)
            .padding(.leading, 10)
            .transition(.opacity)
    }
}
