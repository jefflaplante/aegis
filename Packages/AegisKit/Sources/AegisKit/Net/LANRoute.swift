import AegisCore
import AegisScene
import CryptoKit
import Foundation
import Network

/// How the gateway may be reached while the tailnet switch is on.
public enum RouteMode: String, Codable, CaseIterable, Sendable {
    /// The local network when the gateway answers there and proves itself,
    /// the tailnet otherwise.
    case automatic
    case tailnetOnly
}

/// The way a connection to the gateway takes.
public enum GatewayRoute: Equatable, Sendable {
    /// The configured address over the system network (tailnet switch off).
    case direct
    case tailnet
    case lan(encrypted: Bool)

    public var isLAN: Bool { if case .lan = self { return true } else { return false } }

    var metricLabel: MetricLabel {
        switch self {
        case .direct: return .direct
        case .tailnet: return .tailnet
        case .lan(let encrypted): return encrypted ? .lan : .lanPlain
        }
    }
}

/// The route in use and what is dialled on it. `endpoint` is the local
/// address and its own certificate pin on a LAN route, and the configured
/// endpoint on the others. Who this device is to the gateway (identity,
/// caches, records) always follows the configured address, never this.
public struct DialRoute: Equatable, Sendable {
    public var kind: GatewayRoute
    public var endpoint: Endpoint
}

/// One address to try on the local network.
struct LANCandidate: Equatable, Sendable {
    var base: URL
    /// Bare hex of the one certificate to accept; nil = system trust.
    var pin: String?

    var encrypted: Bool { base.scheme?.lowercased() == "https" }

    var route: DialRoute {
        var endpoint = Endpoint(baseURL: base.absoluteString, useTailnet: false)
        endpoint.pinnedFingerprint = pin ?? ""
        return DialRoute(kind: .lan(encrypted: encrypted), endpoint: endpoint)
    }
}

/// What this device knows about a gateway on its local network, learned
/// from the gateway itself over a connection that proved who it was.
struct LANDetails: Codable, Equatable, Sendable {
    struct Address: Codable, Equatable, Sendable {
        var url: String
        var pin: String?
    }

    var gatewayID: String
    /// Ed25519 public key, 64 hex digits.
    var identityKey: String
    var addresses: [Address]

    /// Nil when the offer names no usable key. An address this build cannot
    /// read is left out; so is one with a fingerprint that is none, which
    /// must not turn into "any certificate the system trusts".
    init?(gatewayID: String?, offer: LANOffer?) {
        guard let gatewayID, !gatewayID.isEmpty, let offer,
              GatewayProof.bytes(offer.identityKey)?.count == 32 else { return nil }
        self.gatewayID = gatewayID
        identityKey = offer.identityKey.lowercased()
        addresses = offer.urls.prefix(Self.maxAddresses).compactMap { entry in
            guard Endpoint(baseURL: entry.url).normalizedBase != nil, entry.url.contains("://") else { return nil }
            guard let text = entry.fingerprint, !text.isEmpty else { return Address(url: entry.url, pin: nil) }
            guard let pin = CertificateFingerprint.normalize(text) else { return nil }
            return Address(url: entry.url, pin: pin)
        }
    }

    private static let maxAddresses = 24

    /// Whether what the gateway says about its local network over `route`
    /// may be believed: only over a connection that is encrypted and whose
    /// other end is known. Never over plain HTTP on a local network, where
    /// anyone in between could put in a key of their own.
    static func believes(_ route: DialRoute) -> Bool {
        guard let base = route.endpoint.normalizedBase else { return false }
        if base.scheme?.lowercased() == "https" { return true }
        switch route.kind {
        case .direct, .lan: return false
        // Plain HTTP inside WireGuard. The node dials an address that is
        // not the tailnet's over the system network, unencrypted, so only
        // names and addresses that can be nothing else count.
        case .tailnet: return LANHost.isTailnet(base.host ?? "")
        }
    }
}

/// What kind of host an address names.
enum LANHost {
    private static func bare(_ host: String) -> String {
        host.trimmingCharacters(in: CharacterSet(charactersIn: "[]")).lowercased()
    }

    static func isTailnet(_ host: String) -> Bool {
        let host = bare(host)
        if let ip = IPv4Address(host) {
            let b = [UInt8](ip.rawValue)
            return b[0] == 100 && b[1] & 0xC0 == 64
        }
        if let ip = IPv6Address(host) { return ip.rawValue.starts(with: [0xFD, 0x7A, 0x11, 0x5C, 0xA1, 0xE0]) }
        return host.hasSuffix(".ts.net")
    }

    /// An address only a local network has, the only kind the token may go
    /// to unencrypted (and only with that switch on).
    static func isPrivate(_ host: String) -> Bool {
        let host = bare(host)
        if let ip = IPv4Address(host) {
            let b = [UInt8](ip.rawValue)
            return b[0] == 10 || b[0] == 127 || (b[0] == 172 && b[1] & 0xF0 == 16) || (b[0] == 192 && b[1] == 168)
                || (b[0] == 169 && b[1] == 254)
        }
        if let ip = IPv6Address(host) {
            if isTailnet(host) { return false }
            let b = [UInt8](ip.rawValue)
            return b[0] & 0xFE == 0xFC || (b[0] == 0xFE && b[1] & 0xC0 == 0x80) || ip == .loopback
        }
        return host.hasSuffix(".local")
    }
}

