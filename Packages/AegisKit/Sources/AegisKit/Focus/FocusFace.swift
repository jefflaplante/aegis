import AegisDesign
import AegisFocus
import AegisScene
import SwiftUI

/// The focus timer's face: the time and the button that starts and pauses
/// it, the tape, and under it what can be done. The same in the iPhone's
/// sheet, over the window on an iPad and a Mac, and under the menu bar item.
struct FocusFace: View {
    @ObservedObject var focus: FocusModel
    /// Closes what the face is shown in, where that has no way of its own.
    var close: (() -> Void)?

    /// The gear: the lengths and the sound, in place of the tape.
    @State private var editing: Bool

    init(focus: FocusModel, editing: Bool = false, close: (() -> Void)? = nil) {
        self.focus = focus
        self.close = close
        _editing = State(initialValue: editing)
    }

    #if os(macOS)
    static let timeSize: CGFloat = 50
    static let buttonSize: CGFloat = 44
    #else
    static let timeSize: CGFloat = 68
    static let buttonSize: CGFloat = 60
    #endif

    private var timer: FocusTimer { focus.timer }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if editing {
                FocusLengths(focus: focus)
            } else {
                VStack(spacing: 14) {
                    timeRow
                    FocusTapeView(timer: timer)
                    lastRow
                }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Rectangle().fill(Theme.accent).frame(width: 3, height: 12)
                .accessibilityHidden(true)
            Text("Focus timer")
                .font(Theme.heading(18))
                .foregroundStyle(Theme.text)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 4)
            quietButton("gearshape.fill", label: editing ? "Back to the timer" : "Timer lengths and sound", lit: editing) {
                editing.toggle()
            }
            if let close {
                quietButton("xmark", label: "Close", action: close)
                    .keyboardShortcut(.cancelAction)
            }
        }
    }

    private func quietButton(
        _ symbol: String, label: String, lit: Bool = false, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(lit ? Theme.accent : Theme.dim)
                .frame(width: max(28, Theme.minTarget), height: max(28, Theme.minTarget))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }

    // MARK: The time

    private var timeRow: some View {
        HStack(spacing: 12) {
            FocusTicking(endsAt: timer.endsAt) { now in
                let left = timer.remaining(at: now)
                Text(FocusText.clock(left))
                    .font(Theme.display(Self.timeSize).monospacedDigit())
                    .foregroundStyle(timer.isPaused ? Theme.warn : Theme.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .accessibilityLabel(timer.isDone ? "Time is up" : "\(timer.phase.name), \(Self.spoken(left)) left")
            }
            Spacer(minLength: 8)
            if timer.isDone {
                FocusDoneRing(color: timer.phase.tint, size: Self.buttonSize)
            } else {
                FocusPlayButton(running: timer.isRunning, tint: timer.tint, size: Self.buttonSize) { focus.toggle() }
            }
        }
        .frame(minHeight: Self.buttonSize)
    }

    static func spoken(_ seconds: TimeInterval) -> String {
        Duration.seconds(seconds.rounded(.up)).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .wide))
    }

    // MARK: What can be done

    @ViewBuilder
    private var lastRow: some View {
        if timer.isDone {
            FocusDoneButtons(focus: focus)
        } else if timer.isActive {
            // Beside each other, or, at a large text size, under each other.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    progress
                    Spacer(minLength: 4)
                    activeButtons
                }
                VStack(alignment: .leading, spacing: 10) {
                    progress
                    activeButtons
                }
            }
        } else {
            presets
        }
    }

    private var progress: some View {
        HStack(spacing: 10) {
            FocusPips(timer: timer)
            HUDLabel(text: timer.isPaused ? "Paused" : timer.phase.name, color: timer.tint)
                .fixedSize()
                .accessibilityHidden(true)
        }
    }

    private var activeButtons: some View {
        HStack(spacing: 8) {
            HUDButton(title: "Reset", tint: Theme.dim) { focus.reset() }
                .accessibilityHint("Back to the full \(timer.phase.name.lowercased())")
            HUDButton(title: "Skip", tint: Theme.dim) { focus.skip() }
                .accessibilityHint("On to the \(timer.next.name.lowercased()), without starting it")
        }
        .fixedSize()
    }

    private var presets: some View {
        HStack(spacing: 4) {
            ForEach(FocusPhase.allCases, id: \.self) { phase in
                FocusPreset(phase: phase, minutes: focus.settings[phase], selected: phase == timer.phase) {
                    focus.select(phase)
                }
            }
        }
    }
}

/// Start (filled) or pause (outlined).
private struct FocusPlayButton: View {
    let running: Bool
    let tint: Color
    let size: CGFloat
    let action: () -> Void

    @State private var pressed = false

