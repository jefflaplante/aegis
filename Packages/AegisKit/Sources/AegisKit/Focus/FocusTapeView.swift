import AegisDesign
import AegisFocus
import AegisScene
import SwiftUI

/// The tape under its needle (`FocusTape`). While the timer runs it glides;
/// otherwise nothing is drawn again. With Reduce Motion it moves once a
/// second.
struct FocusTapeView: View {
    let timer: FocusTimer

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.windowInView) private var windowInView
    #if !os(macOS)
    @Environment(\.scenePhase) private var scenePhase
    #endif
    /// The scale the tape is coming from, and when it set out.
    @State private var from: Double
    @State private var changed = Date.distantPast
    @State private var easing = false

    init(timer: FocusTimer) {
        self.timer = timer
        _from = State(initialValue: Self.scale(timer.isRunning))
    }

    private static func scale(_ running: Bool) -> Double { running ? 1 : 0 }

    /// The Mac's popover is in no scene, so there is no phase to go by; it is
    /// taken down when it closes.
    private var visible: Bool {
        #if os(macOS)
        windowInView
        #else
        windowInView && scenePhase != .background
        #endif
    }

    var body: some View {
        Group {
            if reduceMotion {
                FocusTicking(endsAt: visible ? timer.endsAt : nil) { now in
                    drawing(at: now, zoom: Self.scale(timer.isRunning))
                }
            } else {
                // At its quickest the tape moves 0.6 points a second, so
                // thirty frames are as smooth as sixty.
                TimelineView(.animation(minimumInterval: 1 / 30, paused: !visible || !(timer.isRunning || easing))) { context in
                    drawing(at: context.date, zoom: FocusTape.eased(
                        from: from, to: Self.scale(timer.isRunning), seconds: context.date.timeIntervalSince(changed)))
                }
            }
        }
        .frame(height: FocusTape.height)
        .frame(maxWidth: .infinity)
        .accessibilityHidden(true)
        .onChange(of: timer.isRunning) { was, _ in
            let now = Date()
            from = FocusTape.eased(from: from, to: Self.scale(was), seconds: now.timeIntervalSince(changed))
            changed = now
            easing = true
        }
        .task(id: changed) {
            guard easing else { return }
            try? await Task.sleep(for: .seconds(FocusTape.settling + 0.1))
            if !Task.isCancelled { easing = false }
        }
    }

    private func drawing(at now: Date, zoom: Double) -> some View {
        let tint = timer.tint, lit = timer.isActive, minutes = timer.remaining(at: now) / 60
        return ZStack {
            Canvas { context, size in
                let tape = FocusTape(minutes: minutes, width: size.width, zoom: zoom)
                for mark in tape.marks {
                    let left = lit && mark.minutes <= minutes
                    let top = mark.whole ? 0 : FocusTape.tall - FocusTape.short
                    var line = Path()
                    line.move(to: CGPoint(x: mark.x, y: top))
                    line.addLine(to: CGPoint(x: mark.x, y: FocusTape.tall))
                    let color = mark.whole ? (left ? tint : Theme.dim) : (left ? tint.opacity(0.55) : Theme.ghost)
                    context.stroke(line, with: .color(color), lineWidth: mark.whole ? 1.2 : 1)
                    if mark.whole {
                        // The tape keeps its height at every text size, and
                        // so do its numerals.
                        context.draw(
                            Text("\(Int(mark.minutes.rounded()))")
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .foregroundStyle(left ? tint : Theme.dim),
                            at: CGPoint(x: mark.x, y: 27))
                    }
                }
            }
            .mask(LinearGradient(
                stops: [
                    .init(color: .clear, location: 0), .init(color: .black, location: FocusTape.fade),
                    .init(color: .black, location: 1 - FocusTape.fade), .init(color: .clear, location: 1),
                ], startPoint: .leading, endPoint: .trailing))
            FocusNeedle()
                .fill(tint)
                .shadow(color: tint.opacity(0.8), radius: 4)
        }
    }
}

/// A small triangle and a line, at the middle.
private struct FocusNeedle: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX - 4, y: 0))
        path.addLine(to: CGPoint(x: rect.midX + 4, y: 0))
        path.addLine(to: CGPoint(x: rect.midX, y: 6))
        path.closeSubpath()
        path.addRect(CGRect(x: rect.midX - 0.75, y: 4, width: 1.5, height: 15))
        return path
    }
}
