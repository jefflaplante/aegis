import AegisCore
import AegisScene
import CryptoKit
import Foundation
import Security

/// A certificate the gateway presented that this device does not trust.
public struct UntrustedCertificate: Equatable, Sendable {
    /// Bare-hex SHA-256 of the certificate.
    public var fingerprint: String
    /// True when a different certificate had been trusted for this gateway:
    /// either the gateway's certificate was replaced, or something is in
    /// the way.
    public var replacesTrusted: Bool
}

/// Decides whether to trust the gateway's TLS certificate.
///
/// With a pinned fingerprint, exactly that certificate is accepted and
/// nothing else, whatever the system's certificate authorities say. This is
/// how a gateway's self-signed certificate is trusted. Without a pin the
/// system decides as usual; when it says no, the certificate's fingerprint
/// is kept so the user can be shown it and choose to trust it.
final class CertificateTrust: NSObject, URLSessionDelegate, @unchecked Sendable {
    private let pin: String?
    private let followsRedirects: Bool
    private let lock = NSLock()
    private var rejected: UntrustedCertificate?

    /// - Parameter pin: bare-hex SHA-256 to accept, or nil for system trust.
    /// - Parameter followsRedirects: false on a LAN route, where a redirect
    ///   could only lead the token astray.
    init(pin: String?, followsRedirects: Bool = true) {
        self.pin = pin?.lowercased()
        self.followsRedirects = followsRedirects
    }

    /// The certificate that was refused since the last call, if any.
    func takeRejected() -> UntrustedCertificate? {
        lock.withLock {
            defer { rejected = nil }
            return rejected
        }
    }

    private func note(_ certificate: UntrustedCertificate) {
        lock.withLock { rejected = certificate }
    }

    static func fingerprint(of trust: SecTrust) -> String? {
        guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate], let leaf = chain.first else {
            return nil
        }
        let der = SecCertificateCopyData(leaf) as Data
        return SHA256.hash(data: der).map { String(format: "%02x", $0) }.joined()
    }

    func urlSession(
        _ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust else {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        let seen = Self.fingerprint(of: trust)

        if let pin {
            if let seen, seen == pin {
                completionHandler(.useCredential, URLCredential(trust: trust))
            } else {
                if let seen { note(UntrustedCertificate(fingerprint: seen, replacesTrusted: true)) }
                completionHandler(.cancelAuthenticationChallenge, nil)
            }
            return
        }

        var error: CFError?
        if SecTrustEvaluateWithError(trust, &error) {
            completionHandler(.performDefaultHandling, nil)
        } else {
            if let seen { note(UntrustedCertificate(fingerprint: seen, replacesTrusted: false)) }
            completionHandler(.cancelAuthenticationChallenge, nil)
        }
    }
}

extension CertificateTrust: URLSessionWebSocketDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(followsRedirects ? request : nil)
    }

    /// The gateway accepted the upgrade: the connect is timed to here
    /// (`ConnectTiming`).
    func urlSession(
        _ session: URLSession, webSocketTask: URLSessionWebSocketTask, didOpenWithProtocol protocol: String?
    ) {
        ConnectTiming.opened(webSocketTask)
    }
}
