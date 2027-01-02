import AegisCore
import AegisScene
import Foundation

public enum ConnectionState: Equatable, Sendable {
    case idle
    case connecting
    case online
    /// Waiting before the next attempt; `reason` is shown to the user.
    case retrying(reason: String)
    /// Will not retry until settings change (bad token, bad URL).
    case failed(reason: String)
}

public enum ConnectionEvent: Sendable {
    case state(ConnectionState)
    case frame(Inbound)
    /// A LAN connection is over, for whatever reason, and will not try
    /// again: the tailnet may be the way now. `online` is how many seconds
    /// it was, nil when it never was.
    case routeEnded(online: TimeInterval?)
}

/// One logical connection to the gateway: connects, authenticates with the
/// bearer token, keeps alive, and reconnects with backoff. Frames and
/// state changes are delivered on `events`.
public final class GatewayConnection: @unchecked Sendable {
    public let events: AsyncStream<ConnectionEvent>
    private let continuation: AsyncStream<ConnectionEvent>.Continuation

    private let url: URL
    private let token: String
    private let session: URLSession
    private let hello: @Sendable (GatewayInfo?) -> ClientHello
    private let route: GatewayRoute

    /// On the local network an answer takes milliseconds, and there is
    /// another way to go: how long a connect, and a pong, may take.
    private static let lanConnectTimeout: TimeInterval = 3
    private static let lanPongTimeout: TimeInterval = 4

    private let lock = NSLock()
    private var task: URLSessionWebSocketTask?
    private var runner: Task<Void, Never>?
    private var stopped = false
    private let outbox: (@Sendable (Data) -> Void)?

    /// `hello` is asked for a fresh greeting on every (re)connect so it can
    /// name the session the client is currently showing. It is given the
    /// gateway's first frame when that is `gateway_info` (it always is from
    /// a current gateway), so the greeting can follow who the connection
    /// acts for: a household member's declares only what a member may use.
    public init(
        url: URL, token: String, session: URLSession, route: GatewayRoute = .direct,
        hello: @escaping @Sendable (GatewayInfo?) -> ClientHello
    ) {
        self.route = route
        self.url = url
        self.token = token
        self.session = session
        self.hello = hello
        self.outbox = nil
        let (stream, continuation) = AsyncStream.makeStream(of: ConnectionEvent.self)
        self.events = stream
        self.continuation = continuation
    }

    /// A connection that opens no socket: every frame sent is encoded as
    /// it would be and handed to `outbox`. For tests that drive the model
    /// with frames and read what it asks for.
    init(outbox: @escaping @Sendable (Data) -> Void) {
        self.route = .direct
        self.url = URL(fileURLWithPath: "/")
        self.token = ""
        self.session = .shared
        self.hello = { _ in ClientHello(client: "test", version: "0", capabilities: []) }
        self.outbox = outbox
        let (stream, continuation) = AsyncStream.makeStream(of: ConnectionEvent.self)
        self.events = stream
        self.continuation = continuation
    }

    public func start() {
        lock.lock()
        defer { lock.unlock() }
        guard runner == nil, !stopped else { return }
        runner = Task { [weak self] in await self?.run() }
    }

    public func stop() {
        lock.lock()
        stopped = true
        let current = task
        let running = runner
        task = nil
        runner = nil
        lock.unlock()
        running?.cancel()
        current?.cancel(with: .goingAway, reason: nil)
        continuation.yield(.state(.idle))
        continuation.finish()
    }

    /// `sent` is called once the socket has taken the frame, from the
    /// task that wrote it (not from the caller's actor).
    public func send<T: Encodable>(_ message: T, sent: (@Sendable () -> Void)? = nil) async throws {
        let data = try WireCodec.encode(message)
        if let outbox {
            outbox(data)
            sent?()
            return
        }
        guard let text = String(data: data, encoding: .utf8) else { return }
        guard let current = currentTask() else { throw URLError(.notConnectedToInternet) }
        try await current.send(.string(text))
        sent?()
    }

