import Foundation
import os
#if os(iOS)
import UIKit
#endif

/// Getting a dead connection back without relaunching.
///
/// A suspended iPhone app loses its sockets. The gateway connection
/// notices and retries, but with the embedded tailnet there is a second
/// casualty: the tailnet node's local proxy, which every retry dials. The
/// node still reports itself up, so the retries fail for ever with
/// "Gateway is not answering" until the app is relaunched. The cure is to
/// throw the node away and start a new one (as the same device), then
/// connect again.
extension AppModel {
    private static let returnLog = Logger(subsystem: "dev.aegis.client", category: "connection")

    /// Failed attempts in a row, through the tailnet, before the node is
    /// restarted.
    static let attemptsBeforeTailnetRestart = 3

    /// Connects again from scratch: a fresh tailnet node when the tailnet
    /// is in use (not only switched on: AppModel+Route), then a fresh
    /// gateway connection.
    public func reviveConnection() {
        failedAttempts = 0
        guard isConfigured, !demoMode else { return }
        RouteResolver.shared.hold.clear()
        if usesNode {
            restartTailnetAndConnect()
        } else {
            connect()
        }
    }

    /// One restart at a time: a second request while the node is coming
    /// back (the app returning to the front during a retry, say) would
    /// tear down the node the first one is about to connect through.
    private func restartTailnetAndConnect() {
        guard !revivingTailnet else { return }
        revivingTailnet = true
        reviveGeneration += 1
        let generation = reviveGeneration
        returnRecord?.path = .restartedTailnet
        disconnect()
        connection = .connecting
        Task { @MainActor [weak self] in
            await TailnetManager.shared.restart()
            // A restart that was given up on (it took past the deadline and
            // another one was started) leaves the connecting to that one.
            guard let self, self.reviveGeneration == generation else { return }
            self.revivingTailnet = false
            self.connect()
        }
    }

    /// Stamps when the connection began coming up and gives it a deadline.
    /// An attempt on the socket ends by itself (it times out and is
    /// retried), but the tailnet node coming up waits on its control
    /// server with no deadline, and nothing else looks at a connection
    /// that is "connecting": without this it can stay so until the app is
    /// quit.
    func connectionChanged(from old: ConnectionState) {
        guard connection != old else { return }
        if connection == .online { stuckRestarts = 0 }
        guard connection == .connecting else {
            connectingSince = nil
            return
        }
        armConnectingDeadline()
    }

    /// The node is up: what is left is the attempt on the socket, which
    /// gets the whole deadline to itself. One budget for both would start
    /// a working node again in the middle of a slow handshake.
    func tailnetChanged(from old: TailnetStatus) {
        guard case .running = tailnet, connection == .connecting else { return }
        if case .running = old { return }
        armConnectingDeadline()
    }

    private func armConnectingDeadline() {
        let stamp = Date()
        connectingSince = stamp
        let deadline = ReturnPlan.connectingDeadline(restarts: stuckRestarts)
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(deadline * 1_000_000_000))
            // Looked at again while it stays as it is: a check that was
            // passed over (the app not in front, the tailnet waiting on
            // the user) is not the last one.
            while let self, self.connectingSince == stamp, !self.connectingDeadlinePassed(deadline: deadline) {
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }

    /// True when the connection was started again.
    @discardableResult
    func connectingDeadlinePassed(deadline: TimeInterval = ReturnPlan.connectingDeadline) -> Bool {
        #if os(iOS)
        // Not from a short wake in the background (a health delivery): a
        // restart begun there would be frozen half way. The return looks
        // at it instead (`settleReturn`).
        guard UIApplication.shared.applicationState == .active else { return false }
        #endif
        guard isConfigured, !demoMode, connectingIsStuck(now: Date(), deadline: deadline) else { return false }
        Self.returnLog.notice("connecting for \(deadline, privacy: .public) s: starting again")
        stuckRestarts += 1
        startOverStuckConnection()
        return true
    }

