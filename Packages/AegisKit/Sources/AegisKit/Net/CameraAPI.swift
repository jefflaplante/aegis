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
        try await cameraListing(anyAge: false).cameras
    }

    /// The same with the camera system's own state. With `anyAge` the
    /// gateway answers with its last list while that does not answer.
    public func cameraListing(anyAge: Bool = true) async throws -> CameraListing {
        let (data, http) = try await cameraData(try cameraRequest("api/cameras", query: anyAge ? "stale=1" : nil, timeout: 15))
        guard http.statusCode == 200 else {
            // Without the route at all the gateway is older than cameras.
            throw http.statusCode == 404 ? CameraFailure.unsupported : CameraFailure(status: http.statusCode)
        }
        do { return try CameraListing(from: data) } catch {
            throw CameraFailure.other("The gateway's camera list could not be read.")
        }
    }

    /// A JPEG of the camera's current picture.
    public func cameraSnapshot(id: String) async throws -> Data {
        try await cameraPicture(id: id, width: nil, anyAge: false).data
    }

    /// The camera's picture with its age and state. With `anyAge` the
    /// gateway sends its last good one when there is no newer; one older
    /// than that ignores it and answers as it always did. `sharp` asks for a
    /// new one in the camera's best quality, ahead of every other request;
    /// a gateway that does not know it sends the usual one.
    public func cameraPicture(id: String, width: Int?, anyAge: Bool = true, sharp: Bool = false) async throws -> CameraPicture {
        // The id goes into a path: only the gateway's own shape is sent.
        guard CameraID.isValid(id) else { throw CameraFailure.unknownCamera }
        let (data, http) = try await cameraData(try cameraRequest(
            "api/cameras/\(id)/snapshot",
            query: [anyAge ? "stale=1" : nil, width.map { "width=\($0)" }, sharp ? "quality=high" : nil].compactMap { $0 }.joined(separator: "&"),
            timeout: 20))
        guard http.statusCode == 200 else { throw CameraFailure(status: http.statusCode) }
        return CameraPicture(data: data, arrived: Date()) { http.value(forHTTPHeaderField: $0) }
    }

    /// What the cameras recognized from `from` until `to`, newest first.
    func cameraEvents(in range: DateInterval, before: String?) async throws -> CameraEventPage {
        func millis(_ date: Date) -> Int64 { Int64((date.timeIntervalSince1970 * 1000).rounded()) }
        var query = "from=\(millis(range.start))&to=\(millis(range.end))&limit=1000"
        if let before, let escaped = before.addingPercentEncoding(withAllowedCharacters: .alphanumerics) {
            query += "&before=\(escaped)"
        }
        let (data, http) = try await cameraData(try cameraRequest("api/cameras/detections", query: query, timeout: 20))
        guard http.statusCode == 200 else {
            throw http.statusCode == 404 ? CameraFailure.unsupported : CameraFailure(status: http.statusCode)
        }
        do { return try CameraEventPage(from: data) } catch {
            throw CameraFailure.other("The gateway's detections could not be read.")
        }
    }

    /// The picture taken when a detection began.
    func cameraStill(event: Int64, width: Int?) async throws -> Data {
        let (data, http) = try await cameraData(try cameraRequest(
            "api/cameras/detections/\(event)/still", query: width.map { "width=\($0)" }, timeout: 20))
        guard http.statusCode == 200 else {
            throw http.statusCode == 404 ? CameraFailure.other("There is no picture of this detection.") : CameraFailure(status: http.statusCode)
        }
        return data
    }

    /// One file of the camera's live stream (playlist, init segment or
    /// media segment), whatever the status. `file` is a bare name.
    func cameraLive(id: String, quality: CameraQuality = .standard, file: String, query: String?) async throws -> CameraLiveResponse {
        guard CameraID.isValid(id), CameraLiveFile.isValid(file) else { throw CameraFailure.unknownCamera }
        // The first playlist waits for the relay to start and cut its first
        // segment.
        let (data, http) = try await cameraData(try cameraRequest("api/cameras/\(id)/live/\(quality.path.map { $0 + "/" } ?? "")\(file)", query: query, timeout: 45))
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
