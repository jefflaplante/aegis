import AegisCore
import AegisScene
import Foundation

/// Decides, for everything that dials the gateway, whether the local
/// network leads to it: the conversation's connection (and the pictures,
/// voice and cameras that go with it) and the uploads that make a session
/// of their own (`HealthSessions`).
///
/// It never fails, it says no: whoever asked then uses the tailnet. A yes
/// means the gateway there signed a number made up for this one question
/// with the key it named earlier over the tailnet, so the token may follow.
final class RouteResolver: @unchecked Sendable {
    static let shared = RouteResolver()

    /// How long the local network gets before the tailnet is used.
    static let budget: TimeInterval = 1

    private let reach: @Sendable () async -> NetworkReach
    private let details: @Sendable (Endpoint) -> LANDetails?
    private let prove: @Sendable (LANCandidate, LANDetails) async -> Bool
    private let budget: TimeInterval
    let hold: LANHold

    init(
        reach: @escaping @Sendable () async -> NetworkReach = { await NetworkWatch.shared.reach() },
        details: @escaping @Sendable (Endpoint) -> LANDetails? = { LANStore.shared.details(for: $0) },
        prove: @escaping @Sendable (LANCandidate, LANDetails) async -> Bool = {
            await GatewayProof.ask($0, details: $1, timeout: RouteResolver.budget)
        },
        budget: TimeInterval = RouteResolver.budget, hold: LANHold = LANHold()
    ) {
        self.reach = reach
        self.details = details
        self.prove = prove
        self.budget = budget
        self.hold = hold
    }

    /// Whether there is anything to try on the network the device is on.
    func hasCandidates(for endpoint: Endpoint) async -> Bool {
        !LANPlan.candidates(endpoint: endpoint, details: details(endpoint), reach: await reach()).isEmpty
    }

    /// The local route to the gateway of `endpoint`, proven just now, or nil.
    func lan(for endpoint: Endpoint) async -> DialRoute? {
        guard endpoint.useTailnet, endpoint.route == .automatic, let known = details(endpoint) else { return nil }
        let network = await reach()
        let candidates = LANPlan.candidates(endpoint: endpoint, details: known, reach: network)
        guard !candidates.isEmpty, hold.allows(on: network.signature) else { return nil }
        let began = Perf.registry.now()
        let found = await first(of: candidates, known)
        if Task.isCancelled { return nil }
        Perf.registry.record(.connectionLANCheck, since: began, label: found?.route.kind.metricLabel ?? .failed)
        if found == nil { hold.failed(on: network.signature) }
        return found?.route
    }

    /// The local network let a request down after all.
    func failed() async { hold.failed(on: await reach().signature) }

    /// The first candidate in order to prove itself. All are asked at once:
    /// an encrypted one wins over a plain one that answered sooner.
    private func first(of candidates: [LANCandidate], _ known: LANDetails) async -> LANCandidate? {
        await withTaskGroup(of: (index: Int, proven: Bool)?.self) { group in
            for (index, candidate) in candidates.enumerated() {
                group.addTask { [prove] in (index, await prove(candidate, known)) }
            }
            group.addTask { [budget] in
                try? await Task.sleep(nanoseconds: UInt64(budget * 1_000_000_000))
                return nil
            }
            var results: [Int: Bool] = [:]
            while let result = await group.next() {
                // Out of time: the best of those that did answer.
                guard let result else { break }
                results[result.index] = result.proven
                if let best = candidates.indices.first(where: { results[$0] != false }), results[best] == true {
                    group.cancelAll()
                    return candidates[best]
                }
                if results.count == candidates.count { break }
            }
            group.cancelAll()
            return candidates.indices.first { results[$0] == true }.map { candidates[$0] }
        }
    }
}

/// Keeps a local network that did not work from being tried over and over:
/// half a minute after the first failure, doubling to ten. Another network
/// starts fresh.
final class LANHold: @unchecked Sendable {
    static let first: TimeInterval = 30
    static let longest: TimeInterval = 600
    /// A LAN connection that lasted this long was a good one.
    static let settled: TimeInterval = 60

    private let now: @Sendable () -> Date
    private let lock = NSLock()
    private var network = ""
    private var failures = 0
    private var until = Date.distantPast

    init(now: @escaping @Sendable () -> Date = { Date() }) { self.now = now }

    func allows(on network: String) -> Bool { wait(on: network) <= 0 }

    /// Seconds until the network may be tried again.
    func wait(on network: String) -> TimeInterval {
        lock.withLock { network == self.network ? max(0, until.timeIntervalSince(now())) : 0 }
    }

    func failed(on network: String) {
        lock.withLock {
            if network != self.network {
                self.network = network
                failures = 0
            }
            failures += 1
            until = now().addingTimeInterval(min(Self.longest, Self.first * pow(2, Double(min(failures, 10) - 1))))
        }
    }

    /// A connection over it ended after `lasted` seconds online (nil: it
    /// never was). A long one is no failure: the network is asked again.
    func ended(on network: String, lasted: TimeInterval?) {
        if let lasted, lasted >= Self.settled { clear() } else { failed(on: network) }
    }

    func clear() {
        lock.withLock {
            failures = 0
            until = .distantPast
        }
    }
}
