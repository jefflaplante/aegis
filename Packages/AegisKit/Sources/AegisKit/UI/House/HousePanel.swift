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
    let putIn: (HouseCandidate) -> Void

    @State private var query = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if editing { editor } else {
                    devices
                    if !scene.automations(in: room).isEmpty { automations }
                }
                rooms
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Theme.deep)
        .overlay(alignment: .topLeading) { Rectangle().fill(Theme.line).frame(maxWidth: .infinity, maxHeight: 1) }
    }

    // MARK: Devices

    private var devices: some View {
        let shown = scene.devices.filter { room == nil || $0.spot.room == room }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return VStack(alignment: .leading, spacing: 4) {
            HUDLabel(text: room.map { "Devices in \(made.rooms[$0].name)" } ?? "Devices", color: Theme.dim, size: 10)
                .accessibilityAddTraits(.isHeader)
            if shown.isEmpty {
                Text(room == nil ? "No devices are placed in this house yet." : "No devices in this room.")
                    .font(Theme.body(12)).foregroundStyle(Theme.faint)
            }
            ForEach(shown) { device($0) }
        }
    }

    private func device(_ d: HouseDevice) -> some View {
        let place = d.place(in: made), notice = entities.notices[d.id]?.text
        return HStack(spacing: 10) {
            Button { act(d) } label: {
                HStack(spacing: 10) {
                    HouseBadge(look: d.look, size: 28).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: d.name).font(Theme.body(13)).foregroundStyle(Theme.text).lineLimit(2)
                        Text(verbatim: notice ?? [d.status, room == nil || d.spot.outside ? place : nil].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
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
            Text(hub.houses[house]?.contents.state?.relations == true
                ? "Tap one to see what it touches." : "The gateway cannot say what these touch.")
                .font(Theme.body(11)).foregroundStyle(Theme.faint)
            ForEach(scene.automations(in: room)) { row($0) }
        }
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
            if let placing, let room { HUDButton(title: "Put in \(made.rooms[room].name)", prominent: true) { putIn(placing) } }
            ForEach(hub.candidates) { c in
                let look = HouseShow.Look(symbol: EntityIcon.symbol(state: nil, id: c.id), glyph: 0xA9C6D8, fill: 0x0A111B, border: 0x4A7390)
                choice(c.name, c.area ?? c.id, HouseBadge(look: look, size: 24), chosen: placing?.id == c.id) {
                    placing = placing?.id == c.id ? nil : c
                }
            }
            if hub.candidatesMore, !hub.searching { HUDButton(title: "More") { model.searchHouse(house, query: query, more: true) } }
            if hub.candidates.isEmpty, !hub.searching { Text("Nothing found.").font(Theme.body(12)).foregroundStyle(Theme.faint) }
            HUDLabel(text: "In the house", color: Theme.dim, size: 10).accessibilityAddTraits(.isHeader)
            ForEach(scene.devices) { d in
                choice(d.name, d.place(in: made), HouseBadge(look: d.look, size: 24), chosen: picked == d.id) {
                    picked = picked == d.id ? nil : d.id
                }
            }
        }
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
