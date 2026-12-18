#if canImport(Metal) && canImport(MetalKit)
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import AegisDesign

final class RidgelineTests: XCTestCase {
    /// Draws one frame off screen. Set AEGIS_SNAPSHOT_DIR to keep it as a PNG.
    func testDrawsAFrame() throws {
        guard let renderer = RidgelineRenderer() else { throw XCTSkip("no Metal device") }
        let rows = 36, bands = 64
        var values: [Float] = []
        for r in 0..<rows {
            for b in 0..<bands {
                let x = Float(b) / Float(bands - 1)
                let t = Float(r) * 0.35
                let v = 0.6 * exp(-pow((x - 0.2 - 0.05 * sin(t)) / 0.06, 2))
                    + 0.45 * exp(-pow((x - 0.5 + 0.08 * cos(t * 0.7)) / 0.08, 2))
                    + 0.3 * exp(-pow((x - 0.75) / 0.05, 2)) * (0.5 + 0.5 * sin(t * 1.3))
                    + 0.05 * (sin(x * 70 + t * 4) + 1)
                values.append(min(1, v))
            }
        }
        let frame = RidgelineFrame(rows: rows, bands: bands, values: values, scroll: 0.4)
        let image = try XCTUnwrap(renderer.picture(frame, width: 900, height: 520))
        XCTAssertEqual(image.width, 900)
        if let dir = ProcessInfo.processInfo.environment["AEGIS_SNAPSHOT_DIR"] {
            let url = URL(fileURLWithPath: dir).appendingPathComponent("ridgeline.png")
            let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
            CGImageDestinationAddImage(dest, image, nil)
            XCTAssertTrue(CGImageDestinationFinalize(dest))
        }
    }
}
#endif
