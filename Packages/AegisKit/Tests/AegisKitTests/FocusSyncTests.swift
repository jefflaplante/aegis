import AegisCore
@testable import AegisFocus
@testable import AegisKit
import XCTest

/// Two devices, each with its own timer and store, and a gateway that keeps
/// the state by the rules of Conduit's internal/focus. Frames go through
/// JSON and wait until they are delivered, so a test decides what crosses.
@MainActor
final class FocusSyncTests: XCTestCase {
    private var now = Date(timeIntervalSince1970: 1_767_711_600)
    private var gateway: Gateway!
    private var mac: Device!
    private var phone: Device!
    private var suites: [String] = []

    override func setUp() async throws {
        gateway = Gateway(clock: { [unowned self] in now })
        mac = device("install-mac1")
        phone = device("install-ios1")
    }

    override func tearDown() async throws {
        for suite in suites { UserDefaults.standard.removePersistentDomain(forName: suite) }
    }

    private func device(_ id: String) -> Device {
        let suite = "focus-sync-tests-\(UUID().uuidString)"
        suites.append(suite)
        return Device(id: id, suite: suite, clock: { [unowned self] in now })
    }

    private func bothOnline() {
        gateway.connect(mac)
        gateway.connect(phone)
        gateway.settle()
    }

    private func assertSame(_ message: String = "", file: StaticString = #filePath, line: UInt = #line) {
        mac.model.refresh()
        phone.model.refresh()
        let a = FocusWire(mac.model.timer, mac.model.settings, skew: 0), b = FocusWire(phone.model.timer, phone.model.settings, skew: 0)
        XCTAssertEqual(a, b, message, file: file, line: line)
        XCTAssertFalse(mac.model.timer.isActive && mac.model.rings && phone.model.rings, "both ring. \(message)", file: file, line: line)
    }

    // MARK: Together

    func testEachActionShowsOnTheOtherDevice() {
        bothOnline()
        mac.model.toggle()
        gateway.settle()
        XCTAssertTrue(phone.model.timer.isRunning)
        XCTAssertTrue(mac.model.rings)
        XCTAssertFalse(phone.model.rings)
        now += 60
        phone.model.extend()
        gateway.settle()
        XCTAssertEqual(mac.model.timer.remaining(at: now), 1_740, accuracy: 0.01)
        XCTAssertTrue(phone.model.rings)
        XCTAssertFalse(mac.model.rings)
        phone.model.toggle()
        gateway.settle()
        XCTAssertTrue(mac.model.timer.isPaused)
        mac.model.skip()
        gateway.settle()
        XCTAssertEqual(phone.model.timer.phase, .shortBreak)
        var settings = phone.model.settings
        settings.focusMinutes = 40
        phone.model.update(settings)
        gateway.settle()
        XCTAssertEqual(mac.model.settings.focusMinutes, 40)
        mac.model.stop()
        gateway.settle()
        XCTAssertEqual(phone.model.timer.state, .ready)
        XCTAssertEqual(phone.model.timer.length, 2_400)
        assertSame()
    }

    func testAChangeIsNotEchoed() {
        bothOnline()
        let before = gateway.updates
        mac.model.toggle()
        gateway.settle()
        phone.model.refresh()
        gateway.settle()
        XCTAssertEqual(gateway.updates - before, 1)
    }

    func testTheSwitchesStayOnTheirDevice() {
        bothOnline()
        let before = gateway.updates
        var settings = mac.model.settings
        settings.sound = false
        settings.showsInMenuBar = false
        mac.model.update(settings)
        gateway.settle()
        XCTAssertEqual(gateway.updates, before)
        settings.breakMinutes = 7
        mac.model.update(settings)
        gateway.settle()
        XCTAssertEqual(phone.model.settings.breakMinutes, 7)
        XCTAssertTrue(phone.model.settings.sound)
    }

