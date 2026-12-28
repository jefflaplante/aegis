#if os(macOS)
@testable import AegisCore
@testable import AegisScene
import AppKit
import SwiftUI
import XCTest
@testable import AegisKit

/// The camera view in demo mode at the sizes it takes, as PNG files to look
/// at when AEGIS_SNAPSHOT_DIR names a directory.
final class CameraViewSnapshotTests: XCTestCase {
    @MainActor
    func testRenderTheCameraView() async throws {
        guard let directory = ProcessInfo.processInfo.environment["AEGIS_SNAPSHOT_DIR"], !directory.isEmpty else {
            throw XCTSkip("Set AEGIS_SNAPSHOT_DIR to render the camera view.")
        }
        let out = URL(fileURLWithPath: directory, isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let before = CameraDayLog.day(of: CameraDayLog.day(of: Date()).start.addingTimeInterval(-7200))
        let full = DemoCameras.events(before)
        for detection in [false, true] {
            let model = AppModel(), hub = model.cameraHub
            model.demoMode = true
            model.updateCameraSupport()
            hub.cameras = Dictionary(uniqueKeysWithValues: DemoCameras.list().map { ($0.id, $0) })
            await hub.events.load(before) { _ in full }
            await hub.events.load(CameraDayLog.day(of: Date())) { _ in DemoCameras.events(CameraDayLog.day(of: Date())) }
            let event = try XCTUnwrap(full.events.first { $0.camera == "demo-front-door" })
            for id in hub.cameras.keys {
                let data = DemoCameras.snapshot(id)
                if let image = await DisplayDecode.decode(data, for: .init(width: 320, height: 180, cover: true, scale: 1, cap: 320)) {
                    hub.shot(id).show(image, of: CameraPicture(data: data, takenAt: Date()), pixels: 320)
                }
            }
            for (device, size) in [
                ("mac", CGSize(width: 1440, height: 860)), ("ipad", CGSize(width: 834, height: 1194)),
                ("iphone", CGSize(width: 402, height: 780)), ("iphone-side", CGSize(width: 750, height: 402)),
            ] {
                let flight = CameraFlight()
                flight.open(from: nil, reduceMotion: true)
                let view = CameraLiveView(
                    model: model, hub: hub,
                    camera: LiveCamera(id: "demo-front-door", title: "Front door", event: detection ? event : nil), flight: flight)
                    .environment(\.windowInView, true).environment(\.colorScheme, .dark)
                let host = NSHostingView(rootView: view)
                host.frame = CGRect(origin: .zero, size: size)
                let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
                window.contentView = host
                for _ in 0..<6 {
                    try await Task.sleep(nanoseconds: 120_000_000)
                    host.layoutSubtreeIfNeeded()
                }
                let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: bitmap)
                try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                    .write(to: out.appendingPathComponent("camera-\(device)-\(detection ? "detection" : "live").png"))
            }
        }
    }
}
#endif
