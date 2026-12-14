#if canImport(Metal) && !os(watchOS)
import Metal
import XCTest
@testable import AegisDesign

/// The avatar drawn by the GPU (`--metal-avatar`).
final class CoreMetalAvatarTests: XCTestCase {
    /// The shaders are compiled from their source when the avatar is first
    /// shown, so a mistake in them shows nowhere at build time but here.
    func testTheShadersCompile() throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("no GPU on this machine")
        }
        let library = try device.makeLibrary(source: CoreMetalShaders.source, options: nil)
        for name in ["halo_vertex", "halo_fragment", "line_vertex", "line_fragment", "disc_vertex", "disc_fragment"] {
            XCTAssertNotNil(library.makeFunction(name: name), name)
        }
    }

    func testEveryFibreAndDendriteIsGivenToTheGPU() {
        let curves = CoreMetalRenderer.curves()
        XCTAssertEqual(curves.count, NeuralGeometry.fibres.count + NeuralGeometry.twigs.count)
        let cells = UInt32(NeuralGeometry.cells.count)
        XCTAssertTrue(curves.allSatisfy { $0.cells.x < cells && $0.cells.y < cells })
        XCTAssertEqual(curves.filter { $0.cells.z == 0 }.count, NeuralGeometry.fibres.count)
    }

    /// What the shaders read must be laid out as they declare it.
    func testWhatTheGPUReadsIsTheSizeTheShadersExpect() {
        XCTAssertEqual(MemoryLayout<CoreMetalRenderer.Uniforms>.stride, 80)
        XCTAssertEqual(MemoryLayout<CoreMetalRenderer.CellGPU>.stride, 32)
        XCTAssertEqual(MemoryLayout<CoreMetalRenderer.CurveGPU>.stride, 64)
    }
}
#endif
