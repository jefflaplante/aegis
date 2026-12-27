import Foundation

/// What was typed into a form with a long text field (a mail being
/// written), kept in memory while the app runs, until the gateway says the
/// action went through: a sheet swiped away, a tile drawn again, a refusal
/// or a dropped connection loses nothing. Cancel throws it away. Nothing is
/// written to disk.
@MainActor
public final class FormDrafts {
    public struct Draft: Equatable, Sendable {
        public var values: [String: String]
        /// Sent, and not answered since. It may have gone through, so the
        /// form says to check before it is sent again.
        public var unanswered = false
    }

    public static let shared = FormDrafts()

    private var drafts: [String: Draft] = [:]

    public init() {}

    public func draft(_ key: String) -> Draft? { drafts[key] }

    /// Keeps what is typed now. Whether an earlier try went unanswered is
    /// still true of the edited text.
    public func keep(_ values: [String: String], for key: String) {
        drafts[key, default: Draft(values: values)].values = values
    }

    public func drop(_ key: String) { drafts[key] = nil }

    /// The form was handed over to be sent.
    public func submitted(_ values: [String: String], for key: String) {
        drafts[key] = Draft(values: values, unanswered: true)
    }

    /// The gateway did it: the draft is done with.
    public func done(_ key: String) { drafts[key] = nil }

    /// It was refused, or never left this device: the text stays, and
    /// sending it again does it once.
    public func refused(_ key: String) { drafts[key]?.unanswered = false }
}
