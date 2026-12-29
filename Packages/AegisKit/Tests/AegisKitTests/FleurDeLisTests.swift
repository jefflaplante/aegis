#if os(macOS)
@testable import AegisCore
import SwiftUI
import XCTest
@testable import AegisKit

@MainActor
final class FleurDeLisTests: XCTestCase {
    func testTheOutlineFillsItsFrame() throws {
        let box = CGRect(x: 0, y: 0, width: 22, height: 24), drawn = FleurDeLisOutline().path(in: box).boundingRect
        XCTAssertTrue(box.insetBy(dx: -0.01, dy: -0.01).contains(drawn))
        XCTAssertEqual(drawn.midX, box.midX, accuracy: 0.01, "both sides alike")
        XCTAssertGreaterThan(drawn.width, 19)
        XCTAssertEqual(drawn.height, 24, accuracy: 0.1)

        // Beside its neighbours, as large as on the wheel.
        let pages = [("home", "Home"), ("p9", "Maison"), ("energy", "Energy"), ("board", "Board"), ("health", "Health")]
            .enumerated().map { HomePageTiles(page: HomePage(id: $1.0, name: $1.1), number: $0 + 1, tiles: []) }
        let r = ImageRenderer(content: VStack(spacing: 12) {
            ForEach([false, true], id: \.self) { on in
                HStack(spacing: 12) { ForEach(pages) { HomePageWheelIcon(page: $0, inSlot: on) } }
            }
        }.padding(16).background(.black))
        r.scale = 4
        let image = try XCTUnwrap(r.cgImage)
        if let dir = ProcessInfo.processInfo.environment["AEGIS_SNAPSHOT_DIR"] {
            try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?
                .write(to: URL(fileURLWithPath: dir).appendingPathComponent("fleur.png"))
        }
    }
}
#endif
