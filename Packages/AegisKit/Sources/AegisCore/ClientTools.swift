import Foundation

/// Something the agent can do through this app, declared to the gateway.
///
/// Like `ClientNode`, the list goes out in `client_hello`. Conduit keeps
/// it, tells the agent about it through its Device tool, checks a call's
/// arguments against the declaration and sends the call here as a
/// `client_call` frame; the app answers with `client_result`. The gateway
/// does not know what a tool does, so adding one is a change to this app
/// only: declare it here and carry it out in `AppModel.runClientTool`.
public struct ClientTool: Codable, Equatable, Sendable {
    public var name: String
    /// One line for the agent's list of device tools (100 characters at most).
    public var summary: String
    /// How to use it, shown when the agent asks (600 at most).
    public var notes: String?
    /// "all": a call goes to every connected device that offers the tool.
    /// "one" (or nil): to one of them.
    public var deliver: String?
    public var params: [ClientNode.Prop]

    public init(name: String, summary: String, notes: String? = nil, deliver: String? = nil, params: [ClientNode.Prop]) {
        self.name = name
        self.summary = summary
        self.notes = notes
        self.deliver = deliver
        self.params = params
    }

    /// How much a notification should interrupt.
    public enum NotifyLevel: String, CaseIterable, Sendable {
        /// Worth knowing; shown quietly and cleared after a while.
        case info
        /// Should be seen soon; stays until dismissed.
        case important
        /// Needs the user now; stays, and asks for attention.
        case critical
    }

    /// The tools this build offers. Sent in `client_hello`.
    public static let catalog: [ClientTool] = [
        ClientTool(
            name: "notify",
            summary: "get the user's attention with a notification on their Mac and phone",
            notes: "Shows a system notification and a banner in the app on every connected device. "
                + "level: info for something worth knowing, important for something to see soon, "
                + "critical only when the user must act now. Keep the title under ten words and put "
                + "what to do in the body. The result says per device whether it was shown; a phone "
                + "whose app is not open is not connected and gets nothing.",
            deliver: "all",
            params: [
                ClientNode.Prop("title", .string, required: true),
                ClientNode.Prop("body", .text),
                ClientNode.Prop("level", .enum, values: NotifyLevel.allCases.map(\.rawValue)),
            ]),
    ]
}

/// A `client_call` frame: the gateway asks this app to run a declared tool.
public struct ClientCallIn: Decodable, Equatable, Sendable {
    public var callID: String
    public var tool: String
    public var args: [String: JSONValue]?

    enum CodingKeys: String, CodingKey {
        case tool, args
        case callID = "call_id"
    }

    public func string(_ key: String) -> String? { args?[key]?.stringValue }
}

/// The app's answer to a `client_call`.
public struct ClientResultOut: Encodable, Sendable {
    public let type = "client_result"
    public var callID: String
    public var ok: Bool
    /// What was done, for the agent.
    public var text: String?
    /// Why not, when `ok` is false.
    public var error: String?

    enum CodingKeys: String, CodingKey {
        case type, ok, text, error
        case callID = "call_id"
    }

    public init(callID: String, ok: Bool, text: String? = nil, error: String? = nil) {
        self.callID = callID
        self.ok = ok
        self.text = text
        self.error = error
    }
}

/// Something the agent asked the user to look at, shown in the app until
/// dismissed (or, for `info`, until it expires).
public struct AttentionItem: Identifiable, Equatable, Sendable {
    public let id: String
    public var title: String
    public var body: String
    public var level: ClientTool.NotifyLevel
    public var at: Date

    public init(id: String = UUID().uuidString, title: String, body: String, level: ClientTool.NotifyLevel, at: Date = Date()) {
        self.id = id
        self.title = title
        self.body = body
        self.level = level
        self.at = at
    }

    /// How long it stays without being dismissed; nil = until dismissed.
    public var lifetime: TimeInterval? { level == .info ? 60 : nil }

    /// The newest first, and no more than the app keeps.
    public static func adding(_ item: AttentionItem, to items: [AttentionItem], limit: Int = 20) -> [AttentionItem] {
        Array(([item] + items).prefix(limit))
    }

    /// Without the items whose time is up.
    public static func live(_ items: [AttentionItem], now: Date = Date()) -> [AttentionItem] {
        items.filter { item in
            guard let lifetime = item.lifetime else { return true }
            return now.timeIntervalSince(item.at) < lifetime
        }
    }
}
