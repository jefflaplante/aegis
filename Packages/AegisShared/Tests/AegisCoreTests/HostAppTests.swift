import XCTest
@testable import AegisCore

final class HostAppTests: XCTestCase {
    override func tearDown() { HostApp.override = nil }

    /// Neither app takes what the other wrote to Apple Health for food its
    /// owner logged elsewhere, under any prefix; other apps' entries count.
    func testBothAppsEntriesAreKnownAsOurs() {
        for own in ["com.example.aegis.ios", "com.example.aegis.health"] {
            for ours in ["com.example.aegis.ios", "com.example.aegis.health", "com.example.aegis.health.watchkitapp",
                         "com.example.aegis.ios.widgets"] {
                XCTAssertTrue(HostApp.isOurs(source: ours, own: own), "\(ours) seen from \(own)")
            }
            for other in ["com.example.aegis.healthy", "com.example.other", "com.other.aegis.health", "com.apple.Health"] {
                XCTAssertFalse(HostApp.isOurs(source: other, own: own), "\(other) seen from \(own)")
            }
        }
        XCTAssertFalse(HostApp.isOurs(source: "com.example.aegis.ios", own: nil))
    }

    /// The messages the shared stores can give in Aegis Health name no gateway.
    func testTheWordsFollowTheApp() {
        XCTAssertEqual(HostApp.name, "Aegis")
        XCTAssertTrue(HealthUploadError.unreachable("x").message.contains("gateway"))
        HostApp.override = ("Aegis Health", true)
        XCTAssertEqual(HostApp.agent, "the coach")
        for failure in [HealthUploadError.notConfigured, .refused("x"), .unreachable("x")] {
            XCTAssertNil(failure.message.range(of: "gateway|server|Config", options: .regularExpression), failure.message)
        }
    }
}
