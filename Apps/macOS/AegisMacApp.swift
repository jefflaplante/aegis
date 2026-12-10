import AegisKit
import AppKit
import SwiftUI

@main
struct AegisMacApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        // The id lets the menu bar item open a window again after the last
        // one is closed (MenuBarController).
        WindowGroup(id: "main") {
            RootView(model: model)
                .frame(minWidth: 760, minHeight: 560)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1320, height: 820)
        .commands {
            // Aegis > Settings…, with the standard shortcut.
            CommandGroup(replacing: .appSettings) {
                Button("Settings\u{2026}") { model.showSettings = true }
                    .keyboardShortcut(",", modifiers: .command)
            }
            CommandGroup(before: .appTermination) {
                // Plain Quit leaves the agent working on the gateway; the
                // replies are there on the next launch. This one stops
                // every thread's work first.
                Button("Quit and Stop Work") {
                    Task { @MainActor in
                        await model.stopAllWork()
                        NSApplication.shared.terminate(nil)
                    }
                }
                .keyboardShortcut("q", modifiers: [.command, .option])
            }
            // View menu: the standard text-size shortcuts.
            CommandGroup(after: .pasteboard) {
                // Takes the picture even when the clipboard also holds text
                // (plain Command-V pastes the text in that case).
                Button("Paste Image") { model.pasteImages(unlessText: false) }
                    .keyboardShortcut("v", modifiers: [.command, .shift])
            }
            CommandGroup(after: .newItem) {
                Button("New Thread") { model.newThread() }
                    .keyboardShortcut("t", modifiers: .command)
                    .disabled(!model.canAddThread)
                // With a gateway that keeps the list, closing archives.
                Button(model.threadsSynced ? "Archive Thread" : "Close Thread") { model.closeThread(model.activeThreadID) }
                    .keyboardShortcut("w", modifiers: [.command, .shift])
                    .disabled(model.activeThreadID == "main")
                Button("Next Thread") { model.cycleThread(forward: true) }
                    .keyboardShortcut("]", modifiers: [.command, .shift])
                Button("Previous Thread") { model.cycleThread(forward: false) }
                    .keyboardShortcut("[", modifiers: [.command, .shift])
                ForEach(1..<10) { number in
                    Button("Thread \(number)") { model.selectThread(number: number) }
                        .keyboardShortcut(KeyEquivalent(Character("\(number)")), modifiers: .command)
                }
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
                Toggle("Stop This Thread's Work if Disconnected", isOn: Binding(
                    get: { model.stopsOnDisconnect },
                    set: { model.setStopsOnDisconnect($0) }))
                Divider()
                // The key is plain Tab, handled in the window (RootView), so
                // it is named here and not registered as a menu shortcut:
                // a menu shortcut would take Tab away from Config's fields.
                Button(model.canvasPresented ? "Hide Canvas  (Tab)" : "Show Canvas  (Tab)") { model.toggleCanvas() }
                    .disabled(!model.hasCanvas)
                Button(model.showActivity ? "Hide Activity" : "Show Activity") { model.showActivity.toggle() }
                    .keyboardShortcut("a", modifiers: [.command, .shift])
                // The household space, when the gateway offers it.
                Button(model.householdOpen ? "Close Household" : "Household") { model.toggleHousehold() }
                    .keyboardShortcut("h", modifiers: [.command, .shift])
                    .disabled(!(model.householdAvailable || model.householdOpen) || model.showSettings || model.statusSheet != nil)
                // Home pages. Option is added because plain Command-1 to 9
                // select threads. Off while Config or a sheet is open, like Tab.
                Button("Previous Home Page") { model.stepHomePage(by: -1) }
                    .keyboardShortcut(.leftArrow, modifiers: [.command, .option])
                    .disabled(!model.homePageKeysActive)
                Button("Next Home Page") { model.stepHomePage(by: 1) }
                    .keyboardShortcut(.rightArrow, modifiers: [.command, .option])
                    .disabled(!model.homePageKeysActive)
                if model.homePageNames.count > 1 {
                    ForEach(Array(model.homePageNames.prefix(9).enumerated()), id: \.offset) { index, name in
                        Button("Page \(index + 1): \(name)") { model.showHomePage(number: index + 1) }
                            .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: [.command, .option])
                            .disabled(!model.homePageKeysActive)
                    }
                }
                // Saved canvas views, when the gateway lists them. Control
                // is added because Command-digit selects threads and
                // Option-Command-digit home pages. A view opens on the
                // canvas of the thread on screen.
                if model.savedViewsAvailable {
                    Divider()
                    let views = model.savedViewMenu
                    if views.isEmpty {
                        Button(model.savedViewsEmptyText) {}
                            .disabled(true)
                    }
                    ForEach(views.filter { $0.number != nil }) { view in
                        Button("View: \(view.title)") { model.openSavedView(view.id) }
                            .keyboardShortcut(KeyEquivalent(Character("\(view.number ?? 0)")), modifiers: [.command, .control])
                            .disabled(!model.savedViewKeysActive)
                    }
                    if views.count > 9 {
                        Menu("More Views") {
                            ForEach(views.filter { $0.number == nil }) { view in
                                Button(view.title) { model.openSavedView(view.id) }
                                    .disabled(!model.savedViewKeysActive)
                            }
                        }
                    }
                    Divider()
                }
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
