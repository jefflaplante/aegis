import AegisTraining
import AppIntents

// The Training Live Activity's buttons. A LiveActivityIntent runs in the
// app's process (started in the background if need be), so this file is
// compiled into the iPhone app and the widget extension both: the
// extension draws the buttons, the app does what they say to the session
// in its store (`TrainingLiveControl`, set by `AppModel`). The same path
// as the watch's Log set: `TrainingModel` logs it as if tapped.

struct LiveLogSetIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Log set"
    static let description = IntentDescription("Logs the set in hand of the Training session.")
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        await MainActor.run { TrainingLiveControl.perform(.logSet) }
        return .result()
    }
}

struct LiveWeightDownIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Less weight"
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        await MainActor.run { TrainingLiveControl.perform(.weightDown) }
        return .result()
    }
}

struct LiveRepsDownIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "One rep fewer"
    static let isDiscoverable = false

    func perform() async throws -> some IntentResult {
        await MainActor.run { TrainingLiveControl.perform(.repsDown) }
        return .result()
    }
}
