import AegisDesign
import SwiftUI

// A question that has to be answered before something happens ("Move this
// thread to Trash?", "Archive and stop the work?", a thread's new name,
// which of an action's options).
// Drawn here, in the app's own frame and buttons, over the whole window:
// never as a system alert or action sheet.

/// One question: what is asked, what going ahead is called and what each
/// answer does.
public struct Decision: Identifiable {
    /// A line of text to fill in before going ahead (a thread's name).
    public struct Field {
        var label: String
        var text: String

        public init(label: String, text: String) {
            self.label = label
            self.text = text
        }
    }

    /// One of several ways to go ahead ("Next week", "January", "Someday").
    public struct Choice: Identifiable {
        public let id: Int
        var label: String
        /// An SF Symbol drawn before the label.
        var symbol: String?
        /// This choice's own colour; nil is the question's `choiceTint`.
        var tint: Color?
        let pick: () -> Void
    }

    /// Names the question, so the same one is not put up twice.
    public let id: String
    /// The small heading over the question.
    var label = "Confirm"
    let title: String
    /// What the question is about, under it.
    var message: String?
    /// The app's own words, every one of which is needed: never shortened,
    /// at any text size. Other messages may quote a page or an agent.
    var wholeMessage = false
    /// The button that goes ahead.
    let confirmTitle: String
    /// Going ahead removes or stops something: drawn in the alarm colour,
    /// and Return does not answer it.
    var destructive = false
    var field: Field?
    /// The ways to go ahead, when there is more than the one: each is a
    /// button, and the confirm button is not drawn.
    var choices: [Choice] = []
    /// The colour of the choices' buttons.
    var choiceTint: Color = Theme.accent
    /// Going ahead, with the field's text ("" without a field).
    let confirm: (String) -> Void
    let cancel: () -> Void

    var tint: Color { destructive ? Theme.crit : Theme.accent }

    public init(
        id: String, label: String = "Confirm", title: String, message: String? = nil,
        wholeMessage: Bool = false, confirmTitle: String, destructive: Bool = false, field: Field? = nil,
        choices: [Choice] = [], choiceTint: Color = Theme.accent, confirm: @escaping (String) -> Void,
        cancel: @escaping () -> Void
    ) {
        self.id = id
        self.label = label
        self.title = title
        self.message = message
        self.wholeMessage = wholeMessage
        self.confirmTitle = confirmTitle
        self.destructive = destructive
        self.field = field
        self.choices = choices
        self.choiceTint = choiceTint
        self.confirm = confirm
        self.cancel = cancel
    }
}

/// The question a window is showing. One at a time: a second question
/// takes the place of the first, which is answered "cancel".
@MainActor
public final class DecisionCenter: ObservableObject {
    @Published private(set) var current: Decision?
    /// A question is waiting for its answer.
    public var asking: Bool { current != nil }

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
    public var decisionCenter: DecisionCenter? {
        get { self[DecisionCenterKey.self] }
        set { self[DecisionCenterKey.self] = newValue }
    }
}

/// Makes a window the place its questions are shown: applied once, on the
/// window's root.
public struct DecisionHost: ViewModifier {
    @StateObject private var center = DecisionCenter()

    public init() {}

    public func body(content: Content) -> some View {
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
    public func decision(_ decision: Decision?) -> some View {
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

    private func words(_ message: String) -> some View {
        Text(verbatim: message).font(Theme.body(13)).foregroundStyle(Theme.dim)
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
                if decision.wholeMessage {
                    // Higher than the window at a large text size: scrolled.
                    ViewThatFits(in: .vertical) {
                        words(message).fixedSize(horizontal: false, vertical: true)
                        ScrollView(.vertical) { words(message).frame(maxWidth: .infinity, alignment: .leading) }
                    }
                } else {
                    words(message)
                        .lineLimit(8)
                        .truncationMode(.middle)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let field = decision.field {
                HUDField(label: field.label, text: $text, autofocus: true, onSubmit: go)
            }
            if !decision.choices.isEmpty {
                // Columns of one width, as in a row's details, but a short
                // last row is spread over the card's width: no gap beside it.
                FilledRows(minimum: Theme.scaled(124), spacing: 8) {
                    ForEach(decision.choices) { choice in
                        HUDTileButton(
                            title: choice.label, symbol: choice.symbol, tint: choice.tint ?? decision.choiceTint,
                            action: choice.pick)
                    }
                }
                HStack {
                    Spacer(minLength: 0)
                    cancelButton.fixedSize()
                }
            } else {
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
            if !decision.destructive, decision.field == nil, decision.choices.isEmpty {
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

/// Rows of buttons that fill the width: as many columns as fit at
/// `minimum` each, every row but the last full, and the last row's buttons
/// widened to take the whole row.
struct FilledRows: Layout {
    var minimum: CGFloat
    var spacing: CGFloat

    /// How many buttons each row holds, for `count` buttons in `width`.
    static func rows(count: Int, width: CGFloat, minimum: CGFloat, spacing: CGFloat) -> [Int] {
        guard count > 0 else { return [] }
        let fit = max(1, Int(((width + spacing) / (minimum + spacing)).rounded(.down)))
        let columns = min(fit, count)
        var rows = Array(repeating: columns, count: count / columns)
        if count % columns > 0 { rows.append(count % columns) }
        return rows
    }

    private func frames(_ subviews: Subviews, width: CGFloat) -> (frames: [CGRect], height: CGFloat) {
        var frames: [CGRect] = []
        var y: CGFloat = 0
        var index = 0
        for (row, count) in Self.rows(count: subviews.count, width: width, minimum: minimum, spacing: spacing).enumerated() {
            let cell = (width - spacing * CGFloat(count - 1)) / CGFloat(count)
            let members = subviews[index..<(index + count)]
            let height = members.map { $0.sizeThatFits(ProposedViewSize(width: cell, height: nil)).height }.max() ?? 0
            if row > 0 { y += spacing }
            for column in 0..<count {
                frames.append(CGRect(x: CGFloat(column) * (cell + spacing), y: y, width: cell, height: height))
            }
            y += height
            index += count
        }
        return (frames, y)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? (minimum * 2 + spacing)
        guard width.isFinite else { return CGSize(width: minimum * 2 + spacing, height: 0) }
        return CGSize(width: width, height: frames(subviews, width: width).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let frames = frames(subviews, width: bounds.width).frames
        for (subview, frame) in zip(subviews, frames) {
            subview.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                proposal: ProposedViewSize(width: frame.width, height: frame.height))
        }
    }
}

/// A button as wide as its column: an icon and a name in capitals in a
/// chamfered frame of its colour. The actions in a row's details and the
/// choices of a question are these.
struct HUDTileButton: View {
    let title: String
    /// An SF Symbol drawn before the title.
    var symbol: String?
    var tint: Color = Theme.accent
    let action: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: Theme.scaled(12), weight: .semibold))
                        .accessibilityHidden(true)
                }
                Text(title.capitals)
                    .font(Theme.label(11))
                    .tracking(1.4)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: max(Theme.minTarget, Theme.scaled(34)))
            .background(ChamferedRect(cut: 7).fill(tint.opacity(hovering ? 0.18 : 0.06)))
            .overlay(ChamferedRect(cut: 7).strokeBorder(tint.opacity(hovering ? 1 : 0.5), lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(title)
    }
}
