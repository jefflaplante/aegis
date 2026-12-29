import AegisCore
import AegisScene
import SwiftUI

/// The question an invite asks before anything is sent: this server, yes
/// or no. Links can come from anyone, so it shows the address itself and
/// what a yes replaces.
struct InviteView: View {
    @ObservedObject var model: AppModel
    let pending: PendingInvite

    var body: some View {
        PickerBackdrop(close: { model.closeInvite() }) {
            PickerPanel(heading: "Invite", close: { model.closeInvite() }) {
                VStack(alignment: .leading, spacing: 12) {
                    if let invite = pending.invite {
                        line("Connect Aegis to this Conduit server?", Theme.text)
                        Text(verbatim: invite.shownAddress)
                            .font(Theme.mono(14)).foregroundStyle(Theme.accent)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                        line("Say yes only if someone you know runs it and gave you this invite. What you write and say in Aegis goes to it.", Theme.dim)
                        if !pending.spent, let old = model.inviteReplaces {
                            line(
                                old == invite.address.host
                                    ? "Aegis is connected to this server already. It will sign in as the person the invite is for instead, and the access token it has now is removed from this device."
                                    : "Aegis will leave \(old), and its access token is removed from this device.", Theme.warn)
                        }
                    }
                    if let problem = pending.problem { line(problem, Theme.warn) }
                    if pending.connecting, case .needsLogin(let url) = model.tailnet {
                        Link("Sign in to the tailnet", destination: url).font(Theme.body(12))
                    }
                    if pending.invite != nil, !pending.spent {
                        HStack {
                            Spacer()
                            HUDButton(
                                title: pending.connecting ? "Connecting\u{2026}" : "Connect", prominent: true,
                                enabled: !pending.connecting
                            ) { model.acceptInvite() }
                        }
                    }
                }
            }
        }
    }

    private func line(_ text: String, _ color: Color) -> some View {
        Text(verbatim: text).font(Theme.body(12)).foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
    }
}
