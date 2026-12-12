import AegisCore
import SwiftUI

/// Above the message box (threads.live.v1): which device a turn shown here
/// runs on, "Interrupt and send" (kept away from Send), and the approval
/// prompts of this thread. Approve and Deny are plain buttons that take
/// keyboard focus (Tab, then Space): no default action, never Return in
/// the message box.
struct LiveStrip: View {
    @ObservedObject var model: AppModel
    /// What the message box holds: Interrupt is offered for a message.
    let draft: String
    /// Sends the message box as an interrupt (after any confirmation).
    let onInterrupt: () -> Void

    @State private var expanded = false

    init(model: AppModel, draft: String, onInterrupt: @escaping () -> Void) {
        _model = ObservedObject(wrappedValue: model)
        self.draft = draft
        self.onInterrupt = onInterrupt
    }

    var body: some View {
        let shown = model.approvalCards(expanded: expanded)
        let interrupt = model.offersInterrupt(draft)
        if model.mirroredOn != nil || interrupt || !shown.cards.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    if let on = model.mirroredOn {
                        HUDLabel(text: on, color: Theme.dim, size: 9)
                            .accessibilityLabel("A turn in this thread is \(on.lowercased())")
                    }
                    Spacer(minLength: 0)
                    if interrupt {
                        // Plain Send adds the message to the running turn;
                        // this stops that turn and sends it as the next one.
                        BarChip(
                            title: "Interrupt and send", tint: Theme.warn,
                            accessibilityName: "Stop the running turn and send this instead") {
                            model.interruptTapped(onInterrupt)
                        }
                    }
                }
                ForEach(shown.cards) { card in
                    ApprovalCardView(
                        card: card, live: model.liveNegotiated,
                        answer: { model.answerApproval(card.code, approve: $0) },
                        dismiss: { model.dismissApproval(card.code) })
                }
                if shown.more > 0 || expanded {
                    Button(expanded ? "Show fewer" : "+\(shown.more) more") { expanded.toggle() }
                        .buttonStyle(.plain)
                        .font(Theme.mono(10))
                        .foregroundStyle(Theme.warn)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// The confirmation before stopping (or interrupting) a turn that runs on
/// another device.
struct LiveStopDialog: ViewModifier {
    @ObservedObject var model: AppModel

    func body(content: Content) -> some View {
        let asking = model.stopConfirmation
        return content.confirmationDialog(
            asking?.question ?? "",
            isPresented: Binding(get: { model.stopConfirmation != nil }, set: { if !$0 { model.answerStopConfirmation(false) } }),
            titleVisibility: .visible
        ) {
            Button(asking?.interrupt == true ? "Interrupt and send" : "Stop it", role: .destructive) {
                model.answerStopConfirmation(true)
            }
            Button("Cancel", role: .cancel) { model.answerStopConfirmation(false) }
        }
    }
}

struct ApprovalCardView: View {
    let card: ApprovalCard
    let live: Bool
    let answer: (Bool) -> Void
    let dismiss: () -> Void

    /// The card is as tall as its prompt up to this height; a longer
    /// prompt scrolls inside it, so the title and the buttons stay in view.
    private static var textHeight: CGFloat {
        #if os(macOS)
        360
        #else
        260
        #endif
    }

    @State private var promptHeight: CGFloat = 0

    private var prompt: some View {
        Text(card.shownText)
            .font(Theme.body(12))
            .foregroundStyle(Theme.text)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                HUDLabel(text: "Approval \(card.code)", color: card.isOpen ? Theme.warn : Theme.dim, size: 9)
                if let by = MirrorText.clean(card.by) {
                    Text("from \(by)")
                        .font(Theme.mono(10))
                        .foregroundStyle(Theme.faint)
                }
                Spacer(minLength: 0)
                if card.isOpen, card.expiresAt != nil {
                    // Counts down by itself, once a second.
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        if let left = card.countdown(now: context.date) {
                            Text(left)
                                .font(Theme.mono(10))
                                .monospacedDigit()
                                .foregroundStyle(Theme.warn)
                                .accessibilityLabel(left)
                        }
                    }
                }
                if card.doneAt != nil {
                    CardButton(title: "Close", tint: Theme.dim, action: dismiss)
                        .accessibilityLabel("Close approval \(card.code)")
                }
            }
            // As tall as the prompt, up to the cap; past it the prompt
            // scrolls. (A measured height: a flexible frame would take
            // the cap's height for a two-line prompt too.)
            ScrollView {
                prompt.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { promptHeight = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: min(max(promptHeight, 16), Self.textHeight))
            if card.truncated {
                Text("Shortened by the gateway")
                    .font(Theme.mono(10))
                    .foregroundStyle(Theme.faint)
            }
            if card.canAnswer(live: live) {
                HStack(spacing: 10) {
                    CardButton(title: "Deny", tint: Theme.dim) { answer(false) }
                    if card.canApprove(live: live) {
                        CardButton(title: "Approve", tint: Theme.warn, prominent: true) { answer(true) }
                    }
                }
            }
            if !card.canApprove(live: live) || !card.isOpen {
                Text(ApprovalCards.line(card, live: live))
                    .font(Theme.mono(10))
                    .foregroundStyle(Theme.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let result = card.result {
                // The gateway's result notice, on its card.
                Text(result)
                    .font(Theme.body(12))
                    .foregroundStyle(Theme.text)
                    .textSelection(.enabled)
                    .lineLimit(4)
            }
        }
        .padding(10)
        .background(ChamferedRect(cut: 7).fill(Theme.warn.opacity(card.isOpen ? 0.07 : 0.02)))
        .overlay(ChamferedRect(cut: 7).strokeBorder(card.isOpen ? Theme.warn.opacity(0.5) : Theme.line, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Approval request \(card.code)")
    }
}

/// A HUD-styled button that is a real `Button`, so it takes keyboard
/// focus. Never a default action.
private struct CardButton: View {
    let title: String
    var tint: Color = Theme.accent
    var prominent = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title.uppercased())
                .font(Theme.label(11))
                .tracking(1.8)
                .foregroundStyle(prominent ? Theme.void : tint)
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .frame(minHeight: Theme.minTarget)
                .background(ChamferedRect(cut: 7).fill(prominent ? tint : tint.opacity(0.06)))
                .overlay(ChamferedRect(cut: 7).strokeBorder(tint.opacity(0.5), lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize()
    }
}
