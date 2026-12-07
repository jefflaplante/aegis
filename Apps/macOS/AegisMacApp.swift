import AegisKit
import SwiftUI

@main
struct AegisMacApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView(model: model)
                .frame(minWidth: 760, minHeight: 560)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1320, height: 820)
        .commands {
            // View menu: the standard text-size shortcuts.
            CommandGroup(after: .pasteboard) {
                // Takes the picture even when the clipboard also holds text
                // (plain Command-V pastes the text in that case).
                Button("Paste Image") { model.pasteImages(unlessText: false) }
                    .keyboardShortcut("v", modifiers: [.command, .shift])
            }
            CommandGroup(after: .toolbar) {
                Button("Make Text Bigger") { model.makeTextLarger() }
                    .keyboardShortcut("+", modifiers: .command)
                Button("Make Text Smaller") { model.makeTextSmaller() }
                    .keyboardShortcut("-", modifiers: .command)
                Button("Actual Size") { model.resetTextSize() }
                    .keyboardShortcut("0", modifiers: .command)
                Divider()
                Button("Stop") { model.stop() }
                    .keyboardShortcut(".", modifiers: .command)
                    .disabled(!model.busy)
                Button("Compact Context") { model.compactContext() }
                Divider()
                Button(model.canvasPresented ? "Hide Canvas" : "Show Canvas") { model.toggleCanvas() }
                    .keyboardShortcut("c", modifiers: [.command, .shift])
                    .disabled(!model.hasCanvas)
                Button(model.showActivity ? "Hide Activity" : "Show Activity") { model.showActivity.toggle() }
                    .keyboardShortcut("a", modifiers: [.command, .shift])
                // A clean redraw of the home screen and the canvas, for a
                // bad render or something an animation left behind.
                Button("Refresh Display") { model.refreshDisplay() }
                    .keyboardShortcut("r", modifiers: .command)
                Divider()
                Button(model.kiosk ? "Leave Kiosk Mode" : "Enter Kiosk Mode") { model.setKiosk(!model.kiosk) }
                    .keyboardShortcut("k", modifiers: [.command, .control])
                Divider()
            }
        }
    }
}
