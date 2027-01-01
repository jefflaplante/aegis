import Foundation

/// One model the user can switch to with "/model <alias>".
public struct SessionModel: Decodable, Equatable, Sendable, Identifiable {
    public var alias: String
    public var model: String?
    public var provider: String?
    public var current: Bool?
    public var unavailable: Bool?

    public var id: String { alias }

    public init(alias: String, model: String? = nil, provider: String? = nil, current: Bool? = nil, unavailable: Bool? = nil) {
        self.alias = alias
        self.model = model
        self.provider = provider
        self.current = current
        self.unavailable = unavailable
    }
}

/// One slash command the gateway understands. It is run by sending its
/// name (and arguments) as an ordinary chat message.
public struct SessionCommand: Decodable, Equatable, Sendable, Identifiable {
    public var name: String
    public var args: String?
    public var description: String
    /// The command discards something; ask before sending it from a menu.
    public var confirm: Bool?

    public var id: String { name }
    /// True when the command needs something typed after it.
    public var takesArguments: Bool { !(args ?? "").isEmpty }

    public init(name: String, args: String? = nil, description: String, confirm: Bool? = nil) {
        self.name = name
        self.args = args
        self.description = description
        self.confirm = confirm
    }
}

/// The gateway's `session_info` frame: what the session is running on.
public struct SessionInfo: Decodable, Equatable, Sendable {
    public var sessionKey: String?
    public var model: String?
    public var modelIsDefault: Bool?
    public var provider: String?
    public var contextWindow: Int?
    public var contextTokens: Int?
    public var messageCount: Int?
    public var sessionCost: Double?
    public var busy: Bool?
    public var models: [SessionModel]?
    public var commands: [SessionCommand]?
    /// The session's sub-agents. Nil from a gateway that does not report
    /// them; an empty list means there are none.
    public var subagents: [SessionSubAgent]?
    /// The work of the turn in progress: its tasks, its steps. Nil when no
    /// turn works, or from a gateway that does not report it.
    public var run: RunState?
    /// The gateway stops this session's work when no client has had it
    /// open for a while (asked for by a client).
    public var stopOnDisconnect: Bool?
    /// Set once, after the gateway stopped the session's work for that
    /// reason: when it did (RFC 3339).
    public var disconnectStoppedAt: String?

    enum CodingKeys: String, CodingKey {
        case sessionKey = "session_key"
        case model
        case modelIsDefault = "model_is_default"
        case provider
        case contextWindow = "context_window"
        case contextTokens = "context_tokens"
        case messageCount = "message_count"
        case sessionCost = "session_cost"
        case busy, models, commands, subagents, run
        case stopOnDisconnect = "stop_on_disconnect"
        case disconnectStoppedAt = "disconnect_stopped_at"
    }

    public init(
        sessionKey: String? = nil, model: String? = nil, modelIsDefault: Bool? = nil, provider: String? = nil,
        contextWindow: Int? = nil, contextTokens: Int? = nil, messageCount: Int? = nil, sessionCost: Double? = nil,
        busy: Bool? = nil, models: [SessionModel]? = nil, commands: [SessionCommand]? = nil,
        subagents: [SessionSubAgent]? = nil
    ) {
        self.subagents = subagents
        self.sessionKey = sessionKey
        self.model = model
        self.modelIsDefault = modelIsDefault
        self.provider = provider
        self.contextWindow = contextWindow
        self.contextTokens = contextTokens
        self.messageCount = messageCount
        self.sessionCost = sessionCost
        self.busy = busy
        self.models = models
        self.commands = commands
    }
}

/// What the conversation is running on, as the client shows it: the model
/// and how full its context is. Built from `session_info` and kept current
/// by each turn's `stream_end`.
public struct SessionStatus: Equatable, Sendable {
    public var model: String?
    public var provider: String?
    public var contextTokens: Int
    public var contextWindow: Int
    public var models: [SessionModel]
    public var commands: [SessionCommand]

