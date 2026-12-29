#if os(macOS)
import AegisCore
import AegisScene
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
        func screen(room: Int? = nil, automation: String? = nil, editing: Bool = false, watched: String? = nil, asking: String? = nil) -> some View {
            HouseScreen(
                spec: HouseSpec(), model: model, hub: hub, entities: model.entityHub, room: room, automation: automation, editing: editing,
                watched: watched, asking: asking)
        }
        let den = made.room(named: "Den")?.id, wide = CGSize(width: 1200, height: 760), phone = CGSize(width: 390, height: 800)
        let whole = try draw(screen(), wide, "wide")
        _ = try draw(screen(room: den), wide, "room")
        _ = try draw(screen(automation: "automation.close_up"), wide, "automation")
        _ = try draw(screen(editing: true), wide, "edit")
        _ = try draw(screen(room: den), phone, "phone")
        // What a tap on a door asks, beside it.
        for door in ["cover.workshop_door", "button.side_door"] {
            _ = try draw(screen(asking: door), wide, "ask-\(door)")
            _ = try draw(screen(asking: door), phone, "ask-\(door)-phone")
        }
        let camera = HousePlaced.camera("demo-front-door")
        model.updateCameraSupport()
        // Its last picture is there at once.
        let picture = CameraPicture(data: DemoCameras.snapshot("demo-front-door"), takenAt: Date())
        let decoded = await DisplayDecode.decode(picture.data, for: .init(width: 800, height: 450, cover: true, scale: 1, cap: 1920))
        model.cameraHub.shot("demo-front-door").show(try XCTUnwrap(decoded), of: picture, pixels: 800)
        model.refreshCameraList(maxAge: 0)
        for _ in 0..<100 where model.cameraHub.cameras.isEmpty { try? await Task.sleep(nanoseconds: 20_000_000) }
        for (size, name) in [(wide, "wide"), (phone, "phone"), (CGSize(width: 844, height: 390), "side")] {
            _ = try draw(screen(asking: "lock.front_door"), size, "ask-camera-\(name)")
        }
        _ = try draw(screen(watched: camera), wide, "camera")
        var open = try XCTUnwrap(model.entityHub.store.states["lock.front_door"])
        let locked = open
        open.state = "unlocked"
        model.handleEntityState(EntityStateIn(snapshot: false, entities: [open]))
        _ = try draw(screen(), wide, "unlocked")
        _ = try draw(screen(room: made.room(named: "Hall")?.id), phone, "unlocked-phone")
        model.handleEntityState(EntityStateIn(snapshot: false, entities: [locked]))
        _ = try draw(screen(room: den, watched: camera), wide, "camera-room")
        _ = try draw(screen(watched: camera), phone, "camera-phone")
        _ = try draw(screen(watched: camera), CGSize(width: 844, height: 390), "camera-side")
        // The properties, on a phone and with a gateway that cannot keep them.
        let scene = HouseScene(model: made, contents: hub.houses["home"]!.contents, states: { model.entityHub.store.shown($0) }, live: true)
        func sheet(_ id: String) -> some View {
            HouseDeviceSheet(
                house: "home", device: scene.device(id)!, made: made, model: model, hub: hub, canEdit: true, removed: { _ in }, close: {})
        }
        _ = try draw(sheet("switch.desk_lamp"), phone, "sheet-switch")
        let cameras = HouseCameras(model.cameraHub), there = HouseScene(
            model: made, contents: hub.houses["home"]!.contents, states: { model.entityHub.store.shown($0) }, cameras: cameras, live: true)
        let lock = try XCTUnwrap(there.device("lock.front_door"))
        _ = try draw(
            HouseDeviceSheet(
                house: "home", device: lock, made: made, model: model, hub: hub, canEdit: true,
                doorCameras: HouseDoorCameras(lock, in: there, cameras: cameras, keeps: true), removed: { _ in }, close: {}), phone, "sheet-door")
        _ = try draw(
            HouseDeviceSheet(
                house: "home", device: HouseScene(
                    model: made, contents: hub.houses["home"]!.contents, states: { _ in nil }, cameras: HouseCameras(model.cameraHub), live: true)
                    .device(camera)!, made: made, model: model, hub: hub, canEdit: true, removed: { _ in }, close: {}), phone, "sheet-camera")
        _ = try draw(sheet("light.den"), CGSize(width: 844, height: 390), "sheet-light-side")
        let kept = hub.houses["home"]!.contents.state!
        var older = kept
        older.shows = false
        hub.update("home") { $0.contents.restart(older) }
        _ = try draw(sheet("switch.desk_lamp"), phone, "sheet-older-gateway")
        hub.update("home") { $0.contents.restart(kept) }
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

    /// Another plan as a blueprint, floor by floor: HOUSE_PLAN names its
    /// file and AEGIS_SNAPSHOT_DIR where the pictures go.
    func testDrawsAnotherPlan() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["HOUSE_PLAN"], env["AEGIS_SNAPSHOT_DIR"] != nil else { throw XCTSkip("no HOUSE_PLAN") }
        let key = HouseLook.key("home"), was = UserDefaults.standard.string(forKey: key)
        UserDefaults.standard.set("blueprint", forKey: key)
        defer { UserDefaults.standard.set(was, forKey: key) }
        let made = HouseModel(try HousePlan(data: Data(contentsOf: URL(fileURLWithPath: path))))
        let model = await demo(), hub = model.houseHub
        hub.update("home") { $0.model = made }
        for floor in made.floors.indices {
            var spec = HouseSpec()
            spec.floor = made.floors[floor].id
            let screen = HouseScreen(spec: spec, model: model, hub: hub, entities: model.entityHub)
            _ = try draw(screen, CGSize(width: 2000, height: 1500), "plan-\(floor)")
        }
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
