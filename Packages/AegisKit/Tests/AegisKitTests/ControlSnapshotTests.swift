#if os(macOS)
import AegisCore
import AegisDesign
import AppKit
import SwiftUI
import XCTest
@testable import AegisKit

/// Renders the press particles and the saved-view picker to PNG files so
/// their look can be reviewed without launching an app. Skipped unless
/// AEGIS_SNAPSHOT_DIR names a directory.
final class ControlSnapshotTests: XCTestCase {
    @MainActor
    func testRenderControls() throws {
        guard let directory = ProcessInfo.processInfo.environment["AEGIS_SNAPSHOT_DIR"], !directory.isEmpty else {
            throw XCTSkip("Set AEGIS_SNAPSHOT_DIR to render control snapshots.")
        }
        let out = URL(fileURLWithPath: directory, isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

        let began = Date(timeIntervalSinceReferenceDate: 1000)
        func frame(_ title: String, after: Double, charges: Bool = false, fired: Double? = nil, ended: Double? = nil) -> some View {
            var spark = PressSpark(origin: CGPoint(x: 52, y: 22), seed: 11, began: began, charges: charges)
            spark.fired = fired.map { began.addingTimeInterval($0) }
            spark.ended = ended.map { began.addingTimeInterval($0) }
            return VStack(spacing: 14) {
                HUDButton(title: "Canvas") {}
                    .fixedSize()
                    .overlay(PressSparkView(spark: spark, frozenAt: began.addingTimeInterval(after)))
                    .frame(width: 220, height: 170)
                HUDLabel(text: title, color: Theme.dim, size: 9)
            }
        }
        let strip = HStack(spacing: 0) {
            frame("touch 60 ms", after: 0.06)
            frame("touch 220 ms", after: 0.22)
            frame("hold 300 ms", after: 0.30, charges: true)
            frame("hold 440 ms", after: 0.44, charges: true)
            frame("fired +90 ms", after: 0.54, charges: true, fired: 0.45)
            frame("fired +260 ms", after: 0.71, charges: true, fired: 0.45)
        }
        .padding(20)
        .background(Backdrop())
        try write(strip, to: out.appendingPathComponent("press-particles.png"))

        let picker = ZStack {
            Theme.void.opacity(0.82)
            SavedViewPanel(
                views: SavedViewsDemo.views.filter(\.isCanvas), emptyText: "", active: true, open: { _ in }, close: {})
                .padding(20)
        }
        .frame(width: 393, height: 520)
        .background(Backdrop())
        try write(picker, to: out.appendingPathComponent("saved-view-picker.png"))
    }

    @MainActor
    private func write<Content: View>(_ view: Content, to url: URL) throws {
        let renderer = ImageRenderer(content: view.environment(\.colorScheme, .dark))
        renderer.scale = 2
        let image = try XCTUnwrap(renderer.cgImage, "ImageRenderer produced no image")
        let bitmap = NSBitmapImageRep(cgImage: image)
        let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        try data.write(to: url)
    }
}
#endif
