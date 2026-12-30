import AegisCore
import AegisHouse
import CoreGraphics
import AegisScene
import SwiftUI
import XCTest
@testable import AegisKit

/// Doors asked about beside their icon: what the first tap may do, and what
/// it never does.
@MainActor
final class HouseAskTests: XCTestCase {
    private let made = HouseModel(SampleHouse.plan)

    private func door(_ state: String, tier: EntityTier = .locked, allowed: Bool = true, available: Bool = true, can: [String] = ["unlock"]) -> EntityState {
        EntityState(id: "button.side_gate", name: "Side gate", state: state, capabilities: can, available: available, controllable: allowed, tier: tier)
    }
    private func garage(_ state: String, tier: EntityTier = .confirm, position: Double? = nil, available: Bool = true, stops: Bool = true) -> EntityState {
        var attributes: [String: JSONValue] = ["device_class": .string("garage")]
        if let position { attributes["position"] = .number(position) }
        return EntityState(
            id: "cover.big_door", name: "Big door", state: state, attributes: attributes, capabilities: stops ? ["position", "stop"] : ["position"],
            available: available, controllable: true, tier: tier)
    }
    private func device(_ state: EntityState, live: Bool = true, label: String? = nil) throws -> HouseDevice {
        let room = try XCTUnwrap(made.room(named: "Workshop"))
        var placed = HousePlaced(entity: state.id, try XCTUnwrap(made.place(at: room.label, height: 1.2, floor: room.floor)))
        placed.label = label
        return HouseDevice(id: state.id, name: label ?? state.name, placed: placed, spot: try XCTUnwrap(made.spot(placed.placement)), state: state, live: live)
    }
    private func about(_ state: EntityState, live: Bool = true) throws -> Result<HouseAsk, HouseAsk.Refusal> {
        HouseAsk.about(try device(state, live: live), reported: state)
    }
    private func action(_ state: EntityState) throws -> String? { try? about(state).get().command.action }

    func testWhatATapAsks() throws {
        for state in ["open", "closed", "unknown"] { XCTAssertEqual(try action(door(state)), "unlock", state) }
        XCTAssertEqual(try action(garage("closed")), "open")
        XCTAssertEqual(try action(garage("open")), "close")
        XCTAssertEqual(try action(garage("opening")), "stop")
        XCTAssertEqual(try action(garage("closing")), "stop")
        XCTAssertNil(try action(garage("closing", stops: false)))
        // Nothing where nobody knows, or nobody may.
        XCTAssertNil(try action(garage("unknown")))
        XCTAssertNil(try action(garage("closed", available: false)))
        XCTAssertNil(try action(door("closed", available: false)))
        XCTAssertNil(try action(door("closed", allowed: false)))
        XCTAssertNil(try action(door("closed", can: [])))
        XCTAssertNil(try? about(garage("closed"), live: false).get())
        XCTAssertThrowsError(try about(door("closed", allowed: false)).get()) { XCTAssertTrue("\($0)".contains("does not allow")) }
        // Its own name, whatever the house calls it.
        let named = try HouseAsk.about(device(door("closed"), label: "Pantry"), reported: door("closed")).get()
        XCTAssertEqual(named.question, "Unlock Side gate?")
        XCTAssertFalse(HouseAsk.takes(try device(EntityState(id: "cover.blind", name: "Blind", state: "open"))))
    }

    private func lock(_ state: String, can: [String] = ["lock"], door: String? = nil, allowed: Bool = true) -> EntityState {
        EntityState(
            id: "lock.alley_door", name: "Alley door", state: state, attributes: door.map { ["door": .string($0)] } ?? [:], capabilities: can,
            available: true, controllable: allowed, tier: .locked)
    }

