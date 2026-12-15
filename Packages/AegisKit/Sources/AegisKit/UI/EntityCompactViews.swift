import AegisCore
import SwiftUI

// The short styles of an entity node: `dense` (one line a device), `tile`
// (a square for a wall display) and `pill` (a chip). They send the same
// commands as a full row (EntityFace, EntityControl), so the gateway's
// confirmations and codes, and the waits on locks, covers and alarms,
// apply unchanged. Kiosk mode does not touch them.

/// `dense`: symbol, name, state and one small control on a line about
/// 34 points high with a pointer, and a full touch target on a phone. A
/// light's or fan's line is itself the level slider.
struct EntityDenseRow: View {
    let face: EntityFace

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: face.symbol)
                .font(.system(size: Theme.scaled(13)))
                .foregroundStyle(face.tint)
                .frame(width: Theme.scaled(18))
                .accessibilityHidden(true)
            // The state goes first when the line is too short for both.
            ViewThatFits(in: .horizontal) {
                words(state: true)
                words(state: false)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityValue(face.spokenValue)
            .modifier(LevelAdjustable(face: face, active: face.level != nil))
            .modifier(SpokenLabel(face: face))
            control
        }
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, minHeight: max(Theme.minTarget, Theme.scaled(34)), alignment: .leading)
        .modifier(LevelRow(
            level: face.level?.value, enabled: face.live, tint: face.tint == Theme.dim ? Theme.accent : face.tint,
            compact: true, commit: face.commitLevel))
        .opacity(face.live ? 1 : 0.45)
        .animation(.easeOut(duration: 0.15), value: face.state)
        .accessibilityElement(children: .contain)
    }

    private func words(state: Bool) -> some View {
        HStack(spacing: 8) {
            Text(face.name)
                .font(Theme.body(12))
                .foregroundStyle(Theme.text)
                .lineLimit(1)
                .layoutPriority(1)
            if face.readOnlyByPolicy {
                Image(systemName: "lock.fill")
                    .font(.system(size: Theme.scaled(8)))
                    .foregroundStyle(Theme.faint)
                    .help("Read-only: the gateway does not take commands for this device")
            }
            Spacer(minLength: 4)
            if state, !stateWords.isEmpty {
                PendingBreath(active: face.pulsing) {
                    HUDLabel(text: stateWords, color: face.statusColor, size: 9)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
        }
    }

    /// The state beside the name. A thermostat's line shows its mode only:
    /// the target is in the stepper next to it.
    private var stateWords: String {
        if face.notice == nil, !face.runSending, face.kind == .thermostat, let state = face.state {
            return ThermostatControls.modeTitle(state.state)
        }
        return face.statusText
    }

    @ViewBuilder
    private var control: some View {
        if let state = face.state, let actions = face.actions {
            switch face.kind {
            case .toggle, .slider(_, toggle: true):
                EntitySwitch(isOn: state.isOn, label: face.name, enabled: face.live, compact: true, action: actions.toggle)
            case .buttons:
                if state.domain == "cover" {
                    CoverIconButtons(
                        buttons: EntityControl.buttons(for: state), name: face.name, enabled: face.guardedEnabled,
                        send: actions.send)
                } else {
                    EntitySwitch(isOn: state.isOn, label: face.name, enabled: face.live, compact: true, action: actions.toggle)
                }
            case .thermostat:
                ThermostatInlineStepper(
                    state: state, name: face.name, enabled: face.live && !(face.busy && state.tier != .direct),
                    step: actions.step)
            case .lock:
                EntityLockChip(face: face, state: face.reported ?? state, actions: actions, compact: true)
            case .run:
                let title = EntityControl.runVerb(domain: state.domain)
                EntityIconButton(
                    symbol: "play.fill",
                    label: EntityControl.actionLabel(verb: title, name: face.name, secondary: face.gatewayName),
                    enabled: face.live && EntityControl.canRun(face.reported ?? state, busy: face.busy)
                ) { actions.send(EntityControl.run) }
            case .alarm:
                alarmChips(face.reported ?? state, actions: actions)
            case .indicator:
                Circle()
                    .fill(state.isOn ? face.tint : Theme.ghost)
                    .frame(width: 8, height: 8)
                    .shadow(color: face.tint.opacity(state.isOn ? 0.8 : 0), radius: 4)
                    .padding(.horizontal, 4)
                    .accessibilityHidden(true)
            case .slider, .value, .unavailable:
                EmptyView()
            }
        }
    }

    /// HOME and AWAY while disarmed, DISARM otherwise: from what the
    /// panel last reported. Night is on the full row and the card.
    @ViewBuilder
    private func alarmChips(_ state: EntityState, actions: EntityActions) -> some View {
        if let controls = EntityControl.alarmControls(state) {
            HStack(spacing: 4) {
                ForEach(controls.buttons.filter { Self.denseAlarmTitles[$0.title] != nil }) { button in
                    EntityChip(
                        title: Self.denseAlarmTitles[button.title] ?? button.title,
                        accessibility: "\(button.title) \(face.name)",
                        tint: button.command.action == "disarm" ? Theme.warn : Theme.accent,
                        enabled: face.guardedEnabled && controls.enabled, compact: true
                    ) { actions.send(button.command) }
                }
            }
        }
    }

    private static let denseAlarmTitles = ["Arm home": "Home", "Arm away": "Away", "Disarm": "Disarm"]
}

/// What a tile and a pill share: a tap does the device's primary action,
/// holding opens the card of full controls, and VoiceOver gets both.
private struct TapAndHold: ViewModifier {
    let face: EntityFace
    /// Whether holding opens the card.
    let holds: Bool
    @Binding var pressed: Bool

    private var enabled: Bool { face.live && (face.tap != .none || holds) }

    func body(content: Content) -> some View {
        content
            .modifier(TapOrHold(
                enabled: enabled, onTap: face.performTap, onHold: holds ? { face.actions?.detail() } : nil,
                pressed: $pressed))
            .accessibilityElement(children: .ignore)
            .accessibilityValue(face.spokenValue)
            .accessibilityAddTraits(face.tap == .none ? [] : .isButton)
            .accessibilityAction { if face.live { face.performTap() } }
            .modifier(LevelAdjustable(face: face, active: face.level != nil))
            .modifier(DetailAction(face: face, active: holds && face.live))
            .modifier(SpokenLabel(face: face))
    }
}

/// What VoiceOver reads for a device in a compact style. "Ran 5 min ago"
/// is part of it, and the style is drawn again only when the device
/// changes, so a face that says when it last ran is read on a timer.
private struct SpokenLabel: ViewModifier {
    let face: EntityFace

    func body(content: Content) -> some View {
        // One shape for both cases, so a device that gains a last run is
        // not built again (a press under way, VoiceOver's place on it).
        Ticking(every: face.showsLastRun ? 30 : nil) { now in
            content.accessibilityLabel(face.spoken(now: now))
        }
    }
}

/// "Show controls" in VoiceOver's actions, for what holding does.
private struct DetailAction: ViewModifier {
    let face: EntityFace
    let active: Bool

    func body(content: Content) -> some View {
        if active {
            content.accessibilityAction(named: "Show controls") { face.actions?.detail() }
        } else {
            content
        }
    }
}

/// `tile`: a square-ish button about 72 points high for a wall display.
/// Symbol top left, state top right, name at the bottom; lit with the
/// accent when the device is on, and a level bar along the bottom for one
/// that dims.
struct EntityTile: View {
    let face: EntityFace

    @State private var pressed = false
    @State private var hovering = false

    var body: some View {
        let tint = face.tint
        let lit = face.lit || face.alert
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: face.symbol)
                    .font(.system(size: Theme.scaled(17)))
                    .foregroundStyle(tint)
                    .shadow(color: tint.opacity(lit && face.live ? 0.55 : 0), radius: 5)
                Spacer(minLength: 4)
                if !face.shortValue.isEmpty {
                    HUDLabel(text: face.shortValue, color: lit ? tint : Theme.dim, size: 9)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .modifier(PendingPulse(active: face.pulsing))
                }
            }
            Spacer(minLength: 0)
            if let notice = face.notice {
                Text(notice.text)
                    .font(Theme.body(10))
                    .foregroundStyle(face.statusColor)
                    .lineLimit(2)
            } else {
                Text(face.name)
                    .font(Theme.body(12))
                    .foregroundStyle(Theme.text)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
        }
        .padding(.horizontal, 9)
        .padding(.top, 8)
        .padding(.bottom, face.level == nil ? 8 : 10)
        .frame(maxWidth: .infinity, minHeight: Theme.scaled(72), maxHeight: Theme.scaled(72), alignment: .topLeading)
        .background(ChamferedRect(cut: 8).fill(lit ? tint.opacity(pressed ? 0.3 : 0.13) : Theme.deep.opacity(pressed ? 1 : 0.55)))
        .overlay(alignment: .bottomLeading) { levelBar(tint) }
        .clipShape(ChamferedRect(cut: 8))
        .overlay(ChamferedRect(cut: 8).strokeBorder(
            lit ? tint.opacity(0.85) : (hovering ? Theme.dim : Theme.line), lineWidth: lit ? 1.5 : 1))
        .shadow(color: tint.opacity(pressed && face.live ? 0.6 : 0), radius: 12)
        .scaleEffect(pressed ? 0.97 : 1)
        .opacity(face.live ? 1 : 0.45)
        .animation(.pressGlow(pressed), value: pressed)
        .animation(.easeOut(duration: 0.15), value: face.state)
        .onHover { hovering = face.live && $0 }
        .modifier(TapAndHold(face: face, holds: face.state != nil, pressed: $pressed))
    }

    /// A 3 point bar along the bottom, as long as the level.
    @ViewBuilder
    private func levelBar(_ tint: Color) -> some View {
        if let level = face.level {
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Rectangle().fill(Theme.line)
                    Rectangle()
                        .fill(tint == Theme.dim ? Theme.accent : tint)
                        .frame(width: geometry.size.width * CGFloat(level.value / 100))
                }
            }
            .frame(height: 3)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

