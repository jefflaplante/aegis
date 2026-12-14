import Foundation

/// One line of the activity log: something the agent did during a turn.
public struct TraceEntry: Identifiable, Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// The user's request that started a turn.
        case request
        /// A tool call.
        case tool
        /// Anything else the gateway reports mid-turn (for example a
        /// "thinking" event).
        case note
        /// How the turn ended: model, tokens, cost.
        case summary
    }

    public enum Status: Equatable, Sendable { case running, done, failed }

    public let id: String
    public var kind: Kind { didSet { shownDetail = Self.shown(detail, kind: kind) } }
    public var requestID: String
    public var title: String
    /// Tool arguments, or the text of a request or note.
    public var detail: String { didSet { shownDetail = Self.shown(detail, kind: kind) } }
    /// `detail` as the log shows it: a tool's JSON arguments re-indented,
    /// anything else as it came. Worked out once when the detail is set,
    /// not each time the row is drawn.
    public private(set) var shownDetail: String
    /// Tool result or error text.
    public var output: String
    public var status: Status
    /// Nanoseconds, when the gateway reported it.
    public var duration: Int64?
    public var time: Date

    public init(
        id: String = UUID().uuidString, kind: Kind, requestID: String, title: String,
        detail: String = "", output: String = "", status: Status = .done,
        duration: Int64? = nil, time: Date = Date()
    ) {
        self.id = id
        self.kind = kind
        self.requestID = requestID
        self.title = title
        self.detail = detail
        self.shownDetail = Self.shown(detail, kind: kind)
        self.output = output
        self.status = status
        self.duration = duration
        self.time = time
    }

    private static func shown(_ detail: String, kind: Kind) -> String {
        kind == .tool ? Trace.pretty(detail) : detail
    }
}

/// The activity log's rules: how entries are added and matched, and how
/// its numbers and payloads are shown. Pure, so it can be tested.
public enum Trace {
    /// Entries kept; older ones fall off.
    public static let capacity = 300
    /// Characters kept of any one argument or result. Tool output can be a
    /// whole file; the log is for seeing what happened, not for storing it.
    public static let fieldLimit = 20_000

    static func clip(_ text: String) -> String {
        // Counting characters walks the whole string; the byte count is at
        // hand, and a string of that many bytes or fewer cannot hold more
        // characters than that.
        guard text.utf8.count > fieldLimit, text.count > fieldLimit else { return text }
        return String(text.prefix(fieldLimit)) + "\n… (\(text.count - fieldLimit) more characters not kept)"
    }

    /// Applies one tool event from the gateway to the log.
    public static func record(
        _ log: inout [TraceEntry], tool name: String, event: String, requestID: String,
        args: String?, result: String?, error: String?, duration: Int64?, now: Date = Date()
    ) {
        switch event {
        case "start":
            append(&log, TraceEntry(
                kind: .tool, requestID: requestID, title: name, detail: clip(args ?? ""),
                status: .running, time: now))
        case "complete", "error":
            let failed = event == "error"
            let output = clip(failed ? (error ?? result ?? "") : (result ?? ""))
            // The newest call of this tool still running in this turn.
            if let index = log.lastIndex(where: {
                $0.kind == .tool && $0.status == .running && $0.title == name && $0.requestID == requestID
            }) {
                log[index].status = failed ? .failed : .done
                log[index].output = output
                log[index].duration = duration
                if log[index].detail.isEmpty, let args { log[index].detail = clip(args) }
            } else {
                // The start was missed (connected mid-turn): still show it.
                append(&log, TraceEntry(
                    kind: .tool, requestID: requestID, title: name, detail: clip(args ?? ""),
                    output: output, status: failed ? .failed : .done, duration: duration, time: now))
            }
        default:
            let text = [result, error].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n")
            append(&log, TraceEntry(
                kind: .note, requestID: requestID, title: name.isEmpty ? event : "\(event): \(name)",
                detail: clip(text), time: now))
        }
    }

