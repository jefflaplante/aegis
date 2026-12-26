import XCTest
@testable import AegisCore

final class CameraTests: XCTestCase {
    private func node(_ json: String) throws -> SceneNode {
        let value = try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
        return try XCTUnwrap(SceneNode(value))
    }

    func testCameraNodeIsReadFromTheScene() throws {
        let spec = try XCTUnwrap(CameraNodeSpec(try node(
            #"{"type": "camera", "camera": "cam0000000000000000000001", "label": " Front door ", "refresh_seconds": 30}"#)))
        XCTAssertEqual(spec, CameraNodeSpec(camera: "cam0000000000000000000001", label: "Front door", refresh: 30))

        // Without a label or an interval: the camera's own name and the default.
        let bare = try XCTUnwrap(CameraNodeSpec(try node(#"{"type": "camera", "camera": "cam-1", "label": "  "}"#)))
        XCTAssertNil(bare.label)
        XCTAssertEqual(bare.refresh, CameraNodeSpec.defaultRefresh)
    }

    func testCameraNodeWithoutAUsableIDIsRefused() throws {
        XCTAssertNil(CameraNodeSpec(try node(#"{"type": "camera"}"#)))
        XCTAssertNil(CameraNodeSpec(try node(#"{"type": "camera", "camera": ""}"#)))
        // The id goes into a request path.
        XCTAssertNil(CameraNodeSpec(try node(#"{"type": "camera", "camera": "../status"}"#)))
        XCTAssertNil(CameraNodeSpec(try node(#"{"type": "camera", "camera": "a/b"}"#)))
        XCTAssertNil(CameraNodeSpec(try node(#"{"type": "camera", "camera": "a b"}"#)))
        XCTAssertNil(CameraNodeSpec(try node(##"{"type": "camera", "camera": "a?x=1#y"}"##)))
        XCTAssertNil(CameraNodeSpec(try node(#"{"type": "image", "camera": "cam-1"}"#)))
        XCTAssertFalse(CameraID.isValid(String(repeating: "a", count: 65)))
        XCTAssertTrue(CameraID.isValid(String(repeating: "a", count: 64)))
    }

    func testRefreshIntervalIsBounded() throws {
        func refresh(_ value: String) throws -> Double {
            try XCTUnwrap(CameraNodeSpec(try node(#"{"type": "camera", "camera": "cam-1", "refresh_seconds": \#(value)}"#))).refresh
        }
        XCTAssertEqual(try refresh("0"), 2)
        XCTAssertEqual(try refresh("-5"), 2)
        XCTAssertEqual(try refresh("2.5"), 2.5)
        XCTAssertEqual(try refresh("86400"), 3600)
    }

    func testCameraListIsLenient() throws {
        let list = try CameraInfo.list(from: Data(#"""
        {"cameras": [
          {"id": "cam-1", "name": "Front door", "state": "CONNECTED", "online": true, "model": "x"},
          {"id": "cam-2", "name": "Driveway", "state": "DISCONNECTED"},
          {"id": "cam-3", "state": "CONNECTED"},
          {"id": "not/an id", "name": "Dropped"},
          {"name": "No id"}
        ], "later": 1}
        """#.utf8))
        XCTAssertEqual(list.map(\.id), ["cam-1", "cam-2", "cam-3"])
        XCTAssertTrue(list[0].online)
        XCTAssertFalse(list[1].online, "online falls back to the state")
        XCTAssertTrue(list[2].online)
        XCTAssertEqual(list[2].name, "")
        XCTAssertEqual(try CameraInfo.list(from: Data("{}".utf8)), [])
        XCTAssertThrowsError(try CameraInfo.list(from: Data("nope".utf8)))
    }

    func testStatusesBecomeReasons() {
        XCTAssertEqual(CameraFailure(status: 404), .unknownCamera)
        XCTAssertEqual(CameraFailure(status: 409), .offline)
        XCTAssertEqual(CameraFailure(status: 502), .upstream)
        XCTAssertEqual(CameraFailure(status: 403), .forbidden)
        XCTAssertEqual(CameraFailure(status: 401), .forbidden)
        // 503 with Retry-After: the stream cap. Without: no cameras here.
        XCTAssertEqual(CameraFailure(status: 503, retryAfter: true), .busy)
        XCTAssertEqual(CameraFailure(status: 503), .unsupported)
        XCTAssertEqual(CameraFailure(status: 500), .other("The gateway answered 500."))

        // What is worth asking for again.
        for failure in [CameraFailure.offline, .busy, .upstream, .notConnected, .other("x")] {
            XCTAssertTrue(failure.retries, "\(failure)")
        }
        for failure in [CameraFailure.unsupported, .forbidden, .unknownCamera] {
            XCTAssertFalse(failure.retries, "\(failure)")
        }
        XCTAssertEqual(CameraFailure.offline.title, "Camera offline")
        XCTAssertFalse(CameraFailure.unsupported.message.isEmpty)
    }

    func testSupportNeedsTheGatewayToSaySo() {
        XCTAssertFalse(CameraSupport.available(supports: nil))
        XCTAssertFalse(CameraSupport.available(supports: ["threads.v1"]))
        XCTAssertTrue(CameraSupport.available(supports: ["threads.v1", "cameras.v1"]))
        XCTAssertTrue(Capability.declared.contains(Capability.camerasV1))
    }

    func testAFailingCameraIsAskedLessOften() {
        XCTAssertEqual(CameraRefresh.wait(interval: 10, failures: 0), 10)
        XCTAssertEqual(CameraRefresh.wait(interval: 10, failures: 1), 20)
        XCTAssertEqual(CameraRefresh.wait(interval: 10, failures: 2), 40)
        XCTAssertEqual(CameraRefresh.wait(interval: 10, failures: 9), 60, "never beyond a minute")
        XCTAssertEqual(CameraRefresh.wait(interval: 2, failures: 1), 5, "at least five seconds between failures")
        XCTAssertEqual(CameraRefresh.wait(interval: 600, failures: 3), 600, "a slow tile keeps its own pace")
    }

    func testOnlyATileSomebodyCanSeeFetches() {
        XCTAssertTrue(CameraRefresh.fetches(onScreen: true, pageInView: true, appShowing: true, liveOpen: false))
        XCTAssertFalse(
            CameraRefresh.fetches(onScreen: true, pageInView: false, appShowing: true, liveOpen: false),
            "a tile on a home page that is scrolled away has appeared, and still fetches nothing")
        XCTAssertFalse(CameraRefresh.fetches(onScreen: false, pageInView: true, appShowing: true, liveOpen: false))
        XCTAssertFalse(CameraRefresh.fetches(onScreen: true, pageInView: true, appShowing: false, liveOpen: false))
        XCTAssertFalse(CameraRefresh.fetches(onScreen: true, pageInView: true, appShowing: true, liveOpen: true))
        XCTAssertTrue(
            CameraRefresh.fetches(onScreen: true, pageInView: false, appShowing: true, liveOpen: false, hasPicture: false),
            "its first picture, so the page shows one when it is arrived at")
        XCTAssertFalse(
            CameraRefresh.fetches(onScreen: true, pageInView: false, appShowing: false, liveOpen: false, hasPicture: false))
    }

    func testTheCaptionGoesByTheAgeOfThePictureShown() {
        let fetched = Date(timeIntervalSinceReferenceDate: 1_000_000)
        func caption(after seconds: Double, interval: Double = 10) -> CameraCaption? {
            CameraCaption.showing(fetchedAt: fetched, now: fetched.addingTimeInterval(seconds), interval: interval)
        }
        XCTAssertNil(CameraCaption.showing(fetchedAt: nil, now: fetched, interval: 10), "no picture, no caption")
        XCTAssertEqual(caption(after: 0), .live)
        XCTAssertEqual(caption(after: 12), .live, "the next picture is on its way")
        XCTAssertEqual(caption(after: 25), .live)
        // Back on its page after three minutes away: the old picture is
        // still the one shown, and the caption says so.
        XCTAssertEqual(caption(after: 180), .aged("3 min ago"))
        XCTAssertEqual(caption(after: 26), .aged("26 s ago"), "late by more than a fetch takes")
        XCTAssertEqual(caption(after: 60), .aged("1 min ago"))
        XCTAssertEqual(caption(after: 2 * 3600 + 5), .aged("2 h ago"))
        XCTAssertEqual(caption(after: 3 * 86_400), .aged("3 d ago"))
        // A clock set back is no reason to call the picture old.
        XCTAssertEqual(caption(after: -30), .live)

        // A tile that fetches every half minute is live between fetches;
        // one that fetches every ten minutes says its picture's age after
        // the first minute and a quarter.
        XCTAssertEqual(caption(after: 40, interval: 30), .live)
        XCTAssertEqual(caption(after: 70, interval: 600), .live)
        XCTAssertEqual(caption(after: 300, interval: 600), .aged("5 min ago"))
        XCTAssertEqual(CameraCaption.currentFor(interval: 2), 17)
        XCTAssertEqual(CameraCaption.currentFor(interval: 3600), 75)

        XCTAssertEqual(CameraCaption.live.text, "Live ▸")
        XCTAssertEqual(CameraCaption.aged("3 min ago").text, "3 min ago ▸")
        XCTAssertEqual(CameraCaption.live.spoken, "Showing the current picture")
        XCTAssertEqual(CameraCaption.aged("3 min ago").spoken, "Showing a picture from 3 minutes ago")
        XCTAssertEqual(CameraCaption.aged("1 h ago").spoken, "Showing a picture from 1 hour ago")
        XCTAssertEqual(CameraCaption.aged("26 s ago").spoken, "Showing a picture from 26 seconds ago")
    }
}
