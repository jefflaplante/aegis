import AegisCore
import AegisFocus
import Foundation
#if os(iOS)
import UIKit
#endif

/// Keeps this device's focus timer and the person's others the same, over
/// the gateway (`focus.v1`, AegisCore Focus.swift).
///
/// The timer works alone (FocusModel) and every edit takes effect here at
/// once. This sends it on, made from the state the gateway had last, and
/// takes over what another device did. Where two met, the gateway answers
/// with the state it kept: the edit is then done again on that one, if it
/// still makes sense there. What was done with no connection waits, also
/// across a launch, and on reconnecting the later action wins.
@MainActor
public final class FocusSync {
    public static let shared = FocusSync(model: .shared)

    /// What has to outlive the app.
    private struct Memory: Codable, Equatable {
        /// Agreed with a gateway once.
        var synced = false
        /// The state both sides had last, and its revision.
        var rev: Int64 = 0
        var base: FocusWire?
        /// Done here and not confirmed yet, oldest first.
        var acts: [FocusAct] = []
        /// Some of it was done, or left unconfirmed, without a connection.
        var away = false
        /// The timer after the last of `acts`.
        var after: FocusTimer?
        /// The update that is out, and how many of `acts` are in it: its
        /// answer may be lost with the connection.
        var sentOp: String?
        var sentActs = 0
    }

    /// More edits than this in one absence are not done again one by one.
    private static let mostActs = 20
    private static let memoryKey = "aegis.focus.sync.v1"

    private let model: FocusModel
    private let device: () -> String
    private var memory: Memory { didSet { if memory != oldValue { save() } } }

    private var send: ((any Encodable & Sendable) -> Void)?
    /// The gateway told this connection the state.
    private(set) var live = false
    private var flight: String?
    /// Another device's change that came while an update was out.
    private var held: FocusSnapshot?
    /// This device finished a session the others do not know of.
    private var countWaits = false
    /// Nothing to send, but the gateway has no timer yet or an older one.
    private var wholeWaits = false
    private var requests = 0
    private var watchdog: Task<Void, Never>?

    /// The gateway's clock less this device's, as far as it is known. An
    /// answer takes time to arrive, so the largest seen is the closest.
    private var offset: TimeInterval?

    /// Reaches the gateway while the app is not in front (AppModel).
    var bring: (() async -> Bool)?
    private var tokens: [FocusActivityTokenOut.Kind: String] = [:]
    private var tokensSent: [FocusActivityTokenOut.Kind: String] = [:]

    init(model: FocusModel, device: @escaping () -> String = { PushInstall.id }) {
        self.model = model
        self.device = device
        memory = model.store.defaults?.data(forKey: Self.memoryKey)
            .flatMap { try? JSONDecoder().decode(Memory.self, from: $0) } ?? Memory()
        // What was out when the app ended may or may not have arrived.
        if !memory.acts.isEmpty { memory.away = true }
    }

    /// Follows the timer's edits. Once, at launch.
    func begin() {
        model.onEdit = { [weak self] in self?.edited($0) }
    }

    private func save() {
        guard let defaults = model.store.defaults, let data = try? JSONEncoder().encode(memory) else { return }
        defaults.set(data, forKey: Self.memoryKey)
    }

    // MARK: The connection

    func connected(send: @escaping (any Encodable & Sendable) -> Void) {
        self.send = send
        offset = nil
        tokensSent = [:]
        ask()
        sendTokens()
    }

    /// `offered` false: connected, to a gateway that does not share it.
    func disconnected(offered: Bool) {
        send = nil
        live = false
        dropFlight()
        model.syncNote = offered
            ? (memory.synced ? "Not synced. This timer catches up once Aegis is connected." : nil)
            : "Not synced. This server does not share the timer yet."
    }

    /// Asks where the timer is, which also names this install.
    private func ask() {
        live = false
        dropFlight()
        send?(FocusGetOut(deviceID: device()))
    }

    private func dropFlight() {
        watchdog?.cancel()
        flight = nil
        held = nil
        if !memory.acts.isEmpty { memory.away = true }
    }

    // MARK: Here

    private func edited(_ act: FocusAct) {
        memory.acts.append(act)
        if memory.acts.count > Self.mostActs { memory.acts.removeFirst(memory.acts.count - Self.mostActs) }
        if !live { memory.away = true }
        memory.after = model.timer
        flush()
        deliver()
    }

