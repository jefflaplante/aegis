import AegisCore
import AegisFitness
import Foundation
import XCTest
@testable import AegisKit

/// Prints how long every call took.
private struct TimedEnd: MergeEnd {
    let end: MergeEnd
    let name: String

    func call(_ plugin: MergePlugin, _ tool: String, _ args: Data) async throws -> Data {
        let began = Date()
        var how = "ok"
        defer { print("CALL \(name) \(plugin.rawValue)/\(tool) \(Int(Date().timeIntervalSince(began) * 1000)) \(how)") }
        do {
            return try await end.call(plugin, tool, args)
        } catch {
            if case MergeFailure.busy = error { how = "busy" } else { how = "failed" }
            throw error
        }
    }
}

/// A merge over HTTP with a sandbox Conduit on this machine, never run by
/// itself:
///
///     AEGIS_MERGE_GATEWAY=http://localhost:18990 AEGIS_TEST_TOKEN=<token> \
///     AEGIS_MERGE_STORES=<folder with Plugins/{fuel,reps,vitals}> \
///     swift test --filter GatewayMergeLiveTests
///
/// `testLostAnswers` also needs AEGIS_MERGE_RULES, the rules file of a proxy
/// in between that spoils the calls named there: `<plugin>/<tool> <how> <times>`
/// with late (cut, and it reaches Conduit 10 s afterwards), queued (it waits
/// there behind another writer, and is cut) and garbled.
///
/// `testKilledThenOpenedAgain` needs AEGIS_MERGE_NOTES, a file that does not
/// exist yet, and is run twice.
///
/// The stores and the sandbox are written to: invented data only.
@MainActor
final class GatewayMergeLiveTests: XCTestCase {
    func testBothWaysAndUndo() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let address = env["AEGIS_MERGE_GATEWAY"], let token = env["AEGIS_TEST_TOKEN"], let stores = env["AEGIS_MERGE_STORES"],
              let test = TestGateway.parse(arguments: [TestGateway.flag + address], environment: env) else {
            throw XCTSkip("needs a sandbox Conduit")
        }
        let settings = test.settings
        let copy = StandaloneCopy(root: URL(fileURLWithPath: stores))
        let notes = FileManager.default.temporaryDirectory.appendingPathComponent("merge-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: notes) }

        func planned(_ from: MergeSide) async -> StoreMerge {
            let merge = StoreMerge(
                mode: .conduit, standalone: TimedEnd(end: LocalMergeEnd(plugins: copy), name: "iphone"),
                conduit: TimedEnd(end: GatewayMergeEnd(connection: { (settings, token) }), name: "conduit"), file: MergeNotesFile(url: notes))
            merge.choose(from: from)
            let began = Date()
            merge.prepare()
            await merge.settled()
            say(merge, "plan from \(from)", began)
            XCTAssertEqual(merge.stage, .planned)
            return merge
        }
        func apply(_ merge: StoreMerge) async {
            let began = Date()
            await merge.apply()
            say(merge, "apply", began)
            XCTAssertEqual(merge.parts.map(\.state), [.applied, .applied, .applied])
        }

        await apply(planned(.standalone))
        await apply(planned(.conduit))
        let third = await planned(.standalone)
        for part in third.parts { XCTAssertEqual(part.report?.isEmpty, true, "\(part.plugin): a third merge has nothing to do") }

        await third.loadHistory()
        XCTAssertEqual(third.history.count, 2)
        third.cancel()
        let last = try XCTUnwrap(third.history.first)
        XCTAssertEqual(last.from, .conduit)
        let began = Date()
        await third.undo(last)
        say(third, "undo", began)
        XCTAssertEqual(third.parts.map(\.state), [.undone, .undone, .undone])
        await copy.close()
    }

