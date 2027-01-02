import AegisCore
import AegisScene
import Foundation
import os
#if os(iOS)
import UIKit
#endif

/// What the model keeps about the way to the gateway. Nothing here is
/// published; the route itself is (`AppModel.activeRoute`).
@MainActor
final class RouteState {
    /// The network the connection was made on (`NetworkReach.signature`).
    var network = ""
    /// When the connect under way set out, for Diagnostics.
    var began: UInt64?
    /// Looks for the gateway on the local network while the tailnet is
    /// used, and the node's end while the local network is.
    var watch: Task<Void, Never>?
    var nodeStop: Task<Void, Never>?
    var change: Task<Void, Never>?
    var observing = false
    /// The messages not yet taken, and since when they are the same ones.
    var sent: (records: [SentRecord], since: Date) = ([], .distantPast)
}

/// The local network route: taken, left and come back to without the user
/// doing anything. Which address it is and whether it may be trusted is
/// decided in `RouteResolver`.
extension AppModel {
    static let routeLog = Logger(subsystem: "dev.aegis.client", category: "route")

    /// How long the tailnet node is kept once the local network works, for
    /// a quick way back.
    private static let nodeLinger: UInt64 = 120_000_000_000

    /// Whether the connection goes, or is about to go, through the tailnet
    /// node. The switch being on does not say so: on a LAN route there may
    /// be no node at all.
    var usesNode: Bool { activeRoute.map { $0.kind == .tailnet } ?? settings.endpoint.useTailnet }

    /// What requests beside the conversation's socket dial.
    var dialledEndpoint: Endpoint { activeRoute?.endpoint ?? settings.endpoint }

    private var inFront: Bool {
        #if os(iOS)
        return UIApplication.shared.applicationState == .active
        #else
        return true
        #endif
    }

