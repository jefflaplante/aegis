import Foundation
import Network

#if canImport(TailscaleKit)
import TailscaleKit
#endif

public enum TailnetStatus: Equatable, Sendable {
    case off
    /// This build was made without TailscaleKit (see scripts/build-tailscalekit.sh).
    case unavailable
    case starting
    /// The node is waiting for the user to approve it in a browser.
    case needsLogin(URL)
    case running(address: String?)
    case failed(String)
}

public enum TailnetError: LocalizedError {
    case unavailable
    case startFailed(String)

    public var errorDescription: String? {
        switch self {
        case .unavailable:
            return "This build does not include the embedded tailnet. Run scripts/build-tailscalekit.sh and rebuild."
        case .startFailed(let detail):
            return "Could not join the tailnet: \(detail)"
        }
    }
}

/// The app's own tailnet node. It runs inside the process (userspace
/// WireGuard), so it needs no VPN profile and does not use the system VPN
/// slot: only this app's traffic to the gateway goes through it. Requests
/// use a URLSession whose proxy is the node's loopback SOCKS5 listener.
///
/// One node runs at a time. Asking for it again with the same device name
/// and control server reuses it; asking with different ones replaces it.
public actor TailnetManager {
    public static let shared = TailnetManager()

    private var statusHandler: (@Sendable (TailnetStatus) -> Void)?
    /// What the running node was started with.
    private var running: (hostName: String, controlURL: String)?
    /// The loopback proxy settings of the running node.
    private var proxied: URLSessionConfiguration?

    public static var isSupported: Bool {
        #if canImport(TailscaleKit)
        return true
        #else
        return false
        #endif
    }

    /// How long the node's local proxy has to accept a connection before
    /// the node is taken for dead. A live one answered in 389 ms on an
    /// iPhone just woken after two minutes away, so half a second was too
    /// close: a slower wake would have restarted a working node.
    public static let proxyCheckTimeout: TimeInterval = 1.5

    /// Whether a TCP connection to a loopback port is accepted within
    /// `timeout`.
    static func accepts(host: String, port: Int, timeout: TimeInterval) async -> Bool {
        guard let port = NWEndpoint.Port(rawValue: UInt16(clamping: port)) else { return false }
        let connection = NWConnection(host: NWEndpoint.Host(host), port: port, using: .tcp)
        let once = ProbeOnce()
        let alive = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if once.first() { continuation.resume(returning: true) }
                case .failed, .waiting, .cancelled:
                    if once.first() { continuation.resume(returning: false) }
                default:
                    break
                }
            }
            connection.start(queue: .global())
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                if once.first() { continuation.resume(returning: false) }
            }
        }
        connection.stateUpdateHandler = nil
        connection.cancel()
        return alive
    }

    /// A session configuration that dials through the node, started first
    /// when it is not running.
    static func configuration(for settings: AppSettings) async throws -> URLSessionConfiguration {
        // A test run's loopback address stands in for the tailnet.
        if TestGateway.current != nil { return .ephemeral }
        return try await shared.start(
            hostName: settings.tailnet.hostName, controlURL: settings.tailnet.controlURL,
            authKey: Keychain.read(.tailnetAuthKey))
    }

    public func onStatus(_ handler: @escaping @Sendable (TailnetStatus) -> Void) {
        statusHandler = handler
    }

    fileprivate func publish(_ status: TailnetStatus) {
        statusHandler?(status)
    }

    /// Where the node keeps its key and state. Excluded from backups: a
    /// restored copy of a node key on another device would be the same node.
    private static func stateDirectory() throws -> URL {
        let base = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        var dir = base.appendingPathComponent("Aegis/tailnet", isDirectory: true)
        try FileManager.default.createDirectory(
            at: dir, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? dir.setResourceValues(values)
        return dir
    }

    #if canImport(TailscaleKit)
    /// Where the running node's local proxy listens.
    private var loopback: (host: String, port: Int)?

    /// Whether the running node's local proxy still accepts connections.
    /// After the app was suspended the node can look up while its
    /// listener is gone; this tells the two apart without tearing
    /// anything down. False when no node is running.
    public func proxyAlive(timeout: TimeInterval = TailnetManager.proxyCheckTimeout) async -> Bool {
        guard let loopback else { return false }
        return await Self.accepts(host: loopback.host, port: loopback.port, timeout: timeout)
    }

    /// For a node left running unused while the app may have been
    /// suspended: nothing when none runs or its proxy still answers.
    public func restartIfDead() async {
        guard loopback != nil, await !proxyAlive() else { return }
        await restart()
    }

    private var node: TailscaleNode?
    private var localAPI: LocalAPIClient?
    private var processor: MessageProcessor?
    private var watcher: BusWatcher?

    /// Joins the tailnet (or reuses the running node) and returns a
    /// URLSession configuration that dials through it: the caller makes
    /// the session, so it can attach its own delegate (the certificate
    /// pin). Suspends until the node is up, which includes waiting for a
    /// browser login when no auth key is set.
    public func start(hostName: String, controlURL: String, authKey: String?) async throws -> URLSessionConfiguration {
        // A start whose node was thrown away under it (a restart from the
        // health upload while the conversation's connection was bringing
        // one up, say) is not a failure of the caller's: it brings up the
        // next one. Bounded, should restarts keep coming.
        var superseded = 0
        while true {
            do {
                return try await startOnce(hostName: hostName, controlURL: controlURL, authKey: authKey)
            } catch is Superseded where superseded < 3 && !Task.isCancelled {
                superseded += 1
            }
        }
    }

    /// A bring-up abandoned by `restart`, `stop` or `reset`.
    private struct Superseded: LocalizedError {
        var errorDescription: String? { "The tailnet node was restarted while it was starting." }
    }

    private func startOnce(hostName: String, controlURL: String, authKey: String?) async throws -> URLSessionConfiguration {
        if let proxied, let running, running.hostName == hostName, running.controlURL == controlURL {
            return Self.copy(proxied)
        }
        // Two callers can ask at once (the conversation's connection and a
        // health upload woken in the background): the second waits for the
        // node the first is bringing up, and does not tear it down to
        // start another.
        if let coming = bringingUp {
            if coming.hostName == hostName, coming.controlURL == controlURL {
                return Self.copy(try await coming.task.value)
            }
            // Other settings: let that start end, then replace its node.
            _ = try? await coming.task.value
            if bringingUp?.task == coming.task { bringingUp = nil }
        }
        let task = Task { try await self.bringUp(hostName: hostName, controlURL: controlURL, authKey: authKey) }
        bringingUp = (hostName, controlURL, task)
        defer { if bringingUp?.task == task { bringingUp = nil } }
        return Self.copy(try await task.value)
    }

    /// The start that is under way, if any.
    private var bringingUp: (hostName: String, controlURL: String, task: Task<URLSessionConfiguration, Error>)?

    /// Forgets the start under way: it is cancelled, and whoever waits on
    /// it is told to start again, rather than joining a node that is
    /// being torn down. Its `up()` may never return once the node is
    /// closed (libtailscale does not cancel it), so nobody may wait on it
    /// after this.
    private func abandonBringUp() {
        bringingUp?.task.cancel()
        bringingUp = nil
    }

    private func bringUp(hostName: String, controlURL: String, authKey: String?) async throws -> URLSessionConfiguration {
        // A node started with other settings (or one that failed half way)
        // is replaced, not reused.
        await teardown()
        try Self.stillWanted()
        publish(.starting)
        do {
            let dir = try Self.stateDirectory()
            let config = Configuration(
                hostName: hostName.isEmpty ? Self.defaultHostName : hostName,
                path: dir.path,
                authKey: (authKey?.isEmpty ?? true) ? nil : authKey,
                controlURL: controlURL.isEmpty ? kDefaultControlURL : controlURL,
                ephemeral: false)
            let node = try TailscaleNode(config: config, logger: nil)
            self.node = node

            let api = LocalAPIClient(localNode: node, logger: nil)
            self.localAPI = api
            let watcher = BusWatcher { [weak self] status in
                Task { await self?.publish(status) }
            }
            self.watcher = watcher
            self.processor = try await api.watchIPNBus(mask: [.initialState], consumer: watcher)
            try Self.stillWanted()

            try await Self.up(node)
            try Self.stillWanted()

            // Ephemeral: nothing about gateway traffic is written to disk,
            // as on the direct path.
            let sessionConfig = URLSessionConfiguration.ephemeral
            let listener = try await sessionConfig.proxyVia(node)
            try Self.stillWanted()
            if let host = listener.ip, let port = listener.port { self.loopback = (host, port) }
            sessionConfig.waitsForConnectivity = false
            sessionConfig.timeoutIntervalForRequest = 30
            self.proxied = sessionConfig
            self.running = (hostName, controlURL)

            let addresses = try? await node.addrs()
            try Self.stillWanted()
            publish(.running(address: addresses?.ip4 ?? addresses?.ip6))
            return sessionConfig
        } catch {
            if Task.isCancelled {
                // Abandoned: the restart that abandoned it has closed this
                // start's node already, and whatever runs now is that
                // restart's. Nothing here may be torn down.
                throw Superseded()
            }
            await teardown()
            publish(.failed(error.localizedDescription))
            throw TailnetError.startFailed(error.localizedDescription)
        }
    }

    /// Throws when this start was abandoned while it waited.
    private static func stillWanted() throws {
        if Task.isCancelled { throw Superseded() }
    }

    /// `node.up()`, given up on when the task is cancelled. It waits for
    /// the node to reach the tailnet with no deadline, and closing the node
    /// does not end it (libtailscale: "TODO: cancel Up"), so a start
    /// abandoned while it waited would otherwise never return.
    private static func up(_ node: TailscaleNode) async throws {
        let wait = UpWait()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                wait.install(continuation)
                Task.detached {
                    do {
                        try await node.up()
                        wait.finish(nil)
                    } catch {
                        wait.finish(error)
                    }
                }
            }
        } onCancel: {
            wait.finish(CancellationError())
        }
    }

    public func stop() async {
        abandonBringUp()
        await teardown()
        publish(.off)
    }

    /// Stops the node but keeps its identity, so the next `start` brings up
    /// a fresh one as the same device. For a node whose sockets the system
    /// took away while the app was suspended: it still looks up, and its
    /// loopback proxy refuses every connection.
    public func restart() async {
        abandonBringUp()
        await teardown()
        publish(.starting)
    }

    /// Stops the node and forgets its identity on this device: the next
    /// start registers as a new device (and needs approving again). For a
    /// node that was removed from the tailnet, or one stuck on a bad key.
    public func reset() async throws {
        abandonBringUp()
        await teardown()
        publish(.off)
        let dir = try Self.stateDirectory()
        for entry in (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] {
            try FileManager.default.removeItem(at: entry)
        }
    }

    /// The closing of the nodes torn down so far, in order.
    private var closing: Task<Void, Never>?

    private func teardown() async {
        // Everything is taken off the actor before the first wait: a start
        // that runs while this waits records a new node, which is not
        // this teardown's to close (it used to be, or to be forgotten
        // still running).
        let processor = self.processor
        let node = self.node
        self.processor = nil
        self.node = nil
        watcher = nil
        localAPI = nil
        proxied = nil
        running = nil
        loopback = nil
        // Each waits for the ones before it, and a start tears down before
        // it begins: a new node never starts on the state directory while
        // the old one is still closing.
        let previous = closing
        let close = Task {
            if let previous { await Self.wait(for: previous, atMost: Self.closeDeadline) }
            await processor?.cancel()
            // Close explicitly: the sessions made from the proxy settings
            // must not keep dialing a listener that is going away.
            try? await node?.close()
        }
        closing = close
        await Self.wait(for: close, atMost: Self.closeDeadline)
    }

    /// How long a teardown waits for a node to close. One that never
    /// answers (its sockets lost while the app was suspended, say) must
    /// not hold up every start, restart and stop after it.
    private static let closeDeadline: TimeInterval = 10

    private static func wait(for task: Task<Void, Never>, atMost seconds: TimeInterval) async {
        let once = ProbeOnce()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            Task {
                await task.value
                if once.first() { continuation.resume() }
            }
            Task {
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                if once.first() { continuation.resume() }
            }
        }
    }

    private static func copy(_ configuration: URLSessionConfiguration) -> URLSessionConfiguration {
        // swiftlint:disable:next force_cast
        configuration.copy() as! URLSessionConfiguration
    }

    private static var defaultHostName: String {
        #if os(iOS)
        return "aegis-ios"
        #else
        return "aegis-mac"
        #endif
    }
    #else
    public func start(hostName: String, controlURL: String, authKey: String?) async throws -> URLSessionConfiguration {
        publish(.unavailable)
        throw TailnetError.unavailable
    }

    public func stop() async {
        publish(.off)
    }

    public func restart() async {}
    public func restartIfDead() async {}

    public func proxyAlive(timeout: TimeInterval = TailnetManager.proxyCheckTimeout) async -> Bool { false }

    public func reset() async throws {
        publish(.off)
    }
    #endif
}

