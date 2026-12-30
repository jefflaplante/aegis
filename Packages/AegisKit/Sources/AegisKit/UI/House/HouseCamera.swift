import AegisCore
import AegisHouse
import AegisScene
import SwiftUI

/// The cameras the gateway relays, as far as the drawing needs them.
struct HouseCameras: Equatable {
    struct Known: Equatable {
        var name: String
        var online: Bool
    }

    var known: [String: Known] = [:]
    /// The list was read, so a camera that is not in it is gone.
    var listed = false
    /// Cameras can be asked for now.
    var available = false

    @MainActor init(_ hub: CameraHub) {
        known = hub.cameras.mapValues { Known(name: $0.name, online: $0.online) }
        (listed, available) = (hub.listed, hub.available)
    }

    init(known: [String: Known] = [:], listed: Bool = true, available: Bool = true) {
        (self.known, self.listed, self.available) = (known, listed, available)
    }
}

/// Reads the camera list again while a house with a camera in it is on
/// screen: it says which are offline.
struct HouseCameraList: ViewModifier {
    let model: AppModel
    let on: Bool

    func body(content: Content) -> some View {
        content.task(id: on) {
            while on, !Task.isCancelled {
                model.refreshCameraList(maxAge: 25)
                try? await Task.sleep(nanoseconds: 30_000_000_000)
            }
        }
    }
}

/// One camera's live picture over the drawing of the house: its last still
/// at once, then the stream, without sound. The whole camera view, with the
/// recordings, comes out of it.
struct HouseCameraPanel: View {
    let name: String
    /// Known to be on.
    let online: Bool
    let camera: String
    let model: AppModel
    @ObservedObject var hub: CameraHub
    /// The app shows and nothing lies over the house.
    let running: Bool
    /// Only the picture, in the size it is given: it takes no taps.
    var bare = false
    /// Told the live picture's shape.
    var shape: (Double) -> Void = { _ in }
    let close: () -> Void

    @StateObject private var feed: CameraLiveFeed

    init(
        name: String, online: Bool, camera: String, model: AppModel, hub: CameraHub, running: Bool, bare: Bool = false,
        shape: @escaping (Double) -> Void = { _ in }, feed: CameraLiveFeed? = nil, close: @escaping () -> Void = {}
    ) {
        (self.name, self.online, self.bare, self.shape) = (name, online, bare, shape)
        (self.camera, self.model, self.hub, self.running, self.close) = (camera, model, hub, running, close)
        _feed = StateObject(wrappedValue: feed ?? CameraLiveFeed())
    }

    var body: some View {
        Framed(
            name: name, camera: camera, model: model, hub: hub, shot: hub.shot(camera), feed: feed, streams: streams, bare: bare, shape: shape, close: close)
            .task(id: streams) {
                guard streams else { return feed.stop() }
                await feed.start(model: model, camera: camera, high: false)
            }
            .onDisappear { feed.stop() }
    }

    private var streams: Bool { Self.streams(running: running, online: online, demo: model.demoActive, full: hub.live != nil) }

    /// The gateway relays only so many streams, so none for a camera that is
    /// known to be off, nor for a panel nobody sees.
    static func streams(running: Bool, online: Bool, demo: Bool, full: Bool) -> Bool {
        running && !demo && !full && online
    }

    private struct Framed: View {
        let name: String
        let camera: String
        let model: AppModel
        let hub: CameraHub
        @ObservedObject var shot: CameraShot
        @ObservedObject var feed: CameraLiveFeed
        let streams: Bool
        let bare: Bool
        let shape: (Double) -> Void
        let close: () -> Void
        @Environment(\.windowInView) private var windowInView
        @State private var place = UUID()