    /// A lock is asked about beside its icon too. One that locks itself
    /// again is never offered to be locked.
    func testLocks() throws {
        XCTAssertTrue(HouseAsk.takes(try device(lock("locked"))))
        for (state, want) in [("locked", "unlock"), ("locking", "unlock"), ("unknown", "unlock"), ("unlocked", "lock")] {
            XCTAssertEqual(try action(lock(state)), want, state)
            XCTAssertEqual(try action(lock(state, can: ["unlock"])), "unlock", state)
        }
        XCTAssertNil(try action(lock("locked", allowed: false)))
        XCTAssertFalse(try about(lock("locked")).get().local)
        XCTAssertFalse(try about(lock("unlocked")).get().stands(lock("locked")), "locked meanwhile")
        XCTAssertTrue(try about(lock("unlocked", can: ["unlock"])).get().stands(lock("locked", can: ["unlock"])))

        // Both facts, and an open door never looks shut.
        XCTAssertEqual(try device(lock("locked", door: "closed")).status, "locked · door closed")
        XCTAssertEqual(try device(lock("locked", door: "open")).status, "locked · door open")
        XCTAssertEqual(try device(lock("unlocked")).status, "unlocked")
        let looks = try [lock("locked", door: "closed"), lock("locked", door: "open"), lock("unlocked", door: "closed"), lock("unknown")].map { try device($0).symbol }
        XCTAssertEqual(Set(looks).count, 4)
        XCTAssertTrue(try device(lock("locked", door: "open")).isActive)
        XCTAssertFalse(try device(lock("locked", door: "closed")).isActive)
    }

    /// Unlocked for a moment: said to be sent, and never guessed. Another
    /// lock is shown on its way, as ever.
    func testWhatIsSaidOfAnUnlock() throws {
        let t = Date(timeIntervalSince1970: 1000)
        for (can, says, shows) in [(["unlock"], "Unlock sent" as String?, "locked"), (["lock"], nil, "unlocking")] {
            let state = lock("locked", can: can)
            var store = EntityStore(), queue = EntityCommandQueue()
            store.apply(EntityStateIn(snapshot: true, entities: [state]))
            _ = queue.send(entity: state.id, command: EntityCommand(action: "unlock"), requestID: "a", now: t, store: &store)
            _ = queue.result(.init(requestID: "a", entity: state.id, ok: false, needs: .confirm, confirmToken: "ct"), now: t, store: &store)
            XCTAssertNotNil(queue.confirm(id: "a", code: nil, requestID: "b", now: t.addingTimeInterval(1), store: &store))
            XCTAssertEqual(store.shown(state.id)?.state, shows)
            XCTAssertEqual(queue.result(.init(requestID: "b", entity: state.id, ok: true), now: t.addingTimeInterval(2), store: &store)?.text, says)
        }
    }

    /// Who asks: the gateway, always, but for a cover it moves at once.
    func testNoFirstTapMovesADoor() throws {
        for tier in [EntityTier.direct, .confirm, .locked] {
            XCTAssertFalse(try about(door("closed", tier: tier)).get().local)
            for state in ["open", "closed", "opening"] {
                XCTAssertEqual(try about(garage(state, tier: tier)).get().local, tier == .direct)
            }
        }
    }

    func testTheWayOfAnUnlock() throws {
        let state = door("closed"), t = Date(timeIntervalSince1970: 1000)
        var store = EntityStore(), queue = EntityCommandQueue()
        store.apply(EntityStateIn(snapshot: true, entities: [state]))
        var ask = try about(state).get()
        XCTAssertNotNil(queue.send(entity: state.id, command: ask.command, requestID: "a", now: t, store: &store))
        XCTAssertEqual(ask.face(queue, notice: nil), .question(ready: false))
        XCTAssertNil(ask.prompt(in: queue))
        let asked = EntityResultIn(requestID: "a", entity: state.id, ok: false, needs: .confirm, prompt: "Unlock it?", confirmToken: "ct")
        XCTAssertNil(queue.result(asked, now: t, store: &store))
        XCTAssertEqual(ask.face(queue, notice: nil), .question(ready: true))
        // The second half of a double tap is no answer.
        XCTAssertNil(queue.confirm(id: "a", code: nil, requestID: "b", now: t.addingTimeInterval(0.2), store: &store))
        XCTAssertEqual(queue.confirm(id: "a", code: nil, requestID: "b", now: t.addingTimeInterval(1), store: &store)?.confirmToken, "ct")
        ask.sent = true
        XCTAssertEqual(ask.face(queue, notice: nil), .sending)
        XCTAssertEqual(store.shown(state.id)?.state, "closed", "nothing says it is unlocked")
        let said = queue.result(EntityResultIn(requestID: "b", entity: state.id, ok: true), now: t.addingTimeInterval(2), store: &store)
        XCTAssertEqual(said, EntityNotice(entity: state.id, text: "Unlock sent", isAcknowledgement: true))
        XCTAssertEqual(ask.face(queue, notice: said), .said("Unlock sent", good: true))
        XCTAssertEqual(ask.face(queue, notice: nil), .over)
        XCTAssertTrue(ask.stands(door("open")), "once sent, the door may move")
    }

