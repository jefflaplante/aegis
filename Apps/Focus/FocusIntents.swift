import AegisFocus
import AppIntents

// The buttons of the focus timer's Live Activity and of its alarm. A
// LiveActivityIntent runs in the app's process (started in the background
// if need be), so this file is compiled into the iPhone app and its widget
// extension both, as Apps/Shared is. Apart from that folder because Aegis
// Health has no focus timer.

struct FocusToggleIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Pause or resume the focus timer"
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        await FocusLiveControl.perform(.toggle)
        return .result()
    }
}

struct FocusStopIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Stop the focus timer"
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        await FocusLiveControl.perform(.stop)
        return .result()
    }
}

/// Once time is up: starts the break, or the focus after one.
struct FocusNextIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Start the next phase of the focus timer"
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        await FocusLiveControl.perform(.next)
        return .result()
    }
}
