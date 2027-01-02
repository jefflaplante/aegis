import AegisCore
import CryptoKit
import Foundation
import Network
import XCTest
@testable import AegisKit

/// The local network route: what is tried, what is believed, and that the
/// token goes nowhere before the gateway has proven itself.
final class RouteResolverTests: XCTestCase {
    private static let id = "0123456789abcdef0123456789abcdef"
    private static let pin = String(repeating: "ab", count: 32)
    private let key = Curve25519.Signing.PrivateKey()
    private let wifi = NetworkReach(isSatisfied: true, isLocal: true, signature: "en0 192.0.2.1")
    private let cellular = NetworkReach(isSatisfied: true, isLocal: false, signature: "")

    private func endpoint(plain: Bool = false, route: RouteMode = .automatic, manual: String = "") -> Endpoint {
        var endpoint = Endpoint(baseURL: "https://conduit.example.ts.net", useTailnet: true)
        endpoint.allowPlainLAN = plain
        endpoint.route = route
        endpoint.lanAddress = manual
        return endpoint
    }

    private func offer(_ urls: [LANOffer.Address], key: Curve25519.Signing.PrivateKey? = nil) -> LANOffer {
        LANOffer(identityKey: GatewayProof.hex((key ?? self.key).publicKey.rawRepresentation), urls: urls)
    }

    private func details(_ urls: [LANOffer.Address], key: Curve25519.Signing.PrivateKey? = nil) -> LANDetails {
        LANDetails(gatewayID: Self.id, offer: offer(urls, key: key))!
    }

    private var both: LANDetails {
        details([
            .init(url: "https://192.168.7.10:18790", fingerprint: "SHA256:" + Self.pin),
            .init(url: "http://192.168.7.10:18789"),
        ])
    }

    private func resolver(
        _ known: LANDetails?, reach: NetworkReach? = nil, budget: TimeInterval = 1, hold: LANHold = LANHold(),
        prove: @escaping @Sendable (LANCandidate) async -> Bool
    ) -> RouteResolver {
        let network = reach ?? wifi
        return RouteResolver(
            reach: { network }, details: { _ in known }, prove: { candidate, _ in await prove(candidate) }, budget: budget, hold: hold)
    }

    // MARK: Settings

