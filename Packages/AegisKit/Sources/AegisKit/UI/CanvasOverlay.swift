import AegisCore
import AegisScene
import SwiftUI

/// The canvas as a window that opens over the home screen when the agent
/// draws. It ignites as a bright line, the line runs out to full width,
/// the window unfolds from it, and a scan passes down the new surface.
/// With Reduce Motion on it simply fades in.
///
/// Like the home screen it does not watch the model: it is built again
/// when the canvas, the thread or the wall-display setting changes.
struct CanvasOverlay: View, Equatable {
    /// Read when the view is built, and asked to do things. Not watched.
    let model: AppModel
    let inset: CGFloat
    /// What of the model this view shows, as it was when the view was made.
    private let inputs: CanvasInputs

    init(model: AppModel, inset: CGFloat = 22) {
        self.model = model
        self.inset = inset
        inputs = CanvasInputs(model)
    }

    nonisolated static func == (lhs: CanvasOverlay, rhs: CanvasOverlay) -> Bool {
        lhs.model === rhs.model && lhs.inset == rhs.inset && lhs.inputs == rhs.inputs
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var spread = false
    @State private var unfolded = false
    @State private var swept = false
    @State private var closing = false

    /// How many grid columns a canvas of this width can hold before its
    /// cells get too narrow to read.
    static func columns(forWidth width: CGFloat) -> Int {
        if width < 260 { return 1 }
        if width < 520 { return 2 }
        return 6
    }

    var body: some View {
        let _ = Perf.count(.viewBodies, label: .canvas)
        ZStack {
            Theme.void.opacity(unfolded ? 0.78 : 0)
                .contentShape(Rectangle())
                .onTapGesture { close() }
                .accessibilityHidden(true)

            // The ignition line.
            Rectangle()
                .fill(Theme.accent)
                .frame(height: 2)
                .shadow(color: Theme.accent.opacity(0.9), radius: 10)
                .scaleEffect(x: spread ? 1 : 0.02, y: 1)
                .opacity(unfolded ? 0 : 1)
                .padding(.horizontal, inset)
                .accessibilityHidden(true)

            // The content is revealed through a mask and never transformed:
            // scaling a scroll view while it first lays out leaves it
            // scrolled away from the top on macOS. Only the outline, which
            // is plain shapes, is scaled.
            ZStack {
                surface
                    .mask(Rectangle().scaleEffect(x: 1, y: unfolded ? 1 : 0.004, anchor: .center))
                outline
                    .scaleEffect(x: 1, y: unfolded ? 1 : 0.004, anchor: .center)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .shadow(color: Theme.accent.opacity(0.22), radius: 28)
            .padding(inset)
            .opacity(unfolded ? 1 : 0)
        }
        .onAppear(perform: open)
        #if os(macOS)
        .onExitCommand { close() }
        #endif
    }

    private var surface: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Rectangle().fill(Theme.accent).frame(width: 3, height: 12)
                HUDLabel(text: model.surface.canvas?.title ?? "Canvas", color: Theme.accent, size: 12)
                Spacer(minLength: 8)
                HUDLabel(text: "rev \(model.surface.rev)", color: Theme.faint, size: 9)
                if !model.kiosk {
                    HUDButton(title: "Close", tint: Theme.dim) { close() }
                }
            }
            if let root = SceneNode(model.surface.canvas?.root) {
                GeometryReader { geometry in
                    ScrollViewReader { proxy in
                        ScrollView(.vertical, showsIndicators: false) {
                            SceneNodeView(node: root)
                                .equatable()
                                .environment(\.sceneAction, SceneAction(model: model, widgetID: nil))
                                .padding(.bottom, 8)
                            .environment(\.sceneMaxColumns, Self.columns(forWidth: geometry.size.width))
                            .id(Self.topID)
                        }
                        .onAppear { proxy.scrollTo(Self.topID, anchor: .top) }
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(ChamferedRect(cut: 16).fill(Theme.deep.opacity(0.96)))
        .accessibilityAddTraits(.isModal)
    }

    private static let topID = "canvas-top"

    /// Border, scan pass and corner marks: everything drawn around the
    /// content rather than in it.
    private var outline: some View {
        Color.clear
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .overlay(
                ChamferedRect(cut: 16)
                    .strokeBorder(
                        LinearGradient(
                            colors: [Theme.accent.opacity(0.9), Theme.line, Theme.line, Theme.accent.opacity(0.6)],
                            startPoint: .topLeading, endPoint: .bottomTrailing),
                        lineWidth: 1)
            )
            .overlay(scan)
            .overlay(CornerBrackets().stroke(Theme.accent.opacity(0.8), lineWidth: 1.5).padding(-7))
    }

    /// A band of light that passes down the window once, as it opens.
    private var scan: some View {
        GeometryReader { geometry in
            LinearGradient(
                colors: [.clear, Theme.accent.opacity(0.28), .clear],
                startPoint: .top, endPoint: .bottom)
                .frame(height: 90)
                .offset(y: swept ? geometry.size.height : -90)
                .opacity(swept ? 0 : 1)
        }
        .clipShape(ChamferedRect(cut: 16))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func open() {
        if reduceMotion {
            spread = true
            swept = true
            withAnimation(.easeOut(duration: 0.2)) { unfolded = true }
            return
        }
        withAnimation(.easeOut(duration: 0.22)) { spread = true }
        withAnimation(.spring(response: 0.42, dampingFraction: 0.74).delay(0.2)) { unfolded = true }
        withAnimation(.easeInOut(duration: 0.9).delay(0.5)) { swept = true }
    }

    private func close() {
        guard !closing else { return }
        closing = true
        withAnimation(.easeIn(duration: reduceMotion ? 0.15 : 0.24)) { unfolded = false }
        // The canvas of the thread it was closed on, also when another
        // thread has come on screen meanwhile (which keeps its own).
        let thread = model.activeThreadID
        DispatchQueue.main.asyncAfter(deadline: .now() + (reduceMotion ? 0.15 : 0.26)) {
            model.closeCanvas(of: thread)
        }
    }
}

/// Four corner marks just outside a rectangle.
private struct CornerBrackets: Shape {
    var length: CGFloat = 16

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let corners: [(CGPoint, CGFloat, CGFloat)] = [
            (CGPoint(x: rect.minX, y: rect.minY), 1, 1),
            (CGPoint(x: rect.maxX, y: rect.minY), -1, 1),
            (CGPoint(x: rect.maxX, y: rect.maxY), -1, -1),
            (CGPoint(x: rect.minX, y: rect.maxY), 1, -1),
        ]
        for (point, dx, dy) in corners {
            path.move(to: CGPoint(x: point.x + dx * length, y: point.y))
            path.addLine(to: point)
            path.addLine(to: CGPoint(x: point.x, y: point.y + dy * length))
        }
        return path
    }
}

/// Everything of the model that the canvas window shows. A view of the
/// canvas that reads something else of the model's must add it here.
struct CanvasInputs: Equatable {
    let surface: SurfaceState
    let thread: String
    let kiosk: Bool

    @MainActor
    init(_ model: AppModel) {
        surface = model.surface
        thread = model.activeThreadID
        kiosk = model.kiosk
    }
}
