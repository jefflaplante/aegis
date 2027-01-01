#if os(macOS)
import AegisCore
import AppKit
import SwiftUI
import XCTest
@testable import AegisKit

/// A view must not be brought up to date in the middle of the model taking
/// a sheet's answer. The model says it changes before it has: a view built
/// then reads what was there before, and depends on being built once more.
@MainActor
final class SheetAnswerViewTests: XCTestCase {
    private final class Seen {
        var builds: [String?] = []
    }

    private struct Probe: View {
        @ObservedObject var model: AppModel
        let seen: Seen

        var body: some View {
            let _ = seen.builds.append(model.openSheet?.sheetID)
            Text(verbatim: model.sheetWidget(model.openSheet?.sheetID)?.title ?? "Opening")
        }
    }

    private let sheet = "plugin.recipes.recipe.0123456789ab"
    private var model: AppModel!
    private var window: NSWindow!
    private let seen = Seen()

    override func setUp() async throws {
        _ = NSApplication.shared
        model = AppModel()
        model.openSheet = OpenSheet(
            origin: .row(ListRowKey(widgetID: "plugin.recipes.list", nodeID: "rows", itemID: "r1")),
            requestID: "q1", title: "Soup")
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: Probe(model: model, seen: seen))
        window.orderFrontRegardless()
        turn()
        seen.builds = []
    }

    override func tearDown() async throws {
        window.close()
        window = nil
        model = nil
    }

    private func turn() {
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    }

    private var widget: SurfaceWidget {
        SurfaceWidget(id: sheet, title: "Soup", root: .object(["type": .string("text"), "text": .string("Hot")]))
    }

    private func check(line: UInt = #line) {
        XCTAssertEqual(seen.builds, [], "built while the answer was being taken", line: line)
        turn()
        XCTAssertEqual(seen.builds.last, sheet, line: line)
        XCTAssertFalse(seen.builds.contains(nil), "built with what was there before", line: line)
    }

    /// The answer brings the contents itself: two changes in a row.
    func testAnAnswerWithItsContentsIsTakenBeforeAnythingIsBuilt() {
        model.handleSurfaceSheet(SurfaceSheetIn(requestID: "q1", ok: true, sheetID: sheet, widget: widget))
        check()
    }

    /// The gateway puts the contents first and answers right behind it.
    func testAnAnswerRightBehindItsContentsIsTakenBeforeAnythingIsBuilt() {
        model.apply(SurfaceOp(scope: HomeBoard.slot, op: "widget.put", rev: model.home.rev + 1, widget: widget))
        model.handleSurfaceSheet(SurfaceSheetIn(requestID: "q1", ok: true, sheetID: sheet, widget: widget))
        check()
    }

    func testARefusalBehindAnotherChangeIsTakenBeforeAnythingIsBuilt() {
        model.busy.toggle()
        model.handleSurfaceSheet(SurfaceSheetIn(requestID: "q1", ok: false, code: "busy"))
        XCTAssertEqual(seen.builds.count, 0)
        turn()
        XCTAssertNotNil(model.openSheet?.failure)
        XCTAssertFalse(seen.builds.isEmpty)
    }
}
#endif
