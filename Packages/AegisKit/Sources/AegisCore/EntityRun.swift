import Foundation

// Scenes and scripts (contract v1.5): one button that asks the gateway to
// activate a scene or start a script. The command is `run` with no value.
// What a scene or script does is opaque, so nothing is guessed: the button
// is busy from the tap until the `entity_result`, an OK means Home
// Assistant accepted the call (not that it finished), and a script's
// `running`/`idle` arrives only as `entity_state`. A running script cannot
// be stopped from here.

extension EntityControl {
    /// The domains whose entities are run rather than switched.
    public static let runDomains: Set<String> = ["scene", "script"]

    /// The command a scene or script button sends: `run`, never a value.
    public static let run = EntityCommand(action: "run")

    /// The button's verb, and the confirm button of the gateway's card for
    /// it: "Activate" for a scene, "Run" for a script.
    public static func runVerb(domain: String) -> String {
        domain == "scene" ? "Activate" : "Run"
    }

    /// The verb for `action` on an entity of `domain`. Only `run` depends
    /// on the domain.
    public static func verb(_ action: String, domain: String) -> String {
        action == "run" ? runVerb(domain: domain) : verb(action)
    }

    /// What a row says for a moment after the gateway accepted a `run`.
    /// Accepted, not finished: a script may still be running.
    public static func runAcknowledgement(domain: String) -> String {
        domain == "scene" ? "Activated" : "Started"
    }

    /// What `.run` controls (and only those) choose: the button when the
    /// entity lists `run`, else a readout. `show` has been read already:
    /// `value` never gets here, and `toggle`/`slider` mean nothing for a
    /// scene or script, so they read as `auto`.
    static func runKind(_ state: EntityState) -> EntityControlKind {
        state.has(.run) ? .run : .value
    }

    /// Whether a scene or script button takes a tap now: reported
    /// available and controllable, with `run`, no command in flight or
    /// card open for it (`busy`), and not a script that is running.
    public static func canRun(_ state: EntityState?, busy: Bool) -> Bool {
        guard let state, runDomains.contains(state.domain), state.available, state.controllable, state.has(.run)
        else { return false }
        return !busy && state.state != "running"
    }

    /// The readout of a scene or script: nothing for a scene (always
    /// `idle`), and for a script nothing while `idle`, else its state
    /// ("running").
    static func runReadout(_ state: EntityState) -> String {
        guard state.domain == "script", state.state != "idle" else { return "" }
        return state.state.replacingOccurrences(of: "_", with: " ")
    }

    /// "ran 5 min ago" from a scene's or script's `last_run`; nil for any
    /// other domain, or when `last_run` is absent or not a usable time.
    public static func lastRunText(_ state: EntityState?, now: Date) -> String? {
        guard let state, runDomains.contains(state.domain) else { return nil }
        return EntityRelativeTime.ran(state.text("last_run"), now: now)
    }
}

/// "ran 5 min ago" from an RFC 3339 time, in fixed English words so the
/// row reads the same everywhere and is testable. Pure: `now` is given.
public enum EntityRelativeTime {
    /// A time this far in the future is taken as clock skew ("just now");
    /// further out it is not believed and nothing is shown.
    public static let skewAllowance: TimeInterval = 120

    public static func ran(_ text: String?, now: Date) -> String? {
        guard let date = parse(text) else { return nil }
        let seconds = now.timeIntervalSince(date)
        if seconds < -skewAllowance { return nil }
        if seconds < 60 { return "ran just now" }
        if seconds < 3600 { return "ran \(Int(seconds / 60)) min ago" }
        if seconds < 86_400 { return "ran \(Int(seconds / 3600)) h ago" }
        let days = Int(seconds / 86_400)
        if days < 365 { return "ran \(days) d ago" }
        return "ran over a year ago"
    }

    /// An RFC 3339 time, with or without a fraction (the gateway may write
    /// up to nine digits, which the system parser does not promise to read,
    /// so the fraction is dropped). Nil for anything else.
    public static func parse(_ text: String?) -> Date? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty, text.count <= 64
        else { return nil }
        let whole = text.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: whole)
    }
}
