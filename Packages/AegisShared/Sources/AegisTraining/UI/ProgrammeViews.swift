import AegisCore
import AegisDesign
import SwiftUI

/// The rotation: which routine comes after which, and the weekdays that
/// have a routine of their own.
struct ProgrammeView: View {
    @ObservedObject var model: TrainingModel

    var body: some View {
        VStack(spacing: 8) {
            TScreenHeader(title: "Programme", onBack: model.back) { ShareProgrammeButton(model: model) }
            TScreen {
                ProgrammePanels(model: model)
                TPanel {
                    TRow(
                        title: "Exercises", detail: "\(model.snapshot.exercises.filter { !$0.archived }.count) in the list",
                        icon: TrainingIcon.exercise
                    ) { model.open(.exercises) }
                }
            }
        }
    }
}

/// Opens sharing, once there is a routine to send.
struct ShareProgrammeButton: View {
    @ObservedObject var model: TrainingModel

    var body: some View {
        if model.snapshot.routines.contains(where: { !$0.archived && !$0.items.isEmpty }) {
            TButton("Share", icon: TrainingIcon.share) { model.open(.share(routineID: nil)) }
        }
    }
}

/// What the programme is made of: changes to look at, the rotation, the
/// fixed days and the routines outside the rotation.
struct ProgrammePanels: View {
    @ObservedObject var model: TrainingModel

