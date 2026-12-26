import AegisCore
import AegisScene
import Foundation

public enum MediaAPIError: LocalizedError {
    case badEndpoint
    /// No connection to the gateway yet (the app has just started, or the
    /// tailnet is still coming up).
    case notConnected
    case badID
    case http(Int)

    public var errorDescription: String? {
        switch self {
        case .badEndpoint: return "The gateway address is not valid."
        case .notConnected: return "Not connected to the gateway yet."
        case .badID: return "The image reference is not valid."
        case .http(404): return "The gateway no longer has this image."
        case .http(413): return "The image is larger than the gateway accepts."
        case .http(415): return "The gateway does not accept this kind of file as an image."
        case .http(403): return "This token may not upload images."
        case .http(503): return "The gateway has no image store."
        case .http(let code): return "The gateway answered \(code)."
        }
    }
}

extension MediaAPIError: MediaRetryAdvice {
    /// Not when the gateway has answered that it will not serve this picture.
    public var askAgain: Bool {
        switch self {
        case .badID, .badEndpoint: return false
        case .http(let code): return code == 0 || code == 408 || code == 429 || code >= 500
        case .notConnected: return true
        }
    }
}

/// An image the gateway has stored for this client.
public struct UploadedImage: Decodable, Sendable {
    public var id: String
    public var mediaType: String

    enum CodingKeys: String, CodingKey {
        case id
        case mediaType = "media_type"
    }
}

/// The gateway's image endpoints: fetch a picture the agent showed, and
/// upload one for the agent. Both ride the same session as the rest of the
/// app, so the certificate pin and the tailnet apply.
public struct MediaAPI: Sendable {
    public let endpoint: Endpoint
    public let token: String
    public let session: URLSession

    public init(endpoint: Endpoint, token: String, session: URLSession) {
        self.endpoint = endpoint
        self.token = token
        self.session = session
    }

    /// The bytes and media type of a stored image.
    public func fetch(id: String) async throws -> (data: Data, mediaType: String) {
        // The id goes into a path: only the store's own shape is sent.
        guard MediaID.isValid(id) else { throw MediaAPIError.badID }
        guard let url = endpoint.apiURL("api/media/\(id)") else { throw MediaAPIError.badEndpoint }
        var request = URLRequest(url: url)
        request.timeoutInterval = 60
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw MediaAPIError.http(0) }
        guard http.statusCode == 200 else { throw MediaAPIError.http(http.statusCode) }
        return (data, http.value(forHTTPHeaderField: "Content-Type") ?? "")
    }

    /// Stores an image on the gateway and returns its id.
    public func upload(_ data: Data, mediaType: String, filename: String?) async throws -> UploadedImage {
        guard let url = endpoint.apiURL("api/media") else { throw MediaAPIError.badEndpoint }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(mediaType, forHTTPHeaderField: "Content-Type")
        if let filename {
            // Header values are ASCII: keep what survives, drop the rest.
            let safe = String(filename.unicodeScalars.filter { $0.isASCII && $0.value >= 0x20 && $0.value != 0x7F }.prefix(120))
            if !safe.isEmpty { request.setValue(safe, forHTTPHeaderField: "X-Filename") }
        }
        let (body, response) = try await session.upload(for: request, from: data)
        guard let http = response as? HTTPURLResponse else { throw MediaAPIError.http(0) }
        guard http.statusCode == 200 else { throw MediaAPIError.http(http.statusCode) }
        return try JSONDecoder().decode(UploadedImage.self, from: body)
    }
}
