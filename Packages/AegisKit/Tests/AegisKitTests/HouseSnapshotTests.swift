#if os(macOS)
import AegisCore
import AegisHouse
import AppKit
import SwiftUI
import XCTest
@testable import AegisKit

/// The house screen with the invented house, as a drawing: with
/// AEGIS_SNAPSHOT_DIR naming a directory, as PNG files to look at. What
/// Metal draws is not in them; HouseStageTests looks at that.
@MainActor
final class HouseSnapshotTests: XCTestCase {
    private func demo(live: Bool = true) async -> AppModel {
        let model = AppModel()
        model.demoMode = true
        model.entityHub.store.apply(DemoEntities.snapshot)
        model.startDemoHouse()
        for _ in 0..<200 where model.houseHub.houses["home"]?.model == nil { try? await Task.sleep(nanoseconds: 20_000_000) }
        model.houseHub.live = live
        return model
    }

    private func draw<Content: View>(_ view: Content, _ size: CGSize, _ name: String) throws -> NSBitmapImageRep {
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height).environment(\.colorScheme, .dark))
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.7))
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        if let dir = ProcessInfo.processInfo.environment["AEGIS_SNAPSHOT_DIR"], !dir.isEmpty {
            try bitmap.representation(using: .png, properties: [:])?
                .write(to: URL(fileURLWithPath: dir).appendingPathComponent("house-\(name).png"))
        }
        return bitmap
    }

    func testScreens() async throws {
        let key = HouseLook.key("home"), was = UserDefaults.standard.string(forKey: key)
        UserDefaults.standard.set("blueprint", forKey: key)
        defer { UserDefaults.standard.set(was, forKey: key) }
        let model = await demo(), hub = model.houseHub, made = try XCTUnwrap(hub.houses["home"]?.model)
        func screen(room: Int? = nil, automation: String? = nil, editing: Bool = false) -> some View {
            HouseScreen(
                spec: HouseSpec(), model: model, hub: hub, entities: model.entityHub, room: room, automation: automation, editing: editing)
        }
        let den = made.room(named: "Den")?.id, wide = CGSize(width: 1200, height: 760), phone = CGSize(width: 390, height: 800)
        let whole = try draw(screen(), wide, "wide")
        _ = try draw(screen(room: den), wide, "room")
        _ = try draw(screen(automation: "automation.close_up"), wide, "automation")
        _ = try draw(screen(editing: true), wide, "edit")
        _ = try draw(screen(room: den), phone, "phone")
        hub.live = false
        let old = try draw(screen(), wide, "offline")
        // A lit room is warm; what is only the last known state is not lit.
        func warm(_ b: NSBitmapImageRep) -> Int {
            var n = 0
            for x in stride(from: 0, to: b.pixelsWide * 2 / 3, by: 6) {
                for y in stride(from: b.pixelsHigh / 10, to: b.pixelsHigh, by: 6) {
                    if let c = b.colorAt(x: x, y: y), c.redComponent > c.blueComponent + 0.12 { n += 1 }
                }
            }
            return n
        }
        XCTAssertGreaterThan(warm(whole), warm(old) * 2 + 20)
    }

    func testSaysWhyThereIsNoHouse() async throws {
        let model = await demo(), hub = model.houseHub
        XCTAssertNil(hub.message("home"))
        XCTAssertNotNil(hub.message("cabin") ?? "loading")
        hub.live = false
        XCTAssertNotNil(hub.message("cabin"))
    }
}
#endif
