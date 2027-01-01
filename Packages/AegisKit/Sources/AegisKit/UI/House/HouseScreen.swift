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
    @ObservedObject private var cameras: CameraHub
    /// The door asked about from the start.
    private let first: String?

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
    /// The device whose properties are open.
    @State private var sheet: String?
    /// The camera whose picture is open over the drawing.
    @State private var watched: String?
    /// What is asked beside a door's icon.
    @State private var asking: HouseAsk?
    /// The camera whose picture goes with it. Chosen when the question comes
    /// and kept: the buttons must not move under a finger.
    @State private var askCamera: HouseDoorCamera?
    @State private var anchor = HouseAnchor()
    /// Where fingers have moved the plan.
    @State private var lens: HouseBlueprint.Lens?
    @State private var lastTap: (at: Date, room: Int?) = (.distantPast, nil)
    /// Of the buttons under the house: it is drawn above them.
    @State private var controlsHeight: CGFloat = 44
    /// The stage in 3D. The screen's own, not the drawing's: a turned phone
    /// makes the drawing afresh, and the camera stays where it is.
    @State private var holder: AnyObject? = Self.newHolder()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        spec: HouseSpec, model: AppModel, hub: HouseHub, entities: EntityHub, room: Int? = nil, automation: String? = nil, editing: Bool = false,
        watched: String? = nil, asking: String? = nil
    ) {
        first = asking
        cameras = model.cameraHub
        _watched = State(initialValue: watched)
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

    /// The floor a blueprint shows: the chosen one, else the picked room's.
    static func planFloor(_ options: HouseScene.Options, _ house: HouseModel, _ scene: HouseScene) -> Int {
        options.floor ?? options.room.flatMap { house.rooms.indices.contains($0) ? house.rooms[$0].floor : nil } ?? mainFloor(house, scene)
    }

    private func scene(_ made: HouseModel) -> HouseScene {
        var scene = HouseScene(
            model: made, contents: house?.contents ?? HouseContents(), states: { entities.store.shown($0) },
            cameras: HouseCameras(cameras), live: hub.live)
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
            .accessibilityHidden(sheet != nil)
            if let sheet, let made = house?.model, case let scene = scene(made), let d = scene.device(sheet) {
                HouseDeviceSheet(
                    house: spec.house, device: d, made: made, model: model, hub: hub, canEdit: canEdit,
                    doorCameras: HouseDoorCameras(d, in: scene, cameras: HouseCameras(cameras), keeps: house?.contents.state?.doorCameras == true),
                    removed: { d in
                        close()
                        options.picked = nil
                        model.changeHouse(spec.house, entity: d.id, to: nil)
                        hint = "\(d.name) is out of the house. Edit has an undo button."
                    }, watch: { d in
                        close()
                        watch(d)
                    }, close: close)
                    .transition(.opacity)
            }
        }
        .modifier(HouseSeen(seen: $seen))
        .modifier(HouseCameraList(model: model, on: seen && hub.live && hasCameras))
        // Taken out, or not this person's to see any more.
        .onChange(of: watched.map { house?.contents.placed($0) == nil } ?? false) { _, gone in if gone { watched = nil } }
        .accessibilityHidden(cameras.live != nil)
        .onAppear {
            model.needHouse(spec.house)
            if let first, let made = house?.model, case let scene = scene(made), let d = scene.device(first) { ask(d, scene) }
        }
        // The plan came after the screen: open it as it would have opened.
        .onChange(of: house?.model?.fingerprint) { was, _ in
            guard was == nil, let floors = house?.model?.floors else { return }
            options.floor = options.floor ?? spec.floor.flatMap { id in floors.first { $0.id == id }?.index }
            if floors.count > 1 { options.apart = 0.55 }
        }
        .onDisappear {
            stopAsking()
            (hub.notice, hub.candidates) = (nil, [])
        }
        .modifier(HouseAskWatch(
            over: asking.map { face($0) == .over && after($0) == .nothing } ?? false, stands: asking.map { $0.stands(entities.store.states[$0.device]) } ?? true,
            after: asking.map(after) ?? .nothing, held: asking?.held != nil, hold: { asking?.held = $0 },
            refused: asking.map(refused) ?? false, refuse: { asking?.refused = true }, done: doneAsking, stop: stopAsking))
        .onChange(of: canEdit) { _, can in if !can { stopEditing() } }
        .onChange(of: options.floor) { _, _ in lens = nil }
        .onChange(of: options.room) { _, room in
            lens = nil
            // A room picked in the list may be on another floor than the
            // one that shows.
            if let room, let rooms = house?.model?.rooms, rooms.indices.contains(room), options.floor != nil || look == .blueprint {
                options.floor = rooms[room].floor
            }
        }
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

    private func close() { sheet = nil }

    private var hasCameras: Bool { house?.contents.placements.contains { $0.camera != nil || $0.doorCamera.flatMap(HousePlaced.camera(in:)) != nil } == true }

    /// What lies on top, and so what Escape takes away.
    enum Layer: CaseIterable { case camera, sheet, question, picture, placing, editing, room, house }

    static func top(_ there: Set<Layer>) -> Layer { Layer.allCases.first(where: there.contains) ?? .house }

    private func back() {
        var there: Set<Layer> = [.house]
        if cameras.live != nil { there.insert(.camera) }
        if sheet != nil { there.insert(.sheet) }
        if asking != nil { there.insert(.question) }
        if watched != nil { there.insert(.picture) }
        if placing != nil { there.insert(.placing) }
        if editing { there.insert(.editing) }
        if options.room != nil || lens != nil { there.insert(.room) }
        switch Self.top(there) {
        case .camera: model.closeCamera()
        case .sheet: close()
        case .question: stopAsking()
        case .picture: watched = nil
        case .placing: placing = nil
        case .editing: stopEditing()
        case .room: out()
        case .house: hub.open = nil
        }
    }

    /// One camera at a time: another one takes its place.
    private func watch(_ d: HouseDevice) {
        guard d.cameraID != nil else { return }
        // The list may be older than the camera's return.
        if !d.available { model.refreshCameraList(maxAge: 5) }
        watched = d.id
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
                        get: { look }, set: { stored = $0.rawValue }))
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
            let side = min(330, geo.size.width * 0.4)
            let layout = wide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            layout {
                drawing(made, scene)
                    .overlay(alignment: .bottom) {
                        controls(made, scene)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { controlsHeight = $0 }
                            .padding(12)
                    }
                    .overlay(alignment: .top) { over(made, scene, wide: wide, width: wide ? geo.size.width - side : geo.size.width).padding(12) }
                    .overlay { question(scene) }
                    .clipped()
                HousePanel(
                    house: spec.house, made: made, scene: scene, model: model, hub: hub, entities: entities, room: $options.room,
                    automation: $options.automation, picked: $options.picked, placing: $placing, editing: editing,
                    act: { act($0, scene) }, properties: { open($0.id) }, putIn: { put($0, room: $1, in: made) })
                    .frame(width: wide ? side : nil, height: wide ? nil : geo.size.height * (watched == nil && askCamera == nil ? 0.44 : 0.3))
            }
        }
    }

    @ViewBuilder private func drawing(_ made: HouseModel, _ scene: HouseScene) -> some View {
        #if canImport(RealityKit)
        if look == .model, #available(macOS 15, iOS 18, *), let holder = holder as? HouseStageHolder {
            HouseModelDrawing(
                holder: holder, model: made, scene: scene, options: shownOptions, running: seen && cameras.live == nil, active: true, editing: editing,
                touch: touch(made, scene), anchor: anchor)
                // The buttons lie below the house, not on it.
                .padding(.bottom, controlsHeight > 0 ? controlsHeight + 8 : 0)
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
        o.icons = editing
        o.watched = watched
        o.pointer = HouseMarks.hasPointer
        o.automation = o.automation ?? flashed
        return o
    }

    private func blueprint(_ made: HouseModel, _ scene: HouseScene) -> some View {
        let floor = Self.planFloor(options, made, scene)
        return HouseBlueprint(
            model: made, scene: scene, floor: floor, room: options.room.flatMap { made.rooms[$0].floor == floor ? $0 : nil },
            automation: shownOptions.automation, picked: options.picked, watched: watched, active: true, editing: editing,
            pointer: HouseMarks.hasPointer, below: controlsHeight, lens: $lens, touch: touch(made, scene), anchor: anchor)
    }

    // MARK: Over the drawing

    /// The words on the left and a camera's picture on the right; where
    /// there is no room beside it, the picture is as wide as the drawing.
    @ViewBuilder private func over(_ made: HouseModel, _ scene: HouseScene, wide: Bool, width: CGFloat) -> some View {
        let d = watched.flatMap(scene.device), across = wide ? min(420, width * 0.45) : width - 24
        if wide {
            HStack(alignment: .top, spacing: 12) {
                card(made)
                Spacer(minLength: 0)
                if let d { picture(d).frame(maxWidth: across, maxHeight: across * 0.8, alignment: .topTrailing) }
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                if let d { picture(d).frame(maxWidth: .infinity, maxHeight: across * 0.7, alignment: .top) }
                HStack { card(made); Spacer(minLength: 0) }
            }
        }
    }

    @ViewBuilder private func picture(_ d: HouseDevice) -> some View {
        if let camera = d.cameraID {
            // One stream at a time: the question about a door comes first.
            HouseCameraPanel(
                name: d.name, online: d.available, camera: camera, model: model, hub: cameras, running: seen && askCamera == nil,
                close: { watched = nil })
                .id(camera)
                .transition(.opacity)
        }
    }

    @ViewBuilder private func card(_ made: HouseModel) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if !hub.live {
                Text("Not connected. This is the house as last known.").font(Theme.body(12)).foregroundStyle(Theme.warn)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(ChamferedRect(cut: 8).fill(Theme.deep.opacity(0.88)))
            }
            let room = options.room.flatMap { made.rooms.indices.contains($0) ? made.rooms[$0] : nil }
            if room != nil || (look == .blueprint && lens != nil) {
                HStack(spacing: 10) {
                    HUDIconButton(symbol: "arrow.down.right.and.arrow.up.left", label: wayOut(made), action: out)
                    if let room {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: room.name).font(Theme.heading(15)).foregroundStyle(Theme.text)
                            Text(verbatim: HouseScene.size(room)).font(Theme.mono(10)).foregroundStyle(Theme.dim)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(room.name), \(HouseScene.spokenSize(room))")
                    }
                }
                .padding(.leading, 4).padding(.trailing, room == nil ? 4 : 12).padding(.vertical, 4)
                .background(ChamferedRect(cut: 8).fill(Theme.deep.opacity(0.92)))
                .overlay(ChamferedRect(cut: 8).strokeBorder(Theme.line, lineWidth: 1))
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
            if look == .model, options.floor == nil, made.floors.count > 1 {
                HStack(spacing: 8) {
                    HUDLabel(text: "Separate floors", color: Theme.dim, size: 9)
                    Slider(value: $options.apart, in: 0...1).tint(Theme.accent).frame(maxWidth: 180)
                        .accessibilityLabel("Separate floors")
                }
            }
            if made.floors.count > 1 {
                HouseFloors(options: floors(made), selection: Binding(
                    get: { look == .model ? options.floor ?? -1 : Self.planFloor(options, made, scene) },
                    set: { next in
                        options.room = nil
                        options.floor = next < 0 ? nil : next
                    }))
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
            hold: { open($0) },
            place: { at, floor, room in
                // A tap beside the question is a no.
                if asking != nil { return stopAsking() }
                if editing, let candidate = placing {
                    let height = HouseScene.height(for: candidate.id, in: room.map { made.rooms[$0] })
                    drop(candidate.id, at: at, height: height, floor: floor, in: made)
                } else {
                    tapped(room)
                }
            },
            out: { options.room = nil },
            move: { id, at, floor, ended in
                guard editing, let d = scene.device(id) else { return }
                let height = d.spot.z - made.level(of: d.spot)
                guard let p = made.place(at: at, height: height, floor: floor, outside: keepsOutside) else { return }
                let placed = d.placed.moved(to: p)
                sayWhere(d, placed, wanted: at, floor: floor, in: made)
                options.picked = id
                draft = ended ? nil : placed
                if ended { model.changeHouse(spec.house, entity: id, to: placed) }
            })
    }

    /// A tap goes to a room. A second one in the room already picked goes
    /// back out: a tap that missed an icon does nothing.
    private func tapped(_ room: Int?) {
        let now = Date(), again = now.timeIntervalSince(lastTap.at) < 0.35 && lastTap.room == room
        options.picked = nil
        if let room, room != options.room {
            options.room = room
            // The rest of a double tap belongs to this one.
            lastTap = (.distantPast, nil)
        } else if again {
            out()
            lastTap = (.distantPast, nil)
        } else {
            lastTap = (now, room)
        }
    }

    private func wayOut(_ made: HouseModel) -> String {
        look == .model && options.floor == nil || made.floors.count < 2 ? "Whole house" : "Whole floor"
    }

    private func out() {
        options.room = nil
        lens = nil
    }

    private func drop(_ id: String, at: PlanPoint, height: Double, floor: Int, in made: HouseModel) {
        guard let p = made.place(at: at, height: height, floor: floor, outside: keepsOutside) else { return }
        if !keepsOutside, made.isOut(at, floor: floor) { hint = HouseProperties.staysInside }
        model.changeHouse(spec.house, entity: id, to: HousePlaced(entity: id, p))
        placing = nil
        options.picked = id
    }

    private var keepsOutside: Bool { house?.contents.state?.outside == true }

    /// Past the outer wall, that it is outside now, or why it is not.
    private func sayWhere(_ d: HouseDevice, _ placed: HousePlaced, wanted: PlanPoint, floor: Int, in made: HouseModel) {
        if !keepsOutside {
            hint = made.isOut(wanted, floor: floor) ? HouseProperties.staysInside : nil
        } else if placed.isOutside, let spot = made.spot(placed.placement) {
            var next = d
            next.spot = spot
            hint = next.place(in: made)
        } else {
            hint = nil
        }
    }

    /// The chosen device into the chosen room, without pointing.
    private func put(_ candidate: HouseCandidate, room: Int, in made: HouseModel) {
        let r = made.rooms[room]
        drop(candidate.id, at: r.label, height: HouseScene.height(for: candidate.id, in: r), floor: r.floor, in: made)
    }

    /// A tap on a device: a light or a switch turns over, everything else
    /// opens its properties, where a lock or a door asks first as ever.
    private func act(_ d: HouseDevice, _ scene: HouseScene) {
        guard hub.live else {
            hint = "Not connected to the gateway."
            return
        }
        guard d.cameraID == nil else { return watch(d) }
        if HouseAsk.takes(d) { return ask(d, scene) }
        if ["light", "switch", "fan", "input_boolean"].contains(d.domain),
           case .command(let command) = EntityControl.tap(
               shown: entities.store.shown(d.id), reported: entities.store.states[d.id], show: .auto, busy: entities.queue.isBusy(d.id)) {
            model.sendEntityCommand(entity: d.id, action: command.action, value: command.value)
        } else {
            open(d.id)
        }
    }

    private func open(_ id: String) {
        stopAsking()
        // A door's properties list the cameras.
        if cameras.available { model.refreshCameraList(maxAge: 60) }
        sheet = id
    }

    // MARK: Asking beside the icon

    /// The first tap on a door. It moves nothing: the gateway is told what
    /// is wanted and answers with a question, and where it would not ask,
    /// this does.
    private func ask(_ d: HouseDevice, _ scene: HouseScene) {
        guard asking?.device != d.id || asking?.held != nil else { return }
        stopAsking()
        switch HouseAsk.about(d, reported: entities.store.states[d.id]) {
        case .failure(let why): hint = why.text
        case .success(let next):
            asking = next
            askCamera = HouseDoorCamera.of(d, in: scene, cameras: HouseCameras(cameras))
            entities.askedBeside = d.id
            if !next.local { model.sendEntityCommand(entity: d.id, action: next.command.action, value: next.command.value) }
        }
    }

    private func face(_ a: HouseAsk) -> HouseAsk.Face { a.face(entities.queue, notice: entities.notices[a.device]) }

    /// What was said about a door that did as it was told.
    /// Only a card with a picture stays once the door was answered.
    private func after(_ a: HouseAsk) -> HouseAsk.After {
        askCamera == nil ? .nothing : a.after(face(a), entities.store.states[a.device])
    }

    private func refused(_ a: HouseAsk) -> Bool {
        if a.sent, case .said(_, false) = face(a) { return true }
        return false
    }

    private func answerYes() {
        guard var a = asking else { return }
        if a.local, !a.sent {
            model.sendEntityCommand(entity: a.device, action: a.command.action, value: a.command.value)
        } else if let prompt = a.prompt(in: entities.queue) {
            model.confirmEntityPrompt(id: prompt.id, code: nil)
            // Too soon after it appeared: it still stands.
            guard entities.queue.prompt?.id != prompt.id else { return }
        } else {
            return
        }
        a.sent = true
        asking = a
    }

    /// Nothing is to happen, unless it was confirmed already.
    private func stopAsking() {
        guard let a = asking else { return }
        if !(a.local && a.sent), a.held == nil { model.withdrawEntityCommand(a.device) }
        doneAsking()
    }

    private func doneAsking() {
        (asking, askCamera) = (nil, nil)
        if entities.askedBeside != nil { entities.askedBeside = nil }
    }

    @ViewBuilder private func question(_ scene: HouseScene) -> some View {
        if let a = asking {
            Group {
                if let c = askCamera {
                    HouseAskShape(shot: cameras.shot(c.id)) { place(a, scene, shape: $0, live: $1) }
                } else {
                    place(a, scene, shape: nil)
                }
            }
            .id(a.device)
            .transition(.opacity)
        }
    }

    private func place(_ a: HouseAsk, _ scene: HouseScene, shape: Double?, live: @escaping (Double) -> Void = { _ in }) -> some View {
        HouseAskPlace(anchor: anchor, device: a.device, below: controlsHeight, moving: seen, shape: shape) { size in
            HouseAskCard(ask: a, face: after(a) == .waits ? .sending : face(a), prompt: a.prompt(in: entities.queue), yes: answerYes, no: stopAsking,
                size: askCamera == nil ? nil : size, look: scene.device(a.device)?.look) {
                if let c = askCamera {
                    HouseCameraPanel(
                        name: c.name, online: cameras.cameras[c.id]?.online == true, camera: c.id, model: model, hub: cameras, running: seen, bare: true, shape: live)
                        .id(c.id)
                }
            }
        }
    }

    private func startEditing() {
        stopAsking()
        editing = true
        watched = nil
        options.automation = nil
        model.searchHouse(spec.house, query: "")
    }
    private func stopEditing() {
        editing = false
        (placing, draft, options.picked) = (nil, nil, nil)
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
