import AegisCore
import Foundation

/// Exchanges an invite's code for the token it stands for
/// (`POST /api/invite`, Conduit's docs/rich-client.md "Invites").
struct InviteExchange {
    struct Granted: Decodable, Equatable {
        var token: String
        var name: String?
    }

    enum Failure: LocalizedError, Equatable {
        /// The code is no good, or no longer.
        case spent
        case refused(String)
        case certificate(pinned: Bool)
        case unsupported
        case unreachable(String)

        var errorDescription: String? {
            switch self {
            case .spent: return "This invite has been used or has expired. Ask for a new one."
            case .refused(let reason): return reason
            case .certificate(let pinned):
                return pinned
                    ? "The server answered with a different certificate from the one in the invite, so nothing was sent to it. Ask for a new invite."
                    : "This device does not trust the server's certificate, and the invite names none, so nothing was sent to it. Ask for an invite made with --pin."
            case .unsupported: return "This server takes no invites. It may need an update."
            case .unreachable(let reason): return "The server could not be reached: \(reason) The invite still works until it expires."
            }
        }
    }

    let configuration: URLSessionConfiguration

    func callAsFunction(_ invite: GatewayInvite) async throws -> Granted {
        let trust = CertificateTrust(pin: invite.pin)
        let session = URLSession(configuration: configuration, delegate: trust, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        var request = URLRequest(url: invite.address.appendingPathComponent("api/invite"), timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(["code": invite.code])
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request, delegate: NoRedirects())
        } catch {
            if trust.takeRejected() != nil { throw Failure.certificate(pinned: invite.pin != nil) }
            throw Failure.unreachable(error.localizedDescription)
        }
        struct Refusal: Decodable { var error: String? }
        switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200:
            guard let granted = try? JSONDecoder().decode(Granted.self, from: data), !granted.token.isEmpty else {
                throw Failure.unsupported
            }
            return granted
        case 401:
            // An older gateway answers an unknown route with a 404, so a
            // 401 is about the code.
            throw Failure.spent
        case 429:
            throw Failure.refused("The server has had too many tries from here. Wait a minute and open the invite again.")
        case 500...599:
            let said = (try? JSONDecoder().decode(Refusal.self, from: data))?.error
            throw Failure.refused("The server could not use the invite" + (said.map { ": \($0)" } ?? "."))
        default:
            throw Failure.unsupported
        }
    }
}

/// The code goes to the address the person agreed to and nowhere else.
private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}
