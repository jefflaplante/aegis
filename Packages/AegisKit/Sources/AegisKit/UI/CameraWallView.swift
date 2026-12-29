import AegisCore
import AegisScene
import SwiftUI

// The `camera_wall` node: several cameras in one mosaic, the one that last
// saw something large (AegisCore/CameraWall.swift decides which and where).
// A home tile that is nothing but a wall draws it from edge to edge with
// the number of cameras in its heading; anywhere else it has a frame.

/// Which camera the user keeps large, on this device.
enum CameraWallPin {
    /// Stored when the user follows activity although the node pins one.
    static let follow = "follow"

    static func key(_ wall: String) -> String { "cameraWallLead.\(wall)" }

    /// The pinned camera; nil to follow activity.
    static func resolved(_ stored: String, spec: CameraWallSpec) -> String? {
        switch stored {
        case "": return spec.lead
        case follow: return nil
        default: return stored
        }
    }
}

/// A home tile that is a camera wall.
struct CameraWallTile: View {
    let spec: CameraWallSpec
    let key: String
    let title: String
    let detail: String?
    let shared: Bool
    let notice: String?
    let model: AppModel
    @ObservedObject var hub: CameraHub
    let kiosk: Bool
    let onClose: (() -> Void)?
    let collapsed: Bool
    let onToggle: (() -> Void)?
    let dragID: String?
    let menu: PanelMenu?

    @AppStorage private var pin: String

    init(
        spec: CameraWallSpec, key: String, title: String, detail: String?, shared: Bool, notice: String?, model: AppModel,
        hub: CameraHub, kiosk: Bool, onClose: (() -> Void)?, collapsed: Bool, onToggle: (() -> Void)?, dragID: String?,
        menu: PanelMenu?
    ) {
        self.spec = spec
        self.key = key
        self.title = title
        self.detail = detail
        self.shared = shared
        self.notice = notice
        self.model = model
        self.hub = hub
        self.kiosk = kiosk
        self.onClose = onClose
        self.collapsed = collapsed
        self.onToggle = onToggle
        self.dragID = dragID
        self.menu = menu
        _pin = AppStorage(wrappedValue: "", CameraWallPin.key(key))
    }

    var body: some View {
        let count = CameraWallHeading.count(spec: spec, hub: hub)
        HUDPanel(
            title: title, trailing: shared ? ["shared", count].compactMap { $0 }.joined(separator: " ") : count,
            detail: detail, tint: shared ? Theme.info : Theme.accent, padding: 12, flush: true, fillHeight: true,
            onClose: onClose, collapsed: collapsed, onToggle: onToggle, dragID: dragID, menu: menu,
            accessory: kiosk ? nil : CameraWallHeading.accessory(spec: spec, hub: hub, pin: $pin)
        ) {
            VStack(alignment: .leading, spacing: 0) {
                if let notice {
                    Text(verbatim: notice)
                        .font(Theme.body(11))
                        .foregroundStyle(Theme.warn)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 12)
                        .padding(.bottom, 8)
                }
                CameraWallMosaic(spec: spec, pinned: CameraWallPin.resolved(pin, spec: spec), model: model, hub: hub)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(shared ? "\(title), shared by the owner" : title)
    }
}

/// A camera wall in a canvas, a saved view or among other nodes.
struct CameraWallNodeView: View {
    let node: SceneNode

    @Environment(\.entityModel) private var model

    var body: some View {
        if let model, let spec = CameraWallSpec(node) {
            Framed(spec: spec, model: model, hub: model.cameraHub)
        } else {
            CameraFrame(height: nil, ratio: CameraFrameShape.standard) {
                CameraNotice(title: CameraFailure.notConnected.title, message: "Not connected to a gateway.", warn: false)
            }
        }
    }

    private struct Framed: View {
        let spec: CameraWallSpec
        let model: AppModel
        @ObservedObject var hub: CameraHub
        @AppStorage(CameraWallPin.key("canvas")) private var pin = ""

        var body: some View {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    if let count = CameraWallHeading.count(spec: spec, hub: hub) {
                        HUDLabel(text: count, color: Theme.faint, size: 9)
                    }
                    Spacer(minLength: 0)
                    if let accessory = CameraWallHeading.accessory(spec: spec, hub: hub, pin: $pin) {
                        PanelAccessoryButton(accessory)
                    }
                }
                CameraWallMosaic(spec: spec, pinned: CameraWallPin.resolved(pin, spec: spec), model: model, hub: hub)
                    .clipShape(ChamferedRect(cut: 8))
                    .overlay(ChamferedRect(cut: 8).strokeBorder(Theme.line, lineWidth: 1))
            }
        }
    }
}

@MainActor
enum CameraWallHeading {
    /// "6 online", or "5 of 6 online"; nil before the list is read.
    static func count(spec: CameraWallSpec, hub: CameraHub) -> String? {
        let known = spec.shown(hub.cameras).compactMap { hub.cameras[$0.camera] }
        guard !known.isEmpty else { return nil }
        let online = known.filter(\.online).count
        return online == known.count ? "\(online) online" : "\(online) of \(known.count) online"
    }