/// `pill`: a 28 point chip of symbol, short label and value.
struct EntityPill: View {
    let face: EntityFace

    @State private var pressed = false
    @State private var hovering = false

    var body: some View {
        let tint = face.tint
        let lit = face.lit || face.alert
        // Too narrow for all of it: the name is cut short first, then left
        // out, so the value is never the part that is lost.
        ViewThatFits(in: .horizontal) {
            words(name: .full)
            words(name: .short)
            words(name: .none)
        }
        .padding(.horizontal, 9)
        .frame(height: Theme.scaled(28))
        .background(ChamferedRect(cut: 5).fill(lit ? tint.opacity(pressed ? 0.35 : 0.14) : Theme.deep.opacity(pressed ? 1 : 0.55)))
        .overlay(ChamferedRect(cut: 5).strokeBorder(
            lit ? tint.opacity(0.8) : (hovering ? Theme.dim : Theme.line), lineWidth: 1))
        .scaleEffect(pressed ? 0.96 : 1)
        .opacity(face.live ? 1 : 0.45)
        .animation(.pressGlow(pressed), value: pressed)
        .animation(.easeOut(duration: 0.15), value: face.state)
        .onHover { hovering = face.live && $0 }
        .help(face.notice?.text ?? face.statusText)
        .modifier(TapAndHold(face: face, holds: face.hasDetail, pressed: $pressed))
    }

