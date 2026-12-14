import AegisCore
import SwiftUI

// The `entity` node: one home device as a row of symbol, name, state and
// control. What it shows and what a tap sends are decided in AegisCore
// (EntityControl); the gateway decides whether a command is carried out.
// Kiosk mode does not touch these controls: a wall display is where they
// are most useful.

private struct EntityModelKey: EnvironmentKey {
    static let defaultValue: AppModel? = nil
}

extension EnvironmentValues {
    /// The model entity rows send their commands through. Without it (a
    /// scene drawn outside the main window) a row shows as unavailable.
    var entityModel: AppModel? {
        get { self[EntityModelKey.self] }
        set { self[EntityModelKey.self] = newValue }
    }
}

/// The entity nodes around a node, as its container knows them: how many
/// share it, in how many columns, and the height the container is held to.
/// `style: "auto"` picks from it and from the width the node is offered.
struct EntityCrowd: Equatable {
    var count = 1
    var columns = 1
    var height: CGFloat?

    /// What a container node gives its children. Nil for a node that is
    /// not a container.
    init?(container node: SceneNode) {
        guard ["stack", "grid", "panel"].contains(node.type) else { return nil }
        count = max(1, node.children.filter { $0.type == EntityNodeSpec.nodeType }.count)
        if node.type == "grid" {
            columns = max(1, Int(node.number("columns") ?? 1))
        } else if node.type == "stack", node.string("axis") == "h" {
            columns = count
        }
        height = node.number("height").map { CGFloat($0) }
    }

    init() {}
}

private struct EntityCrowdKey: EnvironmentKey {
    static let defaultValue = EntityCrowd()
}

extension EnvironmentValues {
    var entityCrowd: EntityCrowd {
        get { self[EntityCrowdKey.self] }
        set { self[EntityCrowdKey.self] = newValue }
    }
}

/// A container tells the entity nodes in it how crowded it is.
struct EntityCrowdModifier: ViewModifier {
    let node: SceneNode

    func body(content: Content) -> some View {
        if let crowd = EntityCrowd(container: node) {
            content.environment(\.entityCrowd, crowd)
        } else {
            content
        }
    }
}

struct EntityNodeView: View {
    let node: SceneNode

    @Environment(\.entityModel) private var model

    var body: some View {
        if let spec = EntityNodeSpec(node) {
            if let model {
                LiveEntity(spec: spec, tone: node.tone, model: model, hub: model.entityHub)
            } else {
                EntityStyled(face: .idle(spec, tone: node.tone))
            }
        } else {
            EntityPlaceholder()
        }
    }
}

/// Watches the entity store only, so a reply streaming in does not redraw
/// every device on screen. Any device changing runs this body for every
/// device shown, which only works out the face again; the drawing under
/// it is skipped unless its own face changed.
struct LiveEntity: View {
    let spec: EntityNodeSpec
    let tone: Tone?
    let model: AppModel
    @ObservedObject var hub: EntityHub
    /// Drawn as the card of full controls instead of in the node's style.
    var card = false

    var body: some View {
        if card { EntityDetailCard(face: face) { model.closeEntityDetail() } } else { EntityStyled(face: face).equatable() }
    }

    private var face: EntityFace {
        let id = spec.entity
        // A thermostat target being set shows before it is sent.
        let shown = hub.store.shown(id).map { hub.drafts.applied(to: $0) }
        return EntityFace(
            spec: spec, tone: tone, state: shown, reported: hub.store.states[id],
            pending: hub.store.isPending(id), busy: hub.queue.isBusy(id), notice: hub.notices[id],
            awaitingAnswer: hub.queue.isAwaitingAnswer(id),
            actions: EntityActions(model: model, spec: spec))
    }
}

/// One device in the style its node asks for. `auto` is settled here from
/// the room the node gets (EntityStyle.resolved): the container's crowd
/// and the width offered, measured by a probe that takes no height, so the
/// answer does not depend on the style it leads to.
///
/// Equal while its face is (the crowd and the measured width reach it by
/// themselves), so with `.equatable()` a device is drawn again only when
/// something about it changed.
struct EntityStyled: View, Equatable {
    let face: EntityFace

    static func == (lhs: EntityStyled, rhs: EntityStyled) -> Bool { lhs.face == rhs.face }

    @Environment(\.entityCrowd) private var crowd
    @State private var width: CGFloat?

    var body: some View {
        if face.spec.style == .auto {
            VStack(alignment: .leading, spacing: 0) {
                Color.clear
                    .frame(maxWidth: .infinity)
                    .frame(height: 0)
                    .background(GeometryReader { geometry in
                        Color.clear
                            .onAppear { width = geometry.size.width }
                            .onChange(of: geometry.size.width) { _, new in width = new }
                    })
                    .accessibilityHidden(true)
                styled(face.spec.style.resolved(in: EntitySpace(
                    width: width.map { Double($0) }, height: crowd.height.map { Double($0) },
                    count: crowd.count, columns: crowd.columns, touch: Theme.minTarget > 30,
                    scale: Double(Theme.scaled(1)))))
            }
        } else {
            styled(face.spec.style)
        }
    }

