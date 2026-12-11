import AegisCore
import Foundation
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

/// Carrying out the tools this app declared to the gateway
/// (`ClientTool.catalog`). A call arrives as a `client_call` frame and is
/// answered with `client_result`, saying what was actually done: the agent
/// decides from that whether it has to reach the user another way.
extension AppModel {
    struct ClientToolOutcome {
        var ok: Bool
        var text: String?
        var error: String?
    }

    private static let seenCallsKey = "aegis.device.seenCalls"

    func handleClientCall(_ call: ClientCallIn) {
        // A repeat of a call already carried out (see SeenCalls): say so,
        // do nothing.
        var seen = SeenCalls(ids: UserDefaults.standard.stringArray(forKey: Self.seenCallsKey) ?? [])
        guard seen.insert(call.callID) else {
            Task { @MainActor [weak self] in
                try? await self?.gateway?.send(
                    ClientResultOut(callID: call.callID, ok: true, text: "already done", error: nil))
            }
            return
        }
        UserDefaults.standard.set(seen.ids, forKey: Self.seenCallsKey)
        Task { @MainActor [weak self] in
            guard let self else { return }
            let outcome = await self.runClientTool(call)
            try? await self.gateway?.send(
                ClientResultOut(callID: call.callID, ok: outcome.ok, text: outcome.text, error: outcome.error))
        }
    }

    func runClientTool(_ call: ClientCallIn) async -> ClientToolOutcome {
        switch call.tool {
        case "notify": return await notify(call)
        default:
            return ClientToolOutcome(ok: false, error: "this version of the app has no tool named \(call.tool)")
        }
    }

    // MARK: notify

    private func notify(_ call: ClientCallIn) async -> ClientToolOutcome {
        let title = (call.string("title") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return ClientToolOutcome(ok: false, error: "title is empty") }
        let body = (call.string("body") ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let level = call.string("level").flatMap(ClientTool.NotifyLevel.init(rawValue:)) ?? .important

        // In the app: a banner that stays until dismissed.
        // One the gateway kept while this device was away says when it was
        // sent.
        let item = AttentionItem(title: title, body: body, level: level, sentAt: call.queuedDate)
        attention = AttentionItem.adding(item, to: attention)
        if let lifetime = attention.first?.lifetime {
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: UInt64((lifetime + 0.5) * 1_000_000_000))
                guard let self else { return }
                self.attention = AttentionItem.live(self.attention)
            }
        }

        // Outside the app: the system's own notification.
        let late = item.lateness().map { "(\($0)) " } ?? ""
        let posted = await SystemNotifier.shared.post(title: "\(assistantName): \(title)", body: late + body)
        #if os(macOS)
        if level != .info {
            NSApp.requestUserAttention(level == .critical ? .criticalRequest : .informationalRequest)
        }
        let inFront = NSApp.isActive
        #elseif os(iOS)
        let inFront = UIApplication.shared.applicationState == .active
        #else
        let inFront = true
        #endif

        if posted { return ClientToolOutcome(ok: true, text: "shown as a system notification and in the app") }
        if inFront { return ClientToolOutcome(ok: true, text: "shown in the app, which is in front; system notifications are off for it") }
        return ClientToolOutcome(
            ok: false,
            error: "system notifications are turned off for the app on this device and it is not in front, so the user has probably not seen it")
    }

    /// The user has seen it.
    public func dismissAttention(_ id: String) {
        attention.removeAll { $0.id == id }
    }

    public func dismissAllAttention() {
        attention.removeAll()
    }

    /// Demo only (`--demo-notify`): one notification of each level, as the
    /// assistant would send them. Invented.
    func loadDemoNotifications() {
        attention = [
            AttentionItem(
                title: "Water under the kitchen sink",
                body: "The leak sensor tripped two minutes ago. The main valve is still open.", level: .critical),
            AttentionItem(title: "Garage door has been open for 40 minutes", body: "Nobody is home.", level: .important),
            AttentionItem(title: "Laundry is done", body: "", level: .info),
        ]
    }
}
