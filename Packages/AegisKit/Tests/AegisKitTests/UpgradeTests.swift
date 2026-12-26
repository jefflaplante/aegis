import AegisCore
import AegisFood
import AegisTraining
@testable import AegisKit
import XCTest

/// An update must find what the version before it left. These places and
/// names are on people's phones: a change here loses their data, so it
/// needs a step that moves it, not a new value in this test.
final class UpgradeTests: XCTestCase {
    func testTheStoresAreWhereTheyWere() throws {
        XCTAssertNil(StoreRoot.override, "Assistant's stores are right under Application Support")
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: false).path
        XCTAssertEqual(try StoreRoot.support().path, support)
        XCTAssertEqual(try FoodStore.defaultURL().path, support + "/Food/food.sqlite")
        XCTAssertEqual(try TrainingStore.defaultURL().path, support + "/Training/training.sqlite")
    }

    func testTheSecretsHaveTheirNames() {
        XCTAssertEqual(Keychain.service, "dev.aegis.client")
        XCTAssertEqual(Secret.gatewayToken.rawValue, "gateway-token")
        XCTAssertEqual(Secret.tailnetAuthKey.rawValue, "tailnet-auth-key")
        XCTAssertEqual(Secret.pushInstallID.rawValue, "push-install-id")
    }

    /// A phone left in standalone mode opens on its server as it was set.
    func testServerSettingsOutliveStandaloneMode() throws {
        let name = "upgrade-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set("standalone", forKey: "aegis.mode")
        // As the version before saved them.
        let saved = #"{"endpoint":{"baseURL":"https://conduit.example.ts.net","useTailnet":true,"pinnedFingerprint":"ab12"},"kiosk":false,"flapSound":false,"tailnet":{"hostName":"phone","controlURL":""}}"#
        defaults.set(Data(saved.utf8), forKey: "aegis.settings.v1")

        RetiredStandalone.remove(in: nil, defaults: defaults)

        let settings = SettingsStore(defaults: defaults).load()
        XCTAssertEqual(settings.endpoint.normalizedBase?.absoluteString, "https://conduit.example.ts.net")
        XCTAssertTrue(settings.endpoint.useTailnet)
        XCTAssertEqual(settings.endpoint.pinnedFingerprint, "ab12")
        XCTAssertEqual(settings.tailnet.hostName, "phone")
        XCTAssertFalse(settings.flapSound)
        XCTAssertNil(defaults.object(forKey: "aegis.mode"))
    }
}
