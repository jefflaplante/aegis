import AegisCore
import AegisScene
import SwiftUI

/// A camera's live view, over the whole window. Opened by a tap on a
/// camera tile; closed with Close, Escape or a tap beside the picture.
struct CameraLiveView: View {
    let model: AppModel
    let camera: LiveCamera

    @StateObject private var live = CameraLivePlayer()
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.windowInView) private var windowInView
    /// The last still picture, shown until the stream has its first frame
    /// (and instead of a stream in demo mode).
    @State private var poster: CGImage?

    private var demo: Bool { model.demoActive }

    var body: some View {
        ZStack {
            Theme.void.opacity(0.9).ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { model.closeCamera() }
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    // Name over state, so both stay whole on a phone
                    // beside two buttons.
                    VStack(alignment: .leading, spacing: 4) {
                        HUDLabel(text: camera.title, color: Theme.accent, size: 12)
                        statusLabel
                    }
                    Spacer(minLength: 8)
                    if !demo, live.hasAudio {
                        // Says what you hear now; a tap changes it.
                        HUDButton(title: live.muted ? "Muted" : "Sound on", tint: live.muted ? Theme.dim : Theme.accent) {
                            live.setMuted(!live.muted)
                        }
                        .fixedSize()
                        .accessibilityLabel(live.muted ? "Camera sound is off. Turn it on" : "Camera sound is on. Turn it off")
                    }
                    HUDButton(title: "Close", tint: Theme.dim) { model.closeCamera() }
                        .fixedSize()
                }
                picture
            }
            .padding(20)
            .frame(maxWidth: 1100)
            .background(
                Button("Close") { model.closeCamera() }
                    .keyboardShortcut(.cancelAction)
                    .opacity(0)
                    .frame(width: 0, height: 0)
                    .accessibilityHidden(true))
        }
        .transition(.opacity)
        .task(id: camera.id) { await loadPoster() }
        // The stream runs only while the app is in front. Behind another
        // app on a phone, or in a Mac window that is in the Dock or wholly
        // covered, it would keep the gateway relaying for nobody. It starts
        // again when the window is back in view.
        .task(id: StreamKey(camera: camera.id, showing: appShowing)) {
            guard appShowing, !demo else {
                live.stop()
                return
            }
            await live.start(model: model, camera: camera.id)
        }
        .onDisappear { live.stop() }
    }

    private struct StreamKey: Equatable {
        var camera: String
        var showing: Bool
    }

    private var appShowing: Bool {
        AppShowing.now(windowInView: windowInView, scenePhase: scenePhase)
    }

    @ViewBuilder
    private var statusLabel: some View {
        if demo {
            HUDLabel(text: "Demo picture", color: Theme.faint, size: 9)
        } else {
            switch live.phase {
            case .starting: HUDLabel(text: "Starting stream", color: Theme.faint, size: 9)
            case .playing: HUDLabel(text: "Live", color: Theme.ok, size: 9)
            case .stalled: HUDLabel(text: "Waiting for the camera", color: Theme.warn, size: 9)
            case .failed(let failure): HUDLabel(text: failure.title, color: Theme.warn, size: 9)
            }
        }
    }

    private var showsVideo: Bool {
        guard !demo else { return false }
        switch live.phase {
        case .playing, .stalled: return true
        default: return false
        }
    }

    private var ratio: CGFloat {
        if showsVideo { return live.ratio }
        if let poster, poster.height > 0 { return CGFloat(poster.width) / CGFloat(poster.height) }
        return live.ratio
    }

    private var picture: some View {
        CameraFrame(height: nil, ratio: ratio) {
            ZStack {
                if let poster, !showsVideo {
                    Image(decorative: poster, scale: 1)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .opacity(demo ? 1 : 0.45)
                }
                if !demo {
                    CameraVideoSurface(player: live.player)
                        .opacity(showsVideo ? 1 : 0)
                        .accessibilityLabel("\(camera.title), live")
                }
                overlay
            }
        }
        // A click on the picture is not a click beside it.
        .contentShape(Rectangle())
        .onTapGesture {}
    }

    @ViewBuilder
    private var overlay: some View {
        if !demo {
            switch live.phase {
            case .starting:
                VStack(spacing: 10) {
                    ProgressView().controlSize(.small).tint(Theme.accent)
                    CameraNotice(title: "Starting stream", message: "The gateway is connecting to the camera.", warn: false)
                }
            case .failed(let failure):
                VStack(spacing: 10) {
                    CameraNotice(title: failure.title, message: failure.message, warn: true)
                    if failure.retries {
                        HUDButton(title: "Try again") {
                            Task { await live.start(model: model, camera: camera.id) }
                        }
                    }
                }
            case .playing, .stalled:
                EmptyView()
            }
        }
    }

    /// One still picture to look at while the stream starts; in demo mode
    /// a new one every second, since there is no stream.
    private func loadPoster() async {
        repeat {
            if case .success(let data) = await model.cameraSnapshot(camera.id),
               // Decoded away from the main thread: a full camera frame
               // would hold up the interface while it is read.
               let image = await Task.detached(priority: .userInitiated, operation: {
                   ImagePrep.decode(data, maxSide: 1920)
               }).value {
                poster = image
            }
            guard demo else { return }
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        } while !Task.isCancelled
    }
}

/// Hosts the live view over the window while one is open. Watches the
/// camera hub only.
struct CameraLiveHost: View {
    let model: AppModel
    @ObservedObject var hub: CameraHub

    var body: some View {
        ZStack {
            if let camera = hub.live {
                CameraLiveView(model: model, camera: camera)
                    .id(camera.id)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: hub.live)
    }
}
