import XCTest
@testable import AegisCore

final class GatewayInviteTests: XCTestCase {
    private let code = "AbCdEfGhIjKlMnOpQrSt_-"
    private let pin = String(repeating: "ab", count: 32)

    func testReadsWhatTheGatewayPrints() {
        let invite = GatewayInvite(
            text: " aegis://invite?c=\(code)&p=\(pin)&u=https%3A%2F%2Fconduit.example.com%3A18790\n")
        XCTAssertEqual(invite?.address.absoluteString, "https://conduit.example.com:18790")
        XCTAssertEqual(invite?.shownAddress, "conduit.example.com:18790")
        XCTAssertEqual(invite?.pin, pin)
        XCTAssertEqual(invite?.code, code)
        XCTAssertEqual(invite?.tailnet, false)
        let tailnet = GatewayInvite(text: "aegis://invite?c=\(code)&t=1&u=http%3A%2F%2Fconduit.tailnet.example/")
        XCTAssertEqual(tailnet?.tailnet, true)
        XCTAssertNil(tailnet?.pin)
        XCTAssertEqual(tailnet?.address.absoluteString, "http://conduit.tailnet.example")
    }

    func testRefusesAnythingElse() {
        let good = "https%3A%2F%2Fconduit.example.com"
        for text in [
            "", "https://conduit.example.com", "aegis://widget/food", "aegis://invite",
            "aegis://invite?c=\(code)", "aegis://invite?u=\(good)", "aegis://invite?c=short&u=\(good)",
            "aegis://invite?c=\(code)%0A&u=\(good)", "aegis://invite?c=\(code)&u=conduit.example.com",
            "aegis://invite?c=\(code)&u=file%3A%2F%2F%2Fetc", "aegis://invite?c=\(code)&u=\(good)&p=abcd",
            "aegis://invite?c=\(code)&u=https%3A%2F%2Fbank.example%40other.example",
            "aegis://invite?c=\(code)&u=\(good)%3Fa%3Db", "aegis://invite?c=\(code)&u=\(good)&u=https%3A%2F%2Fother.example",
        ] {
            XCTAssertNil(GatewayInvite(text: text), text)
        }
        XCTAssertTrue(GatewayInvite.isInvite(URL(string: "aegis://invite?c=1")!))
        XCTAssertFalse(GatewayInvite.isInvite(URL(string: "aegis://widget/food")!))
    }
}
