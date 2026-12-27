import AegisFocus
import SwiftUI

/// The timer in the Mac's File menu.
public struct FocusCommands: View {
    @ObservedObject private var focus = FocusModel.shared

    public init() {}

    public var body: some View {
        Button(Self.startTitle(focus.timer)) { focus.toggle() }
            .keyboardShortcut("f", modifiers: [.command, .shift])
        Button("Reset Focus Timer") { focus.reset() }
            .disabled(!focus.timer.isActive)
    }

    static func startTitle(_ timer: FocusTimer) -> String {
        switch timer.state {
        case .ready: return "Start Focus Timer"
        case .running: return "Pause Focus Timer"
        case .paused: return "Resume Focus Timer"
        case .done: return timer.next.isBreak ? "Start Break" : "Start Focus"
        }
    }
}
