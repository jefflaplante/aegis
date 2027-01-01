import AegisAnatomy
import AegisDesign
import SwiftUI
import UniformTypeIdentifiers

/// The session that is running. A header that stays put, the exercise in
/// hand with its two big figures, what is up next, and at the thumb one
/// button: Log, or during a rest the rest bar.
struct SessionView: View {
    @ObservedObject var model: TrainingModel

    /// The sheets of the screen: real sheets, so VoiceOver reaches them.
    enum Sheet: Identifiable, Equatable {
        case keypad(KeypadSheet.Field)
        case plates
        case change
        /// How an exercise is done.
        case movement(exerciseID: String)

        var id: String {
            switch self {
            case .keypad(let field): return "keypad-\(field)"
            case .plates: return "plates"
            case .change: return "change"
            case .movement(let id): return "movement-\(id)"
            }
        }
    }

    /// The panels floated over the screen for a logged set.
    private enum Overlay: Equatable {
        /// A logged set; `from` is the exercise list it was opened from.
        case edit(setID: String, from: String? = nil)
        /// The logged sets of an exercise that is out of hand.
        case amend(itemID: String)
    }

    @Environment(\.trainingBleed) private var barBleed
    @Environment(\.trainingColumns) private var sideBySide
    @State private var sheet: Sheet?
    @State private var overlay: Overlay?
    @State private var fullRest = false
    @State private var confirmDiscard = false
    /// Up next shows four, then "and N more" until this is set. In a
    /// column of its own it shows them all.
    @State private var showAll = false
    /// The exercise being dragged to a new place in Up next.
    @State private var dragging: String?
    /// Finish was held (to discard): its tap that follows is not a finish.
    @State private var finishHeld = false
    /// The drawings opened or closed by hand, by the exercise in the plan.
    @State private var drawings: [String: Bool] = [:]
    /// What the [+] sheet opens with (the demo types a line).
    @State private var changeQuery = ""

    var body: some View {
        ZStack {
            if let plan = model.plan {
                VStack(spacing: 0) {
                    part(Header(plan, heart: model.heartRate, bleed: barBleed)) { header($0) }.zIndex(1)
                    FillLayout {
                        ScrollView(.vertical, showsIndicators: false) {
                            VStack(alignment: .leading, spacing: 12) {
                                if let last = model.lastLogged, last.sessionID == plan.sessionID {
                                    let logged = LoggedToast(
                                        model: model, name: model.snapshot.exerciseName(last.exerciseID), record: last)
                                    part(logged.shown) { _ in logged }
                                }
                                // What is in hand, and beside it on a wide
                                // pane (else under it) the rest of the plan.
                                TColumns {
                                    if let current = plan.current {
                                        card(plan, current.item, current.set)
                                    } else {
                                        done(plan)
                                    }
                                } trailing: {
                                    let rest = plan.upNext
                                    if !rest.isEmpty {
                                        part(UpNext(rest, all: showAll || sideBySide, in: model.snapshot)) { upNext($0) }
                                    }
                                    let currentID = plan.current.map { plan.items[$0.item].id }
                                    let over = plan.items.filter { !$0.isOpen && $0.id != currentID }
                                    if !over.isEmpty {
                                        part(over.map { Named(item: $0, name: model.snapshot.exerciseName($0.exerciseID)) }) { finished($0) }
                                    }
                                }
                            }
                            .padding(.top, 10)
                            .padding(.bottom, 16)
                        }
                        // Nothing scrolled draws over the header, and no row
                        // under it takes its taps.
                        .clipped()
                        .contentShape(Rectangle())
                        #if os(iOS)
                        .scrollDismissesKeyboard(.interactively)
                        #endif
                    }
                    bottomBar(plan)
                }
            } else {
                // Finished from elsewhere while this was in view, or
                // finished here and fading out over its summary.
                Color.clear.onAppear(perform: model.leaveEndedSession)
            }
            if let overlay { overlayView(overlay) }
            if fullRest, let plan = model.plan, let rest = plan.rest {
                FullRestView(model: model, plan: plan, rest: rest) { fullRest = false }
                    .holdsSwipeBack()
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.15), value: overlay)
        .animation(.easeInOut(duration: 0.2), value: fullRest)
        .onChange(of: model.plan?.rest == nil) { _, over in if over { fullRest = false } }
        .sheet(item: $sheet) { sheet in
            sheetView(sheet)
                .preferredColorScheme(.dark)
        }
        .alert(model.plan?.continued == nil ? "Discard session?" : "Discard what was added?", isPresented: $confirmDiscard) {
            Button("Keep going", role: .cancel) {}
            Button("Discard", role: .destructive) { model.abandon() }
        } message: {
            let logged = model.plan?.loggedCount ?? 0
            let added = model.plan?.setsSinceContinued.count ?? 0
            Text(model.plan?.continued != nil
                ? "The session goes back to how it was finished\(added == 0 ? "" : ", without the \(added) \(added == 1 ? "set" : "sets") logged since")."
                : logged == 0
                ? "Nothing is logged yet. The session is thrown away."
                : "The \(logged) logged \(logged == 1 ? "set is" : "sets are") thrown away, and no workout is saved to Health.")
        }
        .onAppear(perform: openDemoScreen)
    }