    /// Whether the connection has been coming up for too long to be on
    /// its way (`ReturnPlan.connectingIsStuck`). The return to the front
    /// judges by the first deadline, whatever the restarts so far: the
    /// user is looking at it.
    func connectingIsStuck(now: Date, deadline: TimeInterval = ReturnPlan.connectingDeadline) -> Bool {
        let waitingOnUser: Bool
        switch tailnet {
        case .needsLogin, .failed: waitingOnUser = true
        case .off, .unavailable, .starting, .running: waitingOnUser = false
        }
        return ReturnPlan.connectingIsStuck(
            connection: connection, since: connectingSince, now: now, waitingOnUser: waitingOnUser, deadline: deadline)
    }

    /// From scratch, over a tailnet restart that never finished: that one
    /// will not connect when it ends (`reviveGeneration`).
    private func startOverStuckConnection() {
        revivingTailnet = false
        reviveConnection()
    }

    /// Counts failures, and restarts the tailnet node when the gateway
    /// stays out of reach through it. Covers a Mac back from sleep as well
    /// as a phone back from the background.
    func noteConnectionState(_ state: ConnectionState) {
        switch state {
        case .online:
            failedAttempts = 0
            returnCameOnline()
        case .retrying:
            failedAttempts += 1
            if usesNode, failedAttempts == Self.attemptsBeforeTailnetRestart {
                // Once per outage: the count keeps climbing, so this does
                // not fire again until the gateway has been reached.
                restartTailnetAndConnect()
            }
        case .connecting:
            break
        case .failed, .idle:
            // Nothing left to keep alive in the background.
            endGatewayBackgroundTime()
        }
    }

