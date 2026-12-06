import AegisCore
import AegisDesign
import SwiftUI

/// The whole interface. Wide windows show three zones side by side
/// (presence and conversation, canvas, widget dock); narrow ones show one
/// zone at a time under a compact header.
public struct RootView: View {
    @ObservedObject private var model: AppModel
    @ObservedObject private var voice: VoiceController

    private enum Pane: Hashable { case chat, canvas, widgets }
    @State private var pane: Pane = .chat

    public init(model: AppModel) {
        self.model = model
        self.voice = model.voice
    }

    private var phase: CorePhase {
        CorePhase.resolve(
            connection: model.connection, busy: model.busy,
            listening: voice.isListening, speaking: voice.isSpeaking)
    }

    public var body: some View {
        ZStack {
            Backdrop()
            GeometryReader { geometry in
                if geometry.size.width >= 900 {
                    wide
                } else {
                    narrow
                }
            }
            if model.showSettings {
                SettingsView(model: model)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: model.showSettings)
        .preferredColorScheme(.dark)
        .onAppear {
            let arguments = ProcessInfo.processInfo.arguments
            if arguments.contains("--demo") {
                model.loadDemo()
                if arguments.contains("--demo-canvas") { pane = .canvas }
                if arguments.contains("--demo-widgets") { pane = .widgets }
            } else if model.isConfigured {
                model.connect()
            } else {
                model.showSettings = true
            }
        }
        .onChange(of: model.surface.canvas != nil) {
            // A new canvas pulls a narrow layout over to it. Demo mode picks
            // its pane from the launch arguments instead.
            let demo = ProcessInfo.processInfo.arguments.contains("--demo")
            if !demo, model.surface.canvas != nil, pane == .chat { pane = .canvas }
        }
    }

    // MARK: Layouts

    private var wide: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(spacing: 14) {
                presence(coreSize: 190)
                HUDPanel(title: "Conversation", trailing: model.busy ? "working" : nil) {
                    ChatView(model: model)
                }
            }
            .frame(width: 380)

            canvasPanel

            if !model.surface.widgets.isEmpty {
                widgetDock.frame(width: 270)
            }
        }
        .padding(18)
    }

    private var narrow: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                CoreView(phase: phase, level: voice.level).frame(width: 64, height: 64)
                VStack(alignment: .leading, spacing: 6) {
                    HUDLabel(text: model.assistantName, color: Theme.text, size: 13)
                    statusPills
                }
                Spacer()
                HUDButton(title: "Config", tint: Theme.dim) { model.showSettings = true }
            }
            HUDSegments(
                options: [
                    (Pane.chat, "Chat"),
                    (Pane.canvas, "Canvas"),
                    (Pane.widgets, "Widgets \(model.surface.widgets.count)"),
                ],
                selection: $pane)
            switch pane {
            case .chat:
                ChatView(model: model)
            case .canvas:
                canvasPanel
            case .widgets:
                widgetDock
            }
        }
        .padding(14)
    }

    // MARK: Zones

    private func presence(coreSize: CGFloat) -> some View {
        VStack(spacing: 10) {
            CoreView(phase: phase, level: voice.level)
                .frame(width: coreSize, height: coreSize)
            HUDLabel(text: model.assistantName, color: Theme.text, size: 14)
            statusPills
            HUDButton(title: "Config", tint: Theme.dim) { model.showSettings = true }
        }
        .frame(maxWidth: .infinity)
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

    /// How many grid columns a canvas of this width can hold before its
    /// cells get too narrow to read.
    private static func columns(forCanvasWidth width: CGFloat) -> Int {
        if width < 260 { return 1 }
        if width < 520 { return 2 }
        return 6
    }

    private var canvasPanel: some View {
        HUDPanel(title: model.surface.canvas?.title ?? "Canvas", trailing: "rev \(model.surface.rev)") {
            if let root = SceneNode(model.surface.canvas?.root) {
                GeometryReader { geometry in
                    ScrollView(.vertical, showsIndicators: false) {
                        SceneNodeView(node: root) { actionID in
                            model.activate(actionID: actionID, widgetID: nil)
                        }
                        .padding(.bottom, 8)
                        .environment(\.sceneMaxColumns, Self.columns(forCanvasWidth: geometry.size.width))
                    }
                }
            } else {
                VStack(spacing: 10) {
                    Spacer(minLength: 40)
                    HUDLabel(text: "Canvas idle", color: Theme.faint, size: 11)
                    Text("Ask for something worth seeing: a dashboard, a topology, a timeline.")
                        .font(Theme.body(12))
                        .foregroundStyle(Theme.faint)
                        .multilineTextAlignment(.center)
                    Spacer(minLength: 40)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var widgetDock: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 12) {
                if model.surface.widgets.isEmpty {
                    HUDLabel(text: "No widgets pinned", color: Theme.faint)
                        .padding(.top, 24)
                }
                ForEach(model.surface.widgets) { widget in
                    HUDPanel(title: widget.title ?? widget.id, padding: 12) {
                        if let root = SceneNode(widget.root) {
                            SceneNodeView(node: root) { actionID in
                                model.activate(actionID: actionID, widgetID: widget.id)
                            }
                        }
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
                }
            }
        }
        .environment(\.sceneMaxColumns, 2)
    }
}
