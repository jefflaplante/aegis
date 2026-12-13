import SwiftUI

// A question that has to be answered before something happens ("Move this
// thread to Trash?", "Archive and stop the work?", a thread's new name).
// Drawn here, in the app's own frame and buttons, over the whole window:
// never as a system alert or action sheet.

/// One question: what is asked, what going ahead is called and what each
/// answer does.
struct Decision: Identifiable {
    /// A line of text to fill in before going ahead (a thread's name).
    struct Field {
        var label: String
        var text: String
    }

    /// Names the question, so the same one is not put up twice.
    let id: String
    /// The small heading over the question.
    var label = "Confirm"
    let title: String
    /// What the question is about, under it.
    var message: String?
    /// The button that goes ahead.
    let confirmTitle: String
    /// Going ahead removes or stops something: drawn in the alarm colour,
    /// and Return does not answer it.
    var destructive = false
    var field: Field?
    /// Going ahead, with the field's text ("" without a field).
    let confirm: (String) -> Void
    let cancel: () -> Void

    var tint: Color { destructive ? Theme.crit : Theme.accent }
}

/// The question a window is showing. One at a time: a second question
/// takes the place of the first, which is answered "cancel".
@MainActor
final class DecisionCenter: ObservableObject {
    @Published private(set) var current: Decision?

    /// Shows `decision`. `replacing` is the question its asker showed
    /// before, which goes without being answered.
    func present(_ decision: Decision, replacing: String? = nil) {
        let previous = current
        current = decision
        if let previous, previous.id != decision.id, previous.id != replacing { previous.cancel() }
    }

    /// Takes the question down without answering it (its asker did that).
    func dismiss(_ id: String) {
        if current?.id == id { current = nil }
    }
}

private struct DecisionCenterKey: EnvironmentKey {
    static let defaultValue: DecisionCenter? = nil
}

extension EnvironmentValues {
    /// Where questions are shown over the whole window. Without it (a view
    /// drawn outside a window of the app) a question is laid over the view
    /// that asks it.
    var decisionCenter: DecisionCenter? {
        get { self[DecisionCenterKey.self] }
        set { self[DecisionCenterKey.self] = newValue }
    }
}

/// Makes a window the place its questions are shown: applied once, on the
/// window's root.
struct DecisionHost: ViewModifier {
    @StateObject private var center = DecisionCenter()

    func body(content: Content) -> some View {
        content
            .environment(\.decisionCenter, center)
            .overlay { DecisionLayer(center: center) }
    }
}

private struct DecisionLayer: View {
    @ObservedObject var center: DecisionCenter

    var body: some View {
        ZStack {
            if let decision = center.current {
                DecisionOverlay(decision: decision).id(decision.id)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: center.current?.id)
    }
}

private struct DecisionPresenter: ViewModifier {
    let decision: Decision?
    @Environment(\.decisionCenter) private var center

    func body(content: Content) -> some View {
        content
            .onChange(of: decision?.id, initial: true) { old, new in
                guard let center else { return }
                if let decision {
                    center.present(decision, replacing: old == new ? nil : old)
                } else if let old {
                    center.dismiss(old)
                }
            }
            .onDisappear {
                if let id = decision?.id { center?.dismiss(id) }
            }
            .overlay {
                if center == nil, let decision {
                    DecisionOverlay(decision: decision).id(decision.id)
                }
            }
    }
}

extension View {
    /// Asks `decision` over the window while it is not nil. Both answers
    /// must make it nil again.
    func decision(_ decision: Decision?) -> some View {
        modifier(DecisionPresenter(decision: decision))
    }
}

/// The question on its dimmed backdrop. A tap outside the card or Escape
/// cancels; nothing but the card's own button goes ahead.
struct DecisionOverlay: View {
    let decision: Decision

    var body: some View {
        ZStack {
            Theme.void.opacity(0.7)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture(perform: decision.cancel)
                .accessibilityHidden(true)
            DecisionCard(decision: decision)
                .padding(24)
                .background(
                    Button("Cancel", action: decision.cancel)
                        .keyboardShortcut(.cancelAction)
                        .opacity(0)
                        .frame(width: 0, height: 0)
                        .accessibilityHidden(true))
        }
        .transition(.opacity)
    }
}

/// The card: heading, question, what it is about, an optional field and
/// the two buttons.
struct DecisionCard: View {
    let decision: Decision

    @State private var text: String

    init(decision: Decision) {
        self.decision = decision
        _text = State(initialValue: decision.field?.text ?? "")
    }

    var body: some View {
        let tint = decision.tint
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Rectangle().fill(tint).frame(width: 3, height: 10)
                HUDLabel(text: decision.label, color: tint, size: 10)
            }
            Text(verbatim: decision.title)
                .font(Theme.body(17))
                .fontWeight(.semibold)
                .foregroundStyle(Theme.text)
                .fixedSize(horizontal: false, vertical: true)
            if let message = decision.message, !message.isEmpty {
                Text(verbatim: message)
                    .font(Theme.body(13))
                    .foregroundStyle(Theme.dim)
                    .lineLimit(8)
                    .truncationMode(.middle)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let field = decision.field {
                HUDField(label: field.label, text: $text, autofocus: true, onSubmit: go)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    Spacer(minLength: 0)
                    cancelButton.fixedSize()
                    confirmButton.fixedSize()
                }
                // Too narrow for both on a line: one over the other.
                VStack(alignment: .trailing, spacing: 10) {
                    confirmButton
                    cancelButton
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .padding(20)
        .frame(maxWidth: 440, alignment: .leading)
        .background(ChamferedRect(cut: 12).fill(Theme.deep))
        .overlay(
            ChamferedRect(cut: 12)
                .strokeBorder(
                    LinearGradient(
                        colors: [tint, tint.opacity(0.45), tint.opacity(0.45), tint.opacity(0.85)],
                        startPoint: .topLeading, endPoint: .bottomTrailing),
                    lineWidth: 1.5))
        .shadow(color: tint.opacity(0.3), radius: 22)
        .shadow(color: .black.opacity(0.6), radius: 30, y: 10)
        .background {
            // Return goes ahead, unless that removes or stops something.
            // With a field, Return in the field does it.
            if !decision.destructive, decision.field == nil {
                Button(decision.confirmTitle, action: go)
                    .keyboardShortcut(.defaultAction)
                    .opacity(0)
                    .frame(width: 0, height: 0)
                    .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }

    private var cancelButton: some View {
        HUDButton(title: "Cancel", tint: Theme.dim, action: decision.cancel)
    }

    private var confirmButton: some View {
        HUDButton(title: decision.confirmTitle, tint: decision.tint, prominent: true, action: go)
    }

    private func go() { decision.confirm(text) }
}