    /// Asks the gateway for a pong on the open socket. True when it came
    /// within `timeout`; false when there is no socket, the ping failed
    /// or nothing came back. For a socket that may have died while the
    /// app was suspended and has not said so yet.
    public func ping(timeout: TimeInterval = 2) async -> Bool {
        guard outbox == nil else { return true }
        guard let socket = currentTask() else { return false }
        let once = Once()
        return await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            socket.sendPing { error in
                if once.first() { continuation.resume(returning: error == nil) }
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                if once.first() { continuation.resume(returning: false) }
            }
        }
    }

    /// True for the first caller only.
    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var done = false
        func first() -> Bool {
            lock.withLock {
                if done { return false }
                done = true
                return true
            }
        }
    }

    private var isStopped: Bool {
        lock.withLock { stopped }
    }

    // The lock is only ever taken in these synchronous helpers, never
    // across a suspension point.
    private func currentTask() -> URLSessionWebSocketTask? {
        lock.withLock { task }
    }

    private func setTask(_ socket: URLSessionWebSocketTask) {
        lock.withLock { task = socket }
    }

    private func clearTask(ifStill socket: URLSessionWebSocketTask) {
        lock.withLock {
            if task === socket { task = nil }
        }
    }

    private func run() async {
        var attempt = 0
        var connects = 0
        while !Task.isCancelled, !isStopped {
            Perf.count(.connectionAttempts)
            if connects > 0 { Perf.count(.connectionReconnects) }
            connects += 1
            continuation.yield(.state(.connecting))
            var request = URLRequest(url: url)
            request.timeoutInterval = 20
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            let socket = session.webSocketTask(with: request)
            // Scene snapshots can be large; match the gateway's op budget.
            socket.maximumMessageSize = 4 * 1024 * 1024
            setTask(socket)
            ConnectTiming.began(socket, route: route.metricLabel)
            socket.resume()

            let outcome = await serve(socket)
            ConnectTiming.ended(socket)

            clearTask(ifStill: socket)
            if Task.isCancelled || isStopped { return }

            if route.isLAN {
                // Not even a refused token is final here: whether it is
                // good is for the gateway at its own address to say.
                var lasted: TimeInterval?
                if case .dropped(_, _, let online) = outcome { lasted = online }
                continuation.yield(.routeEnded(online: lasted))
                return
            }
            switch outcome {
            case .rejected(let reason):
                continuation.yield(.state(.failed(reason: reason)))
                return
            case .dropped(let reason, let wasOnline, _):
                attempt = wasOnline ? 1 : attempt + 1
                continuation.yield(.state(.retrying(reason: reason)))
                // 1s, 2s, 4s ... capped at 30s, with jitter so several
                // devices do not reconnect in step.
                let base = min(30.0, pow(2.0, Double(min(attempt, 6) - 1)))
                let delay = base * Double.random(in: 0.7...1.3)
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            }
        }
    }

    private enum Outcome {
        case rejected(String)
        case dropped(reason: String, wasOnline: Bool, online: TimeInterval?)
    }

    private func serve(_ socket: URLSessionWebSocketTask) async -> Outcome {
        var online = false
        var onlineAt: Date?
        let isLAN = route.isLAN
        let opening = Task { [weak socket] in
            guard isLAN else { return }
            try? await Task.sleep(nanoseconds: UInt64(Self.lanConnectTimeout * 1_000_000_000))
            if !Task.isCancelled { socket?.cancel(with: .abnormalClosure, reason: nil) }
        }
        defer { opening.cancel() }
        let pinger = Task { [weak self, weak socket] in
            while isLAN, !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 10_000_000_000)
                guard let self, let socket, !Task.isCancelled else { return }
                if await !self.ping(timeout: Self.lanPongTimeout) { socket.cancel(with: .abnormalClosure, reason: nil) }
            }
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 20_000_000_000)
                guard let socket, !Task.isCancelled else { return }
                socket.sendPing { error in
                    if error != nil { socket.cancel(with: .abnormalClosure, reason: nil) }
                }
            }
        }
        defer { pinger.cancel() }

        do {
            // The gateway speaks first (gateway_info), which also proves the
            // upgrade and the token were accepted.
            while true {
                let message = try await socket.receive()
                let data: Data
                switch message {
                case .string(let text): data = Data(text.utf8)
                case .data(let raw): data = raw
                @unknown default: continue
                }
                let decoding = Perf.begin(.frameDecode)
                let frame = try? WireCodec.decode(data)
                Perf.end(decoding, label: frame?.metricLabel ?? .invalidFrame, size: data.count)
                // When a page was read from the socket, before it waits for
                // the main actor (`RequestPhases`).
                if case .threadHistory(let page)? = frame { Perf.requests.received(page.requestID, now: decoding.start) }
                if case .surfaceSheet(let sheet)? = frame {
                    Perf.sheets.received(sheet.requestID, now: decoding.start, bytes: data.count)
                }
                if !online {
                    online = true
                    onlineAt = Date()
                    opening.cancel()
                    ConnectTiming.firstFrame(socket)
                    continuation.yield(.state(.online))
                    var info: GatewayInfo?
                    if case .gatewayInfo(let first)? = frame { info = first }
                    try? await send(hello(info))
                }
                if let frame {
                    continuation.yield(.frame(frame))
                }
            }
        } catch {
            if let http = socket.response as? HTTPURLResponse {
                switch http.statusCode {
                case 401: return .rejected("The gateway rejected the token.")
                case 403: return .rejected("The gateway refused this device (403). Check the token's role and the tailnet allow-list.")
                default: break
                }
            }
            return .dropped(reason: Self.describe(error), wasOnline: online, online: onlineAt.map { Date().timeIntervalSince($0) })
        }
    }

    private static func describe(_ error: Error) -> String {
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain {
            switch nsError.code {
            case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed: return "Host not found."
            case NSURLErrorCannotConnectToHost: return "Gateway is not answering."
            case NSURLErrorTimedOut: return "Connection timed out."
            case NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost: return "Network is offline."
            case NSURLErrorSecureConnectionFailed, NSURLErrorServerCertificateUntrusted: return "TLS handshake failed."
            default: break
            }
        }
        return "Connection lost."
    }
}