    func routeTaken(_ route: DialRoute) {
        activeRoute = route
        routes.network = NetworkWatch.shared.current?.signature ?? ""
        Self.routeLog.info("route: \(route.kind.metricLabel.name, privacy: .public)")
        routes.nodeStop?.cancel()
        routes.nodeStop = nil
        guard route.kind.isLAN else { return }
        routes.nodeStop = Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.nodeLinger)
            guard !Task.isCancelled, let self, self.activeRoute?.kind.isLAN == true else { return }
            await TailnetManager.shared.stop()
            self.noteTailnet(.off)
        }
    }

    func routeCameOnline() {
        if let began = routes.began, let route = activeRoute {
            Perf.registry.record(.connectionReady, since: began, label: route.kind.metricLabel)
        }
        routes.began = nil
        watchForLAN()
    }

    /// The gateway said where it is on its local network, or no longer
    /// does.
    func learnLAN(_ info: GatewayInfo) {
        guard !demoMode, let route = activeRoute,
              LANStore.shared.learn(info, over: route, configured: settings.endpoint) else { return }
        watchForLAN()
    }

    /// The route in a few words, for the details and the badge.
    var routeText: String {
        guard let kind = activeRoute?.kind else {
            guard settings.endpoint.useTailnet else { return "direct" }
            return settings.endpoint.route == .automatic ? "local network or tailnet" : "through the embedded tailnet"
        }
        switch kind {
        case .direct: return "direct"
        case .tailnet: return "through the embedded tailnet"
        case .lan(encrypted: true): return "local network, encrypted"
        case .lan(encrypted: false): return "local network, not encrypted"
        }
    }

    // MARK: To the local network

    /// While the tailnet is used: asks for the gateway on the local network
    /// now and then (`LANHold` says when) and goes over to it at a moment
    /// nothing is under way. Ends when there is nothing to ask; a change of
    /// network starts it again.
    func watchForLAN() {
        routes.watch?.cancel()
        routes.watch = nil
        let endpoint = settings.endpoint
        guard connection == .online, activeRoute?.kind == .tailnet, endpoint.route == .automatic, !demoMode else { return }
        routes.watch = Task { [weak self] in
            // A connection just made is left alone for a moment.
            var pause: TimeInterval = 5
            while true {
                try? await Task.sleep(nanoseconds: UInt64(max(pause, 1) * 1_000_000_000))
                guard !Task.isCancelled, let self, self.connection == .online, self.activeRoute?.kind == .tailnet else { return }
                let resolver = RouteResolver.shared
                guard await resolver.hasCandidates(for: endpoint) else { return }
                pause = resolver.hold.wait(on: NetworkWatch.shared.current?.signature ?? "")
                if pause > 0 { continue }
                pause = 2
                guard self.inFront, await self.nothingUnderWay() else { continue }
                guard await resolver.lan(for: endpoint) != nil else { continue }
                // Asking took a moment: something may have begun.
                guard !Task.isCancelled, await self.nothingUnderWay(), !Task.isCancelled else { continue }
                self.connect()
                return
            }
        }
    }

    /// No reply streams, nothing is being sent or fetched, and nobody is
    /// speaking: the connection can be changed without anyone noticing.
    func nothingUnderWay() async -> Bool {
        guard conversationIsQuiet else { return false }
        let requests = await connectionRequests()
        return requests == 0 && conversationIsQuiet
    }

    var conversationIsQuiet: Bool {
        guard !voice.isListening, !voice.isSpeaking else { return false }
        // Sent and not yet taken. A message still not taken after a minute
        // never will be, and holds nothing up.
        if sentLog.records != routes.sent.records { routes.sent = (sentLog.records, Date()) }
        if !sentLog.records.isEmpty, Date().timeIntervalSince(routes.sent.since) < 60 { return false }
        return !threads.contains {
            $0.busy || $0.remoteBusy || $0.reattached || $0.awaitingSession || !$0.outbox.isEmpty
                || $0.items.suffix(4).contains(where: \.streaming)
        }
    }

    // MARK: Away from it

    /// A LAN connection ended. Whatever the reason, the answer is the same:
    /// connect again, which asks the local network once more when it had
    /// worked well and takes the tailnet when not.
    func routeEnded(online: TimeInterval?) {
        RouteResolver.shared.hold.ended(on: routes.network, lasted: online)
        failedAttempts = 0
        connect()
    }

    /// Starts following the network. Called once, with the first window.
    func observeNetwork() {
        guard !routes.observing else { return }
        routes.observing = true
        NetworkWatch.shared.onChange { [weak self] reach in
            Task { @MainActor in self?.networkChanged(reach) }
        }
    }

    func networkChanged(_ reach: NetworkReach) {
        // With the tailnet off nothing is different from before. In the
        // background the return to the front looks at the connection.
        guard isConfigured, !demoMode, settings.endpoint.useTailnet, inFront else { return }
        switch RouteChange.next(route: activeRoute?.kind, connection: connection, madeOn: routes.network, now: reach) {
        case .nothing: break
        case .connect:
            Self.routeLog.info("network changed: connecting again")
            failedAttempts = 0
            connect()
        case .check(let grace):
            routes.change?.cancel()
            routes.change = Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(grace * 1_000_000_000))
                guard !Task.isCancelled, let self, let link = self.gateway else { return }
                let alive = await link.ping(timeout: grace > 0 ? 5 : 2)
                guard !Task.isCancelled, self.gateway === link, self.connection == .online else { return }
                if alive {
                    self.routes.network = reach.signature
                    self.watchForLAN()
                } else {
                    self.connect()
                }
            }
        case .tryLAN:
            routes.change?.cancel()
            let endpoint = settings.endpoint
            routes.change = Task { [weak self] in
                guard await RouteResolver.shared.lan(for: endpoint) != nil, !Task.isCancelled, let self,
                      self.connection != .online else { return }
                // A node restart under way is not waited for.
                self.reviveGeneration += 1
                self.revivingTailnet = false
                self.connect()
            }
        }
    }
}

/// What a change of network means for the connection.
enum RouteChange: Equatable {
    case nothing
    /// Connect again at once.
    case connect
    /// See whether the connection still answers, after `grace` seconds.
    case check(grace: TimeInterval)
    /// The tailnet is not there yet: see if the local network is.
    case tryLAN

    static func next(route: GatewayRoute?, connection: ConnectionState, madeOn: String, now: NetworkReach) -> RouteChange {
        if case .lan(let encrypted) = route {
            if !now.isLocal { return .connect }
            if now.signature == madeOn { return .nothing }
            // The same private address is another machine on another
            // network. Encrypted, it could not pass for the gateway;
            // otherwise it is asked to prove itself before anything more
            // is sent.
            return encrypted ? .check(grace: 0) : .connect
        }
        guard now.isSatisfied else { return .nothing }
        switch connection {
        // The node finds its own way onto a new network, given a moment.
        case .online: return .check(grace: 2)
        case .retrying: return .connect
        // No route yet: the connect under way is asking already.
        case .connecting, .failed: return now.isLocal && route != nil ? .tryLAN : .nothing
        case .idle: return .nothing
        }
    }
}
