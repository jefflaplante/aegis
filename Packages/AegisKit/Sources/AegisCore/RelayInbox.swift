import Foundation

/// One relayed message as the app keeps it: a notice from a person in the
/// household, passed on by their assistant. Never part of a conversation.
public struct RelayNotice: Identifiable, Equatable, Sendable {
    public let id: String
    /// The sender's id, for muting ("member" when names are hidden).
    public var from: String
    public var fromName: String
    public var agent: String
    /// Exactly what the sender confirmed, cleaned for display.
    public var text: String
    /// When it was sent, as the gateway said (RFC 3339).
    public var at: String?
    public var receivedAt: Date
    public var read = false

    /// "Message from Ana": what a system notification and VoiceOver say.
    /// Never the text, which someone else wrote and is shown in the app
    /// only.
    public var summary: String {
        let name = HouseholdText.line(fromName, limit: 40)
        return "Message from \(name.isEmpty ? "someone in the household" : name)"
    }

    /// "Message from Ana via Rex".
    public var heading: String {
        let name = HouseholdText.line(fromName, limit: 40)
        let via = HouseholdText.line(agent, limit: 40)
        return "Message from \(name.isEmpty ? "someone in the household" : name) via \(via.isEmpty ? "their assistant" : via)"
    }
}

/// What came of a mute or unmute this app sent.
public struct RelayMuteOutcome: Equatable, Sendable {
    public var sender: String
    public var muted: Bool
    public var ok: Bool
    public var notice: String
}

/// The relay notices of this run of the app, newest first, held in memory
/// only, and the senders muted.
///
/// A notice is shown as a notice (a banner and this inbox), never inserted
/// into a thread and never sent anywhere. Muting sends `relay_mute` with
/// the sender's handle; the gateway keeps the mute and stops delivering
/// that sender's messages. A current gateway sends the whole list of mutes
/// (`relay_mutes`) after the hello and after every change, from any
/// device: then `mutedList` is the truth. An older gateway sends none, and
/// `muted` holds only the senders muted or unmuted from this device since
/// the app started.
public struct RelayInbox: Equatable, Sendable {
    /// The most notices kept.
    public static let limit = 20

    public private(set) var notices: [RelayNotice] = []
    public private(set) var muted: Set<String> = []
    /// The gateway's list of muted senders; nil from a gateway that does
    /// not send one.
    public private(set) var mutedList: [RelayMutesIn.Muted]?
    /// Mutes and unmutes in flight, by request id.
    public private(set) var pendingMutes: [String: RelayMuteOut] = [:]

    public init() {}

    public var unreadCount: Int { notices.filter { !$0.read }.count }

    /// The newest notice not read yet: what the banner shows.
    public var banner: RelayNotice? { notices.first { !$0.read } }

    public mutating func reset() { self = RelayInbox() }

    /// A `relay_notice`. Returns the notice as kept; nil when it has no
    /// text to show.
    @discardableResult
    public mutating func receive(_ frame: RelayNoticeIn, id: String = UUID().uuidString, now: Date = Date()) -> RelayNotice? {
        let text = HouseholdText.block(frame.text, limit: 2_000)
        guard !text.isEmpty else { return nil }
        let notice = RelayNotice(
            id: id, from: frame.from, fromName: frame.fromName, agent: frame.agent,
            text: text, at: frame.at, receivedAt: now)
        notices.insert(notice, at: 0)
        if notices.count > Self.limit { notices.removeLast(notices.count - Self.limit) }
        return notice
    }

    public mutating func markRead(_ id: String) {
        guard let index = notices.firstIndex(where: { $0.id == id }) else { return }
        notices[index].read = true
    }

    public mutating func markAllRead() {
        for index in notices.indices { notices[index].read = true }
    }

    public mutating func remove(_ id: String) {
        notices.removeAll { $0.id == id }
    }

    /// Whether a sender can be muted by id. "member" stands for any member
    /// when names are hidden, and the gateway cannot resolve it.
    public static func canMute(_ sender: String) -> Bool {
        let id = sender.trimmingCharacters(in: .whitespaces)
        return !id.isEmpty && id != "member"
    }

    public func isMuted(_ sender: String) -> Bool {
        if let mutedList { return mutedList.contains { $0.sender == sender } }
        return muted.contains(sender)
    }

    /// `relay_mutes`: the whole list, replacing what was held.
    public mutating func applyMutes(_ frame: RelayMutesIn) {
        mutedList = frame.mutes
        muted = Set(frame.mutes.map(\.sender))
    }

    /// Whether a mute or unmute of this sender is in flight.
    public func isChangingMute(_ sender: String) -> Bool {
        pendingMutes.values.contains { $0.sender == sender }
    }

    /// The frame to send to mute (or unmute) `sender`; nil when it cannot
    /// be muted or a change for it is in flight.
    public mutating func beginMute(_ sender: String, muted: Bool, requestID: String) -> RelayMuteOut? {
        guard Self.canMute(sender), !isChangingMute(sender), !requestID.isEmpty else { return nil }
        let frame = RelayMuteOut(requestID: requestID, sender: sender, muted: muted)
        pendingMutes[requestID] = frame
        return frame
    }

    /// `shared_result` for a mute. Nil when the request id is not ours.
    public mutating func received(_ result: SharedResultIn) -> RelayMuteOutcome? {
        guard let sent = pendingMutes.removeValue(forKey: result.requestID) else { return nil }
        let listed = mutedList?.first { $0.sender == sent.sender }?.name
        let name = HouseholdText.line(notices.first { $0.from == sent.sender }?.fromName ?? listed ?? "", limit: 40)
        let who = name.isEmpty ? "that sender" : name
        if result.ok {
            if sent.muted { muted.insert(sent.sender) } else { muted.remove(sent.sender) }
            // Until the gateway's next list says the same.
            if mutedList != nil {
                mutedList?.removeAll { $0.sender == sent.sender }
                if sent.muted { mutedList?.append(RelayMutesIn.Muted(sender: sent.sender, name: name)) }
            }
            return RelayMuteOutcome(
                sender: sent.sender, muted: sent.muted, ok: true,
                notice: sent.muted ? "Messages from \(who) are muted." : "Messages from \(who) are no longer muted.")
        }
        let action = sent.muted ? "mute" : "unmute"
        let reason: String
        switch result.code {
        case "not_found": reason = "the gateway does not know that sender"
        case "not_allowed": reason = "this connection may not change mutes"
        default: reason = "the household space is unavailable right now"
        }
        return RelayMuteOutcome(
            sender: sent.sender, muted: sent.muted, ok: false, notice: "Could not \(action) \(who): \(reason).")
    }

    /// No answer in time.
    public mutating func expire(requestID: String) {
        pendingMutes.removeValue(forKey: requestID)
    }

    /// The connection dropped: no answer will come.
    public mutating func connectionLost() {
        pendingMutes = [:]
    }
}