#if canImport(TailscaleKit)
/// One wait on `node.up()`: resumed once, by the node or by a
/// cancellation, whichever comes first. A cancellation that comes before
/// the continuation is in place is kept and delivered when it is.
private final class UpWait: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Void, Error>?
    private var outcome: Result<Void, Error>?
    private var resumed = false

    func install(_ continuation: CheckedContinuation<Void, Error>) {
        let early: Result<Void, Error>? = lock.withLock {
            if let outcome {
                resumed = true
                return outcome
            }
            self.continuation = continuation
            return nil
        }
        if let early { continuation.resume(with: early) }
    }

    func finish(_ error: Error?) {
        let result: Result<Void, Error> = error.map { .failure($0) } ?? .success(())
        let waiting: CheckedContinuation<Void, Error>? = lock.withLock {
            if resumed || outcome != nil { return nil }
            guard let continuation else {
                outcome = result
                return nil
            }
            resumed = true
            self.continuation = nil
            return continuation
        }
        waiting?.resume(with: result)
    }
}
#endif

/// True for the first caller only.
private final class ProbeOnce: @unchecked Sendable {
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

#if canImport(TailscaleKit)
/// Follows the node's state so the UI can show a login link when the
/// tailnet wants the device approved.
private actor BusWatcher: MessageConsumer {
    private let report: @Sendable (TailnetStatus) -> Void

    init(report: @escaping @Sendable (TailnetStatus) -> Void) {
        self.report = report
    }

    func notify(_ notify: Ipn.Notify) async {
        if let text = notify.BrowseToURL, let url = URL(string: text), url.scheme == "https" {
            report(.needsLogin(url))
        }
        if let state = notify.State {
            switch state {
            case .Starting: report(.starting)
            case .NeedsMachineAuth: report(.failed("An admin must approve this device on the tailnet."))
            default: break
            }
        }
    }

    func error(_ error: any Error) {
        // The bus is advisory here; node.up() reports real failures.
    }
}
#endif
