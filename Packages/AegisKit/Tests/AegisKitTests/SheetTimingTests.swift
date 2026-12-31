import AegisCore
@testable import AegisScene
import XCTest
@testable import AegisKit

/// The opening of a sheet as the model drives it: what is sent, answered,
/// refused, closed first and answered for nobody.
@MainActor
final class SheetTimingTests: XCTestCase {
    private final class Outbox: @unchecked Sendable {
        private let lock = NSLock()
        private var ids: [String] = []
        func take(_ data: Data) {
            guard let frame = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  frame["type"] as? String == "surface_sheet_open", let id = frame["request_id"] as? String
            else { return }
            lock.withLock { ids.append(id) }
        }
        var asked: [String] { lock.withLock { ids } }
    }

    private let outbox = Outbox()
    private var model: AppModel!
    private let sheet = "plugin.recipes.recipe.0123456789ab"

    override func setUp() async throws {
        model = AppModel()
        let box = outbox
        model.gateway = GatewayConnection(outbox: { box.take($0) })
        model.connection = .online
        model.gatewaySupports = [Capability.surfaceListV1, Capability.surfaceSheetV1]
        Perf.sheets.end(nil, .closed, now: Perf.registry.now())
        Perf.sheets.clearRecent()
    }

    override func tearDown() async throws {
        model.closeSheet()
        model.connection = .idle
        model.gateway = nil
        model = nil
        Perf.sheets.clearRecent()
    }

    private func open() async throws -> String {
        let count = outbox.asked.count
        model.openListSheet(ListRowKey(widgetID: "plugin.recipes.list", nodeID: "rows", itemID: "r1"), title: "Soup")
        for _ in 0..<100 where outbox.asked.count == count { try await Task.sleep(nanoseconds: 2_000_000) }
        return try XCTUnwrap(outbox.asked.last)
    }

    private func answer(_ id: String) -> SurfaceSheetIn {
        SurfaceSheetIn(
            requestID: id, ok: true, sheetID: sheet,
            widget: SurfaceWidget(id: sheet, title: "Soup", root: .object(["type": .string("text"), "text": .string("Hot")])))
    }

    func testAnOpenedSheetHasEveryPart() async throws {
        let id = try await open()
        Perf.sheets.received(id, now: Perf.registry.now(), bytes: 512)
        model.handleSurfaceSheet(answer(id))
        XCTAssertTrue(Perf.sheets.recent.isEmpty, "not open until its contents are in the window")
        Perf.sheets.built(id, now: Perf.registry.now())
        MainThreadWatch.shared.start()
        model.perfSheetShown(id)
        for _ in 0..<100 where Perf.sheets.recent.isEmpty { try await Task.sleep(nanoseconds: 5_000_000) }
        let record = try XCTUnwrap(Perf.sheets.recent.last)
        XCTAssertEqual(record.outcome, .opened)
        XCTAssertEqual(record.bytes, 512)
        for part in [record.queueMS, record.roundTripMS, record.mainWaitMS, record.buildMS, record.drawMS] {
            XCTAssertNotNil(part)
        }
        let text = AppModel.diagnosticsText(Perf.registry.snapshot(), turns: [], sheets: [record])
        XCTAssertTrue(text.contains("\nsheet at="))
        for name in ["recipes", sheet, "Soup", "Hot", id] { XCTAssertFalse(text.contains(name), name) }
    }

    func testASheetClosedBeforeItsAnswerAndTheAnswerNobodyWaitsFor() async throws {
        let id = try await open()
        model.closeSheet()
        XCTAssertEqual(Perf.sheets.recent.map(\.outcome), [.closed])
        Perf.sheets.received(id, now: Perf.registry.now(), bytes: 512)
        model.handleSurfaceSheet(answer(id))
        XCTAssertNil(model.openSheet)
        XCTAssertEqual(Perf.sheets.recent.map(\.outcome), [.closed])
        XCTAssertNil(Perf.sheets.recent.last?.bytes)
    }

    func testARefusalAndSilence() async throws {
        let first = try await open()
        model.handleSurfaceSheet(SurfaceSheetIn(requestID: first, ok: false, code: "busy"))
        model.closeSheet()
        let second = try await open()
        model.handleSurfaceSheet(SurfaceSheetIn(requestID: second, ok: false, code: "no_answer"))
        XCTAssertEqual(Perf.sheets.recent.map(\.outcome), [.failed, .noAnswer])
        // As it was: an answer after that changes nothing on the screen.
        Perf.sheets.received(second, now: Perf.registry.now(), bytes: 5)
        model.handleSurfaceSheet(answer(second))
        XCTAssertNotNil(model.openSheet?.failure)
        XCTAssertNotNil(Perf.sheets.recent.last?.lateMS)
    }
}
