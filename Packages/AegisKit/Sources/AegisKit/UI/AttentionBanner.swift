import AegisCore
import SwiftUI

/// What the agent asked the user to look at, across the top of the window:
/// the newest three, each until dismissed.
struct AttentionBanner: View {
    @ObservedObject var model: AppModel

    var body: some View {
        let items = Array(model.attention.prefix(3))
        VStack(spacing: 8) {
            ForEach(items) { item in
                row(item)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            if model.attention.count > items.count {
                HUDButton(title: "Dismiss all (\(model.attention.count))", tint: Theme.dim) { model.dismissAllAttention() }
                    .fixedSize()
            }
        }
        .padding(.top, 14)
        .padding(.horizontal, 18)
        .frame(maxWidth: 560)
        .animation(.easeInOut(duration: 0.25), value: model.attention)
    }

    private func tint(_ level: ClientTool.NotifyLevel) -> Color {
        switch level {
        case .info: return Theme.info
        case .important: return Theme.warn
        case .critical: return Theme.crit
        }
    }

    private func row(_ item: AttentionItem) -> some View {
        let color = tint(item.level)
        return HStack(alignment: .top, spacing: 10) {
            Rectangle().fill(color).frame(width: 3)
            VStack(alignment: .leading, spacing: 4) {
                HUDLabel(text: item.level == .info ? model.assistantName : "\(model.assistantName) · \(item.level.rawValue)", color: color, size: 10)
                Text(item.title)
                    .font(Theme.body(14))
                    .foregroundStyle(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                if !item.body.isEmpty {
                    Text(item.body)
                        .font(Theme.body(12))
                        .foregroundStyle(Theme.dim)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
            }
            Spacer(minLength: 8)
            PanelCloseMark(name: "notification") { model.dismissAttention(item.id) }
        }
        .padding(12)
        .background(ChamferedRect(cut: 8).fill(Theme.deep.opacity(0.96)))
        .overlay(ChamferedRect(cut: 8).strokeBorder(color.opacity(0.6), lineWidth: 1))
        .shadow(color: color.opacity(0.35), radius: 12)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(item.level.rawValue) notification from \(model.assistantName): \(item.title). \(item.body)")
    }
}
