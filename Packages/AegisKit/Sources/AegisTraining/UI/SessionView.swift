import AegisDesign
import SwiftUI
import UniformTypeIdentifiers

/// The session that is running: the set in hand, one tap to log it, and
/// the rest that follows.
struct SessionView: View {
    @ObservedObject var model: TrainingModel

    private enum Sheet: Equatable {
        case add
        case swap(itemID: String)
        /// A logged set; `from` is the exercise list it was opened from.
        case edit(setID: String, from: String? = nil)
        /// The logged sets of an exercise that is out of hand.
        case amend(itemID: String)
        case finish
        case abandon
    }

    @State private var sheet: Sheet?
    /// The exercise being dragged to a new place in Up next.
    @State private var dragging: String?
    /// An exercise that was just held: the tap that ends the hold is not
    /// a tap.
    @State private var held: String?
    /// Finish was held (to discard): its tap that follows is not a finish.
    @State private var finishHeld = false

    var body: some View {
        ZStack {
            if let plan = model.plan {
                VStack(spacing: 8) {
                    TScreenHeader(title: plan.routineName, backLabel: "Training", onBack: model.home) {
                        HStack(spacing: 6) {
                            TIconButton(
                                symbol: plan.isPaused ? "play.fill" : "pause.fill",
                                label: plan.isPaused ? "Resume session" : "Pause session",
                                tint: plan.isPaused ? TrainingTint.done : TrainingTint.caution
                            ) {
                                if plan.isPaused { model.resume() } else { model.pause() }
                            }
                            TButton("Finish", tint: TrainingTint.done, icon: TrainingIcon.done) {
                                // The hold that discards ends in a tap too.
                                if finishHeld { finishHeld = false } else { sheet = .finish }
                            }
                            .simultaneousGesture(LongPressGesture(minimumDuration: 0.5).onEnded { _ in
                                finishHeld = true
                                sheet = .abandon
                            })
                            .accessibilityHint("Hold to discard the session.")
                            .accessibilityAction(named: "Discard session") { sheet = .abandon }
                        }
                        // The title gives way before the buttons do.
                        .fixedSize()
                    }
                    TScreen {
                        header(plan)
                        if let current = plan.current {
                            exercise(plan, current.item, current.set)
                        } else {
                            done(plan)
                        }
                        upNext(plan)
                        TButton("Add exercise", tint: Palette.dim, wide: true, icon: "plus") { sheet = .add }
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
                if let pausedAt = plan.pausedAt {
                    stat("Paused", "pause.fill", TrainingTint.caution) {
                        Text(Fmt.clock(Int(plan.elapsed(now: pausedAt))))
                    }
                } else {
                    stat("Elapsed", TrainingIcon.time, Palette.text) { Text(plan.clockStart, style: .timer) }
                }
                // Heart rate comes with the workout session (the Watch).
                if let heart = model.heartRate {
                    stat("Heart", TrainingIcon.heart, TrainingTint.heart) { Text("\(Int(heart.rounded()))") }
                        .accessibilityLabel("Heart rate \(Int(heart.rounded()))")
                } else {
                    stat("Heart", TrainingIcon.heart, Palette.dim) { Text("--") }
                        .accessibilityLabel("Heart rate not measured")
                }
                stat("Sets", TrainingIcon.sets, TrainingTint.done) { Text("\(plan.loggedCount)/\(plan.plannedCount)") }
            }
            TBar(fraction: plan.progress, tint: TrainingTint.done)
        }
        .padding(.horizontal, 4)
    }

    private func stat<Value: View>(
        _ label: String, _ icon: String, _ tint: Color, @ViewBuilder value: () -> Value
    ) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Image(systemName: icon).font(TrainingStyle.icon(9)).foregroundStyle(tint == Palette.text ? Palette.dim : tint)
                .accessibilityHidden(true)
            TLabel(label, size: 9)
            value().font(TrainingStyle.mono(15)).foregroundStyle(tint).monospacedDigit().lineLimit(1)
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
        return TPanel(
            title: exercise?.name ?? "Exercise", icon: TrainingIcon.equipment(exercise?.equipment ?? .other),
            trailing: "set \(setIndex + 1) of \(item.sets.count)"
        ) {
            VStack(alignment: .leading, spacing: 4) {
                fact(
                    TrainingIcon.history,
                    Programme.lastLine(exerciseID: item.exerciseID, in: model.snapshot, excluding: plan.sessionID)
                        .map { "Last time: \($0)" } ?? "Not done before.", Palette.dim)
                if let from = item.swappedFrom {
                    fact("arrow.left.arrow.right", "In place of \(model.snapshot.exerciseName(from)) today.", TrainingTint.load)
                }
                if let partners = partners(of: item, in: plan) {
                    fact(TrainingIcon.superset, "Superset with \(partners).", TrainingTint.rest)
                }
                if let note = item.note, !note.isEmpty {
                    fact(TrainingIcon.note, note, Palette.dim)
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

            // Under the sets it follows. Always here, running or not, so
            // that Log set stays where it is when a rest starts and ends.
            RestTile(model: model, rest: plan.rest, planned: item.restS, frozenAt: plan.pausedAt)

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
                    Image(systemName: "circle.circle.fill").font(TrainingStyle.icon(9)).foregroundStyle(TrainingTint.load)
                        .accessibilityHidden(true)
                    TLabel("Plates", size: 9)
                    Text(load.line).font(TrainingStyle.mono(12)).foregroundStyle(Palette.text)
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
                .accessibilityElement(children: .combine)
            }

            VStack(alignment: .leading, spacing: 6) {
                EffortLabel()
                HStack(spacing: 3) {
                    ForEach(Self.efforts, id: \.self) { value in
                        TChip(text: Fmt.number(value), selected: set.rpe == value, tint: TrainingTint.effort) { model.setRPE(value) }
                            .accessibilityLabel("Effort \(Fmt.number(value))")
                    }
                }
            }

            TButton("Log set", prominent: true, big: true, icon: TrainingIcon.done) { model.logSet() }

            HStack(spacing: 6) {
                TButton("Add set", tint: Palette.dim, wide: true, icon: "plus") { model.addSet(to: item.id) }
                TButton("Swap", tint: Palette.dim, wide: true, icon: "arrow.left.arrow.right") { sheet = .swap(itemID: item.id) }
                TButton("Skip", tint: Palette.dim, wide: true, icon: "forward.end") { model.skip(item.id) }
            }
        }
    }

    /// A line about the exercise in hand, with its symbol.
    private func fact(_ symbol: String, _ text: String, _ tint: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol).font(TrainingStyle.icon(9)).frame(width: TrainingStyle.scaled(12))
                .accessibilityHidden(true)
            Text(text).font(TrainingStyle.mono(11)).fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(tint)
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
        TPanel(
            title: plan.items.isEmpty ? "Open session" : "All sets done",
            icon: plan.items.isEmpty ? TrainingIcon.session : TrainingIcon.done, tint: TrainingTint.done
        ) {
            Text(plan.items.isEmpty
                ? "Add the first exercise to begin."
                : "Everything planned for today is logged. Finish, or add more.")
                .font(TrainingStyle.body(13)).foregroundStyle(Palette.dim)
                .fixedSize(horizontal: false, vertical: true)
            if !plan.items.isEmpty {
                TButton("Finish", tint: TrainingTint.done, prominent: true, big: true, icon: TrainingIcon.done) { model.finish() }
            }
        }
    }

    // MARK: Up next

    @ViewBuilder
    private func upNext(_ plan: SessionPlan) -> some View {
        let rest = ordered(plan)
        if !rest.isEmpty {
            TPanel(title: "Up next", icon: "list.number", trailing: "tap to jump, hold to move") {
                VStack(spacing: 0) {
                    ForEach(Array(rest.enumerated()), id: \.element.id) { index, item in
                        if index > 0 { TRule() }
                        upNextRow(item, upNext: plan.upNext)
                    }
                }
                .animation(.easeInOut(duration: 0.15), value: rest.map(\.id))
            }
        }
    }

    /// Every exercise but the one in hand: those to come in their turn,
    /// then those that are over.
    private func ordered(_ plan: SessionPlan) -> [PlanItem] {
        let currentID = plan.current.map { plan.items[$0.item].id }
        let rest = plan.items.filter { $0.id != currentID }
        return plan.upNext + rest.filter { item in !plan.upNext.contains { $0.id == item.id } }
    }

    /// One exercise of Up next. One still to come is held and dragged to a
    /// new place, and tapped to jump to it. One that is over is tapped or
    /// held to amend what was logged of it.
    @ViewBuilder
    private func upNextRow(_ item: PlanItem, upNext: [PlanItem]) -> some View {
        let row = TRow(
            title: model.snapshot.exerciseName(item.exerciseID),
            detail: detail(item),
            value: item.isDone ? "done" : (item.skipped ? "skipped" : "\(item.logged)/\(item.sets.count)"),
            tint: item.isOpen ? Palette.text : Palette.dim,
            icon: item.isDone ? TrainingIcon.done : (item.skipped ? "forward.end" : TrainingIcon.equipment(model.snapshot.exercise(item.exerciseID)?.equipment ?? .other)),
            iconTint: item.isDone ? TrainingTint.done : (item.isOpen ? TrainingTint.load : Palette.dim),
            valueTint: item.isDone ? TrainingTint.done : Palette.dim,
            chevron: !item.isDone
        ) {
            if held == item.id {
                held = nil
            } else if item.isDone {
                sheet = .amend(itemID: item.id)
            } else {
                model.jump(to: item.id)
            }
        }
        if item.isOpen {
            row
                .onDrag {
                    dragging = item.id
                    return NSItemProvider(object: item.id as NSString)
                }
                .onDrop(of: [.text], delegate: UpNextDrop(target: item.id, upNext: upNext.map(\.id), dragging: $dragging) { order in
                    model.reorder(upNext: order)
                })
                .accessibilityHint("Double tap to do it now. Hold and drag to move it.")
                .accessibilityActions {
                    if let index = upNext.firstIndex(where: { $0.id == item.id }) {
                        if index > 0 {
                            Button("Move up") { model.reorder(upNext: Self.moving(item.id, to: index - 1, in: upNext.map(\.id))) }
                        }
                        if index < upNext.count - 1 {
                            Button("Move down") { model.reorder(upNext: Self.moving(item.id, to: index + 1, in: upNext.map(\.id))) }
                        }
                    }
                }
        } else if item.logged > 0 {
            row
                .simultaneousGesture(LongPressGesture(minimumDuration: 0.4).onEnded { _ in
                    held = item.id
                    sheet = .amend(itemID: item.id)
                })
                .accessibilityAction(named: "Amend sets") { sheet = .amend(itemID: item.id) }
        } else {
            row
        }
    }

    /// `ids` with `id` moved to `index`.
    static func moving(_ id: String, to index: Int, in ids: [String]) -> [String] {
        var ids = ids
        guard let from = ids.firstIndex(of: id) else { return ids }
        ids.remove(at: from)
        ids.insert(id, at: min(max(0, index), ids.count))
        return ids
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
        case .edit(let setID, let from):
            if let set = model.snapshot.sets.first(where: { $0.id == setID }) {
                SetEditor(model: model, set: set) { sheet = from.map { .amend(itemID: $0) } }
            }
        case .amend(let itemID):
            if let item = model.plan?.items.first(where: { $0.id == itemID }) {
                let exercise = model.snapshot.exercise(item.exerciseID)
                TOverlay(title: exercise?.name ?? "Exercise", onClose: { sheet = nil }) {
                    Text("Tap a set to correct its weight, reps or effort.")
                        .font(TrainingStyle.body(12)).foregroundStyle(Palette.dim)
                        .fixedSize(horizontal: false, vertical: true)
                    VStack(spacing: 4) {
                        ForEach(Array(item.sets.enumerated()), id: \.element.id) { index, row in
                            if row.isLogged {
                                SetRow(tag: tag(item, index), set: row, timed: exercise?.kind == .timed, state: .done) {
                                    sheet = .edit(setID: row.id, from: itemID)
                                }
                            }
                        }
                    }
                }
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
                TButton(
                    plan?.loggedCount == 0 ? "Discard session" : "Finish",
                    tint: plan?.loggedCount == 0 ? TrainingTint.danger : TrainingTint.done, prominent: true, big: true,
                    icon: plan?.loggedCount == 0 ? TrainingIcon.danger : TrainingIcon.done
                ) {
                    sheet = nil
                    model.finish()
                }
            }
        case .abandon:
            TOverlay(title: "Discard session", onClose: { sheet = nil }) {
                let logged = model.plan?.loggedCount ?? 0
                Text(logged == 0
                    ? "Nothing is logged yet. The session is thrown away."
                    : "The \(logged) logged \(logged == 1 ? "set is" : "sets are") thrown away, and no workout is saved to Health. This cannot be undone.")
                    .font(TrainingStyle.body(13)).foregroundStyle(Palette.text)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    TButton("Keep going", tint: Palette.dim, wide: true) { sheet = nil }
                    TButton("Discard", tint: TrainingTint.danger, prominent: true, wide: true, icon: TrainingIcon.danger) {
                        sheet = nil
                        model.abandon()
                    }
                }
            }
        }
    }
}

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
                    .font(.system(size: state == .planned ? 7 : 10, weight: .bold))
                    .foregroundStyle(tint)
                    .frame(width: 16)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 8)
            .frame(minHeight: 32)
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