    /// Sends what waits, one update at a time: the next is made from the
    /// revision this one makes.
    private func flush() {
        guard live, flight == nil, let send else { return }
        let countOnly = memory.acts.isEmpty && !wholeWaits
        guard !countOnly || countWaits else { return }
        let op = UUID().uuidString.lowercased()
        requests += 1
        let request = "focus-\(requests)"
        let at = memory.acts.last?.at ?? model.clock()
        memory.sentOp = op
        memory.sentActs = memory.acts.count
        memory.away = false
        flight = request
        send(FocusUpdateOut(
            requestID: request, opID: op, baseRev: memory.rev, actedAt: Self.milliseconds(at, skew),
            deviceID: device(), countOnly: countOnly, state: FocusWire(model.timer, model.settings, skew: skew)))
        watchdog?.cancel()
        watchdog = Task { [weak self] in
            try? await Task.sleep(for: .seconds(10))
            // No answer: ask where things stand.
            guard !Task.isCancelled, let self, self.flight == request else { return }
            self.ask()
        }
    }

    // MARK: From the gateway

    func received(_ snapshot: FocusSnapshot) {
        guard send != nil else { return }
        look(at: snapshot.now)
        // Whether the update that is out came before this change or lost to
        // it is known with its answer.
        guard flight == nil else {
            if snapshot.rev > held?.rev ?? 0 { held = snapshot }
            return
        }
        take(snapshot)
    }

    func answered(_ result: FocusResultIn) {
        guard result.requestID == flight else { return }
        watchdog?.cancel()
        flight = nil
        let other = held
        held = nil
        if result.snapshot.now > 0 { look(at: result.snapshot.now) }
        switch result.code {
        case "" where result.ok:
            take(result.snapshot)
            if let other, other.rev > result.snapshot.rev { take(other) }
        case "conflict":
            forgetSent()
            let newest = other.map { $0.rev > result.snapshot.rev ? $0 : result.snapshot } ?? result.snapshot
            // Nothing newer is a contradiction: start over.
            if newest.rev <= memory.rev { ask() } else { take(newest) }
        case "rate_limited", "unavailable":
            forgetSent()
            if let other { take(other) }
            watchdog = Task { [weak self] in
                try? await Task.sleep(for: .seconds(3))
                if !Task.isCancelled { self?.flush() }
            }
        default:
            // Refused for good (this device's date is far off, say): the
            // timer goes on here, and the next change elsewhere wins.
            forgetSent()
            memory.acts = []
            memory.away = false
            (countWaits, wholeWaits) = (false, false)
            model.syncNote = "Not synced. The server did not take the last change."
            if let other { take(other) }
        }
    }

    private func forgetSent() {
        memory.sentOp = nil
        memory.sentActs = 0
    }

    private func take(_ snapshot: FocusSnapshot) {
        let first = !live
        live = true
        model.syncNote = nil
        defer { flush() }

        guard snapshot.rev > 0, let wire = snapshot.state, let remote = FocusTimer(wire, skew: skew) else {
            // Nobody has used it yet. A timer nobody touched here either is
            // not worth telling.
            forgetSent()
            (memory.rev, memory.base) = (snapshot.rev, nil)
            wholeWaits = model.timer.isActive || model.timer.completed > 0
                || model.settings.withLengths(of: FocusSettings()) != model.settings
            return
        }

        let own = memory.sentOp != nil && snapshot.opID == memory.sentOp
        if own {
            memory.acts.removeFirst(min(memory.sentActs, memory.acts.count))
            if memory.acts.isEmpty { memory.away = false }
            (countWaits, wholeWaits) = (false, false)
        }
        // On one connection the revisions only rise. The first state of a
        // connection counts whatever its number: the gateway may have been
        // put back to an older copy.
        guard first ? snapshot.rev != memory.rev || wire != memory.base : snapshot.rev > memory.rev else { return }

        let base = memory.base.flatMap { FocusTimer($0, skew: skew) }
        let knew = memory.synced
        memory.synced = true
        memory.rev = snapshot.rev
        memory.base = wire
        forgetSent()

        let mine = snapshot.by == device()
        let lengths = FocusSettings(wire)
        if own {
            // Here already. The gateway may have known of more sessions.
            var timer = model.timer
            timer.keepCount(of: remote)
            model.adopt(timer, lengths: model.settings, rings: model.rings)
            return
        }

        var theirs = remote
        // The sessions finished here that they do not know of: not the one
        // that was under way on both.
        var known = base ?? FocusTimer(settings: lengths)
        known.settle(at: model.clock())
        if model.timer.sameDay(as: known) ? model.timer.completed > known.completed : model.timer.completed > 0 {
            theirs.keepCount(of: model.timer)
        }
        defer {
            var settled = remote
            settled.settle(at: model.clock())
            countWaits = model.timer.sameDay(as: settled) && model.timer.completed > settled.completed
        }

        guard let last = memory.acts.last else {
            // The first time these two meet: a timer that runs is not put
            // away by one that does not.
            if !knew, model.timer.isActive, !remote.isActive {
                wholeWaits = true
                return
            }
            model.adopt(theirs, lengths: lengths, rings: mine)
            return
        }

        if memory.away, Self.milliseconds(last.at, skew) <= snapshot.actedAt {
            drop()
            model.adopt(theirs, lengths: lengths, rings: mine)
            return
        }
        let settings = memory.acts.contains { $0.edit == .lengths } ? model.settings : model.settings.withLengths(of: lengths)
        var again = theirs, done = 0
        for act in memory.acts where again.replay(act, settings: settings) { done += 1 }
        if done == memory.acts.count || (!memory.away && done > 0) {
            model.adopt(again, lengths: settings, rings: true)
        } else if memory.away, var after = memory.after {
            // It was another timer altogether, and the later one.
            var then = theirs
            then.settle(at: last.at)
            after.keepCount(of: then)
            model.adopt(after, lengths: settings, rings: true)
        } else {
            drop()
            model.adopt(theirs, lengths: lengths, rings: mine)
        }
    }

