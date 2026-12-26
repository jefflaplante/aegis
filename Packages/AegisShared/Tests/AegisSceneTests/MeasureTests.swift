@testable import AegisCore
@testable import AegisScene
import CoreGraphics
import Foundation
import XCTest

/// A measured size written to state lays the view out again. The Mac froze
/// (0.31.0, 556) with SwiftUI running update after update in one run-loop
/// pass on the Journal page: a measurement that never settled.
@MainActor
final class MeasureTests: XCTestCase {
    func testAChangeUnderHalfAPointIsNotWritten() {
        var height: CGFloat = 100
        Measure.set(&height, to: 100.3, site: "test height")
        XCTAssertEqual(height, 100)
        Measure.set(&height, to: 100.6, site: "test height")
        XCTAssertEqual(height, 100.6)

        var unknown: CGFloat?
        Measure.set(&unknown, to: 0.2, site: "test height")
        XCTAssertEqual(unknown, 0.2, "the first measurement is always kept")

        var rows: [String: CGFloat] = ["a": 20]
        Measure.set(&rows["a"], to: 20.4, site: "test row", id: "a")
        Measure.set(&rows["b"], to: 18, site: "test row", id: "b")
        XCTAssertEqual(rows, ["a": 20, "b": 18])

        var middle = CGPoint(x: 10, y: 10)
        Measure.set(&middle, to: CGPoint(x: 10.2, y: 10.4), site: "test point")
        XCTAssertEqual(middle, CGPoint(x: 10, y: 10))
        Measure.set(&middle, to: CGPoint(x: 10.2, y: 11), site: "test point")
        XCTAssertEqual(middle, CGPoint(x: 10.2, y: 11))
    }

    /// A place that changes more than `burst` times in a second is held
    /// until the second is over; other places, and the next second, are not.
    func testAPlaceThatDoesNotSettleIsHeldForTheRestOfTheSecond() {
        var gate = MeasureGate(burst: 3)
        let start = Date(timeIntervalSinceReferenceDate: 1000)
        let verdicts = (0..<6).map { gate.admit("row|a", now: start.addingTimeInterval(Double($0) * 0.01)) }
        XCTAssertEqual(verdicts, [.write, .write, .write, .held(first: true), .held(first: false), .held(first: false)])
        XCTAssertEqual(gate.admit("row|b", now: start.addingTimeInterval(0.1)), .write)
        XCTAssertEqual(gate.admit("row|a", now: start.addingTimeInterval(1.0)), .write)
    }

    /// Two sizes that feed each other, one way and then the other, as a
    /// line that wraps at one width and not the other: without the hold
    /// this would never stop.
    func testAnOscillationStopsAndIsNoted() {
        HangTrail.shared.clear()
        Measure.gate = MeasureGate(burst: Measure.burst)
        var height: CGFloat = 20
        var written = 0
        for step in 0..<10_000 {
            let before = height
            Measure.set(&height, to: step.isMultiple(of: 2) ? 36 : 20, site: "test wrap")
            if height != before { written += 1 }
        }
        XCTAssertLessThanOrEqual(written, Measure.burst)
        XCTAssertTrue(HangTrail.shared.lines().contains { $0.contains("measured test wrap held: it did not settle") })
        HangTrail.shared.clear()
    }
}

#if os(macOS)
import AppKit
import SwiftUI

/// A journal list tile, as the Journal page shows it, takes a burst of
/// changes to its rows while its width moves by fractions of a point (a
/// window being resized, a conversation column beside it). Its rows'
/// measured heights must settle after each one, not write again and again.
@MainActor
final class JournalTileSettleTests: XCTestCase {
    private func node(tick: Int) throws -> SceneNode {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("AegisCoreTests/Fixtures/list_journal.json")
        guard case .object(var object) = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: url)),
              case .array(var items) = object["items"] ?? .null
        else { return try XCTUnwrap(nil as SceneNode?) }
        // A row that arrives and goes, with a long title that wraps.
        if tick.isMultiple(of: 2) {
            items.append(.object([
                "id": .string("new\(tick)"), "icon": .string("bujo-task"),
                "title": .string("Pulled the actual entries and my earlier guess was off a bit, so the log is fixed \(tick)"),
            ]))
        }
        object["items"] = .array(items)
        return try XCTUnwrap(SceneNode(.object(object)))
    }

    private func tile(_ node: SceneNode, width: CGFloat) -> some View {
        GeometryReader { _ in
            VStack(spacing: 0) {
                HUDPanel(title: "Morning", trailing: "Mon 21", padding: 12) {
                    ListNodeView(node: node)
                }
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity)
                Color.clear
            }
            .padding(12)
        }
        .frame(width: width, height: 700)
    }

    private func settle(_ host: NSView) {
        for _ in 0..<5 {
            host.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
        }
    }

    func testTheRowsSettleAfterEachChange() throws {
        Measure.gate = MeasureGate(burst: Measure.burst)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 600, height: 700), styleMask: [.borderless], backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let host = NSHostingView(rootView: AnyView(tile(try node(tick: 0), width: 600)))
        window.contentView = host
        window.orderBack(nil)
        settle(host)

        // Nothing changes: nothing is written.
        let still = Measure.writes
        for _ in 0..<10 {
            host.rootView = AnyView(tile(try node(tick: 0), width: 600))
            settle(host)
        }
        XCTAssertEqual(Measure.writes - still, 0, "an unchanged tile wrote its sizes again")

        // A burst of changes at widths a fraction of a point apart.
        let before = Measure.writes
        let steps = 40
        for step in 1...steps {
            let width = 600 - CGFloat(step) * 3.3 + (step.isMultiple(of: 2) ? 0.25 : 0)
            host.rootView = AnyView(tile(try node(tick: step), width: width))
            settle(host)
        }
        // A handful of rows and the list's width per change, at most: far
        // from the thousands a loop writes.
        let perStep = Double(Measure.writes - before) / Double(steps)
        print("journal tile: \(Measure.writes - before) measured writes over \(steps) changes, \(perStep) per change")
        XCTAssertLessThanOrEqual(perStep, 20)

        // Settled at the last width: nothing more is written.
        let settled = Measure.writes
        settle(host)
        XCTAssertEqual(Measure.writes - settled, 0)
    }
}
#endif
