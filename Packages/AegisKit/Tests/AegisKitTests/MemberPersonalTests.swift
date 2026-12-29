import AegisCore
import AegisFitness
import AegisFood
import AegisScene
import AegisTraining
import XCTest
@testable import AegisKit

/// Training, the food log, Health sync and lab results on a household
/// member's connection: what the gateway names for them, and no more.
@MainActor
final class MemberPersonalTests: XCTestCase {
    private func model() -> AppModel {
        let model = AppModel(store: SettingsStore.shared, token: nil)
        model.loadDemo()
        return model
    }

    func testAMemberIsOfferedNoneOfThem() {
        let model = model()
        XCTAssertTrue(model.trainingOffered && model.foodOffered && model.healthOffered)
        model.openFoodLog(start: nil, route: nil)
        XCTAssertNotNil(model.foodLog)
        model.showHealthSync = true
        model.showLabEntry = true

        model.loadDemoMember()
        XCTAssertFalse(model.trainingOffered || model.foodOffered || model.healthOffered)
        XCTAssertNil(model.foodLog, "an open food log closes")
        XCTAssertFalse(model.showHealthSync)
        XCTAssertFalse(model.showLabEntry)
        XCTAssertFalse(model.canLogFood)
        // The quick action, a widget and a reminder's tap end here too.
        model.openFoodLog(start: nil, route: nil)
        XCTAssertNil(model.foodLog)
    }

    func testAMemberIsOfferedWhatTheGatewayNames() {
        let model = model()
        model.loadDemoMember()
        model.memberAccess.plugins = ["fuel"]
        model.applyPersonalAccess()
        XCTAssertTrue(model.foodOffered)
        XCTAssertFalse(model.trainingOffered || model.healthOffered)
        model.openFoodLog(start: nil, route: nil)
        XCTAssertNotNil(model.foodLog)
        // The list changes while connected.
        model.memberAccess.plugins = ["reps", "vitals"]
        model.applyPersonalAccess()
        XCTAssertNil(model.foodLog)
        XCTAssertTrue(model.trainingOffered && model.healthOffered)
    }

    func testAPausedFoodLogKeepsItsRecordsAndSendsNothing() async throws {
        final class Gateway: FoodGateway, @unchecked Sendable {
            var calls = 0
            func sync(_ body: Data) async throws -> Data { calls += 1; throw FoodSyncError.offline }
            func query(_ body: Data) async throws -> Data { calls += 1; throw FoodSyncError.offline }
        }
        let gateway = Gateway()
        let food = FoodModel(store: try FoodStore(), gateway: gateway)
        let water = Water(day: "2026-01-02", at: "2026-01-02T08:00:00Z", ml: 250)
        try food.store.save([water], now: Date())
        food.paused = true
        await food.sync()
        XCTAssertEqual(gateway.calls, 0)
        XCTAssertEqual(try food.store.snapshot().waters.count, 1)
        food.paused = false
        await food.sync()
        XCTAssertGreaterThan(gateway.calls, 0, "it goes once the log is back")
    }

    func testRefusalsDoNotAskForTheOwnersToken() {
        for text in [SyncTransportError.notAllowed.message, LabEntryView.words(.notAllowed)] {
            XCTAssertFalse(text.lowercased().contains("owner"), text)
        }
    }

    /// A plugin's tile has the same id for everyone: what one person tapped
    /// is never sent again for the next.
    func testTapsAreForgottenWhenThePersonChanges() {
        let model = model()
        _ = model.listOutbox.compose(opID: "op-1", widgetID: "plugin.fuel.today", nodeID: "rows", text: "Acme bar")
        _ = model.pluginButtons.begin(requestID: "r1", widgetID: "plugin.fuel.today", actionID: "again", now: Date())
        model.sliderQueue["x"] = 3
        XCTAssertFalse(model.listOutbox.unanswered().isEmpty)
        model.forgetTaps()
        XCTAssertTrue(model.listOutbox.unanswered().isEmpty)
        XCTAssertTrue(model.pluginButtons.waiting.isEmpty && model.sliderQueue.isEmpty)
        XCTAssertNil(model.openSheet)
    }
}
