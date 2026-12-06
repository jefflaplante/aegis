import AegisCore
import AegisDesign
import SwiftUI

/// The whole interface. The home screen is the default view; the canvas
/// opens over it as a window when the agent draws. Wide windows keep the
/// presence and conversation beside the home screen; narrow ones switch
/// between home and conversation under a compact header.
public struct RootView: View {
    @ObservedObject private var model: AppModel
    @ObservedObject private var voice: VoiceController

    private enum Pane: Hashable { case home, chat }
    @State private var pane: Pane = .home

    public init(model: AppModel) {
        self.model = model
        self.voice = model.voice
    }

    private var phase: CorePhase {
        CorePhase.resolve(
            connection: model.connection, busy: model.busy,
            listening: voice.isListening, speaking: voice.isSpeaking)
    }

    private var showsCanvas: Bool {
        model.canvasPresented && model.surface.canvas != nil
    }

    public var body: some View {
        ZStack {
            Backdrop()
            // Fonts are sized when a view is built, so a new text size
            // rebuilds the interface (the identity changes with the scale).
            GeometryReader { geometry in
                if geometry.size.width >= 900 {
                    wide
                } else {
                    narrow
                }
            }
            .id(model.textScale)
            if model.showSettings {
                SettingsView(model: model)
                    .id(model.textScale)
            }
            textSizeKeys
        }
        .animation(.easeInOut(duration: 0.2), value: model.showSettings)
        .preferredColorScheme(.dark)
        .modifier(KioskChrome(active: model.kiosk))
        .onAppear {
            let arguments = ProcessInfo.processInfo.arguments
            if arguments.contains("--demo") {
                model.loadDemo()
                // --demo-home: home screen only. --demo-canvas: canvas open.
                // --demo-chat: the conversation on a narrow layout.
                // Plain --demo opens the canvas on the Mac and the home
                // screen on a phone.
                // --demo-text 1.5: show a text size without saving it.
                if let index = arguments.firstIndex(of: "--demo-text"), index + 1 < arguments.count,
                   let scale = Double(arguments[index + 1]) {
                    model.previewTextScale(scale)
                }
                if arguments.contains("--demo-wake") { voice.previewWake() }
                if arguments.contains("--demo-chat") { pane = .chat }
                if arguments.contains("--demo-canvas") {
                    model.canvasPresented = true
                } else if arguments.contains("--demo-home") || arguments.contains("--demo-chat") {
                    model.canvasPresented = false
                } else {
                    #if os(macOS)
                    model.canvasPresented = true
                    #else
                    model.canvasPresented = false
                    #endif
                }
            } else if model.isConfigured {
                model.connect()
            } else {
                model.showSettings = true
            }
        }
    }

    /// Keyboard shortcuts for text size that have no menu item. On the Mac
    /// the View menu owns Command-plus, Command-minus and Command-0, and
    /// this adds Command-= (plus without Shift). Elsewhere there is no menu,
    /// so all of them live here for a hardware keyboard. Never visible.
    private var textSizeKeys: some View {
        ZStack {
            Button("Make Text Bigger") { model.makeTextLarger() }
                .keyboardShortcut("=", modifiers: .command)
            #if !os(macOS)
            Button("Make Text Bigger") { model.makeTextLarger() }
                .keyboardShortcut("+", modifiers: .command)
            Button("Make Text Smaller") { model.makeTextSmaller() }
                .keyboardShortcut("-", modifiers: .command)
            Button("Actual Size") { model.resetTextSize() }
                .keyboardShortcut("0", modifiers: .command)
            #endif
        }
        .buttonStyle(.plain)
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
    }

    // MARK: Layouts

    private var wide: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(spacing: 14) {
                presence(coreSize: 190)
                HUDPanel(title: "Conversation", trailing: model.busy ? "working" : nil) {
                    ChatView(model: model, readOnly: model.kiosk)
                }
            }
            .frame(width: 380)

