#if os(macOS)
@testable import AegisCore
@testable import AegisScene
import AppKit
import SwiftUI
import XCTest

/// Chips in a row keep their own width and go onto another line when the
/// row is full: none is drawn over the next one or past the edge.
@MainActor
final class ChipRowTests: XCTestCase {
    private static let widths: [CGFloat] = [160, 240, 320, 420, 640]

    /// The key of the Vitamins tile and sheet, as fuel sends it.
    private static let key = (["Food", "Supplements", "| Recommended", "| Upper limit"], #""type": "grid", "min_cell": 80, "gap": 6"#)
    /// The macros under a meal, with figures as large as they get.
    private static let macros = (["12,480 kcal", "P 1,284.5 g", "C 1,630.2 g", "F 1,049.5 g", "A 1,120 g"], #""type": "grid", "min_cell": 64, "gap": 6"#)
    private static let row = (["CUT", "HIGH PROTEIN", "TRAINING-DAY SHIFT"], #""type": "stack", "axis": "h", "gap": 6"#)

    private func scene(_ row: ([String], String)) throws -> SceneNode {
        let chips = row.0.map { #"{"type": "text", "style": "chip", "value": "\#($0)"}"# }.joined(separator: ",")
        let json = #"{"type": "stack", "children": [{\#(row.1), "children": [\#(chips)]}]}"#
        return try XCTUnwrap(SceneNode(try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))))
    }

    private final class Found { var frames: [String: CGRect] = [:] }

    /// Where each chip is laid out, by what it says.
    private func frames(_ node: SceneNode, width: CGFloat) -> [String: CGRect] {
        let found = Found()
        let view = SceneNodeView(node: node)
            .environment(\.chipFrame) { found.frames[$0] = $1 }
            .frame(width: width, height: 900, alignment: .topLeading)
        let host = NSHostingView(rootView: view)
        host.frame = CGRect(x: 0, y: 0, width: width, height: 900)
        host.layoutSubtreeIfNeeded()
        return found.frames
    }

    private func check(_ row: ([String], String), scale: CGFloat) throws {
        let node = try scene(row)
        for width in Self.widths {
            let chips = frames(node, width: width)
            let at = "\(Int(width)) pt at \(scale)"
            XCTAssertEqual(Set(chips.keys), Set(row.0), at)
            for (name, frame) in chips {
                XCTAssertGreaterThan(frame.width, 10, "\(name), \(at)")
                XCTAssertGreaterThanOrEqual(frame.minX, -0.5, "\(name) starts before the edge, \(at)")
                XCTAssertLessThanOrEqual(frame.maxX, width + 0.5, "\(name) runs past the edge, \(at)")
                for (other, second) in chips where other > name {
                    let shared = frame.insetBy(dx: 0.25, dy: 0.25).intersection(second.insetBy(dx: 0.25, dy: 0.25))
                    XCTAssertTrue(shared.isNull || shared.isEmpty, "\(name) and \(other) overlap, \(at)")
                }
            }
        }
    }

    private func checkAtEveryScale(_ row: ([String], String)) throws {
        let was = Theme.textScale
        defer { Theme.textScale = was }
        for scale in TextScale.steps.map({ CGFloat($0) }) {
            Theme.textScale = scale
            try check(row, scale: scale)
        }
    }

    func testTheVitaminKeyDoesNotOverlap() throws { try checkAtEveryScale(Self.key) }
    func testLargeMacrosDoNotOverlap() throws { try checkAtEveryScale(Self.macros) }
    func testARowOfChipsDoesNotOverlap() throws { try checkAtEveryScale(Self.row) }
}
#endif