    @ViewBuilder
    private func styled(_ style: EntityStyle) -> some View {
        switch style {
        case .dense: EntityDenseRow(face: face)
        case .tile: EntityTile(face: face)
        case .pill: EntityPill(face: face)
        case .rows, .auto: EntityRow(face: face)
        }
    }
}

/// A node whose `entity` is missing or not a valid id: a quiet line that
/// takes no input, so the rest of the scene is unaffected.
private struct EntityPlaceholder: View {
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "questionmark.square.dashed")
                .font(.system(size: Theme.scaled(14)))
                .foregroundStyle(Theme.faint)
            HUDLabel(text: "no such device", color: Theme.faint, size: 9)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Device not available")
    }
}

/// The `rows` style: symbol, name, state and the device's controls. With
/// the default control set a light's or fan's row is its own level slider,
/// a thermostat has a drag scale and a cover its up, stop and down; the
/// classic set draws the bar, the stepper and the word chips instead.
struct EntityRow: View {
    let face: EntityFace

    /// The thermostat's modes are open under the row (default controls).
    @State private var choosingMode = false

    private var spec: EntityNodeSpec { face.spec }
    private var state: EntityState? { face.state }
    private var reported: EntityState? { face.reported }
    private var actions: EntityActions? { face.actions }
    private var name: String { face.name }
    private var live: Bool { face.live }
    private var kind: EntityControlKind { face.kind }
    private var tint: Color { face.tint }
    private var classic: Bool { spec.control == .classic }

    /// The row itself is the slider: default controls and a device with a level.
    private var rowLevel: Double? { classic ? nil : face.level?.value }

    /// The scale a thermostat is dragged on, when it has one and the
    /// controls are the default set.
    private var scale: ThermostatScale? {
        guard !classic, kind == .thermostat, let state else { return nil }
        return EntityControl.thermostatScale(state)
    }

    /// A confirm-tier thermostat waits for its open command or card
    /// before taking another.
    private var thermostatEnabled: Bool { live && !(face.busy && state?.tier != .direct) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: face.symbol)
                    .font(.system(size: Theme.scaled(15)))
                    .foregroundStyle(tint)
                    .shadow(color: tint.opacity(live && tint != Theme.dim ? 0.5 : 0), radius: 5)
                    .frame(width: Theme.scaled(22))
                    .accessibilityHidden(true)
                if face.showsLastRun {
                    Ticking(every: 30) { now in details(now: now) }
                } else {
                    details(now: Date())
                }
                Spacer(minLength: 6)
                trailing
            }
            below
        }
        .frame(maxWidth: .infinity, minHeight: rowLevel == nil ? nil : max(Theme.minTarget, Theme.scaled(44)), alignment: .leading)
        .modifier(LevelRow(level: rowLevel, enabled: live, tint: tint == Theme.dim ? Theme.accent : tint, commit: face.commitLevel))
        .opacity(live ? 1 : 0.45)
        .animation(.easeOut(duration: 0.15), value: state)
        .accessibilityElement(children: .contain)
    }

    /// The name, the line under it and the state, read by VoiceOver as one.
    private func details(now: Date) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(name)
                .font(Theme.body(13))
                .foregroundStyle(Theme.text)
                .lineLimit(1)
            if let line = EntityControl.secondaryLine(label: spec.label, state: state, now: now) {
                Text(line)
                    .font(Theme.body(10))
                    .foregroundStyle(Theme.dim)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            statusLine
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(face.spoken(now: now))
        .accessibilityValue(face.spokenValue)
        .modifier(LevelAdjustable(face: face, active: rowLevel != nil))
    }

    private var statusLine: some View {
        HStack(spacing: 4) {
            if face.readOnlyByPolicy {
                Image(systemName: "lock.fill")
                    .font(.system(size: Theme.scaled(8)))
                    .foregroundStyle(Theme.faint)
                    .help("Read-only: the gateway does not take commands for this device")
            }
            if !face.statusText.isEmpty {
                PendingBreath(active: face.pulsing) {
                    HUDLabel(text: face.statusText, color: face.statusColor, size: 9)
                }
            }
        }
    }

    // MARK: Controls

    @ViewBuilder
    private var trailing: some View {
        if let state, let actions {
            switch kind {
            case .toggle, .slider(_, toggle: true):
                EntitySwitch(isOn: state.isOn, label: name, enabled: live, action: actions.toggle)
            case .lock:
                lockChip(reported ?? state, actions: actions)
            case .run:
                runChip(reported ?? state, actions: actions)
            case .indicator:
                Circle()
                    .fill(state.isOn ? tint : Theme.ghost)
                    .frame(width: 8, height: 8)
                    .shadow(color: tint.opacity(state.isOn ? 0.8 : 0), radius: 4)
                    .accessibilityHidden(true)
            case .buttons where !classic && state.domain == "cover":
                CoverIconButtons(
                    buttons: EntityControl.buttons(for: state), name: name, enabled: face.guardedEnabled, send: actions.send)
            case .thermostat where scale != nil:
                ThermostatModeChip(state: state, name: name, choosing: $choosingMode, enabled: thermostatEnabled)
            default:
                EmptyView()
            }
        }
    }

    @ViewBuilder
    private var below: some View {
        if let state, let actions {
            switch kind {
            case .slider(let slider, _) where classic:
                EntityLevelSlider(
                    level: EntityControl.level(slider, of: state), label: "\(name) \(slider.rawValue)", enabled: live
                ) { level in actions.setLevel(EntityControl.setLevel(slider, to: level)) }
            case .buttons where classic || state.domain != "cover":
                EntityChipRow(buttons: EntityControl.buttons(for: state), name: name, enabled: face.guardedEnabled, send: actions.send)
            case .thermostat:
                if let scale {
                    ThermostatScaleBar(
                        state: state, scale: scale, name: name, enabled: thermostatEnabled,
                        commit: actions.setTarget, step: actions.step)
                    if choosingMode, thermostatEnabled {
                        ThermostatModeChoices(state: state, name: name) { mode in
                            choosingMode = false
                            if mode != state.state { actions.send(EntityControl.setHVACMode(mode)) }
                        }
                    }
                } else {
                    ThermostatControls(
                        state: state, name: name, enabled: thermostatEnabled, send: actions.send, step: actions.step)
                }
            case .alarm:
                // From what the panel last reported, never a guess; the
                // buttons wait only while it is disarming.
                if let controls = EntityControl.alarmControls(reported ?? state) {
                    EntityChipRow(
                        buttons: controls.buttons, name: name, enabled: face.guardedEnabled && controls.enabled,
                        send: actions.send)
                }
            default:
                EmptyView()
            }
        }
    }

    /// "Activate" (scene) or "Run" (script): sends `run`, nothing else.
    /// Waits while the command is out or its card is open, and while a
    /// script runs; nothing here can stop one.
    private func runChip(_ state: EntityState, actions: EntityActions) -> some View {
        EntityRunChip(face: face, state: state, actions: actions)
    }

    private func lockChip(_ state: EntityState, actions: EntityActions) -> some View {
        EntityLockChip(face: face, state: state, actions: actions)
    }
}

