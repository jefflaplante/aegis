#if canImport(Metal) && !os(watchOS)
import Metal
import SwiftUI
import XCTest
#if os(macOS)
import AppKit
#endif
@testable import AegisDesign

/// The avatar drawn by the GPU.
final class CoreMetalAvatarTests: XCTestCase {
    /// The shaders are compiled from their source when the avatar is first
    /// shown, so a mistake in them shows nowhere at build time but here.
    func testTheShadersCompile() throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("no GPU on this machine")
        }
        let library = try device.makeLibrary(source: CoreMetalShaders.source, options: nil)
        let names = [
            "halo_vertex", "halo_fragment", "line_vertex", "line_fragment", "signal_vertex", "signal_fragment",
            "disc_vertex", "disc_fragment", "disc_glow_fragment", "ring_vertex", "ring_fragment", "whole_vertex",
            "blur_fragment", "lay_fragment",
        ]
        for name in names {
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

    /// The GPU draws the avatar unless the canvas was asked for at launch,
    /// a test is running, or what Metal needs could not be made.
    func testTheCanvasIsShownWhenAskedForUnderTestOrWithoutMetal() {
        XCTAssertTrue(CoreMetalAvatar.available(arguments: ["Aegis"], underTest: false, works: { true }))
        XCTAssertTrue(CoreMetalAvatar.available(arguments: ["Aegis", "--demo"], underTest: false, works: { true }))
        XCTAssertFalse(CoreMetalAvatar.available(arguments: ["Aegis", "--canvas-avatar"], underTest: false, works: { true }))
        XCTAssertFalse(CoreMetalAvatar.available(arguments: ["Aegis"], underTest: true, works: { true }))
        XCTAssertFalse(CoreMetalAvatar.available(arguments: ["Aegis"], underTest: false, works: { false }))
        // Here a test is running.
        XCTAssertFalse(CoreMetalAvatar.available)
        XCTAssertEqual(CoreMetalAvatar.canvasKey, "aegis.avatar.canvas")
    }

    /// What the shaders read must be laid out as they declare it.
    func testWhatTheGPUReadsIsTheSizeTheShadersExpect() {
        XCTAssertEqual(MemoryLayout<CoreMetalRenderer.Uniforms>.stride, 80)
        XCTAssertEqual(MemoryLayout<CoreMetalRenderer.CellGPU>.stride, 32)
        XCTAssertEqual(MemoryLayout<CoreMetalRenderer.CurveGPU>.stride, 64)
        XCTAssertEqual(MemoryLayout<CoreMetalRenderer.RingGPU>.stride, 64)
        XCTAssertEqual(MemoryLayout<CoreMetalRenderer.DrawGPU>.stride, 32)
    }

    #if os(macOS)
    /// Each phase drawn by the canvas (left) and by the GPU (right) at the
    /// same instant, with two motes and an event's ring, so the two can be
    /// compared by eye. Skipped unless AEGIS_SNAPSHOT_DIR names a directory.
    @MainActor
    func testRenderBothAvatarsSideBySide() throws {
        guard let directory = ProcessInfo.processInfo.environment["AEGIS_SNAPSHOT_DIR"], !directory.isEmpty else {
            throw XCTSkip("Set AEGIS_SNAPSHOT_DIR to render both avatars.")
        }
        guard let renderer = CoreMetalRenderer(layer: nil) else { throw XCTSkip("no GPU on this machine") }
        let out = URL(fileURLWithPath: directory, isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        for (index, phase) in CorePhase.allCases.enumerated() {
            for side in [280.0, 44.0] {
                let date = 40.25 + Double(index) * 3.1
                let pulse = CorePulse(kind: .tool, at: date - 0.35)
                let still = try XCTUnwrap(renderer.still(
                    CoreMetalRenderer.Shown(phase: phase, level: 0.7, satellites: 2, pulse: pulse),
                    at: .frozen(phase, at: date), points: side, scale: 2))
                let pair = HStack(spacing: 16) {
                    CoreView(phase: phase, level: 0.7, satellites: 2, pulse: pulse, frozenAt: date)
                        .frame(width: side, height: side)
                    Image(decorative: still, scale: 2).frame(width: side, height: side)
                }
                .padding(16)
                .background(Palette.void)
                let image = ImageRenderer(content: pair)
                image.scale = 2
                let cg = try XCTUnwrap(image.cgImage)
                let data = try XCTUnwrap(NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]))
                let size = side > 100 ? "" : "-small"
                try data.write(to: out.appendingPathComponent("both-\(index + 1)-\(phase)\(size).png"))
            }
        }
    }
    #endif

    /// The full rate is for when something moves quickly.
    func testTheAvatarRestsOnlyWhenNothingQuickIsShown() {
        typealias Shown = CoreMetalRenderer.Shown
        for phase in CorePhase.allCases {
            XCTAssertEqual(
                CoreMetalRenderer.atRest(Shown(phase: phase), date: 100), phase == .idle || phase == .offline, "\(phase)")
        }
        XCTAssertFalse(CoreMetalRenderer.atRest(Shown(phase: .idle, satellites: 1), date: 100), "work elsewhere orbits it")
        let pulse = CorePulse(kind: .done, at: 100)
        XCTAssertFalse(CoreMetalRenderer.atRest(Shown(phase: .idle, pulse: pulse), date: 100.1))
        XCTAssertTrue(CoreMetalRenderer.atRest(Shown(phase: .idle, pulse: pulse), date: 100.1 + CorePulse.duration))
    }

}
#endif
