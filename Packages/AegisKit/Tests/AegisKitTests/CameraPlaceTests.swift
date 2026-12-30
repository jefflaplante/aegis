#if os(macOS)
@testable import AegisCore
@testable import AegisScene
import AppKit
import SwiftUI
import XCTest
@testable import AegisKit

/// A camera comes out of its thumbnail and goes back to it exactly, also
/// where a title bar or a notch keeps the interface from the window's edge,
/// and a click opens the camera whose picture it is on.
@MainActor
final class CameraPlaceTests: XCTestCase {
    private struct Page: View {
        let model: AppModel
        let flight: CameraFlight
        let event: CameraEvent?
        /// Whether the demo makes new pictures.
        let fetches: Bool

        var body: some View {
            ZStack(alignment: .topLeading) {
                Theme.void.ignoresSafeArea()
                VStack(alignment: .leading, spacing: 20) {
                    CameraWallMosaic(spec: CameraWallSpec(), pinned: "demo-front-door", model: model, hub: model.cameraHub)
                        .frame(width: 560)
                    if let event {
                        CameraEventCard(event: event, name: "Porch", now: Date(), model: model) {
                            model.openCamera(CameraNodeSpec(camera: event.camera), at: event, from: $0)
                        }
                        .frame(width: 200)
                    }
                }
                .padding(30)
                CameraLiveHost(model: model, hub: model.cameraHub, flight: flight)
            }
            .environment(\.windowInView, fetches).environment(\.colorScheme, .dark)
        }
    }

    /// The page as the app's window has it: under a hidden title bar, in a
    /// view tree of its own.
    @MainActor
    private final class Desk {
        let model = AppModel(), flight = CameraFlight(), window: NSWindow, host: NSView
        let whole: CameraProbeView
        var hub: CameraHub { model.cameraHub }

