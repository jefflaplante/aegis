import AegisCore
import Foundation

extension MediaAPI {
    /// The gateway's own account of itself (`GET /api/status`, owner
    /// tokens). Same session as everything else, so the certificate pin
    /// and the tailnet apply. A gateway older than this endpoint answers
    /// 404.
    public func status() async throws -> GatewayStatus {
        guard let url = endpoint.apiURL("api/status") else { throw MediaAPIError.badEndpoint }
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw MediaAPIError.http(0) }
        guard http.statusCode == 200 else { throw MediaAPIError.http(http.statusCode) }
        return try GatewayStatus.decode(data)
    }
}

extension AppModel {
    /// What the gateway reports about itself, or why it could not be read.
    func loadGatewayStatus() async -> Result<GatewayStatus, GatewayStatusFailure> {
        guard let api = mediaAPI else { return .failure(.notConnected) }
        do {
            return .success(try await api.status())
        } catch MediaAPIError.http(404) {
            return .failure(.unsupported)
        } catch MediaAPIError.http(403) {
            return .failure(.forbidden)
        } catch {
            return .failure(.other(error.localizedDescription))
        }
    }
}

enum GatewayStatusFailure: Error, Equatable {
    case notConnected
    case unsupported
    case forbidden
    case other(String)

    var message: String {
        switch self {
        case .notConnected: return "Not connected, so the gateway cannot be asked."
        case .unsupported: return "This gateway does not report its status. It needs a newer Conduit."
        case .forbidden: return "This token may not read the gateway's status (owner tokens only)."
        case .other(let reason): return "The gateway's status could not be read: \(reason)"
        }
    }
}
