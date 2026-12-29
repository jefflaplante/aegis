import AegisCore
import XCTest
@testable import AegisKit

final class InviteTests: XCTestCase {
    private let invite = GatewayInvite(
        text: "aegis://invite?c=AbCdEfGhIjKlMnOpQrStUv&u=https%3A%2F%2Fconduit.example.com%3A18790")!

    private func exchange(_ status: Int, _ body: String) async throws -> InviteExchange.Granted {
        InviteStub.answer = (status, body)
        InviteStub.seen = nil
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [InviteStub.self]
        return try await InviteExchange(configuration: configuration)(invite)
    }

    private func failure(_ status: Int, _ body: String) async -> InviteExchange.Failure? {
        do {
            _ = try await exchange(status, body)
            return nil
        } catch { return error as? InviteExchange.Failure }
    }

    func testTheCodeIsExchangedForTheToken() async throws {
        let granted = try await exchange(200, #"{"token":"tok","principal":"m_alice","name":"Alice"}"#)
        XCTAssertEqual(granted, .init(token: "tok", name: "Alice"))
        let request = try XCTUnwrap(InviteStub.seen)
        XCTAssertEqual(request.httpMethod, "POST")
        // In the body, never in an address that a log would keep.
        XCTAssertEqual(request.url?.absoluteString, "https://conduit.example.com:18790/api/invite")
        XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
    }

    func testRefusals() async {
        let used = await failure(401, #"{"code":"invalid_invite"}"#)
        XCTAssertEqual(used, .spent)
        let old = await failure(404, "404 page not found")
        XCTAssertEqual(old, .unsupported)
        let empty = await failure(200, #"{"token":""}"#)
        XCTAssertEqual(empty, .unsupported)
        let moved = await failure(307, "")
        XCTAssertEqual(moved, .unsupported)
    }

    @MainActor func testTheSettingsItMakes() {
        let pin = String(repeating: "ab", count: 32)
        let pinned = GatewayInvite(text: "aegis://invite?c=AbCdEfGhIjKlMnOpQrStUv&p=\(pin)&u=https%3A%2F%2Fconduit.example.com")!
        let endpoint = AppModel.endpoint(of: pinned)
        XCTAssertEqual(endpoint.pinnedFingerprint, pin)
        XCTAssertFalse(endpoint.useTailnet)
        XCTAssertFalse(endpoint.isCleartextOffDevice)
        let plain = GatewayInvite(text: "aegis://invite?c=AbCdEfGhIjKlMnOpQrStUv&u=http%3A%2F%2Fconduit.example.com")!
        XCTAssertTrue(AppModel.endpoint(of: plain).isCleartextOffDevice)
    }
}

private final class InviteStub: URLProtocol {
    nonisolated(unsafe) static var answer = (200, "")
    nonisolated(unsafe) static var seen: URLRequest?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        Self.seen = request
        let response = HTTPURLResponse(url: request.url!, statusCode: Self.answer.0, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(Self.answer.1.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
