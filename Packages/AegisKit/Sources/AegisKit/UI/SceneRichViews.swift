import AegisDesign
import AegisCore
import SwiftUI

// What `surface.rich.v1` adds to a scene's own nodes (AegisCore/RichScene.swift):
// the chip and the text inside a ring gauge. A row's thumbnail, lead and
// value are in ListRichViews.swift; a chart's dots and highlight in
// SceneCharts.swift.

/// A `text` node of style `chip`: a small boxed label, outlined in the
/// node's tone. Without a tone it is quiet.
struct ChipTextView: View {
    let node: SceneNode

    @Environment(\.chipMayShrink) private var mayShrink
    @Environment(\.chipFrame) private var report

    var body: some View {
        let value = node.string("value") ?? ""
        let tint = node.tone == nil ? Theme.dim : Theme.color(node.tone)
        Text(value.capitals)
            .font(Theme.label(9))
            .tracking(1.2)
            .lineLimit(1)
            .minimumScaleFactor(mayShrink ? 0.6 : 1)
            .foregroundStyle(tint)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(tint.opacity(node.tone == nil ? 0.6 : 0.85), lineWidth: 1))
            .fixedSize(horizontal: !mayShrink, vertical: true)
            .background {
                if let report {
                    GeometryReader { place in
                        let _ = report(value, place.frame(in: .global))
                        Color.clear
                    }
                }
            }
            .accessibilityLabel(value)
    }
}

private struct ChipMayShrinkKey: EnvironmentKey {
    static let defaultValue = false
}

private struct ChipFrameKey: EnvironmentKey {
    static let defaultValue: (@MainActor (String, CGRect) -> Void)? = nil
}

extension EnvironmentValues {
    /// Set in a row of chips, whose layout gives each one its own width: a
    /// chip is then smaller only when it alone is wider than the row.
    var chipMayShrink: Bool {
        get { self[ChipMayShrinkKey.self] }
        set { self[ChipMayShrinkKey.self] = newValue }
    }

    /// Told where each chip is laid out. For tests; nil in the app.
    var chipFrame: (@MainActor (String, CGRect) -> Void)? {
        get { self[ChipFrameKey.self] }
        set { self[ChipFrameKey.self] = newValue }
    }
}

/// The words inside a ring gauge: the value large, its label small under
/// it, both kept within the ring.
struct GaugeCenterText: View {
    let center: GaugeCenter
    let tint: Color

    var body: some View {
        VStack(spacing: 1) {
            Text(verbatim: center.value)
                .font(Theme.display(26))
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            if let label = center.label {
                Text(label.capitals)
                    .font(Theme.label(8))
                    .tracking(0.8)
                    .foregroundStyle(Theme.dim)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        }
        // Inside the stroke, with air on both sides.
        .frame(maxWidth: Theme.scaled(80))
    }
}
