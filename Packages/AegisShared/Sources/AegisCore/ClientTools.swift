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
    /// True: when this device is not connected, the gateway keeps a call
    /// and sends it the next time the app connects. For things still worth
    /// doing later.
    public var queue: Bool?
    public var params: [ClientNode.Prop]

    public init(
        name: String, summary: String, notes: String? = nil, deliver: String? = nil, queue: Bool = false,
        params: [ClientNode.Prop]
    ) {
        self.name = name
        self.summary = summary
        self.notes = notes
        self.deliver = deliver
        self.queue = queue ? true : nil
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
                + "what to do in the body. The result says per device whether it was shown. A device "
                + "whose app is not open is not connected: it is queued and shown when the app is next "
                + "opened, so for something urgent also use another channel.",
            deliver: "all",
            queue: true,
            params: [
                ClientNode.Prop("title", .string, required: true),
                ClientNode.Prop("body", .text),
                ClientNode.Prop("level", .enum, values: NotifyLevel.allCases.map(\.rawValue)),
            ]),
    ]
}

/// The calls this device has already carried out, by id. The gateway
/// delivers a kept call at least once: one it sent while the app was being
/// suspended may have been shown without the answer getting back, and
/// comes again under the same id. The newest ids are remembered across
/// launches.
public struct SeenCalls: Equatable, Sendable {
    public static let limit = 60
    public private(set) var ids: [String]

    public init(ids: [String] = []) { self.ids = Array(ids.suffix(Self.limit)) }

    /// Records the id. False when it was already there: skip the call.
    public mutating func insert(_ id: String) -> Bool {
        guard !id.isEmpty else { return true }
        if ids.contains(id) { return false }
        ids.append(id)
        if ids.count > Self.limit { ids.removeFirst(ids.count - Self.limit) }
        return true
    }
}

/// A `client_call` frame: the gateway asks this app to run a declared tool.
public struct ClientCallIn: Decodable, Equatable, Sendable {
    public var callID: String
    public var tool: String
    public var args: [String: JSONValue]?
    /// Set on a call the gateway kept while this device was away: when the
    /// agent made it (RFC 3339).
    public var queuedAt: String?

    enum CodingKeys: String, CodingKey {
        case tool, args
        case callID = "call_id"
        case queuedAt = "queued_at"
    }

    /// `queuedAt` as a date, to the second. The gateway writes up to nine
    /// fractional digits, which the system's parser does not promise to
    /// read, so the fraction is dropped first.
    public var queuedDate: Date? {
        guard let queuedAt else { return nil }
        let whole = queuedAt.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
        return ISO8601DateFormatter().date(from: whole)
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
    /// When it arrived on this device.
    public var at: Date
    /// When the agent sent it, for one that waited for this device to
    /// connect; nil for one shown as it was sent.
    public var sentAt: Date?

    public init(
        id: String = UUID().uuidString, title: String, body: String, level: ClientTool.NotifyLevel,
        at: Date = Date(), sentAt: Date? = nil
    ) {
        self.id = id
        self.title = title
        self.body = body
        self.level = level
        self.at = at
        self.sentAt = sentAt
    }

    /// "sent 2 hours ago" for one that waited; nil for a fresh one.
    public func lateness(now: Date = Date()) -> String? {
        guard let sentAt, now.timeIntervalSince(sentAt) >= 60 else { return nil }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .full
        return "sent " + formatter.localizedString(for: sentAt, relativeTo: now)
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