    func testTheEndIsSeenOnceOnEachAndAnsweredOnce() {
        bothOnline()
        mac.model.toggle()
        gateway.settle()
        let before = gateway.updates
        now += 1_501
        mac.model.refresh()
        phone.model.refresh()
        gateway.settle()
        XCTAssertEqual(gateway.updates, before, "each works the end out itself")
        XCTAssertEqual([mac.ended, phone.ended], [1, 1])
        XCTAssertEqual([mac.model.timer.completed, phone.model.timer.completed], [1, 1])
        phone.model.startNext()
        gateway.settle()
        XCTAssertEqual(mac.model.timer.phase, .shortBreak)
        XCTAssertTrue(mac.model.timer.isRunning)
        XCTAssertEqual([mac.ended, phone.ended], [1, 1])
        XCTAssertEqual(mac.model.timer.completed, 1)
        assertSame()
    }

    /// Both act before either hears of the other, from every state of the
    /// timer, whichever reaches the gateway first.
    func testEveryPairOfActionsConverges() {
        let actions: [(String, (FocusModel) -> Void)] = [
            ("toggle", { $0.toggle() }), ("extend", { $0.extend() }), ("skip", { $0.skip() }), ("reset", { $0.reset() }),
            ("stop", { $0.stop() }), ("next", { $0.startNext() }), ("select", { $0.select(.longBreak) }),
            ("lengths", { model in
                var settings = model.settings
                settings.focusMinutes = 30
                model.update(settings)
            }),
        ]
        for start in ["ready", "running", "paused", "done"] {
            for (firstName, first) in actions {
                for (secondName, second) in actions {
                    gateway = Gateway(clock: { [unowned self] in now })
                    (mac, phone) = (device("install-mac1"), device("install-ios1"))
                    bothOnline()
                    if start != "ready" { mac.model.toggle() }
                    if start == "paused" {
                        now += 60
                        mac.model.toggle()
                    }
                    if start == "done" { now += 1_501 }
                    gateway.settle()
                    mac.model.refresh()
                    phone.model.refresh()
                    let count = mac.model.timer.completed
                    first(mac.model)
                    now += 0.05
                    second(phone.model)
                    gateway.settle()
                    let what = "\(start): \(firstName), \(secondName)"
                    assertSame(what)
                    XCTAssertEqual(mac.model.timer.completed, count, what)
                    XCTAssertTrue(gateway.isQuiet, what)
                }
            }
        }
    }

    func testBothMeantTheSame() {
        bothOnline()
        mac.model.toggle()
        gateway.settle()
        // Five more minutes on each: ten.
        mac.model.extend()
        phone.model.extend()
        gateway.settle()
        XCTAssertEqual(mac.model.timer.remaining(at: now), 2_100, accuracy: 0.01)
        // Skipped on each: once.
        mac.model.skip()
        phone.model.skip()
        gateway.settle()
        XCTAssertEqual(mac.model.timer.phase, .shortBreak)
        assertSame()
    }

    func testQuickTapsAreAllKept() {
        bothOnline()
        mac.model.toggle()
        for _ in 0..<5 { mac.model.extend() }
        gateway.settle()
        XCTAssertEqual(phone.model.timer.remaining(at: now), 3_000, accuracy: 0.01)
        XCTAssertLessThanOrEqual(gateway.updates, 3)
    }

    // MARK: Apart

    func testTheLaterActionWinsOnReconnecting() {
        bothOnline()
        gateway.disconnect(phone)
        phone.model.toggle()
        now += 60
        mac.model.toggle()
        gateway.settle()
        now += 5
        gateway.connect(phone)
        gateway.settle()
        XCTAssertEqual(phone.model.timer.remaining(at: now), 1_495, accuracy: 0.01, "the Mac's, started later")
        assertSame()

        gateway.disconnect(phone)
        mac.model.stop()
        gateway.settle()
        now += 60
        phone.model.reset()
        phone.model.toggle()
        now += 5
        gateway.connect(phone)
        gateway.settle()
        XCTAssertEqual(mac.model.timer.remaining(at: now), 1_495, accuracy: 0.01, "the phone's, started later")
        XCTAssertTrue(phone.model.rings)
        assertSame()
    }

