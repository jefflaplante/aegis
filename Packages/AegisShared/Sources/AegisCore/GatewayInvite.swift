import Foundation

/// What an invite link says (`aegis://invite?…`, printed as a link and a
/// QR code by `conduit member invite`): where the gateway is, which
/// certificate it has, and a code that is exchanged once for a token.
/// Anybody can write such a link, so nothing is sent before the person
/// has seen the address and said yes.
public struct GatewayInvite: Equatable, Sendable {
    /// The gateway's address, `http` or `https`, with no trailing slash.
    public let address: URL
    /// The certificate to accept, as bare hex; nil leaves it to the system.
    public let pin: String?
    /// Reached through the app's own tailnet node.
    public let tailnet: Bool
    public let code: String

    /// Whether this is an invite at all, whole or not.
    public static func isInvite(_ url: URL) -> Bool {
        url.scheme?.lowercased() == "aegis" && url.host?.lowercased() == "invite"
    }

    public init?(text: String) {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        self.init(url: url)
    }

    public init?(url: URL) {
        guard Self.isInvite(url),
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return nil }
        // A parameter given twice could show one thing and do another.
        guard Set(items.map(\.name)).count == items.count else { return nil }
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }

        guard var text = value("u") else { return nil }
        while text.hasSuffix("/") { text.removeLast() }
        guard let address = URL(string: text), let parts = URLComponents(string: text),
              ["http", "https"].contains(address.scheme?.lowercased() ?? ""), !(address.host ?? "").isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil else { return nil }
        guard let code = value("c"), (16...64).contains(code.utf8.count),
              code.utf8.allSatisfy({ Self.codeBytes.contains($0) }) else { return nil }
        var pin: String?
        if let given = value("p") {
            // A pin that cannot be read is not "no pin".
            guard let hex = CertificateFingerprint.normalize(given) else { return nil }
            pin = hex
        }
        self.address = address
        self.pin = pin
        self.tailnet = value("t") == "1"
        self.code = code
    }

    private static let codeBytes = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_".utf8)

    /// Host and port, as the person is shown it.
    public var shownAddress: String {
        let host = address.host ?? ""
        let shown = host.contains(":") ? "[\(host)]" : host
        return address.port.map { "\(shown):\($0)" } ?? shown
    }
}
