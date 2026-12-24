#if os(watchOS)
import AegisCore
import AegisDesign
import SwiftUI

/// The whole watch interface: the avatar, one line of status, and the
/// conversation's last exchange. The avatar is the control.
public struct WatchRootView: View {
    @StateObject private var model = WatchModel()
    @ObservedObject private var workout = WatchWorkout.shared
    @Environment(\.scenePhase) private var scenePhase

    public init() {}

    public var body: some View {
        ZStack {
            Palette.void.ignoresSafeArea()
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 6) {
                    // A Training session: the lift fills the screen; asking
                    // Aegis is a small button, and the cameras wait.
                    if workout.running {
                        WatchLiftingView(workout: workout)
                        if !model.standalone { talkButton }
                    } else if model.standalone {
                        // On its own the iPhone app has no assistant and
                        // no cameras: the watch waits for a session.
                        standaloneIdle
                    } else {
                        CoreView(phase: model.phase, level: model.level)
                            // Not drawn while the wrist is down or another app
                            // is in front; it goes on from where it stopped.
                            .environment(\.coreViewPaused, scenePhase != .active)
                            .frame(height: 118)
                            .contentShape(Circle())
                            .onTapGesture { model.tap() }
                            .accessibilityElement()
                            .accessibilityLabel(model.assistantName)
                            .accessibilityValue(model.statusLine)
                            .accessibilityAddTraits(.isButton)
                            .accessibilityAction { model.tap() }

                        Text(model.statusLine.uppercased())
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .tracking(1.2)
                            .foregroundStyle(statusColor)
                            .multilineTextAlignment(.center)
                    }
                    if let fault = (model.standalone ? nil : model.fault) ?? workout.fault {
                        Text(fault)
                            .font(.system(size: 13))
                            .foregroundStyle(Palette.crit)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !model.heard.isEmpty, !model.standalone {
                        Text(model.heard)
                            .font(.system(size: 13))
                            .foregroundStyle(Palette.dim)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                            .multilineTextAlignment(.trailing)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !model.reply.isEmpty, !model.standalone {
                        HStack(alignment: .top, spacing: 6) {
                            Rectangle().fill(Palette.accent.opacity(0.7)).frame(width: 2)
                            Text(model.reply)
                                .font(.system(size: 15))
                                .foregroundStyle(Palette.text)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if !model.cameras.isEmpty, !workout.running, !model.standalone {
                        cameraList
                    }
                }
                .padding(.horizontal, 6)
                .padding(.bottom, 12)
            }
        }
        .sheet(item: $model.openCamera) { camera in
            WatchCameraView(model: model, camera: camera)
        }
    }

    /// Standalone, between sessions.
    private var standaloneIdle: some View {
        // The core at rest, as in conduit mode, but nothing to tap: there is
        // no assistant to talk to.
        VStack(spacing: 8) {
            CoreView(phase: model.phase, level: model.level)
                .environment(\.coreViewPaused, scenePhase != .active)
                .frame(height: 96)
                .accessibilityHidden(true)
            Text("TRAINING")
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .tracking(1.2)
                .foregroundStyle(Palette.dim)
            Text("Start a session on your iPhone. It shows here while you lift.")
                .font(.system(size: 14))
                .foregroundStyle(Palette.text)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Asking Aegis during a Training session, without the avatar.
    private var talkButton: some View {
        Button { model.tap() } label: {
            HStack(spacing: 6) {
                Image(systemName: "mic.fill").font(.system(size: 12))
                Text(model.statusLine.uppercased())
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .tracking(1.2)
                    .lineLimit(1)
            }
            .foregroundStyle(statusColor)
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.bordered)
        .padding(.top, 6)
        .accessibilityLabel("Ask \(model.assistantName)")
        .accessibilityValue(model.statusLine)
    }

    private var cameraList: some View {
        VStack(spacing: 4) {
            Text("CAMERAS")
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .tracking(1.2)
                .foregroundStyle(Palette.faint)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 8)
            ForEach(model.cameras) { camera in
                Button {
                    model.open(camera)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: camera.online ? "video" : "video.slash")
                            .font(.system(size: 12))
                            .foregroundStyle(camera.online ? Palette.accent : Palette.faint)
                        Text(camera.name)
                            .font(.system(size: 14))
                            .foregroundStyle(camera.online ? Palette.text : Palette.dim)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                }
                .accessibilityLabel(camera.name)
                .accessibilityValue(camera.online ? "Online" : "Offline")
            }
        }
    }

    private var statusColor: Color {
        switch model.phase {
        case .offline: return Palette.faint
        case .idle: return Palette.dim
        default: return model.phase.tint
        }
    }
}
/// One camera's picture, fetched again every ten seconds while it is open.
/// The watch shows pictures only; the live view is on the iPhone and Mac.
struct WatchCameraView: View {
    @ObservedObject var model: WatchModel
    let camera: WatchCamera
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VStack(spacing: 6) {
            Group {
                if let data = model.snapshot, let image = UIImage(data: data) {
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .accessibilityLabel("Picture from \(camera.name)")
                } else if model.snapshotFault == nil {
                    ProgressView()
                        .frame(maxWidth: .infinity, minHeight: 80)
                }
            }
            .onTapGesture { model.refreshSnapshot() }
            Text(camera.name)
                .font(.system(size: 13))
                .foregroundStyle(Palette.text)
                .lineLimit(1)
            if let fault = model.snapshotFault {
                Text(fault)
                    .font(.system(size: 12))
                    .foregroundStyle(Palette.crit)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 4)
        // Only while the picture is on screen and the watch is awake.
        .task(id: scenePhase == .active) {
            guard scenePhase == .active else { return }
            while !Task.isCancelled {
                model.refreshSnapshot()
                try? await Task.sleep(nanoseconds: 10_000_000_000)
            }
        }
    }
}
#endif
