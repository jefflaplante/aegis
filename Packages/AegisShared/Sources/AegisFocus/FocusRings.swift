import AegisDesign
import SwiftUI

// Drawn to the size they are given, the numerals and the check in them too.

/// A ring that empties clockwise from the top.
public struct FocusRing: View {
    let fraction: Double
    let color: Color
    let lineWidth: CGFloat

    public init(fraction: Double, color: Color, lineWidth: CGFloat = 2) {
        self.fraction = fraction
        self.color = color
        self.lineWidth = lineWidth
    }

    public var body: some View {
        ZStack {
            Circle().stroke(Palette.line, lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: min(1, max(0, fraction)))
                .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .butt))
                .rotationEffect(.degrees(-90))
        }
        .padding(lineWidth / 2)
        .accessibilityHidden(true)
    }
}

/// The ring closed around a check: time is up.
public struct FocusDoneRing: View {
    let color: Color
    let size: CGFloat

    public init(color: Color, size: CGFloat) {
        self.color = color
        self.size = size
    }

    public var body: some View {
        ZStack {
            FocusRing(fraction: 1, color: color, lineWidth: max(1.5, size / 24))
            Image(systemName: "checkmark")
                .font(.system(size: size * 0.4, weight: .semibold))
                .foregroundStyle(color)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// The ring with the whole minutes left in it, or a check.
public struct FocusMinutesRing: View {
    let timer: FocusTimer
    let now: Date
    let size: CGFloat

    public init(timer: FocusTimer, now: Date, size: CGFloat) {
        self.timer = timer
        self.now = now
        self.size = size
    }

    public var body: some View {
        if timer.isDone {
            FocusDoneRing(color: timer.tint, size: size)
        } else {
            let minutes = FocusText.wholeMinutes(timer.remaining(at: now))
            FocusRing(fraction: timer.fractionLeft(at: now), color: timer.tint, lineWidth: 2.2)
                .overlay {
                    Text("\(minutes)")
                        .font(.system(size: size * (minutes > 99 ? 0.3 : 0.4), weight: .semibold, design: .monospaced))
                        .foregroundStyle(timer.tint)
                        .fixedSize()
                }
                .frame(width: size, height: size)
        }
    }
}