    func testSettingsFromBeforeDecodeUnchangedAndKeepPlainHTTPOff() throws {
        let saved = #"{"endpoint":{"baseURL":"https://conduit.example.ts.net","useTailnet":true,"pinnedFingerprint":"ab12"},"kiosk":true}"#
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data(saved.utf8))
        XCTAssertEqual(settings.endpoint.baseURL, "https://conduit.example.ts.net")
        XCTAssertEqual(settings.endpoint.pinnedFingerprint, "ab12")
        XCTAssertTrue(settings.kiosk)
        XCTAssertEqual(settings.endpoint.route, .automatic)
        XCTAssertFalse(settings.endpoint.allowPlainLAN)
        XCTAssertEqual(settings.endpoint.lanAddress, "")
        let again = try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(again, settings)
    }

    func testAnUnknownRouteModeLosesNothingElse() throws {
        let saved = #"{"endpoint":{"baseURL":"https://conduit.example.ts.net","route":"carrier-pigeon","allowPlainLAN":true}}"#
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data(saved.utf8))
        XCTAssertEqual(settings.endpoint.route, .automatic)
        XCTAssertTrue(settings.endpoint.allowPlainLAN)
    }

    /// What the identity, caches and records hang on does not know the route.
    @MainActor func testTheIdentityIsTheConfiguredAddresss() {
        let model = AppModel(store: SettingsStore(defaults: UserDefaults(suiteName: "route-\(UUID().uuidString)")!), token: nil)
        model.settings.endpoint = endpoint()
        let before = AppModel.identityDigest(endpoint: model.settings.endpoint.normalizedBase, token: "tok")
        model.activeRoute = LANCandidate(base: URL(string: "https://192.168.7.10:18790")!, pin: Self.pin).route
        XCTAssertEqual(AppModel.identityDigest(endpoint: model.settings.endpoint.normalizedBase, token: "tok"), before)
        XCTAssertEqual(model.dialledEndpoint.baseURL, "https://192.168.7.10:18790")
        XCTAssertFalse(model.usesNode)
        model.activeRoute = nil
        XCTAssertTrue(model.usesNode)
        XCTAssertEqual(model.dialledEndpoint, model.settings.endpoint)
    }

    // MARK: What is tried

    private func tried(_ endpoint: Endpoint, _ known: LANDetails?, _ reach: NetworkReach) -> [String] {
        LANPlan.candidates(endpoint: endpoint, details: known, reach: reach).map(\.base.absoluteString)
    }

    func testPlainHTTPOnlyWithTheSwitchAndAfterHTTPS() {
        XCTAssertEqual(tried(endpoint(), both, wifi), ["https://192.168.7.10:18790"])
        XCTAssertEqual(tried(endpoint(plain: true), both, wifi), ["https://192.168.7.10:18790", "http://192.168.7.10:18789"])
    }

    func testNothingIsTriedWhereItShouldNotBe() {
        XCTAssertEqual(tried(endpoint(plain: true), both, cellular), [])
        XCTAssertEqual(tried(endpoint(plain: true, route: .tailnetOnly), both, wifi), [])
        XCTAssertEqual(tried(endpoint(plain: true), nil, wifi), [])
        var off = endpoint(plain: true)
        off.useTailnet = false
        XCTAssertEqual(tried(off, both, wifi), [])
    }

    func testPlainHTTPOnlyToAPrivateAddress() {
        let known = details(["203.0.113.9", "gateway.example.com", "100.64.0.9", "[fd7a:115c:a1e0::9]", "10.0.0.9", "172.16.0.9", "[fd12::9]", "gateway.local"]
            .map { .init(url: "http://\($0):18789") })
        XCTAssertEqual(
            tried(endpoint(plain: true), known, wifi),
            ["http://10.0.0.9:18789", "http://172.16.0.9:18789", "http://[fd12::9]:18789", "http://gateway.local:18789"])
    }

    func testAManualAddressIsHeldToTheLearnedCertificate() {
        let found = LANPlan.candidates(endpoint: endpoint(manual: "https://192.168.7.99:443"), details: both, reach: wifi)
        XCTAssertEqual(found.first, LANCandidate(base: URL(string: "https://192.168.7.99:443")!, pin: Self.pin))
        // Nothing was learned: there is no key to hold it to.
        XCTAssertEqual(tried(endpoint(manual: "https://192.168.7.99"), nil, wifi), [])
        XCTAssertEqual(tried(endpoint(manual: "http://192.168.7.99"), both, wifi), ["https://192.168.7.10:18790"])
    }

    // MARK: What is believed

    func testOnlyAProvenConnectionTeaches() {
        func believes(_ kind: GatewayRoute, _ url: String) -> Bool {
            LANDetails.believes(DialRoute(kind: kind, endpoint: Endpoint(baseURL: url)))
        }
        XCTAssertTrue(believes(.tailnet, "https://conduit.example.ts.net"))
        XCTAssertTrue(believes(.tailnet, "http://conduit.example.ts.net:18789"))
        XCTAssertTrue(believes(.tailnet, "http://100.101.102.103:18789"))
        XCTAssertTrue(believes(.direct, "https://conduit.example.com"))
        XCTAssertTrue(believes(.lan(encrypted: true), "https://192.168.7.10:18790"))
        XCTAssertFalse(believes(.lan(encrypted: false), "http://192.168.7.10:18789"))
        XCTAssertFalse(believes(.direct, "http://192.168.7.10:18789"))
        // The node passes these on to the system network, unencrypted.
        XCTAssertFalse(believes(.tailnet, "http://192.168.7.10:18789"))
        XCTAssertFalse(believes(.tailnet, "http://conduit:18789"))
    }

    func testAPlainConnectionChangesNothingLearned() {
        let store = LANStore(defaults: nil)
        let info = GatewayInfo(assistantName: "A", gatewayID: Self.id, lan: offer([.init(url: "https://192.168.7.10:1", fingerprint: Self.pin)]))
        let tailnet = DialRoute(kind: .tailnet, endpoint: endpoint())
        XCTAssertTrue(store.learn(info, over: tailnet, configured: endpoint()))
        let plain = DialRoute(kind: .lan(encrypted: false), endpoint: Endpoint(baseURL: "http://192.168.7.10:2"))
        let other = GatewayInfo(assistantName: "A", gatewayID: Self.id, lan: offer([], key: .init()))
        XCTAssertFalse(store.learn(other, over: plain, configured: endpoint()))
        XCTAssertFalse(store.learn(GatewayInfo(assistantName: "A"), over: plain, configured: endpoint()))
        XCTAssertEqual(store.details(for: endpoint())?.addresses.first?.url, "https://192.168.7.10:1")
        // Another gateway has its own, and one that stops offering is forgotten.
        XCTAssertNil(store.details(for: Endpoint(baseURL: "https://other.example.ts.net")))
        XCTAssertTrue(store.learn(GatewayInfo(assistantName: "A", gatewayID: Self.id), over: tailnet, configured: endpoint()))
        XCTAssertNil(store.details(for: endpoint()))
    }

    func testWhatIsLearnedIsKept() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "lan-\(UUID().uuidString)"))
        let info = GatewayInfo(assistantName: "A", gatewayID: Self.id, lan: offer([.init(url: "http://192.168.7.10:1")]))
        LANStore(defaults: defaults).learn(info, over: DialRoute(kind: .tailnet, endpoint: endpoint()), configured: endpoint())
        XCTAssertEqual(LANStore(defaults: defaults).details(for: endpoint())?.gatewayID, Self.id)
    }

    func testAnAddressWithABrokenPinIsDroppedNotTrusted() {
        let known = details([.init(url: "https://192.168.7.10:1", fingerprint: "SHA256:12"), .init(url: "nonsense")])
        XCTAssertEqual(known.addresses, [])
        XCTAssertNil(LANDetails(gatewayID: Self.id, offer: LANOffer(identityKey: "abcd", urls: [])))
        XCTAssertNil(LANDetails(gatewayID: nil, offer: offer([])))
    }

    func testTheFrameIsRead() throws {
        let frame = #"{"type":"gateway_info","assistant_name":"A","gateway_id":"x","lan":{"identity_key":"00","urls":[{"url":"https://192.0.2.10:18790","fingerprint":"SHA256:ab"},{"url":"http://192.0.2.10:18789"}]}}"#
        guard case .gatewayInfo(let info) = try WireCodec.decode(Data(frame.utf8)) else { return XCTFail() }
        XCTAssertEqual(info.lan?.urls.count, 2)
        XCTAssertEqual(info.lan?.urls.first?.fingerprint, "SHA256:ab")
        // One it cannot read costs the offer, not the frame.
        guard case .gatewayInfo(let odd) = try WireCodec.decode(Data(#"{"type":"gateway_info","assistant_name":"A","lan":7}"#.utf8)) else { return XCTFail() }
        XCTAssertNil(odd.lan)
        XCTAssertEqual(odd.assistantName, "A")
    }

    // MARK: The choice

    func testHTTPSWinsOverAFasterPlainAnswer() async {
        let route = await resolver(both) { candidate in
            if candidate.encrypted { try? await Task.sleep(nanoseconds: 150_000_000) }
            return true
        }.lan(for: endpoint(plain: true))
        XCTAssertEqual(route?.kind, .lan(encrypted: true))
        XCTAssertEqual(route?.endpoint.pinnedFingerprint, Self.pin)
    }

    func testPlainIsTakenWhenHTTPSFailsOrHangs() async {
        let failed = await resolver(both) { !$0.encrypted }.lan(for: endpoint(plain: true))
        XCTAssertEqual(failed?.kind, .lan(encrypted: false))
        XCTAssertEqual(failed?.endpoint.pinnedFingerprint, "")
        let hung = await resolver(both, budget: 0.2) { candidate in
            if candidate.encrypted { try? await Task.sleep(nanoseconds: 20_000_000_000) }
            return !candidate.encrypted
        }.lan(for: endpoint(plain: true))
        XCTAssertEqual(hung?.kind, .lan(encrypted: false))
    }

    func testNoAnswerInTimeMeansTheTailnet() async {
        let began = Date()
        let route = await resolver(both, budget: 0.2) { _ in
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            return false
        }.lan(for: endpoint(plain: true))
        XCTAssertNil(route)
        XCTAssertLessThan(Date().timeIntervalSince(began), 2)
    }

    func testAFailedNetworkIsLeftAloneForAWhile() async {
        let clock = Clock()
        let hold = LANHold(now: { clock.now })
        let asked = Counter()
        let resolver = resolver(both, hold: hold) { _ in asked.add(); return false }
        _ = await resolver.lan(for: endpoint())
        _ = await resolver.lan(for: endpoint())
        XCTAssertEqual(asked.count, 1)
        clock.now += LANHold.first + 1
        _ = await resolver.lan(for: endpoint())
        XCTAssertEqual(asked.count, 2)
        clock.now += LANHold.first + 1 // now twice as long
        XCTAssertFalse(hold.allows(on: wifi.signature))
        XCTAssertTrue(hold.allows(on: "another network"))
        hold.ended(on: wifi.signature, lasted: LANHold.settled)
        XCTAssertTrue(hold.allows(on: wifi.signature))
        hold.ended(on: wifi.signature, lasted: 3)
        XCTAssertFalse(hold.allows(on: wifi.signature))
    }

    // MARK: The proof, against a server

    private func signed(_ request: StubGateway.Request, by key: Curve25519.Signing.PrivateKey, id: String = RouteResolverTests.id) -> StubGateway.Answer {
        struct Ask: Decodable { var nonce: String }
        guard let ask = try? JSONDecoder().decode(Ask.self, from: request.body), let nonce = GatewayProof.bytes(ask.nonce),
              let signature = try? key.signature(for: GatewayProof.message(gatewayID: id, nonce: nonce)) else { return .init(status: 400) }
        return .init(status: 200, body: #"{"gateway_id":"\#(id)","signature":"\#(GatewayProof.hex(signature))"}"#)
    }

    private func asks(_ server: StubGateway) async -> Bool {
        let known = details([.init(url: server.url)])
        return await GatewayProof.ask(LANCandidate(base: URL(string: server.url)!, pin: nil), details: known, timeout: 2)
    }

    func testTheRightKeyOnly() async throws {
        let key = self.key, wrong = Curve25519.Signing.PrivateKey()
        let good = try await StubGateway.start { self.signed($0, by: key) }
        let goodProves = await asks(good)
        XCTAssertTrue(goodProves)
        XCTAssertEqual(good.seen.first?.line, "POST /api/identity HTTP/1.1")
        let bad = try await StubGateway.start { self.signed($0, by: wrong) }
        let badProves = await asks(bad)
        XCTAssertFalse(badProves)
        let other = try await StubGateway.start { self.signed($0, by: key, id: String(repeating: "f", count: 32)) }
        let otherProves = await asks(other)
        XCTAssertFalse(otherProves)
        for server in [good, bad, other] { XCTAssertTrue(server.seen.allSatisfy { !$0.hasToken }) }
    }

    func testAReplayedAnswerIsRefusedAndNoncesDiffer() async throws {
        let key = self.key
        let first = Box<StubGateway.Answer?>(nil)
        let server = try await StubGateway.start { request in
            if let kept = first.value { return kept }
            let answer = self.signed(request, by: key)
            first.value = answer
            return answer
        }
        let once = await asks(server)
        let replayed = await asks(server)
        XCTAssertTrue(once)
        XCTAssertFalse(replayed)
        XCTAssertNotEqual(server.seen[0].body, server.seen[1].body)
    }

    func testARedirectIsNotFollowed() async throws {
        let key = self.key
        let target = try await StubGateway.start { self.signed($0, by: key) }
        let server = try await StubGateway.start { _ in .init(status: 307, location: target.url + "/api/identity") }
        let proves = await asks(server)
        XCTAssertFalse(proves)
        XCTAssertEqual(target.seen.count, 0)

        // Nor with the token, on a request or on the socket.
        let route = LANCandidate(base: URL(string: server.url)!, pin: nil).route
        let session = LANSession.make(for: route)
        var request = URLRequest(url: route.endpoint.apiURL("api/media/x")!)
        request.setValue("Bearer tok", forHTTPHeaderField: "Authorization")
        let (_, response) = try await session.data(for: request)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 307)
        let end = await socket(server)
        XCTAssertEqual(end, .ended(online: false))
        XCTAssertEqual(target.seen.count, 0)
    }

    // MARK: The connection

    private enum End: Equatable { case ended(online: Bool), terminal }

    private func socket(_ server: StubGateway) async -> End {
        let route = LANCandidate(base: URL(string: server.url)!, pin: nil).route
        let link = GatewayConnection(url: route.endpoint.webSocketURL!, token: "tok", session: LANSession.make(for: route), route: route.kind) { _ in
            ClientHello(client: "test", version: "0", capabilities: [])
        }
        link.start()
        defer { link.stop() }
        for await event in link.events {
            switch event {
            case .routeEnded(let online): return .ended(online: online != nil)
            case .state(.failed), .state(.retrying): return .terminal
            default: continue
            }
        }
        return .terminal
    }

    /// A refused token is final at the configured address only.
    func testARefusalOnTheLANIsNotFinal() async throws {
        for status in [401, 403, 500] {
            let server = try await StubGateway.start { _ in .init(status: status) }
            let end = await socket(server)
            XCTAssertEqual(end, .ended(online: false), "\(status)")
        }
    }

    // MARK: Uploads

    private func uploads(
        lan: StubGateway?, tailnet: StubGateway, fresh: Counter = Counter()
    ) -> (HealthSessions, AppSettings) {
        var settings = AppSettings()
        settings.endpoint = Endpoint(baseURL: tailnet.url, useTailnet: true)
        settings.endpoint.allowPlainLAN = true
        let known = lan.map { details([.init(url: $0.url)]) }
        let network = wifi
        let resolver = RouteResolver(reach: { network }, details: { _ in known })
        return (HealthSessions(resolver: resolver, node: { _, again in
            if again { fresh.add() }
            return .ephemeral
        }), settings)
    }

    private func upload(_ sessions: HealthSessions, _ settings: AppSettings) async throws -> Int? {
        let sent = try await sessions.send(settings) { way in
            var request = URLRequest(url: way.route.endpoint.apiURL("api/plugins/vitals/ingest")!)
            request.httpMethod = "POST"
            request.setValue("Bearer tok", forHTTPHeaderField: "Authorization")
            return try await way.session.upload(for: request, from: Data("{}".utf8))
        }
        return (sent.result.1 as? HTTPURLResponse)?.statusCode
    }

    func testAnUploadGoesOverTheLANOnceItIsProven() async throws {
        let key = self.key
        let lan = try await StubGateway.start { $0.line.contains("/identity") ? self.signed($0, by: key) : .init(status: 200) }
        let tailnet = try await StubGateway.start { _ in .init(status: 200) }
        let (sessions, settings) = uploads(lan: lan, tailnet: tailnet)
        _ = try await upload(sessions, settings)
        _ = try await upload(sessions, settings)
        XCTAssertEqual(tailnet.seen.count, 0)
        // Asked to prove itself before each, with no token on the question.
        XCTAssertEqual(lan.seen.map(\.hasToken), [false, true, false, true])
    }

    func testAnUploadNeverSendsTheTokenToAnImpostor() async throws {
        let wrong = Curve25519.Signing.PrivateKey()
        let lan = try await StubGateway.start { $0.line.contains("/identity") ? self.signed($0, by: wrong) : .init(status: 200) }
        let tailnet = try await StubGateway.start { _ in .init(status: 200) }
        let (sessions, settings) = uploads(lan: lan, tailnet: tailnet)
        let status = try await upload(sessions, settings)
        XCTAssertEqual(status, 200)
        XCTAssertEqual(tailnet.seen.count, 1)
        XCTAssertTrue(lan.seen.allSatisfy { !$0.hasToken })
    }

    func testARefusedUploadIsAskedAgainOverTheTailnet() async throws {
        let key = self.key
        for status in [401, 403, 302] {
            let lan = try await StubGateway.start { $0.line.contains("/identity") ? self.signed($0, by: key) : .init(status: status) }
            let tailnet = try await StubGateway.start { _ in .init(status: 200) }
            let fresh = Counter()
            let (sessions, settings) = uploads(lan: lan, tailnet: tailnet, fresh: fresh)
            let answer = try await upload(sessions, settings)
            XCTAssertEqual(answer, 200)
            XCTAssertEqual(tailnet.seen.count, 1)
            XCTAssertEqual(fresh.count, 0, "a LAN failure is not the node's")
        }
    }

    // MARK: A change of network

    func testWhatAChangeOfNetworkDoes() {
        func next(_ route: GatewayRoute?, _ state: ConnectionState, _ now: NetworkReach) -> RouteChange {
            RouteChange.next(route: route, connection: state, madeOn: wifi.signature, now: now)
        }
        let other = NetworkReach(isSatisfied: true, isLocal: true, signature: "en0 198.51.100.1")
        let none = NetworkReach(isSatisfied: false, isLocal: false, signature: "")
        for encrypted in [true, false] {
            XCTAssertEqual(next(.lan(encrypted: encrypted), .online, none), .connect)
            XCTAssertEqual(next(.lan(encrypted: encrypted), .online, cellular), .connect)
            XCTAssertEqual(next(.lan(encrypted: encrypted), .online, wifi), .nothing)
        }
        XCTAssertEqual(next(.lan(encrypted: true), .online, other), .check(grace: 0))
        XCTAssertEqual(next(.lan(encrypted: false), .online, other), .connect)
        XCTAssertEqual(next(.tailnet, .online, other), .check(grace: 2))
        XCTAssertEqual(next(.tailnet, .online, none), .nothing)
        XCTAssertEqual(next(.tailnet, .retrying(reason: ""), cellular), .connect)
        XCTAssertEqual(next(.tailnet, .connecting, wifi), .tryLAN)
        XCTAssertEqual(next(.tailnet, .connecting, cellular), .nothing)
        XCTAssertEqual(next(nil, .connecting, wifi), .nothing)
    }

    /// A LAN connection that fails is not the node's fault.
    @MainActor func testADeadLANConnectionRestartsNoNode() {
        let model = AppModel(store: SettingsStore(defaults: UserDefaults(suiteName: "route-\(UUID().uuidString)")!), token: nil)
        model.settings.endpoint = endpoint()
        model.activeRoute = LANCandidate(base: URL(string: "https://192.168.7.10:18790")!, pin: Self.pin).route
        for _ in 0..<5 { model.noteConnectionState(.retrying(reason: "gone")) }
        XCTAssertFalse(model.revivingTailnet)
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    var count: Int { lock.withLock { value } }
    func add() { lock.withLock { value += 1 } }
}

private final class Clock: @unchecked Sendable { var now = Date(timeIntervalSince1970: 0) }

private final class Box<T>: @unchecked Sendable {
    var value: T
    init(_ value: T) { self.value = value }
}

/// A gateway on loopback that answers as told and keeps what it was asked.
private final class StubGateway: @unchecked Sendable {
    struct Request: Sendable {
        var line: String
        var head: String
        var body: Data
        var hasToken: Bool { head.lowercased().contains("authorization:") }
    }

    struct Answer: Sendable {
        var status: Int
        var body = "{}"
        var location: String?
    }

    private let listener: NWListener
    private let answer: @Sendable (Request) -> Answer
    private let lock = NSLock()
    private var requests: [Request] = []
    private let queue = DispatchQueue(label: "stub-gateway")

    var seen: [Request] { lock.withLock { requests } }
    var url: String { "http://127.0.0.1:\(listener.port?.rawValue ?? 0)" }

    static func start(_ answer: @escaping @Sendable (Request) -> Answer) async throws -> StubGateway {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let server = StubGateway(try NWListener(using: parameters), answer)
        server.listener.newConnectionHandler = { [weak server] in server?.serve($0) }
        server.listener.start(queue: server.queue)
        for _ in 0..<200 where server.listener.state != .ready { try await Task.sleep(nanoseconds: 10_000_000) }
        return server
    }

    private init(_ listener: NWListener, _ answer: @escaping @Sendable (Request) -> Answer) {
        self.listener = listener
        self.answer = answer
    }

    deinit { listener.cancel() }

    private func serve(_ connection: NWConnection) {
        connection.start(queue: queue)
        read(connection, Data())
    }

    private func read(_ connection: NWConnection, _ so: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, error in
            guard let self, let data, error == nil else { return connection.cancel() }
            let all = so + data
            guard let end = all.range(of: Data("\r\n\r\n".utf8)) else { return self.read(connection, all) }
            let head = String(decoding: all[..<end.lowerBound], as: UTF8.self)
            let length = head.lowercased().components(separatedBy: "content-length: ").dropFirst().first
                .flatMap { Int($0.prefix { $0.isNumber }) } ?? 0
            guard all.count - all.distance(from: all.startIndex, to: end.upperBound) >= length else {
                return done ? connection.cancel() : self.read(connection, all)
            }
            let request = Request(line: head.components(separatedBy: "\r\n")[0], head: head, body: Data(all[end.upperBound...]))
            self.lock.withLock { self.requests.append(request) }
            let answer = self.answer(request)
            let location = answer.location.map { "Location: \($0)\r\n" } ?? ""
            let text = "HTTP/1.1 \(answer.status) X\r\n\(location)Content-Length: \(answer.body.utf8.count)\r\nConnection: close\r\n\r\n\(answer.body)"
            connection.send(content: Data(text.utf8), isComplete: true, completion: .contentProcessed { _ in connection.cancel() })
        }
    }
}
