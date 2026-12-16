import Foundation

/// What to do with the gateway connection when the app comes back to the
/// front. Nothing here touches a socket: it is told what is known and
/// says the next step, so the order of the checks can be tested.
///
/// The order is cheapest first. A connection that still answers is kept,
/// however long the app was away. One that does not is made again
/// through the tailnet node that is already running, when the node's
/// local proxy still accepts connections; only a node whose proxy is dead
/// is thrown away and started again, which is the slow path.
enum ReturnPlan {
    enum Step: Equatable {
        /// Leave everything as it is.
        case keep
        /// Ask the gateway for a pong on the socket that is open.
        case probeSocket
        /// See whether the tailnet node's local proxy still accepts a
        /// connection.
        case probeProxy
        /// A new gateway connection, through the node that is running
        /// (or directly, off the tailnet).
        case connect
        /// A new tailnet node, then a new gateway connection.
        case restartTailnet
    }

    /// `socketAlive` and `proxyAlive` are nil until they have been
    /// probed. `rebuilding` is a tailnet restart already under way.
    static func next(
        connection: ConnectionState, rebuilding: Bool, useTailnet: Bool, socketAlive: Bool? = nil, proxyAlive: Bool? = nil
    ) -> Step {
        // Already on its way up: a second start would only undo the first.
        if rebuilding || connection == .connecting { return .keep }
        if connection == .online {
            guard let socketAlive else { return .probeSocket }
            if socketAlive { return .keep }
        }
        guard useTailnet else { return .connect }
        guard let proxyAlive else { return .probeProxy }
        return proxyAlive ? .connect : .restartTailnet
    }

    /// How long the first attempt through a node that survived the
    /// suspension may take to reach the gateway. Its proxy accepting a
    /// connection does not prove the tunnel behind it still works, and a
    /// stale one would otherwise hang for the whole request timeout.
    static let survivingNodeDeadline: TimeInterval = 3

    /// The deadline ran out: whether to give up on the surviving node and
    /// start a new one. Not when the gateway answered, when a restart is
    /// already under way, or when the connection stopped for good (a
    /// refused token is not the node's fault).
    static func restartsAfterDeadline(connection: ConnectionState, rebuilding: Bool) -> Bool {
        if rebuilding { return false }
        switch connection {
        case .connecting, .retrying: return true
        case .online, .idle, .failed: return false
        }
    }

    /// Whether to ask iOS for time when the app leaves the front: only
    /// while there is a connection to keep, or one coming up.
    static func holdsBackgroundTime(connection: ConnectionState, configured: Bool, demo: Bool) -> Bool {
        guard configured, !demo else { return false }
        switch connection {
        case .online, .connecting, .retrying: return true
        case .idle, .failed: return false
        }
    }
}

/// One return to the front, timed: how long the app was away, what was
/// done about the connection, and how long until the gateway was
/// answering again. The last one is shown in the Gateway sheet, so the
/// wait can be read off a real device.
struct ReturnRecord: Equatable {
    enum Path: String { case kept, reconnected, restartedTailnet }

    var away: TimeInterval
    var path: Path = .kept
    /// The pong, when the socket was asked for one.
    var socketProbe: TimeInterval?
    /// The connection to the node's proxy, when it was tried.
    var proxyProbe: TimeInterval?
    /// The surviving node did not reach the gateway in time and was
    /// replaced.
    var deadlineFired = false
    /// From the return to the gateway answering. Nil while it is not, and
    /// 0 for a connection that was kept without a probe.
    var online: TimeInterval?

    var summary: String {
        func ms(_ seconds: TimeInterval) -> String { "\(Int((seconds * 1000).rounded())) ms" }
        var parts = ["away \(Int(away.rounded())) s"]
        switch path {
        case .kept: parts.append("connection kept")
        case .reconnected: parts.append("reconnected")
        case .restartedTailnet: parts.append("tailnet restarted")
        }
        if let socketProbe { parts.append("ping \(ms(socketProbe))") }
        if let proxyProbe { parts.append("proxy check \(ms(proxyProbe))") }
        if deadlineFired { parts.append("old node gave no answer in \(Int(ReturnPlan.survivingNodeDeadline)) s") }
        if let online { parts.append("online after \(ms(online))") } else { parts.append("not online yet") }
        return parts.joined(separator: ", ")
    }
}
