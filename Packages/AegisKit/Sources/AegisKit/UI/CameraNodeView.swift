import AegisCore
import AegisScene
import SwiftUI

// The `camera` node: one camera's current picture, fetched from the gateway
// again every few seconds while it is on screen, and its live view on a
// tap (CameraLiveView.swift). Nothing is fetched for a tile that is
// scrolled away, on another home page, behind a backgrounded app, or in a
// Mac window nobody can see.

struct CameraNodeView: View {
    let node: SceneNode

    @Environment(\.entityModel) private var model

    var body: some View {
        if let spec = CameraNodeSpec(node) {
            if let model {
                CameraTile(spec: spec, height: node.number("height").map { CGFloat($0) }, model: model, hub: model.cameraHub)
            } else {
                CameraFrame(height: nil, ratio: CameraTile.defaultRatio) {
                    CameraNotice(title: CameraFailure.notConnected.title, message: "Not connected to a gateway.", warn: false)
                }
            }
        } else {
            CameraFrame(height: nil, ratio: CameraTile.defaultRatio) {
                CameraNotice(title: "Camera unavailable", message: "The gateway named no camera for this tile.", warn: true)
            }
        }
    }
}

private struct CameraTile: View {
    static let defaultRatio: CGFloat = 16.0 / 9.0