/// "Activate" (scene) or "Run" (script): sends `run`, nothing else.
struct EntityRunChip: View {
    let face: EntityFace
    /// What the gateway last reported.
    let state: EntityState
    let actions: EntityActions
    var compact = false

    var body: some View {
        let title = EntityControl.runVerb(domain: state.domain)
        EntityChip(
            title: title, accessibility: EntityControl.actionLabel(verb: title, name: face.name, secondary: face.gatewayName),
            enabled: face.live && EntityControl.canRun(state, busy: face.busy), compact: compact
        ) { actions.send(EntityControl.run) }
    }
}

/// "Lock" or "Unlock", from what the gateway last reported.
struct EntityLockChip: View {
    let face: EntityFace
    let state: EntityState
    let actions: EntityActions
    var compact = false

    var body: some View {
        let command = EntityControl.lockCommand(state)
        let title = EntityControl.verb(command.action)
        EntityChip(
            title: title, accessibility: EntityControl.actionLabel(verb: title, name: face.name, secondary: face.gatewayName),
            tint: command.action == "unlock" ? Theme.warn : Theme.accent, enabled: face.guardedEnabled, compact: compact
        ) { actions.send(command) }
    }
}

/// VoiceOver's swipe up and down sets the level of a device drawn without
/// a slider of its own (the row, line or tile is the slider).
struct LevelAdjustable: ViewModifier {
    let face: EntityFace
    let active: Bool

    func body(content: Content) -> some View {
        if active {
            content.accessibilityAdjustableAction { direction in face.adjustLevel(direction) }
        } else {
            content
        }
    }
}

/// A command on its way: the state line breathes until the device
/// confirms it. The fade is a layer animation (`Breathing`), which costs
/// the app nothing while it runs; the label is drawn as it is when no
/// command is waiting.
struct PendingBreath<Label: View>: View {
    let active: Bool
    @ViewBuilder let label: () -> Label
    /// Nothing is animated on a home page that is scrolled away.
    @Environment(\.homePageInView) private var pageInView

    /// The fade the frame-clock version had: down and back about four
    /// times in five seconds.
    static var period: Double { 2 * .pi / 5 }

    var body: some View {
        if active, pageInView {
            Breathing(low: 0.45, period: Self.period, content: label)
        } else {
            label()
        }
    }
}

/// The same for a label that shrinks to fit its room, which one drawn as
/// a view tree of its own (`Breathing`) cannot: this one is drawn again
/// for each step, fifteen times a second, while a command waits.
struct PendingPulse: ViewModifier {
    let active: Bool
    /// Nothing is animated on a home page that is scrolled away.
    @Environment(\.homePageInView) private var pageInView

    func body(content: Content) -> some View {
        TimelineView(.animation(minimumInterval: 1.0 / 15, paused: !active || !pageInView)) { timeline in
            let phase = active ? (sin(timeline.date.timeIntervalSinceReferenceDate * 5) + 1) / 2 : 1
            content.opacity(active ? 0.45 + 0.55 * phase : 1)
        }
    }
}
