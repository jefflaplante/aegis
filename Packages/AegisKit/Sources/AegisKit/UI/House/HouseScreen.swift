import AegisCore
import AegisHouse
import AegisScene
import SwiftUI
import simd

/// Shows the house over the window while one is open.
struct HouseHost: View {
    let model: AppModel
    @ObservedObject var hub: HouseHub

    var body: some View {
        if let spec = hub.open {
            HouseScreen(spec: spec, model: model, hub: hub, entities: model.entityHub)
                .id(spec.house)
                .transition(.opacity)
        }
    }
}

/// The home screen under the open house: it rests, and its page wheel, which
/// listens to the whole window, leaves the touches alone.
struct CoveredByHouse: ViewModifier {
    @ObservedObject var hub: HouseHub
    @Environment(\.windowInView) private var windowInView

    func body(content: Content) -> some View {
        content.environment(\.windowInView, windowInView && hub.open == nil)
    }
}

/// The house over the whole window: the drawing, and beside or under it the
/// rooms, the devices and the automations as a list.
struct HouseScreen: View {
    let spec: HouseSpec
    let model: AppModel
    @ObservedObject var hub: HouseHub
    @ObservedObject var entities: EntityHub

    @AppStorage private var stored: String
    @State private var options: HouseScene.Options
    @State private var editing = false
    /// The device chosen in the picker, to be put down.
    @State private var placing: HouseCandidate?
    /// A device while it is dragged.
    @State private var draft: HousePlaced?
    @State private var seen = false
    @State private var hint: String?
    /// The automation shown because it just ran, not because it was picked.
    @State private var flashed: String?
    /// The stage in 3D. The screen's own, not the drawing's: a turned phone
    /// makes the drawing afresh, and a walk goes on through that.
    @State private var holder: AnyObject? = Self.newHolder()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        spec: HouseSpec, model: AppModel, hub: HouseHub, entities: EntityHub, room: Int? = nil, automation: String? = nil, editing: Bool = false
    ) {
        (self.spec, self.model, self.hub, self.entities) = (spec, model, hub, entities)
        _stored = AppStorage(wrappedValue: "", HouseLook.key(spec.house))
        let floors = hub.houses[spec.house]?.model?.floors ?? []
        var start = HouseScene.Options(
            floor: spec.floor.flatMap { id in floors.first { $0.id == id }?.index }, apart: floors.count > 1 ? 0.55 : 0)
        start.room = room
        start.automation = automation
        _options = State(initialValue: start)
        _editing = State(initialValue: editing)
    }

    private static func newHolder() -> AnyObject? {
        #if canImport(RealityKit)
        if #available(macOS 15, iOS 18, *) { return HouseStageHolder() }
        #endif
        return nil
    }

    private var house: HouseHub.House? { hub.houses[spec.house] }
    private var look: HouseSpec.Look { HouseLook.resolved(stored, spec: spec) }
    private var canEdit: Bool { hub.live && house?.contents.state?.editable == true }

    /// The floor a blueprint opens on: where most devices are, else the
    /// largest.
    static func mainFloor(_ house: HouseModel, _ scene: HouseScene) -> Int {
        house.floors.max { a, b in
            func weight(_ f: HouseModel.Floor) -> (Int, Double) {
                (scene.devices.filter { $0.spot.floor == f.index }.count, f.rooms.reduce(0) { $0 + house.rooms[$1].area })
            }
            return weight(a) < weight(b)
        }?.index ?? 0
    }

    private func scene(_ made: HouseModel) -> HouseScene {
        var scene = HouseScene(
            model: made, contents: house?.contents ?? HouseContents(), states: { entities.store.shown($0) }, live: hub.live)
        if let draft, let at = scene.devices.firstIndex(where: { $0.id == draft.entity }), let spot = made.spot(draft.placement) {
            scene.devices[at].placed = draft
            scene.devices[at].spot = spot
        }
        return scene
    }

    var body: some View {
        ZStack {
            Theme.void.ignoresSafeArea()
            VStack(spacing: 0) {
                bar
                if let made = house?.model {
                    content(made, scene(made))
                } else if let message = hub.message(spec.house) {
                    HouseMessage(text: message, retry: hub.live ? { model.retryHouse(spec.house) } : nil)
                } else {
                    ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .modifier(HouseSeen(seen: $seen))
        .onAppear { model.needHouse(spec.house) }
        // The plan came after the screen: open it as it would have opened.
        .onChange(of: house?.model?.fingerprint) { was, _ in
            guard was == nil, let floors = house?.model?.floors else { return }
            options.floor = options.floor ?? spec.floor.flatMap { id in floors.first { $0.id == id }?.index }
            if floors.count > 1 { options.apart = 0.55 }
        }
        .onDisappear { (hub.notice, hub.candidates) = (nil, []) }
        .onChange(of: canEdit) { _, can in if !can { stopEditing() } }
        .onChange(of: ran) { was, now in noticeRuns(was, now) }
        .task(id: hint) {
            guard hint != nil else { return }
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            if !Task.isCancelled { hint = nil }
        }
        #if os(macOS)
        .onExitCommand { back() }
        #endif
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { hub.open = nil }
    }

    /// One step out: of the walk, the editing, the room, the house.
    private func back() {
        if entities.detail != nil { model.closeEntityDetail() }
        else if options.walking { leave() }
        else if placing != nil { placing = nil }
        else if editing { stopEditing() }
        else if options.room != nil { options.room = nil }
        else { hub.open = nil }
    }

    // MARK: The bar

    private var bar: some View {
        HStack(spacing: 10) {
            HUDLabel(text: "House", color: Theme.accent, size: 13)
            Spacer(minLength: 4)
            if house?.model != nil {
                if editing {
                    HUDIconButton(symbol: "arrow.uturn.backward", label: "Undo") { model.undoHouse(spec.house) }
                        .disabled(!hub.undo.contains { $0.house == spec.house })
                        .opacity(hub.undo.contains { $0.house == spec.house } ? 1 : 0.35)
                }
                if canEdit {
                    HUDButton(title: editing ? "Done" : "Edit", prominent: editing) { editing ? stopEditing() : startEditing() }
                }
                if HouseLook.canModel {
                    HUDSegments(options: [(.model, "3D"), (.blueprint, "Plan")], selection: Binding(
                        get: { look }, set: { next in
                            leave()
                            stored = next.rawValue
                        }))
                        .fixedSize()
                        .accessibilityElement(children: .contain)
                        .accessibilityLabel("Way of drawing")
                }
            }
            HUDIconButton(symbol: "xmark", label: "Close the house") { hub.open = nil }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    // MARK: Content

    private func content(_ made: HouseModel, _ scene: HouseScene) -> some View {
        GeometryReader { geo in
            // A phone on its side too: stacked, nothing is left of the house.
            let wide = geo.size.width > 760 || (geo.size.width > 560 && geo.size.width > geo.size.height)
            let layout = wide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            layout {
                drawing(made, scene)
                    .overlay(alignment: .bottom) { controls(made, scene).padding(12) }
                    .overlay(alignment: .topLeading) { card(made).padding(12) }
                    .clipped()
                if !(options.walking && !wide) {
                    HousePanel(
                        house: spec.house, made: made, scene: scene, model: model, hub: hub, entities: entities, room: $options.room,
                        automation: $options.automation, picked: $options.picked, placing: $placing, editing: editing,
                        act: { act($0, scene) }, putIn: { put($0, in: made) })
                        .frame(width: wide ? min(330, geo.size.width * 0.4) : nil, height: wide ? nil : geo.size.height * 0.44)
                }
            }
        }
    }

    @ViewBuilder private func drawing(_ made: HouseModel, _ scene: HouseScene) -> some View {
        #if canImport(RealityKit)
        if look == .model, #available(macOS 15, iOS 18, *), let holder = holder as? HouseStageHolder {
            HouseModelDrawing(
                holder: holder, model: made, scene: scene, options: shownOptions, running: seen, active: true, editing: editing,
                touch: touch(made, scene))
                // The buttons lie below the house, not on it.
                .padding(.bottom, options.walking ? 0 : options.floor == nil && made.floors.count > 1 ? 84 : 52)
        } else {
            blueprint(made, scene)
        }
        #else
        blueprint(made, scene)
        #endif
    }

    private var shownOptions: HouseScene.Options {
        var o = options
        o.still = reduceMotion
        o.automation = o.automation ?? flashed
        return o
    }

    private func blueprint(_ made: HouseModel, _ scene: HouseScene) -> some View {
        let floor = options.floor ?? Self.mainFloor(made, scene), t = touch(made, scene)
        return HouseBlueprint(
            model: made, scene: scene, floor: floor, room: options.room.flatMap { made.rooms[$0].floor == floor ? $0 : nil },
            automation: shownOptions.automation, picked: options.picked, active: true, editing: editing, below: made.floors.count > 1 ? 40 : 0, tapDevice: t.device,
            tapPlace: { t.place($0, floor, $1) }, move: { t.move($0, $1, floor, $2) })
    }

    // MARK: Over the drawing

    @ViewBuilder private func card(_ made: HouseModel) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if !hub.live {
                Text("Not connected. This is the house as last known.").font(Theme.body(12)).foregroundStyle(Theme.warn)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(ChamferedRect(cut: 8).fill(Theme.deep.opacity(0.88)))
            }
            if let r = options.room, made.rooms.indices.contains(r) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: made.rooms[r].name).font(Theme.heading(16)).foregroundStyle(Theme.text)
                    Text(verbatim: HouseScene.size(made.rooms[r])).font(Theme.mono(11)).foregroundStyle(Theme.dim)
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(ChamferedRect(cut: 8).fill(Theme.deep.opacity(0.88)))
                .overlay(ChamferedRect(cut: 8).strokeBorder(Theme.line, lineWidth: 1))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(made.rooms[r].name), \(HouseScene.spokenSize(made.rooms[r]))")
            }
            if let text = hub.notice ?? hint ?? placing.map({ "Tap where \($0.name) goes" }) {
                Text(verbatim: text).font(Theme.body(12)).foregroundStyle(Theme.warn)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(ChamferedRect(cut: 8).fill(Theme.deep.opacity(0.88)))
                    .onTapGesture { hub.notice = nil }
            }
        }
        .frame(maxWidth: 320, alignment: .leading)
    }

    @ViewBuilder private func controls(_ made: HouseModel, _ scene: HouseScene) -> some View {
        VStack(spacing: 8) {
            if options.walking {
                HStack(alignment: .bottom) {
                    #if !os(macOS)
                    HousePad { push in
                        camera { $0.push = push }
                    }
                    #endif
                    Spacer()
                    HStack(spacing: 8) {
                        HUDButton(title: options.glow == nil ? "Tour" : "Stop", symbol: options.glow == nil ? "figure.walk" : "stop.fill") {
                            options.glow == nil ? tour(made) : stopTour()
                        }
                        HUDButton(title: "Leave", symbol: "arrow.up.left.and.arrow.down.right", action: leave)
                    }
                    // Readable on a lit wall too.
                    .padding(6)
                    .background(ChamferedRect(cut: 9).fill(Theme.deep.opacity(0.88)))
                }
            } else {
                if look == .model, options.floor == nil, made.floors.count > 1 {
                    HStack(spacing: 8) {
                        HUDLabel(text: "Separate floors", color: Theme.dim, size: 9)
                        Slider(value: $options.apart, in: 0...1).tint(Theme.accent).frame(maxWidth: 180)
                            .accessibilityLabel("Separate floors")
                    }
                }
                HStack(spacing: 8) {
                    if made.floors.count > 1 {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HUDSegments(options: floors(made), selection: Binding(
                                get: { options.floor ?? (look == .model ? -1 : Self.mainFloor(made, scene)) },
                                set: { next in
                                    options.room = nil
                                    options.floor = next < 0 ? nil : next
                                }))
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    }
                    if options.room != nil { HUDButton(title: "Whole floor") { options.room = nil } }
                    if look == .model, !editing { HUDButton(title: "Walk", symbol: "figure.walk") { enter(made, scene) } }
                }
            }
        }
    }

    private func floors(_ made: HouseModel) -> [(value: Int, label: String)] {
        (look == .model ? [(value: -1, label: "All")] : []) + made.floors.map { (value: $0.index, label: $0.name) }
    }

    // MARK: Touch

    private func touch(_ made: HouseModel, _ scene: HouseScene) -> HouseTouch {
        HouseTouch(
            device: { id in
                if editing { options.picked = options.picked == id ? nil : id } else if let d = scene.device(id) { act(d, scene) }
            },
            place: { at, floor, room in
                if editing, let candidate = placing {
                    let height = HouseScene.height(for: candidate.id, in: room.map { made.rooms[$0] })
                    drop(candidate.id, at: at, height: height, floor: floor, in: made)
                } else if options.walking {
                    walk(to: at, floor: floor)
                } else {
                    options.room = options.room == room ? nil : room
                    options.picked = nil
                }
            },
            move: { id, at, floor, ended in
                guard editing, let d = scene.device(id) else { return }
                let ground = d.spot.room.map { made.rooms[$0].ground(at: d.spot.point) } ?? made.ground(at: d.spot.point, floor: d.spot.floor)
                guard let p = made.place(at: at, height: d.spot.z - ground, floor: floor) else { return }
                let placed = HousePlaced(entity: id, p, label: d.placed.label)
                options.picked = id
                draft = ended ? nil : placed
                if ended { model.changeHouse(spec.house, entity: id, to: placed) }
            })
    }

    private func drop(_ id: String, at: PlanPoint, height: Double, floor: Int, in made: HouseModel) {
        guard let p = made.place(at: at, height: height, floor: floor) else { return }
        model.changeHouse(spec.house, entity: id, to: HousePlaced(entity: id, p))
        placing = nil
        options.picked = id
    }

    /// The chosen device into the chosen room, without pointing.
    private func put(_ candidate: HouseCandidate, in made: HouseModel) {
        guard let r = options.room.map({ made.rooms[$0] }) else { return }
        drop(candidate.id, at: r.label, height: HouseScene.height(for: candidate.id, in: r), floor: r.floor, in: made)
    }

    /// A tap on a device: a light or a switch turns over, everything else
    /// opens its card, where a lock or a door asks first as ever.
    private func act(_ d: HouseDevice, _ scene: HouseScene) {
        guard hub.live else {
            hint = "Not connected to the gateway."
            return
        }
        if ["light", "switch", "fan", "input_boolean"].contains(d.domain),
           case .command(let command) = EntityControl.tap(
               shown: entities.store.shown(d.id), reported: entities.store.states[d.id], show: .auto, busy: entities.queue.isBusy(d.id)) {
            model.sendEntityCommand(entity: d.id, action: command.action, value: command.value)
        } else {
            model.showEntityDetail(EntityNodeSpec(entity: d.id, label: d.placed.label))
        }
    }

    private func startEditing() {
        leave()
        editing = true
        options.automation = nil
        model.searchHouse(spec.house, query: "")
    }
    private func stopEditing() {
        editing = false
        (placing, draft, options.picked) = (nil, nil, nil)
    }

    // MARK: On foot

    #if canImport(RealityKit)
    @available(macOS 15, iOS 18, *)
    private var stage: HouseStage? { (holder as? HouseStageHolder)?.stage }
    #endif

    private func camera(_ change: (inout HouseCamera) -> Void) {
        #if canImport(RealityKit)
        if #available(macOS 15, iOS 18, *), let stage {
            change(&stage.camera)
            stage.touch()
        }
        #endif
    }

    private func enter(_ made: HouseModel, _ scene: HouseScene) {
        #if canImport(RealityKit)
        guard #available(macOS 15, iOS 18, *), let stage, let walker = stage.walker else {
            hint = "The way through the house is still being worked out."
            return
        }
        let floor = options.room.map { made.rooms[$0].floor } ?? options.floor ?? Self.mainFloor(made, scene)
        let rooms = [options.room.map { made.rooms[$0] }].compactMap { $0 }
            + made.floors[floor].rooms.map { made.rooms[$0] }.sorted { $0.area > $1.area }
        for r in rooms {
            guard let at = walker.standing(near: r.label, floor: floor) else { continue }
            options.walking = true
            options.room = nil
            stage.reached = { room in options.glow = room }
            stage.camera.enter(at: at, floor: floor, model: made)
            stage.touch()
            #if os(macOS)
            hint = "Tap the floor to walk there, drag to look, W A S D to walk."
            #else
            hint = "Tap the floor to walk there, drag to look."
            #endif
            return
        }
        hint = "There is no way into this floor."
        #endif
    }

    private func walk(to at: PlanPoint, floor: Int) {
        #if canImport(RealityKit)
        guard #available(macOS 15, iOS 18, *), let stage, let walker = stage.walker else { return }
        options.glow = nil
        if !stage.camera.go(to: at, floor: floor, walker: walker) { hint = "No way there." }
        stage.touch()
        #endif
    }

    private func tour(_ made: HouseModel) {
        camera { c in
            let here = c.standing.flatMap { made.room(at: $0.at, floor: $0.floor)?.id }
            options.glow = here ?? -1
            c.tour(made.floors.flatMap(\.rooms).filter { !made.rooms[$0].quiet && $0 != here })
        }
    }
    private func stopTour() {
        options.glow = nil
        camera { $0.stop() }
    }
    private func leave() {
        guard options.walking else { return }
        (options.walking, options.glow) = (false, nil)
        camera { $0.leave() }
    }

    // MARK: Runs

    /// When each automation last ran, as the gateway says.
    private var ran: [String: String] {
        guard hub.live else { return [:] }
        var all: [String: String] = [:]
        for a in house?.contents.state?.automations ?? [] { all[a.id] = entities.store.states[a.id]?.text("last_triggered") }
        return all
    }

    private func noticeRuns(_ was: [String: String], _ now: [String: String]) {
        // Known before and different now: it ran while one looked. A state
        // seen for the first time says nothing.
        guard let id = now.first(where: { was[$0.key] != nil && was[$0.key] != $0.value })?.key else { return }
        if options.automation == nil { flashed = id } else if options.automation != id { return }
        options.runs += 1
        let run = options.runs
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            if options.runs == run { flashed = nil }
        }
    }
}

/// Steps by thumb.
struct HousePad: View {
    let push: (SIMD2<Float>) -> Void
    @State private var at = CGSize.zero

    var body: some View {
        ZStack {
            Circle().fill(Theme.deep.opacity(0.7)).overlay(Circle().strokeBorder(Theme.accent.opacity(0.5), lineWidth: 1))
            Circle().fill(Theme.accent.opacity(0.6)).frame(width: 44, height: 44).offset(at)
        }
        .frame(width: 112, height: 112)
        .contentShape(Circle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { d in
                let v = CGSize(width: d.location.x - 56, height: d.location.y - 56), l = max(1, hypot(v.width, v.height) / 40)
                at = CGSize(width: v.width / l, height: v.height / l)
                push(SIMD2(Float(at.width / 40), Float(-at.height / 40)))
            }
            .onEnded { _ in
                at = .zero
                push(.zero)
            })
        .accessibilityHidden(true)
    }
}
