#if os(macOS)
@testable import AegisCore
@testable import AegisScene
import AppKit
import SwiftUI
import XCTest
@testable import AegisKit

/// The picture fills its new place when a phone is turned while a camera is
/// open. The turn is animated, as the system's is.
final class CameraTurnTests: XCTestCase {
    private static let upright = CGSize(width: 440, height: 894), side = CGSize(width: 956, height: 440)

    @MainActor
    func testTheLivePictureFillsAPhoneThatWasTurned() async throws { try await turn(recording: false) }

    @MainActor
    func testARecordingFillsAPhoneThatWasTurned() async throws { try await turn(recording: true) }

    /// What the old layout said last must not cut the picture in the new one.
    @MainActor
    func testAPictureInItsPlaceIsWholeWhateverItsRoomWas() async throws {
        let old = CGRect(origin: .zero, size: CGSize(width: 440, height: 212))
        let view = Color.white.modifier(CameraFlightEffect(
            part: 1, pull: 0, path: CameraFlightPath(from: CGRect(x: 0, y: 0, width: 160, height: 90), cut: 8, to: old), room: old, fades: false))
        let host = NSHostingView(rootView: view)
        host.frame = CGRect(origin: .zero, size: Self.side)
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        XCTAssertEqual(Self.lit(bitmap).width, Double(bitmap.pixelsWide))
    }

    @MainActor
    private func turn(recording: Bool) async throws {
        let model = AppModel(), hub = model.cameraHub, id = "demo-front-door"
        model.demoMode = true
        model.updateCameraSupport()
        hub.cameras = Dictionary(uniqueKeysWithValues: DemoCameras.list().map { ($0.id, $0) })
        let white = try XCTUnwrap(Self.white(1280, 720)), tape = CameraTape()
        hub.shot(id).show(DisplayImage(image: white, naturalWidth: 1280, naturalHeight: 720, side: 1280), of: CameraPicture(data: Data(), takenAt: Date()), pixels: 1280)
        let at = Date().addingTimeInterval(-7200)
        var event: CameraEvent?
        if recording {
            hub.servesFootage = true
            hub.footage = CameraFootage(cameras: [id: .init(from: at.addingTimeInterval(-86400 * 3), gaps: [])])
            event = DemoCameras.events(CameraDayLog.day(of: at)).events.first { $0.camera == id }
            tape.pose(.paused, at: at, still: white, scrubbing: true)
        }
        let flight = CameraFlight()
        flight.open(from: nil, reduceMotion: true)
        let view = CameraLiveView(
            model: model, hub: hub, camera: LiveCamera(id: id, title: "Front door", event: event), flight: flight, tape: tape)
            .environment(\.windowInView, true).environment(\.colorScheme, .dark)
        let host = NSHostingView(rootView: view)
        host.sizingOptions = []
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1000, height: 1000), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSView(frame: CGRect(x: 0, y: 0, width: 1000, height: 1000))
        window.contentView?.addSubview(host)
        host.frame = CGRect(origin: .zero, size: Self.upright)
        defer { window.close() }
        try await settle(host)
        for (step, size) in [Self.side, Self.upright, Self.side].enumerated() {
            withAnimation(.easeInOut(duration: 0.3)) { host.setFrameSize(size) }
            try await settle(host)
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            XCTAssertEqual(host.bounds.size, size)
            let lit = Self.lit(bitmap)
            // All of a 16:9 picture, as wide as it can be.
            let wide = size == Self.side ? size.height * 16 / 9 : size.width
            XCTAssertEqual(lit.width / (Double(bitmap.pixelsWide) / size.width), wide, accuracy: 12, "turn \(step), \(lit)")
            if size == Self.side {
                XCTAssertEqual(lit.midX / Double(bitmap.pixelsWide), 0.5, accuracy: 0.02, "turn \(step)")
            }
        }
    }

    @MainActor
    private func settle(_ host: NSView) async throws {
        for _ in 0..<8 {
            try await Task.sleep(nanoseconds: 100_000_000)
            host.layoutSubtreeIfNeeded()
        }
    }

    /// Where the picture is: the widest run of pixels that are not black, in
    /// the rows where only the picture is.
    private static func lit(_ map: NSBitmapImageRep) -> CGRect {
        var best = CGRect.zero
        for y in stride(from: 0, to: map.pixelsHigh * 2 / 5, by: 8) {
            var start = -1
            for x in 0...map.pixelsWide {
                let light = x < map.pixelsWide && (map.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB)?.brightnessComponent ?? 0) > 0.1
                if light, start < 0 { start = x }
                if !light, start >= 0 {
                    if Double(x - start) > best.width { best = CGRect(x: start, y: y, width: x - start, height: 1) }
                    start = -1
                }
            }
        }
        return best
    }

    private static func white(_ width: Int, _ height: Int) -> CGImage? {
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        context?.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context?.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context?.makeImage()
    }
}
#endif
