import AegisCore
import AegisHouse
import AegisScene
import SwiftUI
import simd

/// What the view does with a touch, in both ways of drawing.
struct HouseTouch {
    var device: (String) -> Void = { _ in }
    /// A device held, or clicked with the right button.
    var hold: (String) -> Void = { _ in }
    /// A place on a floor, and its room.
    var place: (PlanPoint, Int, Int?) -> Void = { _, _, _ in }
    /// Zoomed all the way out.
    var out: () -> Void = {}
    /// A device dragged to a place; true at the end.
    var move: (String, PlanPoint, Int, Bool) -> Void = { _, _, _, _ in }
}

#if canImport(RealityKit)
/// The house in three dimensions.
@available(macOS 15, iOS 18, *)
struct HouseModelDrawing: View {
    @ObservedObject var holder: HouseStageHolder
    let model: HouseModel
    let scene: HouseScene
    let options: HouseScene.Options
    let running: Bool
    /// False in a tile: a picture that turns slowly.
    let active: Bool
    var idle: Float = 0
    var editing = false
    var touch = HouseTouch()
    var anchor: HouseAnchor?

    @State private var held: String?

    var body: some View {
        Group {
            if let stage = holder.stage {
                HouseStageView(
                    stage: stage, show: scene.show(in: model, options), running: running, framesPerSecond: active ? 60 : 30,
                    idle: idle, hands: active ? hands(stage) : nil)
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { [stage] size in
                        anchor?.find = { [weak stage] id in stage?.mark(id, in: SIMD2(Float(size.width), Float(size.height))) }
                    }
                    .onChange(of: options.floor) { _, _ in frame(stage, animated: true) }
                    .onChange(of: options.apart) { _, _ in frame(stage, animated: false) }
                    .onChange(of: options.room) { _, room in
                        if let room { stage.frame(room: room, animated: !options.still) } else { frame(stage, animated: true) }
                    }
                    .onAppear { frame(stage, animated: false) }
                    // Light on the ground does not end in a straight line.
                    .overlay(alignment: .bottom) {
                        LinearGradient(colors: [Theme.void.opacity(0), Theme.void], startPoint: .top, endPoint: .bottom)
                            .frame(height: 28).allowsHitTesting(false)
                    }
                    .accessibilityHidden(true) // the list beside it says all of this
            } else if holder.failed {
                Text("This device cannot draw the house in 3D.").font(Theme.body(12)).foregroundStyle(Theme.faint)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Theme.void
            }
        }
        .onAppear { holder.use(model) }
        .onChange(of: model.fingerprint) { _, _ in holder.use(model) }
    }

    private func frame(_ stage: HouseStage, animated: Bool) {
        stage.apply(scene.show(in: model, options))
        stage.frame(animated: animated && !options.still)
        stage.touch()
    }

    private func hands(_ stage: HouseStage) -> HouseHands {
        HouseHands(
            tap: { p, size in
                if let id = stage.badge(at: p, in: size) { return touch.device(id) }
                // A point stands for its room: too small to mean one device.
                if let id = stage.badge(at: p, in: size, icons: false), let d = scene.device(id), d.spot.room != nil {
                    return touch.place(d.spot.point, d.spot.floor, d.spot.room)
                }
                // To put a device down, the spot itself; else the room it shows.
                if !editing, let r = stage.room(at: p, in: size) {
                    touch.place(model.rooms[r].label, model.rooms[r].floor, r)
                } else if let at = stage.ground(at: p, in: size, outside: editing ? options.floor ?? model.entrance : nil) {
                    touch.place(at.point, at.floor, at.room)
                }
            },
            hold: { p, size in if let id = stage.badge(at: p, in: size) { touch.hold(id) } },
            grab: { p, size in
                held = editing ? stage.badge(at: p, in: size) : nil
                return held != nil
            },
            carry: { p, size, ended in
                guard let held, let device = scene.device(held) else { return }
                // At the height it is drawn at, so that it stays under the finger.
                if let at = stage.ground(at: p, in: size, height: Float(HouseModel.markHeight), outside: device.spot.floor) { touch.move(held, at.point, at.floor, ended) }
                else if ended { touch.move(held, device.spot.point, device.spot.floor, true) }
                if ended { self.held = nil }
            })
    }
}
#endif

/// Whether a drawing is seen: the page, the window, the app and the scroll.
struct HouseSeen: ViewModifier {
    @Binding var seen: Bool
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.homePageInView) private var pageInView
    @Environment(\.windowInView) private var windowInView
    @State private var onScreen = false
    @State private var scrolled = true

    func body(content: Content) -> some View {
        let now = onScreen && scrolled && pageInView && AppShowing.now(windowInView: windowInView, scenePhase: scenePhase)
        visible(content)
            .onAppear { onScreen = true }
            .onDisappear { onScreen = false }
            .onChange(of: now, initial: true) { _, now in seen = now }
    }

    @ViewBuilder private func visible(_ content: Content) -> some View {
        if #available(macOS 15, iOS 18, visionOS 2, *) {
            content.onScrollVisibilityChange(threshold: 0.05) { scrolled = $0 }
        } else {
            content
        }
    }
}
