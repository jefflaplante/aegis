import Foundation

/// Turns a speech recognizer error into something a person can act on.
///
/// The system reports these as bare codes. The ones below are the usual
/// reasons on-device recognition produces no words even though the
/// microphone is working. The raw domain and code are always appended, so
/// an unfamiliar failure can still be looked up.
public enum SpeechFailure {
    /// True for the errors the recognizer reports when a session is simply
    /// stopped or cancelled, which are not failures.
    public static func isCancellation(domain: String, code: Int) -> Bool {
        (domain == "kAFAssistantErrorDomain" && code == 216)
            || (domain == "kLSRErrorDomain" && code == 301)
    }

    public static func describe(domain: String, code: Int, message: String) -> String {
        let detail = "(\(domain) \(code))"
        switch (domain, code) {
        case ("kLSRErrorDomain", 201):
            return "Speech recognition is switched off on this device. Turn on Dictation (System Settings > Keyboard > Dictation) or Siri, then try again. \(detail)"
        case ("kLSRErrorDomain", 102), ("kAFAssistantErrorDomain", 1101), ("kAFAssistantErrorDomain", 1107):
            return "The on-device speech model is not installed or not reachable. Turning on Dictation (System Settings > Keyboard > Dictation) downloads it; give it a few minutes. Or set voice input to Gateway in Config. \(detail)"
        case ("kAFAssistantErrorDomain", 1110):
            return "The recognizer heard sound but no speech. \(detail)"
        case ("kAFAssistantErrorDomain", 203):
            return "The recognizer gave up without recognizing anything. Try again. \(detail)"
        case ("kAFAssistantErrorDomain", 1700):
            return "Speech recognition is not allowed for Aegis. Check System Settings > Privacy & Security > Speech Recognition. \(detail)"
        default:
            let text = message.trimmingCharacters(in: .whitespacesAndNewlines)
            return "Speech recognition failed: \(text.isEmpty ? "no reason given" : text) \(detail)"
        }
    }

    public static func describe(_ error: Error) -> String {
        let ns = error as NSError
        return describe(domain: ns.domain, code: ns.code, message: ns.localizedDescription)
    }

    public static func isCancellation(_ error: Error) -> Bool {
        let ns = error as NSError
        return isCancellation(domain: ns.domain, code: ns.code)
    }
}
