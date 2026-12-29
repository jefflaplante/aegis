import AegisCore
import AegisHouse
import AegisScene
import SwiftUI

/// A home tile that is a house and nothing else: from edge to edge.
struct HouseTile: View {
    let spec: HouseSpec
    let title: String
    let detail: String?
    let shared: Bool
    let notice: String?
    let model: AppModel
    @ObservedObject var hub: HouseHub
    let kiosk: Bool
    let onClose: (() -> Void)?
    let collapsed: Bool
    let onToggle: (() -> Void)?
    let dragID: String?
    let menu: PanelMenu?

    @AppStorage private var stored: String

    init(
        spec: HouseSpec, title: String, detail: String?, shared: Bool, notice: String?, model: AppModel, hub: HouseHub,
        kiosk: Bool, onClose: (() -> Void)?, collapsed: Bool, onToggle: (() -> Void)?, dragID: String?, menu: PanelMenu?
    ) {
        (self.spec, self.title, self.detail, self.shared, self.notice) = (spec, title, detail, shared, notice)
        (self.model, self.hub, self.kiosk, self.onClose, self.collapsed) = (model, hub, kiosk, onClose, collapsed)
        (self.onToggle, self.dragID, self.menu) = (onToggle, dragID, menu)
        _stored = AppStorage(wrappedValue: "", HouseLook.key(spec.house))
    }

    var body: some View {
        HUDPanel(
            title: title, trailing: shared ? "shared" : nil, detail: detail, tint: shared ? Theme.info : Theme.accent,
            padding: 12, flush: true, fillHeight: true, onClose: onClose, collapsed: collapsed, onToggle: onToggle,
            dragID: dragID, menu: menu, accessory: hub.houses[spec.house]?.model == nil || !HouseLook.canModel ? nil : accessory
        ) {
            VStack(alignment: .leading, spacing: 0) {
                if let notice {
                    Text(verbatim: notice).font(Theme.body(11)).foregroundStyle(Theme.warn)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 12).padding(.bottom, 8)
                }
                HouseSmall(spec: spec, look: HouseLook.resolved(stored, spec: spec), model: model, hub: hub, entities: model.entityHub)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(shared ? "\(title), shared by the owner" : title)
    }

    private var accessory: PanelAccessory {
        let blueprint = HouseLook.resolved(stored, spec: spec) == .blueprint
        return PanelAccessory(
            symbol: blueprint ? "cube" : "square.split.bottomrightquarter", label: blueprint ? "Show in 3D" : "Show the blueprint"
        ) { stored = (blueprint ? HouseSpec.Look.model : .blueprint).rawValue }
    }
}

/// A house on a canvas or among other nodes.
struct HouseNodeView: View {
    let node: SceneNode
    @Environment(\.entityModel) private var model

    var body: some View {
        if let model, let spec = HouseSpec(node) {
            Framed(spec: spec, model: model, hub: model.houseHub)
        } else {
            HouseMessage(text: "Not connected to a gateway.", retry: nil).frame(height: 200)
        }
    }

    private struct Framed: View {
        let spec: HouseSpec
        let model: AppModel
        let hub: HouseHub
        @AppStorage private var stored: String

        init(spec: HouseSpec, model: AppModel, hub: HouseHub) {
            (self.spec, self.model, self.hub) = (spec, model, hub)
            _stored = AppStorage(wrappedValue: "", HouseLook.key(spec.house))
        }

        var body: some View {
            HouseSmall(spec: spec, look: HouseLook.resolved(stored, spec: spec), model: model, hub: hub, entities: model.entityHub)
                .clipShape(ChamferedRect(cut: 8))
                .overlay(ChamferedRect(cut: 8).strokeBorder(Theme.line, lineWidth: 1))
        }
    }
}

struct HouseMessage: View {
    let text: String
    let retry: (() -> Void)?

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "house").font(.system(size: Theme.scaled(22))).foregroundStyle(Theme.faint).accessibilityHidden(true)
            Text(verbatim: text).font(Theme.body(12)).foregroundStyle(Theme.dim).multilineTextAlignment(.center)
            if let retry { HUDButton(title: "Try again", action: retry) }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension HouseHub {
    /// Why there is no drawing; nil while one is on its way or there.
    func message(_ id: String) -> String? {
        let house = houses[id]
        if house?.model != nil { return nil }
        if let problem = house?.problem { return problem }
        if !live { return offered ? "Not connected." : "This gateway has no house to show." }
        if house?.contents.state != nil, house?.contents.state?.plan == nil { return "The gateway has no plan of this house." }
        return nil
    }
}

/// The picture in a tile: a tap opens the house over the window. It takes no
/// drag, so the page under it scrolls.
struct HouseSmall: View {
    let spec: HouseSpec
    let look: HouseSpec.Look
    let model: AppModel
    @ObservedObject var hub: HouseHub
    @ObservedObject var entities: EntityHub
    @ObservedObject private var cameras: CameraHub

