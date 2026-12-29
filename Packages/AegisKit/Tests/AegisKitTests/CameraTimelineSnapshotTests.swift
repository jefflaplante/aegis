#if os(macOS)
@testable import AegisCore
@testable import AegisScene
import AppKit
import SwiftUI
import XCTest
@testable import AegisKit

/// The timeline in each of its states, as PNG files to look at when
/// AEGIS_SNAPSHOT_DIR names a directory.
final class CameraTimelineSnapshotTests: XCTestCase {
    @MainActor
    func testRenderTheTimeline() async throws {
        guard let directory = ProcessInfo.processInfo.environment["AEGIS_SNAPSHOT_DIR"], !directory.isEmpty else {
            throw XCTSkip("Set AEGIS_SNAPSHOT_DIR to render the timeline.")
        }
        let out = URL(fileURLWithPath: directory, isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let today = CameraDayLog.day(of: Date())
        let before = CameraDayLog.day(of: today.start.addingTimeInterval(-7200))
        let full = DemoCameras.events(before)
        let demo = DemoCameras.events(today)
        let none = CameraEventPage(events: [], watched: demo.watched, listening: true)
        let deaf = CameraEventPage(events: demo.events, watched: Array(demo.watched.prefix(1)), listening: false)
        let states: [(String, ((String?) async throws -> CameraEventPage)?, Set<CameraDetection.Kind>)] = [
            ("normal", { _ in demo }, Set(CameraDetection.Kind.allCases)),
            ("yesterday", { _ in full }, Set(CameraDetection.Kind.allCases)),
            ("filtered", { _ in demo }, [.animal, .package]),
            ("empty", { _ in none }, Set(CameraDetection.Kind.allCases)),
            ("not-recorded", { _ in CameraEventPage(events: [], watched: [], listening: false) }, Set(CameraDetection.Kind.allCases)),
            ("deaf-now", { _ in deaf }, Set(CameraDetection.Kind.allCases)),
            ("failed", { _ in throw CameraFailure.upstream }, Set(CameraDetection.Kind.allCases)),
            ("unsupported", nil, Set(CameraDetection.Kind.allCases)),
        ]
        for (name, read, kinds) in states {
            let model = AppModel(), hub = model.cameraHub, day = name == "yesterday" ? before : today
            hub.available = true
            hub.keepsEvents = read != nil
            hub.cameras = Dictionary(uniqueKeysWithValues: DemoCameras.list().map { ($0.id, $0) })
            if let read { await hub.events.load(day, page: read) }
            for event in (demo.events + full.events) {
                if let image = ImagePrep.decode(DemoCameras.snapshot(event.camera, now: event.start), maxSide: 800), event.still {
                    hub.events.keep(image, for: event.id)
                }
            }
            for (device, width) in [("mac", 960.0), ("narrow", 393.0)] {
                let tile = HUDPanel(title: "Detections", padding: 12) {
                    CameraTimelineView(
                        spec: CameraTimelineSpec(kinds: kinds), model: model, hub: hub, events: hub.events,
                        day: name == "yesterday" ? before.start.addingTimeInterval(43_200) : nil)
                }
                    .padding(16).background(Theme.void).environment(\.windowInView, false).environment(\.colorScheme, .dark)
                    .frame(width: width)
                let host = NSHostingView(rootView: tile.fixedSize(horizontal: false, vertical: true))
                host.frame = CGRect(origin: .zero, size: host.fittingSize)
                let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
                window.contentView = host
                for _ in 0..<4 {
                    try await Task.sleep(nanoseconds: 120_000_000)
                    host.frame.size = host.fittingSize
                    host.layoutSubtreeIfNeeded()
                }
                let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: bitmap)
                try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: out.appendingPathComponent("timeline-\(device)-\(name).png"))
            }
        }
    }
}
#endif
