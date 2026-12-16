import AegisDesign
import SwiftUI

/// The session that is running: the set in hand, one tap to log it, and
/// the rest that follows.
struct SessionView: View {
    @ObservedObject var model: TrainingModel

    private enum Sheet: Equatable {
        case add
        case swap(itemID: String)
        case edit(setID: String)
        case finish
    }

    @State private var sheet: Sheet?

    var body: some View {
        ZStack {
            if let plan = model.plan {
                VStack(spacing: 8) {
                    TScreenHeader(title: plan.routineName, backLabel: "Training", onBack: model.home) {
                        TButton("Finish", tint: Palette.ok) { sheet = .finish }
                    }
                    TScreen {
                        header(plan)
                        // Always here, running or not, so that Log set
                        // stays where it is when a rest starts and ends.
                        RestTile(model: model, rest: plan.rest, planned: plan.current.map { plan.items[$0.item].restS })
                        if let current = plan.current {
                            exercise(plan, current.item, current.set)
                        } else {
                            done(plan)
                        }
                        upNext(plan)
                        TButton("Add exercise", tint: Palette.dim, wide: true) { sheet = .add }
                    }
                }
            } else {
                // Finished from elsewhere while this was in view.
                Color.clear.onAppear(perform: model.home)
            }
            overlay
        }
        .animation(.easeInOut(duration: 0.15), value: sheet)
    }

    // MARK: Header