    /// What the screen says after a lost answer is how it stays.
    func testLostAnswers() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let address = env["AEGIS_MERGE_GATEWAY"], let token = env["AEGIS_TEST_TOKEN"], let stores = env["AEGIS_MERGE_STORES"],
              let rules = env["AEGIS_MERGE_RULES"],
              let test = TestGateway.parse(arguments: [TestGateway.flag + address], environment: env) else {
            throw XCTSkip("needs a sandbox Conduit and a proxy")
        }
        let settings = test.settings
        let copy = StandaloneCopy(root: URL(fileURLWithPath: stores))
        let gateway = GatewayMergeEnd(connection: { (settings, token) })
        let notes = FileManager.default.temporaryDirectory.appendingPathComponent("merge-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: notes) }
        func spoil(_ call: String, _ how: String) throws { try "\(call) \(how) 1\n".write(toFile: rules, atomically: true, encoding: .utf8) }
        /// The state of the newest merge of the meals on Conduit.
        func stands() async throws -> String? {
            let data = try await gateway.call(.fuel, "merge_receipts", Data("{}".utf8))
            let answer = try JSONDecoder().decode(JSONValue.self, from: data)
            return answer.objectValue?["receipts"]?.arrayValue?.first?.objectValue?["state"]?.stringValue
        }
        func new() -> StoreMerge {
            let merge = StoreMerge(
                mode: .conduit, standalone: LocalMergeEnd(plugins: copy), conduit: gateway, file: MergeNotesFile(url: notes))
            merge.choose(from: .standalone)
            return merge
        }
        func timed(_ merge: StoreMerge, _ what: String, _ call: () async -> Void) async -> MergePartState? {
            let began = Date()
            await call()
            say(merge, what, began)
            return merge.part(.fuel)?.state
        }
        let arrived: UInt64 = 13_000_000_000

        let merge = new()
        merge.prepare()
        await merge.settled()
        try spoil("fuel/merge_apply", "late")
        let late = await timed(merge, "apply, arrives 10 s after the cut") { await merge.apply() }
        XCTAssertEqual(late, .failed)
        try await Task.sleep(nanoseconds: arrived)
        let nothing = try await stands()
        XCTAssertNil(nothing, "it was applied after all")

        merge.prepareRest()
        await merge.settled()
        try spoil("fuel/merge_apply", "garbled")
        let garbled = await timed(merge, "apply, unreadable answer") { await merge.apply() }
        XCTAssertEqual(garbled, .applied)

        try spoil("fuel/merge_undo", "late")
        let kept = await timed(merge, "undo, arrives 10 s after the cut") { await merge.undo() }
        XCTAssertEqual(kept, .applied)
        try await Task.sleep(nanoseconds: arrived)
        let still = try await stands()
        XCTAssertEqual(still, "applied")

        try spoil("fuel/merge_undo", "queued")
        let undone = await timed(merge, "undo, queued behind a slow write") { await merge.undo() }
        try await Task.sleep(nanoseconds: arrived)
        let after = try await stands()
        XCTAssertEqual(after, undone?.rawValue)
        if undone == .applied { await merge.undo() }

        // Merged again, and an undo whose answer cannot be read.
        let again = new()
        again.prepare()
        await again.settled()
        await again.apply()
        try spoil("fuel/merge_undo", "garbled")
        let unreadable = await timed(again, "undo, unreadable answer") { await again.undo() }
        XCTAssertEqual(unreadable, .undone)

        let next = new()
        next.prepare()
        await next.settled()
        try spoil("fuel/merge_apply", "queued")
        let applied = await timed(next, "apply, queued behind a slow write") { await next.apply() }
        XCTAssertTrue(applied == .applied || applied == .failed)
        try await Task.sleep(nanoseconds: arrived)
        let finally = try await stands()
        XCTAssertEqual(finally == "applied", applied == .applied)
        await copy.close()
    }