    /// Watches the app going to the background and coming back (iPhone and
    /// iPad). Called once, when the first window appears.
    public func observeAppLifecycle() {
        observeNetwork()
        #if os(iOS)
        guard lifecycleObservers.isEmpty else { return }
        let center = NotificationCenter.default
        lifecycleObservers.append(center.addObserver(
            forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.backgroundedAt = Date()
                self?.holdGatewayBackgroundTime()
            }
        })
        lifecycleObservers.append(center.addObserver(
            forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.returnedToForeground() }
        })
        #endif
    }

    /// Back at the front. What is on screen stays as it is while the
    /// connection is looked at: it is kept when it still answers, made
    /// again through the running tailnet node when only the socket died,
    /// and only then is the node itself restarted (`ReturnPlan`).
    func returnedToForeground() {
        let now = Date()
        let away = backgroundedAt.map { now.timeIntervalSince($0) } ?? 0
        backgroundedAt = nil
        endGatewayBackgroundTime()
        syncTraining()
        guard isConfigured, !demoMode else { return }
        returnedAt = now
        returnRecord = ReturnRecord(away: away)
        // Judged now: a connect begun before the phone was locked counts
        // the minutes it spent suspended.
        let stuck = connectingIsStuck(now: now)
        if stuck { returnRecord?.stuckFor = connectingSince.map { now.timeIntervalSince($0) } }
        // On an unencrypted local connection another machine may have the
        // address by now: the gateway proves itself again before anything
        // is sent to it.
        if activeRoute?.kind == .lan(encrypted: false), !stuck,
           away > 10 || NetworkWatch.shared.current?.signature != routes.network {
            returnRecord?.path = .reconnected
            connect()
            return
        }
        Task { @MainActor [weak self] in
            await self?.settleReturn(stuck: stuck)
            self?.watchForLAN()
        }
    }

    /// Walks `ReturnPlan` to its end, probing as it asks.
    private func settleReturn(stuck: Bool) async {
        let useTailnet = usesNode
        var socketAlive: Bool?
        var proxyAlive: Bool?
        // Only as found on return: what this walk starts is new.
        let stuck = stuck && connection == .connecting
        while true {
            let step = ReturnPlan.next(
                connection: connection, rebuilding: revivingTailnet, useTailnet: useTailnet, socketAlive: socketAlive,
                proxyAlive: proxyAlive, stuck: stuck)
            switch step {
            case .probeSocket:
                let began = Date()
                socketAlive = await gateway?.ping() ?? false
                returnRecord?.socketProbe = Date().timeIntervalSince(began)
            case .probeProxy:
                let began = Date()
                proxyAlive = await TailnetManager.shared.proxyAlive()
                returnRecord?.proxyProbe = Date().timeIntervalSince(began)
            case .keep:
                // Kept as it was: online already, or on its way. The sheet
                // shows this return, not the one before, while it is not
                // online yet.
                if connection == .online {
                    returnCameOnline()
                } else {
                    lastReturn = returnRecord?.summary
                }
                return
            case .connect:
                returnRecord?.path = .reconnected
                if stuck {
                    startOverStuckConnection()
                    return
                }
                connect()
                // The proxy accepted a connection, which is not proof the
                // node can still reach the gateway: one failed attempt
                // through it, or no answer by the deadline, is enough to
                // start a new node. Attempts through the new node keep
                // the usual timeouts.
                if useTailnet {
                    failedAttempts = Self.attemptsBeforeTailnetRestart - 1
                    watchSurvivingNode()
                }
                return
            case .restartTailnet:
                returnRecord?.path = .restartedTailnet
                if stuck {
                    startOverStuckConnection()
                } else {
                    reviveConnection()
                }
                return
            }
        }
    }

    /// The gateway, reached while the app is not in front: a button outside
    /// the app or a push woke it, and a socket from before it was suspended
    /// may be dead though it says it is online.
    func wakeConnection(timeout: TimeInterval) async -> Bool {
        guard isConfigured, !demoMode else { return false }
        if connection != .idle { await settleReturn(stuck: false) }
        return await ensureOnline(timeout: timeout)
    }

    /// Gives the attempt through the surviving node its deadline.
    private func watchSurvivingNode() {
        guard let stamp = returnedAt else { return }
        // The local network is asked first, where there is one to ask.
        let asking = LANStore.shared.details(for: settings.endpoint) == nil ? 0 : RouteResolver.budget
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64((ReturnPlan.survivingNodeDeadline + asking) * 1_000_000_000))
            // Only for the return that set it, and only while it is open.
            guard let self, self.returnedAt == stamp, self.returnRecord != nil else { return }
            self.survivingNodeDeadlinePassed()
        }
    }

    func survivingNodeDeadlinePassed() {
        // A node already replaced (the attempt failed outright) is new:
        // the deadline was for the old one.
        guard returnRecord?.path == .reconnected, usesNode,
            ReturnPlan.restartsAfterDeadline(connection: connection, rebuilding: revivingTailnet)
        else { return }
        returnRecord?.deadlineFired = true
        failedAttempts = 0
        restartTailnetAndConnect()
    }

    /// The gateway is answering: closes the timing of the last return.
    func returnCameOnline() {
        guard var record = returnRecord, let returnedAt else { return }
        record.online = Date().timeIntervalSince(returnedAt)
        returnRecord = nil
        self.returnedAt = nil
        lastReturn = record.summary
        Self.returnLog.info("return: \(record.summary, privacy: .public)")
    }

    /// Asks iOS for time after the app leaves the front (about half a
    /// minute, not promised), so the tailnet node and the socket keep
    /// running through a short hop to another app and the return finds
    /// them alive. Past that the app is suspended and the return has to
    /// connect again.
    func holdGatewayBackgroundTime() {
        #if os(iOS)
        guard gatewayBackgroundTask == 0,
            ReturnPlan.holdsBackgroundTime(connection: connection, configured: isConfigured, demo: demoMode)
        else { return }
        let task = UIApplication.shared.beginBackgroundTask(withName: "aegis.gateway") { [weak self] in
            // Out of time: it must be ended here, before this returns, or
            // the app is killed. Called on the main thread.
            MainActor.assumeIsolated { self?.endGatewayBackgroundTime() }
        }
        guard task != .invalid else { return }
        gatewayBackgroundTask = task.rawValue
        #endif
    }

    func endGatewayBackgroundTime() {
        #if os(iOS)
        guard gatewayBackgroundTask != 0 else { return }
        let task = UIBackgroundTaskIdentifier(rawValue: gatewayBackgroundTask)
        gatewayBackgroundTask = 0
        UIApplication.shared.endBackgroundTask(task)
        #endif
    }
}