        init(_ size: CGSize, titled: Bool, card: Bool = false, picture: CGSize? = nil) async throws {
            model.demoMode = true
            model.updateCameraSupport()
            model.cameraHub.cameras = Dictionary(uniqueKeysWithValues: DemoCameras.list().map { ($0.id, $0) })
            for id in model.cameraHub.cameras.keys {
                let data = DemoCameras.snapshot(id)
                var image = try XCTUnwrap(DisplayDecode.decodeNow(data, for: .init(width: 320, height: 180, cover: true, scale: 1, cap: 640)))
                if let picture {
                    let paper = try XCTUnwrap(CGContext(
                        data: nil, width: Int(picture.width), height: Int(picture.height), bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                    image = DisplayImage(
                        image: try XCTUnwrap(paper.makeImage()), naturalWidth: Int(picture.width), naturalHeight: Int(picture.height), side: 1280)
                }
                model.cameraHub.shot(id).show(image, of: CameraPicture(data: data, takenAt: Date()), pixels: 4000)
            }
            let event = card ? CameraEvent(id: 1, camera: "demo-porch", kinds: [.person], start: Date(timeIntervalSinceNow: -60), end: nil, still: false) : nil
            window = NSWindow(
                contentRect: CGRect(origin: .zero, size: size), styleMask: titled ? [.titled, .fullSizeContentView] : [.borderless],
                backing: .buffered, defer: false)
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isReleasedWhenClosed = false
            let host = NSHostingView(rootView: ZStack { [model, flight] in OwnTree { Page(model: model, flight: flight, event: event, fetches: picture == nil) }.ignoresSafeArea() })
            host.sizingOptions = []
            self.host = host
            window.contentView = host
            window.setContentSize(size)
            whole = CameraProbeView(frame: host.bounds)
            host.addSubview(whole)
            window.orderFrontRegardless()
            // The camera kept large trades places with the first one.
            func lead() -> String? { thumbnails().max { $0.place.frame.width < $1.place.frame.width }?.place.camera }
            for _ in 0..<300 where lead() != "demo-front-door" { try await rest(10) }
            try await rest(600)
        }

        func rest(_ ms: UInt64) async throws { try await Task.sleep(nanoseconds: ms * 1_000_000) }

        func wait(_ phase: CameraFlight.Phase) async throws {
            for _ in 0..<500 where flight.phase != phase { try await rest(10) }
            XCTAssertEqual(flight.phase, phase)
        }

        /// Where the thumbnails are in the window, from its top left.
        func thumbnails() -> [(id: UUID, place: CameraPlaces.Place)] {
            let places = hub.probes.places(in: whole)
            return hub.cameras.keys.sorted().flatMap { hub.probes.ids(of: $0) }.compactMap { id in places[id].map { (id, $0) } }
        }

        func shoot() throws -> NSBitmapImageRep {
            let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            return bitmap
        }

        func click(_ point: CGPoint) throws {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                window.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(
                    with: type, location: CGPoint(x: point.x, y: host.bounds.height - point.y), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                    clickCount: 1, pressure: 1)))
            }
        }
    }

    /// Around what differs within `area`, and how many pixels do.
    private func changed(_ a: NSBitmapImageRep, _ b: NSBitmapImageRep, in area: CGRect) throws -> (rect: CGRect, count: Int) {
        let scale = CGFloat(a.pixelsWide) / a.size.width, n = a.samplesPerPixel
        let one = try XCTUnwrap(a.bitmapData), two = try XCTUnwrap(b.bitmapData)
        let area = area.intersection(CGRect(origin: .zero, size: a.size))
        var (left, right, top, bottom, count) = (Int.max, 0, Int.max, 0, 0)
        for y in Int(area.minY * scale)..<Int(area.maxY * scale) {
            for x in Int(area.minX * scale)..<Int(area.maxX * scale) {
                let i = y * a.bytesPerRow + x * n, j = y * b.bytesPerRow + x * n
                guard (0..<3).contains(where: { abs(Int(one[i + $0]) - Int(two[j + $0])) > 60 }) else { continue }
                (left, right, top, bottom, count) = (min(left, x), max(right, x + 1), min(top, y), max(bottom, y + 1), count + 1)
            }
        }
        guard count > 0 else { return (.null, 0) }
        return (CGRect(
            x: CGFloat(left) / scale, y: CGFloat(top) / scale, width: CGFloat(right - left) / scale, height: CGFloat(bottom - top) / scale), count)
    }

    func testItIsDrawnWhereItsThumbnailIs() async throws {
        for (size, titled) in [(CGSize(width: 1100, height: 700), true), (CGSize(width: 620, height: 900), true), (CGSize(width: 1100, height: 700), false)] {
            let desk = try await Desk(size, titled: titled), flight = desk.flight, name = "\(Int(size.width)) wide, titled \(titled)"
            defer { desk.window.close() }
            if titled { XCTAssertGreaterThan(desk.host.safeAreaInsets.top, 20, "there is a title bar to keep clear of") }
            let (id, place) = try XCTUnwrap(desk.thumbnails().first { $0.place.camera == "demo-driveway" }), thumbnail = place.frame
            desk.model.openCamera(CameraNodeSpec(camera: "demo-driveway"), from: id)
            try await desk.wait(.open)

            // Held at its start: the flash lies around the thumbnail.
            flight.pose(.locking, part: 0)
            try await desk.rest(400)
            let before = try desk.shoot()
            flight.pose(.locking, part: 0, flash: 1)
            try await desk.rest(200)
            let flash = try changed(before, try desk.shoot(), in: thumbnail.insetBy(dx: -60, dy: -60)).rect
            XCTAssertEqual(flash.midX, thumbnail.midX, accuracy: 1, name)
            XCTAssertEqual(flash.midY, thumbnail.midY, accuracy: 1, name)
            XCTAssertEqual(flash.height, thumbnail.height, accuracy: 20, name)

            // The flash at the other end lies around the picture, which has
            // the whole window where that is wide, the title bar's part too.
            if size.width > 1000 {
                flight.pose(.open, part: 1)
                try await desk.rest(400)
                let there = try desk.shoot()
                flight.pose(.open, part: 1, arrival: 1)
                try await desk.rest(200)
                let arrival = try changed(there, try desk.shoot(), in: desk.host.bounds).rect
                XCTAssertEqual(arrival.midY, size.height / 2, accuracy: 1.5, "\(name): the picture's place")
            }

            // And back: to the same place.
            let from = flight.from
            desk.model.closeCamera()
            try await desk.wait(.gone)
            XCTAssertEqual(flight.from, from, name)
        }
    }

    /// At the very edges of every picture, and between them. The pictures
    /// are cut to their places: what is cut off must not take clicks.
    func testAClickOpensThePictureItIsOn() async throws {
        for shape in [CGSize(width: 1280, height: 720), CGSize(width: 480, height: 1280), CGSize(width: 1280, height: 320)] {
            let desk = try await Desk(CGSize(width: 1100, height: 800), titled: true, card: true, picture: shape)
            defer { desk.window.close() }
            let all = desk.thumbnails()
            XCTAssertEqual(all.count, 7)
            var points: [CGPoint] = []
            for (_, place) in all {
                let f = place.frame
                for x in [f.minX - 1.5, f.minX + 1, f.midX, f.maxX - 1, f.maxX + 1.5] {
                    for y in [f.minY - 1.5, f.minY + 1, f.midY, f.maxY - 1, f.maxY + 1.5] { points.append(CGPoint(x: x, y: y)) }
                }
            }
            for point in points {
                let expected = all.first { $0.place.frame.contains(point) }
                // The card's cut corners are not part of its picture.
                if let expected, expected.place.cut > 0, abs(point.x - expected.place.frame.midX) > 1, abs(point.y - expected.place.frame.midY) > 1 { continue }
                try desk.click(point)
                try await desk.rest(20)
                XCTAssertEqual(desk.hub.live?.id, expected?.place.camera, "a click at \(point), pictures of \(shape)")
                if desk.hub.live != nil {
                    XCTAssertEqual(desk.hub.liveFrom, expected?.id, "at \(point)")
                    desk.model.closeCamera()
                    try await desk.wait(.gone)
                }
            }
        }
    }
}
#endif
