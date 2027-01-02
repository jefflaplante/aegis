import Foundation

/// `gateway_info.lan`: where the gateway can be reached on its local
/// network, and the key it proves itself with there (`POST /api/identity`)
/// before a client sends it a token. What to do with it, and when it may be
/// believed, is the app's (AegisKit, LANRoute.swift).
public struct LANOffer: Codable, Equatable, Sendable {
    public struct Address: Codable, Equatable, Sendable {
        public var url: String
        /// SHA-256 of the one certificate to accept, for a self-signed one.
        /// Nil: the system's authorities decide.
        public var fingerprint: String?

        public init(url: String, fingerprint: String? = nil) {
            self.url = url
            self.fingerprint = fingerprint
        }
    }

    /// Ed25519 public key, as hex.
    public var identityKey: String
    public var urls: [Address]

    enum CodingKeys: String, CodingKey {
        case identityKey = "identity_key"
        case urls
    }

    public init(identityKey: String, urls: [Address]) {
        self.identityKey = identityKey
        self.urls = urls
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        identityKey = try c.decode(String.self, forKey: .identityKey)
        urls = try c.decodeIfPresent([Address].self, forKey: .urls) ?? []
    }
}
