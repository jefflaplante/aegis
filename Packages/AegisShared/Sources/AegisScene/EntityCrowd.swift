import AegisCore
import SwiftUI

/// The entity nodes around a node, as its container knows them: how many
/// share it, in how many columns, and the height the container is held to.
/// `style: "auto"` picks from it and from the width the node is offered.
public struct EntityCrowd: Equatable {
    public var count = 1
    public var columns = 1
    public var height: CGFloat?

    /// What a container node gives its children. Nil for a node that is
    /// not a container.
    public init?(container node: SceneNode) {
        guard ["stack", "grid", "panel"].contains(node.type) else { return nil }
        count = max(1, node.children.filter { $0.type == EntityNodeSpec.nodeType }.count)
        if node.type == "grid" {
            columns = max(1, Int(node.number("columns") ?? 1))
        } else if node.type == "stack", node.string("axis") == "h" {
            columns = count
        }
        height = node.number("height").map { CGFloat($0) }
    }

    public init() {}
}

private struct EntityCrowdKey: EnvironmentKey {
    static let defaultValue = EntityCrowd()
}

extension EnvironmentValues {
    public var entityCrowd: EntityCrowd {
        get { self[EntityCrowdKey.self] }
        set { self[EntityCrowdKey.self] = newValue }
    }
}

/// A container tells the entity nodes in it how crowded it is.
public struct EntityCrowdModifier: ViewModifier {
    let node: SceneNode

    public init(node: SceneNode) {
        self.node = node
    }

    public func body(content: Content) -> some View {
        if let crowd = EntityCrowd(container: node) {
            content.environment(\.entityCrowd, crowd)
        } else {
            content
        }
    }
}
