import AegisCore
import SwiftUI

/// Nodes the app draws and this renderer does not: what needs a connection
/// of the app's own (a home device, a camera). The app says once, before
/// the first scene is on screen, what draws each kind.
@MainActor
public enum SceneNodeDrawing {
    public enum Kind: Hashable, Sendable {
        /// An `entity` node: one home device.
        case entity
        /// A `camera` node.
        case camera
        /// A `camera_wall` node.
        case cameraWall
        /// A `camera_timeline` node.
        case cameraTimeline
        /// A `house` node.
        case house
        /// A `metric`, `gauge` or `spark` with a usable `source`: its value
        /// is a home device's.
        case sourced
    }

    private static var drawings: [Kind: (SceneNode) -> AnyView] = [:]

    public static func register<Drawn: View>(_ kind: Kind, @ViewBuilder _ draw: @escaping (SceneNode) -> Drawn) {
        drawings[kind] = { AnyView(draw($0)) }
    }

    static func view(_ kind: Kind, _ node: SceneNode) -> AnyView? { drawings[kind]?(node) }
}

/// A node drawn by what the app registered for its kind, or `otherwise`.
struct RegisteredNodeView<Otherwise: View>: View {
    let kind: SceneNodeDrawing.Kind
    let node: SceneNode
    @ViewBuilder let otherwise: () -> Otherwise

    var body: some View {
        if let drawn = SceneNodeDrawing.view(kind, node) { drawn } else { otherwise() }
    }
}
