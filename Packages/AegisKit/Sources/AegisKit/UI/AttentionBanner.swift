import AegisCore
import SwiftUI

/// What the agent asked the user to look at: cards floating in the middle
/// of the window, the newest three, each until dismissed. The rest of the
/// window stays usable around them.
struct AttentionBanner: View {
    @ObservedObject var model: AppModel

    var body: some View {
        let items = Array(model.attention.prefix(3))
        VStack(spacing: 10) {
            ForEach(items) { item in
                card(item)
                    .transition(.scale(scale: 0.94).combined(with: .opacity))
            }
            if model.attention.count > items.count {
                HUDButton(title: "Dismiss all (\(model.attention.count))", tint: Theme.dim) { model.dismissAllAttention() }
                    .fixedSize()
            }
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: 620)
        .animation(.easeInOut(duration: 0.25), value: model.attention)
    }

    private func tint(_ level: ClientTool.NotifyLevel) -> Color {
        switch level {
        case .info: return Theme.info
        case .important: return Theme.warn
        case .critical: return Theme.crit
        }
    }

    private func card(_ item: AttentionItem) -> some View {
        let color = tint(item.level)
        let source = item.level == .info ? model.assistantName : "\(model.assistantName) · \(item.level.rawValue)"
        return HStack(alignment: .top, spacing: 14) {
            Rectangle().fill(color).frame(width: 4)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    HUDLabel(text: source, color: color, size: 10)
                    if let late = item.lateness() {
                        HUDLabel(text: late, color: Theme.dim, size: 9)
                    }
                }
                Text(item.title)
                    .font(Theme.body(17))
                    .fontWeight(.bold)
                    .foregroundStyle(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                if !item.body.isEmpty {
                    Text(item.body)
                        .font(Theme.body(13))
                        .foregroundStyle(Theme.text.opacity(0.8))
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
            }
            Spacer(minLength: 10)
            PanelCloseMark(name: "notification") { model.dismissAttention(item.id) }
        }
        .padding(.vertical, 16)
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ChamferedRect(cut: 10).fill(Theme.deep))
        .overlay(ChamferedRect(cut: 10).strokeBorder(color, lineWidth: 2))
        .shadow(color: color.opacity(0.45), radius: 22)
        .shadow(color: .black.opacity(0.6), radius: 30, y: 10)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(item.level.rawValue) notification from \(model.assistantName): \(item.title). \(item.body)")
        .accessibilityAddTraits(.isModal)
    }
}
