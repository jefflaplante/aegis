import AegisCore
import SwiftUI

/// Above the message box (threads.live.v1): which device a turn shown here
/// runs on, and the approval prompts of this thread. Approve and Deny are
/// plain buttons: no default action, never Return in the message box, and
/// only on a card whose prompt this connection was shown.
struct LiveStrip: View {
    @ObservedObject var model: AppModel

    var body: some View {
        let cards = model.approvalCards
        if model.mirroredOn != nil || !cards.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                if let on = model.mirroredOn {
                    HUDLabel(text: on, color: Theme.dim, size: 9)
                        .accessibilityLabel("A turn in this thread is \(on.lowercased())")
                }
                ForEach(cards) { card in ApprovalCardView(card: card) { model.answerApproval(card.code, approve: $0) } }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct ApprovalCardView: View {
    let card: ApprovalCard
    let answer: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                HUDLabel(text: "Approval \(card.code)", color: card.isOpen ? Theme.warn : Theme.dim, size: 9)
                if let by = MirrorText.clean(card.by) {
                    Text("from \(by)")
                        .font(Theme.mono(10))
                        .foregroundStyle(Theme.faint)
                }
            }
            Text(card.text)
                .font(Theme.body(12))
                .foregroundStyle(Theme.text)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            if card.truncated {
                Text("Shortened by the gateway")
                    .font(Theme.mono(10))
                    .foregroundStyle(Theme.faint)
            }
            if card.isOpen {
                HStack(spacing: 10) {
                    HUDButton(title: "Deny", tint: Theme.dim) { answer(false) }
                        .fixedSize()
                    HUDButton(title: "Approve", tint: Theme.warn, prominent: true) { answer(true) }
                        .fixedSize()
                }
            } else {
                Text(ApprovalCards.line(card))
                    .font(Theme.mono(10))
                    .foregroundStyle(Theme.dim)
                if let result = card.result {
                    // The gateway's result notice, on its card.
                    Text(result)
                        .font(Theme.body(12))
                        .foregroundStyle(Theme.text)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(10)
        .background(ChamferedRect(cut: 7).fill(Theme.warn.opacity(card.isOpen ? 0.07 : 0.02)))
        .overlay(ChamferedRect(cut: 7).strokeBorder(card.isOpen ? Theme.warn.opacity(0.5) : Theme.line, lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Approval request \(card.code)")
    }
}
