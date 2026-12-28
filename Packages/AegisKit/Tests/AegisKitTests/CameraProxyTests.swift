import AegisCore
import ImageIO
import XCTest
@testable import AegisKit

final class CameraProxyTests: XCTestCase {
    private func request(_ line: String, secret: String = "s3cret") -> CameraProxyRequest? {
        CameraProxyRequest(head: Data("\(line)\r\nHost: 127.0.0.1\r\nUser-Agent: test".utf8), secret: secret)
    }

    func testOnlyStreamFilesUnderTheSecretAreAnswered() {
        XCTAssertEqual(request("GET /s3cret/index.m3u8 HTTP/1.1")?.file, "index.m3u8")
        let segment = request("GET /s3cret/seg7.mp4?session=ab12&x=1 HTTP/1.1")
        XCTAssertEqual(segment?.file, "seg7.mp4")
        XCTAssertEqual(segment?.query, "session=ab12&x=1")
        XCTAssertEqual(request("HEAD /s3cret/init.mp4 HTTP/1.1")?.headOnly, true)

        XCTAssertNil(request("GET /other/index.m3u8 HTTP/1.1"), "wrong secret")
        XCTAssertNil(request("GET /index.m3u8 HTTP/1.1"))
        XCTAssertNil(request("GET /s3cret/ HTTP/1.1"))
        XCTAssertNil(request("GET /s3cret/../status HTTP/1.1"))
        XCTAssertNil(request("GET /s3cret/a/b.mp4 HTTP/1.1"))
        XCTAssertNil(request("GET /s3cret/%2e%2e HTTP/1.1"))
        XCTAssertNil(request("POST /s3cret/index.m3u8 HTTP/1.1"))
        XCTAssertNil(request("GET /s3cret/index.m3u8"))
        XCTAssertNil(request("GET /s3cret/index.m3u8?a=b c HTTP/1.1"))
        XCTAssertNil(request("GET /s3cret/index.m3u8?a=/etc HTTP/1.1"))
        XCTAssertNil(CameraProxyRequest(head: Data([0xFF, 0xFE]), secret: "s3cret"))
    }

    func testLiveFileNames() {
        XCTAssertTrue(CameraLiveFile.isValid("index.m3u8"))
        XCTAssertTrue(CameraLiveFile.isValid("main_seg12.mp4"))
        XCTAssertFalse(CameraLiveFile.isValid(""))
        XCTAssertFalse(CameraLiveFile.isValid(".hidden"))
        XCTAssertFalse(CameraLiveFile.isValid("a..b"))
        XCTAssertFalse(CameraLiveFile.isValid("a/b"))
        XCTAssertFalse(CameraLiveFile.isValid("a b"))
    }

    /// Collects what the proxy reported.
    private final class Seen: @unchecked Sendable {
        private let lock = NSLock()
        private var asked: [String] = []
        private var failures: [CameraFailure] = []
        func ask(_ file: String) { lock.withLock { asked.append(file) } }
        func fail(_ failure: CameraFailure) { lock.withLock { failures.append(failure) } }
        var files: [String] { lock.withLock { asked } }
        var reasons: [CameraFailure] { lock.withLock { failures } }
    }

    func testThePlayerIsServedThroughTheProxy() async throws {
        let seen = Seen()
        let proxy = CameraStreamProxy(
            fetch: { file, query in
                seen.ask(query.map { "\(file)?\($0)" } ?? file)
                switch file {
                case "index.m3u8":
                    return CameraLiveResponse(
                        status: 200, contentType: "application/vnd.apple.mpegurl", retryAfter: false,
                        body: Data("#EXTM3U\n".utf8))
                case "busy.m3u8":
                    return CameraLiveResponse(status: 503, contentType: "text/plain", retryAfter: true, body: Data("no".utf8))
                default:
                    throw CameraFailure.notConnected
                }
            },
            onFailure: { seen.fail($0) })
        let playlist = try await proxy.start()
        defer { proxy.stop() }
        XCTAssertEqual(playlist.host, "127.0.0.1")
        XCTAssertEqual(playlist.lastPathComponent, "index.m3u8")

        let session = URLSession(configuration: .ephemeral)
        let (body, response) = try await session.data(from: playlist)
        let http = try XCTUnwrap(response as? HTTPURLResponse)
        XCTAssertEqual(http.statusCode, 200)
        XCTAssertEqual(http.value(forHTTPHeaderField: "Content-Type"), "application/vnd.apple.mpegurl")
        XCTAssertEqual(String(decoding: body, as: UTF8.self), "#EXTM3U\n")

        // A file beside the playlist, with its query passed on.
        let sibling = try XCTUnwrap(URL(string: "busy.m3u8?v=2", relativeTo: playlist))
        let (refused, busy) = try await session.data(from: sibling)
        XCTAssertEqual((busy as? HTTPURLResponse)?.statusCode, 503)
        XCTAssertTrue(refused.isEmpty, "the gateway's error text is not passed on")

        // The gateway could not be asked: the player gets a 502.
        let (_, gone) = try await session.data(from: try XCTUnwrap(URL(string: "seg1.mp4", relativeTo: playlist)))
        XCTAssertEqual((gone as? HTTPURLResponse)?.statusCode, 502)

        // Without the secret nothing is fetched.
        var parts = try XCTUnwrap(URLComponents(url: playlist, resolvingAgainstBaseURL: false))
        parts.path = "/guess/index.m3u8"
        let (_, denied) = try await session.data(from: try XCTUnwrap(parts.url))
        XCTAssertEqual((denied as? HTTPURLResponse)?.statusCode, 404)

        XCTAssertEqual(seen.files, ["index.m3u8", "busy.m3u8?v=2", "seg1.mp4"])
        XCTAssertEqual(seen.reasons, [.busy, .notConnected])
    }
}