/// What to try on the local network, in order.
enum LANPlan {
    static func candidates(endpoint: Endpoint, details: LANDetails?, reach: NetworkReach) -> [LANCandidate] {
        guard endpoint.useTailnet, endpoint.route == .automatic, reach.isLocal, let details else { return [] }
        var found: [LANCandidate] = []
        // The address the user gave comes first. It is held to the same
        // key, and to the certificate the gateway named for its others.
        let manual = Endpoint(baseURL: endpoint.lanAddress)
        if let base = manual.normalizedBase {
            let pin = details.addresses.first { $0.url.lowercased().hasPrefix("https://") && $0.pin != nil }?.pin
            found.append(LANCandidate(base: base, pin: base.scheme?.lowercased() == "https" ? pin : nil))
        }
        for address in details.addresses {
            guard let base = Endpoint(baseURL: address.url).normalizedBase,
                  !found.contains(where: { $0.base == base }) else { continue }
            found.append(LANCandidate(base: base, pin: address.pin))
        }
        return found.filter(\.encrypted)
            + found.filter { !$0.encrypted && endpoint.allowPlainLAN && LANHost.isPrivate($0.base.host ?? "") }
    }
}

/// The gateway's proof of who it is: its signature over a number this
/// device just made up (Conduit, docs/rich-client.md, "Local network
/// route").
enum GatewayProof {
    static let nonceSize = 32

    static func freshNonce() -> Data {
        SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
    }

    static func message(gatewayID: String, nonce: Data) -> Data {
        Data("conduit-gateway-identity.v1".utf8) + [0] + Data(gatewayID.utf8) + [0] + nonce
    }

    struct Answer: Decodable {
        var gateway_id: String
        var signature: String
    }

    static func holds(_ answer: Answer, nonce: Data, details: LANDetails) -> Bool {
        guard nonce.count == nonceSize, answer.gateway_id == details.gatewayID,
              let key = bytes(details.identityKey), let signature = bytes(answer.signature),
              let verifier = try? Curve25519.Signing.PublicKey(rawRepresentation: key) else { return false }
        return verifier.isValidSignature(signature, for: message(gatewayID: details.gatewayID, nonce: nonce))
    }

    static func bytes(_ hex: String) -> Data? {
        let digits = Array(hex.utf8)
        guard digits.count % 2 == 0 else { return nil }
        var out = Data(capacity: digits.count / 2)
        for i in stride(from: 0, to: digits.count, by: 2) {
            guard let high = nibble(digits[i]), let low = nibble(digits[i + 1]) else { return nil }
            out.append(high << 4 | low)
        }
        return out
    }

    private static func nibble(_ c: UInt8) -> UInt8? {
        switch c {
        case 48...57: return c - 48
        case 65...70: return c - 55
        case 97...102: return c - 87
        default: return nil
        }
    }

    static func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }

    /// Asks the candidate to prove itself. No token is sent, no redirect
    /// followed, and any other answer than the right one is a no.
    static func ask(
        _ candidate: LANCandidate, details: LANDetails, timeout: TimeInterval, nonce: Data = freshNonce()
    ) async -> Bool {
        guard let url = candidate.route.endpoint.apiURL("api/identity") else { return false }
        let session = LANSession.make(for: candidate.route)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = Data("{\"nonce\":\"\(hex(nonce))\"}".utf8)
        guard let (data, response) = try? await session.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let answer = try? JSONDecoder().decode(Answer.self, from: data) else { return false }
        return holds(answer, nonce: nonce, details: details)
    }
}

/// Sessions for a LAN route: straight to the address (no system proxy, no
/// cellular), one certificate, and no redirect followed, so the token
/// cannot be sent on to somewhere else.
enum LANSession {
    static func configuration() -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.connectionProxyDictionary = [:]
        configuration.allowsCellularAccess = false
        configuration.waitsForConnectivity = false
        configuration.timeoutIntervalForRequest = 30
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        return configuration
    }

    static func make(for route: DialRoute) -> URLSession {
        URLSession(configuration: configuration(), delegate: trust(for: route), delegateQueue: nil)
    }

    static func trust(for route: DialRoute) -> CertificateTrust {
        CertificateTrust(
            pin: CertificateFingerprint.normalize(route.endpoint.pinnedFingerprint), followsRedirects: !route.kind.isLAN)
    }
}

/// What each gateway said about its local network, by configured address.
final class LANStore: @unchecked Sendable {
    /// A test run keeps what it learns to itself (TestGateway).
    static let shared = LANStore(defaults: TestGateway.current == nil ? .standard : nil)

    static let key = "aegis.lan.v1"
    private let defaults: UserDefaults?
    private let lock = NSLock()
    private var known: [String: LANDetails]

    init(defaults: UserDefaults?) {
        self.defaults = defaults
        known = defaults?.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([String: LANDetails].self, from: $0) } ?? [:]
    }

    private static func name(_ endpoint: Endpoint) -> String? { endpoint.normalizedBase?.absoluteString }

    func details(for endpoint: Endpoint) -> LANDetails? {
        guard let name = Self.name(endpoint) else { return nil }
        return lock.withLock { known[name] }
    }

    /// Keeps what the gateway said on `route`, or forgets what it said
    /// before when it no longer says anything. Does nothing when that
    /// connection proves nothing. True when something changed.
    @discardableResult
    func learn(_ info: GatewayInfo, over route: DialRoute, configured: Endpoint) -> Bool {
        guard LANDetails.believes(route) || TestGateway.current != nil && !route.kind.isLAN,
              let name = Self.name(configured) else { return false }
        let next = LANDetails(gatewayID: info.gatewayID, offer: info.lan)
        return lock.withLock {
            guard known[name] != next else { return false }
            known[name] = next
            if let defaults, let data = try? JSONEncoder().encode(known) { defaults.set(data, forKey: Self.key) }
            return true
        }
    }
}
