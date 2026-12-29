import AegisCore
import AegisHouse
import AegisScene
import SwiftUI

/// The house as a list: every room and device by name, for reading, for
/// VoiceOver, and for what the drawing has no room for.
struct HousePanel: View {
    let house: String
    let made: HouseModel
    let scene: HouseScene
    let model: AppModel
    @ObservedObject var hub: HouseHub
    @ObservedObject var entities: EntityHub
    @Binding var room: Int?
    @Binding var automation: String?
    @Binding var picked: String?
    @Binding var placing: HouseCandidate?
    let editing: Bool
    let act: (HouseDevice) -> Void
    let properties: (HouseDevice) -> Void
    let putIn: (HouseCandidate, Int) -> Void
    /// The rooms are the headings of one list, on a Mac; else they are a
    /// list of their own under the devices.
    var byRoom = Self.groupsByRoom

    static let groupsByRoom: Bool = {
        #if os(macOS)
        true
        #else
        false
        #endif
    }()

    @State private var query = ""
    @State private var showsAutomations = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if byRoom, !editing {
                    if let room { oneRoom(made.rooms[room]) } else { whole }
                } else {
                    if editing { editor } else {
                        devices
                        if !scene.automations(in: room).isEmpty { automations }
                    }
                    if !byRoom { rooms }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Theme.deep)
        .overlay(alignment: .topLeading) { Rectangle().fill(Theme.line).frame(maxWidth: .infinity, maxHeight: 1) }
    }

    // MARK: By room

    /// Every room with something in it. The automations come first, as one
    /// line: they are not to be looked for under a hundred devices.
    @ViewBuilder private var whole: some View {
        if !scene.automations.isEmpty {
            let open = showsAutomations || automation != nil
            VStack(alignment: .leading, spacing: 4) {
                Button {
                    showsAutomations = !open
                    if open { automation = nil }
                } label: {
                    line(Text("Automations"), count: scene.automations.count, symbol: open ? "chevron.down" : "chevron.right")
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Automations")
                .accessibilityValue("\(scene.automations.count), \(open ? "shown" : "hidden")")
                .accessibilityAddTraits(.isHeader)
                if open { automationRows }
            }
        }
        let groups = scene.groups(in: made)
        if groups.isEmpty { Text("No devices are placed in this house yet.").font(Theme.body(12)).foregroundStyle(Theme.faint) }
        ForEach(groups) { g in
            VStack(alignment: .leading, spacing: 4) {
                heading(g)
                byKind(g.devices) { device($0, detail: $0.spot.outside ? $0.spot.room.map { "by \(made.rooms[$0].name)" } : nil) }
            }
        }
    }

    /// The picked room, also one with nothing in it.
    @ViewBuilder private func oneRoom(_ r: HouseModel.Room) -> some View {
        let here = scene.devices.filter { $0.spot.room == r.id }
        VStack(alignment: .leading, spacing: 4) {
            Button { room = nil } label: { line(Text("All rooms"), count: nil, symbol: "chevron.left") }
                .buttonStyle(.plain)
            roomHeading(r, count: here.count)
            if here.isEmpty { Text("No devices in this room.").font(Theme.body(12)).foregroundStyle(Theme.faint) }
            byKind(here) { device($0, detail: $0.spot.outside ? "outside" : nil) }
        }
        if !scene.automations(in: r.id).isEmpty { automations }
    }

    /// Devices by kind and name, a thin line between the kinds.
    private func byKind<Row: View>(_ devices: [HouseDevice], @ViewBuilder row: @escaping (HouseDevice) -> Row) -> some View {
        let runs = HouseScene.runs(devices)
        return ForEach(runs, id: \.first?.kind) { run in
            if run.first?.kind != runs.first?.first?.kind {
                Rectangle().fill(Theme.line).frame(height: 1).padding(.vertical, 2).accessibilityHidden(true)
            }
            ForEach(run) { row($0) }
        }
    }

    private func line(_ text: Text, count: Int?, symbol: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: Theme.scaled(10), weight: .semibold)).frame(width: 12)
            text.font(Theme.body(13))
            Spacer()
            if let count { Text("\(count)").font(Theme.mono(11)).foregroundStyle(Theme.dim) }
        }
        .foregroundStyle(Theme.accent)
        .frame(minHeight: max(Theme.minTarget, 28))
        .contentShape(Rectangle())
    }

    /// Over a group: its floor, where that begins, and its room, which a
    /// click picks.
    @ViewBuilder private func heading(_ g: HouseScene.Group) -> some View {
        if let f = g.opensFloor, made.floors.count > 1 {
            HUDLabel(text: made.floors[f].name, color: Theme.dim, size: 10).padding(.top, 6).accessibilityAddTraits(.isHeader)
        }
        switch g.place {
        case .room(let r): roomHeading(made.rooms[r], count: g.devices.count)
        case .outside: HUDLabel(text: "Outside", color: Theme.dim, size: 10).padding(.top, 6).accessibilityAddTraits(.isHeader)
        case .nowhere: HUDLabel(text: "In no room", color: Theme.dim, size: 10).padding(.top, 6).accessibilityAddTraits(.isHeader)
        }
    }

    private func roomHeading(_ r: HouseModel.Room, count: Int) -> some View {
        Button { room = room == r.id ? nil : r.id } label: {
            VStack(spacing: 3) {
                HStack {
                    Text(verbatim: r.name).font(Theme.heading(13)).foregroundStyle(room == r.id ? Theme.accent : Theme.text)
                    Spacer()
                    Text("\(count)").font(Theme.mono(11)).foregroundStyle(Theme.dim)
                }
                Rectangle().fill(room == r.id ? Theme.accent.opacity(0.6) : Theme.line).frame(height: 1)
            }
            .frame(minHeight: max(Theme.minTarget, 26))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(r.name)
        .accessibilityValue("\(HouseScene.spokenSize(r)), \(count) devices")
        .accessibilityAddTraits(room == r.id ? [.isHeader, .isSelected] : .isHeader)
    }

    // MARK: Devices

    private var devices: some View {
        let shown = scene.devices.filter { room == nil || $0.spot.room == room }
        return VStack(alignment: .leading, spacing: 4) {
            HUDLabel(text: room.map { "Devices in \(made.rooms[$0].name)" } ?? "Devices", color: Theme.dim, size: 10)
                .accessibilityAddTraits(.isHeader)
            if shown.isEmpty {
                Text(room == nil ? "No devices are placed in this house yet." : "No devices in this room.")
                    .font(Theme.body(12)).foregroundStyle(Theme.faint)
            }
            if room == nil {
                // The whole house by name; its rooms are a list of their own.
                ForEach(shown.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) { device($0, detail: $0.place(in: made)) }
            } else {
                byKind(shown) { device($0, detail: $0.spot.outside ? $0.place(in: made) : nil) }
            }
        }
    }

    private func device(_ d: HouseDevice, detail: String?) -> some View {
        let place = d.place(in: made), notice = entities.notices[d.id]?.text
        return HStack(spacing: 10) {
            Button { act(d) } label: {
                HStack(spacing: 10) {
                    HouseBadge(look: d.look, size: 28).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: d.name).font(Theme.body(13)).foregroundStyle(Theme.text).lineLimit(2)
                        Text(verbatim: notice ?? [d.status, detail].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(Theme.body(11)).foregroundStyle(notice == nil ? Theme.dim : Theme.warn)
                    }
                    Spacer(minLength: 0)
                }
                .frame(minHeight: max(Theme.minTarget, 36))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(d.name)
            .accessibilityValue([d.status, place.map { d.spot.outside ? $0 : "in \($0)" }, notice].compactMap { $0 }.joined(separator: ", "))
            HUDIconButton(symbol: "slider.horizontal.3", label: "Properties of \(d.name)") { properties(d) }
        }
    }

    // MARK: Automations

    private var automations: some View {
        VStack(alignment: .leading, spacing: 4) {
            HUDLabel(text: "Automations", color: Theme.dim, size: 10).accessibilityAddTraits(.isHeader)
            automationRows
        }
    }

    @ViewBuilder private var automationRows: some View {
        Text(hub.houses[house]?.contents.state?.relations == true
            ? "Tap one to see what it touches." : "The gateway cannot say what these touch.")
            .font(Theme.body(11)).foregroundStyle(Theme.faint)
        ForEach(scene.automations(in: room)) { row($0) }
    }

    private func row(_ a: HouseAutomation) -> some View {
        let state = entities.store.shown(a.id), chosen = automation == a.id
        let usable = hub.live && state?.available == true && state?.controllable == true
        let links = scene.links(a.id)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Button { automation = chosen ? nil : a.id } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: a.name).font(Theme.body(13)).foregroundStyle(Theme.text)
                        TimelineView(.periodic(from: .now, by: 30)) { time in
                            Text(verbatim: status(a, state, now: time.date)).font(Theme.body(11))
                                .foregroundStyle(entities.notices[a.id] == nil ? Theme.dim : Theme.warn)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: max(Theme.minTarget, 36), alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(chosen ? .isSelected : [])
                Toggle("", isOn: Binding(get: { state?.isOn ?? false }, set: { on in
                    model.sendEntityCommand(entity: a.id, action: on ? "turn_on" : "turn_off", value: nil)
                }))
                .labelsHidden().toggleStyle(.switch).tint(Theme.accent).controlSize(.small)
                .disabled(!usable || state?.has(.onOff) != true || entities.queue.isBusy(a.id))
                .accessibilityLabel("\(a.name) turned on")
            }
            if chosen {
                if !links.from.isEmpty || !links.to.isEmpty {
                    Text(verbatim: "\(names(links.from)) → \(names(links.to))").font(Theme.body(11)).foregroundStyle(Theme.warn)
                        .accessibilityLabel("From \(names(links.from)) to \(names(links.to))")
                } else {
                    Text("None of its devices are in the house.").font(Theme.body(11)).foregroundStyle(Theme.faint)
                }
                HUDButton(title: "Run", symbol: "play.fill", enabled: usable && EntityControl.canRun(state, busy: entities.queue.isBusy(a.id))) {
                    model.sendEntityCommand(entity: a.id, action: "run", value: nil)
                }
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .background(ChamferedRect(cut: 6).fill(chosen ? Color(hex: 0x2A2012) : .clear))
    }

    private func names(_ d: [HouseDevice]) -> String { d.isEmpty ? "nothing placed" : d.map(\.name).joined(separator: ", ") }

    private func status(_ a: HouseAutomation, _ state: EntityState?, now: Date) -> String {
        if let notice = entities.notices[a.id] { return notice.text }
        guard hub.live else { return "Not connected" }
        guard let state, state.available else { return "Unavailable" }
        let ran = EntityControl.lastRunText(state, now: now) ?? "never ran"
        return state.isOn ? ran : "Turned off, \(ran)"
    }

    // MARK: Rooms

    private var rooms: some View {
        VStack(alignment: .leading, spacing: 4) {
            HUDLabel(text: "Rooms", color: Theme.dim, size: 10).accessibilityAddTraits(.isHeader)
            ForEach(made.floors) { f in
                if made.floors.count > 1 { Text(verbatim: f.name).font(Theme.body(11)).foregroundStyle(Theme.faint).padding(.top, 4) }
                ForEach(f.rooms.map { made.rooms[$0] }.filter { !$0.quiet }) { r in
                    let count = scene.devices.filter { $0.spot.room == r.id }.count
                    Button { room = room == r.id ? nil : r.id } label: {
                        HStack {
                            Text(verbatim: r.name).font(Theme.body(13)).foregroundStyle(room == r.id ? Theme.accent : Theme.text)
                            Spacer()
                            if count > 0 { Text("\(count)").font(Theme.mono(11)).foregroundStyle(Theme.dim) }
                        }
                        .frame(minHeight: max(Theme.minTarget, 26))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(r.name)
                    .accessibilityValue("\(HouseScene.spokenSize(r)), \(count) devices")
                    .accessibilityAddTraits(room == r.id ? .isSelected : [])
                }
            }
        }
    }

    // MARK: Editing

    private var editor: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let id = picked, let d = scene.device(id) {
                HStack(spacing: 10) {
                    HouseBadge(look: d.look, size: 28).accessibilityHidden(true)
                    VStack(alignment: .leading) {
                        Text(verbatim: d.name).font(Theme.body(13)).foregroundStyle(Theme.text)
                        Text(verbatim: d.place(in: made) ?? "Outside the rooms").font(Theme.body(11))
                            .foregroundStyle(d.spot.outside ? Theme.warn : Theme.dim)
                    }
                    Spacer()
                    HUDIconButton(symbol: "slider.horizontal.3", label: "Properties of \(d.name)") { properties(d) }
                    HUDButton(title: "Remove", tint: Theme.crit) {
                        picked = nil
                        model.changeHouse(house, entity: id, to: nil)
                    }
                }
            } else {
                Text("Drag a device to move it, past an outer wall to put it outside. Tap one to change or remove it. Pick one from the list to add it.")
                    .font(Theme.body(12)).foregroundStyle(Theme.dim)
            }
            HUDLabel(text: "Add a device", color: Theme.dim, size: 10).accessibilityAddTraits(.isHeader)
            HUDField(label: "", placeholder: "Search devices", text: $query)
                .task(id: query) {
                    try? await Task.sleep(nanoseconds: 300_000_000)
                    if !Task.isCancelled { model.searchHouse(house, query: query) }
                }
            if let placing {
                if let room { HUDButton(title: "Put in \(made.rooms[room].name)", prominent: true) { putIn(placing, room) } }
                if byRoom { roomMenu(placing) }
            }
            ForEach(hub.candidates) { c in
                let look = HouseShow.Look(symbol: HousePlaced.camera(in: c.id) == nil ? EntityIcon.symbol(state: nil, id: c.id) : "video.fill", glyph: 0xA9C6D8, fill: 0x0A111B, border: 0x4A7390)
                choice(c.name, c.area ?? c.id, HouseBadge(look: look, size: 24), chosen: placing?.id == c.id) {
                    placing = placing?.id == c.id ? nil : c
                }
            }
            if hub.candidatesMore, !hub.searching { HUDButton(title: "More") { model.searchHouse(house, query: query, more: true) } }
            if hub.candidates.isEmpty, !hub.searching { Text("Nothing found.").font(Theme.body(12)).foregroundStyle(Theme.faint) }
            HUDLabel(text: "In the house", color: Theme.dim, size: 10).accessibilityAddTraits(.isHeader)
            if byRoom {
                ForEach(scene.groups(in: made)) { g in
                    VStack(alignment: .leading, spacing: 4) {
                        heading(g)
                        byKind(g.devices) { placed($0, detail: $0.spot.outside ? $0.spot.room.map { "by \(made.rooms[$0].name)" } : $0.status) }
                    }
                }
            } else {
                byKind(scene.devices) { placed($0, detail: $0.place(in: made)) }
            }
        }
    }

    private func placed(_ d: HouseDevice, detail: String?) -> some View {
        choice(d.name, detail, HouseBadge(look: d.look, size: 24), chosen: picked == d.id) { picked = picked == d.id ? nil : d.id }
    }

    /// Every room, also those with nothing in them, which the list leaves
    /// out: without pointing at the drawing.
    private func roomMenu(_ candidate: HouseCandidate) -> some View {
        Menu {
            ForEach(made.floors) { f in
                Section(f.name) {
                    ForEach(f.rooms.map { made.rooms[$0] }.filter { !$0.quiet }) { r in Button(r.name) { putIn(candidate, r.id) } }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text("Put in…").font(Theme.body(13))
                Image(systemName: "chevron.up.chevron.down").font(.system(size: Theme.scaled(10)))
            }
            .foregroundStyle(Theme.accent)
            .frame(minHeight: max(Theme.minTarget, 28))
            .contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel("Put \(candidate.name) in a room")
    }

    private func choice(_ name: String, _ detail: String?, _ badge: HouseBadge, chosen: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                badge.accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: name).font(Theme.body(13)).foregroundStyle(chosen ? Theme.accent : Theme.text)
                    if let detail { Text(verbatim: detail).font(Theme.body(11)).foregroundStyle(Theme.dim) }
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: max(Theme.minTarget, 32))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}
