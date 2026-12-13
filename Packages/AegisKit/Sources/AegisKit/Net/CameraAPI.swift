import AegisCore
import Foundation

/// One answer from the live route, as the player's proxy passes it on.
struct CameraLiveResponse: Sendable {
    var status: Int
    var contentType: String?
    var retryAfter: Bool
    var body: Data
}

/// The gateway's camera routes (owner tokens). They ride the same session
/// as the rest of the app, so the certificate pin and the tailnet apply.
extension MediaAPI {
    private func cameraRequest(_ path: String, query: String? = nil, timeout: TimeInterval) throws -> URLRequest {
        guard let base = endpoint.apiURL(path) else { throw CameraFailure.other("The gateway address is not valid.") }
        var url = base
        if let query, !query.isEmpty, var parts = URLComponents(url: base, resolvingAgainstBaseURL: false) {
            parts.percentEncodedQuery = query
            url = parts.url ?? base
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        // A camera's picture is never the one from a moment ago.
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return request
    }

    private func cameraData(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw CameraFailure.other("The gateway sent no answer.") }
            return (data, http)
        } catch let failure as CameraFailure {
            throw failure
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw CameraFailure.other(error.localizedDescription)
        }
    }

    /// The cameras the gateway relays.
    public func cameras() async throws -> [CameraInfo] {
        let (data, http) = try await cameraData(try cameraRequest("api/cameras", timeout: 15))
        guard http.statusCode == 200 else {
            // Without the route at all the gateway is older than cameras.
            throw http.statusCode == 404 ? CameraFailure.unsupported : CameraFailure(status: http.statusCode)
        }
        do { return try CameraInfo.list(from: data) } catch {
            throw CameraFailure.other("The gateway's camera list could not be read.")
        }
    }

    /// A JPEG of the camera's current picture.
    public func cameraSnapshot(id: String) async throws -> Data {
        // The id goes into a path: only the gateway's own shape is sent.
        guard CameraID.isValid(id) else { throw CameraFailure.unknownCamera }
        let (data, http) = try await cameraData(try cameraRequest("api/cameras/\(id)/snapshot", timeout: 20))
        guard http.statusCode == 200 else { throw CameraFailure(status: http.statusCode) }
        return data
    }

    /// One file of the camera's live stream (playlist, init segment or
    /// media segment), whatever the status. `file` is a bare name.
    func cameraLive(id: String, file: String, query: String?) async throws -> CameraLiveResponse {
        guard CameraID.isValid(id), CameraLiveFile.isValid(file) else { throw CameraFailure.unknownCamera }
        // The first playlist waits for the relay to start and cut its first
        // segment.
        let (data, http) = try await cameraData(try cameraRequest("api/cameras/\(id)/live/\(file)", query: query, timeout: 45))
        return CameraLiveResponse(
            status: http.statusCode,
            contentType: http.value(forHTTPHeaderField: "Content-Type"),
            retryAfter: http.value(forHTTPHeaderField: "Retry-After") != nil,
            body: data)
    }
}

/// The names of files a live stream is made of.
enum CameraLiveFile {
    static let playlist = "index.m3u8"

    /// A bare file name the relay could have written: letters, digits, dot,
    /// dash and underscore, no path.
    static func isValid(_ name: String) -> Bool {
        name.range(of: #"^[A-Za-z0-9_-][A-Za-z0-9._-]{0,127}$"#, options: .regularExpression) != nil
            && !name.contains("..")
    }
}
