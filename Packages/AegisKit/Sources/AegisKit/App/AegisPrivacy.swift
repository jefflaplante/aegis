import Foundation

/// What Aegis tells people about their data, in one place: Config's
/// Privacy panel and the App Store listing say the same thing as the
/// policy page (site/privacy.html).
public enum AegisPrivacy {
    /// The published policy. The App Store record links the same page.
    public static let policyURL = URL(string: "https://code.jefflaplante.com/aegis/privacy.html")!

    public static let summary = "Aegis talks only to the Conduit server you set up here, and to your tailnet's control server when the tailnet is on. Its developer receives nothing: no account, analytics or tracking. What you send your server (messages, pictures, voice, and Health data if you switch it on) may be passed by its assistant to the AI service you configured there."
}