    public init(
        model: String? = nil, provider: String? = nil, contextTokens: Int = 0, contextWindow: Int = 0,
        models: [SessionModel] = [], commands: [SessionCommand] = []
    ) {
        self.model = model
        self.provider = provider
        self.contextTokens = contextTokens
        self.contextWindow = contextWindow
        self.models = models
        self.commands = commands
    }

    /// Takes everything the gateway reported. A frame for another session
    /// is the caller's to filter.
    public mutating func apply(_ info: SessionInfo) {
        model = info.model.flatMap { $0.isEmpty ? nil : $0 }
        provider = info.provider.flatMap { $0.isEmpty ? nil : $0 }
        contextTokens = max(0, info.contextTokens ?? 0)
        contextWindow = max(0, info.contextWindow ?? 0)
        if let models = info.models { self.models = models }
        if let commands = info.commands, !commands.isEmpty { self.commands = commands }
    }

    /// Takes one finished turn's numbers. Fields the gateway left out keep
    /// their value. `contextTokens` is the occupancy the gateway reports;
    /// a turn's prompt-token count is not passed here, because with prompt
    /// caching it is only the uncached part and does not grow with the
    /// conversation.
    public mutating func apply(turnModel: String?, contextTokens occupied: Int?, contextWindow window: Int?) {
        if let turnModel, !turnModel.isEmpty {
            model = turnModel
            for index in models.indices {
                models[index].current = models[index].model == turnModel
            }
        }
        if let occupied, occupied > 0 { contextTokens = occupied }
        if let window, window > 0 { contextWindow = window }
    }

    /// The conversation was cleared: nothing is in the context any more.
    public mutating func contextCleared() { contextTokens = 0 }

    /// The alias the current model goes by, if it has one.
    public var currentAlias: String? {
        if let marked = models.first(where: { $0.current == true }) { return marked.alias }
        guard let model else { return nil }
        // "default" is an alias too, but the specific name reads better.
        let matches = models.filter { $0.model == model }
        return (matches.first { $0.alias != "default" } ?? matches.first)?.alias
    }

    /// A short name for the model: its alias, else the model id without
    /// the provider prefix and date suffix ("claude-sonnet-4-6").
    public var modelLabel: String {
        if let alias = currentAlias { return alias }
        guard let model, !model.isEmpty else { return "model" }
        return Self.shortName(model)
    }

    public static func shortName(_ model: String) -> String {
        var name = model
        if let slash = name.lastIndex(of: "/") { name = String(name[name.index(after: slash)...]) }
        // Drop a trailing date stamp: -20250514 or -2025-05-14.
        let parts = name.split(separator: "-")
        if let last = parts.last, last.count == 8, last.allSatisfy(\.isNumber), parts.count > 1 {
            name = parts.dropLast().joined(separator: "-")
        }
        return name
    }

    /// How full the context is, 0 to 1. Nil until the gateway has reported
    /// a window.
    public var contextFraction: Double? {
        guard contextWindow > 0 else { return nil }
        return min(1, max(0, Double(contextTokens) / Double(contextWindow)))
    }

    /// "42k / 200k" with the window, "42k" without, "200k" before the
    /// first turn.
    public var contextLabel: String {
        switch (contextTokens > 0, contextWindow > 0) {
        case (true, true): return "\(Self.tokens(contextTokens)) / \(Self.tokens(contextWindow))"
        case (true, false): return Self.tokens(contextTokens)
        case (false, true): return "0 / \(Self.tokens(contextWindow))"
        case (false, false): return ""
        }
    }

    /// 0 = fine, 1 = getting full (70%), 2 = nearly full (90%).
    public var contextPressure: Int {
        guard let fraction = contextFraction else { return 0 }
        return fraction >= 0.9 ? 2 : (fraction >= 0.7 ? 1 : 0)
    }

