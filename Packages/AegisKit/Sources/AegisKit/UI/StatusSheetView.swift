import AegisCore
import SwiftUI

/// Which connection's details are open: the gateway's or the tailnet's.
public enum StatusSheet: Equatable, Sendable {
    case gateway
    case tailnet
}

/// What this device knows about a connection, opened from its status badge
/// and laid over the window like Config. It only reads: changes are made in
/// Config, which each sheet can open.
struct StatusSheetView: View {
    @ObservedObject var model: AppModel
    let sheet: StatusSheet

    @Environment(\.openURL) private var openURL

    var body: some View {
        ZStack {
            Theme.void.opacity(0.82).ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { close() }
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    HUDLabel(text: sheet == .gateway ? "Gateway" : "Tailnet", color: Theme.accent, size: 12)
                    Spacer()
                    HUDButton(title: "Close", tint: Theme.dim) { close() }
                }
                switch sheet {
                case .gateway: gatewayPanels
                case .tailnet: tailnetPanel
                }
                HStack(spacing: 10) {
                    if sheet == .gateway {
                        HUDButton(title: "Reconnect") {
                            model.disconnect()
                            model.connect()
                        }
                    }
                    HUDButton(title: "Open Config", tint: Theme.dim) {
                        close()
                        model.showSettings = true
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
            // Escape closes it.
            .background(
                Button("Close") { close() }
                    .keyboardShortcut(.cancelAction)
                    .opacity(0)
                    .frame(width: 0, height: 0)
                    .accessibilityHidden(true))
        }
        .transition(.opacity)
    }

    private func close() { model.statusSheet = nil }

    // MARK: Gateway

    @ViewBuilder
    private var gatewayPanels: some View {
        let endpoint = model.settings.endpoint
        HUDPanel(title: "Connection") {
            row("Status", gateway.text, gateway.color)
            row("Address", endpoint.baseURL.isEmpty ? "not set" : endpoint.baseURL, selectable: true)
            row("Route", endpoint.useTailnet ? "through the embedded tailnet" : "direct")
            row("Access token", model.hasToken ? "stored" : "none", model.hasToken ? Theme.text : Theme.warn)
            if endpoint.pinnedFingerprint.isEmpty {
                row("Certificate", "trusted by this device's authorities")
            } else {
                row("Certificate", "pinned")
                Text(CertificateFingerprint.display(endpoint.pinnedFingerprint))
                    .font(Theme.mono(10)).foregroundStyle(Theme.dim)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if case .running(let address) = model.tailnet {
                row("Tailnet", address ?? "connected", Theme.accent)
            }
        }
        HUDPanel(title: "This device") {
            row("Client", "\(AppModel.clientName) \(AppModel.clientVersion)")
            row("Session", model.sessionKey ?? "none yet", selectable: true)
            row("Home screen", homeStatus)
            row("Canvas", canvasStatus)
        }
    }

    private var gateway: (text: String, color: Color) {
        switch model.connection {
        case .online: return ("online", Theme.ok)
        case .connecting: return ("connecting", Theme.info)
        case .retrying(let reason): return (reason, Theme.warn)
        case .failed(let reason): return (reason, Theme.crit)
        case .idle: return ("standby", Theme.dim)
        }
    }

    /// Whether the tiles on screen are the gateway's current ones or the
    /// copy this device kept from last time.
    private var homeStatus: String {
        let count = model.home.widgets.count
        let tiles = count == 1 ? "1 tile" : "\(count) tiles"
        if model.home.rev > 0 { return "in sync, \(tiles)" }
        return count == 0 ? "nothing saved yet" : "from last session, \(tiles)"
    }

    /// The gateway keeps a canvas in memory with the conversation, so a
    /// gateway restart or a new conversation leaves none until the agent
    /// draws again.
    private var canvasStatus: String {
        guard model.surface.canvas != nil else { return "nothing drawn" }
        return model.canvasPresented ? "open" : "closed"
    }

    // MARK: Tailnet

    @ViewBuilder
    private var tailnetPanel: some View {
        let settings = model.settings.tailnet
        HUDPanel(title: "This device on the tailnet") {
            row("Status", tailnet.text, tailnet.color)
            if case .running(let address) = model.tailnet {
                row("Address", address ?? "not reported", Theme.accent, selectable: true)
            }
            row("Device name", settings.hostName.isEmpty ? "aegis" : settings.hostName, selectable: true)
            row("Control server", settings.controlURL.isEmpty ? "Tailscale" : settings.controlURL, selectable: true)
            row("Gateway", model.settings.endpoint.useTailnet ? "reached through this tailnet" : "reached directly")
            if case .needsLogin(let url) = model.tailnet {
                HUDButton(title: "Approve this device", tint: Theme.warn, prominent: true) { openURL(url) }
            }
        }
        Text("Aegis is its own device on the tailnet, separate from the Tailscale app. Peers, key expiry and access rules are in the tailnet's admin console.")
            .font(Theme.body(11)).foregroundStyle(Theme.dim)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var tailnet: (text: String, color: Color) {
        switch model.tailnet {
        case .off: return ("off", Theme.dim)
        case .unavailable: return ("not in this build", Theme.dim)
        case .starting: return ("starting", Theme.info)
        case .needsLogin: return ("needs approval", Theme.warn)
        case .running: return ("connected", Theme.ok)
        case .failed(let reason): return (reason, Theme.crit)
        }
    }

    // MARK: Rows

    @ViewBuilder
    private func row(_ key: String, _ value: String, _ color: Color = Theme.text, selectable: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            HUDLabel(text: key, color: Theme.faint, size: 10)
            Spacer(minLength: 12)
            if selectable {
                valueText(value, color).textSelection(.enabled)
            } else {
                valueText(value, color)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func valueText(_ value: String, _ color: Color) -> some View {
        Text(value)
            .font(Theme.mono(12))
            .foregroundStyle(color)
            .multilineTextAlignment(.trailing)
            .fixedSize(horizontal: false, vertical: true)
    }
}
