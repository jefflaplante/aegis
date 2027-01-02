import AegisCore
import AegisScene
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
    /// The gateway's own report, read while the gateway sheet is open.
    @State private var status: GatewayStatus?
    @State private var statusFailure: GatewayStatusFailure?

    var body: some View {
        ZStack {
            Theme.void.opacity(0.82).ignoresSafeArea()
            ScrollView(.vertical, showsIndicators: false) {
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
                            // From scratch: a fresh tailnet node too.
                            HUDButton(title: "Reconnect") { model.reviveConnection() }
                        }
                        HUDButton(title: "Open Config", tint: Theme.dim) {
                            close()
                            model.showSettings = true
                        }
                    }
                }
                .padding(20)
                .frame(maxWidth: 520)
                // A click on the sheet itself is not a click outside it.
                .contentShape(Rectangle())
                .onTapGesture {}
                .frame(maxWidth: .infinity)
                // A click beside the sheet closes it.
                .contentShape(Rectangle())
                .onTapGesture { close() }
            }
            // Escape closes it.
            .background(
                Button("Close") { close() }
                    .keyboardShortcut(.cancelAction)
                    .opacity(0)
                    .frame(width: 0, height: 0)
                    .accessibilityHidden(true))
        }
        .transition(.opacity)
        // Ask the gateway about itself now and every few seconds while this
        // is open; the task ends when the sheet closes.
        .task(id: sheet) {
            guard sheet == .gateway else { return }
            while !Task.isCancelled {
                switch await model.loadGatewayStatus() {
                case .success(let report):
                    status = report
                    statusFailure = nil
                case .failure(let failure):
                    statusFailure = failure
                    // A gateway without the endpoint will not grow one.
                    if failure == .unsupported || failure == .forbidden { return }
                }
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }

    private func close() { model.statusSheet = nil }

    // MARK: The gateway's own report

    @ViewBuilder
    private var hostPanels: some View {
        if let status {
            let checks = status.checks ?? []
            HUDPanel(title: "Health", trailing: status.status, tint: stateColor(worst(checks))) {
                if checks.isEmpty {
                    Text("The gateway reported no checks (host readings are Linux only).")
                        .font(Theme.body(11)).foregroundStyle(Theme.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(checks) { check in
                    row(check.name.capitalized, check.detail ?? check.state, stateColor(check.state))
                }
            }
            HUDPanel(title: "Gateway host") {
                if let version = status.build?.version { row("Conduit", version, selectable: true) }
                if let tools = status.tools, !tools.isEmpty { row("Built with", tools.joined(separator: ", ")) }
                if let up = GatewayStatus.duration(status.uptimeSeconds) { row("Gateway up", up) }
                if let host = status.host {
                    if let name = host.hostname { row("Host", name, selectable: true) }
                    if let kernel = host.kernel ?? host.os { row("Kernel", kernel) }
                    if let up = GatewayStatus.duration(host.uptimeSeconds) { row("Host up", up) }
                }
                if let load = status.loadLine { row("Load", load) }
                if let memory = status.memoryLine { row("Memory", memory) }
                if let disk = status.diskLine { row("Disk", disk) }
            }
            HUDPanel(title: "Activity") {
                if let sessions = status.sessions {
                    row("Sessions", "\(sessions.processing ?? 0) working · \(sessions.active ?? 0) active · \(sessions.total ?? 0) total")
                }
                if let requests = status.requests {
                    row(
                        "Turns", "\(requests.completed ?? 0) done · \(requests.failed ?? 0) failed",
                        (requests.failed ?? 0) > 0 ? Theme.warn : Theme.text)
                }
                if let tokens = status.tokensHourLine { row("AI, last hour", tokens) }
                if let memory = GatewayStatus.bytes(status.process?.memoryBytes) { row("Process memory", memory) }
            }
        } else if let statusFailure {
            Text(statusFailure.message)
                .font(Theme.body(11)).foregroundStyle(Theme.dim)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func worst(_ checks: [GatewayStatus.Check]) -> String {
        if checks.contains(where: { $0.state == "crit" }) { return "crit" }
        return checks.contains { $0.state == "warn" } ? "warn" : "ok"
    }

    private func stateColor(_ state: String) -> Color {
        switch state {
        case "crit": return Theme.crit
        case "warn": return Theme.warn
        default: return Theme.ok
        }
    }

    // MARK: Gateway

    @ViewBuilder
    private var gatewayPanels: some View {
        let endpoint = model.settings.endpoint
        HUDPanel(title: "Connection") {
            row("Status", gateway.text, gateway.color)
            row("Address", endpoint.baseURL.isEmpty ? "not set" : endpoint.baseURL, selectable: true)
            row("Route", model.routeText, model.activeRoute?.kind == .lan(encrypted: false) ? Theme.warn : Theme.text)
            if let route = model.activeRoute, route.kind.isLAN {
                row("Local address", route.endpoint.baseURL, selectable: true)
            }
            row("Access token", model.hasToken ? "stored" : "none", model.hasToken ? Theme.text : Theme.warn)
            // The route's own: the one on the local network is another than
            // the configured address's.
            let pin = model.dialledEndpoint.pinnedFingerprint
            if model.activeRoute?.kind == .lan(encrypted: false) {
                row("Certificate", "none: not encrypted", Theme.warn)
            } else if pin.isEmpty {
                row("Certificate", "trusted by this device's authorities")
            } else {
                row("Certificate", "pinned")
                Text(CertificateFingerprint.display(pin))
                    .font(Theme.mono(10)).foregroundStyle(Theme.dim)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if case .running(let address) = model.tailnet {
                row("Tailnet", address ?? "connected", Theme.accent)
            }
            // How the last return from another app went, for judging the
            // wait on a real device.
            if let last = model.lastReturn {
                row("Last return", last)
            }
        }
        hostPanels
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
            row("Gateway", gatewayRoute)
            if case .needsLogin(let url) = model.tailnet {
                HUDButton(title: "Approve this device", tint: Theme.warn, prominent: true) { openURL(url) }
            }
        }
        Text("Aegis is its own device on the tailnet, separate from the Tailscale app. Peers, key expiry and access rules are in the tailnet's admin console.")
            .font(Theme.body(11)).foregroundStyle(Theme.dim)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var gatewayRoute: String {
        if model.activeRoute?.kind.isLAN == true { return "reached on the local network" }
        return model.settings.endpoint.useTailnet ? "reached through this tailnet" : "reached directly"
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
