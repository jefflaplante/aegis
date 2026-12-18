#if canImport(Metal) && canImport(MetalKit)
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import AegisDesign

final class RidgelineTests: XCTestCase {
    /// What a frame costs at a large tile's size (900 x 320 points at 2x),
    /// printed for docs/performance.md. Bounds are loose: they catch a
    /// change that makes a frame many times dearer, not a slow machine.
    func testCostOfAFrame() throws {
        guard let renderer = RidgelineRenderer() else { throw XCTSkip("no Metal device") }
        let rows = 120, bands = 64
        func frame(_ i: Int) -> RidgelineFrame {
            var values = [Float](repeating: 0, count: rows * bands)
            for r in 0..<rows {
                for b in 0..<bands {
                    let x = Float(b) / Float(bands - 1), t = Float(r + i) * 0.3
                    values[r * bands + b] = min(1, 0.7 * exp(-pow((x - 0.3 - 0.1 * sin(t)) / 0.08, 2))
                        + 0.4 * exp(-pow((x - 0.65) / 0.06, 2)) * (0.5 + 0.5 * cos(t)))
                }
            }
            return RidgelineFrame(rows: rows, bands: bands, values: values, scroll: Float(i % 10) / 10)
        }
        _ = renderer.measure(frame, width: 1800, height: 640, count: 20)  // warm up
        let r = try XCTUnwrap(renderer.measure(frame, width: 1800, height: 640, count: 300))
        let cpu = r.frameMsPerFrame, gpu = r.gpuMsPerFrame
        print(String(format: "ridgeline frame 1800x640 px: cpu %.3f ms, gpu %.3f ms; at 30 fps cpu %.2f%% of a core, gpu %.1f%%",
                     cpu, gpu, cpu * 3, gpu * 3))
        XCTAssertEqual(r.frames, 300)
        XCTAssertGreaterThan(r.gpuFrames, 250)
        XCTAssertLessThan(cpu, 2)
        XCTAssertLessThan(gpu, 8)
    }

    /// Draws one frame off screen. Set AEGIS_SNAPSHOT_DIR to keep it as a PNG.
    func testDrawsAFrame() throws {
        guard let renderer = RidgelineRenderer() else { throw XCTSkip("no Metal device") }
        let rows = 120, bands = 64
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
        // Short and tall, sharp and blurred, at the amplitude the tile starts at.
        for (name, height, blur) in [("ridgeline", 520, true), ("ridgeline-tall", 1100, true), ("ridgeline-sharp", 520, false)] {
            renderer.style.amplitude = 2.5
            renderer.style.blur = blur
            let image = try XCTUnwrap(renderer.picture(frame, width: 900, height: height))
            XCTAssertEqual(image.height, height)
            if let dir = ProcessInfo.processInfo.environment["AEGIS_SNAPSHOT_DIR"] {
                let url = URL(fileURLWithPath: dir).appendingPathComponent(name + ".png")
                let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
                CGImageDestinationAddImage(dest, image, nil)
                XCTAssertTrue(CGImageDestinationFinalize(dest))
            }
        }
    }
}
#endif
