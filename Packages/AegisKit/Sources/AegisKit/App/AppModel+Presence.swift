import AegisCore
import AegisDesign
import AegisScene
import Foundation

/// What the avatar shows (AegisCore `Presence` decides; this gathers the
/// facts for it).
extension AppModel {
    func presenceInput(listening: Bool, speaking: Bool) -> Presence.Input {
        var input = Presence.Input()
        input.online = connection == .online
        switch connection {
        case .connecting, .retrying: input.connecting = true
        default: break
        }
        input.listening = listening
        input.speaking = speaking
        let thread = threads.first { $0.id == activeThreadID }
        // A turn another device started in this thread counts: the avatar
        // says what the assistant is doing, wherever it was asked.
        input.busy = (thread?.busy ?? false) || (thread?.remoteBusy ?? false)
        input.runningTools = (thread?.activity ?? []).filter { $0.phase == .running }.map(\.name)
        input.replyStarted = thread?.items.last.map { $0.role == .assistant && $0.streaming && !$0.text.isEmpty } ?? false
        input.recentFault = faultShowing
        input.waiting = thread?.wait?.line
        let hidden = thread?.dismissedSubAgents ?? []
        input.runningSubAgents = (thread?.subagents ?? []).filter { $0.isRunning && !hidden.contains($0.id) }.count
        input.busyElsewhere = threads.filter { $0.id != activeThreadID && ($0.busy || $0.remoteBusy) }.count
        return input
    }

    /// The avatar's phase for the state the app is in.
    public func corePhase(listening: Bool, speaking: Bool) -> CorePhase {
        switch Presence.phase(presenceInput(listening: listening, speaking: speaking)) {
        case .offline: return .offline
        case .connecting: return .connecting
        case .idle: return .idle
        case .listening: return .listening
        case .thinking: return .thinking
        case .working: return .working
        case .writing: return .writing
        case .speaking: return .speaking
        case .fault: return .fault
        }
    }

    /// One line under the avatar: "Using Datadog", "2 sub-agents working".
    public func presenceStatus(listening: Bool, speaking: Bool) -> String {
        Presence.status(presenceInput(listening: listening, speaking: speaking))
    }

    /// How many motes orbit the avatar.
    public func presenceSatellites(listening: Bool, speaking: Bool) -> Int {
        Presence.satellites(presenceInput(listening: listening, speaking: speaking))
    }

    /// Demo only: the thread on screen thinking (busy, no tool running) or
    /// at rest, for pictures of the phone's left-edge pill.
    func setDemoPresence(thinking: Bool) {
        guard demoMode else { return }
        activity = []
        // The demo's reply being written would make it "writing".
        if let last = items.last, last.role == .assistant, last.streaming { items.removeLast() }
        busy = thinking
    }

    /// Marks something that just happened: the avatar sends a ring outward,
    /// and after a failure it stays red for a few seconds.
    func pulse(_ kind: CorePulse.Kind) {
        guard !demoMode else { return }
        corePulse = CorePulse(kind: kind)
        guard kind == .fault else { return }
        faultShowing = true
        faultClear?.cancel()
        faultClear = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            guard !Task.isCancelled else { return }
            self?.faultShowing = false
        }
    }
}
