import Foundation

/// What the assistant is doing right now, worked out from the connection,
/// the voice state and the conversation on screen. The avatar draws it and
/// the line under the avatar says it.
public enum Presence {
    public enum Phase: String, Equatable, Sendable, CaseIterable {
        case offline, connecting, idle, listening, thinking, working, writing, speaking, fault
    }

    public struct Input: Equatable, Sendable {
        public var online = false
        /// A connection is being made (or retried).
        public var connecting = false
        public var listening = false
        public var speaking = false
        /// A turn is running in the conversation on screen.
        public var busy = false
        /// Tools running in that turn, oldest first.
        public var runningTools: [String] = []
        /// Text of the reply has started to arrive.
        public var replyStarted = false
        /// What the turn waits for, in words, while it waits.
        public var waiting: String?
        /// Something failed in the last few seconds.
        public var recentFault = false
        /// Sub-agents of the conversation on screen that are running.
        public var runningSubAgents = 0
        /// Other threads with a turn running.
        public var busyElsewhere = 0

        public init() {}
    }

    /// What wins when several things are true: the user's own voice first,
    /// then the connection, then a fresh failure, then the turn.
    public static func phase(_ input: Input) -> Phase {
        if input.listening { return .listening }
        if input.speaking { return .speaking }
        if !input.online { return input.connecting ? .connecting : .offline }
        if input.recentFault { return .fault }
        if input.waiting != nil { return .thinking }
        guard input.busy else { return .idle }
        if !input.runningTools.isEmpty { return .working }
        return input.replyStarted ? .writing : .thinking
    }

    /// Work going on away from the conversation on screen: sub-agents and
    /// other threads. The avatar shows one mote for each.
    public static func satellites(_ input: Input) -> Int {
        guard input.online else { return 0 }
        return max(0, input.runningSubAgents) + max(0, input.busyElsewhere)
    }

    /// One short line saying it in words.
    public static func status(_ input: Input) -> String {
        if let waiting = input.waiting, phase(input) == .thinking { return waiting }
        let elsewhere = background(input)
        switch phase(input) {
        case .offline: return "Offline"
        case .connecting: return "Connecting"
        case .listening: return "Listening"
        case .speaking: return "Speaking"
        case .fault: return "Something failed"
        case .working:
            let tools = input.runningTools
            let name = toolName(tools.last ?? "")
            return tools.count > 1 ? "Using \(name) and \(tools.count - 1) more" : "Using \(name)"
        case .writing: return "Writing"
        case .thinking: return elsewhere.map { "Thinking, \($0)" } ?? "Thinking"
        case .idle: return elsewhere.map { $0.prefix(1).uppercased() + $0.dropFirst() } ?? "Ready"
        }
    }

    private static func background(_ input: Input) -> String? {
        guard input.online else { return nil }
        var parts: [String] = []
        if input.runningSubAgents > 0 {
            parts.append(input.runningSubAgents == 1 ? "1 sub-agent working" : "\(input.runningSubAgents) sub-agents working")
        }
        if input.busyElsewhere > 0 {
            parts.append(input.busyElsewhere == 1 ? "1 other thread working" : "\(input.busyElsewhere) other threads working")
        }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    /// A tool's name as it reads in a sentence: "google_workspace" and
    /// "GoogleWorkspace" both become "Google Workspace", "k8s" stays.
    public static func toolName(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return "a tool" }
        var words: [String] = []
        var current = ""
        var previousLower = false
        for character in trimmed {
            if character == "_" || character == "-" || character == " " || character == "." {
                if !current.isEmpty { words.append(current); current = "" }
                previousLower = false
                continue
            }
            if character.isUppercase, previousLower, !current.isEmpty {
                words.append(current)
                current = ""
            }
            current.append(character)
            previousLower = character.isLowercase
        }
        if !current.isEmpty { words.append(current) }
        return words.map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }
}
