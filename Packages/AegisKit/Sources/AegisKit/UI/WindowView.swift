import AegisCore
import AegisDesign
import AegisScene
import SwiftUI

#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// A window of Aegis: the backdrop, the avatar, and over them the whole
/// interface (`InterfaceView`), which is drawn as a view tree of its own.
///
/// Why two trees. For every frame something in a view tree animates, the
/// system walks everything in the tree whose place or look could follow
/// from what moved, and it cannot tell beforehand that an avatar in a fixed
/// square moves nothing else. With the avatar inside the interface, each of
/// its sixty frames a second walked the conversation, the home screen and
/// the canvas: on a window with many tiles and a canvas of tables the walk
/// took longer than a frame, and the main thread was never free. Here the
/// avatar's frames walk the avatar and the backdrop, and the interface is
/// looked at when something in the interface changes.
///
/// The interface leaves an empty square where the avatar goes and says
/// where it is (`AvatarSlot`); the avatar is drawn there, under the
/// interface, so everything the interface lays over it (Config, a sheet, a
/// dialog) covers it as before.
///
/// This view does not watch the model either: what is built here is the
/// same whatever the model says, and building it again for each thing the
/// model says had the interface's tree told its surroundings anew, which
/// it then went over from the top (every text, every panel).
public struct RootView: View {
    private let model: AppModel
    @StateObject private var slot = AvatarSlot()

    public init(model: AppModel) {
        self.model = model
    }

    public var body: some View {
        let _ = HangTrail.shared.drawn("RootView")
        ZStack {
            Backdrop()
            AvatarLayer(model: model, voice: model.voice, slot: slot)
            InterfaceHost(model: model, slot: slot)
                // The interface keeps clear of the notch, the home
                // indicator and the keyboard by itself.
                .ignoresSafeArea()
            // In the window's own tree: a hardware keyboard's keys are
            // asked of the window, not of a view tree inside it.
            WindowKeys(model: model)
        }
        // The avatar is not drawn while nobody can see the window.
        .modifier(AvatarPause())
        // Whether the window can be seen at all: the avatar, camera tiles
        // and a camera's live view stop while it cannot.
        .modifier(WindowInViewWatch())
        .preferredColorScheme(.dark)
        #if os(macOS)
        // The menu bar item outlives this window and can open a new one.
        .background(MenuBarInstaller(model: model))
        #endif
        .modifier(KioskWatch(model: model))
    }

    /// The interface is rebuilt when this changes: fonts are sized when a
    /// view is built, and View > Refresh Tiles asks for a clean redraw.
    static func buildIdentity(_ model: AppModel) -> String {
        "\(model.textScale)-\(TextSize.system)-\(model.displayGeneration)"
    }
}

/// The window as a wall display or not, following the model's setting.
private struct KioskWatch: ViewModifier {
    @ObservedObject var model: AppModel

    func body(content: Content) -> some View {
        content.modifier(KioskChrome(active: model.kiosk))
    }
}

/// The interface in its own view tree, with what it needs to know of the
/// window: a tree of its own is not told by the system.
private struct InterfaceHost: View {
    let model: AppModel
    let slot: AvatarSlot
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.windowInView) private var windowInView
    @Environment(\.windowFocused) private var windowFocused

    var body: some View {
        OwnTree {
            InterfaceView(model: model, slot: slot)
                .environment(\.scenePhase, scenePhase)
                .environment(\.windowInView, windowInView)
                .environment(\.windowFocused, windowFocused)
        }
    }
}

/// The keyboard shortcuts that have no menu item. Never visible.
private struct WindowKeys: View {
    let model: AppModel

    var body: some View {
        textSizeKeys
        #if !os(macOS)
        // The Mac has these in the View menu (AegisMacApp).
        HouseholdKey(model: model)
        HomePageKeys(model: model)
        SavedViewKeys(model: model)
        #endif
    }

    /// Keyboard shortcuts for text size that have no menu item. On the Mac
    /// the View menu owns Command-plus, Command-minus and Command-0, and
    /// this adds Command-= (plus without Shift). Elsewhere there is no menu,
    /// so all of them live here for a hardware keyboard.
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
}

// MARK: The avatar's place

/// Where the interface left room for the avatar, in the window.
@MainActor
final class AvatarSlot: ObservableObject {
    @Published private(set) var frame: CGRect?
    private var places = AvatarPlaces()