    /// Conduit kills a plugin that takes too long. Needs a proxy whose
    /// `freeze` stops fuel's process while it writes, and a short
    /// `timeout_seconds` in fuel's entry.
    func testStoppedByTheTimeLimit() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let address = env["AEGIS_MERGE_GATEWAY"], let token = env["AEGIS_TEST_TOKEN"], let stores = env["AEGIS_MERGE_STORES"],
              let rules = env["AEGIS_MERGE_RULES"], env["AEGIS_MERGE_FREEZE"] != nil,
              let test = TestGateway.parse(arguments: [TestGateway.flag + address], environment: env) else {
            throw XCTSkip("needs a sandbox Conduit and a proxy that freezes a plugin")
        }
        let settings = test.settings
        let copy = StandaloneCopy(root: URL(fileURLWithPath: stores))
        let gateway = GatewayMergeEnd(connection: { (settings, token) })
        let notes = FileManager.default.temporaryDirectory.appendingPathComponent("merge-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: notes) }
        func freeze(_ call: String) throws { try "\(call) freeze 1\n".write(toFile: rules, atomically: true, encoding: .utf8) }
        /// The digest of all of Conduit's meals.
        func meals() async throws -> String? {
            let data = try await gateway.call(.fuel, "merge_export", Data(#"{"peer":"nobody-0","page":0}"#.utf8))
            return try JSONDecoder().decode(JSONValue.self, from: data).objectValue?["header"]?.objectValue?["digest"]?.stringValue
        }
        let merge = StoreMerge(
            mode: .conduit, standalone: LocalMergeEnd(plugins: copy), conduit: gateway, file: MergeNotesFile(url: notes))
        merge.choose(from: .standalone)
        merge.prepare()
        await merge.settled()
        let before = try await meals()
        XCTAssertNotNil(before)

        try freeze("fuel/merge_apply")
        var began = Date()
        await merge.apply()
        say(merge, "apply, stopped by the time limit", began)
        XCTAssertEqual(merge.part(.fuel)?.state, .failed)
        XCTAssertTrue(merge.part(.fuel)?.problem?.hasPrefix("Nothing was changed. Conduit stopped fuel after") == true, merge.part(.fuel)?.problem ?? "")
        XCTAssertNotNil(merge.part(.fuel)?.configLines)
        let same = try await meals()
        XCTAssertEqual(same, before, "a part of the merge was left")

        merge.prepareRest()
        await merge.settled()
        await merge.apply()
        XCTAssertEqual(merge.part(.fuel)?.state, .applied)
        let merged = try await meals()
        XCTAssertNotEqual(merged, before)

        try freeze("fuel/merge_undo")
        began = Date()
        await merge.undo()
        say(merge, "undo, stopped by the time limit", began)
        XCTAssertEqual(merge.part(.fuel)?.state, .applied)
        let still = try await meals()
        XCTAssertEqual(still, merged, "a part of the undo was left")
        await merge.undo()
        XCTAssertEqual(merge.part(.fuel)?.state, .undone)
        let back = try await meals()
        XCTAssertEqual(back, before)
        await copy.close()
    }

    /// Two runs with one AEGIS_MERGE_NOTES file. The first merges and is
    /// killed from outside while a plugin's part is under way; the second
    /// finds out what was done and does the rest.
    func testKilledThenOpenedAgain() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let address = env["AEGIS_MERGE_GATEWAY"], let token = env["AEGIS_TEST_TOKEN"], let stores = env["AEGIS_MERGE_STORES"],
              let notes = env["AEGIS_MERGE_NOTES"],
              let test = TestGateway.parse(arguments: [TestGateway.flag + address], environment: env) else {
            throw XCTSkip("needs a sandbox Conduit and a notes file")
        }
        let settings = test.settings
        let copy = StandaloneCopy(root: URL(fileURLWithPath: stores))
        let merge = StoreMerge(
            mode: .conduit, standalone: LocalMergeEnd(plugins: copy),
            conduit: GatewayMergeEnd(connection: { (settings, token) }), file: MergeNotesFile(url: URL(fileURLWithPath: notes)))
        guard FileManager.default.fileExists(atPath: notes) else {
            merge.choose(from: .standalone)
            merge.prepare()
            await merge.settled()
            say(merge, "planned, to be killed", Date())
            await merge.apply()
            return XCTFail("it was not killed")
        }
        let began = Date()
        await merge.open()
        say(merge, "opened again", began)
        XCTAssertTrue(merge.interrupted)
        XCTAssertFalse(merge.hasUnknown)
        merge.prepareRest()
        await merge.settled()
        await merge.apply()
        say(merge, "the rest", began)
        XCTAssertEqual(merge.parts.map(\.state), [.applied, .applied, .applied])
        print("MERGE only here:", merge.onlyHere.formatted())
        let why = await merge.removalProblem()
        XCTAssertNil(why)
        await copy.close()
    }

    private func say(_ merge: StoreMerge, _ what: String, _ began: Date) {
        print("MERGE \(what) \(String(format: "%.1f", Date().timeIntervalSince(began)))s")
        for part in merge.parts {
            let counts = MergeOutcome.allCases.map { "\($0.rawValue) \(part.report?.count($0) ?? 0)" }.joined(separator: ", ")
            print("MERGE   \(part.plugin.rawValue) \(part.state.rawValue) pages \(part.pages); \(counts); asked \(part.asked.count), alike \(part.report?.alike ?? 0), rows \(part.report?.rowChanges ?? 0) \(part.problem ?? "")")
        }
    }
}