        private var spec: CameraNodeSpec { CameraNodeSpec(camera: camera, label: name) }
        private var liveShape: Double? {
            live && feed.shown.size.width > 0 && feed.shown.size.height > 0 ? feed.shown.size.width / feed.shown.size.height : nil
        }
        private var live: Bool { streams && feed.shown.picture }
        private var word: (text: String, color: Color)? {
            guard streams else { return nil }
            switch feed.phase {
            case .starting: return ("Starting live", Theme.warn)
            case .playing: return feed.shown.picture ? ("Live", Theme.ok) : ("Starting live", Theme.warn)
            case .stalled: return ("Waiting for the camera", Theme.warn)
            case .failed(let failure): return (failure.title, Theme.warn)
            }
        }

        var body: some View {
            CameraPictureView(spec: spec, large: true, cut: 8, model: model, hub: hub, shot: shot, named: place)
                // Under the live picture no still is fetched.
                .environment(\.windowInView, windowInView && !live)
                .overlay {
                    if streams {
                        // A start has a player of its own, so a view of its own.
                        CameraVideoSurface(live: feed.shown).id(feed.shown.id)
                            .background(.black)
                            .opacity(live ? 1 : 0)
                            .overlay(alignment: .bottomLeading) {
                                if live {
                                    Text(verbatim: name).font(Theme.body(14).weight(.bold)).foregroundStyle(.white)
                                        .shadow(radius: 3).padding(.horizontal, 12).padding(.bottom, 9)
                                }
                            }
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .overlay(alignment: .topLeading) {
                    if let word { CameraTag(text: word.text, color: word.color).padding(10).allowsHitTesting(false) }
                }
                .overlay {
                    if streams, !bare, case .failed(let failure) = feed.phase, failure.retries {
                        HUDButton(title: "Try again") { Task { await feed.start(model: model, camera: camera, high: false) } }
                            .background(ChamferedRect(cut: 8).fill(Theme.deep.opacity(0.9)))
                    }
                }
                .allowsHitTesting(!bare)
                // On a card the picture is small: its name keeps to a line.
                .lineLimit(bare ? 1 : nil).truncationMode(bare ? .middle : .tail).minimumScaleFactor(bare ? 0.7 : 1)
                .modifier(PictureShape(ratio: bare ? nil : max(0.5, liveShape ?? shot.shape ?? CameraFrameShape.standard)))
                .onChange(of: liveShape, initial: true) { _, now in if let now { shape(now) } }
                .clipShape(ChamferedRect(cut: 8))
                .overlay(ChamferedRect(cut: 8).strokeBorder(Theme.accent.opacity(0.7), lineWidth: 1))
                .overlay(alignment: .topTrailing) {
                    if !bare {
                        HStack(spacing: 6) {
                            HUDIconButton(symbol: "arrow.up.left.and.arrow.down.right", label: "Whole camera view of \(name)") {
                                model.openCamera(spec, from: place)
                            }
                            HUDIconButton(symbol: "xmark", label: "Close \(name)", action: close)
                        }
                        .background(ChamferedRect(cut: 6).fill(Theme.deep.opacity(0.8)))
                        .padding(8)
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("\(name) camera")
        }
    }
}

/// Its own shape, or the size it is given.
private struct PictureShape: ViewModifier {
    let ratio: Double?

    func body(content: Content) -> some View {
        if let ratio { content.aspectRatio(ratio, contentMode: .fit) } else { content }
    }
}

/// A camera's properties: it has no entity, so no card of controls.
struct HouseCameraCard: View {
    let device: HouseDevice
    let properties: AnyView
    let watch: () -> Void
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                HouseBadge(look: device.look, size: 34).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: device.name).font(Theme.heading(15)).foregroundStyle(Theme.text)
                    Text(verbatim: "Camera, \(device.status)").font(Theme.body(12)).foregroundStyle(Theme.dim)
                }
                .accessibilityElement(children: .combine)
                Spacer()
                HUDIconButton(symbol: "xmark", label: "Close", action: close)
            }
            HUDButton(title: "Show the live picture", prominent: true, action: watch)
            properties
        }
        .padding(16)
        .frame(maxWidth: 420)
        .background(ChamferedRect(cut: 12).fill(Theme.deep))
        .overlay(ChamferedRect(cut: 12).strokeBorder(Theme.line, lineWidth: 1))
        .padding(16)
    }
}
