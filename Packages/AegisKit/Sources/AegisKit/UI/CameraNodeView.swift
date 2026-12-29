import AegisCore
import AegisScene
import SwiftUI

// The `camera` node: one camera's current picture, fetched from the gateway
// again every few seconds while it is on screen (CameraPictureView.swift),
// and its live view on a tap (CameraLiveView.swift).

struct CameraNodeView: View {
    let node: SceneNode

    @Environment(\.entityModel) private var model

    var body: some View {
        if let spec = CameraNodeSpec(node) {
            if let model {
                CameraTile(spec: spec, height: node.number("height").map { CGFloat($0) }, model: model, hub: model.cameraHub)
            } else {
                CameraFrame(height: nil, ratio: CameraFrameShape.standard) {
                    CameraNotice(title: CameraFailure.notConnected.title, message: "Not connected to a gateway.", warn: false)
                }
            }
        } else {
            CameraFrame(height: nil, ratio: CameraFrameShape.standard) {
                CameraNotice(title: "Camera unavailable", message: "The gateway named no camera for this tile.", warn: true)
            }
        }
    }
}

/// The `camera` node's frame around the picture (CameraPictureView).
private struct CameraTile: View {
    let spec: CameraNodeSpec
    let height: CGFloat?
    let model: AppModel
    @ObservedObject var hub: CameraHub

    var body: some View { Framed(spec: spec, height: height, model: model, hub: hub, shot: hub.shot(spec.camera)) }

    /// Watches the picture for its shape: without a fixed height the frame
    /// has the picture's.
    private struct Framed: View {
        let spec: CameraNodeSpec
        let height: CGFloat?
        let model: AppModel
        let hub: CameraHub
        @ObservedObject var shot: CameraShot

        var body: some View {
            let shape = shot.shape ?? 0
            CameraFrame(height: height, ratio: shape > 0 ? shape : CameraFrameShape.standard) {
                CameraPictureView(spec: spec, large: true, cut: 8, model: model, hub: hub, shot: shot)
            }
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
