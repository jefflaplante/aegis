#if os(iOS)
import AegisDesign
import AegisFocus
import AppIntents
import Foundation
import SwiftUI
import UIKit

#if canImport(AlarmKit)
import AlarmKit
#endif

/// The App Intents of the alarm's two buttons. They are compiled into the
/// app itself (Apps/Focus), which hands them over at launch.
public enum FocusAlarmButtons {
    @MainActor public static var stop: (() -> any LiveActivityIntent)?
    @MainActor public static var next: (() -> any LiveActivityIntent)?
}

/// Says that time is up when the app may not be running: the system's
/// alarm (iOS 26), or a notification on an earlier system, where alarms are
/// not allowed, or with the sound off (an alarm always sounds). With
/// neither allowed the timer still runs, and the Live Activity says so.
///
/// Permission is asked at the first start, not at launch.
@MainActor
final class FocusAlerts: FocusSurface {
    static let shared = FocusAlerts()

    /// The alarm that is set, kept so a later launch can cancel it.
    private static let alarmKey = "aegis.focus.alarm.v1"

    private struct Wanted: Equatable {
        var timer: FocusTimer
        var endsAt: Date
        var sound: Bool
    }

    private var wanted: Wanted?
    private var chain: Task<Void, Never>?
    /// The system will say it, or has.
    private(set) var armed = false

    func focusChanged(_ timer: FocusTimer, settings: FocusSettings, rings: Bool) {
        // Over: the alarm is ringing, or about to. It is taken away by the
        // answer, not by the end.
        guard !timer.isDone || !rings else { return }
        // Another device that controls the timer rings itself.
        let next = !rings ? nil : timer.endsAt.map { Wanted(timer: timer.finished(), endsAt: $0, sound: settings.sound) }
        guard next != wanted || next == nil else { return }
        wanted = next
        let previous = chain
        chain = Task {
            await previous?.value
            clear()
            // Changed again meanwhile (the user took a while to answer the
            // permission question): the later change sets its own.
            if let next, next == wanted { await arm(next) }
        }
    }

    func settled() async { await chain?.value }

    private func arm(_ wanted: Wanted) async {
        if wanted.sound, await setAlarm(wanted) {
            armed = true
        } else {
            let left = wanted.endsAt.timeIntervalSinceNow
            guard left > 0 else { return }
            armed = await FocusNotes.post(wanted.timer, after: left, sound: wanted.sound)
        }
        // Paused or stopped while the question was up.
        if self.wanted != wanted { clear() }
    }

    private func clear() {
        armed = false
        FocusNotes.remove()
        #if canImport(AlarmKit)
        guard #available(iOS 26.0, *), let text = UserDefaults.standard.string(forKey: Self.alarmKey) else { return }
        UserDefaults.standard.removeObject(forKey: Self.alarmKey)
        guard let id = UUID(uuidString: text) else { return }
        // One that is ringing is stopped, one that waits is cancelled.
        if (try? AlarmManager.shared.alarms.first { $0.id == id }?.state) == .alerting {
            try? AlarmManager.shared.stop(id: id)
        } else {
            try? AlarmManager.shared.cancel(id: id)
        }
        #endif
    }

    /// Whether the app is in front, or gets there in the next seconds (it
    /// may be opening).
    private static func inFront() async -> Bool {
        for _ in 0..<50 {
            if UIApplication.shared.applicationState == .active { return true }
            try? await Task.sleep(for: .milliseconds(200))
        }
        return false
    }

    /// False where there are no alarms, or they are not allowed.
    private func setAlarm(_ wanted: Wanted) async -> Bool {
        #if canImport(AlarmKit)
        guard #available(iOS 26.0, *) else { return false }
        let manager = AlarmManager.shared
        var allowed = manager.authorizationState
        if allowed == .notDetermined {
            // Asked before the app is in front, the system says no for the
            // user, for good.
            guard await Self.inFront() else { return false }
            allowed = (try? await manager.requestAuthorization()) ?? .denied
        }
        guard allowed == .authorized, wanted.endsAt > Date() else { return false }

        let next = wanted.timer.next
        let title = LocalizedStringResource(stringLiteral: FocusText.doneTitle(wanted.timer.phase))
        let go = AlarmButton(
            text: LocalizedStringResource(stringLiteral: FocusText.startTitle(next)), textColor: Palette.void,
            systemImageName: next.isBreak ? "cup.and.saucer.fill" : "timer")
        let second = FocusAlarmButtons.next?()
        let alert: AlarmPresentation.Alert
        if #available(iOS 26.1, *) {
            alert = AlarmPresentation.Alert(
                title: title, secondaryButton: second == nil ? nil : go, secondaryButtonBehavior: second == nil ? nil : .custom)
        } else {
            alert = AlarmPresentation.Alert(
                title: title,
                stopButton: AlarmButton(text: "Stop", textColor: Palette.text, systemImageName: "stop.fill"),
                secondaryButton: second == nil ? nil : go, secondaryButtonBehavior: second == nil ? nil : .custom)
        }
        // An alert and nothing else: the Live Activity counts down, and
        // there are never two.
        let attributes = AlarmAttributes<FocusAlarmMetadata>(
            presentation: AlarmPresentation(alert: alert), metadata: FocusAlarmMetadata(), tintColor: next.tint)
        let id = UUID()
        do {
            _ = try await manager.schedule(id: id, configuration: .alarm(
                schedule: .fixed(wanted.endsAt), attributes: attributes, stopIntent: FocusAlarmButtons.stop?(),
                secondaryIntent: second))
            UserDefaults.standard.set(id.uuidString, forKey: Self.alarmKey)
            return true
        } catch {
            return false
        }
        #else
        return false
        #endif
    }
}

#if canImport(AlarmKit)
@available(iOS 26.0, *)
struct FocusAlarmMetadata: AlarmMetadata {}
#endif
#endif
