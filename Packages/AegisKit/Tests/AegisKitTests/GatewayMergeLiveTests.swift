import AegisCore
import AegisFitness
import Foundation
import XCTest
@testable import AegisKit

/// A merge over HTTP with a sandbox Conduit on this machine, never run by
/// itself:
///
///     AEGIS_MERGE_GATEWAY=http://localhost:18990 AEGIS_TEST_TOKEN=<token> \
///     AEGIS_MERGE_STORES=<folder with Plugins/{fuel,reps,vitals}> \
///     swift test --filter GatewayMergeLiveTests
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
                mode: .conduit, standalone: LocalMergeEnd(plugins: copy),
                conduit: GatewayMergeEnd(connection: { (settings, token) }), file: MergeNotesFile(url: notes))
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

    private func say(_ merge: StoreMerge, _ what: String, _ began: Date) {
        print("MERGE \(what) \(String(format: "%.1f", Date().timeIntervalSince(began)))s")
        for part in merge.parts {
            let counts = MergeOutcome.allCases.map { "\($0.rawValue) \(part.report?.count($0) ?? 0)" }.joined(separator: ", ")
            print("MERGE   \(part.plugin.rawValue) \(part.state.rawValue) pages \(part.pages); \(counts); asked \(part.asked.count), alike \(part.report?.alike ?? 0), rows \(part.report?.rowChanges ?? 0) \(part.problem ?? "")")
        }
    }
}