    func place(_ id: String, at rect: CGRect) {
        places.place(id, at: rect)
        publish()
    }

    func remove(_ id: String) {
        places.remove(id)
        publish()
    }

    private func publish() {
        if frame != places.current { frame = places.current }
    }
}

/// The squares the interface has left for the avatar. There is one at a
/// time, but while the layout changes (wide to narrow, a new text size) the
/// new one can appear before the old one goes: the one placed last counts.
struct AvatarPlaces: Equatable {
    private var frames: [String: CGRect] = [:]
    private var order: [String] = []

    /// Nil with no room left for it, or none of any size.
    var current: CGRect? {
        guard let id = order.last, let frame = frames[id], frame.width > 0, frame.height > 0 else { return nil }
        return frame
    }

    mutating func place(_ id: String, at rect: CGRect) {
        if frames[id] == nil { order.append(id) }
        frames[id] = rect
    }

    mutating func remove(_ id: String) {
        frames[id] = nil
        order.removeAll { $0 == id }
    }
}

/// The empty square the interface leaves for the avatar. It is what
/// VoiceOver finds, and gestures on the avatar go on it.
struct AvatarSlotView: View {
    let slot: AvatarSlot
    /// What the avatar is showing, in words.
    let status: String

    @State private var id = UUID().uuidString

    var body: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .background(
                GeometryReader { geometry in
                    let frame = geometry.frame(in: .global)
                    Color.clear
                        .onAppear { slot.place(id, at: frame) }
                        .onChange(of: frame) { _, frame in slot.place(id, at: frame) }
                })
            .onDisappear { slot.remove(id) }
            .accessibilityElement()
            .accessibilityLabel("Assistant status")
            .accessibilityValue(status)
    }
}

/// The avatar, where the interface left room for it.
private struct AvatarLayer: View {
    @ObservedObject var model: AppModel
    @ObservedObject var voice: VoiceController
    @ObservedObject var slot: AvatarSlot

    var body: some View {
        GeometryReader { geometry in
            if let frame = slot.frame {
                let origin = geometry.frame(in: .global).origin
                CoreView(
                    phase: model.corePhase(listening: voice.isListening, speaking: voice.isSpeaking),
                    level: voice.level,
                    satellites: model.presenceSatellites(listening: voice.isListening, speaking: voice.isSpeaking),
                    pulse: model.corePulse)
                    .frame(width: frame.width, height: frame.height)
                    .position(x: frame.midX - origin.x, y: frame.midY - origin.y)
                    // The interface's empty square speaks for it.
                    .accessibilityHidden(true)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }
}

// MARK: A view tree of its own

/// Draws its content as a view tree of its own, at the size it is given.
/// The content is not part of the surrounding environment: hand it what it
/// needs.
struct OwnTree<Content: View>: View {
    /// False for a tree laid out inside one that already keeps clear of
    /// the screen's edges and the keyboard (iOS): it takes its room as
    /// given.
    var keepsClear = true
    @ViewBuilder let content: () -> Content

    var body: some View {
        Hosted(content: content(), keepsClear: keepsClear)
    }
}

#if os(macOS)
private struct Hosted<Content: View>: NSViewControllerRepresentable {
    let content: Content
    /// Nothing to keep clear of on the Mac.
    let keepsClear: Bool

    func makeNSViewController(context: Context) -> NSHostingController<Content> {
        let controller = NSHostingController(rootView: content)
        // The size comes from outside: the content's own size must not
        // become the window's business.
        controller.sizingOptions = []
        return controller
    }

    func updateNSViewController(_ controller: NSHostingController<Content>, context: Context) {
        controller.rootView = content
    }

    func sizeThatFits(
        _ proposal: ProposedViewSize, nsViewController: NSHostingController<Content>, context: Context
    ) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }
}
#else
private struct Hosted<Content: View>: UIViewControllerRepresentable {
    let content: Content
    let keepsClear: Bool

    func makeUIViewController(context: Context) -> UIHostingController<Content> {
        let controller = UIHostingController(rootView: content)
        controller.sizingOptions = []
        if !keepsClear { controller.safeAreaRegions = [] }
        controller.view.backgroundColor = .clear
        return controller
    }

    func updateUIViewController(_ controller: UIHostingController<Content>, context: Context) {
        controller.rootView = content
    }

    func sizeThatFits(
        _ proposal: ProposedViewSize, uiViewController: UIHostingController<Content>, context: Context
    ) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }
}
#endif
