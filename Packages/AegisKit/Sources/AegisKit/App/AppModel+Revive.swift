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
    /// is in use, then a fresh gateway connection.
    public func reviveConnection() {
        failedAttempts = 0
        guard isConfigured, !demoMode else { return }
        if settings.endpoint.useTailnet {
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
        returnRecord?.path = .restartedTailnet
        disconnect()
        connection = .connecting
        Task { @MainActor [weak self] in
            await TailnetManager.shared.restart()
            guard let self else { return }
            self.revivingTailnet = false
            self.connect()
        }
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
            if settings.endpoint.useTailnet, failedAttempts == Self.attemptsBeforeTailnetRestart {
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
        Task { @MainActor [weak self] in await self?.settleReturn() }
    }

    /// Walks `ReturnPlan` to its end, probing as it asks.
    private func settleReturn() async {
        let useTailnet = settings.endpoint.useTailnet
        var socketAlive: Bool?
        var proxyAlive: Bool?
        while true {
            let step = ReturnPlan.next(
                connection: connection, rebuilding: revivingTailnet, useTailnet: useTailnet, socketAlive: socketAlive,
                proxyAlive: proxyAlive)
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
                // Kept as it was: online already, or on its way.
                if connection == .online { returnCameOnline() }
                return
            case .connect:
                returnRecord?.path = .reconnected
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
                reviveConnection()
                return
            }
        }
    }

    /// Gives the attempt through the surviving node its deadline.
    private func watchSurvivingNode() {
        guard let stamp = returnedAt else { return }
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(ReturnPlan.survivingNodeDeadline * 1_000_000_000))
            // Only for the return that set it, and only while it is open.
            guard let self, self.returnedAt == stamp, self.returnRecord != nil else { return }
            self.survivingNodeDeadlinePassed()
        }
    }

    func survivingNodeDeadlinePassed() {
        // A node already replaced (the attempt failed outright) is new:
        // the deadline was for the old one.
        guard returnRecord?.path == .reconnected,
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
            // Out of time: it must be ended here or the app is killed.
            Task { @MainActor in self?.endGatewayBackgroundTime() }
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