    var body: some View {
        Image(systemName: running ? "pause.fill" : "play.fill")
            .font(.system(size: size * 0.36, weight: .semibold))
            // The triangle's middle is left of its frame's.
            .offset(x: running ? 0 : size * 0.03)
            .foregroundStyle(running ? tint : Theme.void)
            .frame(width: size, height: size)
            .background(Circle().fill(running ? tint.opacity(0.13) : tint))
            .overlay(Circle().strokeBorder(tint, lineWidth: 1.5))
            .shadow(color: tint.opacity(pressed ? 0.7 : 0.3), radius: pressed ? 14 : 8)
            .brightness(pressed ? 0.15 : 0)
            .scaleEffect(pressed ? 0.96 : 1)
            .animation(.pressGlow(pressed), value: pressed)
            .contentShape(Circle())
            .modifier(PressAction(pressed: $pressed, enabled: true, action: action))
            .help(running ? "Pause" : "Start")
            .accessibilityElement()
            .accessibilityLabel(running ? "Pause" : "Start")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { action() }
    }
}

/// One of the three phases to start with.
private struct FocusPreset: View {
    let phase: FocusPhase
    let minutes: Int
    let selected: Bool
    let action: () -> Void

    @State private var pressed = false

    var body: some View {
        HStack(spacing: 7) {
            Text(phase.shortName.uppercased()).fontWeight(.semibold)
            Text("\(minutes)")
        }
        .font(Theme.label(10))
        .tracking(1.4)
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .foregroundStyle(selected ? Theme.void : Theme.dim)
        .padding(.horizontal, 6)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: Theme.minTarget)
        .background(ChamferedRect(cut: 6).fill(selected ? phase.tint : phase.tint.opacity(pressed ? 0.45 : 0.04)))
        .overlay(ChamferedRect(cut: 6).strokeBorder(selected || pressed ? phase.tint : Theme.line, lineWidth: 1))
        .animation(.pressGlow(pressed), value: pressed)
        .modifier(PressAction(pressed: $pressed, enabled: true, action: action))
        .accessibilityElement()
        .accessibilityLabel("\(phase.name), \(minutes) minutes")
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { action() }
    }
}

/// The four sessions: completed ones lit, the one under way half lit.
private struct FocusPips: View {
    let timer: FocusTimer

    var body: some View {
        HStack(spacing: 4) {
            ForEach(1...FocusTimer.cycle, id: \.self) { number in
                Rectangle()
                    .fill(number <= timer.sessionsLit
                        ? Theme.accent : (number == timer.session ? Theme.accent.opacity(0.5) : Theme.line))
                    .frame(width: 16, height: 4)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("\(timer.phase.name), session \(max(1, timer.session)) of \(FocusTimer.cycle)")
    }
}

/// The answers to "time is up": go on, five minutes more, or put it away.
struct FocusDoneButtons: View {
    @ObservedObject var focus: FocusModel

    var body: some View {
        let next = focus.timer.next
        // On one line, or, at a large text size, two.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                go(next)
                Spacer(minLength: 0)
                others
            }
            VStack(alignment: .leading, spacing: 8) {
                go(next)
                others
            }
        }
    }

    private func go(_ next: FocusPhase) -> some View {
        HUDButton(title: FocusText.startTitle(next), tint: next.tint, prominent: true) { focus.startNext() }
            .fixedSize()
    }

    private var others: some View {
        HStack(spacing: 8) {
            HUDButton(title: "+5 min", tint: Theme.dim) { focus.extend() }
                .accessibilityLabel("Five more minutes")
            HUDButton(title: "Stop", tint: Theme.dim) { focus.stop() }
        }
        .fixedSize()
    }
}

/// Behind the gear: how long each phase is, and the sound at the end.
private struct FocusLengths: View {
    @ObservedObject var focus: FocusModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(FocusPhase.allCases, id: \.self) { phase in
                HStack(spacing: 10) {
                    Text(phase.name).font(Theme.body()).foregroundStyle(Theme.text)
                    Spacer(minLength: 8)
                    step("minus", phase, up: false)
                    Text("\(focus.settings[phase]) min")
                        .font(Theme.mono(13).monospacedDigit())
                        .foregroundStyle(phase.tint)
                        .frame(minWidth: Theme.scaled(62))
                    step("plus", phase, up: true)
                }
                .accessibilityElement()
                .accessibilityLabel(phase.name)
                .accessibilityValue("\(focus.settings[phase]) minutes")
                .accessibilityAdjustableAction { change(phase, up: $0 == .increment) }
            }
            HUDSwitch(title: "Sound when time is up", isOn: Binding(
                get: { focus.settings.sound },
                set: { on in
                    var settings = focus.settings
                    settings.sound = on
                    focus.update(settings)
                }))
                .padding(.top, 4)
            if focus.timer.isActive {
                Text("A new length counts from the next start.")
                    .font(Theme.body(11)).foregroundStyle(Theme.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func step(_ symbol: String, _ phase: FocusPhase, up: Bool) -> some View {
        HUDIconButton(symbol: symbol, label: "\(phase.name), \(up ? "longer" : "shorter")") { change(phase, up: up) }
    }

    private func change(_ phase: FocusPhase, up: Bool) {
        var settings = focus.settings
        settings[phase] = FocusSettings.stepped(settings[phase], up: up)
        focus.update(settings)
    }
}

// MARK: The tape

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
