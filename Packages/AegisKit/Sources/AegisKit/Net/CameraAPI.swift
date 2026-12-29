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

/// Recorded video (Conduit's docs/rich-client.md, "Recorded video").
extension MediaAPI {
    func cameraFootage() async throws -> CameraFootage {
        let (data, http) = try await cameraData(try cameraRequest("api/cameras/footage", timeout: 20))
        guard http.statusCode == 200 else { throw CameraFailure(status: http.statusCode) }
        do { return try CameraFootage(from: data) } catch { throw CameraFailure.other("The gateway's recordings could not be read.") }
    }

    /// Starts a stream at `date`. A new one of the same `client` takes the
    /// place of its last.
    func cameraPlay(id: String, at date: Date, quality: String, client: String) async throws -> CameraPlayInfo {
        guard CameraID.isValid(id) else { throw CameraFailure.unknownCamera }
        var request = try cameraRequest("api/cameras/\(id)/footage/play", timeout: 30)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "at": Int64((date.timeIntervalSince1970 * 1000).rounded()), "quality": quality, "client": client,
        ] as [String: Any])
        let (data, http) = try await cameraData(request)
        guard http.statusCode == 200 else { throw CameraFootageFailure(status: http.statusCode, retryAfter: http.value(forHTTPHeaderField: "Retry-After") != nil) }
        do { return try JSONDecoder().decode(CameraPlayInfo.self, from: data) } catch {
            throw CameraFootageFailure.other("The gateway's answer could not be read.")
        }
    }

    func cameraPlayFile(id: String, session: String, file: String, query: String?) async throws -> CameraLiveResponse {
        guard CameraID.isValid(id), CameraID.isValid(session), CameraLiveFile.isValid(file) else { throw CameraFailure.unknownCamera }
        let (data, http) = try await cameraData(try cameraRequest("api/cameras/\(id)/footage/play/\(session)/\(file)", query: query, timeout: 30))
        return CameraLiveResponse(
            status: http.statusCode, contentType: http.value(forHTTPHeaderField: "Content-Type"),
            retryAfter: http.value(forHTTPHeaderField: "Retry-After") != nil, body: data)
    }

    func cameraPlayEnd(id: String, session: String) async {
        guard CameraID.isValid(id), CameraID.isValid(session),
              var request = try? cameraRequest("api/cameras/\(id)/footage/play/\(session)", timeout: 10) else { return }
        request.httpMethod = "DELETE"
        _ = try? await cameraData(request)
    }

    /// A picture of the past, and when it was taken.
    func cameraFootageStill(id: String, at date: Date, width: Int, client: String) async throws -> (Data, Date) {
        guard CameraID.isValid(id) else { throw CameraFailure.unknownCamera }
        let (data, http) = try await cameraData(try cameraRequest(
            "api/cameras/\(id)/footage/still",
            query: "at=\(Int64((date.timeIntervalSince1970 * 1000).rounded()))&width=\(width)&client=\(client)", timeout: 20))
        guard http.statusCode == 200 else { throw CameraFootageFailure(status: http.statusCode, retryAfter: false) }
        let taken = http.value(forHTTPHeaderField: "X-Camera-Captured-At").flatMap(Double.init).map { Date(timeIntervalSince1970: $0 / 1000) }
        return (data, taken ?? date)
    }

    /// The small picture of the time around `date`. It may take many seconds
    /// the first time.
    func cameraFootageStrip(id: String, at date: Date) async throws -> (Data, Date) {
        guard CameraID.isValid(id) else { throw CameraFailure.unknownCamera }
        let (data, http) = try await cameraData(try cameraRequest(
            "api/cameras/\(id)/footage/still",
            query: "at=\(Int64((date.timeIntervalSince1970 * 1000).rounded()))&strip=1", timeout: 40))
        guard http.statusCode == 200 else { throw CameraFootageFailure(status: http.statusCode, retryAfter: false) }
        let taken = http.value(forHTTPHeaderField: "X-Camera-Captured-At").flatMap(Double.init).map { Date(timeIntervalSince1970: $0 / 1000) }
        return (data, taken ?? date)
    }

    /// Saves a part of a recording as an MP4 file in the temporary folder.
    func cameraClip(id: String, from: Date, to: Date, name: String) async throws -> (URL, start: Date?) {
        guard CameraID.isValid(id) else { throw CameraFailure.unknownCamera }
        func millis(_ date: Date) -> Int64 { Int64((date.timeIntervalSince1970 * 1000).rounded()) }
        let request = try cameraRequest("api/cameras/\(id)/footage/clip", query: "from=\(millis(from))&to=\(millis(to))&quality=high", timeout: 300)
        let (file, response) = try await session.download(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            try? FileManager.default.removeItem(at: file)
            throw CameraFootageFailure(status: (response as? HTTPURLResponse)?.statusCode ?? 0, retryAfter: false)
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("camera-clip-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let to = folder.appendingPathComponent(name)
        try FileManager.default.moveItem(at: file, to: to)
        let start = http.value(forHTTPHeaderField: "X-Camera-Captured-At").flatMap(Double.init).map { Date(timeIntervalSince1970: $0 / 1000) }
        return (to, start)
    }
}

/// Why recorded video does not play.
enum CameraFootageFailure: Error, Equatable {
    /// Nothing was recorded then or later.
    case nothing
    /// It was only a moment ago.
    case recent
    case busy
    /// The stream ended: nobody asked for it for a while.
    case ended
    /// A newer request took its place.
    case superseded
    case other(String)

    init(status: Int, retryAfter: Bool) {
        switch status {
        case 404: self = .nothing
        case 409: self = .superseded
        case 410: self = .ended
        case 425: self = .recent
        case 429, 503: self = .busy
        case 401: self = .other("This token may not see recordings.")
        case 403: self = .other("This recording may not be seen: the gateway or the camera system does not allow it.")
        case 502, 504: self = .other("The camera system did not answer the gateway.")
        default: self = .other("The gateway answered \(status).")
        }
    }

    init(_ error: Error) {
        switch error {
        case let failure as CameraFootageFailure: self = failure
        case let failure as CameraFailure: self = .other(failure.message)
        default: self = .other(error.localizedDescription)
        }
    }

    var title: String {
        switch self {
        case .nothing: return "Nothing recorded"
        case .recent: return "Not recorded yet"
        case .busy: return "Recordings in use"
        case .ended, .superseded, .other: return "Recording unavailable"
        }
    }

    var message: String {
        switch self {
        case .nothing: return "The camera has no video of this time or later."
        case .recent: return "This was only a moment ago. Try again in a few seconds, or watch live."
        case .busy: return "The gateway is playing as many recordings as it can. Try again in a moment."
        case .ended, .superseded: return "The recording was closed. Play it again."
        case .other(let reason): return reason
        }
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
