import Foundation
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
    /// How long in the background before the connection is rebuilt on
    /// return, without waiting for it to be found dead.
    static let staleAfterBackground: TimeInterval = 20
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
        case .retrying:
            failedAttempts += 1
            if settings.endpoint.useTailnet, failedAttempts == Self.attemptsBeforeTailnetRestart {
                // Once per outage: the count keeps climbing, so this does
                // not fire again until the gateway has been reached.
                restartTailnetAndConnect()
            }
        case .connecting, .failed, .idle:
            break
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
            Task { @MainActor in self?.backgroundedAt = Date() }
        })
        lifecycleObservers.append(center.addObserver(
            forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.returnedToForeground() }
        })
        #endif
    }

    func returnedToForeground() {
        let away = backgroundedAt.map { Date().timeIntervalSince($0) } ?? 0
        backgroundedAt = nil
        // A short hop to another app leaves the connection alive; anything
        // longer, or a connection that is already not online, is rebuilt.
        if away >= Self.staleAfterBackground || connection != .online {
            reviveConnection()
        }
        syncTraining()
    }
}