    /// The menu that keeps one camera large or follows activity.
    static func accessory(spec: CameraWallSpec, hub: CameraHub, pin: Binding<String>) -> PanelAccessory? {
        let shown = spec.shown(hub.cameras)
        guard shown.count > 1 else { return nil }
        let pinned = CameraWallPin.resolved(pin.wrappedValue, spec: spec)
        let name = { (entry: CameraWallSpec.Entry) in entry.label ?? hub.cameras[entry.camera]?.name ?? "Camera" }
        let now = shown.first { $0.camera == pinned }
        var choices = [PanelAccessory.Choice(id: CameraWallPin.follow, label: "Follow activity", chosen: now == nil) {
            pin.wrappedValue = CameraWallPin.follow
        }]
        choices += shown.map { entry in
            PanelAccessory.Choice(id: entry.camera, label: "Keep \(name(entry)) large", chosen: entry.camera == pinned) {
                pin.wrappedValue = entry.camera
            }
        }
        return PanelAccessory(
            symbol: now == nil ? "pin" : "pin.fill",
            label: now.map { "Large picture: \(name($0))" } ?? "Large picture: follows activity",
            choices: choices)
    }
}

/// The pictures themselves, and the line about a console that does not
/// answer.
struct CameraWallMosaic: View {
    let spec: CameraWallSpec
    let pinned: String?
    let model: AppModel
    @ObservedObject var hub: CameraHub

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.homePageInView) private var pageInView
    @Environment(\.windowInView) private var windowInView
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var onScreen = false
    @State private var order = CameraWallOrder()

    /// How often the list is read while the wall is seen: the detections
    /// are in it, and the gateway answers from memory.
    private static let listEvery: TimeInterval = 5

    private var watching: Bool {
        CameraRefresh.fetches(
            onScreen: onScreen, pageInView: pageInView,
            appShowing: AppShowing.now(windowInView: windowInView, scenePhase: scenePhase),
            liveOpen: hub.live != nil, hasPicture: hub.listed)
    }

    private struct Watch: Equatable { var watching: Bool; var available: Bool }
    private struct Order: Equatable { var ids: [String]; var pinned: String? }

    var body: some View {
        let shown = spec.shown(hub.cameras)
        let entries = Dictionary(shown.map { ($0.camera, $0) }, uniquingKeysWith: { first, _ in first })
        // Before the first update the cameras stand in their own order.
        let ids = Set(order.ids) == Set(entries.keys) ? order.ids : shown.map(\.camera)
        VStack(alignment: .leading, spacing: 0) {
            if ids.isEmpty {
                empty
            } else {
                CameraMosaic {
                    ForEach(Array(ids.enumerated()), id: \.element) { place, id in
                        CameraPictureView(
                            spec: CameraNodeSpec(camera: id, label: entries[id]?.label, refresh: spec.refresh),
                            badge: place == 0, large: place == 0, model: model, hub: hub, shot: hub.shot(id))
                            // Moves as one: without it a picture that changed
                            // places was drawn at its old place's offset,
                            // outside its frame.
                            .geometryGroup()
                    }
                }
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: ids)
            }
            if let line = hub.console.line(clock: { CameraClock.text($0) }), hub.available {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill").font(.system(size: Theme.scaled(9)))
                        .accessibilityHidden(true)
                    Text(verbatim: line).font(Theme.body(11)).fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(Theme.warn)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .accessibilityElement(children: .contain)
        .onAppear {
            onScreen = true
            arrange(shown)
        }
        .onDisappear { onScreen = false }
        .onChange(of: hub.cameras) { arrange(spec.shown(hub.cameras)) }
        .onChange(of: Order(ids: shown.map(\.camera), pinned: pinned)) { arrange(shown) }
        .task(id: Watch(watching: watching, available: hub.available)) {
            guard watching else { return }
            while !Task.isCancelled {
                model.refreshCameraList(maxAge: Self.listEvery - 1)
                // A newer detection may have waited for the lead's time.
                arrange(spec.shown(hub.cameras))
                try? await Task.sleep(nanoseconds: UInt64(Self.listEvery * 1_000_000_000))
            }
        }
    }

    private func arrange(_ shown: [CameraWallSpec.Entry]) {
        var next = order
        next.update(cameras: shown.map(\.camera), known: hub.cameras, pinned: pinned, now: Date())
        if next != order { order = next }
    }

    private var empty: some View {
        ZStack {
            Theme.void.opacity(0.5)
            if hub.available, hub.listed {
                CameraNotice(title: "No cameras", message: "The gateway's camera system has none.", warn: false)
            } else if hub.available {
                CameraNotice(title: "Loading cameras", message: nil, warn: false)
            } else {
                let reason: CameraFailure = model.connection == .online ? .unsupported : .notConnected
                CameraNotice(title: reason.title, message: reason.message, warn: false)
            }
        }
        .aspectRatio(CameraFrameShape.standard, contentMode: .fit)
    }
}

/// Places the pictures where `CameraWallLayout` says, the lead first.
struct CameraMosaic: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width.map { $0.isFinite ? $0 : 480 } ?? 480
        return CGSize(width: width, height: CameraWallLayout.frames(count: subviews.count, width: width).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let frames = CameraWallLayout.frames(count: subviews.count, width: bounds.width).frames
        for (view, frame) in zip(subviews, frames) {
            view.place(
                at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                proposal: ProposedViewSize(frame.size))
        }
    }
}
