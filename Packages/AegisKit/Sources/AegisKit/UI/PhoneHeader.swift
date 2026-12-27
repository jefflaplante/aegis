import AegisScene
import SwiftUI

/// One status badge of the phone's header.
struct PhoneBadge: Identifiable {
    let id: String
    /// What it says in full: always what VoiceOver reads, and what the
    /// details it opens show.
    let label: String
    /// What it says where the full label does not fit.
    var short: String?
    let color: Color
    var pulsing = false
    /// The details a tap opens: nil for a badge that only says something.
    var opens: StatusSheet?

    static func gateway(_ state: ConnectionState) -> PhoneBadge {
        func badge(_ label: String, short: String? = nil, _ color: Color, pulsing: Bool = false) -> PhoneBadge {
            PhoneBadge(id: "gateway", label: label, short: short, color: color, pulsing: pulsing, opens: .gateway)
        }
        switch state {
        case .online: return badge("Online", Theme.ok)
        case .connecting: return badge("Connecting", Theme.info, pulsing: true)
        // The reasons are sentences, up to a line and a half of them.
        case .retrying(let reason): return badge(reason, short: "Offline", Theme.warn, pulsing: true)
        case .failed(let reason): return badge(reason, short: "Not connected", Theme.crit)
        case .idle: return badge("Standby", Theme.dim)
        }
    }
}

/// The phone's header: the avatar, the name and the date over the status
/// badges, and the corner icons. It is never wider than it is given: a
/// header that is pushes the whole page, and the gear, off the screen. The
/// avatar and the icons keep their size, and what is between them gives way.
struct PhoneHeaderRow<Avatar: View, Icons: View>: View {
    let name: String
    let badges: [PhoneBadge]
    let presence: String
    let presenceColor: Color
    /// Opens a badge's details: nil on a wall display, which has no controls.
    var open: ((StatusSheet) -> Void)?
    @ViewBuilder var avatar: Avatar
    @ViewBuilder var icons: Icons

    var body: some View {
        HStack(spacing: 10) {
            avatar
            VStack(alignment: .leading, spacing: 4) {
                title
                status
            }
            Spacer(minLength: 4)
            icons
        }
    }

    /// The date goes when there is no room for it beside the name.
    private var title: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                nameLabel
                HUDLabel(text: "\u{00B7}", color: Theme.ghost, size: 13)
                Ticking(every: 60) { now in
                    HUDLabel(
                        text: now.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
                            .replacingOccurrences(of: ",", with: ""),
                        color: Theme.dim, size: 9)
                        .fixedSize()
                }
            }
            nameLabel
        }
    }

    private var nameLabel: some View {
        HUDLabel(text: name, color: Theme.text, size: 13)
    }

    /// The badges, then what the avatar is doing in words when there is
    /// room. The words go first; then the badges say it shorter; then they
    /// draw closer, in slightly smaller letters where they must; then they go
    /// one under the other, smaller still, and one too long even so is cut
    /// short.
    private var status: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                pills(short: false)
                HUDLabel(text: presence, color: presenceColor, size: 10)
                    .fixedSize()
                    // Not animated, for the reason `RootView.presence` gives.
            }
            HStack(spacing: 8) { pills(short: false) }
            HStack(spacing: 8) { pills(short: true) }
            Squeezed(least: 0.87) { HStack(spacing: 4) { pills(short: true, tight: true) } }
            VStack(alignment: .leading, spacing: 8) { pills(short: true, tight: true) }
        }
    }

    /// The size of a pill to see and of a finger to touch: the hit area
    /// reaches past the pill above and below, so the header is no taller
    /// for it.
    private func pills(short: Bool, tight: Bool = false) -> some View {
        ForEach(badges) { badge in
            let pill = StatusPill(
                label: badge.label, shown: short ? badge.short : nil, color: badge.color, pulsing: badge.pulsing,
                minHeight: Theme.pillTarget, tight: tight)
            if let open, let sheet = badge.opens {
                let reach: CGFloat = badges.count > 1 && short ? 4 : 8
                Button { open(sheet) } label: {
                    pill
                        .padding(.vertical, reach)
                        .contentShape(Rectangle())
                        .padding(.vertical, -reach)
                }
                .buttonStyle(.plain)
                .accessibilityHint(sheet == .gateway ? "Show gateway details" : "Show tailnet details")
            } else {
                pill
            }
        }
    }
}

/// Says it needs only `least` of its content's width, and gives the content
/// what there is: `ViewThatFits` then takes a row that fits once its letters
/// shrink a little, which by itself it never does.
private struct Squeezed: Layout {
    let least: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let content = subviews.first else { return .zero }
        let whole = content.sizeThatFits(.unspecified)
        guard let width = proposal.width else { return CGSize(width: whole.width * least, height: whole.height) }
        return content.sizeThatFits(ProposedViewSize(width: min(width, whole.width), height: proposal.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}