/// The rest between sets: counts down to an end time. With no rest
/// running it says how long the next one will be.
struct RestTile: View {
    @ObservedObject var model: TrainingModel
    let rest: RestTimer?
    /// The rest that follows the set in hand, in seconds.
    let planned: Int?
    /// When the session was paused: the rest stands still there.
    var frozenAt: Date?

    var body: some View {
        Group {
            if let rest, let frozenAt {
                running(rest, now: frozenAt, paused: true)
            } else if let rest {
                TimelineView(.periodic(from: rest.startedAt, by: 0.25)) { context in
                    running(rest, now: context.date, paused: false)
                }
            } else {
                row(
                    label: planned.map { $0 > 0 ? "Rest after this set" : "No rest after this set" } ?? "Rest",
                    clock: planned.map { Fmt.clock($0) } ?? "-:--", tint: Palette.faint, fraction: 0, running: false)
            }
        }
        // A frame inside the exercise's own, in the colour of rest.
        .padding(10)
        .background(Chamfer(cut: 8).fill(TrainingTint.rest.opacity(rest == nil ? 0.03 : 0.08)))
        .overlay(Chamfer(cut: 8).strokeBorder(TrainingTint.rest.opacity(rest == nil ? 0.25 : 0.6), lineWidth: 1))
    }

    private func running(_ rest: RestTimer, now: Date, paused: Bool) -> some View {
        let over = rest.isOver(now: now)
        return row(
            label: paused ? "Rest paused" : (over ? "Rest over" : "Rest of \(Fmt.clock(Int(rest.total.rounded())))"),
            clock: over ? "0:00" : Fmt.clock(rest.remainingSeconds(now: now)),
            tint: over ? TrainingTint.done : TrainingTint.rest, fraction: rest.progress(now: now), running: true)
    }

    private func row(label: String, clock: String, tint: Color, fraction: Double, running: Bool) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 4) {
                        Image(systemName: TrainingIcon.rest).font(TrainingStyle.icon(9)).foregroundStyle(tint)
                            .accessibilityHidden(true)
                        TLabel(label, color: tint, size: 9)
                    }
                    Text(clock)
                        .font(TrainingStyle.display(30))
                        .foregroundStyle(running ? tint : Palette.dim)
                        .monospacedDigit()
                        .lineLimit(1)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(running ? "Rest, \(clock) left" : "\(label), \(clock)")
                Spacer(minLength: 4)
                TButton("+30 s", tint: TrainingTint.rest) { model.addRest(30) }.disabled(!running)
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
