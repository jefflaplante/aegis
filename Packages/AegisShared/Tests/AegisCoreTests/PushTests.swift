import XCTest
@testable import AegisCore

final class PushTests: XCTestCase {
    func testPushIsDeclaredOnlyWhereOffered() {
        XCTAssertEqual(PushNegotiation.capabilities(["a"], supports: nil), ["a"])
        XCTAssertEqual(PushNegotiation.capabilities(["a"], supports: ["threads.v1"]), ["a"])
        XCTAssertEqual(PushNegotiation.capabilities(["a"], supports: ["push.v1"]), ["a", "push.v1"])
        XCTAssertEqual(PushNegotiation.capabilities(["push.v1"], supports: ["push.v1"]), ["push.v1"])
    }

    func testEnvironmentFromProfile() {
        func profile(_ body: String) -> Data {
            Data(("\u{30}\u{82}garbage<?xml?><plist><dict>" + body + "</dict></plist>trailer").utf8)
        }
        XCTAssertEqual(PushEnvironment.from(provisioningProfile: nil), .production)
        XCTAssertEqual(PushEnvironment.from(provisioningProfile: profile(
            "<key>aps-environment</key>\n\t\t<string>development</string>")), .sandbox)
        XCTAssertEqual(PushEnvironment.from(provisioningProfile: profile(
            "<key>aps-environment</key><string>production</string>")), .production)
        XCTAssertNil(PushEnvironment.from(provisioningProfile: profile("<key>other</key><string>x</string>")))
        XCTAssertNil(PushEnvironment.from(provisioningProfile: profile(
            "<key>aps-environment</key><true/><key>x</key><string>development</string>")))
    }

    func testUnregisterFrame() throws {
        let data = try JSONEncoder().encode(PushUnregisterOut(requestID: "push-1", deviceID: "d-1"))
        XCTAssertEqual(
            try JSONDecoder().decode([String: String].self, from: data),
            ["type": "push_unregister", "request_id": "push-1", "device_id": "d-1"])
    }

    /// Every kind the gateway may name has its words in the app.
    func testEveryKindHasWords() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        let words = try String(contentsOf: root.appendingPathComponent("Apps/iOS/en.lproj/Localizable.strings"), encoding: .utf8)
        for kind in PushKind.allCases {
            for part in ["TITLE", "BODY"] {
                XCTAssertTrue(words.contains("\"PUSH_\(kind.rawValue.uppercased())_\(part)\" = "), "\(kind) \(part)")
            }
        }
        XCTAssertTrue(PushKind.known.keys.allSatisfy { PushKind.switches.map(\.rawValue).contains($0) })
    }

    func testTokenHex() {
        XCTAssertEqual(PushToken.hex(Data([0x00, 0xab, 0x0f])), "00ab0f")
    }

    func testPayloadFromUserInfo() {
        let info: [AnyHashable: Any] = ["aps": ["category": "APPROVAL"], "c": ["v": 1, "k": "approval", "n": "0123abcd"]]
        XCTAssertEqual(PushPayload(userInfo: info), PushPayload(kind: .approval, nid: "0123abcd"))
        XCTAssertEqual(PushPayload(userInfo: ["c": ["v": 1, "k": "test"]]), PushPayload(kind: .test, nid: ""))
        XCTAssertEqual(PushPayload(userInfo: ["c": ["k": "reply", "n": "../x"]])?.nid, "")
        XCTAssertEqual(PushPayload(userInfo: ["c": ["k": "reminder", "n": "ab"]]), PushPayload(kind: .reminder, nid: "ab"))
        XCTAssertNil(PushPayload(userInfo: ["c": ["k": "unknown"]]))
        XCTAssertNil(PushPayload(userInfo: ["water": true]))
    }

    func testInstallID() {
        XCTAssertTrue(PushInstallID.isValid(PushInstallID.make()))
        XCTAssertFalse(PushInstallID.isValid("short"))
        XCTAssertFalse(PushInstallID.isValid("has space in it"))
    }

    func testRegistrarSendsOncePerConnectionAndOnChange() {
        var r = PushRegistrar()
        let a = PushRegistrar.Facts(token: "aa", authorized: true)
        XCTAssertFalse(r.shouldSend(nil))
        XCTAssertTrue(r.shouldSend(a))
        XCTAssertFalse(r.shouldSend(a))
        XCTAssertTrue(r.shouldSend(PushRegistrar.Facts(token: "aa", authorized: false)))
        r.connected()
        XCTAssertTrue(r.shouldSend(a))
    }

    func testRegisterEncodes() throws {
        let frame = PushRegisterOut(requestID: "r1", deviceID: "install-1", platform: "ios", topic: "com.example.aegis.ios",
                                    environment: .sandbox, token: "ab", authorized: true)
        let json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(frame)) as? [String: Any]
        XCTAssertEqual(json?["type"] as? String, "push_register")
        XCTAssertEqual(json?["request_id"] as? String, "r1")
        XCTAssertEqual(json?["device_id"] as? String, "install-1")
        XCTAssertEqual(json?["environment"] as? String, "sandbox")
        XCTAssertEqual(json?["authorized"] as? Bool, true)
        XCTAssertNil(json?["device_name"])
        let presence = try JSONSerialization.jsonObject(with: JSONEncoder().encode(PushPresenceOut(active: false))) as? [String: Any]
        XCTAssertEqual(presence?["state"] as? String, "inactive")
    }

    func testFramesDecode() throws {
        let result = try WireCodec.decode(Data(#"{"type":"push_result","request_id":"r1","ok":false,"code":"unsupported_topic"}"#.utf8))
        XCTAssertEqual(result, .pushResult(PushResultIn(requestID: "r1", ok: false, code: "unsupported_topic")))
        let resolved = try WireCodec.decode(Data(#"{"type":"push_resolved","request_id":"r2","found":true,"kind":"reply","thread_id":"t-1"}"#.utf8))
        XCTAssertEqual(resolved, .pushResolved(PushResolvedIn(requestID: "r2", found: true, kind: "reply", threadID: "t-1")))
        XCTAssertEqual(PushResultText.describe(PushResultIn(requestID: "", ok: false, code: "rate_limited")),
                       "Too many tries. Wait a while and try again.")
    }
}