    /// The phone's Live Activity shows the Mac's five more minutes, its app
    /// does not know of them yet: Pause pauses what is there.
    func testAPauseMadeAwayIsMadeOnWhatIsThere() {
        bothOnline()
        mac.model.toggle()
        gateway.settle()
        gateway.disconnect(phone)
        mac.model.extend()
        gateway.settle()
        now += 100
        phone.model.toggle()
        now += 10
        gateway.connect(phone)
        gateway.settle()
        XCTAssertEqual(mac.model.timer.state, .paused(remaining: 1_700))
        assertSame()
    }

    func testASessionFinishedAwayIsCountedOnce() {
        bothOnline()
        gateway.disconnect(phone)
        phone.model.toggle()
        now += 1_501
        phone.model.refresh()
        phone.model.stop()
        now += 10
        mac.model.toggle() // later: the Mac's timer stays
        gateway.settle()
        gateway.connect(phone)
        gateway.settle()
        XCTAssertTrue(phone.model.timer.isRunning)
        XCTAssertEqual([mac.model.timer.completed, phone.model.timer.completed], [1, 1])
        XCTAssertTrue(mac.model.rings, "a count does not take the timer over")
        assertSame()
    }

    /// The run both had went on elsewhere: the phone counted its end, the
    /// Mac had added five minutes.
    func testAnEndThatWasPutOffIsNotCountedTwice() {
        bothOnline()
        mac.model.toggle()
        gateway.settle()
        gateway.disconnect(phone)
        now += 1_400
        mac.model.extend()
        gateway.settle()
        now += 150
        phone.model.refresh()
        XCTAssertEqual(phone.model.timer.completed, 1)
        gateway.connect(phone)
        gateway.settle()
        XCTAssertTrue(phone.model.timer.isRunning)
        now += 400
        assertSame()
        gateway.settle()
        XCTAssertEqual([mac.model.timer.completed, phone.model.timer.completed], [1, 1])
    }

    func testAnUpdateWhoseAnswerWasLostIsAppliedOnce() {
        bothOnline()
        mac.model.toggle()
        gateway.settle()
        mac.model.extend()
        gateway.deliverToGateway()
        gateway.disconnect(mac) // the answer is lost
        gateway.connect(mac)
        gateway.settle()
        XCTAssertEqual(mac.model.timer.remaining(at: now), 1_800, accuracy: 0.01)
        XCTAssertEqual(phone.model.timer.remaining(at: now), 1_800, accuracy: 0.01)
        assertSame()
    }

    func testWhatWaitsOutlivesTheApp() {
        bothOnline()
        gateway.disconnect(phone)
        phone.model.toggle()
        phone = phone.relaunched()
        gateway.connect(phone)
        gateway.settle()
        XCTAssertTrue(mac.model.timer.isRunning)
        XCTAssertTrue(phone.model.rings)
        assertSame()
    }

    func testTheFirstMeeting() {
        // The phone runs already; the Mac, first at the gateway, does not.
        mac.model.stop()
        gateway.connect(mac)
        gateway.settle()
        phone.model.toggle()
        phone = phone.relaunched(forgetting: true)
        gateway.connect(phone)
        gateway.settle()
        XCTAssertTrue(mac.model.timer.isRunning)
        assertSame()
    }

    func testAnOlderGatewayLeavesTheTimerAsItIs() {
        phone.sync.disconnected(offered: false)
        phone.model.toggle()
        XCTAssertTrue(phone.model.timer.isRunning)
        XCTAssertTrue(phone.model.rings)
        XCTAssertNotNil(phone.model.syncNote)
        now += 1_501
        phone.model.refresh()
        XCTAssertEqual(phone.ended, 1)
    }

    func testAClockThatIsWrongIsCorrected() {
        phone = Device(id: "install-ios1", suite: phone.suite, clock: { [unowned self] in now - 40 })
        bothOnline()
        mac.model.toggle()
        gateway.settle()
        XCTAssertEqual(phone.model.timer.remaining(at: now - 40), 1_500, accuracy: 0.01)
        now += 100
        phone.model.extend()
        gateway.settle()
        XCTAssertEqual(mac.model.timer.remaining(at: now), 1_700, accuracy: 0.01)
    }

    // MARK: Pushes

