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

    private func bringUp(hostName: String, controlURL: String, authKey: String?) async throws -> URLSessionConfiguration {
        // A node started with other settings (or one that failed half way)
        // is replaced, not reused.
        await teardown()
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

            try await node.up()

            // Ephemeral: nothing about gateway traffic is written to disk,
            // as on the direct path.
            let sessionConfig = URLSessionConfiguration.ephemeral
            let listener = try await sessionConfig.proxyVia(node)
            if let host = listener.ip, let port = listener.port { self.loopback = (host, port) }
            sessionConfig.waitsForConnectivity = false
            sessionConfig.timeoutIntervalForRequest = 30
            self.proxied = sessionConfig
            self.running = (hostName, controlURL)

            let addresses = try? await node.addrs()
            publish(.running(address: addresses?.ip4 ?? addresses?.ip6))
            return sessionConfig
        } catch {
            await teardown()
            publish(.failed(error.localizedDescription))
            throw TailnetError.startFailed(error.localizedDescription)
        }
    }

    public func stop() async {
        await teardown()
        publish(.off)
    }

    /// Stops the node but keeps its identity, so the next `start` brings up
    /// a fresh one as the same device. For a node whose sockets the system
    /// took away while the app was suspended: it still looks up, and its
    /// loopback proxy refuses every connection.
    public func restart() async {
        await teardown()
        publish(.starting)
    }

    /// Stops the node and forgets its identity on this device: the next
    /// start registers as a new device (and needs approving again). For a
    /// node that was removed from the tailnet, or one stuck on a bad key.
    public func reset() async throws {
        await teardown()
        publish(.off)
        let dir = try Self.stateDirectory()
        for entry in (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [] {
            try FileManager.default.removeItem(at: entry)
        }
    }

    private func teardown() async {
        await processor?.cancel()
        processor = nil
        watcher = nil
        localAPI = nil
        proxied = nil
        running = nil
        loopback = nil
        // Close explicitly: the sessions made from the proxy settings must
        // not keep dialing a listener that is going away.
        try? await node?.close()
        node = nil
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

    public func proxyAlive(timeout: TimeInterval = TailnetManager.proxyCheckTimeout) async -> Bool { false }

    public func reset() async throws {
        publish(.off)
    }
    #endif
}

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
