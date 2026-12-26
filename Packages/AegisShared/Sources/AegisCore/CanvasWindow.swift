/// What a surface op does to a thread's canvas window.
///
/// The agent drawing on the canvas (`canvas.set`) opens it, and clearing it
/// closes it. A `snapshot` is the gateway saying what the surface holds
/// now: it answers a launch, a new connection and a thread being opened,
/// and a canvas it carries was drawn some time ago, so it does not open the
/// window (the Canvas button shows it). The one snapshot that does is the
/// one asked for because a drawing arrived out of order and could not be
/// taken: it stands in for that drawing.
public enum CanvasWindow {
    public enum Change: Equatable, Sendable {
        case open, close, asIs
    }

    /// `drawPending`: a `canvas.set` for this thread could not be taken
    /// and nothing since has settled it.
    public static func after(_ op: String, hasCanvas: Bool, drawPending: Bool) -> Change {
        switch op {
        case "canvas.set": return .open
        case "canvas.clear": return .close
        case "snapshot":
            if !hasCanvas { return .close }
            return drawPending ? .open : .asIs
        default: return .asIs
        }
    }

    /// Whether `op`, once taken, leaves no drawing waiting for a snapshot.
    public static func settlesDraw(_ op: String) -> Bool {
        op == "canvas.set" || op == "canvas.clear" || op == "snapshot"
    }
}