    func testAPushIsFollowedUntilTheGatewayIsReached() throws {
        bothOnline()
        phone.model.toggle()
        gateway.settle()
        gateway.disconnect(phone)
        now += 100
        mac.model.extend()
        gateway.settle()
        let pushed = try XCTUnwrap(FocusLiveState(mac.model.timer))
        XCTAssertTrue(phone.sync.glimpsed(pushed))
        XCTAssertEqual(phone.model.timer.remaining(at: now), 1_700, accuracy: 0.01)
        XCTAssertFalse(phone.model.rings, "its alarm goes")
        gateway.connect(phone)
        gateway.settle()
        XCTAssertFalse(phone.sync.glimpsed(pushed), "the gateway knows better")
        assertSame()
    }

    func testAWakeTakesTheAlarmBackAlsoWithoutTheGateway() async {
        bothOnline()
        phone.model.toggle()
        gateway.settle()
        gateway.disconnect(phone)
        mac.model.toggle()
        gateway.settle()
        phone.sync.bring = { [unowned self] in
            XCTAssertFalse(phone.model.rings)
            gateway.connect(phone)
            gateway.settle()
            return true
        }
        let came = await phone.sync.woken(rev: gateway.rev)
        XCTAssertTrue(came)
        XCTAssertTrue(phone.model.timer.isPaused)
        XCTAssertNil(FocusWake.revision(["aps": [:]]))
        XCTAssertEqual(FocusWake.revision(["f": ["r": 7]]), 7)
    }

    // MARK: Anything

    /// Two people's worth of taps, gaps, lost connections and launches. In
    /// the end both show the same.
    func testRandomRunsConverge() {
        for seed in 1...150 {
            var dice = Dice(state: UInt64(seed) &* 0x9E37_79B9_7F4A_7C15)
            gateway = Gateway(clock: { [unowned self] in now })
            (mac, phone) = (device("install-mac1"), device("install-ios1"))
            bothOnline()
            for _ in 0..<40 {
                let isMac = dice.roll(2) == 0
                let one: Device = isMac ? mac : phone
                switch dice.roll(14) {
                case 0...2: one.model.toggle()
                case 3: one.model.extend()
                case 4: one.model.skip()
                case 5: one.model.reset()
                case 6: one.model.stop()
                case 7: now += Double(dice.roll(1_600))
                case 8: gateway.disconnect(one)
                case 9: gateway.connect(one)
                case 10: gateway.deliverToGateway()
                case 11:
                    gateway.disconnect(one)
                    let again = one.relaunched()
                    if isMac { mac = again } else { phone = again }
                default: gateway.settle()
                }
                now += 0.01
                mac.model.refresh()
                phone.model.refresh()
            }
            gateway.connect(mac)
            gateway.settle()
            gateway.connect(phone)
            gateway.settle()
            assertSame("seed \(seed)")
            XCTAssertTrue(gateway.isQuiet, "seed \(seed)")
        }
    }
}

private struct Dice {
    var state: UInt64
    mutating func roll(_ sides: UInt64) -> Int {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return Int(state % sides)
    }
}

@MainActor
private final class Device {
    let id: String
    let suite: String
    let clock: () -> Date
    let model: FocusModel
    let sync: FocusSync
    private(set) var ended = 0

    init(id: String, suite: String, clock: @escaping () -> Date) {
        (self.id, self.suite, self.clock) = (id, suite, clock)
        model = FocusModel(store: FocusStore(defaults: UserDefaults(suiteName: suite)), clock: clock)
        sync = FocusSync(model: model, device: { id })
        sync.begin()
        model.onDone = { [unowned self] _ in ended += 1 }
    }

    /// The app started again; `forgetting`, as if it had never synced.
    func relaunched(forgetting: Bool = false) -> Device {
        model.onEdit = nil
        if forgetting { UserDefaults(suiteName: suite)?.removeObject(forKey: "aegis.focus.sync.v1") }
        return Device(id: id, suite: suite, clock: clock)
    }
}

/// Conduit's internal/focus and gateway/focus.go, in small.
@MainActor
private final class Gateway {
    private struct Update: Decodable {
        var request_id, op_id, device_id: String
        var base_rev, acted_at: Int64
        var count_only: Bool
        var state: FocusWire
    }
    private struct Link {
        var device: Device
        var up: [Data] = []
        var down: [Inbound] = []
    }