    public static func append(_ log: inout [TraceEntry], _ entry: TraceEntry) {
        log.append(entry)
        if log.count > capacity { log.removeFirst(log.count - capacity) }
    }

    /// The request that started a turn on another device, once (a
    /// catch-up sends the turn's start again).
    public static func mirroredRequest(
        _ log: inout [TraceEntry], requestID: String, by device: String?, text: String, now: Date = Date()
    ) {
        guard !log.contains(where: { $0.kind == .request && $0.requestID == requestID }) else { return }
        append(&log, TraceEntry(
            kind: .request, requestID: requestID,
            title: device.map { "Request on \($0)" } ?? "Request on another device", detail: clip(text), time: now))
    }

    /// A turn is being sent again from its start (a catch-up after a
    /// reconnect or a late join): what the log holds of it goes, except
    /// the request, so nothing is listed twice.
    public static func restart(_ log: inout [TraceEntry], requestID: String) {
        guard !requestID.isEmpty else { return }
        log.removeAll { $0.requestID == requestID && $0.kind != .request }
    }

    /// A turn that ended (or a dropped connection) leaves nothing running.
    public static func settle(_ log: inout [TraceEntry], requestID: String?) {
        for index in log.indices where log[index].status == .running {
            if requestID == nil || log[index].requestID == requestID {
                log[index].status = .failed
                if log[index].output.isEmpty { log[index].output = "No result was reported." }
            }
        }
    }

    /// JSON re-indented for reading; anything else returned as it came.
    public static func pretty(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = trimmed.first, first == "{" || first == "[",
              let data = trimmed.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data),
              let out = try? JSONSerialization.data(withJSONObject: object, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]),
              let string = String(data: out, encoding: .utf8) else { return text }
        return string
    }

    /// "340 ms", "1.2 s", "2 min 5 s".
    public static func duration(_ nanoseconds: Int64?) -> String? {
        guard let nanoseconds, nanoseconds > 0 else { return nil }
        let seconds = Double(nanoseconds) / 1_000_000_000
        if seconds < 1 { return "\(Int((seconds * 1000).rounded())) ms" }
        if seconds < 60 { return String(format: "%.1f s", seconds) }
        return "\(Int(seconds) / 60) min \(Int(seconds) % 60) s"
    }

    /// "12,340" style grouping without depending on the locale.
    public static func count(_ value: Int) -> String {
        var digits = String(abs(value))
        var out = ""
        while digits.count > 3 {
            out = "," + digits.suffix(3) + out
            digits.removeLast(3)
        }
        return (value < 0 ? "-" : "") + digits + out
    }

    /// The line that closes a turn: model, tokens in and out, share of the
    /// context window, cost. Parts the gateway did not report are left out.
    public static func summary(
        model: String?, promptTokens: Int?, completionTokens: Int?, totalTokens: Int?,
        contextTokens: Int? = nil, contextWindow: Int?, requestCost: Double?, sessionCost: Double?
    ) -> String {
        var parts: [String] = []
        if let model, !model.isEmpty { parts.append(model) }
        if let promptTokens, let completionTokens, promptTokens + completionTokens > 0 {
            parts.append("\(count(promptTokens)) in, \(count(completionTokens)) out")
        } else if let totalTokens, totalTokens > 0 {
            parts.append("\(count(totalTokens)) tokens")
        }
        // The share of the window comes from the occupancy the gateway
        // reports, never from the prompt-token count: with prompt caching
        // that is only the uncached part.
        if let contextTokens, let contextWindow, contextWindow > 0, contextTokens > 0 {
            parts.append("\(Int((Double(contextTokens) / Double(contextWindow) * 100).rounded()))% of context")
        }
        if let requestCost, requestCost > 0 { parts.append(String(format: "$%.4f", requestCost)) }
        if let sessionCost, sessionCost > 0 { parts.append(String(format: "session $%.2f", sessionCost)) }
        return parts.joined(separator: " · ")
    }
}
