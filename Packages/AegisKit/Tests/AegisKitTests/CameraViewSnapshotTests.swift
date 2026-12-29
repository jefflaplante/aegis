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
        for look in ["live", "detection", "recording", "scrubbing"] {
            let detection = look != "live"
            let model = AppModel(), hub = model.cameraHub
            model.demoMode = true
            model.updateCameraSupport()
            hub.cameras = Dictionary(uniqueKeysWithValues: DemoCameras.list().map { ($0.id, $0) })
            await hub.events.load(before) { _ in full }
            await hub.events.load(CameraDayLog.day(of: Date())) { _ in DemoCameras.events(CameraDayLog.day(of: Date())) }
            let event = try XCTUnwrap(full.events.first { $0.camera == "demo-front-door" })
            if detection, look != "detection" {
                let day = CameraDayLog.day(of: event.start)
                hub.servesFootage = true
                hub.footage = CameraFootage(cameras: ["demo-front-door": .init(
                    from: day.start.addingTimeInterval(-86400 * 9),
                    gaps: [DateInterval(start: day.start.addingTimeInterval(13 * 3600), duration: 5400)])])
            }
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
                let flight = CameraFlight(), tape = CameraTape()
                if look == "recording" || look == "scrubbing" {
                    tape.pose(
                        look == "scrubbing" ? .paused : .playing, at: event.start.addingTimeInterval(4),
                        still: ImagePrep.decode(DemoCameras.snapshot("demo-front-door"), maxSide: 1280), scrubbing: look == "scrubbing")
                }
                flight.open(from: nil, reduceMotion: true)
                let view = CameraLiveView(
                    model: model, hub: hub,
                    camera: LiveCamera(id: "demo-front-door", title: "Front door", event: detection ? event : nil), flight: flight, tape: tape)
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
                    .write(to: out.appendingPathComponent("camera-\(device)-\(look).png"))
            }
        }
    }

    /// Choosing a clip in a Mac window with the mouse: the scissors, a handle
    /// pulled out, then the keys.
    @MainActor
    func testRenderChoosingAClipOnAMac() async throws {
        guard let directory = ProcessInfo.processInfo.environment["AEGIS_SNAPSHOT_DIR"], !directory.isEmpty else {
            throw XCTSkip("Set AEGIS_SNAPSHOT_DIR to render choosing a clip.")
        }
        for size in [CGSize(width: 1440, height: 860), CGSize(width: 900, height: 600)] {
            let model = AppModel(), hub = model.cameraHub, tape = CameraTape(), flight = CameraFlight()
            model.demoMode = true
            model.updateCameraSupport()
            hub.cameras = Dictionary(uniqueKeysWithValues: DemoCameras.list().map { ($0.id, $0) })
            let before = CameraDayLog.day(of: CameraDayLog.day(of: Date()).start.addingTimeInterval(-7200))
            let full = DemoCameras.events(before)
            await hub.events.load(before) { _ in full }
            let event = try XCTUnwrap(full.events.first { $0.camera == "demo-front-door" })
            hub.servesFootage = true
            hub.footage = CameraFootage(cameras: ["demo-front-door": .init(from: before.start.addingTimeInterval(-86400), gaps: [])])
            tape.pose(.paused, at: event.start.addingTimeInterval(4), still: ImagePrep.decode(DemoCameras.snapshot("demo-front-door"), maxSide: 1280))
            flight.open(from: nil, reduceMotion: true)
            let host = NSHostingView(rootView: CameraLiveView(
                model: model, hub: hub, camera: LiveCamera(id: "demo-front-door", title: "Front door", event: event), flight: flight, tape: tape)
                .environment(\.windowInView, true).environment(\.colorScheme, .dark))
            host.frame = CGRect(origin: .zero, size: size)
            let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            window.orderBack(nil)
            defer { window.close() }
            func settle() async throws {
                for _ in 0..<5 {
                    try await Task.sleep(nanoseconds: 100_000_000)
                    host.layoutSubtreeIfNeeded()
                }
            }
            func mouse(_ type: NSEvent.EventType, _ x: Double, _ up: Double) async throws {
                window.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(
                    with: type, location: CGPoint(x: x, y: up), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)))
                try await Task.sleep(nanoseconds: 60_000_000)
            }
            func shoot(_ name: String) throws {
                let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: bitmap)
                try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                    .write(to: URL(fileURLWithPath: directory).appendingPathComponent("camera-clip-mac-\(Int(size.width))-\(name).png"))
            }
            try await settle()
            // The bar ends at the list beside it; the scissors are next to last.
            let right = Double(size.width) - 300 - 12
            try await mouse(.leftMouseDown, right - 68, 30)
            try await mouse(.leftMouseUp, right - 68, 30)
            try await settle()
            try shoot("1-begins")
            let width = right - 12 - 20, second = width / 180, middle = 22 + width / 2
            // The detection with five seconds around it is in the middle.
            let half = ((event.end ?? event.start).timeIntervalSince(event.start) + 10) / 2, left = middle - half * second - 8
            try await mouse(.leftMouseDown, left, 90)
            for step in 1...6 { try await mouse(.leftMouseDragged, left - Double(step) * 20, 90) }
            try shoot("2-pulled")
            try await mouse(.leftMouseUp, left - 120, 90)
        }
    }

    @MainActor
    func testRenderTheTimelineAndTheClip() async throws {
        guard let directory = ProcessInfo.processInfo.environment["AEGIS_SNAPSHOT_DIR"], !directory.isEmpty else {
            throw XCTSkip("Set AEGIS_SNAPSHOT_DIR to render the timeline.")
        }
        let day = CameraDayLog.day(of: CameraDayLog.day(of: Date()).start.addingTimeInterval(-7200))
        let log = DemoCameras.events(day), events = log.events.filter { $0.camera == "demo-front-door" }
        let event = try XCTUnwrap(events.first), head = event.start.addingTimeInterval(12)
        let missing = [DateInterval(start: event.start.addingTimeInterval(-160), duration: 60)]
        let unheard = [DateInterval(start: event.start.addingTimeInterval(-90), duration: 45)]
        let windows = [86400.0, 3600, 900, 180].map { length in
            var window = CameraTimeWindow(day: day)
            window.show(length, with: head)
            return window
        }
        let clip = try XCTUnwrap(CameraClipRange(around: head, event: event, longest: 300, day: day, missing: missing, now: Date()))
        let edit = CameraClipEdit(range: .constant(clip), selected: .start, marks: [], moved: { _ in }, done: { _ in }, nudge: { _, _ in })
        let view = VStack(spacing: 18) {
            ForEach(windows.indices, id: \.self) { i in
                CameraScrubber(
                    name: "Front door", window: .constant(windows[i]), events: events, kinds: Set(CameraDetection.Kind.allCases), missing: missing,
                    unheard: unheard, current: event, head: head, now: Date(), onSelect: { _ in }, onGo: { _ in }, onScrub: { _ in }, onRelease: { _ in })
            }
VStack(spacing: 0) {
                CameraClipTimes(range: clip, selected: .start, day: day)
                CameraScrubber(
                    name: "Front door", window: .constant(clip.window(day: day)), events: events, kinds: Set(CameraDetection.Kind.allCases), missing: missing,
                    unheard: unheard, current: event, head: head, now: Date(), onSelect: { _ in }, onGo: { _ in }, onScrub: { _ in }, onRelease: { _ in },
                    clip: edit)
                CameraClipNotice(kept: .init(text: "Saved to Downloads", name: "Front door 2026-01-31 14.05.09.mp4", file: URL(fileURLWithPath: "/"))) {}
                CameraClipBar(saver: CameraClipSaver(), playing: false, onPlay: {}, onSave: {}, onCancel: {})
            }
        }
        .padding(12).frame(width: 402).background(Color.black).environment(\.colorScheme, .dark)
        let host = NSHostingView(rootView: view)
        host.frame = CGRect(origin: .zero, size: host.fittingSize)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        try await Task.sleep(nanoseconds: 200_000_000)
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
            .write(to: URL(fileURLWithPath: directory).appendingPathComponent("camera-timeline-parts.png"))
    }
}
#endif
