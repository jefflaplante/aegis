import Foundation

/// What a turn of several steps has done and has left, as `session_info`
/// reports it while the turn works (Conduit docs/task-runs.md).
public struct RunState: Decodable, Equatable, Sendable {
    /// One item of the agent's task list.
    public struct Task: Decodable, Equatable, Sendable {
        public var text: String
        /// pending, doing, done, blocked or dropped.
        public var status: String
        public var note: String?

        public init(_ text: String, status: String, note: String? = nil) {
            self.text = text
            self.status = status
            self.note = note
        }

        /// Needs no more work (done, blocked or dropped).
        public var ended: Bool { status != "pending" && status != "doing" }
    }

    /// One finished tool call.
    public struct Step: Decodable, Equatable, Sendable {
        public var tool: String
        public var summary: String?
        public var ok: Bool
        public var error: String?
        public var at: String?

        public init(_ tool: String, summary: String? = nil, ok: Bool = true, error: String? = nil, at: String? = nil) {
            self.tool = tool
            self.summary = summary
            self.ok = ok
            self.error = error
            self.at = at
        }
    }

    public var startedAt: String?
    public var tasks: [Task]?
    public var round: Int?
    /// Where the gateway stops the run. It moves up while work gets done.
    public var maxRounds: Int?
    /// The tool call running now.
    public var current: String?
    /// The last calls, oldest first, of `stepCount` in all.
    public var steps: [Step]?
    public var stepCount: Int?
    public var files: [String]?
    /// The last test or build command, and whether it passed.
    public var check: String?
    public var checkOK: Bool?
    /// The limit that ended the run.
    public var stopped: String?

    enum CodingKeys: String, CodingKey {
        case tasks, round, current, steps, files, check, stopped
        case startedAt = "started_at"
        case maxRounds = "max_rounds"
        case stepCount = "step_count"
        case checkOK = "check_ok"
    }

    public init(
        startedAt: String? = nil, tasks: [Task]? = nil, round: Int? = nil, maxRounds: Int? = nil,
        current: String? = nil, steps: [Step]? = nil, stepCount: Int? = nil, files: [String]? = nil,
        check: String? = nil, checkOK: Bool? = nil, stopped: String? = nil
    ) {
        self.startedAt = startedAt
        self.tasks = tasks
        self.round = round
        self.maxRounds = maxRounds
        self.current = current
        self.steps = steps
        self.stepCount = stepCount
        self.files = files
        self.check = check
        self.checkOK = checkOK
        self.stopped = stopped
    }

    /// A turn with one tool call is over before it can be followed.
    public var worthShowing: Bool { !(tasks ?? []).isEmpty || (round ?? 0) > 1 || (stepCount ?? 0) > 1 }

    /// "2/5", nil without a list.
    public var taskCount: String? {
        guard let tasks, !tasks.isEmpty else { return nil }
        return "\(tasks.filter(\.ended).count)/\(tasks.count)"
    }

    /// How much of the list has ended, 0 to 1. Nil without a list: the
    /// round limit says when a run is stopped, not how far it got.
    public var progress: Double? {
        guard let tasks, !tasks.isEmpty else { return nil }
        return Double(tasks.filter(\.ended).count) / Double(tasks.count)
    }

    /// What it is on: the task, else the tool call, else the last one.
    public var headline: String {
        if let task = tasks?.first(where: { $0.status == "doing" }) { return task.text }
        if let current, !current.isEmpty { return current }
        if let last = steps?.last { return [last.tool, last.summary].compactMap { $0 }.joined(separator: " ") }
        return "Working"
    }

    public var started: Date? { startedAt.flatMap { try? Date($0, strategy: .iso8601) } }

    /// "45s", "4m 12s", "1h 03m".
    public static func elapsed(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds))
        if s < 60 { return "\(s)s" }
        if s < 3600 { return String(format: "%dm %02ds", s / 60, s % 60) }
        return String(format: "%dh %02dm", s / 3600, s % 3600 / 60)
    }
}