    let clock: () -> Date
    private var links: [String: Link] = [:]
    private(set) var rev: Int64 = 0
    private(set) var updates = 0
    private var state: FocusWire?
    private var by = "", op = ""
    private var actedAt: Int64 = 0

    init(clock: @escaping () -> Date) { self.clock = clock }

    var isQuiet: Bool { links.values.allSatisfy { $0.up.isEmpty && $0.down.isEmpty } }
    private var ms: Int64 { Int64((clock().timeIntervalSince1970 * 1000).rounded()) }

    func connect(_ device: Device) {
        disconnect(device)
        links[device.id] = Link(device: device)
        device.sync.connected { [weak self] frame in
            self?.links[device.id]?.up.append(try! WireCodec.encode(frame))
        }
    }

    func disconnect(_ device: Device) {
        guard links.removeValue(forKey: device.id) != nil else { return }
        device.sync.disconnected(offered: true)
    }

    func deliverToGateway() {
        for id in links.keys.sorted() {
            while let link = links[id], let data = link.up.first {
                links[id]?.up.removeFirst()
                take(data, from: id)
            }
        }
    }

    func settle() {
        for _ in 0..<50 where !isQuiet {
            deliverToGateway()
            for id in links.keys.sorted() {
                while let frame = links[id]?.down.first, let sync = links[id]?.device.sync {
                    links[id]?.down.removeFirst()
                    switch frame {
                    case .focusState(let state): sync.received(state)
                    case .focusResult(let result): sync.answered(result)
                    default: XCTFail("\(frame)")
                    }
                }
            }
        }
    }

    private var snapshot: [String: Any] {
        var out: [String: Any] = ["rev": rev, "by": by, "acted_at": actedAt, "op_id": op, "now": ms]
        if let state { out["state"] = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(state)) }
        return out
    }

    private func answer(_ id: String, _ type: String, _ extra: [String: Any] = [:]) {
        let frame = snapshot.merging(extra) { $1 }.merging(["type": type]) { $1 }
        let data = try! JSONSerialization.data(withJSONObject: frame)
        links[id]?.down.append(try! WireCodec.decode(data))
    }

    private func take(_ data: Data, from id: String) {
        let type = (try! JSONSerialization.jsonObject(with: data) as! [String: Any])["type"] as! String
        guard type == "focus_update" else {
            answer(id, "focus_state")
            return
        }
        let update = try! JSONDecoder().decode(Update.self, from: data)
        updates += 1
        check(update.state)
        func result(_ code: String = "") {
            var extra: [String: Any] = ["request_id": update.request_id, "ok": code.isEmpty]
            if !code.isEmpty { extra["code"] = code }
            answer(id, "focus_result", extra)
        }
        if rev > 0, update.op_id == op { return result() }
        guard update.base_rev == rev, !(update.count_only && rev == 0) else { return result("conflict") }
        var next = update.state
        if let old = state, old.day > next.day || (old.day == next.day && old.completed > next.completed) {
            (next.day, next.completed) = (old.day, old.completed)
        }
        if update.count_only, var old = state {
            guard (old.day, old.completed) != (next.day, next.completed) else { return result() }
            (old.day, old.completed) = (next.day, next.completed)
            state = old
        } else {
            state = next
            actedAt = max(min(update.acted_at, ms), actedAt + 1)
            by = update.device_id
        }
        rev += 1
        op = update.op_id
        result()
        for other in links.keys where other != id { answer(other, "focus_state") }
    }

    /// What Conduit's Validate refuses.
    private func check(_ state: FocusWire) {
        XCTAssertTrue(["ready", "running", "paused", "done"].contains(state.state))
        XCTAssertEqual(state.remaining != nil, state.state == "paused")
        XCTAssertEqual(state.endsAt != nil, state.state == "running" || state.state == "done")
        XCTAssertLessThanOrEqual(state.remaining ?? 0, state.span)
        XCTAssertLessThanOrEqual(state.endsAt ?? 0, ms + 60_000 + (state.state == "done" ? 0 : state.span))
    }
}
