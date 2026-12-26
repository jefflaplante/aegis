import AegisCore
import Accessibility
import AegisScene
import SwiftUI

/// The Canvas control in the home screen's header. A tap opens the canvas
/// the agent drew; holding it opens the saved canvas views (when the
/// gateway lists them). With no canvas to open, a tap opens the views too.
struct CanvasButton: View {
    @ObservedObject var model: AppModel

    /// Whether there is anything for the button to do.
    static func shown(_ model: AppModel) -> Bool {
        !model.kiosk && (model.savedViewsAvailable || closedCanvas(model))
    }

    static func closedCanvas(_ model: AppModel) -> Bool {
        model.surface.canvas != nil && !model.canvasPresented
    }

    var body: some View {
        let views = model.savedViewsAvailable
        let canvas = Self.closedCanvas(model)
        HUDButton(title: "Canvas", onLongPress: views ? { model.openSavedViewPicker() } : nil) {
            if canvas { model.canvasPresented = true } else { model.openSavedViewPicker() }
        }
        .fixedSize()
        .help(help(views: views, canvas: canvas))
        // The name says what is on the button and what a press does: with
        // no canvas to open, the button still reads "Canvas".
        .accessibilityLabel(canvas ? "Open canvas" : "Canvas, saved views")
        .accessibilityHint(views && canvas ? "Hold for the saved views" : "")
        .accessibilityAction(named: "Saved views") { model.openSavedViewPicker() }
    }

    private func help(views: Bool, canvas: Bool) -> String {
        switch (views, canvas) {
        case (true, true): return "Open the canvas. Hold for the saved views (Control-Command-1 to 9)."
        case (true, false): return "Saved views (Control-Command-1 to 9)"
        default: return "Open the canvas"
        }
    }
}

/// The saved canvas views, laid over the window like the gateway details:
/// each with its key and description. Choosing one opens it on the canvas
/// of the thread on screen. With none yet it says how to make one.
struct SavedViewPicker: View {
    @ObservedObject var model: AppModel

    var body: some View {
        PickerBackdrop(close: { model.closeSavedViewPicker() }) {
            SavedViewPanel(
                views: model.savedViews.canvas, emptyText: model.savedViewsEmptyText,
                active: model.savedViewKeysActive,
                open: { name in
                    model.closeSavedViewPicker()
                    model.openSavedView(name)
                },
                close: { model.closeSavedViewPicker() })
        }
        // Covered by Config or a status sheet: closed, not waiting behind.
        .onDisappear { model.closeSavedViewPicker() }
    }
}

/// The picker's frame and rows, apart from the model so it can be drawn
/// by itself.
struct SavedViewPanel: View {
    let views: [SavedView]
    let emptyText: String
    /// Whether a view can be opened now (the gateway is reachable).
    let active: Bool
    let open: (String) -> Void
    let close: () -> Void

    var body: some View {
        PickerPanel(heading: "Saved views", close: close) {
            if views.isEmpty {
                Text(verbatim: emptyText)
                    .font(Theme.body(12))
                    .foregroundStyle(Theme.faint)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                if !active {
                    Text("Not connected to the gateway. Views open when it is back.")
                        .font(Theme.body(11))
                        .foregroundStyle(Theme.warn)
                        .fixedSize(horizontal: false, vertical: true)
                }
                // A few views are laid out as they are; a long list scrolls.
                if views.count <= 6 {
                    rows
                } else {
                    ScrollView(.vertical, showsIndicators: false) { rows }
                        .frame(height: Theme.scaled(400))
                }
            }
        }
    }

    private var rows: some View {
        VStack(spacing: 8) {
            ForEach(Array(views.enumerated()), id: \.element.id) { index, view in
                PickerRow(
                    badge: index < SavedViews.keyed ? String(index + 1) : "\u{00B7}", title: view.name,
                    detail: view.description.trimmingCharacters(in: .whitespacesAndNewlines), enabled: active
                ) { open(view.name) }
            }
        }
        .padding(.vertical, 2)
    }
}

#if !os(macOS)
/// The view keys for a hardware keyboard on iPad and iPhone, where there is
/// no menu bar to hold them: Control-Command-1 to 9 open the first nine
/// canvas views. Never visible; off while Config or a sheet is open, and
/// when there is no view.
struct SavedViewKeys: View {
    @ObservedObject var model: AppModel

    var body: some View {
        ZStack {
            ForEach(1..<(SavedViews.keyed + 1), id: \.self) { number in
                Button("View \(number)") { model.openSavedView(number: number) }
                    .keyboardShortcut(KeyEquivalent(Character("\(number)")), modifiers: [.command, .control])
            }
        }
        .disabled(!model.savedViewKeysActive)
        .buttonStyle(.plain)
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
    }
}
#endif