    /// One line, so the set in hand and its button fit under it on a
    /// small phone.
    private func header(_ plan: SessionPlan) -> some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                stat("Elapsed") { Text(plan.startedAt, style: .timer) }
                // Heart rate comes with the workout session (the Watch).
                stat("Heart") { Text("--") }
                    .accessibilityLabel("Heart rate not measured")
                stat("Sets") { Text("\(plan.loggedCount)/\(plan.plannedCount)") }
            }
            TBar(fraction: plan.progress)
        }
        .padding(.horizontal, 4)
    }

    private func stat<Value: View>(_ label: String, @ViewBuilder value: () -> Value) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            TLabel(label, size: 9)
            value().font(TrainingStyle.mono(15)).foregroundStyle(Palette.text).monospacedDigit().lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    // MARK: The exercise in hand

    private func exercise(_ plan: SessionPlan, _ itemIndex: Int, _ setIndex: Int) -> some View {
        let item = plan.items[itemIndex]
        let set = item.sets[setIndex]
        let exercise = model.snapshot.exercise(item.exerciseID)
        let timed = exercise?.kind == .timed
        return TPanel(title: exercise?.name ?? "Exercise", trailing: "set \(setIndex + 1) of \(item.sets.count)") {
            VStack(alignment: .leading, spacing: 4) {
                Text(Programme.lastLine(exerciseID: item.exerciseID, in: model.snapshot, excluding: plan.sessionID)
                    .map { "Last time: \($0)" } ?? "Not done before.")
                    .font(TrainingStyle.mono(11)).foregroundStyle(Palette.dim)
                    .fixedSize(horizontal: false, vertical: true)
                if let from = item.swappedFrom {
                    Text("In place of \(model.snapshot.exerciseName(from)) today.")
                        .font(TrainingStyle.mono(11)).foregroundStyle(Palette.info)
                }
                if let partners = partners(of: item, in: plan) {
                    Text("Superset with \(partners).").font(TrainingStyle.mono(11)).foregroundStyle(Palette.info)
                }
                if let note = item.note, !note.isEmpty {
                    Text(note).font(TrainingStyle.body(11)).foregroundStyle(Palette.dim)
                }
            }

            VStack(spacing: 4) {
                ForEach(Array(item.sets.enumerated()), id: \.element.id) { index, row in
                    SetRow(
                        tag: tag(item, index), set: row, timed: timed,
                        state: row.isLogged ? .done : (index == setIndex ? .current : .planned)
                    ) {
                        if row.isLogged { sheet = .edit(setID: row.id) }
                    }
                }
            }

            HStack(alignment: .bottom, spacing: 10) {
                if !timed {
                    TStepper(
                        label: exercise?.kind == .bodyweightLoad ? "Added load" : "Weight", value: Fmt.number(set.weight),
                        unit: set.unit.rawValue, onMinus: { model.stepWeight(-1) }, onPlus: { model.stepWeight(1) })
                }
                TStepper(
                    label: timed ? "Seconds" : "Reps", value: "\(set.reps)", onMinus: { model.stepReps(-1) },
                    onPlus: { model.stepReps(1) })
            }

            if exercise?.equipment == .barbell, let exercise,
               let load = Plates.load(total: set.weight, bar: exercise.bar(in: set.unit), unit: set.unit) {
                HStack(spacing: 8) {
                    TLabel("Plates", size: 9)
                    Text(load.line).font(TrainingStyle.mono(12)).foregroundStyle(Palette.text)
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
                .accessibilityElement(children: .combine)
            }

            VStack(alignment: .leading, spacing: 6) {
                TLabel("Effort (RPE), optional", size: 9)
                HStack(spacing: 3) {
                    ForEach(Self.efforts, id: \.self) { value in
                        TChip(text: Fmt.number(value), selected: set.rpe == value) { model.setRPE(value) }
                    }
                }
            }

            TButton("Log set", prominent: true, big: true) { model.logSet() }

            HStack(spacing: 6) {
                TButton("Add set", tint: Palette.dim, wide: true) { model.addSet(to: item.id) }
                TButton("Swap", tint: Palette.dim, wide: true) { sheet = .swap(itemID: item.id) }
                TButton("Skip", tint: Palette.dim, wide: true) { model.skip(item.id) }
            }
        }
    }

    /// 6 to 10 in half steps.
    private static let efforts: [Double] = stride(from: 6.0, through: 10.0, by: 0.5).map { $0 }

    /// "W" for a warm-up, else the set's number among the others.
    private func tag(_ item: PlanItem, _ index: Int) -> String {
        if item.sets[index].kind == .warmup { return "W" }
        return "\(item.sets[...index].filter { $0.kind != .warmup }.count)"
    }

    private func partners(of item: PlanItem, in plan: SessionPlan) -> String? {
        guard let group = item.group, !group.isEmpty else { return nil }
        let names = plan.items.filter { $0.group == group && $0.id != item.id }.map { model.snapshot.exerciseName($0.exerciseID) }
        return names.isEmpty ? nil : names.joined(separator: ", ")
    }

    private func done(_ plan: SessionPlan) -> some View {
        TPanel(title: plan.items.isEmpty ? "Open session" : "All sets done", tint: Palette.ok) {
            Text(plan.items.isEmpty
                ? "Add the first exercise to begin."
                : "Everything planned for today is logged. Finish, or add more.")
                .font(TrainingStyle.body(13)).foregroundStyle(Palette.dim)
                .fixedSize(horizontal: false, vertical: true)
            if !plan.items.isEmpty {
                TButton("Finish", tint: Palette.ok, prominent: true, big: true) { model.finish() }
            }
        }
    }

    // MARK: Up next

    @ViewBuilder
    private func upNext(_ plan: SessionPlan) -> some View {
        let currentID = plan.current.map { plan.items[$0.item].id }
        let rest = plan.items.filter { $0.id != currentID }
        if !rest.isEmpty {
            TPanel(title: "Up next", trailing: "tap to jump") {
                VStack(spacing: 0) {
                    let ordered = plan.upNext + rest.filter { item in !plan.upNext.contains { $0.id == item.id } }
                    ForEach(Array(ordered.enumerated()), id: \.element.id) { index, item in
                        if index > 0 { TRule() }
                        TRow(
                            title: model.snapshot.exerciseName(item.exerciseID),
                            detail: detail(item),
                            value: item.isDone ? "done" : (item.skipped ? "skipped" : "\(item.logged)/\(item.sets.count)"),
                            tint: item.isOpen ? Palette.text : Palette.dim,
                            chevron: !item.isDone
                        ) {
                            if !item.isDone { model.jump(to: item.id) }
                        }
                    }
                }
            }
        }
    }

    private func detail(_ item: PlanItem) -> String {
        let first = item.sets.first { $0.kind != .warmup } ?? item.sets.first
        var text = "\(item.sets.count) sets"
        if let first, first.weight > 0 { text += ", \(Fmt.weight(first.weight, first.unit))" }
        if item.group?.isEmpty == false { text += ", superset" }
        return text
    }

    // MARK: Over the screen

    /// The exercises of the session, so the picker suggests what it lacks.
    private var inUse: [String] { model.plan?.items.map(\.exerciseID) ?? [] }

    @ViewBuilder
    private var overlay: some View {
        switch sheet {
        case nil:
            EmptyView()
        case .add:
            ExercisePicker(model: model, title: "Add exercise", inUse: inUse, onClose: { sheet = nil }) { exercise in
                model.addExercise(exercise)
                sheet = nil
            }
        case .swap(let itemID):
            ExercisePicker(model: model, title: "Swap for today", inUse: inUse, onClose: { sheet = nil }) { exercise in
                model.swap(itemID, to: exercise)
                sheet = nil
            }
        case .edit(let setID):
            if let set = model.snapshot.sets.first(where: { $0.id == setID }) {
                SetEditor(model: model, set: set) { sheet = nil }
            }
        case .finish:
            TOverlay(title: "Finish session", onClose: { sheet = nil }) {
                let plan = model.plan
                let left = (plan?.plannedCount ?? 0) - (plan?.loggedCount ?? 0)
                Text(plan?.loggedCount == 0
                    ? "Nothing is logged yet. Finishing now keeps nothing of this session."
                    : (left > 0 ? "\(left) planned \(left == 1 ? "set is" : "sets are") not logged. They are left out." : "Every planned set is logged."))
                    .font(TrainingStyle.body(13)).foregroundStyle(Palette.text)
                    .fixedSize(horizontal: false, vertical: true)
                TButton(plan?.loggedCount == 0 ? "Discard session" : "Finish", tint: plan?.loggedCount == 0 ? Palette.warn : Palette.ok, prominent: true, big: true) {
                    sheet = nil
                    model.finish()
                }
            }
        }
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
        let tint: Color = state == .done ? Palette.ok : (state == .current ? Palette.accent : Palette.faint)
        Button(action: action) {
            HStack(spacing: 10) {
                Text(tag)
                    .font(TrainingStyle.label(11))
                    .foregroundStyle(state == .current ? Palette.void : tint)
                    .frame(width: 24, height: 24)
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
                if state == .done, let rpe = Fmt.rpe(set.rpe) {
                    Text(rpe).font(TrainingStyle.mono(10)).foregroundStyle(Palette.dim)
                }
                // The state in a mark as well as a colour.
                Image(systemName: state == .done ? "checkmark" : (state == .current ? "arrowtriangle.left.fill" : "circle"))
                    .font(.system(size: state == .planned ? 7 : 10, weight: .bold))
                    .foregroundStyle(tint)
                    .frame(width: 16)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 8)
            .frame(minHeight: 32)
            .background(Chamfer(cut: 6).fill(state == .current ? Palette.accent.opacity(0.08) : Color.clear))
            .overlay(Chamfer(cut: 6).strokeBorder(state == .current ? Palette.accent.opacity(0.5) : Color.clear, lineWidth: 1))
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

/// The rest between sets: counts down to an end time. With no rest
/// running it says how long the next one will be.
struct RestTile: View {
    @ObservedObject var model: TrainingModel
    let rest: RestTimer?
    /// The rest that follows the set in hand, in seconds.
    let planned: Int?

    var body: some View {
        TPanel(tint: Palette.info, padding: 10) {
            if let rest {
                TimelineView(.periodic(from: rest.startedAt, by: 0.25)) { context in
                    let over = rest.isOver(now: context.date)
                    row(
                        label: over ? "Rest over" : "Rest of \(Fmt.clock(Int(rest.total.rounded())))",
                        clock: over ? "0:00" : Fmt.clock(rest.remainingSeconds(now: context.date)),
                        tint: over ? Palette.ok : Palette.info, fraction: rest.progress(now: context.date), running: true)
                }
            } else {
                row(
                    label: planned.map { $0 > 0 ? "Rest after this set" : "No rest after this set" } ?? "Rest",
                    clock: planned.map { Fmt.clock($0) } ?? "-:--", tint: Palette.faint, fraction: 0, running: false)
            }
        }
    }

    private func row(label: String, clock: String, tint: Color, fraction: Double, running: Bool) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    TLabel(label, color: tint, size: 9)
                    Text(clock)
                        .font(TrainingStyle.display(30))
                        .foregroundStyle(running ? Palette.text : Palette.dim)
                        .monospacedDigit()
                        .lineLimit(1)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(running ? "Rest, \(clock) left" : "\(label), \(clock)")
                Spacer(minLength: 4)
                TButton("+30 s", tint: Palette.info) { model.addRest(30) }.disabled(!running)
                TButton("Skip rest", tint: Palette.dim) { model.skipRest() }.disabled(!running)
            }
            TBar(fraction: fraction, tint: tint, height: 6)
        }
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
                        TRow(title: exercise.name, detail: ExercisesView.detail(exercise), chevron: false) { onPick(exercise) }
                    }
                    StandardMovements(model: model, entries: standard, chevron: false, onPick: onPick)
                        .padding(.top, found.isEmpty ? 0 : 10)
                    if found.isEmpty, standard.isEmpty {
                        Text("No exercise matches.").font(TrainingStyle.body(12)).foregroundStyle(Palette.dim)
                            .frame(maxWidth: .infinity, minHeight: 60)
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
                TLabel("Standard movements", size: 9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, 2)
                    .accessibilityAddTraits(.isHeader)
                ForEach(Array(entries.enumerated()), id: \.element.id) { index, entry in
                    if index > 0 { TRule() }
                    TRow(title: entry.name, detail: Self.detail(entry, in: model.snapshot), chevron: chevron) {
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
            TLabel("Effort (RPE), optional", size: 9)
            HStack(spacing: 3) {
                ForEach(stride(from: 6.0, through: 10.0, by: 0.5).map { $0 }, id: \.self) { value in
                    TChip(text: Fmt.number(value), selected: draft.rpe == value) { draft.rpe = draft.rpe == value ? nil : value }
                }
            }
            HStack(spacing: 8) {
                if confirmRemove {
                    TButton("Remove it", tint: Palette.crit, prominent: true, wide: true) {
                        model.remove(draft)
                        onClose()
                    }
                } else {
                    TButton("Remove set", tint: Palette.crit, wide: true) { confirmRemove = true }
                }
                TButton("Save", prominent: true, wide: true) {
                    model.update(draft)
                    onClose()
                }
            }
            .padding(.top, 4)
        }
    }
}