    let spec: CameraNodeSpec
    let height: CGFloat?
    let model: AppModel
    @ObservedObject var hub: CameraHub

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.displayScale) private var displayScale
    @Environment(\.homePageInView) private var pageInView
    @Environment(\.windowInView) private var windowInView
    @State private var image: CGImage?
    /// When the picture shown came from the gateway. The caption goes by
    /// this, so an old picture is never called live.
    @State private var fetchedAt: Date?
    /// Width over height of the camera's picture (what is drawn may have
    /// fewer pixels: it is decoded for the tile's size).
    @State private var shape: CGFloat?
    /// The tile's width in points.
    @State private var drawnWidth: CGFloat = 0
    @State private var failure: CameraFailure?
    @State private var onScreen = false

    /// The most pixels a side a camera's picture is decoded at.
    private static let maxSide = 1920

    /// What restarts the fetch loop when it changes.
    private struct Watch: Equatable {
        var camera: String
        var refresh: Double
        var fetching: Bool
        var available: Bool
    }

    private var appShowing: Bool {
        AppShowing.now(windowInView: windowInView, scenePhase: scenePhase)
    }

    /// The live view covers the window: no pictures are fetched behind it.
    /// Nor on a home page that is not the one in view; the loop starts
    /// again, with a fetch at once, when this turns true.
    private var fetching: Bool {
        CameraRefresh.fetches(
            onScreen: onScreen, pageInView: pageInView, appShowing: appShowing, liveOpen: hub.live != nil,
            hasPicture: image != nil)
    }
    private var info: CameraInfo? { hub.cameras[spec.camera] }
    private var name: String { spec.label ?? info?.name ?? "Camera" }
    private var ratio: CGFloat {
        guard image != nil, let shape, shape > 0 else { return Self.defaultRatio }
        return shape
    }

    /// What to say over the picture, if anything. A camera the list calls
    /// offline says so even while an older picture is still shown.
    private var problem: CameraFailure? {
        if let failure { return failure }
        if let info, !info.online { return .offline }
        return nil
    }

    var body: some View {
        Button {
            model.openCamera(spec)
        } label: {
            CameraFrame(height: height, ratio: ratio) {
                ZStack {
                    if let image {
                        Image(decorative: image, scale: 1)
                            .resizable()
                            .aspectRatio(contentMode: height == nil ? .fit : .fill)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .clipped()
                            // An old picture under a problem is dimmed.
                            .opacity(problem == nil ? 1 : 0.35)
                    }
                    if let problem {
                        CameraNotice(title: problem.title, message: image == nil ? problem.message : nil, warn: true)
                    } else if image == nil {
                        CameraNotice(title: "Loading picture", message: nil, warn: false)
                    }
                    caption
                }
            }
            .contentShape(Rectangle())
            .background(GeometryReader { proxy in
                Color.clear
                    .onAppear { drawnWidth = proxy.size.width }
                    .onChange(of: proxy.size.width) { _, width in drawnWidth = width }
            })
        }
        .buttonStyle(.plain)
        .disabled(problem.map { !$0.retries } ?? false)
        .accessibilityElement()
        .accessibilityLabel("\(name) camera")
        .accessibilityValue(problem?.title ?? pictureCaption(at: Date())?.spoken ?? "Loading")
        .accessibilityHint("Opens the live view")
        .accessibilityAddTraits(.isButton)
        .onAppear { onScreen = true }
        .onDisappear { onScreen = false }
        .task(id: Watch(camera: spec.camera, refresh: spec.refresh, fetching: fetching, available: hub.available)) {
            await run()
        }
    }

    private var caption: some View {
        VStack {
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                HUDLabel(text: name, color: Theme.text, size: 10)
                Spacer(minLength: 4)
                if problem == nil, image != nil {
                    // Looked at again every few seconds: a picture gets
                    // old by itself when the next one is late. Not on a
                    // tile nobody can see, which is drawn again when it
                    // comes back.
                    TimelineView(.periodic(from: .now, by: fetching ? 5 : 3600)) { context in
                        if let caption = pictureCaption(at: context.date) {
                            HUDLabel(text: caption.text, color: caption == .live ? Theme.accent : Theme.dim, size: 9)
                        }
                    }
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Theme.void.opacity(0.62))
        }
    }

    private func pictureCaption(at now: Date) -> CameraCaption? {
        guard image != nil else { return nil }
        return CameraCaption.showing(fetchedAt: fetchedAt, now: now, interval: spec.refresh)
    }

    /// Fetches the picture now and then again every `refresh` seconds,
    /// until the tile leaves the screen (the task is cancelled).
    private func run() async {
        guard fetching else { return }
        var failures = 0
        while !Task.isCancelled {
            let result = await model.cameraSnapshot(spec.camera)
            if Task.isCancelled { return }
            switch result {
            case .success(let data):
                let arrived = Date()
                // Decoded away from the main thread and no larger than the
                // tile shows: this runs every few seconds for every camera
                // on screen.
                let place = DisplayDecode.Place(
                    width: Double(drawnWidth), height: height.map { Double($0) }, cover: height != nil,
                    scale: Double(displayScale), cap: Self.maxSide)
                let decoded = await DisplayDecode.decode(data, for: place)
                if Task.isCancelled { return }
                if let decoded {
                    image = decoded.image
                    shape = decoded.shape
                    fetchedAt = arrived
                    failure = nil
                    failures = 0
                } else {
                    failure = .other("The camera's picture could not be read.")
                    failures += 1
                }
            case .failure(let reason):
                failure = reason
                failures += 1
                // Nothing to wait for: the loop starts again when the
                // gateway's camera support or the tile's place changes.
                if !reason.retries { return }
            }
            let wait = CameraRefresh.wait(interval: spec.refresh, failures: failures)
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
        }
    }
}

/// The picture's frame: a fixed height when the node has one, otherwise the
/// height the width and the picture's shape give.
struct CameraFrame<Content: View>: View {
    let height: CGFloat?
    let ratio: CGFloat
    @ViewBuilder var content: () -> Content

    var body: some View {
        let framed = ZStack {
            Theme.void.opacity(0.5)
            content()
        }
        .frame(maxWidth: .infinity)
        Group {
            if let height {
                framed.frame(height: height)
            } else {
                framed.aspectRatio(ratio, contentMode: .fit)
            }
        }
        .clipShape(ChamferedRect(cut: 8))
        .overlay(ChamferedRect(cut: 8).strokeBorder(Theme.line, lineWidth: 1))
    }
}

/// A heading and a sentence in the middle of a camera frame.
struct CameraNotice: View {
    let title: String
    let message: String?
    let warn: Bool

    var body: some View {
        VStack(spacing: 4) {
            HUDLabel(text: title, color: warn ? Theme.warn : Theme.faint, size: 9)
            if let message {
                Text(message)
                    .font(Theme.body(11))
                    .foregroundStyle(Theme.dim)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 18)
    }
}