    /// A no, before and after the gateway asked, and an old token.
    func testANoIsANo() throws {
        let state = door("closed"), t = Date(timeIntervalSince1970: 1000)
        var store = EntityStore(), queue = EntityCommandQueue()
        store.apply(EntityStateIn(snapshot: true, entities: [state]))
        let asked = EntityResultIn(requestID: "a", entity: state.id, ok: false, needs: .confirm, prompt: "Unlock it?", confirmToken: "ct")
        _ = queue.send(entity: state.id, command: EntityCommand(action: "unlock"), requestID: "a", now: t, store: &store)
        queue.withdraw(state.id)
        XCTAssertNil(queue.result(asked, now: t, store: &store))
        XCTAssertNil(queue.prompt, "the late question does not come up")
        XCTAssertTrue(queue.isIdle)

        _ = queue.send(entity: state.id, command: EntityCommand(action: "unlock"), requestID: "a", now: t.addingTimeInterval(5), store: &store)
        _ = queue.result(asked, now: t.addingTimeInterval(5), store: &store)
        queue.withdraw(state.id)
        XCTAssertNil(queue.confirm(id: "a", code: nil, requestID: "b", now: t.addingTimeInterval(7), store: &store))

        // The gateway did not take the token any more: it asks again.
        _ = queue.send(entity: state.id, command: EntityCommand(action: "unlock"), requestID: "c", now: t.addingTimeInterval(10), store: &store)
        _ = queue.result(.init(requestID: "c", entity: state.id, ok: false, needs: .confirm, confirmToken: "old"), now: t.addingTimeInterval(10), store: &store)
        XCTAssertNotNil(queue.confirm(id: "c", code: nil, requestID: "d", now: t.addingTimeInterval(12), store: &store))
        // On its way: too late to take back.
        queue.withdraw(state.id)
        XCTAssertTrue(queue.isAwaitingAnswer(state.id))
        _ = queue.result(.init(requestID: "d", entity: state.id, ok: false, needs: .confirm, confirmToken: "new"), now: t.addingTimeInterval(13), store: &store)
        XCTAssertEqual(queue.prompt?.token, "new")
        var ask = try about(state).get()
        ask.sent = true
        XCTAssertEqual(ask.face(queue, notice: nil), .question(ready: true))
    }

    func testAMovedDoorTakesTheQuestionAway() throws {
        let ask = try about(garage("closed")).get()
        XCTAssertTrue(ask.stands(garage("closed")))
        for state in [garage("opening"), garage("open"), garage("closed", available: false)] { XCTAssertFalse(ask.stands(state)) }
        XCTAssertFalse(ask.stands(nil))
        XCTAssertTrue(try about(door("closed")).get().stands(door("open")), "unlock is unlock, open or not")
    }

    func testDoorsLookLikeWhatTheyAre() throws {
        func symbol(_ s: EntityState) throws -> String { try device(s).symbol }
        let all = try ["open", "closed", "opening", "closing", "unknown"].map { try symbol(garage($0)) }
        XCTAssertEqual(Set(all).count, 5)
        XCTAssertEqual(try symbol(garage("closed", available: false)), "questionmark", "not a closed door")
        XCTAssertNotEqual(try symbol(door("open")), try symbol(door("closed")))
        XCTAssertEqual(try symbol(door("unknown")), "questionmark")
        XCTAssertEqual(try device(garage("opening", position: 30)).status, "opening · 30%")
        // The door drawn follows, and is faint where nobody knows.
        func cover(_ s: EntityState) throws -> HouseShow.Cover { try XCTUnwrap(HouseScene.cover(try device(s), in: made)) }
        XCTAssertEqual(try cover(garage("open")).open, 1)
        XCTAssertEqual(try cover(garage("closing", position: 40)).open, 0.4, accuracy: 0.001)
        XCTAssertFalse(try cover(garage("closed")).faint)
        XCTAssertTrue(try cover(garage("unknown")).faint)
        XCTAssertTrue(try cover(garage("closed", available: false)).faint)
    }