    init(spec: HouseSpec, look: HouseSpec.Look, model: AppModel, hub: HouseHub, entities: EntityHub) {
        (self.spec, self.look, self.model, self.hub, self.entities) = (spec, look, model, hub, entities)
        cameras = model.cameraHub
    }

    @State private var seen = false
    /// Turns for a little after it came into view, then rests.
    @State private var turning = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    static let turnTime: UInt64 = 20_000_000_000

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            if let house = hub.houses[spec.house]?.model {
                let scene = HouseScene(
                    model: house, contents: hub.houses[spec.house]?.contents ?? HouseContents(), states: { entities.store.shown($0) },
                    cameras: HouseCameras(cameras), live: hub.live)
                drawing(house, scene)
                    .contentShape(Rectangle())
                    .onTapGesture { hub.open = spec }
                if !hub.live {
                    HUDLabel(text: "Not connected", color: Theme.warn, size: 9).padding(10).allowsHitTesting(false)
                }
            } else if let message = hub.message(spec.house) {
                HouseMessage(text: message, retry: hub.live ? { model.retryHouse(spec.house) } : nil)
            } else {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 240, maxHeight: .infinity)
        .background(Theme.void)
        .modifier(HouseSeen(seen: $seen))
        .onAppear { model.needHouse(spec.house) }
        .modifier(HouseCameraList(model: model, on: seen && hub.live && hub.houses[spec.house]?.contents.placements.contains { $0.camera != nil } == true))
        .task(id: seen) {
            turning = seen && !reduceMotion && !ProcessInfo.processInfo.isLowPowerModeEnabled
            guard turning else { return }
            try? await Task.sleep(nanoseconds: Self.turnTime)
            if !Task.isCancelled { turning = false }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("House")
        .accessibilityValue(spoken)
        .accessibilityHint("Opens the rooms and devices")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { hub.open = spec }
    }

    private var spoken: String {
        guard let house = hub.houses[spec.house], house.model != nil else { return hub.message(spec.house) ?? "Loading" }
        guard hub.live else { return "Not connected" }
        let on = house.contents.placements.filter {
            $0.isLight && entities.store.shown($0.entity)?.isOn == true
        }.count
        return "\(house.contents.placements.count) devices, \(on) lights on"
    }

    @ViewBuilder private func drawing(_ house: HouseModel, _ scene: HouseScene) -> some View {
        let floor = spec.floor.flatMap { id in house.floors.first { $0.id == id }?.index }
        #if canImport(RealityKit)
        if look == .model, #available(macOS 15, iOS 18, *) {
            HouseSmallModel(
                model: house, scene: scene,
                options: .init(floor: floor, apart: floor == nil ? 0.55 : 0, still: reduceMotion),
                running: seen && hub.open == nil, idle: turning ? 0.07 : 0)
        } else {
            blueprint(house, scene, floor)
        }
        #else
        blueprint(house, scene, floor)
        #endif
    }

    private func blueprint(_ house: HouseModel, _ scene: HouseScene, _ floor: Int?) -> some View {
        HouseBlueprint(
            model: house, scene: scene, floor: floor ?? HouseScreen.mainFloor(house, scene), room: nil, automation: nil, picked: nil,
            active: false, editing: false, lens: .constant(nil))
    }
}

#if canImport(RealityKit)
@available(macOS 15, iOS 18, *)
private struct HouseSmallModel: View {
    @StateObject private var holder = HouseStageHolder()
    let model: HouseModel
    let scene: HouseScene
    let options: HouseScene.Options
    let running: Bool
    let idle: Float

    var body: some View {
        HouseModelDrawing(holder: holder, model: model, scene: scene, options: options, running: running, active: false, idle: idle)
    }
}
#endif