    private enum NameRoom { case full, short, none }

    private func words(name: NameRoom) -> some View {
        let lit = face.lit || face.alert
        return HStack(spacing: 5) {
            Image(systemName: face.symbol)
                .font(.system(size: Theme.scaled(11)))
                .foregroundStyle(face.tint)
            if name != .none {
                Text(face.name)
                    .font(Theme.body(11))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                    .frame(width: name == .short ? Theme.scaled(30) : nil, alignment: .leading)
            }
            if !face.shortValue.isEmpty {
                PendingBreath(active: face.pulsing) {
                    Text(face.notice == nil ? face.shortValue : "!")
                        .font(Theme.mono(10))
                        .monospacedDigit()
                        .foregroundStyle(face.notice == nil ? (lit ? face.tint : Theme.dim) : Theme.warn)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
        }
    }
}

/// Lays chips out left to right and starts a new line when one does not
/// fit: a row of pills in a `stack` with `axis: "h"`.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        let rows = arrange(subviews, in: width)
        let widest = rows.map(\.width).max() ?? 0
        let height = rows.reduce(0) { $0 + $1.height } + spacing * CGFloat(max(0, rows.count - 1))
        return CGSize(width: widest, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(subviews, in: bounds.width) {
            var x = bounds.minX
            for index in row.items {
                let size = subviews[index].sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
                subviews[index].place(
                    at: CGPoint(x: x, y: y + (row.height - size.height) / 2), anchor: .topLeading,
                    proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var items: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func arrange(_ subviews: Subviews, in width: CGFloat) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(ProposedViewSize(width: width, height: nil))
            let needed = row.items.isEmpty ? size.width : row.width + spacing + size.width
            if !row.items.isEmpty, needed > width {
                rows.append(row)
                row = Row()
            }
            row.width = row.items.isEmpty ? size.width : row.width + spacing + size.width
            row.height = max(row.height, size.height)
            row.items.append(index)
        }
        if !row.items.isEmpty { rows.append(row) }
        return rows
    }
}
