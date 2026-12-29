#if os(macOS)
@testable import AegisCore
@testable import AegisScene
import AppKit
import SwiftUI
import XCTest
@testable import AegisKit

/// The camera wall in each of its states, drawn without a gateway: with
/// AEGIS_SNAPSHOT_DIR naming a directory, as PNG files to look at.
final class CameraWallSnapshotTests: XCTestCase {
    private let names = ["Front door", "Driveway", "Backyard", "Garage", "Side gate", "Porch", "Shed", "Pool", "Hall", "Attic"]

    @MainActor
    private func hub(
        _ count: Int, taken ages: [Double] = [4], offline: Set<Int> = [], pictures: Bool = true,
        console: CameraConsole = CameraConsole(), kind: CameraDetection.Kind = .person
    ) -> CameraHub {
        let hub = CameraHub(), now = Date()
        hub.available = true
        hub.listed = true
        hub.console = console
        for i in 0..<count {
            let id = "cam-\(i)"
            hub.cameras[id] = CameraInfo(
                id: id, name: names[i], online: !offline.contains(i),
                offlineSince: offline.contains(i) ? now.addingTimeInterval(-7200) : nil,
                lastDetection: i == 1 ? CameraDetection(kind: kind, at: now.addingTimeInterval(-3), active: true) : nil)
            guard pictures else {
                hub.shot(id).fail(.upstream)
                continue
            }
            let data = DemoCameras.snapshot(["demo-front-door", "demo-driveway", "demo-backyard", "demo-garage"][i % 4])
            let place = DisplayDecode.Place(width: 700, height: 400, cover: true, scale: 2, cap: 1920)
            if let image = DisplayDecode.decodeNow(data, for: place) {
                hub.shot(id).show(
                    image, of: CameraPicture(data: data, takenAt: now.addingTimeInterval(-ages[i % ages.count])), pixels: 1400)
            }
        }
        hub.listedAt = now
        return hub
    }

    @MainActor
    private func tile(_ hub: CameraHub, model: AppModel, key: String = "snapshot") -> some View {
        CameraWallTile(
            spec: CameraWallSpec(), key: key, title: "Cameras", detail: nil, shared: false, notice: nil, model: model,
            hub: hub, kiosk: false, onClose: {}, collapsed: false, onToggle: {}, dragID: nil, menu: nil)
            .padding(16)
            .background(Theme.void)
            .environment(\.windowInView, false)
            .environment(\.colorScheme, .dark)
    }

    @MainActor
    func testAnOfflineCamerasPictureHasNoColor() throws {
        let gray = try XCTUnwrap(hub(1).shot("cam-0").gray)
        XCTAssertEqual(gray.colorSpace?.model, .monochrome)
        XCTAssertNil(CameraShot().gray)
    }

    /// The camera with a detection trades places with the first one. Its
    /// picture has to fill its new place, and the other one's its own.
    @MainActor
    func testPicturesFillTheirPlacesAfterALeadChange() throws {
        for width in [960.0, 400] {
            let bitmap = try draw(tile(hub(6), model: AppModel()).frame(width: width))
            let scale = Double(bitmap.pixelsWide) / width, inner = width - 32
            let frames = CameraWallLayout.frames(count: 6, width: inner)
            let top = Double(bitmap.pixelsHigh) / scale - 16 - frames.height
            for (place, frame) in frames.frames.enumerated() {
                // The upper half of a demo picture is a blue sky.
                for (x, y) in [(0.5, 0.35), (0.3, 0.45), (0.9, 0.3)] {
                    let color = try XCTUnwrap(bitmap.colorAt(
                        x: Int((16 + frame.minX + frame.width * x) * scale), y: Int((top + frame.minY + frame.height * y) * scale)))
                    XCTAssertGreaterThan(color.blueComponent, 0.2, "place \(place) at \(width): no picture at \(x), \(y)")
                }
            }
        }
    }

    @MainActor
    func testRenderTheWall() throws {
        guard let directory = ProcessInfo.processInfo.environment["AEGIS_SNAPSHOT_DIR"], !directory.isEmpty else {
            throw XCTSkip("Set AEGIS_SNAPSHOT_DIR to render the camera wall.")
        }
        let out = URL(fileURLWithPath: directory, isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let model = AppModel()
        let unreachable = CameraConsole(ok: false, cause: "timeout", since: Date(timeIntervalSinceNow: -900))
        let states: [(String, CameraHub)] = [
            ("normal", hub(6, taken: [4, 2, 7, 1, 9, 3])),
            ("late", hub(6, taken: [4, 48, 7, 1, 75, 3], kind: .animal)),
            ("not-updating", hub(6, taken: [190, 4000, 260, 1, 9, 3], kind: .package)),
            ("offline", hub(6, taken: [4, 2, 7200, 1, 9, 7300], offline: [2, 5], kind: .vehicle)),
            ("console-unreachable", hub(6, taken: [905, 903], console: unreachable)),
            ("no-picture", hub(6, pictures: false)),
        ] + [1, 2, 3, 4, 5, 7, 10].map { ("\($0)-cameras", hub($0)) }
        for (name, hub) in states {
            for (device, width) in [("mac", 960.0), ("narrow", 400.0)] {
                try write(tile(hub, model: model).frame(width: width), to: out.appendingPathComponent("\(device)-tile-\(name).png"))
            }
        }
    }

    @MainActor
    private func write<Content: View>(_ view: Content, to url: URL) throws {
        try XCTUnwrap(try draw(view).representation(using: .png, properties: [:])).write(to: url)
    }

    @MainActor
    private func draw<Content: View>(_ view: Content) throws -> NSBitmapImageRep {
        let host = NSHostingView(rootView: view.fixedSize(horizontal: false, vertical: true))
        host.frame = CGRect(origin: .zero, size: host.fittingSize)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        host.frame.size = host.fittingSize
        host.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        return bitmap
    }
}
#endif
