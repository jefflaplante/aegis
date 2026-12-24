@testable import AegisCore
@testable import AegisFitness
@testable import AegisFood
@testable import AegisTraining
import Foundation
import XCTest

@MainActor
final class StandaloneTests: XCTestCase {
    private func defaults() -> UserDefaults {
        let name = "standalone-tests-\(UUID().uuidString)"
        let made = UserDefaults(suiteName: name)!
        made.removePersistentDomain(forName: name)
        return made
    }

    func testAnAppWithAServerStaysInConduitModeWithoutAsking() {
        let d = defaults()
        XCTAssertEqual(AppMode.current(defaults: d, hasServer: true), .conduit)
        XCTAssertNil(AppMode.current(defaults: d, hasServer: false), "a new app asks")
        AppMode.choose(.standalone, defaults: d)
        XCTAssertEqual(AppMode.current(defaults: d, hasServer: true), .standalone, "the choice wins")
    }

    func testTheEndpointCallsAsTheOwnersDeviceAndHandsBackData() async throws {
        let fake = FakePlugins()
        fake.answers["sync"] = #"{"ok":true,"data":{"accepted":2}}"#
        let out = try await LocalEndpoint(plugins: fake).post("fuel", tool: "sync", body: Data(#"{"x":1}"#.utf8))
        XCTAssertEqual(try JSONSerialization.jsonObject(with: out) as? [String: Int], ["accepted": 2])
        XCTAssertEqual(fake.calls.first?.context["origin"] as? String, "device")
        XCTAssertEqual(fake.calls.first?.context["principal"] as? String, "owner")
        XCTAssertEqual(fake.calls.first?.args["x"] as? Int, 1)
    }

    func testNoDataIsAnEmptyObject() async throws {
        let fake = FakePlugins()
        let out = try await LocalEndpoint(plugins: fake).post("reps", tool: "sync", body: Data("{}".utf8))
        XCTAssertEqual(String(decoding: out, as: UTF8.self), "{}")
    }

    func testARefusalIsThePluginsWords() async {
        let fake = FakePlugins()
        fake.answers["sync"] = #"{"ok":false,"error":"bad record"}"#
        do {
            _ = try await LocalTrainingTransport(plugins: fake).post(Data("{}".utf8))
            XCTFail("refused")
        } catch {
            XCTAssertEqual(error as? SyncTransportError, .refused("bad record"))
        }
        do {
            _ = try await LocalFoodGateway(plugins: fake).sync(Data("{}".utf8))
            XCTFail("refused")
        } catch {
            XCTAssertEqual(error as? FoodSyncError, .refused("bad record"))
        }
    }

    func testHealthGoesToVitalsIngest() async throws {
        let fake = FakePlugins()
        fake.answers["ingest"] = #"{"ok":true,"data":{"accepted":3,"dropped":0}}"#
        let receipt = try await LocalHealthUploader(plugins: fake).upload(Data("{}".utf8))
        XCTAssertEqual(receipt.ack.accepted, 3)
        XCTAssertEqual(fake.calls.first?.plugin, "vitals")
        XCTAssertEqual(fake.calls.first?.tool, "ingest")
    }

    func testATimerRunsAsTheTimerAndTellsWhatChanged() async {
        let fake = FakePlugins()
        fake.answers["tick"] = #"{"ok":true,"changed":["today"],"next_tick_seconds":2}"#
        let timers = LocalTimers(plugins: fake)
        var told: [String] = []
        timers.onChanged = { _, views in told = views }
        let wait = await timers.run(.init(plugin: "fuel", tool: "tick", every: 900))
        XCTAssertEqual(wait, 5, "kept to at least 5 seconds")
        XCTAssertEqual(told, ["today"])
        XCTAssertEqual(fake.calls.first?.context["origin"] as? String, "timer")
        let plain = await timers.run(.init(plugin: "vitals", tool: "prune", every: 3600))
        XCTAssertEqual(plain, 3600)
    }

    func testExportIsTheToolsText() async throws {
        let fake = FakePlugins()
        fake.answers["export"] = #"{"ok":true,"content":"day,food\n"}"#
        let text = try await LocalEndpoint(plugins: fake).call("fuel", "export", args: Data(#"{"format":"csv"}"#.utf8))
        XCTAssertEqual(text, "day,food\n")
        XCTAssertEqual(fake.calls.first?.context["origin"] as? String, "device")
    }
}