    /// Beside the icon, whole in the view and never on the icon.
    func testTheCardStaysOffTheIcon() {
        let card = CGSize(width: 230, height: 110)
        for view in [CGSize(width: 1100, height: 700), CGSize(width: 390, height: 420), CGSize(width: 520, height: 340)] {
            for x in stride(from: CGFloat(20), to: view.width, by: 30) {
                for y in stride(from: CGFloat(20), to: view.height - 60, by: 30) {
                    let c = HouseAsk.place(card, beside: CGPoint(x: x, y: y), across: 40, in: view, below: 44)
                    let r = CGRect(x: c.x - card.width / 2, y: c.y - card.height / 2, width: card.width, height: card.height)
                    XCTAssertTrue(CGRect(origin: .zero, size: view).contains(r), "\(view) \(x) \(y)")
                    XCTAssertFalse(r.intersects(CGRect(x: x - 20, y: y - 20, width: 40, height: 40)), "\(view) \(x) \(y)")
                }
            }
            let lost = HouseAsk.place(card, beside: nil, across: 0, in: view, below: 44)
            XCTAssertEqual(lost.x, view.width / 2)
        }
    }

    // MARK: The camera beside the question

    private let known: [String: HouseCameras.Known] = [
        "bell": .init(name: "Bell", online: true), "bench": .init(name: "Bench", online: true), "attic": .init(name: "Attic", online: true),
        "off": .init(name: "Old", online: false), "loose": .init(name: "Loose", online: true),
    ]

    private func scene(_ door: EntityState, camera choice: String? = nil, _ cameras: [(String, PlanPoint, Bool)]) throws -> HouseScene {
        var s = HouseScene(), d = try device(door)
        d.placed.doorCamera = choice
        s.devices = [d] + cameras.map { id, away, outside in
            var spot = d.spot
            (spot.point, spot.outside) = (spot.point + away, outside)
            var placed = d.placed
            (placed.entity, placed.doorCamera) = (HousePlaced.camera(id), nil)
            return HouseDevice(id: placed.entity, name: known[id]?.name ?? "Camera", placed: placed, spot: spot, live: true, camera: known[id])
        }
        return s
    }

    private func camera(_ s: HouseScene, available: Bool = true) -> String? {
        HouseDoorCamera.of(s.devices[0], in: s, cameras: HouseCameras(known: known, available: available))?.id
    }

    func testWhichCameraGoesWithADoor() throws {
        let lock = EntityState(id: "lock.side", name: "Side", state: "locked", capabilities: ["lock"], available: true, controllable: true, tier: .locked)
        let bell = ("bell", PlanPoint(2, 0), true), bench = ("bench", PlanPoint(1, 0), false), off = ("off", PlanPoint(0.5, 0), true)
        XCTAssertNil(camera(try scene(lock, [])))
        XCTAssertEqual(camera(try scene(lock, [bench, bell])), "bell", "who wants in is outside")
        XCTAssertEqual(camera(try scene(lock, [bench, ("bell", PlanPoint(3.5, 0), true)])), "bench", "unless it is much farther")
        XCTAssertNil(camera(try scene(lock, [("bell", PlanPoint(4.1, 0), true)])), "too far")
        var upstairs = try scene(lock, [bell])
        upstairs.devices[1].spot.floor += 1
        XCTAssertNil(camera(upstairs))
        XCTAssertNil(camera(try scene(lock, [off, bell])), "not another place's picture instead")
        XCTAssertNil(camera(try scene(lock, [bell]), available: false))
        // The owner's word goes first, whether that camera is in the house or not.
        XCTAssertEqual(camera(try scene(lock, camera: "camera:bench", [bench, bell])), "bench")
        XCTAssertEqual(camera(try scene(lock, camera: "camera:loose", [bell])), "loose")
        XCTAssertNil(camera(try scene(lock, camera: "none", [bell])))
        XCTAssertNil(camera(try scene(lock, camera: "camera:sold", [bell])))
        XCTAssertNil(camera(try scene(lock, camera: "camera:off", [bell])))
        XCTAssertEqual(camera(try scene(lock, camera: "auto", [bell])), "bell")
        // The garage door too; nothing for what is not asked about.
        XCTAssertEqual(camera(try scene(garage("closed"), [bell])), "bell")
        XCTAssertNil(camera(try scene(EntityState(id: "light.a", name: "A", state: "on"), [bell])))
    }