    private func drop() {
        memory.acts = []
        memory.away = false
        memory.after = nil
    }

    // MARK: Clocks

    private func look(at gateway: Int64) {
        let seen = TimeInterval(gateway) / 1000 - model.clock().timeIntervalSince1970
        offset = max(offset ?? seen, seen)
    }

    /// Two seconds are the network's, not the clock's.
    private var skew: TimeInterval { offset.flatMap { abs($0) > 2 ? $0 : nil } ?? 0 }

    nonisolated static func milliseconds(_ date: Date, _ skew: TimeInterval) -> Int64 {
        Int64(((date.timeIntervalSince1970 + skew) * 1000).rounded())
    }

    // MARK: A sleeping iPhone

    /// The Live Activity was changed by a push. True when the timer follows
    /// it: until the gateway is reached it is all this device knows.
    func glimpsed(_ state: FocusLiveState) -> Bool {
        guard !live else { return false }
        model.adopt(state.timer(over: model.timer, at: model.clock()), lengths: model.settings, rings: false)
        return true
    }

    /// The gateway's background push: another device made revision `rev`.
    /// The alarm set here goes at once, also if the gateway is out of reach.
    /// True when the state came.
    func woken(rev: Int64) async -> Bool {
        guard rev != memory.rev else { return false }
        if memory.acts.isEmpty { model.hush() }
        _ = await reach { [weak self] in self.map { $0.live && $0.memory.rev >= rev } ?? true }
        await model.settled()
        return memory.rev >= rev
    }

    /// An ActivityKit push token, nil for one that is gone.
    func token(starts: Bool, _ token: String?) {
        let kind: FocusActivityTokenOut.Kind = starts ? .start : .update
        guard tokens[kind] != token else { return }
        tokens[kind] = token
        sendTokens()
        // The system wakes the app for a new one, and only for a moment.
        if token != nil { deliver() }
    }

    private func sendTokens() {
        #if os(iOS)
        guard let send else { return }
        for kind in [FocusActivityTokenOut.Kind.start, .update] {
            let token = tokens[kind] ?? ""
            guard tokensSent[kind] ?? (kind == .start ? "" : nil) != token else { continue }
            tokensSent[kind] = token
            guard let environment = PushEnvironment.from(provisioningProfile: AppModel.embeddedProfile()) else { continue }
            requests += 1
            send(FocusActivityTokenOut(
                requestID: "focus-\(requests)", deviceID: device(), kind: kind, token: token, environment: environment,
                topic: Bundle.main.bundleIdentifier ?? ""))
        }
        #endif
    }

    private var delivering = false

    /// While the app is not in front: time enough to reach the gateway with
    /// what was done here. What does not get there goes with the next
    /// connection.
    private func deliver() {
        #if os(iOS)
        guard !delivering, bring != nil, UIApplication.shared.applicationState != .active else { return }
        delivering = true
        Task { [self] in
            _ = await reach { [weak self] in
                self.map { $0.live && $0.flight == nil && $0.memory.acts.isEmpty && $0.tokens.allSatisfy { $0.value == self?.tokensSent[$0.key] } } ?? true
            }
            delivering = false
        }
        #endif
    }

