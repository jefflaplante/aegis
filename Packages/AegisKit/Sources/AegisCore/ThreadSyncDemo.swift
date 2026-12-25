import Foundation

/// Invented threads for the demo (`--demo`): a synced list, an archive with
/// one kept thread, one that expires and one waiting for its summary, and
/// the retention setting. Nothing here is sent anywhere.
public enum ThreadSyncDemo {
    /// A time as the gateway writes it.
    public static func stamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    /// The open list: Main and the two demo threads (ids match the demo
    /// conversations in the app).
    public static func open(now: Date) -> [GatewayThread] {
        let earlier = stamp(now.addingTimeInterval(-3_600))
        return [
            GatewayThread(
                id: Threads.mainID, main: true, title: Threads.mainTitle, sessionKey: "demo-main", position: 0,
                messageCount: 14, lastActivityAt: stamp(now)),
            GatewayThread(
                id: "t-demo-1", title: "Plan the lake trip", sessionKey: "demo-1", position: 1, busy: true,
                messageCount: 2, lastActivityAt: stamp(now)),
            GatewayThread(
                id: "t-demo-2", title: "Meals for the week", sessionKey: "demo-2", position: 2, keep: true,
                messageCount: 6, lastActivityAt: earlier),
        ]
    }

    public static func archived(now: Date) -> [GatewayThread] {
        let day: TimeInterval = 86_400
        return [
            GatewayThread(
                id: "t-demo-a1", title: "Half marathon plan", sessionKey: "demo-a1", keep: true,
                messageCount: 24, lastActivityAt: stamp(now.addingTimeInterval(-3 * day)),
                archivedAt: stamp(now.addingTimeInterval(-2 * day)), retentionState: "kept"),
            GatewayThread(
                id: "t-demo-a2", title: "Compare sleep before and after", sessionKey: "demo-a2",
                messageCount: 9, lastActivityAt: stamp(now.addingTimeInterval(-12 * day)),
                archivedAt: stamp(now.addingTimeInterval(-10 * day)),
                expiresAt: stamp(now.addingTimeInterval(80 * day)), retentionState: "scheduled"),
            GatewayThread(
                id: "t-demo-a3", title: "Birthday party ideas", sessionKey: "demo-a3",
                messageCount: 41, lastActivityAt: stamp(now.addingTimeInterval(-130 * day)),
                archivedAt: stamp(now.addingTimeInterval(-120 * day)),
                expiresAt: stamp(now.addingTimeInterval(-30 * day)), retentionState: "waiting_for_summary"),
        ]
    }

    /// The transcript an archived demo thread opens with.
    public static func archivedTranscript() -> [(role: String, text: String)] {
        [
            ("user", "Compare my sleep before and after I moved training to the afternoon."),
            ("assistant", "Before: 6 h 42 min a night. After: 7 h 6 min. Most of the change is on training days."),
        ]
    }

    public static let settings = ThreadSettingsIn(
        retentionDays: 90, chosen: false, defaultDays: 90, pruning: "waiting_for_summary")
}