    func testWhatADoorsPropertiesOffer() throws {
        let s = try scene(door("closed"), [("bell", PlanPoint(2, 0), true)]), all = HouseCameras(known: known)
        let o = try XCTUnwrap(HouseDoorCameras(s.devices[0], in: s, cameras: all, keeps: true))
        XCTAssertEqual(o.all.map(\.name), ["Attic", "Bell", "Bench", "Loose", "Old"])
        XCTAssertEqual([nil, "auto", "none", "camera:bench", "camera:sold"].map(o.title), ["Automatic (Bell)", "Automatic (Bell)", "None", "Bench", "A camera that is gone"])
        let alone = try scene(door("closed"), [])
        XCTAssertEqual(HouseDoorCameras(alone.devices[0], in: alone, cameras: all, keeps: true)?.automaticTitle, "Automatic (none near)")
        XCTAssertNil(HouseDoorCameras(s.devices[1], in: s, cameras: all, keeps: true), "a camera has none")
        XCTAssertNil(HouseDoorCameras(s.devices[0], in: s, cameras: HouseCameras(known: known, available: false), keeps: true))
    }

    /// The picture makes the card larger, never so large that it leaves the
    /// view, and it is whole.
    func testThePictureFitsTheCardIntoTheView() throws {
        for view in [CGSize(width: 1100, height: 700), CGSize(width: 390, height: 520), CGSize(width: 520, height: 340)] {
            for shape in [16.0 / 9, 4.0 / 3, 0.75] {
                for x in stride(from: CGFloat(20), to: view.width, by: 30) {
                    for y in stride(from: CGFloat(20), to: view.height - 60, by: 30) {
                        let at = CGPoint(x: x, y: y)
                        let p = try XCTUnwrap(HouseDoorCamera.size(shape: shape, in: view, beside: at, across: 40, below: 44))
                        XCTAssertEqual(p.width / p.height, shape, accuracy: 0.01)
                        XCTAssertGreaterThanOrEqual(p.height, 80)
                        let card = CGSize(width: max(HouseAskMetrics.width, p.width) + 24, height: p.height + 124)
                        let c = HouseAsk.place(card, beside: at, across: 40, in: view, below: 44)
                        let r = CGRect(x: c.x - card.width / 2, y: c.y - card.height / 2, width: card.width, height: card.height)
                        XCTAssertTrue(CGRect(origin: .zero, size: view).contains(r), "\(view) \(shape) \(x) \(y)")
                        if view.width > 1000 { XCTAssertFalse(r.intersects(CGRect(x: x - 20, y: y - 20, width: 40, height: 40))) }
                    }
                }
            }
        }
        // Long words take from the picture.
        let tall = try XCTUnwrap(HouseDoorCamera.size(shape: 0.56, in: CGSize(width: 390, height: 460), beside: nil, across: 0, below: 44, words: 220))
        XCTAssertLessThanOrEqual(tall.height + 220, 460 - 44 - 20)
        XCTAssertNil(HouseDoorCamera.size(shape: 1.78, in: CGSize(width: 390, height: 200), beside: nil, across: 0, below: 44), "no room")
    }

    /// Once it is done the words stay with the picture; a failure is said
    /// as ever.
    func testWordsStayWithThePicture() throws {
        var ask = try about(door("closed")).get()
        let queue = EntityCommandQueue()
        XCTAssertEqual(ask.face(queue, notice: nil), .over)
        (ask.sent, ask.held) = (true, "Unlock sent")
        XCTAssertEqual(ask.face(queue, notice: nil), .said("Unlock sent", good: true))
        XCTAssertTrue(ask.stands(door("open")))
    }

    /// A lock answers with its state alone: that is said, and the picture
    /// stays with it.
    func testWhatALockDidIsSaid() {
        var ask = HouseAsk(device: "lock.a", name: "A", command: EntityCommand(action: "unlock"), local: false)
        func lock(_ state: String, _ available: Bool = true) -> EntityState {
            EntityState(id: "lock.a", name: "A", state: state, capabilities: ["lock", "unlock"], available: available, controllable: true)
        }
        XCTAssertNil(ask.done(lock("unlocked")), "nothing was sent")
        ask.sent = true
        XCTAssertEqual(ask.done(lock("unlocked")), "Unlocked")
        XCTAssertNil(ask.done(lock("locked")), "it did not")
        XCTAssertNil(ask.done(lock("unlocked", false)))
        XCTAssertNil(ask.done(nil))
        // The answer is there before the new state is.
        XCTAssertEqual(ask.after(.sending, lock("locked")), .nothing)
        XCTAssertEqual(ask.after(.over, lock("locked")), .waits)
        XCTAssertEqual(ask.after(.over, lock("unlocked")), .said("Unlocked"))
        XCTAssertEqual(ask.after(.said("Unlock sent", good: true), lock("locked")), .said("Unlock sent"))
        ask.refused = true
        XCTAssertEqual(ask.after(.over, lock("locked")), .nothing, "nothing to wait for")
    }

