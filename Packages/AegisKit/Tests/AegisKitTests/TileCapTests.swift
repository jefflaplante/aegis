#if os(macOS)
import AegisCore
@testable import AegisScene
import AppKit
import SwiftUI
import XCTest
@testable import AegisKit

/// A home tile's body held to its height (`CappedTileBody`): as tall as
/// its content up to the cap, then the cap, with the rest scrolled to.
@MainActor
final class TileCapTests: XCTestCase {
    private func height<V: View>(_ view: V, width: CGFloat = 320) -> CGFloat {
        let host = NSHostingView(rootView: view.frame(width: width))
        host.layoutSubtreeIfNeeded()
        return host.fittingSize.height
    }

    func testAListTileIsHeldToTheDefaultCap() {
        let cap = CGFloat(TileHeight.defaultCap) * Theme.textScale
        XCTAssertEqual(height(CappedTileBody(maxHeight: nil, mostlyList: true) { Color.red.frame(height: 900) }), cap, accuracy: 0.5)
        // One that fits is as tall as it is.
        XCTAssertEqual(height(CappedTileBody(maxHeight: nil, mostlyList: true) { Color.red.frame(height: 200) }), 200, accuracy: 0.5)
    }

    func testTheGatewaysHeightHolds() {
        XCTAssertEqual(height(CappedTileBody(maxHeight: 300, mostlyList: false) { Color.red.frame(height: 900) }), 300, accuracy: 0.5)
        XCTAssertEqual(height(CappedTileBody(maxHeight: 300, mostlyList: false) { Color.red.frame(height: 120) }), 120, accuracy: 0.5)
    }

    func testOtherTilesAreAsTheyWere() {
        XCTAssertEqual(height(CappedTileBody(maxHeight: nil, mostlyList: false) { Color.red.frame(height: 700) }), 700, accuracy: 0.5)
    }

    func testOnAPhoneTheCapIsPartOfThePage() {
        let view = CappedTileBody(maxHeight: nil, mostlyList: true) { Color.red.frame(height: 900) }
            .environment(\.homeCompactPageHeight, 500)
        XCTAssertEqual(height(view), 300, accuracy: 0.5)
    }
}
#endif