            // The canvas covers the home screen, not the conversation, so
            // the user can keep talking about what is on it.
            ZStack {
                HomeView(model: model)
                if showsCanvas {
                    CanvasOverlay(model: model)
                        .transition(.opacity)
                }
            }
        }
        .padding(18)
    }

    private var narrow: some View {
        ZStack {
            VStack(spacing: 12) {
                HStack(spacing: 12) {
                    CoreView(phase: phase, level: voice.level).frame(width: 64, height: 64)
                    VStack(alignment: .leading, spacing: 6) {
                        HUDLabel(text: model.assistantName, color: Theme.text, size: 13)
                        statusPills
                    }
                    Spacer()
                    if !model.kiosk {
                        HUDButton(title: "Config", tint: Theme.dim) { model.showSettings = true }
                    }
                }
                .contentShape(Rectangle())
                .onLongPressGesture(minimumDuration: 1.5) { leaveKioskForConfig() }
                if let hint = wakeHint { hint }
                if model.kiosk {
                    // A wall display shows the home screen; requests are spoken.
                    HomeView(model: model)
                } else {
                    HUDSegments(
                        options: [
                            (Pane.home, "Home"),
                            (Pane.chat, "Chat"),
                        ],
                        selection: $pane)
                    switch pane {
                    case .home:
                        HomeView(model: model)
                    case .chat:
                        ChatView(model: model)
                    }
                }
            }
            .padding(14)

            if showsCanvas {
                CanvasOverlay(model: model, inset: 10)
                    .transition(.opacity)
            }
        }
    }

    // MARK: Zones

    private func presence(coreSize: CGFloat) -> some View {
        VStack(spacing: 10) {
            CoreView(phase: phase, level: voice.level)
                .frame(width: coreSize, height: coreSize)
                .contentShape(Rectangle())
                .onLongPressGesture(minimumDuration: 1.5) { leaveKioskForConfig() }
            HUDLabel(text: model.assistantName, color: Theme.text, size: 14)
            statusPills
            if let hint = wakeHint { hint }
            if !model.kiosk {
                HUDButton(title: "Config", tint: Theme.dim) { model.showSettings = true }
            }
        }
        .frame(maxWidth: .infinity)
    }

    /// In kiosk mode there is no Config button. Holding the avatar for a
    /// moment leaves kiosk mode and opens Config (touch or mouse).
    private func leaveKioskForConfig() {
        guard model.kiosk else { return }
        model.setKiosk(false)
        model.showSettings = true
    }

    /// What to say to be heard, or why wake listening is not working.
    private var wakeHint: Text? {
        guard voice.wakeArmed else { return nil }
        if let problem = voice.wakeProblem {
            return Text(problem).font(Theme.body(11)).foregroundColor(Theme.warn)
        }
        guard let phrase = model.wakePhrase else { return nil }
        return Text("Say \u{201C}\(phrase)\u{201D}").font(Theme.body(12)).foregroundColor(Theme.dim)
    }

    private var statusPills: some View {
        // Side by side when there is room, stacked when there is not; a
        // truncated status is worse than a taller header.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) { statusPillItems }
            VStack(alignment: .leading, spacing: 4) { statusPillItems }
        }
    }

    @ViewBuilder
    private var statusPillItems: some View {
        Group {
            switch model.connection {
            case .online:
                StatusPill(label: "Online", color: Theme.ok)
            case .connecting:
                StatusPill(label: "Connecting", color: Theme.info, pulsing: true)
            case .retrying(let reason):
                StatusPill(label: reason, color: Theme.warn, pulsing: true)
            case .failed(let reason):
                StatusPill(label: reason, color: Theme.crit)
            case .idle:
                StatusPill(label: "Standby", color: Theme.dim)
            }
            if case .running = model.tailnet {
                StatusPill(label: "Tailnet", color: Theme.accent)
            } else if case .needsLogin = model.tailnet {
                StatusPill(label: "Tailnet needs approval", color: Theme.warn, pulsing: true)
            }
        }
    }
}
