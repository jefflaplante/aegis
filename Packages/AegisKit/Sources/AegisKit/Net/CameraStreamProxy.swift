import AegisCore
import Foundation
import Network

/// Hands a camera's live stream to the system player.
///
/// AVPlayer fetches HLS with its own network stack: it cannot send this
/// device's token, does not know the gateway's pinned certificate and does
/// not go through the embedded tailnet. So the player is pointed at this
/// proxy instead, on loopback, and every file it asks for is fetched from
/// the gateway by the app's own session.
///
/// It listens on 127.0.0.1 only, on a port the system picks, and answers
/// only paths under a random secret, so another app on the device cannot
/// watch along by guessing the port. It lives exactly as long as one live
/// view.
final class CameraStreamProxy: @unchecked Sendable {
    /// Fetches one file of the stream. Throws when the gateway cannot be
    /// asked at all.
    typealias Fetch = @Sendable (_ file: String, _ query: String?) async throws -> CameraLiveResponse

    private let fetch: Fetch
    private let secret: String
    private let queue = DispatchQueue(label: "aegis.camera.proxy")
    private var listener: NWListener?
    private var connections: [ObjectIdentifier: NWConnection] = [:]
    private var stopped = false
    /// Called (on no particular queue) when the gateway refused a file or
    /// could not be reached, with the reason.
    private let onFailure: @Sendable (CameraFailure) -> Void

    init(fetch: @escaping Fetch, onFailure: @escaping @Sendable (CameraFailure) -> Void) {
        self.fetch = fetch
        self.onFailure = onFailure
        var bytes = [UInt8](repeating: 0, count: 16)
        for index in bytes.indices { bytes[index] = UInt8.random(in: 0...255) }
        secret = bytes.map { String(format: "%02x", $0) }.joined()
    }

    /// Starts listening and returns the playlist address for the player.
    func start() async throws -> URL {
        let parameters = NWParameters.tcp
        // Bound to loopback, which is what keeps other machines out.
        // (`acceptLocalOnly` on top of it resets every connection in the
        // iOS Simulator.)
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        let listener = try NWListener(using: parameters)
        listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }

