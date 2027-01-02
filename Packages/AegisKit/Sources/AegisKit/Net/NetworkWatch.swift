import Foundation
import Network

/// The network this device is on, as far as the route to the gateway cares.
struct NetworkReach: Equatable, Sendable {
    var isSatisfied: Bool
    /// On Wi-Fi or Ethernet. A VPN on top of them does not change that.
    var isLocal: Bool
    /// Differs between networks: the interfaces and their routers.
    var signature: String

    static let unknown = NetworkReach(isSatisfied: false, isLocal: false, signature: "")

    init(isSatisfied: Bool, isLocal: Bool, signature: String) {
        self.isSatisfied = isSatisfied
        self.isLocal = isLocal
        self.signature = signature
    }

    init(_ path: NWPath) {
        isSatisfied = path.status == .satisfied
        let local = path.availableInterfaces.filter { $0.type == .wifi || $0.type == .wiredEthernet }
        isLocal = isSatisfied && !local.isEmpty
        // IPv4 routers only: IPv6 ones come and go on one network.
        let routers = path.gateways.compactMap { gateway -> String? in
            guard case .hostPort(.ipv4(let ip), _) = gateway else { return nil }
            return "\(ip)"
        }
        signature = (local.map(\.name).sorted() + routers.sorted()).joined(separator: " ")
    }
}

/// Follows the network for as long as the app runs.
final class NetworkWatch: @unchecked Sendable {
    static let shared = NetworkWatch()

    private let monitor = NWPathMonitor()
    private let lock = NSLock()
    private var latest: NetworkReach?
    private var handlers: [@Sendable (NetworkReach) -> Void] = []

    private init() {
        monitor.pathUpdateHandler = { [weak self] path in self?.changed(NetworkReach(path)) }
        monitor.start(queue: DispatchQueue(label: "dev.aegis.network"))
    }

    private func changed(_ reach: NetworkReach) {
        let told: [@Sendable (NetworkReach) -> Void] = lock.withLock {
            guard latest != reach else { return [] }
            latest = reach
            return handlers
        }
        for handler in told { handler(reach) }
    }

    /// Called with every change from now on.
    func onChange(_ handler: @escaping @Sendable (NetworkReach) -> Void) {
        lock.withLock { handlers.append(handler) }
    }

    var current: NetworkReach? { lock.withLock { latest } }

    /// The network now. The first answer takes the system a moment after
    /// launch; without one soon there is none.
    func reach() async -> NetworkReach {
        for _ in 0..<15 {
            if let current { return current }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
        return current ?? .unknown
    }
}
