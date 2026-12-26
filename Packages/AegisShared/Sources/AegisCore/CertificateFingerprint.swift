import Foundation

/// A certificate's SHA-256 fingerprint in the two forms the app uses: bare
/// lowercase hex for comparing and storing, and the display form Conduit
/// prints (`conduit tls show`): "SHA256:" and colon-separated pairs.
public enum CertificateFingerprint {
    /// Bare lowercase hex from anything a person might paste: with or
    /// without the "SHA256:" label, colons, spaces or capitals. Nil when it
    /// is not a SHA-256 fingerprint (64 hex digits).
    public static func normalize(_ text: String) -> String? {
        var value = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        // The label may be followed by a colon or a space ("SHA256 ab cd").
        if value.hasPrefix("sha256") { value.removeFirst("sha256".count) }
        let hex = value.filter { $0.isHexDigit }
        let separators = value.filter { !$0.isHexDigit }
        guard hex.count == 64, separators.allSatisfy({ $0 == ":" || $0 == " " }) else { return nil }
        return hex
    }

    /// "SHA256:ab:cd:…" from bare hex.
    public static func display(_ hex: String) -> String {
        var pairs: [Substring] = []
        var rest = Substring(hex)
        while !rest.isEmpty {
            pairs.append(rest.prefix(2))
            rest = rest.dropFirst(2)
        }
        return "SHA256:" + pairs.joined(separator: ":")
    }

    /// Whether what was typed matches a certificate's bare-hex fingerprint.
    public static func matches(_ typed: String, hex: String) -> Bool {
        normalize(typed) == hex.lowercased()
    }
}