    /// A token count in a few characters: 950, 1.2k, 42k, 1.5M.
    public static func tokens(_ count: Int) -> String {
        let n = max(0, count)
        if n < 1000 { return "\(n)" }
        if n < 10_000 {
            let tenths = (Double(n) / 100).rounded() / 10
            return tenths == tenths.rounded() ? "\(Int(tenths))k" : "\(tenths)k"
        }
        if n < 1_000_000 { return "\(Int((Double(n) / 1000).rounded()))k" }
        let tenths = (Double(n) / 100_000).rounded() / 10
        return tenths == tenths.rounded() ? "\(Int(tenths))M" : "\(tenths)M"
    }
}

/// The second tap on a row that asks "Tap again to confirm" (`/reset`).
public enum ConfirmTap {
    /// A second tap sooner than this after the first is the same gesture
    /// (a double click, a bounce), not an answer to the question.
    public static let minimumGap: TimeInterval = 0.6

    public static func confirms(armedAt: Date, now: Date = Date()) -> Bool {
        now.timeIntervalSince(armedAt) >= minimumGap
    }
}

/// Slash commands on the client side: the list to offer when the gateway
/// has not sent one, and matching what is being typed against it.
public enum SlashCommands {
    /// Used until the gateway sends its own list (an older gateway never
    /// does). These are the commands every Conduit gateway understands.
    public static let fallback: [SessionCommand] = [
        SessionCommand(name: "/model", args: "[alias]", description: "Show or switch the model"),
        SessionCommand(name: "/context", description: "Show context window usage"),
        SessionCommand(name: "/compact", description: "Summarize older messages to free context"),
        SessionCommand(name: "/reset", description: "Clear the conversation and start fresh", confirm: true),
        SessionCommand(name: "/stop", description: "Stop the current operation"),
        SessionCommand(name: "/status", description: "Show session info"),
        SessionCommand(name: "/cost", description: "Show the cost breakdown"),
        SessionCommand(name: "/help", description: "List the commands"),
    ]

    /// True when the text is a slash command rather than a message: a
    /// slash followed by a letter ("/model"), not a path ("/etc/hosts") or
    /// a lone slash.
    public static func isCommand(_ text: String) -> Bool {
        commandName(in: text) != nil
    }

    /// The command word of the text, lowercased ("/model"), or nil.
    public static func commandName(in text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/") else { return nil }
        let word = trimmed.prefix { !$0.isWhitespace }
        let name = word.dropFirst()
        guard !name.isEmpty, name.allSatisfy({ $0.isLetter || $0 == "_" || $0 == "-" }) else { return nil }
        return word.lowercased()
    }

    /// True when something said aloud is a request to stop: "stop",
    /// "cancel", "stop that", "never mind". Only whole short phrases, so a
    /// sentence that merely contains the word is still a message.
    public static func isSpokenStop(_ text: String) -> Bool {
        let words = text.lowercased()
            .components(separatedBy: CharacterSet.letters.inverted)
            .filter { !$0.isEmpty }
        let phrase = words.joined(separator: " ")
        return ["stop", "stop it", "stop that", "stop now", "please stop", "cancel", "cancel that", "never mind", "nevermind", "abort"]
            .contains(phrase)
    }

    /// The commands to offer for what has been typed so far. Nothing unless
    /// the draft is one word that starts with a slash: once a space is
    /// typed the command is chosen and the menu gets out of the way.
    public static func matches(draft: String, in commands: [SessionCommand]) -> [SessionCommand] {
        guard draft.hasPrefix("/"), !draft.contains(where: \.isWhitespace) else { return [] }
        let typed = draft.lowercased()
        let prefixed = commands.filter { $0.name.lowercased().hasPrefix(typed) }
        if typed == "/" || !prefixed.isEmpty { return prefixed }
        // Nothing starts with it: offer names that contain it.
        let needle = String(typed.dropFirst())
        return commands.filter { $0.name.lowercased().contains(needle) }
    }
}