    var body: some View {
        let rotation = Programme.rotation(in: model.snapshot)
        // On a fixed day the rotation waits: none of its rows is next.
        let upcoming = model.next
        let next = upcoming?.why == .rotation ? upcoming?.routine.id : nil
        let others = model.snapshot.routines
            .filter { routine in !rotation.contains { $0.id == routine.id } }
            .sorted { $0.name < $1.name }
        ForEach(model.programmeChanges) { change in
            ProgrammeChangeCard(model: model, change: change)
        }
        TPanel(title: "Rotation", icon: TrainingIcon.rotation, trailing: "\(rotation.count) routines") {
            if rotation.isEmpty {
                Text("No routine in the rotation yet.").font(TrainingStyle.body(12)).foregroundStyle(Palette.dim)
            }
            VStack(spacing: 0) {
                ForEach(Array(rotation.enumerated()), id: \.element.id) { index, routine in
                    if index > 0 { TRule() }
                    HStack(spacing: 6) {
                        Text("\(index + 1)").font(TrainingStyle.label(11))
                            .foregroundStyle(routine.id == next ? TrainingTint.load : Palette.faint)
                            .frame(width: TrainingStyle.scaled(16))
                            .accessibilityHidden(true)
                        TRow(
                            title: routine.name,
                            detail: "\(routine.items.count) exercises, \(Programme.about(Programme.estimatedSeconds(routine, in: model.snapshot)))",
                            tint: routine.id == next ? TrainingTint.load : Palette.text,
                            badge: routine.id == next ? "Next" : (routine.updatedBy == .device ? nil : "Rev \(routine.rev)"),
                            badgeTint: routine.id == next ? TrainingTint.load : TrainingTint.assistant,
                            badgeIcon: routine.id == next ? "play.fill" : TrainingIcon.writer(routine.updatedBy)
                        ) { model.open(.routineEditor(routineID: routine.id)) }
                        TIconButton(symbol: "chevron.up", label: "Move \(routine.name) earlier", tint: Palette.dim, size: 32) {
                            model.moveInRotation(routine.id, by: -1)
                        }
                        TIconButton(symbol: "chevron.down", label: "Move \(routine.name) later", tint: Palette.dim, size: 32) {
                            model.moveInRotation(routine.id, by: 1)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
            TButton("New routine", wide: true, icon: "plus") { model.open(.routineEditor(routineID: nil)) }
        }

        FixedDaysPanel(model: model)

        if !model.trainers.isEmpty {
            TPanel(title: "From a trainer", icon: TrainingIcon.trainer, tint: TrainingTint.client) {
                VStack(spacing: 0) {
                    ForEach(Array(model.trainers.enumerated()), id: \.element.id) { index, link in
                        if index > 0 { TRule() }
                        TRow(
                            title: link.programmes.last?.name ?? "Programme",
                            detail: link.shares ? "Share your progress" : "Progress is not shared", icon: TrainingIcon.share
                        ) { model.open(.progress(trainer: link.trainer)) }
                    }
                }
            }
        }

        if !others.isEmpty {
            TPanel(title: "Not in the rotation", icon: "tray", trailing: "\(others.count)", tint: Palette.dim) {
                VStack(spacing: 0) {
                    ForEach(Array(others.enumerated()), id: \.element.id) { index, routine in
                        if index > 0 { TRule() }
                        TRow(
                            title: routine.name, detail: "\(routine.items.count) exercises", tint: Palette.dim,
                            badge: routine.archived ? "Archived" : nil, badgeTint: Palette.dim, badgeIcon: "archivebox"
                        ) { model.open(.routineEditor(routineID: routine.id)) }
                    }
                }
            }
        }
    }
}

/// The weekdays that have a routine of their own. On such a day that
/// routine comes up, whatever the rotation's turn; every other day follows
/// the rotation. A day is opened in place to fix a routine to it, change
/// it or clear it, and clearing asks first.
struct FixedDaysPanel: View {
    @ObservedObject var model: TrainingModel

    /// The day whose choices are open.
    @State private var picking: String?
    @State private var confirmClear = false

    var body: some View {
        let pins = model.snapshot.schedule.pins.filter { !$0.value.isEmpty }
        let today = Schedule.weekday(of: model.clock)
        TPanel(title: "Fixed days", icon: TrainingIcon.pin, trailing: pins.isEmpty ? "none" : "\(pins.count) of 7") {
            Text("A routine fixed to a weekday comes up on that day, whatever the rotation's turn. Every other day follows the rotation.")
                .font(TrainingStyle.body(12)).foregroundStyle(Palette.dim)
                .fixedSize(horizontal: false, vertical: true)
            VStack(spacing: 0) {
                ForEach(Array(Schedule.weekdays.enumerated()), id: \.element) { index, day in
                    if index > 0 { TRule() }
                    row(day, pinned: pins[day], isToday: day == today)
                    if picking == day { choices(day, pinned: pins[day]) }
                }
            }
        }
        .animation(.easeInOut(duration: 0.15), value: picking)
    }

    /// What stands in the way of a pin. Nil: its routine can be started.
    private func trouble(_ routineID: String) -> String? {
        guard let routine = model.snapshot.routine(routineID) else { return "Missing" }
        return routine.archived ? "Archived" : nil
    }

    private func row(_ day: String, pinned: String?, isToday: Bool) -> some View {
        let name = pinned.map { model.snapshot.routine($0)?.name ?? "A routine that is not on this \(HostApp.device)" }
        let trouble = pinned.flatMap(trouble)
        let live = pinned != nil && trouble == nil
        return TRow(
            title: Schedule.dayName(day), detail: name ?? "Follows the rotation",
            value: picking == day ? "close" : (pinned == nil ? "fix" : "change"),
            tint: live ? Palette.text : Palette.dim,
            icon: pinned == nil ? TrainingIcon.rotation : TrainingIcon.pin,
            iconTint: live ? TrainingTint.load : Palette.dim,
            badge: trouble ?? (isToday && live ? "Today" : nil),
            badgeTint: trouble == nil ? TrainingTint.load : TrainingTint.caution,
            badgeIcon: trouble == nil ? "play.fill" : TrainingIcon.caution,
            chevron: false
        ) {
            confirmClear = false
            picking = picking == day ? nil : day
        }
        .accessibilityLabel("\(Schedule.dayName(day)), \(name ?? "follows the rotation")\(trouble.map { ", \($0.lowercased())" } ?? "")\(isToday && live ? ", today" : "")")
        .accessibilityHint(picking == day ? "Closes the choices" : "Opens the routines to fix to this day")
    }

    /// The routines a day can be fixed to: those of the rotation in its
    /// order, then the others by name. Never an archived one.
    private var offered: [Routine] {
        let rotation = Programme.rotation(in: model.snapshot)
        let others = model.snapshot.routines
            .filter { routine in !routine.archived && !rotation.contains { $0.id == routine.id } }
            .sorted { $0.name < $1.name }
        return rotation + others
    }

    @ViewBuilder
    private func choices(_ day: String, pinned: String?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let pinned, let trouble = trouble(pinned) {
                TFigure(
                    symbol: TrainingIcon.caution,
                    text: trouble == "Archived" ? "Its routine is archived: the rotation decides this day." : "Its routine is not on this \(HostApp.device): the rotation decides this day.",
                    tint: TrainingTint.caution, size: 11)
            }
            if offered.isEmpty {
                Text("No routine to fix to a day yet.").font(TrainingStyle.body(12)).foregroundStyle(Palette.dim)
            }
            ForEach(offered) { routine in
                let chosen = routine.id == pinned
                TButton(routine.name, tint: chosen ? TrainingTint.load : Palette.dim, prominent: chosen, wide: true, icon: chosen ? TrainingIcon.pin : nil) {
                    model.setPin(day, routineID: routine.id)
                    picking = nil
                }
                .accessibilityLabel("\(routine.name)\(chosen ? ", fixed to this day" : "")")
                .accessibilityHint("Fixes it to \(Schedule.dayName(day))")
            }
            if pinned != nil {
                if confirmClear {
                    Text("Clear \(Schedule.dayName(day))? It follows the rotation again\(model.hasServer ? ", here and on your server" : "").")
                        .font(TrainingStyle.body(12)).foregroundStyle(Palette.dim)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        TButton("Keep it", tint: Palette.dim, wide: true) { confirmClear = false }
                        TButton("Clear", tint: TrainingTint.danger, prominent: true, wide: true, icon: TrainingIcon.danger) {
                            model.setPin(day, routineID: nil)
                            confirmClear = false
                            picking = nil
                        }
                    }
                } else {
                    TButton("Clear this day", tint: TrainingTint.danger, wide: true, icon: TrainingIcon.danger) { confirmClear = true }
                }
            }
        }
        .padding(.leading, TrainingStyle.scaled(36))
        .padding(.bottom, 10)
    }
}

/// A routine's exercises, their sets and targets. Saving writes the next
/// revision; the one before is kept.
struct RoutineEditorView: View {
    @ObservedObject var model: TrainingModel
    let routineID: String?

    @State private var draft: Routine
    @State private var inRotation: Bool
    @State private var picking = false
    @State private var confirmArchive = false
    /// The routine as the store holds it now: nil for a new one.
    private var original: Routine? { model.snapshot.routine(routineID) }

    init(model: TrainingModel, routineID: String?) {
        self.model = model
        self.routineID = routineID
        let existing = model.snapshot.routine(routineID)
        _draft = State(initialValue: existing ?? Routine(name: "", rev: 0))
        _inRotation = State(initialValue: existing.map { model.snapshot.schedule.rotation.contains($0.id) } ?? true)
    }

    private var changed: Bool {
        guard let original else { return !draft.name.trimmingCharacters(in: .whitespaces).isEmpty }
        return original.items != draft.items || original.name != draft.name || original.note != draft.note
            || original.archived != draft.archived
    }

    var body: some View {
        ZStack {
            VStack(spacing: 8) {
                TScreenHeader(title: original == nil ? "New routine" : "Routine", onBack: model.back) {
                    TButton("Save", prominent: changed, icon: TrainingIcon.done) { save() }.disabled(!changed).macShortcut("s")
                }
                .holdsSwipeBack(changed)
                TScreen {
                    TEditColumns(model: model) {
                        TPanel(title: "Routine", icon: TrainingIcon.programme, trailing: original.map { "revision \($0.rev)" }) {
                            TField(label: "Name", placeholder: "Upper A", text: $draft.name)
                            if let original {
                                // Which version this is, when it was written and by whom.
                                TFigure(
                                    symbol: TrainingIcon.writer(original.updatedBy),
                                    text: "Revision \(original.rev), changed \(TrainingTime.date(original.updatedAt).map { Fmt.day($0) } ?? "at an unknown time") by \(Programme.who(original.updatedBy))",
                                    tint: TrainingTint.writer(original.updatedBy), size: 11)
                            }
                            if !draft.items.isEmpty {
                                HStack(spacing: 10) {
                                    TFigure(
                                        symbol: TrainingIcon.exercise, text: "\(draft.items.count) \(draft.items.count == 1 ? "exercise" : "exercises")",
                                        tint: TrainingTint.load, size: 11)
                                    TFigure(
                                        symbol: TrainingIcon.time, text: Programme.about(Programme.estimatedSeconds(draft, in: model.snapshot)),
                                        tint: Palette.text, size: 11)
                                }
                            }
                            if original != nil, !model.isClient {
                                TSwitch(title: "In the rotation", isOn: Binding(
                                    get: { inRotation },
                                    set: { value in
                                        inRotation = value
                                        model.setInRotation(draft.id, value)
                                    }))
                            }
                    }

                    // The draft's, so it follows what is added and removed.
                    if let work = RoutineWork(draft, in: model.snapshot) {
                        // The hours run down while the screen stays open.
                        TimelineView(.periodic(from: .now, by: 600)) { _ in
                            RoutineMusclesPanel(
                                work: work, recovery: model.recovery,
                                // Leaving drops what is not saved.
                                onRecovery: changed || model.isClient ? nil : { model.open(.recovery) })
                        }
                    }

                    // What the assistant or the server changed, to keep
                    // or take back; else the version before this one.
                    if let original {
                        if let change = model.programmeChanges.first(where: { $0.routineID == original.id }) {
                            ProgrammeChangeCard(model: model, change: change, canLook: false, onReverted: reload)
                        } else {
                            EarlierVersionPanel(model: model, routine: original, onReverted: reload)
                        }
                    }

                    } trailing: {
                    ForEach(Array(draft.items.enumerated()), id: \.offset) { index, item in
                        RoutineItemEditor(
                            name: model.snapshot.exerciseName(item.exerciseID), item: $draft.items[index],
                            exercise: model.snapshot.exercise(item.exerciseID), units: model.settings.units,
                            defaultRest: model.snapshot.exercise(item.exerciseID)?.defaultRestS ?? model.settings.defaultRestS,
                            canMoveUp: index > 0, canMoveDown: index < draft.items.count - 1,
                            onMove: { offset in draft.items.swapAt(index, index + offset) },
                            onRemove: { draft.items.remove(at: index) })
                    }

                    TButton("Add exercise", wide: true, icon: "plus") { picking = true }
                    // As it is saved, so not with changes still to save.
                    if let original, !model.isClient, !changed, !original.archived, !original.items.isEmpty {
                        TButton("Share this routine", wide: true, icon: TrainingIcon.share) { model.open(.share(routineID: original.id)) }
                    }
                    if let original, !model.isClient { archive(original) }
                    Text("Saving makes revision \((original?.rev ?? 0) + 1) and keeps this one, so a change can be taken back. A session already running keeps the routine it started with.")
                        .font(TrainingStyle.body(11)).foregroundStyle(Palette.faint)
                        .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if picking {
                ExercisePicker(
                    model: model, title: "Add exercise", inUse: draft.items.map(\.exerciseID), onClose: { picking = false }
                ) { exercise in
                    draft.items.append(RoutineItem(
                        exerciseID: exercise.id, sets: [SetTarget](repeating: SetTarget(kind: .work, reps: exercise.kind == .timed ? 30 : 8), count: 3),
                        restS: exercise.defaultRestS))
                    picking = false
                }
            }
        }
        .animation(.easeInOut(duration: 0.15), value: picking)
    }

    private func save() {
        draft.name = draft.name.trimmingCharacters(in: .whitespaces)
        guard !draft.name.isEmpty else { return }
        model.save(draft)
        model.back()
    }

    /// After a revert: the screen shows the routine as it now stands.
    private func reload() {
        if let routine = model.snapshot.routine(routineID) { draft = routine }
    }

    /// A routine is never deleted: sessions point at it and the server
    /// keeps no removed routines. Archiving takes it out of the rotation
    /// and of every list, and can be undone here.
    @ViewBuilder
    private func archive(_ original: Routine) -> some View {
        if original.archived {
            TPanel(title: "Archived", icon: "archivebox", tint: Palette.dim) {
                Text("Kept with its history, out of the rotation, never offered.")
                    .font(TrainingStyle.body(12)).foregroundStyle(Palette.dim)
                    .fixedSize(horizontal: false, vertical: true)
                TButton("Restore routine", wide: true, icon: "arrow.uturn.backward") { setArchived(false) }
            }
        } else if confirmArchive {
            TPanel(title: "Remove this routine?", icon: TrainingIcon.caution, tint: TrainingTint.danger) {
                Text("It is archived: out of the rotation and never offered. Its sessions stay in History, and it can be restored from Programme.")
                    .font(TrainingStyle.body(12)).foregroundStyle(Palette.dim)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    TButton("Keep it", tint: Palette.dim, wide: true) { confirmArchive = false }
                    TButton("Remove", tint: TrainingTint.danger, prominent: true, wide: true, icon: "archivebox") {
                        setArchived(true)
                        model.back()
                    }
                }
            }
        } else {
            TButton("Remove routine", tint: TrainingTint.danger, wide: true, icon: "archivebox") { confirmArchive = true }
        }
    }

    private func setArchived(_ archived: Bool) {
        guard var routine = original else { return }
        routine.archived = archived
        model.save(routine)
        draft.archived = archived
        confirmArchive = false
    }
}

/// A routine the assistant or the server changed: what changed, who did
/// it and when, and three answers. Look opens the routine, Revert goes
/// back to the version kept from before (asked twice), Keep says it has
/// been seen. With no earlier version kept there is no Revert.
struct ProgrammeChangeCard: View {
    @ObservedObject var model: TrainingModel
    let change: ProgrammeChange
    /// Other changes waiting, named in a line under this one.
    var more = 0
    /// False on the routine's own screen, where there is nowhere to go.
    var canLook = true
    var onReverted: () -> Void = {}

    @State private var confirmRevert = false

    var body: some View {
        TPanel(title: "Programme change", icon: TrainingIcon.assistant, trailing: change.routineName, tint: TrainingTint.assistant) {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(Array(change.lines.enumerated()), id: \.offset) { _, line in
                    Text(line).font(TrainingStyle.body(13)).foregroundStyle(Palette.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            TFigure(
                symbol: TrainingIcon.writer(change.by),
                text: "By \(change.who)\(change.at.map { ", \(Fmt.day($0))" } ?? ""), revision \(change.rev)",
                tint: TrainingTint.assistant, size: 11)
            if confirmRevert, let from = change.fromRev {
                Text("Go back to revision \(from)? It is saved as a new revision\(model.hasServer ? " and sent to your server" : ""). This one is kept, so the revert can be taken back.")
                    .font(TrainingStyle.body(12)).foregroundStyle(Palette.dim)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    TButton("Cancel", tint: Palette.dim, wide: true) { confirmRevert = false }
                    TButton("Revert", tint: TrainingTint.caution, prominent: true, wide: true, icon: "arrow.uturn.backward") {
                        model.revert(change.routineID)
                        confirmRevert = false
                        onReverted()
                    }
                }
            } else {
                HStack(spacing: 8) {
                    if canLook {
                        TButton("Look", tint: TrainingTint.assistant, wide: true, icon: "eye") {
                            model.open(.routineEditor(routineID: change.routineID))
                        }
                    }
                    if change.fromRev != nil {
                        TButton("Revert", tint: Palette.dim, wide: true, icon: "arrow.uturn.backward") { confirmRevert = true }
                    }
                    TButton("Keep", tint: TrainingTint.done, wide: true, icon: TrainingIcon.done) { model.keepChange(change) }
                }
            }
            if more > 0 {
                Text("\(more) more in Programme.").font(TrainingStyle.mono(11)).foregroundStyle(Palette.dim)
            }
        }
    }
}

/// The version of a routine before the one it is at, when this device
/// kept it: what has changed since, and a way back. Nothing is drawn when
/// no earlier version is kept.
struct EarlierVersionPanel: View {
    @ObservedObject var model: TrainingModel
    let routine: Routine
    var onReverted: () -> Void = {}

    @State private var confirmRevert = false

    var body: some View {
        if let before = Programme.previous(of: routine, in: model.snapshot) {
            let lines = Programme.diff(from: before.items, to: routine.items, in: model.snapshot)
            if !lines.isEmpty {
                TPanel(title: "Earlier version", icon: TrainingIcon.revision, trailing: "revision \(before.rev)", tint: Palette.dim) {
                    TFigure(
                        symbol: TrainingIcon.writer(before.by),
                        text: "Written \(TrainingTime.date(before.at).map { Fmt.day($0) } ?? "at an unknown time") by \(Programme.who(before.by))",
                        tint: TrainingTint.writer(before.by), size: 11)
                    TLabel("Since then", size: 9)
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                            Text(line).font(TrainingStyle.body(12)).foregroundStyle(Palette.text)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if confirmRevert {
                        Text("Go back to revision \(before.rev)? It is saved as revision \(routine.rev + 1); this one is kept.")
                            .font(TrainingStyle.body(12)).foregroundStyle(Palette.dim)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 8) {
                            TButton("Cancel", tint: Palette.dim, wide: true) { confirmRevert = false }
                            TButton("Revert", tint: TrainingTint.caution, prominent: true, wide: true, icon: "arrow.uturn.backward") {
                                model.revert(routine.id)
                                confirmRevert = false
                                onReverted()
                            }
                        }
                    } else {
                        TButton("Revert to revision \(before.rev)", tint: Palette.dim, wide: true, icon: "arrow.uturn.backward") {
                            confirmRevert = true
                        }
                    }
                }
            }
        }
    }
}

/// One exercise of a routine: how many sets, the reps to aim for, the
/// rest, and whether it is part of a superset.
struct RoutineItemEditor: View {
    let name: String
    @Binding var item: RoutineItem
    /// The exercise, for its weight step and whether it is timed.
    var exercise: Exercise?
    /// The unit a fixed weight starts in.
    var units: WeightUnit = .lb
    let defaultRest: Int
    let canMoveUp: Bool
    let canMoveDown: Bool
    let onMove: (Int) -> Void
    let onRemove: () -> Void

    private var warmups: Int { item.sets.filter { $0.kind == .warmup }.count }
    private var work: [SetTarget] { item.sets.filter { $0.kind != .warmup } }
    private var low: Int { work.first.map { $0.reps ?? $0.repsMin ?? 0 } ?? 0 }
    private var high: Int { work.first.map { $0.reps ?? $0.repsMax ?? $0.repsMin ?? 0 } ?? 0 }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            // The superset bar: items that share a letter share its colour.
            if let group = item.group, !group.isEmpty {
                VStack(spacing: 4) {
                    Rectangle().fill(TrainingTint.rest).frame(width: 3)
                    TLabel(group, color: TrainingTint.rest, size: 9)
                }
                .padding(.trailing, 6)
                .accessibilityLabel("Superset \(group)")
            }
            TPanel(title: name, icon: TrainingIcon.equipment(exercise?.equipment ?? .other), trailing: item.summary) {
                HStack(spacing: 10) {
                    TStepper(label: "Warm-ups", value: "\(warmups)", size: 32, onMinus: { setWarmups(warmups - 1) }, onPlus: { setWarmups(warmups + 1) })
                    TStepper(label: "Sets", value: "\(work.count)", size: 32, onMinus: { setWork(work.count - 1) }, onPlus: { setWork(work.count + 1) })
                }
                HStack(spacing: 10) {
                    TStepper(label: "Reps from", value: "\(low)", size: 32, onMinus: { setReps(low - 1, high) }, onPlus: { setReps(low + 1, max(high, low + 1)) })
                    TStepper(label: "Reps to", value: "\(high)", size: 32, onMinus: { setReps(min(low, high - 1), high - 1) }, onPlus: { setReps(low, high + 1) })
                }
                TStepper(
                    label: "Rest", value: Fmt.clock(item.restS ?? defaultRest), unit: item.restS == nil ? "default" : nil, size: 32,
                    onMinus: { item.restS = max(0, (item.restS ?? defaultRest) - 15) }, onPlus: { item.restS = (item.restS ?? defaultRest) + 15 })
                if exercise?.kind != .timed { weight }
                HStack(spacing: 4) {
                    Image(systemName: TrainingIcon.superset).font(TrainingStyle.icon(9)).foregroundStyle(TrainingTint.rest)
                        .accessibilityHidden(true)
                    TLabel("Superset", size: 9)
                }
                TSegments(
                    options: [(value: "", label: "None"), (value: "A", label: "A"), (value: "B", label: "B"), (value: "C", label: "C")],
                    selection: Binding(get: { item.group ?? "" }, set: { item.group = $0.isEmpty ? nil : $0 }))
                HStack(spacing: 6) {
                    TIconButton(symbol: "chevron.up", label: "Move \(name) earlier", tint: Palette.dim, size: 32) { onMove(-1) }
                        .disabled(!canMoveUp)
                    TIconButton(symbol: "chevron.down", label: "Move \(name) later", tint: Palette.dim, size: 32) { onMove(1) }
                        .disabled(!canMoveDown)
                    Spacer()
                    TButton("Remove", tint: TrainingTint.danger, icon: TrainingIcon.danger, action: onRemove)
                }
                TField(
                    label: "Note", placeholder: "A cue for this exercise",
                    text: Binding(get: { item.note ?? "" }, set: { item.note = $0.isEmpty ? nil : $0 }))
            }
        }
    }

    // MARK: The weight the sets start at

    private var rule: WeightRule { work.first?.weightRule ?? .last }
    private var fixedUnit: WeightUnit { work.first?.unit ?? units }

    /// Where the weight of the work sets comes from: last time's, one the
    /// routine names, or a share of the best estimated maximum.
    @ViewBuilder
    private var weight: some View {
        HStack(spacing: 4) {
            Image(systemName: TrainingIcon.load).font(TrainingStyle.icon(9)).foregroundStyle(TrainingTint.load)
                .accessibilityHidden(true)
            TLabel("Starting weight", size: 9)
        }
        TSegments(
            options: [(value: WeightRule.last, label: "Last time"), (value: .fixed, label: "Fixed"), (value: .pct1RM, label: "% of 1RM")],
            selection: Binding(get: { rule }, set: setRule))
        switch rule {
        case .last:
            EmptyView()
        case .fixed:
            let step = exercise?.step(in: fixedUnit) ?? fixedUnit.defaultStep
            let value = work.first?.weight ?? 0
            TStepper(
                label: "Weight", value: Fmt.number(value), unit: fixedUnit.rawValue, size: 32,
                onMinus: { setFixed(max(0, value - step)) }, onPlus: { setFixed(value + step) })
        case .pct1RM:
            let value = work.first?.pct ?? 80
            TStepper(
                label: "Percent of est 1RM", value: Fmt.number(value), unit: "%", size: 32,
                onMinus: { setPercent(max(30, value - 2.5)) }, onPlus: { setPercent(min(105, value + 2.5)) })
        }
    }

    /// The same rule for every set that is not a warm-up. A rule carries
    /// only its own figure: the others are cleared.
    private func setRule(_ rule: WeightRule) {
        for index in item.sets.indices where item.sets[index].kind != .warmup {
            let old = item.sets[index]
            item.sets[index].weightRule = rule
            item.sets[index].weight = rule == .fixed ? (old.weight ?? 0) : nil
            item.sets[index].unit = rule == .fixed ? (old.unit ?? units) : nil
            item.sets[index].pct = rule == .pct1RM ? (old.pct ?? 80) : nil
        }
    }

    private func setFixed(_ weight: Double) {
        for index in item.sets.indices where item.sets[index].kind != .warmup {
            item.sets[index].weight = weight
            item.sets[index].unit = fixedUnit
        }
    }

    private func setPercent(_ percent: Double) {
        for index in item.sets.indices where item.sets[index].kind != .warmup { item.sets[index].pct = percent }
    }

    private func setWarmups(_ count: Int) {
        let count = max(0, min(count, 6))
        let template = item.sets.first { $0.kind == .warmup } ?? SetTarget(kind: .warmup, reps: 5)
        item.sets = [SetTarget](repeating: template, count: count) + work
    }

    private func setWork(_ count: Int) {
        let count = max(1, min(count, 12))
        var sets = work
        let template = sets.last ?? SetTarget(kind: .work, reps: 8)
        while sets.count < count { sets.append(template) }
        item.sets = item.sets.filter { $0.kind == .warmup } + Array(sets.prefix(count))
    }

    /// The same reps for every set that is not a warm-up: one number, or
    /// a range when the two differ.
    private func setReps(_ low: Int, _ high: Int) {
        let low = max(1, low)
        let high = max(low, high)
        for index in item.sets.indices where item.sets[index].kind != .warmup {
            if low == high {
                item.sets[index].reps = low
                item.sets[index].repsMin = nil
                item.sets[index].repsMax = nil
            } else {
                item.sets[index].reps = nil
                item.sets[index].repsMin = low
                item.sets[index].repsMax = high
            }
        }
    }
}

/// The exercise list, with search.
struct ExercisesView: View {
    @ObservedObject var model: TrainingModel
    @State private var query = ""

    var body: some View {
        VStack(spacing: 8) {
            TScreenHeader(title: "Exercises", onBack: model.back) {
                TButton("New", icon: "plus") { model.open(.exerciseEditor(exerciseID: nil)) }
            }
            TField(label: "", placeholder: "Search exercises", text: $query)
            TScreen { ExerciseListPanels(model: model, query: query) }
        }
    }

    static func detail(_ exercise: Exercise) -> String {
        ([exercise.equipment.label.lowercased()] + exercise.muscles).joined(separator: ", ")
    }
}

/// The owner's exercises that match, then the standard movements that do.
struct ExerciseListPanels: View {
    @ObservedObject var model: TrainingModel
    let query: String

    var body: some View {
        let found = ExerciseSearch.owned(query, in: model.snapshot, now: model.clock)
        let standard = ExerciseSearch.standard(query, in: model.snapshot)
        TPanel(title: query.isEmpty ? "Your exercises" : "Matches", icon: TrainingIcon.exercise, trailing: "\(found.count)") {
            if found.isEmpty {
                Text(standard.isEmpty ? "No exercise matches." : "None of your exercises matches.")
                    .font(TrainingStyle.body(12)).foregroundStyle(Palette.dim)
            }
            LazyVStack(spacing: 0) {
                ForEach(Array(found.enumerated()), id: \.element.id) { index, exercise in
                    if index > 0 { TRule() }
                    // Every exercise here is the owner's own; the
                    // standard movements under it are not, yet.
                    TRow(
                        title: exercise.name, detail: ExercisesView.detail(exercise), value: exercise.archived ? "archived" : nil,
                        tint: exercise.archived ? Palette.dim : Palette.text,
                        iconTint: exercise.archived ? Palette.dim : TrainingTint.load, exercise: exercise,
                        badge: "Yours", badgeTint: exercise.archived ? Palette.dim : TrainingTint.yours,
                        badgeIcon: TrainingIcon.yours
                    ) { model.open(.exerciseDetail(exerciseID: exercise.id)) }
                    .accessibilityLabel("\(exercise.name), yours\(exercise.archived ? ", archived" : ""), \(ExercisesView.detail(exercise))")
                }
            }
        }
        if !standard.isEmpty {
            TPanel(tint: Palette.dim) {
                StandardMovements(model: model, entries: standard) { exercise in
                    model.open(.exerciseDetail(exerciseID: exercise.id))
                }
            }
        }
        TButton("New exercise", wide: true, icon: "plus") { model.open(.exerciseEditor(exerciseID: nil)) }
    }
}


/// A new exercise, or a change to one.
struct ExerciseEditorView: View {
    @ObservedObject var model: TrainingModel
    let exerciseID: String?

    @State private var draft: Exercise
    @State private var muscles: String
    @State private var confirmArchive = false
    private let isNew: Bool

    init(model: TrainingModel, exerciseID: String?) {
        self.model = model
        self.exerciseID = exerciseID
        let existing = exerciseID.flatMap { model.snapshot.exercise($0) }
        isNew = existing == nil
        _draft = State(initialValue: existing ?? Exercise(name: "", equipment: .barbell))
        _muscles = State(initialValue: (existing?.muscles ?? []).joined(separator: ", "))
    }

    /// A step and a bar are kept with the unit they were set in.
    private func setStep(_ value: Double, _ unit: WeightUnit) {
        draft.step = value
        draft.stepUnit = unit
    }

    private func setBar(_ value: Double, _ unit: WeightUnit) {
        draft.barWeight = value
        draft.barUnit = unit
    }

    var body: some View {
        // The unit the exercise's own figures are in, else the one new
        // exercises start in.
        let unit = draft.stepUnit ?? draft.barUnit ?? model.settings.units
        let valid = !draft.name.trimmingCharacters(in: .whitespaces).isEmpty
        VStack(spacing: 8) {
            TScreenHeader(title: isNew ? "New exercise" : "Exercise", onBack: model.back) {
                TButton("Save", prominent: valid, icon: TrainingIcon.done) { save() }.disabled(!valid).macShortcut("s")
            }
            .holdsSwipeBack(whileChanged: draft)
            .holdsSwipeBack(whileChanged: muscles)
            TScreen {
                TEditColumns(model: model) {
                    TPanel(title: "Exercise", icon: TrainingIcon.equipment(draft.equipment)) {
                        TField(label: "Name", placeholder: "Front Squat", text: $draft.name)
                        TField(label: "Muscles", placeholder: "quads, glutes", text: $muscles)
                        TLabel("Equipment", size: 9)
                        TSegments(options: Equipment.allCases.prefix(3).map { ($0, $0.label) }, selection: $draft.equipment)
                        TSegments(options: Equipment.allCases.suffix(3).map { ($0, $0.label) }, selection: $draft.equipment)
                        TLabel("Logged as", size: 9)
                        TSegments(
                            options: [(value: ExerciseKind.weightReps, label: "Weight"), (value: .bodyweightLoad, label: "Bodyweight"), (value: .timed, label: "Timed")],
                            selection: $draft.kind)
                }
                } trailing: {
                TPanel(title: "Logging", icon: "slider.horizontal.3") {
                    if draft.kind != .timed {
                        TStepper(
                            label: "Weight step", value: Fmt.number(draft.step(in: unit)), unit: draft.step == nil ? "\(unit.rawValue), default" : unit.rawValue,
                            size: 32,
                            onMinus: { setStep(max(0.25, draft.step(in: unit) - (draft.step(in: unit) > 5 ? 5 : (draft.step(in: unit) > 1 ? 1.25 : 0.25))), unit) },
                            onPlus: { setStep(draft.step(in: unit) + (draft.step(in: unit) >= 5 ? 5 : (draft.step(in: unit) >= 1.25 ? 1.25 : 0.25)), unit) })
                    }
                    if draft.equipment == .barbell {
                        TStepper(
                            label: "Bar", value: Fmt.number(draft.bar(in: unit)), unit: draft.barWeight == nil ? "\(unit.rawValue), default" : unit.rawValue,
                            size: 32,
                            onMinus: { setBar(max(0, draft.bar(in: unit) - 5), unit) }, onPlus: { setBar(draft.bar(in: unit) + 5, unit) })
                    }
                    TStepper(
                        label: "Rest", value: Fmt.clock(draft.defaultRestS ?? model.settings.defaultRestS), unit: draft.defaultRestS == nil ? "default" : nil,
                        size: 32,
                        onMinus: { draft.defaultRestS = max(0, (draft.defaultRestS ?? model.settings.defaultRestS) - 15) },
                        onPlus: { draft.defaultRestS = (draft.defaultRestS ?? model.settings.defaultRestS) + 15 })
                    TSwitch(title: "One side at a time", isOn: $draft.perSide)
                    Text("The step and the bar are read in the unit a set is entered in.")
                        .font(TrainingStyle.body(11)).foregroundStyle(Palette.faint)
                        .fixedSize(horizontal: false, vertical: true)
                }
                TPanel(title: "Notes", icon: TrainingIcon.note) {
                    TField(label: "", placeholder: "Setup, cues", text: $draft.notes, multiline: true)
                }
                if !isNew { archive }
                }
            }
        }
    }

    /// An exercise is never deleted: logged sets point at it and the
    /// server keeps no removed exercises. Archiving takes it out of every
    /// picker and keeps its history, and can be undone here.
    @ViewBuilder
    private var archive: some View {
        if draft.archived {
            TPanel(title: "Archived", icon: "archivebox", tint: Palette.dim) {
                Text("Kept with its history, not offered when picking an exercise.")
                    .font(TrainingStyle.body(12)).foregroundStyle(Palette.dim)
                    .fixedSize(horizontal: false, vertical: true)
                TButton("Restore exercise", wide: true, icon: "arrow.uturn.backward") { setArchived(false) }
            }
        } else if confirmArchive {
            TPanel(title: "Remove this exercise?", icon: TrainingIcon.caution, tint: TrainingTint.danger) {
                Text("It is archived: no longer offered when picking an exercise. Its sets and records stay in History, and it can be restored from the exercise list.")
                    .font(TrainingStyle.body(12)).foregroundStyle(Palette.dim)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    TButton("Keep it", tint: Palette.dim, wide: true) { confirmArchive = false }
                    TButton("Remove", tint: TrainingTint.danger, prominent: true, wide: true, icon: "archivebox") {
                        setArchived(true)
                        model.back()
                    }
                }
            }
        } else {
            TButton("Remove exercise", tint: TrainingTint.danger, wide: true, icon: "archivebox") { confirmArchive = true }
        }
    }

    /// Archives or restores the exercise as the store holds it; what is
    /// being typed on this screen is not saved with it.
    private func setArchived(_ archived: Bool) {
        guard let id = exerciseID, var exercise = model.snapshot.exercise(id) else { return }
        exercise.archived = archived
        model.save(exercise)
        draft.archived = archived
        confirmArchive = false
    }

    private func save() {
        draft.name = draft.name.trimmingCharacters(in: .whitespaces)
        draft.muscles = muscles.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }
        model.save(draft)
        model.back()
    }
}
