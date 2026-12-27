import AegisDesign
import SwiftUI

// The pieces of the session screen that other screens use too: the drag
// of Up next, a set row, the exercise picker and the set editor.

/// Moves the exercise being dragged to where it is over, as it goes.
struct UpNextDrop: DropDelegate {
    let target: String
    /// The exercises still to come, in their order now.
    let upNext: [String]
    @Binding var dragging: String?
    let onMove: ([String]) -> Void

    func dropEntered(info: DropInfo) {
        guard let dragging, dragging != target, let to = upNext.firstIndex(of: target) else { return }
        withAnimation(.easeInOut(duration: 0.15)) { onMove(SessionView.moving(dragging, to: to, in: upNext)) }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func validateDrop(info: DropInfo) -> Bool { dragging != nil }

    func performDrop(info: DropInfo) -> Bool {
        dragging = nil
        return true
    }
}

/// A set of the exercise in hand: done, the one in hand, or still to do.
struct SetRow: View {
    enum State { case done, current, planned }

    let tag: String
    let set: PlanSet
    let timed: Bool
    let state: State
    let action: () -> Void

    var body: some View {
        let tint: Color = state == .done ? TrainingTint.done : (state == .current ? TrainingTint.load : Palette.faint)
        let warmup = set.kind == .warmup
        Button(action: action) {
            HStack(spacing: 10) {
                // A warm-up is a flame, not a number: it does not count.
                Group {
                    if warmup {
                        Image(systemName: TrainingIcon.warmup).font(TrainingStyle.icon(11))
                    } else {
                        Text(tag).font(TrainingStyle.label(11))
                    }
                }
                    .foregroundStyle(state == .current ? Palette.void : tint)
                    .frame(width: TrainingStyle.scaled(24), height: TrainingStyle.scaled(24))
                    .background(Chamfer(cut: 5).fill(state == .current ? tint : tint.opacity(0.08)))
                    .overlay(Chamfer(cut: 5).strokeBorder(tint.opacity(0.6), lineWidth: 1))
                Text(figures)
                    .font(TrainingStyle.mono(14))
                    .foregroundStyle(state == .planned ? Palette.dim : Palette.text)
                    .monospacedDigit()
                if !set.target.isEmpty, state != .done {
                    Text("target \(set.target)").font(TrainingStyle.mono(10)).foregroundStyle(Palette.faint)
                }
                Spacer(minLength: 6)
                if set.kind == .drop || set.kind == .failure { TBadge(set.kind.label, tint: TrainingTint.load) }
                if state == .done, let rpe = Fmt.rpe(set.rpe) {
                    TBadge(rpe, tint: TrainingTint.effort, icon: TrainingIcon.effort)
                }
                // The state in a mark as well as a colour.
                Image(systemName: state == .done ? "checkmark" : (state == .current ? "arrowtriangle.left.fill" : "circle"))
                    .font(.system(size: TrainingStyle.scaled(state == .planned ? 7 : 10), weight: .bold))
                    .foregroundStyle(tint)
                    .frame(width: TrainingStyle.scaled(16))
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 8)
            .frame(minHeight: TrainingStyle.scaled(32))
            .background(Chamfer(cut: 6).fill(state == .current ? TrainingTint.load.opacity(0.08) : Color.clear))
            .overlay(Chamfer(cut: 6).strokeBorder(state == .current ? TrainingTint.load.opacity(0.5) : Color.clear, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(tag == "W" ? "Warm-up" : "Set \(tag)"), \(figures), \(state == .done ? "done" : (state == .current ? "current" : "planned"))")
        .accessibilityHint(state == .done ? "Opens the set to correct or remove it" : "")
    }

    private var figures: String {
        if timed { return Fmt.clock(set.reps) }
        if set.weight > 0 { return "\(Fmt.weight(set.weight, set.unit)) x \(set.reps)" }
        return "x \(set.reps)"
    }
}

/// Picks an exercise, with search: the owner's own, the most used first,
/// then the standard movements they have not taken yet. Picking one of
/// those makes it theirs.
struct ExercisePicker: View {
    @ObservedObject var model: TrainingModel
    let title: String
    /// The exercises already in the session or routine being built.
    var inUse: [String] = []
    let onClose: () -> Void
    let onPick: (Exercise) -> Void

    @State private var query = ""

    var body: some View {
        TOverlay(title: title, onClose: onClose) {
            TField(label: "", placeholder: "Search exercises", text: $query)
            ScrollView {
                VStack(spacing: 0) {
                    let found = ExerciseSearch.owned(query, in: model.snapshot, archived: false, now: model.clock)
                    let standard = ExerciseSearch.standard(
                        query, in: model.snapshot, covered: ExerciseSearch.mainMuscles(of: inUse, in: model.snapshot))
                    ForEach(Array(found.enumerated()), id: \.element.id) { index, exercise in
                        if index > 0 { TRule() }
                        TRow(
                            title: exercise.name, detail: ExercisesView.detail(exercise),
                            icon: TrainingIcon.equipment(exercise.equipment), badge: "Yours", badgeTint: TrainingTint.yours, badgeIcon: TrainingIcon.yours,
                            chevron: false
                        ) { onPick(exercise) }
                        .accessibilityLabel("\(exercise.name), yours, \(ExercisesView.detail(exercise))")
                    }
                    StandardMovements(model: model, entries: standard, chevron: false, onPick: onPick)
                        .padding(.top, found.isEmpty ? 0 : 10)
                    if found.isEmpty, standard.isEmpty {
                        Text("No exercise matches.").font(TrainingStyle.body(12)).foregroundStyle(Palette.dim)
                            .frame(maxWidth: .infinity, minHeight: TrainingStyle.scaled(60))
                    }
                }
            }
            .frame(maxHeight: 360)
        }
    }
}

/// Catalog entries under their label. A tap takes the entry as one of the
/// owner's exercises and hands that on.
struct StandardMovements: View {
    @ObservedObject var model: TrainingModel
    let entries: [CatalogEntry]
    var chevron = true
    let onPick: (Exercise) -> Void

    var body: some View {
        if !entries.isEmpty {
            VStack(spacing: 0) {
                HStack(spacing: 5) {
                    Image(systemName: TrainingIcon.standard).font(TrainingStyle.icon(9)).foregroundStyle(Palette.dim)
                        .accessibilityHidden(true)
                    TLabel("Standard movements", size: 9)
                }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, 2)
                    .accessibilityAddTraits(.isHeader)
                ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                    if index > 0 { TRule() }
                    TRow(
                        title: entry.name, detail: Self.detail(entry, in: model.snapshot),
                        icon: TrainingIcon.equipment(entry.exercise.equipment), iconTint: Palette.dim, chevron: chevron
                    ) {
                        if let exercise = model.adopt(entry) { onPick(exercise) }
                    }
                    .accessibilityHint("Adds it to your exercises")
                }
            }
        }
    }

    /// The start weight when the server suggests one, else what the
    /// movement is done with and works.
    static func detail(_ entry: CatalogEntry, in snapshot: TrainingSnapshot) -> String {
        ExerciseSearch.start(for: entry.id, in: snapshot)?.line ?? ExercisesView.detail(entry.exercise)
    }
}

/// Corrects or removes one logged set, in this session or any other.
struct SetEditor: View {
    @ObservedObject var model: TrainingModel
    let onClose: () -> Void

