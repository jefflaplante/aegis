#if os(macOS)
import AegisCore
import AegisHouse
import AppKit
import SwiftUI
import XCTest
@testable import AegisKit

/// A pinch on the trackpad: AppKit has no way to make one.
private final class PinchEvent: NSEvent {
    var by: CGFloat = 0, at = NSPoint.zero, step = NSEvent.Phase.changed, number = 0
    weak var host: NSWindow?
    override var type: NSEvent.EventType { .magnify }
    override var magnification: CGFloat { by }
    override var phase: NSEvent.Phase { step }
    override var locationInWindow: NSPoint { at }
    override var window: NSWindow? { host }
    override var windowNumber: Int { number }
    override var modifierFlags: NSEvent.ModifierFlags { [] }
    override var timestamp: TimeInterval { ProcessInfo.processInfo.systemUptime }
}

@MainActor
final class HouseMacHandsTests: XCTestCase {
    /// A device taken by the mouse and dragged over the wall into the yard:
    /// the plan holds still under it, and it lands where the pointer is.
    func testADeviceIsDraggedOutside() async throws {
        let made = HouseModel(SampleHouse.plan), size = NSSize(width: 900, height: 600)
        var contents = HouseContents()
        contents.take(HouseStateIn(plan: "p", rev: 1, placements: DemoHouse.placements(in: made)))
        let scene = HouseScene(model: made, contents: contents, states: { _ in nil }, live: true)
        var moves: [(id: String, at: PlanPoint, floor: Int, ended: Bool)] = []
        let view = HouseBlueprint(
            model: made, scene: scene, floor: 0, room: nil, automation: nil, picked: nil, active: true, editing: true, lens: .constant(nil),
            touch: HouseTouch(move: { moves.append(($0, $1, $2, $3)) }))
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.contentView = host
        defer { w.close() }
        w.orderFrontRegardless()
        try await Task.sleep(nanoseconds: 800_000_000)
        let fit = HouseBlueprint.Fit(
            model: made, floor: 0, room: nil, size: size, tight: false,
            outside: scene.devices.filter { $0.spot.outside && $0.spot.floor == 0 }.map(\.spot.point), yard: 2)
        let from = fit.point(try XCTUnwrap(scene.device("light.den")).spot.point), yard = PlanPoint(-1.2, 5), to = fit.point(yard)
        XCTAssertTrue((0...900).contains(to.x) && (0...600).contains(to.y), "there is a yard to drag to")
        for i in 0...6 {
            let k = CGFloat(min(i, 5)) / 5
            let e = NSEvent.mouseEvent(
                with: i == 0 ? .leftMouseDown : i == 6 ? .leftMouseUp : .leftMouseDragged,
                location: NSPoint(x: from.x + (to.x - from.x) * k, y: size.height - (from.y + (to.y - from.y) * k)), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
            w.sendEvent(try XCTUnwrap(e))
            try await Task.sleep(nanoseconds: 16_000_000)
        }
        let last = try XCTUnwrap(moves.last)
        XCTAssertEqual(last.id, "light.den")
        XCTAssertTrue(last.ended)
        XCTAssertEqual(last.at.x, yard.x, accuracy: 0.05)
        XCTAssertEqual(last.at.y, yard.y, accuracy: 0.05)
        XCTAssertEqual(made.place(at: last.at, height: 2.4, floor: 0)?.room, "Den")
        XCTAssertNotNil(made.place(at: last.at, height: 2.4, floor: 0)?.ox)
    }

    /// A real window with the whole app in it: events go in where AppKit
    /// puts them, and the drawing has to answer. From 3D to the plan and on,
    /// as someone uses it.
    func testThePlanFollowsMouseAndTrackpad() async throws {
        let key = HouseLook.key("home"), was = UserDefaults.standard.string(forKey: key)
        defer { UserDefaults.standard.set(was, forKey: key) }
        UserDefaults.standard.set("model", forKey: key)
        let model = AppModel()
        model.demoMode = true
        model.entityHub.store.apply(DemoEntities.snapshot)
        model.startDemoHouse()
        for _ in 0..<200 where model.houseHub.houses["home"]?.model == nil { try await Task.sleep(nanoseconds: 20_000_000) }
        model.houseHub.live = false // nothing moves by itself
        let size = NSSize(width: 1200, height: 760)
        let host = NSHostingView(rootView: RootView(model: model).frame(width: size.width, height: size.height))
        let w = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.contentView = host
        defer { w.close() }
        w.orderFrontRegardless()
        func rest(_ ms: UInt64) async throws { try await Task.sleep(nanoseconds: ms * 1_000_000) }
        try await rest(800)
        model.showSettings = false
        try await rest(400)
        model.houseHub.open = HouseSpec()
        try await rest(1200)
        UserDefaults.standard.set("blueprint", forKey: key)
        try await rest(1200)

        let middle = NSPoint(x: 400, y: 380)
        XCTAssertTrue(host.hitTest(middle) is HouseTouchView, "the plan is what the pointer is over")
        XCTAssertEqual(host.hitTest(middle)?.mouseDownCanMoveWindow, false)
        /// The part of the picture with the plan in it.
        func look() async throws -> Data {
            try await rest(500)
            let area = NSRect(x: 60, y: 160, width: 640, height: 440)
            let b = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: area))
            host.cacheDisplay(in: area, to: b)
            return try XCTUnwrap(b.tiffRepresentation)
        }
        func frame() async throws { try await rest(16) }
        func pinch(_ p: NSEvent.Phase, _ k: CGFloat) {
            let e = PinchEvent()
            (e.by, e.at, e.step, e.number, e.host) = (k, middle, p, w.windowNumber, w)
            w.sendEvent(e)
        }
        func scroll(_ dx: Double, _ dy: Double, precise: Bool, phase: Int64, momentum: Int64 = 0) throws {
            let c = try XCTUnwrap(CGEvent(scrollWheelEvent2Source: nil, units: precise ? .pixel : .line, wheelCount: 2, wheel1: 0, wheel2: 0, wheel3: 0))
            c.setIntegerValueField(.scrollWheelEventIsContinuous, value: precise ? 1 : 0)
            c.setDoubleValueField(precise ? .scrollWheelEventPointDeltaAxis1 : .scrollWheelEventFixedPtDeltaAxis1, value: dy)
            c.setDoubleValueField(precise ? .scrollWheelEventPointDeltaAxis2 : .scrollWheelEventFixedPtDeltaAxis2, value: dx)
            c.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
            c.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
            host.hitTest(middle)?.scrollWheel(with: try XCTUnwrap(NSEvent(cgEvent: c)))
        }
        func drag(_ dx: CGFloat) async throws {
            for i in 0...5 {
                let e = NSEvent.mouseEvent(
                    with: i == 0 ? .leftMouseDown : i == 5 ? .leftMouseUp : .leftMouseDragged,
                    location: NSPoint(x: middle.x + dx * CGFloat(min(i, 4)) / 4, y: middle.y), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
                w.sendEvent(try XCTUnwrap(e))
                try await frame()
            }
        }
        let whole = try await look()
        let again = try await look()
        XCTAssertEqual(whole, again, "nothing moves by itself")

        // The whole floor, dragged: it comes along.
        try await drag(80)
        let dragged = try await look()
        XCTAssertNotEqual(dragged, whole, "a drag")
        // One notch of a wheel, which has no beginning and no end.
        try scroll(0, 0.3, precise: false, phase: 0)
        let notch = try await look()
        XCTAssertNotEqual(notch, dragged, "one notch")
        for _ in 0..<10 { try scroll(0, 0.5, precise: false, phase: 0); try await frame() }
        let wheel = try await look()
        XCTAssertNotEqual(wheel, notch, "a wheel")
        // All the way out is the whole floor again.
        for _ in 0..<60 { try scroll(0, -1, precise: false, phase: 0) }
        let out = try await look()
        XCTAssertEqual(out, whole, "all the way out")

        // A small slow pinch stays; a large one goes on from there.
        pinch(.began, 0)
        for _ in 0..<3 { pinch(.changed, 0.01); try await frame() }
        pinch(.ended, 0)
        let small = try await look()
        XCTAssertNotEqual(small, whole, "a small pinch")
        pinch(.began, 0)
        for _ in 0..<30 { pinch(.changed, 0.02); try await frame() }
        pinch(.ended, 0)
        let large = try await look()
        XCTAssertNotEqual(large, small, "a pinch")
        // Two fingers, and what the trackpad sends after they are gone.
        try scroll(0, 0, precise: true, phase: 1)
        for _ in 0..<10 { try scroll(6, 6, precise: true, phase: 2); try await frame() }
        try scroll(0, 0, precise: true, phase: 4)
        let swiped = try await look()
        XCTAssertNotEqual(swiped, large, "a swipe")
        for _ in 0..<6 { try scroll(5, 5, precise: true, phase: 0, momentum: 2); try await frame() }
        try scroll(0, 0, precise: true, phase: 0, momentum: 4)
        let coasted = try await look()
        XCTAssertNotEqual(coasted, swiped, "it goes on by itself")
        if let dir = ProcessInfo.processInfo.environment["AEGIS_SNAPSHOT_DIR"], let png = NSBitmapImageRep(data: coasted)?.representation(using: .png, properties: [:]) {
            try png.write(to: URL(fileURLWithPath: dir + "/house-hands.png"))
        }
    }
}
#endif