/// Answers the camera routes without a network.
final class CameraStubProtocol: URLProtocol {
    struct Answer {
        var status: Int
        var headers: [String: String] = [:]
        var body = Data()
    }

    nonisolated(unsafe) static var answers: [String: Answer] = [:]
    nonisolated(unsafe) static var requests: [URLRequest] = []
    static let lock = NSLock()

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let key = (request.url?.path ?? "") + (request.url?.query.map { "?\($0)" } ?? "")
        let answer = Self.lock.withLock { () -> Answer in
            Self.requests.append(request)
            return Self.answers[key] ?? Answer(status: 404)
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: answer.status, httpVersion: "HTTP/1.1", headerFields: answer.headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: answer.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

final class CameraAPITests: XCTestCase {
    private var api: MediaAPI!

    override func setUp() {
        CameraStubProtocol.lock.withLock {
            CameraStubProtocol.answers = [:]
            CameraStubProtocol.requests = []
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [CameraStubProtocol.self]
        api = MediaAPI(
            endpoint: Endpoint(baseURL: "https://gateway.example.com", useTailnet: false),
            token: "test-token", session: URLSession(configuration: configuration))
    }

    private func answer(_ path: String, _ answer: CameraStubProtocol.Answer) {
        CameraStubProtocol.lock.withLock { CameraStubProtocol.answers[path] = answer }
    }

    private func failure<T>(_ work: () async throws -> T) async -> CameraFailure? {
        do {
            _ = try await work()
            return nil
        } catch {
            return error as? CameraFailure
        }
    }

    func testListAndSnapshotCarryTheToken() async throws {
        answer("/api/cameras", .init(status: 200, body: Data(#"{"cameras":[{"id":"cam-1","name":"Front door","state":"CONNECTED","online":true}]}"#.utf8)))
        answer("/api/cameras/cam-1/snapshot", .init(status: 200, headers: ["Content-Type": "image/jpeg"], body: Data([0xFF, 0xD8, 0xFF])))

        let cameras = try await api.cameras()
        XCTAssertEqual(cameras, [CameraInfo(id: "cam-1", name: "Front door")])
        let picture = try await api.cameraSnapshot(id: "cam-1")
        XCTAssertEqual(picture, Data([0xFF, 0xD8, 0xFF]))

        let requests = CameraStubProtocol.lock.withLock { CameraStubProtocol.requests }
        XCTAssertEqual(requests.count, 2)
        for request in requests {
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-token")
            XCTAssertNil(request.url?.query, "the token never goes into the address")
        }
    }

    func testATileAsksForTheLastPictureAndItsSize() async throws {
        answer("/api/cameras?stale=1", .init(status: 200, body: Data(#"{"cameras":[],"console":{"ok":false}}"#.utf8)))
        answer("/api/cameras/cam-1/snapshot?stale=1&width=640", .init(
            status: 200, headers: ["Content-Type": "image/jpeg", "X-Camera-Age": "90000", "X-Camera-State": "rate_limited"],
            body: Data([0xFF, 0xD8, 0xFF])))
        let listing = try await api.cameraListing()
        XCTAssertFalse(listing.console.ok)
        let picture = try await api.cameraPicture(id: "cam-1", width: 640)
        XCTAssertEqual(picture.state, "rate_limited")
        XCTAssertEqual(picture.takenAt.timeIntervalSinceNow, -90, accuracy: 5)
        let queries = CameraStubProtocol.lock.withLock { CameraStubProtocol.requests.map { $0.url?.query } }
        XCTAssertEqual(queries, ["stale=1", "stale=1&width=640"])
    }

    @MainActor
    func testPicturesAreKeptUntilTheGatewayChanges() {
        let hub = CameraHub()
        hub.belongs(to: 1)
        let shot = hub.shot("cam-1")
        hub.belongs(to: 1)
        XCTAssertTrue(hub.shot("cam-1") === shot)
        hub.cameras = ["cam-1": CameraInfo(id: "cam-1", name: "A")]
        hub.belongs(to: 2)
        XCTAssertFalse(hub.shot("cam-1") === shot, "another gateway's pictures are not shown")
        XCTAssertTrue(hub.cameras.isEmpty)
    }

    func testRefusalsBecomeReasons() async {
        // No route at all: a gateway older than cameras.
        let old = await failure { try await self.api.cameras() }
        XCTAssertEqual(old, .unsupported)

        answer("/api/cameras", .init(status: 503))
        let off = await failure { try await self.api.cameras() }
        XCTAssertEqual(off, .unsupported)

        answer("/api/cameras/cam-1/snapshot", .init(status: 409))
        let offline = await failure { try await self.api.cameraSnapshot(id: "cam-1") }
        XCTAssertEqual(offline, .offline)
        let unknown = await failure { try await self.api.cameraSnapshot(id: "cam-2") }
        XCTAssertEqual(unknown, .unknownCamera)

        // An id that is not an id is never sent.
        let before = CameraStubProtocol.lock.withLock { CameraStubProtocol.requests.count }
        let bad = await failure { try await self.api.cameraSnapshot(id: "../status") }
        XCTAssertEqual(bad, .unknownCamera)
        XCTAssertEqual(CameraStubProtocol.lock.withLock { CameraStubProtocol.requests.count }, before)
    }

    func testLiveFilesKeepTheirStatusAndQuery() async throws {
        answer("/api/cameras/cam-1/live/index.m3u8", .init(status: 200, headers: ["Content-Type": "application/vnd.apple.mpegurl"], body: Data("#EXTM3U".utf8)))
        answer("/api/cameras/cam-1/live/seg1.mp4?session=ab", .init(status: 200, headers: ["Content-Type": "video/mp4"], body: Data([1, 2, 3])))
        answer("/api/cameras/cam-9/live/index.m3u8", .init(status: 503, headers: ["Retry-After": "5"]))

        let playlist = try await api.cameraLive(id: "cam-1", file: "index.m3u8", query: nil)
        XCTAssertEqual(playlist.status, 200)
        XCTAssertEqual(playlist.contentType, "application/vnd.apple.mpegurl")
        let segment = try await api.cameraLive(id: "cam-1", file: "seg1.mp4", query: "session=ab")
        XCTAssertEqual(segment.body, Data([1, 2, 3]))
        let busy = try await api.cameraLive(id: "cam-9", file: "index.m3u8", query: nil)
        XCTAssertEqual(busy.status, 503)
        XCTAssertTrue(busy.retryAfter)

        let bad = await failure { try await self.api.cameraLive(id: "cam-1", file: "../../status", query: nil) }
        XCTAssertEqual(bad, .unknownCamera)
    }
}

final class CameraThumbnailTests: XCTestCase {
    func testAPictureIsScaledDownToFit() throws {
        let big = DemoCameras.snapshot("demo-front-door")
        let small = try XCTUnwrap(CameraThumbnail.jpeg(from: big, maxPixel: 200, byteLimit: 40_000))
        XCTAssertEqual(Array(small.prefix(2)), [0xFF, 0xD8])
        XCTAssertLessThanOrEqual(small.count, 40_000)
        let source = try XCTUnwrap(CGImageSourceCreateWithData(small as CFData, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertLessThanOrEqual(max(image.width, image.height), 200)
    }

    func testWhatIsNotAPictureIsRefused() {
        XCTAssertNil(CameraThumbnail.jpeg(from: Data("not a picture".utf8), maxPixel: 200, byteLimit: 40_000))
        // A limit nothing fits under.
        XCTAssertNil(CameraThumbnail.jpeg(from: DemoCameras.snapshot("demo-front-door"), maxPixel: 200, byteLimit: 10))
    }
}
