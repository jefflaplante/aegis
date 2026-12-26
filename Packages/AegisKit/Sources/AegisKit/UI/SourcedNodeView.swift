import AegisCore
import AegisScene
import SwiftUI

// A `metric`, `gauge` or `spark` node bound to a home device through
// `source` (contract v1.3). AegisCore (EntitySourceResolver) writes the
// device's reading into the node and the node's own view draws it, so a
// bound node looks exactly like any other. Display only: nothing here sends
// a command. A node without a usable `source` never comes here
// (SceneNodeView).

struct SourcedNodeView: View {
    let node: SceneNode

    @Environment(\.entityModel) private var model

    var body: some View {
        if let model {
            LiveSourcedNode(node: node, hub: model.entityHub)
        } else {
            // Drawn outside the main window: no device state to read, so
            // the node's own value (or a dash), dimmed like a device row.
            SourcedDrawing(node: node, store: EntityStore())
        }
    }
}

/// Watches the entity store only, as device rows do, so a stream of device
/// changes redraws these nodes and the rows and nothing else.
private struct LiveSourcedNode: View {
    let node: SceneNode
    @ObservedObject var hub: EntityHub

    var body: some View {
        SourcedDrawing(node: node, store: hub.store)
    }
}

private struct SourcedDrawing: View {
    let node: SceneNode
    let store: EntityStore

    var body: some View {
        let shown = EntitySourceResolver.display(node, store: store)
        drawing(shown.node, value: shown.value)
            // The same dimming as an unavailable device row.
            .opacity(shown.value.isDimmed ? 0.45 : 1)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityValue(EntitySourceResolver.spoken(shown.value, type: node.type))
    }

    @ViewBuilder
    private func drawing(_ filled: SceneNode, value: SourcedValue) -> some View {
        switch node.type {
        case "gauge": GaugeView(node: filled, missing: value.number == nil)
        case "spark": SparkNodeView(node: filled)
        default: MetricView(node: filled)
        }
    }

    private var label: String {
        if let text = node.string("label"), !text.isEmpty { return text }
        switch node.type {
        case "gauge": return "Gauge"
        case "spark": return "Trend"
        default: return "Reading"
        }
    }
}
