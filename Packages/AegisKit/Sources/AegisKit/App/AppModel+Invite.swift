import AegisCore
import Foundation

/// An invite that was opened, until it is accepted or closed.
struct PendingInvite: Equatable {
    /// Nil when the link could not be read.
    var invite: GatewayInvite?
    var connecting = false
    var problem: String?
    /// Trying this one again cannot help.
    var spent = false
}

/// Invites: a link or QR code from `conduit member invite`, opened from
/// outside the app or pasted in Config.
extension AppModel {
    /// Shows what an invite link would do. False when the link is
    /// something else. Nothing is sent or changed yet.
    @discardableResult
    public func openInvite(_ url: URL) -> Bool {
        guard GatewayInvite.isInvite(url) else { return false }
        openInvite(GatewayInvite(url: url))
        return true
    }

    /// The same for a pasted link; nil is one that cannot be read.
    func openInvite(_ invite: GatewayInvite?) {
        guard pendingInvite?.connecting != true else { return }
        var pending = PendingInvite(invite: invite)
        if let invite {
            if demoActive {
                pending = PendingInvite(problem: "This is the demo. Quit Aegis to leave it, then open the invite again.")
            } else if Self.endpoint(of: invite).isCleartextOffDevice {
                pending = PendingInvite(problem: "This invite's address is not encrypted (http), so Aegis will not use it. Ask for one with an https address.")
            } else if invite.tailnet, !TailnetManager.isSupported {
                pending = PendingInvite(problem: "This invite goes through a tailnet, which this build of Aegis cannot join.")
            }
        } else {
            pending.problem = "This invite is not complete. Open the whole link, or ask for a new one."
        }
        pendingInvite = pending
    }

    func closeInvite() {
        guard pendingInvite?.connecting != true else { return }
        pendingInvite = nil
    }

    static func endpoint(of invite: GatewayInvite) -> Endpoint {
        var endpoint = Endpoint(baseURL: invite.address.absoluteString, useTailnet: invite.tailnet)
        endpoint.pinnedFingerprint = invite.pin ?? ""
        return endpoint
    }

    /// The gateway an invite would replace, or nil.
    var inviteReplaces: String? {
        guard isConfigured, let base = settings.endpoint.normalizedBase else { return nil }
        return base.host
    }

    /// The person said yes: exchanges the code and signs in with what
    /// comes back. The settings change only once there is a token.
    func acceptInvite() {
        guard let invite = pendingInvite?.invite, pendingInvite?.connecting == false,
              pendingInvite?.spent == false else { return }
        pendingInvite?.connecting = true
        pendingInvite?.problem = nil
        // One node at a time: the connection there is now may want
        // another, or none.
        if invite.tailnet { disconnect() }
        let node = settings.tailnet
        Task { [weak self] in
            do {
                var configuration = URLSessionConfiguration.ephemeral
                if invite.tailnet {
                    await TailnetManager.shared.onStatus { [weak self] status in
                        Task { @MainActor in self?.noteTailnet(status) }
                    }
                    configuration = try await TailnetManager.shared.start(
                        hostName: node.hostName, controlURL: node.controlURL, authKey: Keychain.read(.tailnetAuthKey))
                }
                let granted = try await InviteExchange(configuration: configuration)(invite)
                self?.inviteGranted(invite, token: granted.token)
            } catch {
                self?.inviteFailed(invite, error)
            }
        }
    }

    private func inviteGranted(_ invite: GatewayInvite, token: String) {
        var next = settings
        next.endpoint = Self.endpoint(of: invite)
        pendingInvite = nil
        showSettings = false
        applySettings(next, token: token, tailnetAuthKey: nil, pinGiven: true)
    }

    private func inviteFailed(_ invite: GatewayInvite, _ error: Error) {
        pendingInvite?.connecting = false
        pendingInvite?.problem = error.localizedDescription
        pendingInvite?.spent = error as? InviteExchange.Failure == .spent
        if invite.tailnet, isConfigured { connect() }
    }
}