    @State private var draft: SetRecord
    @State private var confirmRemove = false

    init(model: TrainingModel, set: SetRecord, onClose: @escaping () -> Void) {
        self.model = model
        self.onClose = onClose
        self._draft = State(initialValue: set)
    }

    var body: some View {
        let exercise = model.snapshot.exercise(draft.exerciseID)
        let step = exercise?.step(in: draft.unit) ?? draft.unit.defaultStep
        TOverlay(title: "\(exercise?.name ?? "Set"), set \(draft.ord)", onClose: onClose) {
            if draft.seconds != nil, draft.reps == nil {
                TStepper(
                    label: "Seconds", value: "\(draft.seconds ?? 0)",
                    onMinus: { draft.seconds = max(0, (draft.seconds ?? 0) - 5) }, onPlus: { draft.seconds = (draft.seconds ?? 0) + 5 })
            } else {
                HStack(alignment: .bottom, spacing: 10) {
                    TStepper(
                        label: "Weight", value: Fmt.number(draft.weight ?? 0), unit: draft.unit.rawValue,
                        onMinus: { draft.weight = max(0, (draft.weight ?? 0) - step) }, onPlus: { draft.weight = (draft.weight ?? 0) + step })
                    TStepper(
                        label: "Reps", value: "\(draft.reps ?? 0)",
                        onMinus: { draft.reps = max(0, (draft.reps ?? 0) - 1) }, onPlus: { draft.reps = (draft.reps ?? 0) + 1 })
                }
            }
            TLabel("Unit", size: 9)
            TSegments(options: WeightUnit.allCases.map { ($0, $0.rawValue) }, selection: $draft.unit)
            TLabel("Kind", size: 9)
            TSegments(options: SetKind.allCases.map { ($0, $0.label) }, selection: $draft.kind)
            EffortLabel()
            HStack(spacing: 3) {
                ForEach(stride(from: 6.0, through: 10.0, by: 0.5).map { $0 }, id: \.self) { value in
                    TChip(text: Fmt.number(value), selected: draft.rpe == value, tint: TrainingTint.effort) {
                        draft.rpe = draft.rpe == value ? nil : value
                    }
                    .accessibilityLabel("Effort \(Fmt.number(value))")
                }
            }
            HStack(spacing: 8) {
                // Two presses to remove: the second is the confirmation.
                if confirmRemove {
                    TButton("Remove it", tint: TrainingTint.danger, prominent: true, wide: true, icon: TrainingIcon.danger) {
                        model.remove(draft)
                        onClose()
                    }
                } else {
                    TButton("Remove set", tint: TrainingTint.danger, wide: true, icon: TrainingIcon.danger) { confirmRemove = true }
                }
                TButton("Save", prominent: true, wide: true, icon: TrainingIcon.done) {
                    model.update(draft)
                    onClose()
                }
            }
            .padding(.top, 4)
        }
    }
}

/// The label over a row of effort chips.
struct EffortLabel: View {
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: TrainingIcon.effort).font(TrainingStyle.icon(9)).foregroundStyle(TrainingTint.effort)
                .accessibilityHidden(true)
            TLabel("Effort (RPE), optional", size: 9)
        }
    }
}