    /// Connects and waits for `done`, at most as long as the system lets
    /// the app run.
    private func reach(_ done: @escaping @MainActor () -> Bool) async -> Bool {
        #if os(iOS)
        var task = UIBackgroundTaskIdentifier.invalid
        func end() {
            guard task != .invalid else { return }
            UIApplication.shared.endBackgroundTask(task)
            task = .invalid
        }
        task = UIApplication.shared.beginBackgroundTask(withName: "aegis.focus") { MainActor.assumeIsolated { end() } }
        defer { end() }
        #endif
        let until = ContinuousClock.now + .seconds(24)
        let connecting = Task { [bring] in await bring?() }
        defer { connecting.cancel() }
        while ContinuousClock.now < until {
            if done() { return true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return done()
    }
}

/// The background push that says the focus timer moved (docs/push.md).
enum FocusWake {
    static func revision(_ userInfo: [AnyHashable: Any]) -> Int64? {
        ((userInfo["f"] as? [String: Any])?["r"] as? NSNumber)?.int64Value
    }
}

// MARK: The timer on the wire

private let phases: [(FocusPhase, String)] = [(.focus, "focus"), (.shortBreak, "short_break"), (.longBreak, "long_break")]

extension FocusTimer {
    func sameDay(as other: FocusTimer) -> Bool {
        guard let day, let theirs = other.day else { return false }
        return Calendar.current.isDate(day, inSameDayAs: theirs)
    }

    /// Nil for a state this build does not know.
    init?(_ wire: FocusWire, skew: TimeInterval) {
        guard let phase = phases.first(where: { $0.1 == wire.phase })?.0, wire.span > 0, wire.length > 0 else { return nil }
        let end = wire.endsAt.map { Date(timeIntervalSince1970: TimeInterval($0) / 1000 - skew) }
        let state: State
        switch (wire.state, end, wire.remaining) {
        case ("ready", _, _): state = .ready
        case ("running", let end?, _): state = .running(endsAt: end)
        case ("paused", _, let left?): state = .paused(remaining: TimeInterval(left) / 1000)
        case ("done", let end?, _): state = .done(at: end)
        default: return nil
        }
        self.init(
            phase: phase, state: state, length: TimeInterval(wire.length) / 1000, span: TimeInterval(wire.span) / 1000,
            completed: max(0, wire.completed), day: FocusDay.date(wire.day), counted: wire.counted ?? false)
    }
}

extension FocusSettings {
    init(_ wire: FocusWire) {
        self.init()
        self[.focus] = wire.focusMinutes
        self[.shortBreak] = wire.shortBreakMinutes
        self[.longBreak] = wire.longBreakMinutes
    }
}

extension FocusWire {
    init(_ timer: FocusTimer, _ settings: FocusSettings, skew: TimeInterval) {
        func length(_ seconds: TimeInterval) -> Int64 { max(1, Int64((seconds * 1000).rounded())) }
        self.init(
            phase: phases.first { $0.0 == timer.phase }?.1 ?? "focus", state: "ready", length: length(timer.length),
            span: length(timer.span), completed: timer.completed, day: FocusDay.text(timer.day ?? Date()),
            counted: timer.counted ? true : nil, focusMinutes: settings[.focus], shortBreakMinutes: settings[.shortBreak],
            longBreakMinutes: settings[.longBreak])
        switch timer.state {
        case .ready: break
        case .running(let end): (state, endsAt) = ("running", FocusSync.milliseconds(end, skew))
        case .paused(let left): (state, remaining) = ("paused", min(length(left), span))
        case .done(let end): (state, endsAt) = ("done", FocusSync.milliseconds(end, skew))
        }
    }
}

/// "2026-01-06", the person's own date, and the start of that day here.
enum FocusDay {
    static func text(_ date: Date, _ calendar: Calendar = .current) -> String {
        let parts = gregorian(calendar).dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    static func date(_ text: String, _ calendar: Calendar = .current) -> Date? {
        let parts = text.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return gregorian(calendar).date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    private static func gregorian(_ calendar: Calendar) -> Calendar {
        var made = Calendar(identifier: .gregorian)
        made.timeZone = calendar.timeZone
        return made
    }
}
