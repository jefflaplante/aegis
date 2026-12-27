import AegisDesign
import Foundation
import SwiftUI

/// The timer in words and figures, the same on every surface.
public enum FocusText {
    /// "18:42": rounded up, so a run starts at its full length and shows
    /// 0:00 only once it is over.
    public static func clock(_ seconds: TimeInterval) -> String {
        let whole = Int(max(0, seconds - 0.0001).rounded(.up))
        return "\(whole / 60):" + String(format: "%02d", whole % 60)
    }

    /// Whole minutes left; the last one counts as one until it is over.
    public static func wholeMinutes(_ seconds: TimeInterval) -> Int {
        guard seconds > 0 else { return 0 }
        return max(1, Int(seconds / 60))
    }

    static func minutes(_ count: Int) -> String { count == 1 ? "1 minute" : "\(count) minutes" }

    /// "Focus timer, 18 minutes left": what VoiceOver says of the timer's
    /// button.
    public static func spoken(_ timer: FocusTimer, at now: Date) -> String {
        switch timer.state {
        case .ready: return "Focus timer"
        case .done: return "Focus timer, time is up"
        case .running, .paused:
            let left = "\(minutes(wholeMinutes(timer.remaining(at: now)))) left"
            return "Focus timer, " + (timer.phase.isBreak ? "\(timer.phase.name.lowercased()), " : "")
                + (timer.isPaused ? "paused, " : "") + left
        }
    }

    /// "Focus done", "Break over".
    public static func doneTitle(_ phase: FocusPhase) -> String {
        phase == .focus ? "Focus done" : "\(phase.name) over"
    }

    /// "25 minutes. 2 of 4 today."
    public static func doneLine(_ timer: FocusTimer) -> String {
        let length = "\(minutes(Int((timer.length / 60).rounded())))."
        guard timer.phase == .focus, timer.session > 0 else { return length }
        return "\(length) \(timer.session) of \(FocusTimer.cycle) today."
    }

    /// The button that goes on: "Start break".
    public static func startTitle(_ phase: FocusPhase) -> String { "Start \(phase.name.lowercased())" }
}

extension FocusPhase {
    /// The phase's colour: the accent for focus, green for a break.
    public var tint: Color { isBreak ? Palette.ok : Palette.accent }
}

extension FocusTimer {
    /// The phase's colour, amber while paused.
    public var tint: Color { isPaused ? Palette.warn : phase.tint }
}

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
