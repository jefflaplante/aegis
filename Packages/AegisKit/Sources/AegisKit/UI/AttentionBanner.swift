import AegisCore
import AegisScene
import SwiftUI

/// What the agent asked the user to look at: one panel in the middle of
/// the window holding every notification, the newest first, each until
/// dismissed. The rest of the window stays usable around it.
struct AttentionBanner: View {
    @ObservedObject var model: AppModel

    var body: some View {
        AttentionPanel(
            items: model.attention, assistantName: model.assistantName,
            dismiss: { model.dismissAttention($0) }, dismissAll: { model.dismissAllAttention() })
            .padding(20)
            .transition(.scale(scale: 0.94).combined(with: .opacity))
            .animation(.easeInOut(duration: 0.25), value: model.attention)
    }
}

/// The panel's frame and rows, apart from the model so it can be drawn by
/// itself. As tall as its notifications and no taller than `maxHeight` or
/// the space it is given; past that the rows scroll. Its edge takes the
/// color of the most serious notification in it.
struct AttentionPanel: View {
    let items: [AttentionItem]
    let assistantName: String
    let dismiss: (String) -> Void
    let dismissAll: () -> Void

    /// The widest and tallest the panel gets, however large the window.
    static let maxWidth: CGFloat = 520
    static var maxHeight: CGFloat { Theme.scaled(560) }

    var body: some View {
        let edge = Self.tint(Self.worst(items))
        // Offered no more than the caps, the panel stays as tall as its
        // rows.
        CappedSize(maxWidth: Self.maxWidth, maxHeight: Self.maxHeight) {
            panel(edge: edge)
        }
    }

    private func panel(edge: Color) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Rectangle().fill(edge).frame(width: 3, height: 10)
                HUDLabel(text: items.count == 1 ? "Notification" : "Notifications (\(items.count))", color: edge, size: 12)
                    .fixedSize()
                Spacer(minLength: 12)
                if items.count > 1 {
                    HUDButton(title: "Dismiss all", tint: Theme.dim, action: dismissAll)
                        .fixedSize()
                }
            }
            // A few notifications are laid out as they are; more than fit
            // scroll.
            ViewThatFits(in: .vertical) {
                rows
                ScrollView(.vertical, showsIndicators: true) { rows }
            }
        }
        .padding(16)
        .background(ChamferedRect(cut: 14).fill(Theme.deep.opacity(0.96)))
        .overlay(
            ChamferedRect(cut: 14)
                .strokeBorder(
                    LinearGradient(
                        colors: [edge.opacity(0.85), Theme.line, Theme.line, edge.opacity(0.55)],
                        startPoint: .topLeading, endPoint: .bottomTrailing),
                    lineWidth: 1))
        .shadow(color: edge.opacity(0.22), radius: 24)
        .shadow(color: .black.opacity(0.6), radius: 30, y: 10)
    }

    private var rows: some View {
        VStack(spacing: 8) {
            ForEach(items) { item in
                row(item)
                    .transition(.opacity)
            }
        }
        .padding(.vertical, 2)
    }

    private func row(_ item: AttentionItem) -> some View {
        let color = Self.tint(item.level)
        let source = item.level == .info ? assistantName : "\(assistantName) · \(item.level.rawValue)"
        return HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    HUDLabel(text: source, color: color, size: 10)
                    if let late = item.lateness() {
                        HUDLabel(text: late, color: Theme.dim, size: 9)
                    }
                }
                Text(item.title)
                    .font(Theme.body(15))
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
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(item.level.rawValue) notification from \(assistantName): \(item.title). \(item.body)")
            PanelCloseMark(name: "notification") { dismiss(item.id) }
        }
        .padding(.vertical, 10)
        .padding(.leading, 16)
        .padding(.trailing, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ChamferedRect(cut: 8).fill(color.opacity(0.07)))
        // The level's bar down the leading edge, as tall as the row and
        // no taller.
        .overlay(alignment: .leading) {
            Rectangle().fill(color).frame(width: 3).padding(.vertical, 8)
        }
        .overlay(ChamferedRect(cut: 8).strokeBorder(color.opacity(0.55), lineWidth: 1))
    }

    static func tint(_ level: ClientTool.NotifyLevel) -> Color {
        switch level {
        case .info: return Theme.info
        case .important: return Theme.warn
        case .critical: return Theme.crit
        }
    }

    /// The most serious level among the items; info when there are none.
    static func worst(_ items: [AttentionItem]) -> ClientTool.NotifyLevel {
        if items.contains(where: { $0.level == .critical }) { return .critical }
        if items.contains(where: { $0.level == .important }) { return .important }
        return .info
    }
}

/// Offers its content no more than a largest size, and is the size the
/// content then takes. Unlike a frame with a maximum, it does not grow to
/// fill the space it is given.
struct CappedSize: Layout {
    var maxWidth: CGFloat
    var maxHeight: CGFloat

    private func capped(_ proposal: ProposedViewSize) -> ProposedViewSize {
        ProposedViewSize(
            width: min(proposal.width ?? maxWidth, maxWidth), height: min(proposal.height ?? maxHeight, maxHeight))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews.first?.sizeThatFits(capped(proposal)) ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}
