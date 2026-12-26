import AegisCore
import SwiftUI

/// The one drawing every slider of a home device uses: a thin line, bright
/// up to the value, with an upright handle on it and, where there is one,
/// a tick at a second reading (a thermostat's room temperature).
public struct ScaleLine: View {
    /// Where the handle is, 0 to 1.
    let fraction: Double
    /// Where the tick is, 0 to 1.
    var tick: Double?
    var tint: Color = Theme.accent
    /// A drag is under way: the handle glows and follows without easing.
    var lifted = false
    /// A smaller handle, for the bottom edge of a dense line.
    var compact = false

    public init(
        fraction: Double, tick: Double? = nil, tint: Color = Theme.accent, lifted: Bool = false,
        compact: Bool = false
    ) {
        self.fraction = fraction
        self.tick = tick
        self.tint = tint
        self.lifted = lifted
        self.compact = compact
    }

    public var body: some View {
        let handleWidth = Theme.scaled(compact ? 6 : 10)
        let handleHeight = Theme.scaled(compact ? 10 : 16)
        GeometryReader { geometry in
            let width = max(1, geometry.size.width)
            let at = width * CGFloat(Self.clamp(fraction))
            ZStack(alignment: .leading) {
                Rectangle()
                    .fill(Theme.line)
                    .frame(height: 2)
                Rectangle()
                    .fill(tint.opacity(0.55))
                    .frame(width: at, height: 2)
                if let tick {
                    Rectangle()
                        .fill(Theme.text.opacity(0.75))
                        .frame(width: 1.5, height: Theme.scaled(compact ? 7 : 10))
                        .offset(x: min(width - 1.5, max(0, width * CGFloat(Self.clamp(tick)) - 0.75)))
                }
                ChamferedRect(cut: compact ? 2 : 3)
                    .fill(tint)
                    .frame(width: handleWidth, height: handleHeight)
                    .shadow(color: tint.opacity(0.7), radius: lifted ? 9 : 4)
                    .offset(x: min(width - handleWidth, max(0, at - handleWidth / 2)))
            }
            .frame(maxHeight: .infinity)
            .animation(lifted ? nil : .easeOut(duration: 0.15), value: fraction)
        }
        .accessibilityHidden(true)
    }

    static func clamp(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(1, max(0, value))
    }
}

/// A `ScaleLine` that is dragged. The drag is relative (the handle moves by
/// as much of the line as the finger or pointer travels), so touching it
/// never jumps the value, and a drag up or down that starts here still
/// scrolls the page. The owner shows the value while it moves and sends
/// it once, on the drop.
public struct ScaleSlider: View {
    /// The value shown, 0 to 1 (the dragged one while a drag is under way).
    let fraction: Double
    var tick: Double?
    var tint: Color = Theme.accent
    var enabled = true
    /// The drag is at this fraction.
    let onDrag: (Double) -> Void
    /// Let go at this fraction.
    let onDrop: (Double) -> Void

    /// Where the drag started, 0 to 1.
    @State private var origin: Double?

    public init(
        fraction: Double, tick: Double? = nil, tint: Color = Theme.accent, enabled: Bool = true,
        onDrag: @escaping (Double) -> Void, onDrop: @escaping (Double) -> Void
    ) {
        self.fraction = fraction
        self.tick = tick
        self.tint = tint
        self.enabled = enabled
        self.onDrag = onDrag
        self.onDrop = onDrop
    }

    public var body: some View {
        GeometryReader { geometry in
            let width = max(1, geometry.size.width)
            ScaleLine(fraction: fraction, tick: tick, tint: tint, lifted: origin != nil)
                .contentShape(Rectangle())
                .modifier(SidewaysDrag(
                    enabled: enabled,
                    onDrag: { travel in
                        let start = origin ?? fraction
                        origin = start
                        onDrag(ScaleLine.clamp(start + Double(travel / width)))
                    },
                    onDrop: { travel in
                        let start = origin ?? fraction
                        origin = nil
                        onDrop(ScaleLine.clamp(start + Double(travel / width)))
                    }))
        }
        .frame(height: max(Theme.minTarget, Theme.scaled(22)))
    }
}
