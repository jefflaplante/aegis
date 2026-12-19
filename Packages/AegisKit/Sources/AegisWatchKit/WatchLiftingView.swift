#if os(watchOS)
import AegisCore
import AegisDesign
import SwiftUI
import WatchKit

/// A Training session on the iPhone, while its workout runs here: the
/// clock and heart rate, then the rest counting down or the set in hand.
struct WatchLiftingView: View {
    @ObservedObject var workout: WatchWorkout

    var body: some View {
        // Once a second, so the rest gives way to the next set when it ends.
        TimelineView(.periodic(from: .now, by: 1)) { context in
            VStack(spacing: 4) {
                topRow(now: context.date)
                if let status = workout.status {
                    if let ends = status.restEnds, ends > context.date, !status.isPaused {
                        rest(until: ends, status: status, now: context.date)
                    } else {
                        setInHand(status)
                    }
                    if status.exercise != nil {
                        logButton
                    }
                    progress(status)
                } else {
                    Text("Waiting for the iPhone")
                        .font(.system(size: 13))
                        .foregroundStyle(Palette.dim)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private func topRow(now: Date) -> some View {
        HStack(spacing: 6) {
            Image(systemName: workout.paused ? "pause.fill" : "figure.strengthtraining.traditional")
                .font(.system(size: 12))
                .foregroundStyle(workout.paused ? Palette.warn : Palette.ok)
            clock(now: now)
            Spacer(minLength: 4)
            Image(systemName: "heart.fill").font(.system(size: 12)).foregroundStyle(Palette.crit)
            Text(workout.heartRate.map { "\(Int($0))" } ?? "--")
                .font(.system(size: 17, weight: .semibold, design: .monospaced))
                .foregroundStyle(Palette.text)
                .monospacedDigit()
                .accessibilityLabel(workout.heartRate.map { "Heart rate \(Int($0))" } ?? "Heart rate not measured yet")
        }
    }

    @ViewBuilder
    private func clock(now: Date) -> some View {
        let style = Font.system(size: 17, weight: .semibold, design: .monospaced)
        if let status = workout.status {
            if let frozen = status.pausedElapsed {
                Text(Self.duration(frozen)).font(style).foregroundStyle(Palette.warn)
                    .accessibilityLabel("Paused at \(Self.duration(frozen))")
            } else {
                Text(timerInterval: status.clockStart...Date.distantFuture, countsDown: false)
                    .font(style).foregroundStyle(Palette.text).monospacedDigit()
            }
        } else {
            Text(workout.paused ? "PAUSED" : "LIFTING")
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .tracking(1.2)
                .foregroundStyle(Palette.dim)
        }
    }

    private func rest(until ends: Date, status: WorkoutStatus, now: Date) -> some View {
        VStack(spacing: 2) {
            Text("REST")
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .tracking(1.2)
                .foregroundStyle(Palette.dim)
            Text(timerInterval: now...ends, countsDown: true)
                .font(.system(size: 40, weight: .semibold, design: .rounded))
                .foregroundStyle(Palette.accent)
                .monospacedDigit()
                .multilineTextAlignment(.center)
            if let exercise = status.exercise {
                Text("Next: \(exercise), set \(status.set) of \(status.sets)")
                    .font(.system(size: 13))
                    .foregroundStyle(Palette.text)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                if let load = status.load {
                    Text(load).font(.system(size: 13, design: .monospaced)).foregroundStyle(Palette.dim)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func setInHand(_ status: WorkoutStatus) -> some View {
        if let exercise = status.exercise {
            VStack(alignment: .leading, spacing: 2) {
                Text(exercise)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Palette.text)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                HStack(alignment: .firstTextBaseline) {
                    Text("SET \(status.set) OF \(status.sets)")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .tracking(1)
                        .foregroundStyle(Palette.dim)
                    Spacer(minLength: 4)
                    if let load = status.load {
                        Text(load)
                            .font(.system(size: 17, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Palette.accent)
                    }
                }
                if let next = status.next {
                    Text("Then \(next)")
                        .font(.system(size: 12))
                        .foregroundStyle(Palette.faint)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        } else {
            Text("All sets done. Finish on the iPhone.")
                .font(.system(size: 14))
                .foregroundStyle(Palette.ok)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The same as the Action button: logs the set in hand as planned.
    /// A double tap of finger and thumb presses it too.
    private var logButton: some View {
        Button {
            WKInterfaceDevice.current().play(.click)
            workout.command(.logSet)
        } label: {
            Label("Log set", systemImage: "checkmark")
                .font(.system(size: 15, weight: .semibold))
                .frame(maxWidth: .infinity)
        }
        .tint(Palette.accent)
        .modifier(PrimaryGesture())
        .padding(.top, 2)
    }

    private func progress(_ status: WorkoutStatus) -> some View {
        VStack(spacing: 2) {
            ProgressView(value: Double(status.logged), total: Double(max(status.planned, 1)))
                .tint(Palette.accent)
            HStack {
                Text(status.routine).lineLimit(1)
                Spacer(minLength: 4)
                Text("\(status.logged)/\(status.planned) sets")
            }
            .font(.system(size: 10, design: .monospaced))
            .foregroundStyle(Palette.faint)
        }
        .accessibilityElement(children: .combine)
    }

    static func duration(_ seconds: TimeInterval) -> String {
        let total = Int(seconds)
        let hours = total / 3600, minutes = total / 60 % 60, secs = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, secs) : String(format: "%d:%02d", minutes, secs)
    }
}
/// Double tap (finger and thumb) presses the button, where watchOS has it.
private struct PrimaryGesture: ViewModifier {
    func body(content: Content) -> some View {
        if #available(watchOS 11.0, *) {
            content.handGestureShortcut(.primaryAction)
        } else {
            content
        }
    }
}
#endif
