import AegisDesign
import SwiftUI

/// The rotation: which routine comes after which.
struct ProgrammeView: View {
    @ObservedObject var model: TrainingModel

    var body: some View {
        let rotation = Programme.rotation(in: model.snapshot)
        let next = model.nextRoutine?.id
        let others = model.snapshot.routines
            .filter { routine in !rotation.contains { $0.id == routine.id } }
            .sorted { $0.name < $1.name }
        VStack(spacing: 8) {
            TScreenHeader(title: "Programme", onBack: model.back)
            TScreen {
                TPanel(title: "Rotation", trailing: "\(rotation.count) routines") {
                    if rotation.isEmpty {
                        Text("No routine in the rotation yet.").font(TrainingStyle.body(12)).foregroundStyle(Palette.dim)
                    }
                    VStack(spacing: 0) {
                        ForEach(Array(rotation.enumerated()), id: \.element.id) { index, routine in
                            if index > 0 { TRule() }
                            HStack(spacing: 6) {
                                Text("\(index + 1)").font(TrainingStyle.label(11)).foregroundStyle(Palette.faint).frame(width: 16)
                                TRow(
                                    title: routine.name,
                                    detail: "\(routine.items.count) exercises, rev \(routine.rev)",
                                    value: routine.id == next ? "next" : nil,
                                    tint: routine.id == next ? Palette.accent : Palette.text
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
                    TButton("New routine", wide: true) { model.open(.routineEditor(routineID: nil)) }
                }

                if !others.isEmpty {
                    TPanel(title: "Not in the rotation", trailing: "\(others.count)", tint: Palette.dim) {
                        VStack(spacing: 0) {
                            ForEach(Array(others.enumerated()), id: \.element.id) { index, routine in
                                if index > 0 { TRule() }
                                TRow(title: routine.name, detail: routine.archived ? "archived" : "\(routine.items.count) exercises", tint: Palette.dim) {
                                    model.open(.routineEditor(routineID: routine.id))
                                }
                            }
                        }
                    }
                }

                TPanel {
                    TRow(title: "Exercises", detail: "\(model.snapshot.exercises.filter { !$0.archived }.count) in the list") {
                        model.open(.exercises)
                    }
                }
            }
        }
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
    private let original: Routine?

    init(model: TrainingModel, routineID: String?) {
        self.model = model
        self.routineID = routineID
        let existing = model.snapshot.routine(routineID)
        original = existing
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
                    TButton("Save", prominent: changed) { save() }.disabled(!changed)
                }
                TScreen {
                    TPanel(title: "Routine", trailing: original.map { "rev \($0.rev)" }) {
                        TField(label: "Name", placeholder: "Upper A", text: $draft.name)
                        if original != nil {
                            TSwitch(title: "In the rotation", isOn: Binding(
                                get: { inRotation },
                                set: { value in
                                    inRotation = value
                                    model.setInRotation(draft.id, value)
                                }))
                        }
                    }

                    ForEach(Array(draft.items.enumerated()), id: \.offset) { index, item in
                        RoutineItemEditor(
                            name: model.snapshot.exerciseName(item.exerciseID), item: $draft.items[index],
                            defaultRest: model.snapshot.exercise(item.exerciseID)?.defaultRestS ?? model.settings.defaultRestS,
                            canMoveUp: index > 0, canMoveDown: index < draft.items.count - 1,
                            onMove: { offset in draft.items.swapAt(index, index + offset) },
                            onRemove: { draft.items.remove(at: index) })
                    }

                    TButton("Add exercise", wide: true) { picking = true }
                    if original != nil {
                        TPanel(tint: Palette.dim) {
                            TSwitch(title: "Archived (kept, never offered)", isOn: $draft.archived)
                        }
                    }
                    Text("Saving makes revision \((original?.rev ?? 0) + 1). A session already running keeps the routine it started with.")
                        .font(TrainingStyle.body(11)).foregroundStyle(Palette.faint)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if picking {
                ExercisePicker(model: model, title: "Add exercise", onClose: { picking = false }) { exercise in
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
}

/// One exercise of a routine: how many sets, the reps to aim for, the
/// rest, and whether it is part of a superset.
struct RoutineItemEditor: View {
    let name: String
    @Binding var item: RoutineItem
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
                    Rectangle().fill(Palette.info).frame(width: 3)
                    TLabel(group, color: Palette.info, size: 9)
                }
                .padding(.trailing, 6)
                .accessibilityLabel("Superset \(group)")
            }
            TPanel(title: name, trailing: item.summary) {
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
                TLabel("Superset", size: 9)
                TSegments(
                    options: [(value: "", label: "None"), (value: "A", label: "A"), (value: "B", label: "B"), (value: "C", label: "C")],
                    selection: Binding(get: { item.group ?? "" }, set: { item.group = $0.isEmpty ? nil : $0 }))
                HStack(spacing: 6) {
                    TIconButton(symbol: "chevron.up", label: "Move \(name) earlier", tint: Palette.dim, size: 32) { onMove(-1) }
                        .disabled(!canMoveUp)
                    TIconButton(symbol: "chevron.down", label: "Move \(name) later", tint: Palette.dim, size: 32) { onMove(1) }
                        .disabled(!canMoveDown)
                    Spacer()
                    TButton("Remove", tint: Palette.crit, action: onRemove)
                }
            }
        }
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
        let found = Self.matching(query, in: model.snapshot.exercises)
        VStack(spacing: 8) {
            TScreenHeader(title: "Exercises", onBack: model.back) {
                TButton("New") { model.open(.exerciseEditor(exerciseID: nil)) }
            }
            TField(label: "", placeholder: "Search exercises", text: $query)
            TScreen {
                TPanel(title: query.isEmpty ? "All exercises" : "Matches", trailing: "\(found.count)") {
                    if found.isEmpty {
                        Text("No exercise matches.").font(TrainingStyle.body(12)).foregroundStyle(Palette.dim)
                    }
                    VStack(spacing: 0) {
                        ForEach(Array(found.enumerated()), id: \.element.id) { index, exercise in
                            if index > 0 { TRule() }
                            TRow(
                                title: exercise.name, detail: Self.detail(exercise), value: exercise.archived ? "archived" : nil,
                                tint: exercise.archived ? Palette.dim : Palette.text
                            ) { model.open(.exerciseDetail(exerciseID: exercise.id)) }
                        }
                    }
                }
                TButton("New exercise", wide: true) { model.open(.exerciseEditor(exerciseID: nil)) }
            }
        }
    }

    /// By name, then by muscle or equipment; every word must be found.
    static func matching(_ query: String, in exercises: [Exercise]) -> [Exercise] {
        let words = query.lowercased().split(separator: " ")
        return exercises
            .filter { exercise in
                let text = ([exercise.name, exercise.equipment.rawValue] + exercise.muscles).joined(separator: " ").lowercased()
                return words.allSatisfy { text.contains($0) }
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    static func detail(_ exercise: Exercise) -> String {
        ([exercise.equipment.label.lowercased()] + exercise.muscles).joined(separator: ", ")
    }
}

/// A new exercise, or a change to one.
struct ExerciseEditorView: View {
    @ObservedObject var model: TrainingModel
    let exerciseID: String?

    @State private var draft: Exercise
    @State private var muscles: String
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
                TButton("Save", prominent: valid) { save() }.disabled(!valid)
            }
            TScreen {
                TPanel(title: "Exercise") {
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
                TPanel(title: "Logging") {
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
                TPanel(title: "Notes") {
                    TField(label: "", placeholder: "Setup, cues", text: $draft.notes, multiline: true)
                    if !isNew { TSwitch(title: "Archived (kept in history, not offered)", isOn: $draft.archived) }
                }
            }
        }
    }

    private func save() {
        draft.name = draft.name.trimmingCharacters(in: .whitespaces)
        draft.muscles = muscles.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }
        model.save(draft)
        model.back()
    }
}
