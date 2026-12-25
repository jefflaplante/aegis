import AegisCore
import Foundation
import os
#if os(iOS)
import UIKit
#endif

/// What the merge needs from the mode the app is in. It never starts
/// anything of the other mode's.
public struct MergeHooks {
    /// Sends what this mode has waiting to its own store.
    public var flush: @MainActor () async -> Void = {}
    /// Takes in what a merge or an undo wrote to this mode's own store,
    /// and has Apple Health read again.
    public var refresh: @MainActor () async -> Void = {}
    /// Why it cannot be done now (a workout is running), or nil.
    public var blocked: @MainActor () -> String? = { nil }
    /// Changes the other mode logged that have not reached its store.
    public var waitingInOther: @MainActor () -> Int = { 0 }
    /// What standalone has switched off in Apple Health, by the names the
    /// plugin keeps it under: not copied to this iPhone.
    public var closed: @MainActor (MergePlugin) -> [String] = { _ in [] }
    /// The merge screen opened (true) or was left (false): this mode's
    /// timers rest meanwhile.
    public var hold: @MainActor (Bool) async -> Void = { _ in }

    public init() {}
}

/// One plugin's part of a merge.
public struct MergePart: Identifiable, Sendable {
    public let plugin: MergePlugin
    public internal(set) var state: MergePartState = .waiting
    public internal(set) var page = 0
    public internal(set) var pages = 0
    public internal(set) var report: MergeReport?
    public internal(set) var items: [MergeItem] = []
    /// Where the next page of items starts; 0 when all are here.
    public internal(set) var next = 0
    public internal(set) var choices = MergeChoices()
    /// The records the owner is asked about, by id. The suggested answer
    /// stands until another is picked.
    public internal(set) var asked: Set<String> = []
    public internal(set) var problem: String?
    /// What to add to Conduit's config, when that is what is missing.
    public internal(set) var configLines: String?
    /// The plan does not have the last answers in it yet.
    public internal(set) var replanning = false

    var peerState = ""
    /// The merge or undo that was sent, by the name it can be called off
    /// with.
    var attempt: String?
    /// That attempt was an undo.
    public internal(set) var undoing = false
    public internal(set) var source = ""
    public internal(set) var destination = ""

    public var id: String { plugin.rawValue }

    init(_ plugin: MergePlugin) { self.plugin = plugin }
}

/// A merge from before, as the stores' own logs have it.
public struct MergeHistory: Identifiable, Sendable {
    public let id: String
    public var from: MergeSide
    public var at: Date?
    public var parts: [MergePlugin: MergeReport] = [:]

    /// The plugins in which it still stands.
    public var standing: [MergePlugin] { MergePlugin.allCases.filter { ["applied", "settled"].contains(parts[$0]?.state ?? "") } }
}

/// Merges one mode's data into the other's, when the owner asks for it on
/// the merge screen and never otherwise. The plugins do the work and keep
/// it safe (the SDK's `merge` package): this carries the pages, shows the
/// plan, passes on the answers and finds out how a call without an answer
/// ended.
///
/// Each plugin is a store, and so a transaction, of its own: one can be
/// merged while another could not be. What stands is always said by plugin.
@MainActor
public final class StoreMerge: ObservableObject {
    public enum Stage: Equatable, Sendable {
        case idle, preparing, planned, applying, finished, undoing
    }

    @Published public private(set) var stage: Stage = .idle
    @Published public private(set) var from: MergeSide = .standalone
    @Published public private(set) var parts: [MergePart] = []
    /// Why nothing was started, in words.
    @Published public private(set) var problem: String?
    @Published public private(set) var history: [MergeHistory] = []
    @Published public private(set) var historyProblem: String?
    @Published public private(set) var loadingHistory = false
    /// The merge on screen was found again after the app was closed in the
    /// middle of it.
    @Published public private(set) var interrupted = false

    /// The mode the app is in.
    public let mode: MergeSide
    public var hooks: MergeHooks

    private let ends: [MergeSide: MergeCaller]
    private let file: MergeNotesFile
    private let pause: @Sendable (TimeInterval) async -> Void
    private var runID = ""
    private var startedAt = Date()
    private var work: Task<Void, Never>?
    private var replans: [MergePlugin: Task<Void, Never>] = [:]
    private static let log = Logger(subsystem: "dev.aegis.client", category: "merge")

