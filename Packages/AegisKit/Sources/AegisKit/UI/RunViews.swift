import AegisCore
import AegisScene
import SwiftUI

/// A turn of several steps while it works: what it is on, how much of its
/// task list is done, and for how long. A tap opens the list, the last
/// steps, the files it changed and its last check.
struct RunStrip: View {
    let run: RunState
    /// False for a sub-agent that ended: its time stands still.
    var running = true

    @State private var open: Bool

    init(run: RunState, running: Bool = true, startsOpen: Bool = false) {
        self.run = run
        self.running = running
        _open = State(initialValue: startsOpen)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
                .contentShape(Rectangle())
                .onTapGesture { open.toggle() }
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits(.isButton)
                .accessibilityHint(open ? "Hides the steps" : "Shows the tasks and steps")
                .accessibilityAction { open.toggle() }
            if open {
                ViewThatFits(in: .vertical) {
                    RunDetail(run: run)
                    ScrollView(.vertical, showsIndicators: false) { RunDetail(run: run) }
                }
                .frame(maxHeight: Theme.scaled(260), alignment: .top)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ChamferedRect(cut: 8).fill(Theme.info.opacity(0.06)))
        .overlay(ChamferedRect(cut: 8).strokeBorder(Theme.info.opacity(0.3), lineWidth: 1))
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(run.headline)
                    .font(Theme.body(12))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
                if let count = run.taskCount {
                    figure(count, name: "\(count.replacingOccurrences(of: "/", with: " of ")) tasks")
                }
                if let round = run.round, round > 0 { figure("step \(round)", name: "Step \(round)") }
                if running, let started = run.started {
                    TimelineView(.periodic(from: started, by: 1)) { time in
                        figure(RunState.elapsed(time.date.timeIntervalSince(started)), name: nil)
                    }
                }
                Image(systemName: open ? "chevron.down" : "chevron.up")
                    .font(.system(size: Theme.scaled(9), weight: .semibold))
                    .foregroundStyle(Theme.faint)
                    .accessibilityHidden(true)
            }
            if let progress = run.progress {
                GeometryReader { space in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Theme.line)
                        Capsule().fill(Theme.info).frame(width: space.size.width * progress)
                    }
                }
                .frame(height: 2)
                .accessibilityHidden(true)
            }
        }
    }

    private func figure(_ text: String, name: String?) -> some View {
        Text(text)
            .font(Theme.mono(10))
            .foregroundStyle(Theme.dim)
            .fixedSize()
            .accessibilityLabel(name ?? text)
    }
}

/// The open half of `RunStrip`.
struct RunDetail: View {
    let run: RunState

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let tasks = run.tasks, !tasks.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(tasks.indices, id: \.self) { row(tasks[$0]) }
                }
            }
            if let steps = run.steps, !steps.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    HUDLabel(text: "Last steps", color: Theme.faint, size: 8)
                    ForEach(steps.suffix(5).indices, id: \.self) { step(steps[$0]) }
                    if let current = run.current, !current.isEmpty {
                        line(mark: "\u{203A}", tint: Theme.info, text: current, spoken: "Running: \(current)")
                    }
                }
            }
            if let files = run.files, !files.isEmpty {
                fact("Changed", files.map { ($0 as NSString).lastPathComponent }.joined(separator: ", "), tint: Theme.dim)
            }
            if let check = run.check, !check.isEmpty {
                fact(run.checkOK == true ? "Check passed" : "Check failed", check, tint: run.checkOK == true ? Theme.ok : Theme.crit)
            }
            if let stopped = run.stopped, !stopped.isEmpty {
                fact("Stopped at", stopped, tint: Theme.warn)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ task: RunState.Task) -> some View {
        let (symbol, tint): (String, Color) = switch task.status {
        case "done": ("checkmark.circle.fill", Theme.ok)
        case "doing": ("circle.dotted.circle", Theme.info)
        case "blocked": ("exclamationmark.triangle.fill", Theme.warn)
        case "dropped": ("minus.circle", Theme.faint)
        default: ("circle", Theme.faint)
        }
        return HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: symbol).font(.system(size: Theme.scaled(10))).foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 1) {
                Text(task.text)
                    .font(Theme.body(12))
                    .foregroundStyle(task.status == "doing" ? Theme.text : Theme.dim)
                    .strikethrough(task.status == "dropped")
                if let note = task.note, !note.isEmpty {
                    Text(note).font(Theme.body(11)).foregroundStyle(task.status == "blocked" ? Theme.warn : Theme.faint)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([task.text, task.status == "doing" ? "in progress" : task.status, task.note].compactMap { $0 }.joined(separator: ", "))
    }

    private func step(_ step: RunState.Step) -> some View {
        let text = [step.tool, step.summary, step.ok ? nil : step.error].compactMap { $0 }.joined(separator: " ")
        return line(mark: step.ok ? "\u{2713}" : "\u{2715}", tint: step.ok ? Theme.ok : Theme.crit, text: text,
                    spoken: (step.ok ? "Done: " : "Failed: ") + text)
    }

    private func line(mark: String, tint: Color, text: String, spoken: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Text(mark).font(Theme.mono(10)).foregroundStyle(tint)
            Text(text).font(Theme.mono(10)).foregroundStyle(Theme.dim).lineLimit(1).truncationMode(.middle)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    private func fact(_ name: String, _ text: String, tint: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            HUDLabel(text: name, color: tint, size: 8).fixedSize()
            Text(text).font(Theme.mono(10)).foregroundStyle(Theme.dim).lineLimit(2).truncationMode(.middle)
        }
        .accessibilityElement(children: .combine)
    }
}

extension RunState {
    /// Demo only (`--demo-run`).
    static var demo: RunState {
        RunState(
            startedAt: Date().addingTimeInterval(-252).ISO8601Format(),
            tasks: [
                Task("Find where the importer drops rows", status: "done"),
                Task("Fix the parser for quoted commas", status: "doing"),
                Task("Add a test with the failing file", status: "pending"),
                Task("Check the nightly job", status: "blocked", note: "needs the staging password"),
            ],
            round: 14, maxRounds: 25, current: "Bash `go test ./internal/importer`",
            steps: [
                Step("Read", summary: "path=internal/importer/parse.go"),
                Step("Edit", summary: "path=internal/importer/parse.go"),
                Step("Bash", summary: "`go test ./internal/importer`", ok: false, error: "exit status 1"),
                Step("Edit", summary: "path=internal/importer/parse.go"),
            ],
            stepCount: 21, files: ["internal/importer/parse.go"], check: "go test ./internal/importer", checkOK: false)
    }

    static var demoSubAgent: RunState {
        RunState(
            startedAt: Date().addingTimeInterval(-95).ISO8601Format(),
            tasks: [Task("List the revisions", status: "done"), Task("Read the events for 39", status: "doing")],
            round: 5, maxRounds: 25, steps: [Step("K8s", summary: "get path=deployments/worker")], stepCount: 5)
    }
}
