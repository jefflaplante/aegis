import XCTest
@testable import AegisKit

/// The launch option that points a build at a gateway on this machine.
final class TestGatewayTests: XCTestCase {
    private func parse(_ address: String?, token: String? = "tok") -> TestGateway? {
        TestGateway.parse(
            arguments: ["Aegis"] + (address.map { ["--test-gateway=\($0)"] } ?? []),
            environment: token.map { ["AEGIS_TEST_TOKEN": $0] } ?? [:])
    }

    func testOnlyALoopbackAddressWithATokenIsTaken() {
        XCTAssertEqual(parse("http://localhost:18990"), TestGateway(baseURL: "http://localhost:18990", token: "tok"))
        XCTAssertNotNil(parse("http://127.0.0.1:18990"))
        XCTAssertNil(parse(nil))
        XCTAssertNil(parse("http://localhost:18990", token: nil))
        XCTAssertNil(parse("http://localhost:18990", token: "  "))
        XCTAssertNil(parse("http://gateway.example:18990"))
        XCTAssertNil(parse("https://conduit.example.ts.net"))
        XCTAssertNil(parse("ftp://localhost"))
        XCTAssertNil(parse("localhost:18990"))
    }

    func testTheAddressMayComeFromTheEnvironment() {
        func parse(_ address: String) -> TestGateway? {
            TestGateway.parse(arguments: ["xctest"], environment: ["AEGIS_TEST_GATEWAY": address, "AEGIS_TEST_TOKEN": "tok"])
        }
        XCTAssertNotNil(parse("http://localhost:18990"))
        XCTAssertNil(parse("https://gateway.example"))
    }

    func testItsSettingsDialDirectly() {
        let settings = TestGateway(baseURL: "http://localhost:18990", token: "tok").settings
        XCTAssertEqual(settings.endpoint.baseURL, "http://localhost:18990")
        XCTAssertFalse(settings.endpoint.useTailnet)
        XCTAssertFalse(settings.endpoint.isCleartextOffDevice)
    }

    func testAnOrdinaryRunHasNone() {
        XCTAssertNil(TestGateway.current)
    }

    func testALANTestRunStandsInForTheTailnet() {
        let run = TestGateway.parse(arguments: ["Aegis", "--test-gateway=http://localhost:18990"], environment: [
            TestGateway.tokenVariable: "tok", TestGateway.lanVariable: "plain", TestGateway.lanAddressVariable: "http://127.0.0.1:18991",
        ])
        XCTAssertEqual(run?.settings.endpoint.useTailnet, true)
        XCTAssertEqual(run?.settings.endpoint.allowPlainLAN, true)
        XCTAssertEqual(run?.settings.endpoint.lanAddress, "http://127.0.0.1:18991")
    }
}