    /// Made again only when `value` is another (`TPart`).
    private func part<Value: Equatable & Sendable>(_ value: Value, @ViewBuilder _ content: @escaping (Value) -> some View) -> some View {
        TPart(value, of: model, content: content).equatable()
    }

    /// An exercise of the plan with the name it goes by.
    private struct Named: Equatable, Identifiable {
        let item: PlanItem
        let name: String
        var exercise: Exercise?
        var id: String { item.id }
    }

    // MARK: Header

    /// What the header shows.
    private struct Header: Equatable {
        let name: String
        /// The clock where a pause holds it; nil while it runs.
        let paused: String?
        let clockStart: Date
        let heart: Int?
        let logged: Int
        let planned: Int
        let progress: Double
        let bleed: CGFloat

        init(_ plan: SessionPlan, heart: Double?, bleed: CGFloat) {
            name = plan.routineName
            paused = plan.pausedAt.map { Fmt.clock(Int(plan.elapsed(now: $0))) }
            clockStart = plan.clockStart
            self.heart = heart.map { Int($0.rounded()) }
            (logged, planned, progress) = (plan.loggedCount, plan.plannedCount, plan.progress)
            self.bleed = bleed
        }
    }

    /// Back, the routine, Finish; under them the clock, the heart and the
    /// sets, and the progress line. Opaque and in front: it never lets a
    /// tap through to what scrolled under it.
    private func header(_ shown: Header) -> some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Button(action: model.home) {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left").font(.system(size: TrainingStyle.scaled(12), weight: .semibold))
                        TLabel("Training", color: Palette.accent, size: 10).fixedSize()
                    }
                    .foregroundStyle(Palette.accent)
                    .padding(.vertical, TextSize.rowPadding).frame(minHeight: TrainingStyle.minTarget)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back to Training")
                Spacer(minLength: 4)
                if !TextSize.stacks {
                    routineTitle(shown.name)
                    Spacer(minLength: 4)
                }
                TIconButton(
                    symbol: shown.paused != nil ? "play.fill" : "pause.fill",
                    label: shown.paused != nil ? "Resume session" : "Pause session",
                    tint: shown.paused != nil ? TrainingTint.done : Palette.dim, size: 36
                ) {
                    if shown.paused != nil { model.resume() } else { model.pause() }
                }
                TButton("Finish", tint: TrainingTint.done, icon: TrainingIcon.done) {
                    // The hold that discards ends in a tap too.
                    if finishHeld { finishHeld = false } else { model.finish() }
                }
                .simultaneousGesture(LongPressGesture(minimumDuration: 0.6).onEnded { _ in
                    finishHeld = true
                    confirmDiscard = true
                })
                .accessibilityHint("Finishes at once; the summary can undo it. Hold to discard the session.")
                .accessibilityAction(named: "Discard session") { confirmDiscard = true }
                .fixedSize()
            }
            // In large text the name has the width to itself.
            if TextSize.stacks { routineTitle(shown.name).frame(maxWidth: .infinity, alignment: .leading) }
            HStack(spacing: 14) {
                if let paused = shown.paused {
                    TFigure(symbol: "pause.fill", text: paused, tint: TrainingTint.caution, size: 13)
                        .accessibilityLabel("Paused at \(paused)")
                } else {
                    HStack(spacing: 4) {
                        Image(systemName: TrainingIcon.time).font(TrainingStyle.icon(11)).accessibilityHidden(true)
                        Text(shown.clockStart, style: .timer).font(TrainingStyle.mono(13)).monospacedDigit()
                    }
                    .foregroundStyle(Palette.text)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Elapsed")
                }
                if let heart = shown.heart {
                    TFigure(symbol: TrainingIcon.heart, text: "\(heart)", tint: TrainingTint.heart, size: 13)
                        .accessibilityLabel("Heart rate \(heart)")
                } else {
                    TFigure(symbol: TrainingIcon.heart, text: "--", tint: Palette.dim, size: 13)
                        .accessibilityLabel("Heart rate not measured")
                }
                Spacer(minLength: 4)
                Text("\(shown.logged) of \(shown.planned) work sets")
                    .font(TrainingStyle.mono(12)).foregroundStyle(TrainingTint.done)
                    .lineLimit(TextSize.lines).multilineTextAlignment(TextSize.trailing)
            }
            .padding(.horizontal, 2)
            TBar(fraction: shown.progress, tint: TrainingTint.done, height: 3)
        }
        .padding(.bottom, 6)
        .padding(.horizontal, Self.barInset)
        .background(Palette.void.padding(.horizontal, -shown.bleed))
        .contentShape(Rectangle())
    }

    private func routineTitle(_ name: String) -> some View {
        Text(name)
            .font(TrainingStyle.heading(15)).foregroundStyle(Palette.text).lineLimit(TextSize.lines)
            .accessibilityAddTraits(.isHeader)
    }

    /// The header and the bottom bar run to the screen's edges, past the
    /// pane's margin, and keep their contents in from them.
    #if os(iOS)
    static let barBleed: CGFloat = 14
    #else
    static let barBleed: CGFloat = 0
    #endif
    static let barInset: CGFloat = 12

    // MARK: The exercise in hand

    private func card(_ plan: SessionPlan, _ itemIndex: Int, _ setIndex: Int) -> some View {
        let item = plan.items[itemIndex]
        let set = item.sets[setIndex]
        let exercise = model.snapshot.exercise(item.exerciseID)
        let timed = exercise?.kind == .timed
        let step = exercise?.step(in: set.unit) ?? set.unit.defaultStep
        let last = Programme.lastSets(exerciseID: item.exerciseID, in: model.snapshot, excluding: plan.sessionID)
        return TPanel(
            title: exercise?.name ?? "Exercise", icon: TrainingIcon.equipment(exercise?.equipment ?? .other),
            trailing: plan.setLine(item: item, set: setIndex)
        ) {
            SetPills(item: item, current: setIndex) { tapped in
                if tapped.isLogged {
                    overlay = .edit(setID: tapped.id)
                } else {
                    model.select(setID: tapped.id)
                }
            }

            if let move = exercise?.drawing {
                let (id, exerciseID) = (item.id, item.exerciseID)
                part(Drawing(
                    move: move, isOpen: DrawingFold.isOpen(logged: item.logged, byHand: drawings[id]), covered: sheet != nil || fullRest
                )) {
                    SessionDrawing(
                        move: $0.move, isOpen: $0.isOpen, covered: $0.covered, fold: { drawings[id] = $0 },
                        show: { sheet = .movement(exerciseID: exerciseID) })
                }
                // Another exercise's figure begins at its own beginning.
                .id(item.id)
            }

            if let raise = item.raised, item.logged == 0 {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: "arrow.up.circle.fill").font(TrainingStyle.icon(11)).accessibilityHidden(true)
                    Text(raise.line).font(TrainingStyle.mono(11)).fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(TrainingTint.raised)
            }
            if let from = item.swappedFrom {
                factPart("arrow.left.arrow.right", "In place of \(model.snapshot.exerciseName(from)) today.", TrainingTint.load)
            }
            if let partners = partners(of: item, in: plan) {
                factPart(TrainingIcon.superset, "Superset with \(partners).", TrainingTint.rest)
            }
            if let note = item.note, !note.isEmpty {
                factPart(TrainingIcon.note, note, Palette.dim)
            }

            HStack(spacing: 10) {
                if !timed {
                    part([exercise?.kind == .bodyweightLoad ? "Added load" : "Weight", Fmt.number(set.weight), set.unit.rawValue]) {
                        NumberTile(label: $0[0], value: $0[1], unit: $0[2]) { sheet = .keypad(.weight) }
                    }
                }
                part([timed ? "Seconds" : "Reps", "\(set.reps)"]) {
                    NumberTile(label: $0[0], value: $0[1]) { sheet = .keypad(.reps) }
                }
            }
            .fixedSize(horizontal: false, vertical: true)

            part(Nudges(timed: timed, step: step, unit: set.unit)) { nudges($0) }

            if let line = LoadWords.lastTime(last) {
                factPart(TrainingIcon.history, "last time \(line)", Palette.dim)
            } else {
                factPart(TrainingIcon.history, "Not done before.", Palette.dim)
            }

            if exercise?.equipment == .barbell, let exercise, !timed {
                barLoad(exercise: exercise, plan: plan, item: item, set: set, setIndex: setIndex, last: last)
            } else if let words = LoadWords.equipment(exercise, weight: set.weight, unit: set.unit) {
                factPart(TrainingIcon.equipment(exercise?.equipment ?? .other), words, TrainingTint.load)
            }
        }
    }

    /// What the drawing in the card shows.
    private struct Drawing: Equatable {
        let move: ExerciseGuide.Move
        let isOpen: Bool
        let covered: Bool
    }

    private struct Nudges: Equatable {
        let timed: Bool
        let step: Double
        let unit: WeightUnit
    }

    private func nudges(_ shown: Nudges) -> some View {
        HStack(spacing: 6) {
            if shown.timed {
                NudgeChip(text: "−5 s") { model.stepReps(-1) }
                NudgeChip(text: "+5 s") { model.stepReps(1) }
            } else {
                let (step, unit) = (shown.step, shown.unit.rawValue)
                NudgeChip(text: "−\(Fmt.number(step)) \(unit)") { model.stepWeight(-1) }
                NudgeChip(text: "+\(Fmt.number(step)) \(unit)") { model.stepWeight(1) }
                NudgeChip(text: "+\(Fmt.number(step * 2)) \(unit)") { model.stepWeight(2) }
                NudgeChip(text: "−1 rep", tint: Palette.dim) { model.stepReps(-1) }
            }
        }
    }

    /// The drawn bar, the plates a side, and what changes from the set
    /// before. A tap opens the plate sheet.
    @ViewBuilder
    private func barLoad(exercise: Exercise, plan: SessionPlan, item: PlanItem, set: PlanSet, setIndex: Int, last: [SetRecord]) -> some View {
        if let load = Plates.load(total: set.weight, bar: exercise.bar(in: set.unit), unit: set.unit) {
            let before = Self.previousLoad(item: item, setIndex: setIndex, last: last, exercise: exercise, unit: set.unit)
            part(Bar(
                load: load, change: before.map { load.change(from: $0.load, total: $0.total) }, inexact: load.inexact(asked: set.weight)
            )) { bar($0) }
        } else {
            factPart("circle.circle", "Lighter than the \(Fmt.number(exercise.bar(in: set.unit))) bar.", TrainingTint.caution)
        }
    }

    private struct Bar: Equatable {
        let load: PlateLoad
        let change: String?
        let inexact: String?
    }

    private func bar(_ shown: Bar) -> some View {
        Button { sheet = .plates } label: {
            VStack(alignment: .leading, spacing: 4) {
                PlateBarView(load: shown.load, height: 50)
                Text(shown.load.sideLine).font(TrainingStyle.mono(13)).foregroundStyle(Palette.text)
                if let change = shown.change {
                    Text(change).font(TrainingStyle.mono(11)).foregroundStyle(Palette.dim)
                }
                if let inexact = shown.inexact {
                    Text(inexact).font(TrainingStyle.mono(11)).foregroundStyle(TrainingTint.caution)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens the plate calculator")
    }

    /// The load of the set before: the last one logged of this exercise
    /// today, else (for a work set) the last work set of last time.
    static func previousLoad(
        item: PlanItem, setIndex: Int, last: [SetRecord], exercise: Exercise, unit: WeightUnit
    ) -> (load: PlateLoad, total: Double)? {
        let total: Double?
        if let today = item.sets[..<setIndex].last(where: \.isLogged) ?? item.sets.last(where: \.isLogged) {
            total = Weights.convert(today.weight, from: today.unit, to: unit)
        } else if item.sets[setIndex].kind != .warmup,
                  let before = last.last(where: { $0.kind != .warmup }), let weight = before.weight {
            // A warm-up is not set against last time's work sets.
            total = Weights.convert(weight, from: before.unit, to: unit)
        } else {
            total = nil
        }
        guard let total, let load = Plates.load(total: total, bar: exercise.bar(in: unit), unit: unit) else { return nil }
        return (load, total)
    }

    /// A line about the exercise in hand, with its symbol.
    private func fact(_ symbol: String, _ text: String, _ tint: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: symbol).font(TrainingStyle.icon(9)).frame(width: TrainingStyle.scaled(12))
                .accessibilityHidden(true)
            Text(text).font(TrainingStyle.mono(12)).fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(tint)
    }

    private struct Fact: Equatable {
        let symbol: String
        let text: String
        let tint: Color
    }

    private func factPart(_ symbol: String, _ text: String, _ tint: Color) -> some View {
        part(Fact(symbol: symbol, text: text, tint: tint)) { fact($0.symbol, $0.text, $0.tint) }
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
                ? "Add the first exercise with +, or type one with its numbers (\u{201C}dips 3×10\u{201D})."
                : "Everything planned for today is logged. Finish, or add more with +.")
                .font(TrainingStyle.body(13)).foregroundStyle(Palette.dim)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Up next

    /// What is still to come, and how much of it is shown.
    private struct UpNext: Equatable {
        let rest: [Named]
        let all: Bool

        init(_ rest: [PlanItem], all: Bool, in snapshot: TrainingSnapshot) {
            self.rest = rest.map {
                Named(item: $0, name: snapshot.exerciseName($0.exerciseID), exercise: snapshot.exercise($0.exerciseID))
            }
            self.all = all
        }
    }

    private func upNext(_ next: UpNext) -> some View {
        let rest = next.rest
        let shown = next.all ? rest : Array(rest.prefix(4))
        return TPanel(title: "Up next", icon: "list.number", trailing: "tap: do now · hold: move") {
            VStack(spacing: 0) {
                ForEach(Array(shown.enumerated()), id: \.element.id) { index, row in
                    if index > 0 { TRule() }
                    upNextRow(row, upNext: rest.map(\.id))
                }
                if rest.count > shown.count {
                    TRule()
                    Button { showAll = true } label: {
                        Text("and \(rest.count - shown.count) more")
                            .font(TrainingStyle.mono(12)).foregroundStyle(Palette.dim)
                            .padding(.vertical, TextSize.rowPadding).frame(maxWidth: .infinity, minHeight: TrainingStyle.minTarget, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .animation(.easeInOut(duration: 0.15), value: rest.map(\.id))
        }
    }

    /// One exercise still to come: a tap does it now (it takes the place
    /// of the one in hand, which comes next); held and dragged it moves.
    private func upNextRow(_ row: Named, upNext: [String]) -> some View {
        let (item, exercise) = (row.item, row.exercise)
        return Button { model.doNow(item.id) } label: {
            HStack(spacing: 10) {
                ExerciseTile(exercise: exercise)
                VStack(alignment: .leading, spacing: 3) {
                    Text(row.name).font(TrainingStyle.body(14)).foregroundStyle(Palette.text)
                        .lineLimit(TextSize.lines)
                    Text((exercise?.equipment.label ?? "Other") + (item.group?.isEmpty == false ? " · superset" : ""))
                        .font(TrainingStyle.mono(10)).foregroundStyle(Palette.faint).lineLimit(TextSize.lines)
                }
                Spacer(minLength: 6)
                Text(LoadWords.planned(item)).font(TrainingStyle.mono(13)).foregroundStyle(Palette.text)
                .lineLimit(TextSize.lines).multilineTextAlignment(TextSize.trailing)
                if let raise = item.raised, item.logged == 0 {
                    Image(systemName: "arrow.up").font(TrainingStyle.icon(11, weight: .bold)).foregroundStyle(TrainingTint.raised)
                        .accessibilityLabel("raised \(raise.badge)")
                }
            }
            .padding(.vertical, TextSize.rowPadding).frame(minHeight: TrainingStyle.minTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onDrag {
            dragging = item.id
            return NSItemProvider(object: item.id as NSString)
        }
        .onDrop(of: [.text], delegate: UpNextDrop(target: item.id, upNext: upNext, dragging: $dragging) { order in
            model.reorder(upNext: order)
        })
        .accessibilityElement(children: .combine)
        .accessibilityHint("Double tap to do it now. Hold and drag to move it.")
        .accessibilityActions {
            if let index = upNext.firstIndex(of: item.id) {
                if index > 0 {
                    Button("Move up") { model.reorder(upNext: Self.moving(item.id, to: index - 1, in: upNext)) }
                }
                if index < upNext.count - 1 {
                    Button("Move down") { model.reorder(upNext: Self.moving(item.id, to: index + 1, in: upNext)) }
                }
            }
            Button("Do it later") { model.later(item.id) }
            Button("Skip today") { model.skip(item.id) }
        }
    }

    /// Exercises that are over (done or skipped): a tap opens what was
    /// logged of them, to amend.
    private func finished(_ over: [Named]) -> some View {
        TPanel(title: "Done", icon: TrainingIcon.done, trailing: "tap to amend", tint: TrainingTint.done) {
            VStack(spacing: 0) {
                ForEach(Array(over.enumerated()), id: \.element.id) { index, row in
                    let item = row.item
                    if index > 0 { TRule() }
                    TRow(
                        title: row.name,
                        detail: item.skipped ? "skipped today" : nil,
                        value: item.skipped ? "\(item.logged)/\(item.sets.count)" : "\(item.logged) sets",
                        tint: item.skipped ? Palette.dim : Palette.text,
                        icon: item.skipped ? "forward.end" : TrainingIcon.done,
                        iconTint: item.skipped ? Palette.dim : TrainingTint.done,
                        valueTint: item.skipped ? Palette.dim : TrainingTint.done, chevron: item.logged > 0
                    ) {
                        if item.logged > 0 { overlay = .amend(itemID: item.id) } else { model.doNow(item.id) }
                    }
                    .accessibilityHint(item.logged > 0 ? "Opens its sets to amend" : "Does it now")
                }
            }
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

    // MARK: The bottom bar

    /// At the thumb: [+] and Log, or while a rest runs, the rest bar.
    @ViewBuilder
    private func bottomBar(_ plan: SessionPlan) -> some View {
        VStack(spacing: 0) {
            TRule()
            Group {
                if let rest = plan.rest, !plan.isPaused {
                    part(rest) { RestBarView(model: model, rest: $0) { fullRest = true } }
                } else if let rest = plan.rest, let pausedAt = plan.pausedAt {
                    HStack {
                        TFigure(symbol: "pause.fill", text: "Rest paused at \(Fmt.clock(rest.remainingSeconds(now: pausedAt)))", tint: TrainingTint.caution)
                        Spacer()
                        TButton("Resume", tint: TrainingTint.done, icon: "play.fill") { model.resume() }
                    }
                } else {
                    logBar(plan)
                }
            }
            .padding(.top, 8)
        }
        .padding(.horizontal, Self.barInset)
        .background(Palette.void.padding(.horizontal, -barBleed).ignoresSafeArea(edges: .bottom))
        .contentShape(Rectangle())
    }

    private func logBar(_ plan: SessionPlan) -> some View {
        HStack(spacing: 8) {
            part(true) { _ in
                TIconButton(symbol: "plus", label: "Change the plan", tint: TrainingTint.load, size: 58) {
                    changeQuery = ""
                    sheet = .change
                }
            }
            if let current = plan.current {
                let set = plan.items[current.item].sets[current.set]
                let timed = model.currentExercise?.kind == .timed
                let figures = timed ? Fmt.clock(set.reps) : SetPills.figures(set).replacingOccurrences(of: " lb", with: "").replacingOccurrences(of: " kg", with: "")
                part([figures, SetPills.figures(set)]) {
                    TButton("Log \($0[0])", prominent: true, big: true, icon: TrainingIcon.done) { model.logSet() }
                        .accessibilityLabel("Log \($0[1])")
                }
            } else if !plan.items.isEmpty {
                TButton("Finish", tint: TrainingTint.done, prominent: true, big: true, icon: TrainingIcon.done) { model.finish() }
            } else {
                TButton("Add an exercise", prominent: true, big: true, icon: "plus") { sheet = .change }
            }
        }
    }

    // MARK: Sheets and overlays

    @ViewBuilder
    private func sheetView(_ sheet: Sheet) -> some View {
        switch sheet {
        case .keypad(let field):
            KeypadSheet(model: model, field: field) { self.sheet = nil }
        case .plates:
            PlateSheet(model: model) { self.sheet = nil }
        case .change:
            ChangePlanSheet(model: model, query: changeQuery) { self.sheet = nil }
        case .movement(let id):
            if let exercise = model.snapshot.exercise(id), let move = exercise.drawing {
                MovementSheet(name: exercise.name, move: move) { self.sheet = nil }
            }
        }
    }

    @ViewBuilder
    private func overlayView(_ overlay: Overlay) -> some View {
        switch overlay {
        case .edit(let setID, let from):
            if let set = model.snapshot.sets.first(where: { $0.id == setID }) {
                SetEditor(model: model, set: set) { self.overlay = from.map { .amend(itemID: $0) } }
            }
        case .amend(let itemID):
            if let item = model.plan?.items.first(where: { $0.id == itemID }) {
                let exercise = model.snapshot.exercise(item.exerciseID)
                TOverlay(title: exercise?.name ?? "Exercise", onClose: { self.overlay = nil }) {
                    Text("Tap a set to correct its weight, reps or effort.")
                        .font(TrainingStyle.body(12)).foregroundStyle(Palette.dim)
                        .fixedSize(horizontal: false, vertical: true)
                    VStack(spacing: 4) {
                        ForEach(Array(item.sets.enumerated()), id: \.element.id) { index, row in
                            if row.isLogged {
                                SetRow(tag: Self.tag(item, index), set: row, timed: exercise?.kind == .timed, state: .done) {
                                    self.overlay = .edit(setID: row.id, from: itemID)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    /// "W" for a warm-up, else the set's number among the others.
    static func tag(_ item: PlanItem, _ index: Int) -> String {
        if item.sets[index].kind == .warmup { return "W" }
        return "\(item.sets[...index].filter { $0.kind != .warmup }.count)"
    }

    /// Demo only: opens the screen `--demo-training=<screen>` asked for.
    private func openDemoScreen() {
        guard model.isDemo, let screen = model.demoScreen else { return }
        model.demoScreen = nil
        switch screen {
        case "keypad": sheet = .keypad(.weight)
        case "keypad-reps": sheet = .keypad(.reps)
        case "plates": sheet = .plates
        case "change": sheet = .change
        case "change-typed":
            changeQuery = "dips 3x10, cable fly 3x12 30"
            sheet = .change
        case "change-search":
            changeQuery = "row"
            sheet = .change
        case "rest-full": fullRest = true
        case "movement": sheet = model.currentExercise.map { .movement(exerciseID: $0.id) }
        default: break
        }
    }
}