    public init(
        mode: MergeSide, standalone: MergeEnd, conduit: MergeEnd, file: MergeNotesFile, hooks: MergeHooks = MergeHooks(),
        pause: @escaping @Sendable (TimeInterval) async -> Void = { try? await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) }
    ) {
        self.mode = mode
        self.hooks = hooks
        self.file = file
        self.pause = pause
        from = mode.other
        ends = [.standalone: MergeCaller(end: standalone, pause: pause), .conduit: MergeCaller(end: conduit, pause: pause)]
    }

    public var to: MergeSide { from.other }
    private var source: MergeCaller { ends[from]! }
    private var target: MergeCaller { ends[to]! }

    /// Records are being written, or may be: the screen stays.
    public var isWriting: Bool { stage == .applying || stage == .undoing }
    public var isBusy: Bool { isWriting || stage == .preparing }

    public var canApply: Bool {
        stage == .planned && parts.contains { $0.state == .planned } && !parts.contains { $0.replanning }
            && !parts.contains { $0.state == .planned && ($0.report?.unanswered ?? 0) > 0 }
    }

    /// Some plugins are merged and others are not.
    public var isPartial: Bool {
        parts.contains { $0.state == .applied } && parts.contains { ![.applied, .undone].contains($0.state) }
    }

    /// Whether something that was sent was done is not known.
    public var hasUnknown: Bool { parts.contains { $0.state == .unknown } }

    // MARK: Opening the screen

    /// Holds this mode's timers, and looks for a merge that was cut short.
    public func open() async {
        await hooks.hold(true)
        guard stage == .idle, parts.isEmpty else { return }
        guard let last = file.load().last, last.touched else { return }
        let unfinished = last.parts.values.contains { $0.state != .applied && $0.state != .undone }
        guard unfinished else { return }
        runID = last.id
        from = last.from
        startedAt = last.startedAt
        interrupted = true
        parts = MergePlugin.allCases.map { plugin in
            var part = MergePart(plugin)
            let kept = last.part(plugin)
            part.state = kept.state == .applied || kept.state == .undone ? kept.state : .waiting
            part.choices = kept.choices
            part.attempt = kept.attempt
            part.undoing = kept.undoing
            if [.applying, .unknown, .undoing].contains(kept.state) { part.state = .unknown }
            return part
        }
        stage = .finished
        await checkUnknown()
        await recall()
    }

    /// What was merged before the app was closed, from the receipts: the
    /// notes keep only that it was.
    private func recall() async {
        let run = runID
        for plugin in parts.filter({ $0.state == .applied && $0.report == nil }).map(\.plugin) {
            guard let found = try? await receipt(plugin, at: target) else { continue }
            guard runID == run, stage == .finished, part(plugin)?.state == .applied else { return }
            update(plugin) { part in
                if found.report.state == "undone" { part.state = .undone }
                part.report = found.report
                part.items = found.report.items ?? []
                part.next = found.report.next ?? 0
            }
        }
        try? save()
    }

    /// Leaves the screen. Not while records are written.
    public func close() async {
        guard !isWriting else { return }
        cancel()
        await hooks.hold(false)
    }

    /// Stops copying and planning, which have changed no record.
    public func cancel() {
        guard !isWriting else { return }
        work?.cancel()
        work = nil
        replans.values.forEach { $0.cancel() }
        replans = [:]
        if stage == .preparing || stage == .planned, !parts.contains(where: { $0.state == .applied }) { reset() }
        if stage == .preparing || stage == .planned { stage = .finished }
    }

    /// Back to the choice of a direction.
    /// Not while the end of something that was sent is unknown.
    public func reset() {
        guard !isWriting, !hasUnknown else { return }
        parts = []
        problem = nil
        interrupted = false
        stage = .idle
    }

    public func choose(from side: MergeSide) {
        guard stage == .idle else { return }
        from = side
    }

    // MARK: Copy and plan

    /// Copies the source's records beside the destination's and asks what
    /// a merge would do. No record changes.
    public func prepare() {
        guard stage == .idle else { return }
        problem = hooks.blocked()
        guard problem == nil else { return }
        runID = UUID().uuidString.lowercased()
        startedAt = Date()
        interrupted = false
        parts = MergePlugin.allCases.map(MergePart.init)
        plan(MergePlugin.allCases)
    }

    /// Plans what is not merged yet again: after a failure part way.
    public func prepareRest() {
        guard stage == .finished || stage == .planned, !hasUnknown else { return }
        problem = hooks.blocked()
        guard problem == nil else { return }
        let rest = parts.filter { ![.applied, .undone, .unknown].contains($0.state) }.map(\.plugin)
        guard !rest.isEmpty else { return }
        interrupted = false
        plan(rest)
    }

    private func plan(_ plugins: [MergePlugin]) {
        stage = .preparing
        for plugin in plugins {
            update(plugin) { part in
                let choices = part.choices
                part = MergePart(plugin)
                part.choices = choices
            }
        }
        work = Task { [weak self] in
            guard let self else { return }
            let awake = self.stayAwake("Copying for a merge")
            defer { awake() }
            await self.hooks.flush()
            for plugin in plugins {
                guard !Task.isCancelled else { return }
                await self.preparePart(plugin)
            }
            guard !Task.isCancelled else { return }
            self.stage = self.parts.contains { $0.state == .planned } ? .planned : .finished
        }
    }

    /// Waits for what `prepare` or `prepareRest` started (tests).
    public func settled() async {
        await work?.value
        for task in replans.values { await task.value }
    }

    private func preparePart(_ plugin: MergePlugin) async {
        update(plugin) { $0.state = .copying }
        let began = Date()
        do {
            var tries = 0
            while true {
                do {
                    try await copy(plugin)
                    break
                } catch MergeFailure.refused(let reason) where Self.startsAgain(reason) && tries < 2 {
                    // Written to while it was copied.
                    tries += 1
                }
            }
            let copied = Date()
            try await makePlan(plugin)
            try Task.checkCancellation()
            update(plugin) { $0.state = .planned }
            let pages = part(plugin)?.pages ?? 0
            Self.log.info("\(plugin.rawValue, privacy: .public) \(pages) pages copied \(copied.timeIntervalSince(began), format: .fixed(precision: 2))s planned \(Date().timeIntervalSince(copied), format: .fixed(precision: 2))s")
        } catch is CancellationError {
        } catch {
            fail(plugin, error)
        }
    }

    static func startsAgain(_ reason: String) -> Bool {
        reason.hasPrefix("start again") || reason.hasPrefix("changed, start again")
    }

    private func copy(_ plugin: MergePlugin) async throws {
        let state = try await target.json(plugin, "merge_state", .object(closed(plugin)))
        guard let store = state.objectValue?["store_id"]?.stringValue, let takes = state.objectValue?["state"]?.stringValue else {
            throw MergeFailure.unreadable
        }
        // Without it a lost answer could never be cleared up: asked for
        // before anything is copied. It cancels nothing here.
        _ = try await target.data(plugin, "merge_cancel", .object(["merge": .string(runID)]))
        var number = 1, pages = 1, digest = ""
        while number <= pages {
            var ask: [String: JSONValue] = ["peer": .string(store), "state": .string(takes), "page": .number(Double(number))]
            if !digest.isEmpty { ask["digest"] = .string(digest) }
            var page = try await source.json(plugin, "merge_export", .object(ask)).objectValue ?? [:]
            guard let header = page["header"]?.objectValue, let of = page["pages"]?.numberValue, of >= 1,
                  let its = header["digest"]?.stringValue else {
                throw MergeFailure.unreadable
            }
            pages = Int(of)
            digest = its
            let at = number, total = pages
            update(plugin) { part in
                part.page = at
                part.pages = total
                part.destination = store
                part.source = header["store_id"]?.stringValue ?? ""
                part.peerState = takes
            }
            page["merge"] = .string(runID)
            _ = try await target.data(plugin, "merge_stage", .object(page))
            number += 1
        }
    }

    private func planArgs(_ part: MergePart, from: Int = 0) throws -> [String: JSONValue] {
        var args = closed(part.plugin)
        args["merge"] = .string(runID)
        args["choices"] = try Self.json(part.choices)
        args["source_name"] = .string(self.from.label)
        args["from"] = .number(Double(from))
        return args
    }

    /// What the destination is not to take: standalone's switches are the
    /// app's, and its plugins do not know them. Conduit knows its own.
    /// Read each time: with other switches than the plan's, the plugin
    /// refuses the merge.
    private func closed(_ plugin: MergePlugin) -> [String: JSONValue] {
        let groups = to == .standalone ? hooks.closed(plugin) : []
        return groups.isEmpty ? [:] : ["closed": .array(groups.map(JSONValue.string))]
    }

    private static func json<T: Encodable>(_ value: T) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(value))
    }

    /// With `of`, a further page of the plan with that token: read, not
    /// planned again.
    private func readPlan(_ plugin: MergePlugin, from: Int = 0, of token: String? = nil) async throws -> MergeReport {
        guard let part = part(plugin) else { throw CancellationError() }
        var args = try planArgs(part, from: from)
        if let token { args["plan_token"] = .string(token) }
        let data = try await target.data(plugin, "merge_plan", .object(args))
        return try target.decode(MergeReport.self, data)
    }

    /// The plan with the answers so far. A record that is asked about for
    /// the first time gets the suggested answer, and the plan is made
    /// again with it, so what is on screen is what a merge would do.
    private func makePlan(_ plugin: MergePlugin) async throws {
        for _ in 0..<4 {
            var report = try await readPlan(plugin)
            var items = report.items ?? []
            // What is asked comes first; it may be more than a page.
            while let next = report.next, next > 0, items.last?.isAsked == true {
                report = try await readPlan(plugin, from: next, of: report.plan_token)
                items += report.items ?? []
            }
            let open = items.filter(\.isAsked)
            try Task.checkCancellation()
            let final = report, list = items
            update(plugin) { part in
                part.report = final
                part.items = list
                part.next = final.next ?? 0
                for item in open {
                    part.asked.insert(item.id)
                    part.choices.items[item.id] = item.default ?? part.destination
                }
            }
            if open.isEmpty { return }
        }
        throw MergeFailure.refused("The questions did not come to an end. Start the merge again.")
    }

    /// The rest of the records a plan or a receipt lists.
    public func loadAll(_ plugin: MergePlugin) async {
        guard let start = part(plugin), start.next > 0, !start.replanning else { return }
        let token = start.report?.plan_token
        do {
            var next = start.next
            while next > 0 {
                let report: MergeReport
                if start.state == .applied {
                    guard let found = try await receipt(plugin, at: target, from: next) else { return }
                    report = found.report
                } else {
                    report = try await readPlan(plugin, from: next, of: token)
                    // Answered differently meanwhile: another list.
                    guard report.plan_token == token else { return }
                }
                next = report.next ?? 0
                let more = report.items ?? [], left = next
                update(plugin) { part in
                    guard part.report?.plan_token == token, !part.replanning else { return }
                    part.items += more
                    part.next = left
                }
            }
        } catch {
            update(plugin) { $0.problem = Self.words(error, plugin, conduit: self.to == .conduit).text }
        }
    }

    // MARK: The owner's answers

    public func answer(_ plugin: MergePlugin, _ item: MergeItem, _ side: MergeSide?) {
        change(plugin) { part in part.choices.items[item.id] = side.map { self.store($0, part) } ?? "both" }
    }

    /// The same answer for everything that is asked: a side, or nil for the
    /// suggested ones.
    public func answerAll(_ plugin: MergePlugin, _ side: MergeSide?) {
        change(plugin) { part in
            for item in part.items where part.asked.contains(item.id) {
                part.choices.items[item.id] = side.map { self.store($0, part) } ?? item.default ?? part.destination
            }
        }
    }

    /// The answer in force: a side, or nil for both.
    public func answered(_ part: MergePart, _ item: MergeItem) -> MergeSide? {
        side(part.choices.items[item.id] ?? item.default ?? "both", part)
    }

    public func usePlan(_ plugin: MergePlugin, of side: MergeSide) {
        change(plugin) { part in part.choices.plan = self.store(side, part) }
    }

    public func planSide(_ part: MergePart) -> MergeSide { part.choices.plan.flatMap { side($0, part) } ?? to }

    public func take(_ plugin: MergePlugin, setting item: MergeItem, _ on: Bool) {
        change(plugin) { part in part.choices.settings[item.key] = on ? part.source : nil }
    }

    public func takes(_ part: MergePart, setting item: MergeItem) -> Bool { part.choices.settings[item.key] == part.source }

    private func store(_ side: MergeSide, _ part: MergePart) -> String { side == from ? part.source : part.destination }
    private func side(_ store: String, _ part: MergePart) -> MergeSide? {
        store == part.source ? from : (store == part.destination ? to : nil)
    }

    private func change(_ plugin: MergePlugin, _ edit: (inout MergePart) -> Void) {
        guard stage == .planned, let part = part(plugin), part.state == .planned else { return }
        let everything = part.next == 0
        update(plugin) { part in
            edit(&part)
            part.replanning = true
        }
        replans[plugin]?.cancel()
        replans[plugin] = Task { [weak self] in
            // Several answers in a row are one new plan.
            await self?.pause(0.4)
            guard let self, !Task.isCancelled else { return }
            do {
                try await self.makePlan(plugin)
                guard !Task.isCancelled else { return }
                self.update(plugin) { $0.replanning = false }
                if everything { await self.loadAll(plugin) }
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled else { return }
                self.fail(plugin, error)
            }
        }
    }

    // MARK: Apply

    /// Merges as planned, one plugin after the other. Called by the
    /// owner's own confirmation and by nothing else.
    public func apply() async {
        guard canApply else { return }
        problem = hooks.blocked()
        guard problem == nil else { return }
        stage = .applying
        let awake = stayAwake("Merging")
        defer { awake() }
        for plugin in parts.filter({ $0.state == .planned }).map(\.plugin) { await applyPart(plugin) }
        stage = .finished
        await wrote()
    }

    private func applyPart(_ plugin: MergePlugin) async {
        guard let part = part(plugin), let token = part.report?.plan_token, let digest = part.report?.source_digest else { return }
        let began = Date()
        var sent = false
        do {
            // The destination cannot see the source: read again just now.
            let now = try await source.json(plugin, "merge_export", .object([
                "peer": .string(part.destination), "state": .string(part.peerState), "page": .number(0),
            ]))
            guard now.objectValue?["header"]?.objectValue?["digest"]?.stringValue == digest else {
                throw MergeFailure.refused("The data to copy has changed since the plan was made.")
            }
            let attempt = UUID().uuidString.lowercased()
            update(plugin) { part in
                part.state = .applying
                part.attempt = attempt
            }
            // Written down before it is sent: a kill from here on is found.
            try save()
            var args = try planArgs(part)
            args["from"] = nil
            args["plan_token"] = .string(token)
            args["source_digest"] = .string(digest)
            args["attempt"] = .string(attempt)
            sent = true
            // Sent once. Without an answer it is called off, or found done.
            let answer = try await target.json(plugin, "merge_apply", .object(args), again: false)
            guard let report = Self.report(answer), report.merge == runID, report.state == "applied" else { throw MergeFailure.unreadable }
            await took(plugin, answer)
            Self.log.info("\(plugin.rawValue, privacy: .public) applied \(Date().timeIntervalSince(began), format: .fixed(precision: 2))s")
        } catch {
            if sent, !Self.isRefusal(error) {
                Self.log.info("\(plugin.rawValue, privacy: .public) apply got no answer")
                await findOut(plugin, after: error)
            } else {
                update(plugin) { $0.attempt = nil }
                fail(plugin, error)
            }
        }
    }

    /// A merge stands: its receipt is shown, and told to the source.
    private func took(_ plugin: MergePlugin, _ answer: JSONValue) async {
        let report = Self.report(answer)
        update(plugin) { part in
            part.state = .applied
            part.attempt = nil
            part.problem = nil
            part.configLines = nil
            if let report {
                if part.report == nil { part.choices = MergeChoices() }
                part.report = report
                // An apply's answer lists no records: those of the plan are
                // what it did. A receipt brings its own.
                if let items = report.items {
                    part.items = items
                    part.next = report.next ?? 0
                } else if part.items.isEmpty {
                    part.next = 0
                }
            }
        }
        try? save()
        // For the source's own log. A lost one costs nothing.
        var receipt = answer.objectValue ?? [:]
        receipt["items"] = nil
        receipt["next"] = nil
        _ = try? await source.data(plugin, "merge_settle", .object(["receipt": .object(receipt)]))
    }

    private static func report(_ answer: JSONValue) -> MergeReport? {
        (try? JSONEncoder().encode(answer)).flatMap { try? JSONDecoder().decode(MergeReport.self, from: $0) }
    }

    /// Whether an error says for certain that the call did nothing.
    private static func isRefusal(_ error: Error) -> Bool { (error as? MergeFailure)?.isRefusal ?? false }

    private func receipt(_ plugin: MergePlugin, at end: MergeCaller, from: Int = 0) async throws -> (raw: JSONValue, report: MergeReport)? {
        let answer: JSONValue
        do {
            answer = try await end.json(plugin, "merge_receipts", .object(["merge": .string(runID), "from": .number(Double(from))]))
        } catch MergeFailure.refused(let reason) where reason.hasPrefix("there is no merge") {
            return nil
        }
        guard let raw = answer.objectValue?["receipts"]?.arrayValue?.first else { return nil }
        return (raw, try end.decode(MergeReport.self, JSONEncoder().encode(raw)))
    }

    /// Clears up a merge or an undo without an answer. It may be done, be
    /// waiting for the store, or still be on its way, and no receipt tells
    /// these apart. So it is called off: that waits its turn at the store,
    /// and from then on the store refuses that attempt, however late it
    /// arrives. What the store then has is how it stays. Until it has
    /// said so, the end is not known.
    private func findOut(_ plugin: MergePlugin, after lost: Error? = nil) async {
        // Stopped by its time limit: what to change goes with the outcome.
        var limit: (text: String, lines: String?)?
        if case MergeFailure.timedOut? = lost as? MergeFailure { limit = Self.words(lost!, plugin, conduit: true) }
        guard let attempt = part(plugin)?.attempt else {
            update(plugin) { part in
                part.state = .unknown
                part.problem = "Whether it was done is not known."
            }
            return
        }
        let ask: JSONValue = .object(["merge": .string(runID), "attempt": .string(attempt)])
        do {
            let answer = try await target.json(plugin, "merge_cancel", ask)
            guard let list = answer.objectValue?["receipts"]?.arrayValue else { throw MergeFailure.unreadable }
            if let raw = list.first {
                guard let report = Self.report(raw), report.merge == runID else { throw MergeFailure.unreadable }
                switch report.state {
                case "undone":
                    update(plugin) { part in
                        part.state = .undone
                        part.attempt = nil
                        part.problem = nil
                    }
                case "applied":
                    let undoing = part(plugin)?.undoing == true
                    await took(plugin, raw)
                    if undoing {
                        update(plugin) { part in
                            part.problem = limit.map { "It was not undone: the merge still stands. " + $0.text }
                                ?? "The connection was lost before it was undone. The merge still stands."
                            part.configLines = limit?.lines
                        }
                    }
                default: throw MergeFailure.unreadable
                }
            } else {
                update(plugin) { part in
                    part.state = .failed
                    part.attempt = nil
                    part.problem = limit.map { "Nothing was changed. " + $0.text }
                        ?? "The connection was lost before it was merged. It was called off, and nothing was changed."
                    part.configLines = limit?.lines
                }
            }
        } catch {
            // Also when it was refused: a store that is busy says nothing
            // of the call before this one.
            update(plugin) { part in
                part.state = .unknown
                part.problem = (part.undoing ? "The connection was lost while it was undone" : "The connection was lost while it was merged")
                    + ", so whether it was done is not known yet. " + Self.words(error, plugin, conduit: self.to == .conduit).text
            }
        }
        update(plugin) { if $0.state != .unknown { $0.undoing = false } }
        try? save()
    }

    /// Asks again about the parts whose end is not known.
    public func checkUnknown() async {
        let open = parts.filter { $0.state == .unknown }.map(\.plugin)
        guard !open.isEmpty, !isBusy else { return }
        stage = .applying
        for plugin in open { await findOut(plugin) }
        stage = .finished
        await wrote()
    }

    /// The destination was written to: this mode takes it in now, the
    /// other one when it next starts.
    private func wrote() async {
        guard parts.contains(where: { [.applied, .undone, .unknown].contains($0.state) }) else { return }
        await reread(to)
    }

    private func reread(_ side: MergeSide) async {
        if side == mode {
            await hooks.refresh()
        } else {
            var notes = file.load()
            notes.reread.insert(side)
            try? file.save(notes)
        }
    }

    // MARK: Undo

    /// Takes back the merge on screen, in every plugin where it stands.
    public func undo() async {
        await undo(parts.filter { $0.state == .applied }.map(\.plugin))
    }

    /// Takes back an earlier merge.
    public func undo(_ entry: MergeHistory) async {
        guard !isBusy, !hasUnknown else { return }
        runID = entry.id
        from = entry.from
        startedAt = entry.at ?? Date()
        interrupted = false
        parts = MergePlugin.allCases.compactMap { plugin in
            guard let report = entry.parts[plugin] else { return nil }
            var part = MergePart(plugin)
            part.state = report.state == "undone" ? .undone : .applied
            part.report = report
            part.source = report.source
            part.destination = report.destination
            return part
        }
        await undo(entry.standing)
        await loadHistory()
    }

    private func undo(_ plugins: [MergePlugin]) async {
        guard !isBusy, !hasUnknown, !plugins.isEmpty else { return }
        problem = hooks.blocked()
        guard problem == nil else { return }
        stage = .undoing
        let awake = stayAwake("Undoing a merge")
        defer { awake() }
        if mode == to { await hooks.flush() }
        for plugin in plugins.reversed() {
            let attempt = UUID().uuidString.lowercased()
            var sent = false
            do {
                // As for a merge: only with a way to clear up a lost answer.
                _ = try await target.data(plugin, "merge_cancel", .object(["merge": .string(runID)]))
                update(plugin) { part in
                    part.state = .undoing
                    part.undoing = true
                    part.attempt = attempt
                    part.problem = nil
                }
                try save()
                sent = true
                let answer = try await target.json(
                    plugin, "merge_undo", .object(["merge": .string(runID), "attempt": .string(attempt)]), again: false)
                guard Self.report(answer)?.state == "undone" else { throw MergeFailure.unreadable }
                update(plugin) { part in
                    part.state = .undone
                    part.undoing = false
                    part.attempt = nil
                }
            } catch {
                if sent, !Self.isRefusal(error) {
                    await findOut(plugin, after: error)
                } else {
                    let why = Self.words(error, plugin, conduit: to == .conduit)
                    update(plugin) { part in
                        part.state = .applied
                        part.undoing = false
                        part.attempt = nil
                        part.problem = why.text
                        part.configLines = why.lines
                    }
                }
            }
            try? save()
        }
        stage = .finished
        await reread(to)
    }

    // MARK: Earlier merges

    public func loadHistory() async {
        guard !loadingHistory else { return }
        loadingHistory = true
        defer { loadingHistory = false }
        historyProblem = nil
        var found: [String: MergeHistory] = [:]
        struct Answer: Decodable { var receipts: [MergeReport] }
        for side in MergeSide.allCases {
            if side == .standalone, mode == .conduit, !StandaloneFiles.exist, !historyAnyway { continue }
            for plugin in MergePlugin.allCases {
                do {
                    let data = try await ends[side]!.data(plugin, "merge_receipts", .object([:]))
                    for report in try ends[side]!.decode(Answer.self, data).receipts {
                        let into = report.direction == "in"
                        var entry = found[report.merge] ?? MergeHistory(id: report.merge, from: into ? side.other : side)
                        // The store that was written knows best: the other
                        // is not told of an undo.
                        if into || entry.parts[plugin] == nil { entry.parts[plugin] = report }
                        if let at = report.at.flatMap({ ISO8601DateFormatter().date(from: $0) }) { entry.at = min(entry.at ?? at, at) }
                        found[report.merge] = entry
                    }
                } catch {
                    historyProblem = Self.words(error, plugin, conduit: side == .conduit).text
                    break // the others of this side would say the same
                }
            }
        }
        history = found.values.sorted { ($0.at ?? .distantPast) > ($1.at ?? .distantPast) }
    }

    /// Tests have ends of their own instead of files.
    var historyAnyway = false

    // MARK: Removing the standalone copy

    /// Why the standalone data cannot be offered for removal, or nil. Only
    /// from conduit mode, after a merge of all of it into Conduit that
    /// still stands, and only while nothing was written there since.
    public func removalProblem() async -> String? {
        guard mode == .conduit else { return "Open Aegis with your server to remove the data kept on this iPhone alone." }
        guard let last = file.load().last, last.from == .standalone,
              MergePlugin.allCases.allSatisfy({ last.part($0).state == .applied }) else {
            return "It can be removed after all of it was merged into Conduit."
        }
        guard hooks.waitingInOther() == 0 else { return "It has changes that were not in the merge. Merge again first." }
        for plugin in MergePlugin.allCases {
            let kept = last.part(plugin)
            do {
                let now = try await ends[.standalone]!.json(plugin, "merge_export", .object([
                    "peer": .string(kept.peer ?? ""), "state": .string(kept.peerState ?? ""), "page": .number(0),
                ]))
                guard let digest = kept.digest, now.objectValue?["header"]?.objectValue?["digest"]?.stringValue == digest else {
                    return "It was changed since the merge. Merge again first."
                }
                // And Conduit must still have it.
                guard try await standing(plugin, last.id) else { return "The merge into Conduit was undone." }
            } catch {
                return Self.words(error, plugin, conduit: true).text
            }
        }
        return nil
    }

    private func standing(_ plugin: MergePlugin, _ id: String) async throws -> Bool {
        struct Answer: Decodable { var receipts: [MergeReport] }
        do {
            let data = try await ends[.conduit]!.data(plugin, "merge_receipts", .object(["merge": .string(id)]))
            return try ends[.conduit]!.decode(Answer.self, data).receipts.first?.state == "applied"
        } catch MergeFailure.refused(let reason) where reason.hasPrefix("there is no merge") {
            return false
        }
    }

    /// What only this iPhone holds after the merge into Conduit, for the
    /// question before it is removed: "2 meals", "120 Health readings that
    /// differ". Empty when Conduit has all of it.
    public var onlyHere: [String] {
        guard let last = file.load().last else { return [] }
        var lines: [String] = []
        for plugin in MergePlugin.allCases {
            let part = last.part(plugin)
            for (kind, n) in part.left.sorted(by: { ($1.value, $0.key) < ($0.value, $1.key) }) where n > 0 {
                if kind == plugin.planKind {
                    lines.append("the \(MergeWords.kind(kind, 1)) of this iPhone")
                } else {
                    lines.append("\(n) \(MergeWords.kind(kind, n))")
                }
            }
            if part.differing > 0 { lines.append("\(part.differing) Apple Health \(part.differing == 1 ? "reading" : "readings")") }
            if part.omitted > 0 {
                let names = (part.omittedIn ?? []).map(MergeWords.category).sorted().formatted()
                lines.append("\(part.omitted) \(part.omitted == 1 ? "record" : "records") of categories that are switched off on Conduit"
                    + (names.isEmpty ? "" : " (\(names))"))
            }
        }
        return lines
    }

    // MARK: Pieces

    public func part(_ plugin: MergePlugin) -> MergePart? { parts.first { $0.plugin == plugin } }

    private func update(_ plugin: MergePlugin, _ edit: (inout MergePart) -> Void) {
        guard let at = parts.firstIndex(where: { $0.plugin == plugin }) else { return }
        edit(&parts[at])
    }

    private func fail(_ plugin: MergePlugin, _ error: Error) {
        let onSource = part(plugin)?.destination.isEmpty == false && from == .conduit
        let why = Self.words(error, plugin, conduit: to == .conduit || onSource)
        update(plugin) { part in
            part.state = .failed
            part.replanning = false
            part.problem = why.text
            part.configLines = why.lines
        }
        if file.load().last?.id == runID { try? save() }
    }

    private func save() throws {
        var notes = file.load()
        let before = notes.last.flatMap { $0.id == runID ? $0 : nil }
        var record = MergeRecord(id: runID, from: from, startedAt: startedAt)
        for part in parts {
            // What an earlier run of the app wrote of this merge stays: a
            // part it finished comes back without its report.
            var kept = before?.part(part.plugin) ?? MergeRecord.Part()
            kept.state = part.state
            kept.choices = part.choices
            kept.attempt = part.attempt
            kept.undoing = part.undoing
            if !part.destination.isEmpty { kept.peer = part.destination }
            if !part.peerState.isEmpty { kept.peerState = part.peerState }
            if let report = part.report {
                let rows = (report.rows ?? [:]).values
                kept.digest = report.source_digest
                kept.left = report.left ?? [:]
                kept.differing = rows.reduce(0) { $0 + ($1.kept ?? 0) }
                kept.omitted = rows.reduce(0) { $0 + ($1.omitted ?? 0) }
                kept.omittedIn = (report.rows ?? [:]).filter { ($0.value.omitted ?? 0) > 0 }.keys.sorted()
            }
            record.parts[part.plugin.rawValue] = kept
        }
        notes.last = record
        try file.save(notes)
    }

    /// A few more seconds should the owner leave the app meanwhile.
    private func stayAwake(_ name: String) -> () -> Void {
        #if os(iOS)
        guard !ProcessInfo.processInfo.isiOSAppOnMac else { return {} }
        var id = UIBackgroundTaskIdentifier.invalid
        id = UIApplication.shared.beginBackgroundTask(withName: name) {
            UIApplication.shared.endBackgroundTask(id)
            id = .invalid
        }
        return {
            if id != .invalid { UIApplication.shared.endBackgroundTask(id) }
            id = .invalid
        }
        #else
        return {}
        #endif
    }

    // MARK: Words

    /// The most seconds of `timeout_seconds` a merge can use.
    static let longest = 55

    static let tools = ["merge_state", "merge_export", "merge_stage", "merge_plan", "merge_apply", "merge_settle", "merge_undo", "merge_cancel", "merge_receipts"]

    /// The line an entry of Conduit's config needs for merging.
    public static var deviceTools: String {
        "\"device_tools\": [" + tools.map { "\"\($0)\"" }.joined(separator: ", ") + "]"
    }

    static func words(_ error: Error, _ plugin: MergePlugin, conduit: Bool) -> (text: String, lines: String?) {
        guard let failure = error as? MergeFailure else { return ("It did not work: \(error.localizedDescription)", nil) }
        let name = plugin.rawValue
        switch failure {
        case .refused(let reason):
            let text = String(reason.prefix(400))
            return (text.prefix(1).uppercased() + text.dropFirst() + (text.last.map { ".!?".contains($0) } == true ? "" : "."), nil)
        case .missing(let reason):
            guard let reason else {
                return ("This Conduit is from before merging. Update Conduit, then add this line to the \(name) entry of its plugins:", deviceTools)
            }
            if reason.contains("device_tools") {
                return ("Conduit does not let this iPhone merge \(name) yet. Add this line to the \(name) entry of its plugins and restart it:", deviceTools)
            }
            return ("Conduit has no \(name) plugin running. Install or update \(name) there; a version from before merging does not start with this line in its entry:", deviceTools)
        case .notAllowed(let reason):
            return ("Conduit did not allow it: \(reason).", nil)
        case .notConfigured:
            return ("There is no Conduit server set up on this iPhone, with its address and an access token.", nil)
        case .tooLarge:
            return ("Conduit takes less at once than this needs. Raise max_bytes in the ingest part of the \(name) entry to 1048576.", nil)
        case .busy:
            return ("Conduit is busy with other uploads. Try again in a minute.", nil)
        case .timedOut(let seconds):
            let stopped = "Conduit stopped \(name) after \(seconds.map { "\($0) seconds" } ?? "its time limit"): the server needs longer for this much data."
            // Conduit closes a request after 60 seconds whatever this says.
            if let seconds, seconds >= longest { return (stopped + " It cannot be given more time than that.", nil) }
            return (stopped + " Give it more time with this line in the \(name) entry of its plugins, then try again:", "\"timeout_seconds\": \(longest)")
        case .unreadable:
            return ("The answer could not be read by this version of Aegis.", nil)
        case .unreachable(let reason):
            return (conduit ? "Conduit did not answer: \(reason)" : "The data on this iPhone did not answer: \(reason)", nil)
        }
    }
}
