#if os(macOS)
@testable import AegisCore
@testable import AegisScene
import AppKit
import SwiftUI
import XCTest
@testable import AegisKit

/// A camera opening out of its thumbnail and going back, in the real host
/// over a wall of cameras. With AEGIS_SNAPSHOT_DIR the frames are saved as
/// one strip for each size.
final class CameraFlightSnapshotTests: XCTestCase {
    private struct Page: View {
        let model: AppModel
        let hub: CameraHub
        let size: CGSize

        var body: some View {
            ZStack(alignment: .bottom) {
                Theme.void
                CameraWallMosaic(spec: CameraWallSpec(), pinned: "demo-front-door", model: model, hub: hub)
                    .frame(width: min(size.width - 40, 560)).padding(.bottom, 30)
                CameraLiveHost(model: model, hub: hub)
            }
            .environment(\.windowInView, true).environment(\.colorScheme, .dark)
        }
    }

    @MainActor
    func testItComesOutOfItsThumbnailAndGoesBack() async throws {
        let directory = ProcessInfo.processInfo.environment["AEGIS_SNAPSHOT_DIR"].flatMap { $0.isEmpty ? nil : $0 }
        for (device, size) in [
            ("mac", CGSize(width: 1440, height: 860)), ("ipad", CGSize(width: 834, height: 1194)), ("iphone", CGSize(width: 402, height: 780)),
        ] {
            let model = AppModel(), hub = model.cameraHub
            model.demoMode = true
            model.updateCameraSupport()
            hub.cameras = Dictionary(uniqueKeysWithValues: DemoCameras.list().map { ($0.id, $0) })
            for id in hub.cameras.keys {
                let data = DemoCameras.snapshot(id)
                let image = await DisplayDecode.decode(data, for: .init(width: 640, height: 360, cover: true, scale: 1, cap: 640))
                hub.shot(id).show(try XCTUnwrap(image), of: CameraPicture(data: data, takenAt: Date()), pixels: 640)
            }
            let host = NSHostingView(rootView: Page(model: model, hub: hub, size: size))
            host.frame = CGRect(origin: .zero, size: size)
            let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = host
            window.orderFrontRegardless()
            defer { window.orderOut(nil) }
            try await Task.sleep(nanoseconds: 400_000_000)

            var frames: [(Double, NSBitmapImageRep)] = []
            func film(_ seconds: Double) async throws {
                let start = Date()
                while Date().timeIntervalSince(start) < seconds {
                    host.layoutSubtreeIfNeeded()
                    let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                    host.cacheDisplay(in: host.bounds, to: bitmap)
                    frames.append((Date().timeIntervalSince(start), bitmap))
                    try await Task.sleep(nanoseconds: 25_000_000)
                }
            }
            let place = CameraNodeSpec(camera: "demo-driveway", label: "Driveway")
            let from = try XCTUnwrap(hub.probes.ids(of: "demo-driveway").first)
            model.openCamera(place, from: from)
            try await film(1.5)
            XCTAssertNotNil(hub.live)
            let opened = frames
            frames = []
            model.closeCamera()
            try await film(0.6)
            guard let directory else { continue }
            for (name, all) in [("open", opened), ("close", frames)] {
                let out = URL(fileURLWithPath: directory, isDirectory: true)
                try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
                try strip(all).write(to: out.appendingPathComponent("flight-\(device)-\(name).png"))
            }
        }
    }

    private struct Flying: View {
        @ObservedObject var flight: CameraFlight

        var body: some View {
            let room = CGRect(x: 0, y: 0, width: 400, height: 300)
            Color.blue.opacity(flight.shown).modifier(CameraFlightEffect(
                part: flight.part, pull: flight.pull, path: CameraFlightPath(from: flight.from, cut: flight.cut, to: room), room: room,
                fades: false))
        }
    }

    @MainActor
    private func wait(_ flight: CameraFlight, until phase: CameraFlight.Phase) async throws {
        for _ in 0..<300 where flight.phase != phase { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertEqual(flight.phase, phase)
    }

    /// Escape while it opens, a click while it closes, and clicks in between.
    @MainActor
    func testItTurnsAroundOnTheWay() async throws {
        let flight = CameraFlight()
        let place = CameraPlaces.Place(camera: "a", frame: CGRect(x: 10, y: 10, width: 160, height: 90), cut: 8, seen: true)
        var closed = 0
        // Without a view on it an animation is over at once.
        let host = NSHostingView(rootView: Flying(flight: flight))
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        try await Task.sleep(nanoseconds: 100_000_000)
        flight.open(from: place, reduceMotion: false)
        XCTAssertEqual(flight.phase, .locking)
        XCTAssertEqual(flight.part, 0)
        XCTAssertTrue(flight.covers)
        try await wait(flight, until: .opening)
        try await Task.sleep(nanoseconds: 120_000_000)
        flight.close(to: place, reduceMotion: false) { closed += 1 }
        XCTAssertEqual(flight.phase, .closing)
        XCTAssertFalse(flight.covers)
        // A second Escape does nothing more.
        flight.close(to: place, reduceMotion: false) { closed += 10 }
        try await Task.sleep(nanoseconds: 60_000_000)
        // Opened again before it was back: it turns, and is not taken away.
        flight.open(from: place, reduceMotion: false)
        XCTAssertEqual(flight.phase, .opening)
        try await wait(flight, until: .open)
        XCTAssertTrue(flight.landed)
        XCTAssertEqual(closed, 0)
        // Without a thumbnail to go to it fades.
        flight.close(to: nil, reduceMotion: false) { closed += 1 }
        XCTAssertEqual(flight.part, 1)
        try await wait(flight, until: .gone)
        XCTAssertEqual(closed, 1)
        // Reduce Motion never moves it.
        flight.open(from: place, reduceMotion: true)
        XCTAssertEqual(flight.part, 1)
        try await wait(flight, until: .open)
        flight.close(to: place, reduceMotion: true) { closed += 1 }
        XCTAssertEqual(flight.part, 1)
        try await wait(flight, until: .gone)
        XCTAssertEqual(closed, 2)
    }

    /// Twelve of the frames beside each other.
    @MainActor
    private func strip(_ frames: [(Double, NSBitmapImageRep)]) throws -> Data {
        let count = min(12, frames.count), first = frames[0].1
        let scale = 420 / CGFloat(first.pixelsWide), cell = CGSize(width: 420, height: CGFloat(first.pixelsHigh) * scale)
        let image = NSImage(size: CGSize(width: 4 * (cell.width + 6), height: CGFloat((count + 3) / 4) * (cell.height + 6)), flipped: true) { _ in
            for place in 0..<count {
                let (time, frame) = frames[place * (frames.count - 1) / max(count - 1, 1)]
                let rect = CGRect(x: CGFloat(place % 4) * (cell.width + 6), y: CGFloat(place / 4) * (cell.height + 6), width: cell.width, height: cell.height)
                frame.draw(in: rect, from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: nil)
                ("\(Int(time * 1000)) ms" as NSString).draw(
                    at: CGPoint(x: rect.minX + 4, y: rect.maxY - 16), withAttributes: [.foregroundColor: NSColor.yellow, .font: NSFont.systemFont(ofSize: 11)])
            }
            return true
        }
        return try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(image.tiffRepresentation))?.representation(using: .png, properties: [:]))
    }
}
#endif
