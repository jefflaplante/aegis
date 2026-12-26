import Foundation

/// An error that knows whether asking again can help.
public protocol MediaRetryAdvice: Error {
    var askAgain: Bool { get }
}

/// When a picture that could not be fetched is asked for again. A tile
/// kept from the last run is drawn before the connection is up, and its
/// pictures used to fail there for good.
public enum MediaRetry {
    /// Seconds before each further try, while the picture is on screen.
    public static let waits: [Double] = [1, 2, 4, 8, 15, 30, 60]

    /// Whether asking again can help: not when the error says that this
    /// picture will not be served.
    public static func worthwhile(after error: Error) -> Bool {
        // Anything else: not connected yet, or the network failed.
        (error as? MediaRetryAdvice)?.askAgain ?? true
    }
}
