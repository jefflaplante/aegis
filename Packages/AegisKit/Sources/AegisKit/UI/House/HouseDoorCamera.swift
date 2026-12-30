import AegisCore
import AegisHouse
import AegisScene
import SwiftUI
import simd

/// Whose picture stands over the question about a door: the camera its
/// owner chose, else the one that stands nearest. Nothing links a door
/// behind a UniFi reader to the camera in that reader, so that one is
/// chosen, or placed at the door, like any other; its name is on the
/// picture.
struct HouseDoorCamera: Equatable {
    var id: String
    var name: String

    /// How far from a door a camera may stand, in metres.
    static let reach = 4.0
    /// Who wants in is outside: a camera indoors counts as this much
    /// farther away.
    static let indoors = 1.5

    static func nearest(to d: HouseDevice, in devices: [HouseDevice]) -> HouseDevice? {
        func far(_ c: HouseDevice) -> Double { simd_distance(c.spot.point, d.spot.point) }
        func weight(_ c: HouseDevice) -> (Double, String) { (far(c) + (c.spot.outside ? 0 : indoors), c.id) }
        return devices.filter { $0.cameraID != nil && $0.spot.floor == d.spot.floor && far($0) <= reach }
            .min { weight($0) < weight($1) }
    }

    /// Nil: the question stands alone. A camera that is off or gone is not
    /// replaced by another, which would show another place.
    static func of(_ d: HouseDevice, in scene: HouseScene, cameras: HouseCameras) -> HouseDoorCamera? {
        guard cameras.available, HouseAsk.takes(d) else { return nil }
        let id: String?
        switch d.placed.doorCamera {
        case nil, HousePlaced.doorCameraAuto: id = nearest(to: d, in: scene.devices)?.cameraID
        case let choice?: id = HousePlaced.camera(in: choice)
        }
        guard let id, let known = cameras.known[id], known.online else { return nil }
        return HouseDoorCamera(id: id, name: scene.device(HousePlaced.camera(id))?.name ?? known.name)
    }

    /// What a card needs under its picture: a question of two lines, the
    /// buttons, and its edges.
    static let words: CGFloat = 150

    /// The picture over a card's words: as large as leaves the card inside
    /// the view and off the icon, and never cut. Nil: there is no room.
    static func size(shape: Double, in view: CGSize, beside at: CGPoint?, across: CGFloat, below: CGFloat, words: CGFloat = words) -> CGSize? {
        let edge: CGFloat = 10
        // A tall picture this low would be a stamp: it may cover the icon.
        let least: CGFloat = shape < 1 ? 170 : 90
        let width = min(300, view.width - 2 * edge - 2 * HouseAskMetrics.padding), card = width + 2 * HouseAskMetrics.padding
        let bottom = view.height - below - edge, whole = bottom - edge - words
        var height = whole
        if let at {
            let away = across / 2 + 12
            let beside = at.x + away + card + edge <= view.width || at.x - away - card - edge >= 0
            if !beside { height = max(at.y - away - edge, bottom - at.y - away) - words }
        }
        height = min(260, max(height, min(least, whole)))
        guard width > 0, height >= 72 else { return nil }
        let shape = min(2.4, max(0.5, shape))
        return width / shape <= height ? CGSize(width: width, height: width / shape) : CGSize(width: height * shape, height: height)
    }
}

/// What a door's properties offer.
struct HouseDoorCameras: Equatable {
    struct Item: Equatable, Identifiable {
        var id: String
        var name: String
    }

    /// The gateway can store a choice.
    var keeps: Bool
    /// The camera taken when none is chosen.
    var automatic: String?
    var all: [Item]

    init?(_ d: HouseDevice, in scene: HouseScene, cameras: HouseCameras, keeps: Bool) {
        guard HouseAsk.takes(d), cameras.available else { return nil }
        self.keeps = keeps
        automatic = HouseDoorCamera.nearest(to: d, in: scene.devices)?.name
        all = cameras.known.map { id, known in
            Item(id: HousePlaced.camera(id), name: scene.device(HousePlaced.camera(id))?.name ?? known.name)
        }.sorted { ($0.name.lowercased(), $0.id) < ($1.name.lowercased(), $1.id) }
    }

    var automaticTitle: String { automatic.map { "Automatic (\($0))" } ?? "Automatic (none near)" }

    func title(_ choice: String?) -> String {
        switch choice {
        case nil, HousePlaced.doorCameraAuto: return automaticTitle
        case HousePlaced.doorCameraNone: return "None"
        case let id: return all.first { $0.id == id }?.name ?? "A camera that is gone"
        }
    }
}

struct HouseDoorCameraPicker: View {
    let cameras: HouseDoorCameras
    let choice: String?
    let canEdit: Bool
    let choose: (String) -> Void

    private func item(_ value: String, _ title: String) -> some View {
        Button { choose(value) } label: {
            if (choice ?? HousePlaced.doorCameraAuto) == value { Label(title, systemImage: "checkmark") } else { Text(verbatim: title) }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HUDLabel(text: "Camera", color: Theme.dim, size: 10)
            if canEdit, cameras.keeps {
                Menu {
                    item(HousePlaced.doorCameraAuto, cameras.automaticTitle)
                    item(HousePlaced.doorCameraNone, "None")
                    Section { ForEach(cameras.all) { item($0.id, $0.name) } }
                } label: {
                    HStack(spacing: 6) {
                        Text(verbatim: cameras.title(choice)).font(Theme.body(13)).multilineTextAlignment(.leading)
                        Image(systemName: "chevron.up.chevron.down").font(.system(size: Theme.scaled(10)))
                    }
                    .foregroundStyle(Theme.accent)
                    .frame(minHeight: max(Theme.minTarget, 28))
                    .contentShape(Rectangle())
                }
                .menuStyle(.button).buttonStyle(.plain)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel("Camera, \(cameras.title(choice))")
            } else {
                Text(verbatim: cameras.title(choice)).font(Theme.body(13)).foregroundStyle(Theme.text)
            }
            Text(canEdit && !cameras.keeps ? HouseProperties.outdated : "Its live picture is shown when you are asked about this door.")
                .font(Theme.body(11)).foregroundStyle(Theme.faint).fixedSize(horizontal: false, vertical: true)
        }
    }
}
