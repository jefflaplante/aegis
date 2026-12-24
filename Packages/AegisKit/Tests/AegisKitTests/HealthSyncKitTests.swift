import AegisCore
import XCTest
@testable import AegisFitness
@testable import AegisKit

// The app's side of health sync: the demo's Health page, the invented
// simulator readings, and how the screen words times. Every figure is
// made up.

private struct KeepingUploader: HealthUploader {
    final class Box: @unchecked Sendable {
        private let lock = NSLock()
        private(set) var bodies: [[String: Any]] = []
        func add(_ body: Data) {
            let object = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] ?? [:]
            lock.withLock { bodies.append(object) }
        }
    }

    let box = Box()

    func upload(_ body: Data) async throws -> HealthReceipt {
        box.add(body)
        return HealthReceipt(ack: HealthAck(store: "store-a"))
    }
}

final class HealthSyncKitTests: XCTestCase {
    func testTheDemoHealthPageIsSixTilesOnItsOwnPage() throws {
        let widgets = try JSONDecoder().decode([SurfaceWidget].self, from: Data("[\(DemoHealth.widgets)]".utf8))
        XCTAssertEqual(widgets.map(\.id), ["health-today", "health-sleep", "health-heart", "health-activity", "health-workouts", "health-body"])
        for widget in widgets {
            XCTAssertEqual(widget.page, DemoHealth.page.id)
            XCTAssertEqual(widget.slot, HomeBoard.slot)
        }
        XCTAssertTrue(DemoContent.homePages.contains(DemoHealth.page))
        // The demo home takes them in: none is dropped as undecodable.
        let home = DemoContent.home(now: Date())
        XCTAssertEqual(home.widgets?.filter { $0.page == DemoHealth.page.id }.count, 6)
    }

    func testTheSimulatorReadingsAreOnlyTakenWithATestGateway() {
        // This test run was not launched with a test gateway.
        XCTAssertNil(TestGateway.current)
        XCTAssertFalse(HealthFixture.requested)
    }

    func testTheSimulatorReadingsMakeAValidFirstUpload() async throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: -8 * 3600)!
        let now = calendar.date(from: DateComponents(year: 2026, month: 1, day: 6, hour: 14, minute: 10))!
        let uploader = KeepingUploader()
        let engine = HealthSyncEngine(
            source: HealthFixture.source(now: now, calendar: calendar), uploader: uploader,
            store: HealthStateMemory(), calendar: calendar, now: { now })
        await engine.setEnabled(true)
        for category in HealthCategory.allCases { await engine.setCategory(category, on: true) }
        let status = await engine.sync(HealthSyncOptions(backfill: true))

        XCTAssertNil(status.state.lastError)
        XCTAssertEqual(status.waiting, 0)
        let bodies = uploader.box.bodies
        func records(_ list: String) -> [[String: Any]] { bodies.flatMap { $0[list] as? [[String: Any]] ?? [] } }
        // Every type in the catalog is in it, under the list its shape goes to.
        let named = Set((records("daily") + records("samples")).compactMap { $0["type"] as? String })
        for type in HealthCatalog.types where type.shape != .workout {
            XCTAssertTrue(named.contains(type.name), type.name)
        }
        XCTAssertEqual(records("workouts").count, 1)
        XCTAssertEqual(records("rings").count, 3)
        // Nothing after "now", and nights only where a night has ended.
        XCTAssertFalse(records("hourly").contains { ($0["start"] as? String ?? "") > "2026-01-06T14" })
        XCTAssertEqual(records("samples").filter { $0["stage"] as? String == "deep" }.count, 3)
        for name in ["steps", "heart_rate", "sleep", "workouts", "weight"] {
            XCTAssertNotNil(status.state.lastSeen[name], name)
        }
    }

    func testTheScreenWordsTimesByHowLongAgoTheyWere() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        calendar.locale = Locale(identifier: "en_US")
        let now = calendar.date(from: DateComponents(year: 2026, month: 1, day: 6, hour: 14, minute: 10))!
        XCTAssertEqual(HealthSyncText.time(nil, now: now, calendar: calendar), "Never")
        let today = HealthSyncText.time(now.addingTimeInterval(-3600), now: now, calendar: calendar)
        XCTAssertTrue(today.contains("1:10"), today)
        XCTAssertFalse(today.contains("\u{202F}"))
        let earlier = HealthSyncText.time(now.addingTimeInterval(-31 * 3600), now: now, calendar: calendar)
        XCTAssertTrue(earlier.contains("7:10"), earlier)
        XCTAssertNotEqual(earlier, HealthSyncText.time(now.addingTimeInterval(-7 * 3600), now: now, calendar: calendar))
        XCTAssertEqual(HealthSyncText.run(nil), "Nothing sent yet")
        XCTAssertEqual(
            HealthSyncText.run(HealthSyncRun(at: now, records: 1, connectSeconds: 0, uploadSeconds: 0.44, background: false)),
            "1 record, 0.4 s")
        XCTAssertEqual(
            HealthSyncText.run(HealthSyncRun(at: now, records: 131, connectSeconds: 1.2, uploadSeconds: 0.4, background: true)),
            "131 records, 0.4 s")
    }

    @MainActor
    func testTheDemoScreenReadsAndSendsNothing() {
        let health = HealthSync.shared
        health.loadDemo(now: Date(timeIntervalSince1970: 1_767_700_000))
        XCTAssertTrue(health.demo)
        XCTAssertEqual(health.status.state.categories.count, 6)
        XCTAssertEqual(health.status.state.recent.count, 3)
        health.setCategory(.sleep, on: false)
        XCTAssertFalse(health.status.state.isOn(.sleep))
        health.setHistory(.month)
        XCTAssertEqual(health.status.state.history, .month)
        // No engine was ever made on this platform or in this mode.
        health.uploadNow()
        XCTAssertFalse(health.status.syncing)
    }
}
