#if os(macOS)
import AppKit
import SwiftUI
import XCTest
@testable import AegisDesign

/// Renders the avatar to PNG files so its look can be reviewed without
/// launching an app. Skipped unless AEGIS_SNAPSHOT_DIR names a directory.
final class AvatarSnapshotTests: XCTestCase {
    @MainActor
    func testRenderAvatar() throws {
        guard let directory = ProcessInfo.processInfo.environment["AEGIS_SNAPSHOT_DIR"], !directory.isEmpty else {
            throw XCTSkip("Set AEGIS_SNAPSHOT_DIR to render avatar snapshots.")
        }
        let out = URL(fileURLWithPath: directory, isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

        let phases: [(phase: CorePhase, name: String)] = [
            (.offline, "offline"), (.idle, "idle"), (.listening, "listening"),
            (.thinking, "thinking"), (.speaking, "speaking"),
        ]
        let strip = HStack(spacing: 20) {
            ForEach(0..<phases.count, id: \.self) { index in
                VStack(spacing: 10) {
                    CoreView(phase: phases[index].phase, level: 0.7, frozenAt: 40.25 + Double(index) * 3.1)
                        .frame(width: 320, height: 320)
                    Text(phases[index].name.uppercased())
                        .font(.system(size: 13, weight: .medium, design: .monospaced))
                        .foregroundColor(Palette.dim)
                }
            }
        }
        .padding(24)
        .background(Palette.void)
        try write(strip, to: out.appendingPathComponent("avatar-phases.png"))

        let large = CoreView(phase: .thinking, frozenAt: 52.6)
            .frame(width: 640, height: 640)
            .padding(20)
            .background(Palette.void)
        try write(large, to: out.appendingPathComponent("avatar-thinking.png"))

        let small = CoreView(phase: .idle, frozenAt: 61.4)
            .frame(width: 64, height: 64)
            .padding(8)
            .background(Palette.void)
        try write(small, to: out.appendingPathComponent("avatar-small.png"))
    }

    @MainActor
    private func write<Content: View>(_ view: Content, to url: URL) throws {
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        let image = try XCTUnwrap(renderer.cgImage, "ImageRenderer produced no image")
        let bitmap = NSBitmapImageRep(cgImage: image)
        let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        try data.write(to: url)
    }
}
#endif
