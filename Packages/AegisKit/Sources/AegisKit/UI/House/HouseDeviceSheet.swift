import AegisCore
import AegisHouse
import AegisScene
import SwiftUI

/// One device of the house over the drawing: its controls, as its card has
/// them everywhere, and how it is placed and drawn.
struct HouseDeviceSheet: View {
    let house: String
    let device: HouseDevice
    let made: HouseModel
    let model: AppModel
    @ObservedObject var hub: HouseHub
    /// The owner's own connection, and it is up.
    let canEdit: Bool
    /// For a door: the cameras to choose from.
    var doorCameras: HouseDoorCameras?
    let removed: (HouseDevice) -> Void
    /// Opens a camera's picture.
    var watch: (HouseDevice) -> Void = { _ in }
    let close: () -> Void

    var body: some View {
        GeometryReader { geo in
            // Taller than a phone on its side, or than what the keyboard
            // leaves.
            ScrollView {
                ZStack {
                    Color.clear.contentShape(Rectangle()).onTapGesture(perform: close).accessibilityHidden(true)
                    if device.cameraID != nil {
                        HouseCameraCard(device: device, properties: AnyView(properties), watch: { watch(device) }, close: close)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        LiveEntity(
                            spec: EntityNodeSpec(entity: device.id, label: device.placed.label), tone: device.isUnlocked ? .crit : device.isOpenContact ? .warn : nil, model: model, hub: model.entityHub, card: true,
                            more: AnyView(properties), close: close)
                            .id(device.id)
                            // As tall as it likes: the page scrolls.
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(minWidth: geo.size.width, minHeight: geo.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(Theme.void.opacity(0.6).ignoresSafeArea())
        #if os(macOS)
        .onExitCommand(perform: close)
        #endif
    }

    private var properties: some View {
        VStack(alignment: .leading, spacing: 12) {
            Rectangle().fill(Theme.line).frame(height: 1).accessibilityHidden(true)
            HouseProperties(
                device: device, made: made, canEdit: canEdit, keepsShows: hub.houses[house]?.contents.state?.shows == true,
                keepsOutside: hub.houses[house]?.contents.state?.outside == true, doorCameras: doorCameras, notice: hub.notice,
                change: { model.changeHouse(house, entity: device.id, to: $0) },
                remove: { removed(device) })
                .id(device.id)
        }
    }
}

/// What the house knows of a device, apart from its state.
struct HouseProperties: View {
    let device: HouseDevice
    let made: HouseModel
    let canEdit: Bool
    /// The gateway can store what a device is drawn as.
    let keepsShows: Bool
    /// The gateway can store a place outside.
    var keepsOutside = false
    var doorCameras: HouseDoorCameras?
    let notice: String?
    let change: (HousePlaced) -> Void
    let remove: () -> Void

    @State private var label = ""

    static let outdated = "This gateway cannot store a choice here yet. Update Conduit to change it."

    static let staysInside = "This gateway cannot keep devices outside the walls yet. Update Conduit to place one there."

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if device.domain == "switch" { shows }
            if let doorCameras {
                HouseDoorCameraPicker(cameras: doorCameras, choice: device.placed.doorCamera, canEdit: canEdit) {
                    var next = device.placed
                    next.doorCamera = $0
                    if next.doorCamera != device.placed.doorCamera ?? HousePlaced.doorCameraAuto { change(next) }
                }
            }
            if canEdit { name }
            room
            if let notice { Text(verbatim: notice).font(Theme.body(12)).foregroundStyle(Theme.warn) }
            if canEdit { HUDButton(title: "Remove from the house", tint: Theme.crit, action: remove) }
        }
        .onAppear { label = device.placed.label ?? "" }
        .onChange(of: device.placed.label) { _, now in label = now ?? "" }
    }

    @ViewBuilder private var shows: some View {
        let editable = canEdit && keepsShows
        VStack(alignment: .leading, spacing: 6) {
            HUDLabel(text: "Shows as", color: Theme.dim, size: 10)
            if editable {
                HUDSegments(options: [(true, "Light"), (false, "Switch")], selection: Binding(get: { device.isLight }, set: { light in
                    var next = device.placed
                    next.shows = light ? HousePlaced.showsLight : HousePlaced.showsSwitch
                    change(next)
                }))
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Shows as")
                Text("A light lights its room in the drawing. What the switch does stays the same.")
                    .font(Theme.body(11)).foregroundStyle(Theme.faint).fixedSize(horizontal: false, vertical: true)
            } else {
                Text(device.isLight ? "Light" : "Switch").font(Theme.body(13)).foregroundStyle(Theme.text)
                if canEdit {
                    Text(Self.outdated).font(Theme.body(11)).foregroundStyle(Theme.faint).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var name: some View {
        HStack(alignment: .bottom, spacing: 8) {
            HUDField(label: "Name in the house", placeholder: device.ownName ?? device.id, text: $label, onSubmit: save)
            if Self.clean(label) != device.placed.label { HUDButton(title: "Save", prominent: true, action: save) }
        }
    }

    private func save() {
        var next = device.placed
        next.label = Self.clean(label)
        change(next)
    }

    /// As the gateway takes it: one line of at most 80 bytes, or none.
    static func clean(_ text: String) -> String? {
        var text = String(text.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }).trimmingCharacters(in: .whitespaces)
        while text.utf8.count > 80 { text.removeLast() }
        return text.isEmpty ? nil : text
    }

    private var room: some View {
        let here = device.place(in: made) ?? "Outside the rooms"
        return VStack(alignment: .leading, spacing: 6) {
            HUDLabel(text: "Room", color: Theme.dim, size: 10)
            if canEdit {
                Menu {
                    Button { if let next = made.placeOutside(from: device.spot) { change(device.placed.moved(to: next)) } } label: {
                        if device.spot.outside { Label("Outside", systemImage: "checkmark") } else { Text("Outside, through the nearest wall") }
                    }
                    .disabled(!keepsOutside || device.spot.outside)
                    ForEach(made.floors) { f in
                        Section(f.name) {
                            ForEach(f.rooms.map { made.rooms[$0] }.filter { !$0.quiet }) { r in
                                Button { if let next = Self.moved(device, to: r, in: made) { change(next) } } label: {
                                    if r.id == device.spot.room, !device.spot.outside { Label(r.name, systemImage: "checkmark") } else { Text(verbatim: r.name) }
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(verbatim: here).font(Theme.body(13))
                        Image(systemName: "chevron.up.chevron.down").font(.system(size: Theme.scaled(10)))
                    }
                    .foregroundStyle(Theme.accent)
                    .frame(minHeight: max(Theme.minTarget, 28))
                    .contentShape(Rectangle())
                }
                .menuStyle(.button).buttonStyle(.plain)
                .fixedSize()
                .accessibilityLabel("Room, \(here)")
                if !keepsOutside {
                    Text(Self.staysInside).font(Theme.body(11)).foregroundStyle(Theme.faint).fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text(verbatim: here).font(Theme.body(13)).foregroundStyle(Theme.text)
            }
        }
    }

    /// The middle of another room, as high over its floor as it was.
    static func moved(_ d: HouseDevice, to r: HouseModel.Room, in made: HouseModel) -> HousePlaced? {
        guard r.id != d.spot.room || d.spot.outside else { return nil }
        return made.place(at: r.label, height: d.spot.z - made.level(of: d.spot), floor: r.floor).map { d.placed.moved(to: $0) }
    }
}

/// The floors to choose from. They wrap: each can be reached at any width
/// and text size, and nothing lies over them.
struct HouseFloors: View {
    let options: [(value: Int, label: String)]
    @Binding var selection: Int

    var body: some View {
        HouseWrap(spacing: 6) {
            ForEach(options, id: \.value) {
                // Solid behind: the drawing runs on under the buttons.
                HUDSegments(options: [$0], selection: $selection)
                    .background(ChamferedRect(cut: 6).fill(Theme.deep.opacity(0.9)))
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Floor")
    }
}

/// Its views in rows, each as wide as it likes to be, the rows in the middle.
struct HouseWrap: Layout {
    var spacing: CGFloat = 8

    private func rows(_ width: CGFloat, _ views: Subviews) -> [(items: [(Int, CGSize)], size: CGSize)] {
        var rows: [(items: [(Int, CGSize)], size: CGSize)] = []
        for (i, v) in views.enumerated() {
            var size = v.sizeThatFits(.unspecified)
            if size.width > width { size = v.sizeThatFits(ProposedViewSize(width: width, height: nil)) }
            if let last = rows.indices.last, rows[last].size.width + spacing + size.width <= width {
                rows[last].items.append((i, size))
                rows[last].size = CGSize(width: rows[last].size.width + spacing + size.width, height: max(rows[last].size.height, size.height))
            } else {
                rows.append(([(i, size)], size))
            }
        }
        return rows
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let r = rows(proposal.width ?? .infinity, subviews)
        return CGSize(width: r.map(\.size.width).max() ?? 0, height: r.reduce(0) { $0 + $1.size.height } + spacing * CGFloat(max(0, r.count - 1)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(bounds.width, subviews) {
            var x = bounds.midX - row.size.width / 2
            for (i, size) in row.items {
                subviews[i].place(at: CGPoint(x: x, y: y + (row.size.height - size.height) / 2), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.size.height + spacing
        }
    }
}