        let port: UInt16 = try await withCheckedThrowingContinuation { continuation in
            // The handler runs on the proxy's queue only.
            let once = Once()
            listener.stateUpdateHandler = { state in
                guard !once.done else { return }
                switch state {
                case .ready:
                    once.done = true
                    if let port = listener.port?.rawValue {
                        continuation.resume(returning: port)
                    } else {
                        continuation.resume(throwing: CameraFailure.other("The live view could not be started on this device."))
                    }
                case .failed(let error):
                    once.done = true
                    continuation.resume(throwing: CameraFailure.other("The live view could not be started on this device: \(error.localizedDescription)"))
                case .cancelled:
                    once.done = true
                    continuation.resume(throwing: CancellationError())
                default:
                    break
                }
            }
            queue.sync { self.listener = listener }
            listener.start(queue: queue)
        }
        guard let url = URL(string: "http://127.0.0.1:\(port)/\(secret)/\(CameraLiveFile.playlist)") else {
            throw CameraFailure.other("The live view could not be started on this device.")
        }
        return url
    }

    func stop() {
        queue.async {
            self.stopped = true
            self.listener?.cancel()
            self.listener = nil
            for connection in self.connections.values { connection.cancel() }
            self.connections.removeAll()
        }
    }

    // MARK: One connection, one request

    private func accept(_ connection: NWConnection) {
        guard !stopped else {
            connection.cancel()
            return
        }
        let key = ObjectIdentifier(connection)
        connections[key] = connection
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled: self?.connections.removeValue(forKey: key)
            default: break
            }
        }
        connection.start(queue: queue)
        read(connection, buffered: Data())
    }

    private func read(_ connection: NWConnection, buffered: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { [weak self] data, _, complete, error in
            guard let self else { return }
            var buffer = buffered
            if let data { buffer.append(data) }
            if let end = buffer.range(of: Data("\r\n\r\n".utf8)) {
                self.handle(connection, head: buffer[buffer.startIndex..<end.lowerBound])
            } else if error != nil || complete || buffer.count > 16384 {
                connection.cancel()
            } else {
                self.read(connection, buffered: buffer)
            }
        }
    }

    private func handle(_ connection: NWConnection, head: Data) {
        guard let request = CameraProxyRequest(head: head, secret: secret) else {
            respond(connection, status: 404, contentType: nil, body: Data(), includeBody: true)
            return
        }
        let fetch = self.fetch
        let onFailure = self.onFailure
        Task { [weak self] in
            var status = 502
            var contentType: String?
            var body = Data()
            do {
                let answer = try await fetch(request.file, request.query)
                status = answer.status
                contentType = answer.contentType
                if answer.status == 200 {
                    body = answer.body
                } else {
                    onFailure(CameraFailure(status: answer.status, retryAfter: answer.retryAfter))
                }
            } catch let failure as CameraFailure {
                onFailure(failure)
            } catch is CancellationError {
                // The view went away.
            } catch {
                onFailure(.other(error.localizedDescription))
            }
            self?.queue.async {
                self?.respond(connection, status: status, contentType: contentType, body: body, includeBody: !request.headOnly)
            }
        }
    }

    private func respond(_ connection: NWConnection, status: Int, contentType: String?, body: Data, includeBody: Bool) {
        var head = "HTTP/1.1 \(status) \(status == 200 ? "OK" : "Error")\r\n"
        if let contentType, CameraProxyRequest.isHeaderSafe(contentType) { head += "Content-Type: \(contentType)\r\n" }
        head += "Content-Length: \(body.count)\r\n"
        head += "Cache-Control: no-store\r\n"
        head += "Connection: close\r\n\r\n"
        var out = Data(head.utf8)
        if includeBody { out.append(body) }
        connection.send(content: out, completion: .contentProcessed { _ in connection.cancel() })
    }
}

private final class Once: @unchecked Sendable {
    var done = false
}

/// The request line of what the player asked the proxy for.
struct CameraProxyRequest: Equatable {
    var file: String
    var query: String?
    var headOnly: Bool

    /// Nil unless it is a GET or HEAD for a stream file under `secret`.
    init?(head: Data, secret: String) {
        guard let text = String(data: head, encoding: .utf8),
              let line = text.split(separator: "\r\n", maxSplits: 1, omittingEmptySubsequences: false).first else { return nil }
        let parts = line.split(separator: " ")
        guard parts.count == 3, parts[2].hasPrefix("HTTP/1.") else { return nil }
        guard parts[0] == "GET" || parts[0] == "HEAD" else { return nil }
        headOnly = parts[0] == "HEAD"
        let target = parts[1]
        let pathEnd = target.firstIndex(of: "?") ?? target.endIndex
        let path = target[..<pathEnd]
        let prefix = "/\(secret)/"
        guard path.hasPrefix(prefix) else { return nil }
        let name = String(path.dropFirst(prefix.count))
        guard CameraLiveFile.isValid(name) else { return nil }
        file = name
        if pathEnd < target.endIndex {
            let raw = String(target[target.index(after: pathEnd)...])
            // What the relay puts in a playlist, and nothing that could
            // start a header or another request.
            guard raw.count <= 512, raw.range(of: #"^[A-Za-z0-9._~%&=+-]*$"#, options: .regularExpression) != nil else { return nil }
            query = raw.isEmpty ? nil : raw
        } else {
            query = nil
        }
    }

    static func isHeaderSafe(_ value: String) -> Bool {
        value.count <= 200 && value.unicodeScalars.allSatisfy { $0.isASCII && $0.value >= 0x20 && $0.value != 0x7F }
    }
}
