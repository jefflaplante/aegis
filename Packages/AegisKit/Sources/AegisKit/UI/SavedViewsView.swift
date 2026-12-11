import AegisCore
import Accessibility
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

    private static func closedCanvas(_ model: AppModel) -> Bool {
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
        .accessibilityLabel(canvas ? "Open canvas" : "Saved views")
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
        ZStack {
            Theme.void.opacity(0.82).ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { model.closeSavedViewPicker() }
            SavedViewPanel(
                views: model.savedViews.canvas, emptyText: model.savedViewsEmptyText,
                active: model.savedViewKeysActive,
                open: { name in
                    model.closeSavedViewPicker()
                    model.openSavedView(name)
                },
                close: { model.closeSavedViewPicker() })
                .padding(20)
                // Escape closes it.
                .background(
                    Button("Close") { model.closeSavedViewPicker() }
                        .keyboardShortcut(.cancelAction)
                        .opacity(0)
                        .frame(width: 0, height: 0)
                        .accessibilityHidden(true))
        }
        .transition(.opacity)
        .accessibilityAddTraits(.isModal)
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
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Rectangle().fill(Theme.accent).frame(width: 3, height: 10)
                HUDLabel(text: "Saved views", color: Theme.accent, size: 12)
                Spacer(minLength: 12)
                HUDButton(title: "Close", tint: Theme.dim, action: close)
                    .fixedSize()
            }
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
        .padding(16)
        .frame(maxWidth: 440, alignment: .leading)
        .background(ChamferedRect(cut: 14).fill(Theme.deep.opacity(0.96)))
        .overlay(
            ChamferedRect(cut: 14)
                .strokeBorder(
                    LinearGradient(
                        colors: [Theme.accent.opacity(0.7), Theme.line, Theme.line, Theme.accent.opacity(0.45)],
                        startPoint: .topLeading, endPoint: .bottomTrailing),
                    lineWidth: 1))
        .shadow(color: Theme.accent.opacity(0.18), radius: 24)
    }

    private var rows: some View {
        VStack(spacing: 8) {
            ForEach(Array(views.enumerated()), id: \.element.id) { index, view in
                SavedViewRow(
                    view: view, number: index < SavedViews.keyed ? index + 1 : nil, enabled: active
                ) { open(view.name) }
            }
        }
        .padding(.vertical, 2)
    }
}

/// One saved view in the picker: its key, its name and what it shows.
private struct SavedViewRow: View {
    let view: SavedView
    let number: Int?
    let enabled: Bool
    let action: () -> Void

    @State private var pressed = false
    @State private var hovering = false

    var body: some View {
        let lit = (pressed || hovering) && enabled
        let description = view.description.trimmingCharacters(in: .whitespacesAndNewlines)
        HStack(alignment: .center, spacing: 12) {
            Text(number.map(String.init) ?? "\u{00B7}")
                .font(Theme.label(11))
                .foregroundStyle(lit ? Theme.void : Theme.accent.opacity(enabled ? 0.9 : 0.35))
                .frame(width: Theme.scaled(24), height: Theme.scaled(24))
                .background(ChamferedRect(cut: 5).fill(lit ? Theme.accent : Theme.accent.opacity(0.08)))
                .overlay(ChamferedRect(cut: 5).strokeBorder(Theme.accent.opacity(enabled ? 0.55 : 0.2), lineWidth: 1))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(view.name.uppercased())
                    .font(Theme.label(12))
                    .tracking(1.6)
                    .foregroundStyle(enabled ? Theme.text : Theme.faint)
                    .lineLimit(1)
                if !description.isEmpty {
                    Text(verbatim: description)
                        .font(Theme.body(12))
                        .foregroundStyle(enabled ? Theme.dim : Theme.ghost)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            Text("\u{25B8}")
                .font(Theme.mono(12))
                .foregroundStyle(lit ? Theme.accent : Theme.ghost)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: Theme.minTarget, alignment: .leading)
        .background(ChamferedRect(cut: 8).fill(Theme.accent.opacity(pressed && enabled ? 0.38 : (lit ? 0.14 : 0.04))))
        .overlay(ChamferedRect(cut: 8).strokeBorder(lit ? Theme.accent.opacity(0.85) : Theme.line, lineWidth: 1))
        .shadow(color: Theme.accent.opacity(pressed && enabled ? 0.8 : (lit ? 0.35 : 0)), radius: pressed ? 16 : 8)
        .scaleEffect(pressed ? 0.985 : 1)
        .animation(.pressGlow(pressed), value: pressed)
        .animation(.easeOut(duration: 0.15), value: hovering)
        .onHover { hovering = $0 }
        .modifier(PressAction(pressed: $pressed, enabled: enabled, action: action))
        .accessibilityElement()
        .accessibilityLabel(description.isEmpty ? view.name : "\(view.name), \(description)")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { if enabled { action() } }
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