    #if os(macOS)
    /// The box holds all that is in it, however long the names are and
    /// whatever shape the picture has.
    func testTheCardHoldsItsContents() throws {
        final class Seen { var picture = CGRect.zero }
        let long = "The door between the workshop and the long hall behind it", was = Theme.textScale
        defer { Theme.textScale = was }
        for scale in [CGFloat(1), 1.25, 1.5] {
        Theme.textScale = scale
        for (i, name) in ["Side", "Workshop door", long].enumerated() {
            for (j, size) in [nil, CGSize(width: 146, height: 260), CGSize(width: 300, height: 169), CGSize(width: 90, height: 90), CGSize(width: 300, height: 125)].enumerated() {
                for face in [HouseAsk.Face.question(ready: true), .sending, .said("Unlock sent", good: true), .said(name, good: false)] {
                    let seen = Seen(), ask = HouseAsk(device: "lock.side_door", name: name, command: EntityCommand(action: "unlock"), local: true)
                    let look = HouseShow.Look(symbol: "lock.fill", glyph: 0xA9C6D8, fill: 0x0A111B, border: 0x4A7390)
                    // Without a picture the first thing in it is what is looked for.
                    let card = HouseAskCard(ask: ask, face: face, prompt: nil, yes: {}, no: {}, size: size, look: look) {
                        Color.gray.onGeometryChange(for: CGRect.self) { $0.frame(in: .named("card")) } action: { seen.picture = $0 }
                    }
                    let whole = NSHostingView(rootView: card.fixedSize().coordinateSpace(.named("card")))
                    let box = whole.fittingSize
                    whole.frame = CGRect(origin: .zero, size: box)
                    whole.layoutSubtreeIfNeeded()
                    // As high as the same card given all the height it wants at that width.
                    let free = NSHostingView(rootView: card.frame(width: box.width).fixedSize(horizontal: false, vertical: true)).fittingSize
                    XCTAssertEqual(box.height, free.height, accuracy: 0.5, "\(name) \(face)")
                    XCTAssertLessThanOrEqual(box.width, 300 + 24 + 0.5)
                    if let size {
                        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
                        XCTAssertEqual(seen.picture.minY, 12, accuracy: 0.5, "\(name) \(face)")
                        XCTAssertEqual(seen.picture.size.height, size.height, accuracy: 0.5)
                        XCTAssertGreaterThan(box.height, size.height + 40)
                    }
                    if case .question = face, let dir = ProcessInfo.processInfo.environment["AEGIS_SNAPSHOT_DIR"] {
                        let r = ImageRenderer(content: card.padding(20).background(.black))
                        r.scale = 2
                        try r.cgImage.map { try NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appendingPathComponent("card-\(Int(scale * 100))-\(i)-\(j).png")) }
                    }
                }
            }
        }
        }
    }

    /// In a drawing of any size the card is all inside, the picture whole,
    /// and as high as what is in it.
    func testTheCardFitsTheDrawing() async throws {
        final class Seen { var card = CGRect.zero, picture = CGRect.zero }
        let was = Theme.textScale
        defer { Theme.textScale = was }
        let views: [(CGSize, CGFloat)] = [
            (CGSize(width: 390, height: 420), 1), (CGSize(width: 390, height: 460), 1.25), (CGSize(width: 500, height: 330), 1),
            (CGSize(width: 560, height: 1100), 1.5), (CGSize(width: 1000, height: 800), 1), (CGSize(width: 1000, height: 800), 1.5),
        ]
        for (view, scale) in views {
            Theme.textScale = scale
            for shape in [0.56, 0.75, 1, 1.78, 2.4] {
                let seen = Seen(), anchor = HouseAnchor()
                anchor.find = { _ in (at: SIMD2(Float(view.width) * 0.8, Float(view.height) * 0.4), size: 40) }
                let ask = HouseAsk(device: "lock.side_door", name: "Workshop side door", command: EntityCommand(action: "unlock"), local: true)
                let look = HouseShow.Look(symbol: "lock.fill", glyph: 0xA9C6D8, fill: 0x0A111B, border: 0x4A7390)
                let place = HouseAskPlace(anchor: anchor, device: "lock.side_door", below: 44, moving: false, shape: shape) { size in
                    HouseAskCard(ask: ask, face: .question(ready: true), prompt: nil, yes: {}, no: {}, size: size, look: look) {
                        Color.gray.onGeometryChange(for: CGRect.self) { $0.frame(in: .named("view")) } action: { seen.picture = $0 }
                    }
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("view")) } action: { seen.card = $0 }
                }
                let host = NSHostingView(rootView: place.frame(width: view.width, height: view.height).coordinateSpace(.named("view")))
                let w = NSWindow(contentRect: CGRect(origin: .zero, size: view), styleMask: [.borderless], backing: .buffered, defer: false)
                w.isReleasedWhenClosed = false
                w.contentView = host
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(nanoseconds: 400_000_000)
                let note = "\(view) \(scale) \(shape): \(seen.card) \(seen.picture)"
                XCTAssertTrue(CGRect(origin: .zero, size: view).insetBy(dx: 9, dy: 9).contains(seen.card), note)
                XCTAssertTrue(seen.card.insetBy(dx: 11.5, dy: 11.5).contains(seen.picture), note)
                XCTAssertEqual(seen.picture.midX, seen.card.midX, accuracy: 0.6, note)
                XCTAssertEqual(seen.picture.width / max(1, seen.picture.height), shape, accuracy: 0.03, note)
                w.contentView = nil
                w.close()
            }
        }
    }

    /// The shape of a camera's first picture comes after the question: the
    /// card takes it on.
    func testTheCardTakesTheShapeOfTheFirstPicture() async throws {
        // Before the card has settled, and after.
        for wait in [UInt64(50), 400] { try await takesTheShape(after: wait) }
    }

    private func takesTheShape(after wait: UInt64) async throws {
        final class Seen { var picture = CGRect.zero }
        let seen = Seen(), shot = CameraShot(), anchor = HouseAnchor()
        anchor.find = { _ in (at: SIMD2(200, 300), size: 40) }
        let ask = HouseAsk(device: "lock.side_door", name: "Side door", command: EntityCommand(action: "unlock"), local: true)
        var live: (Double) -> Void = { _ in }
        let view = HouseAskShape(shot: shot) { shape, say in
            let _ = live = say
            HouseAskPlace(anchor: anchor, device: "lock.side_door", below: 44, moving: false, shape: shape) { size in
                HouseAskCard(ask: ask, face: .question(ready: true), prompt: nil, yes: {}, no: {}, size: size) {
                    Color.gray.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { seen.picture = $0 }
                }
            }
        }
        let w = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1000, height: 800), styleMask: [.borderless], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.contentView = NSHostingView(rootView: view.frame(width: 1000, height: 800))
        w.contentView?.layoutSubtreeIfNeeded()
        try await Task.sleep(nanoseconds: wait * 1_000_000)
        XCTAssertEqual(seen.picture.width / max(1, seen.picture.height), CameraFrameShape.standard, accuracy: 0.03)
        let c = try XCTUnwrap(CGContext(data: nil, width: 48, height: 64, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let png = try XCTUnwrap(NSBitmapImageRep(cgImage: XCTUnwrap(c.makeImage())).representation(using: .png, properties: [:]))
        let decoded = await DisplayDecode.decode(png, for: .init(width: 48, height: 64, cover: true, scale: 1, cap: 1920))
        shot.show(try XCTUnwrap(decoded), of: CameraPicture(data: png, takenAt: Date()), pixels: 48)
        try await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertEqual(seen.picture.width / max(1, seen.picture.height), 0.75, accuracy: 0.03)
        // The live picture's own shape goes before the still's.
        live(1)
        for _ in 0..<40 where seen.picture.width < seen.picture.height - 1 { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertEqual(seen.picture.width / max(1, seen.picture.height), 1, accuracy: 0.03)
        w.contentView = nil
        w.close()
    }
    #endif
}
