import AegisDesign
import SwiftUI

// The session's sheets: the keypad for a figure, the plate calculator, and
// [+] "Change the plan". Real sheets, so VoiceOver reaches them.

/// The frame of a sheet: its title, Close, and the content.
struct SheetFrame<Content: View>: View {
    let title: String
    let onClose: () -> Void
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                TLabel(title, color: Palette.accent, size: 12).accessibilityAddTraits(.isHeader)
                Spacer()
                TButton("Close", tint: Palette.dim, action: onClose)
            }
            content()
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Palette.deep.ignoresSafeArea())
        #if os(macOS)
        .frame(minWidth: 380, minHeight: 560)
        #endif
    }
}

/// A number pad for the weight or the reps of the set in hand.
struct KeypadSheet: View {
    enum Field: String, Sendable {
        case weight, reps
    }

    @ObservedObject var model: TrainingModel
    let field: Field
    let onClose: () -> Void

    /// What has been typed. Empty: the set's figure shows, dimmed, and the
    /// first key starts afresh.
    @State private var typed = ""

    var body: some View {
        let plan = model.plan
        let current = plan?.current
        let item = current.map { plan!.items[$0.item] }
        let set = current.map { plan!.items[$0.item].sets[$0.set] }
        let exercise = model.currentExercise
        let timed = exercise?.kind == .timed
        let unit = set?.unit ?? .lb
        let now = field == .weight ? (set?.weight ?? 0) : Double(set?.reps ?? 0)
        let value = Double(typed) ?? (typed.isEmpty ? now : 0)
        SheetFrame(title: field == .weight ? "Weight" : (timed ? "Seconds" : "Reps"), onClose: onClose) {
            if let exercise { Text(exercise.name).font(TrainingStyle.body(13)).foregroundStyle(Palette.dim) }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(typed.isEmpty ? Fmt.number(now) : typed)
                    .font(TrainingStyle.display(64))
                    .foregroundStyle(typed.isEmpty ? Palette.dim : Palette.text)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                if field == .weight { Text(unit.rawValue).font(TrainingStyle.mono(16)).foregroundStyle(Palette.dim) }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(field == .weight ? "Weight" : "Reps") \(typed.isEmpty ? Fmt.number(now) : typed)")

            HStack(spacing: 6) {
                ForEach(Array(chips(item: item, set: set, exercise: exercise).enumerated()), id: \.offset) { _, chip in
                    Button { typed = Fmt.number(chip.value) } label: {
                        VStack(spacing: 1) {
                            Text(Fmt.number(chip.value)).font(TrainingStyle.mono(14)).foregroundStyle(Palette.text)
                            if !chip.label.isEmpty { TLabel(chip.label, size: 8) }
                        }
                        .padding(.vertical, TextSize.rowPadding).frame(maxWidth: .infinity, minHeight: TrainingStyle.minTarget)
                        .background(Chamfer(cut: 5).fill(TrainingTint.load.opacity(0.05)))
                        .overlay(Chamfer(cut: 5).strokeBorder(Palette.line, lineWidth: 1))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(chip.label.isEmpty ? Fmt.number(chip.value) : "\(chip.label), \(Fmt.number(chip.value))")
                }
            }

            if field == .weight, exercise?.equipment == .barbell, let exercise {
                // Half typed, the weight is less than the bar: the picture
                // keeps its room, or the keys would move under the thumb.
                let bar = exercise.bar(in: unit)
                let load = Plates.load(total: value, bar: bar, unit: unit)
                if let drawn = load ?? Plates.load(total: bar, bar: bar, unit: unit) {
                    VStack(alignment: .leading, spacing: 4) {
                        PlateBarView(load: drawn, height: 50)
                        Text(drawn.sideLine).font(TrainingStyle.mono(12)).foregroundStyle(Palette.text)
                            .lineLimit(1).minimumScaleFactor(0.6)
                    }
                    .opacity(load == nil ? 0 : 1)
                    .accessibilityHidden(load == nil)
                }
            }

            pad(decimal: field == .weight)

            TButton("Use", prominent: true, big: true, icon: TrainingIcon.done) {
                if !typed.isEmpty {
                    if field == .weight {
                        model.setWeight(value)
                    } else {
                        model.setReps(Int(value))
                    }
                }
                onClose()
            }
        }
        #if os(iOS)
        .presentationDetents([.large])
        #endif
    }

    private struct Chip {
        var label: String
        var value: Double
    }

    /// Weight: last time, now, one step on, and the record. Reps: the
    /// usual counts.
    private func chips(item: PlanItem?, set: PlanSet?, exercise: Exercise?) -> [Chip] {
        guard let set, let item else { return [] }
        if field == .reps {
            return [3, 5, 8, 10, 12].map { Chip(label: "", value: Double($0)) }
        }
        let step = exercise?.step(in: set.unit) ?? set.unit.defaultStep
        var out: [Chip] = []
        let last = Programme.lastSets(exerciseID: item.exerciseID, in: model.snapshot, excluding: model.plan?.sessionID)
            .filter { $0.kind == set.kind }
        if let weight = last.compactMap(\.weight).max(), weight > 0 {
            out.append(Chip(label: "last", value: Weights.convert(weight, from: last.first?.unit ?? set.unit, to: set.unit)))
        }
        out.append(Chip(label: "now", value: set.weight))
        out.append(Chip(label: "next", value: set.weight + step))
        if let heaviest = Records.records(exerciseID: item.exerciseID, in: model.snapshot).heaviest {
            out.append(Chip(label: "record", value: Weights.convert(heaviest.value, from: heaviest.unit, to: set.unit)))
        }
        return out
    }

    private func pad(decimal: Bool) -> some View {
        let keys = ["1", "2", "3", "4", "5", "6", "7", "8", "9", decimal ? "." : "", "0", "⌫"]
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 8) {
            ForEach(Array(keys.enumerated()), id: \.offset) { _, key in
                if key.isEmpty {
                    Color.clear.frame(height: TrainingStyle.scaled(54))
                } else {
                    Button { press(key) } label: {
                        Text(key == "⌫" ? "" : key)
                            .font(TrainingStyle.display(28))
                            .foregroundStyle(Palette.text)
                            .overlay { if key == "⌫" { Image(systemName: "delete.left").font(.system(size: TrainingStyle.scaled(20))) } }
                            .frame(maxWidth: .infinity, minHeight: TrainingStyle.scaled(54))
                            .background(Chamfer(cut: 7).fill(Palette.void.opacity(0.6)))
                            .overlay(Chamfer(cut: 7).strokeBorder(Palette.line, lineWidth: 1))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(key == "⌫" ? "Delete" : (key == "." ? "Point" : key))
                }
            }
        }
    }

    private func press(_ key: String) {
        switch key {
        case "⌫": if !typed.isEmpty { typed.removeLast() }
        case ".": if !typed.contains(".") { typed = (typed.isEmpty ? "0" : typed) + "." }
        default:
            // Six figures is more than any bar holds.
            if typed.count < 6 { typed += key }
        }
    }
}

/// The plate calculator for the barbell in hand: the drawing, a count of
/// each plate, the sum, the change from the set before, the bar, and the
/// weight chips.
struct PlateSheet: View {
    @ObservedObject var model: TrainingModel
    let onClose: () -> Void

    var body: some View {
        SheetFrame(title: "Plates", onClose: onClose) {
            if let plan = model.plan, let current = plan.current, let exercise = model.currentExercise {
                let item = plan.items[current.item]
                let set = item.sets[current.set]
                let bar = exercise.bar(in: set.unit)
                let step = exercise.step(in: set.unit)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(Fmt.number(set.weight)).font(TrainingStyle.display(52)).foregroundStyle(Palette.text).monospacedDigit()
                    Text(set.unit.rawValue).font(TrainingStyle.mono(15)).foregroundStyle(Palette.dim)
                    Spacer()
                    Text(exercise.name).font(TrainingStyle.body(13)).foregroundStyle(Palette.dim).lineLimit(TextSize.lines)
                }
                if let load = Plates.load(total: set.weight, bar: bar, unit: set.unit) {
                    PlateBarView(load: load, height: 96)
                    PlateCounts(load: load)
                    Text(load.maths).font(TrainingStyle.mono(14)).foregroundStyle(TrainingTint.load)
                    if let before = SessionView.previousLoad(
                        item: item, setIndex: current.set,
                        last: Programme.lastSets(exerciseID: item.exerciseID, in: model.snapshot, excluding: plan.sessionID),
                        exercise: exercise, unit: set.unit) {
                        Text(load.change(from: before.load, total: before.total)).font(TrainingStyle.mono(12)).foregroundStyle(Palette.dim)
                    }
                    if let inexact = load.inexact(asked: set.weight) {
                        Text(inexact).font(TrainingStyle.mono(12)).foregroundStyle(TrainingTint.caution)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    Text("\(Fmt.weight(set.weight, set.unit)) is lighter than the \(Fmt.number(bar)) bar.")
                        .font(TrainingStyle.body(13)).foregroundStyle(TrainingTint.caution)
                }
                TLabel("Bar", size: 9)
                HStack(spacing: 6) {
                    ForEach(Plates.bars(set.unit), id: \.weight) { choice in
                        TChip(text: "\(choice.name) \(Fmt.number(choice.weight))", selected: abs(choice.weight - bar) < 0.001) {
                            model.setBar(exerciseID: exercise.id, weight: choice.weight, unit: set.unit)
                        }
                    }
                }
                Text("Kept for \(exercise.name).").font(TrainingStyle.mono(10)).foregroundStyle(Palette.faint)
                HStack(spacing: 6) {
                    NudgeChip(text: "−\(Fmt.number(step))") { model.stepWeight(-1) }
                    NudgeChip(text: "+\(Fmt.number(step))") { model.stepWeight(1) }
                    NudgeChip(text: "+\(Fmt.number(step * 2))") { model.stepWeight(2) }
                }
            } else {
                Text("No barbell in hand.").font(TrainingStyle.body(13)).foregroundStyle(Palette.dim)
            }
        }
        #if os(iOS)
        .presentationDetents([.large])
        #endif
    }
}

/// [+] "Change the plan": put the exercise in hand off or skip it, do
/// another for the same muscles, add one, or type a line with numbers.
struct ChangePlanSheet: View {
    @ObservedObject var model: TrainingModel
    let onClose: () -> Void

    @State private var query: String
    @FocusState private var focused: Bool

    init(model: TrainingModel, query: String = "", onClose: @escaping () -> Void) {
        self.model = model
        self.onClose = onClose
        self._query = State(initialValue: query)
    }

    var body: some View {
        SheetFrame(title: "Change the plan", onClose: onClose) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Palette.dim).accessibilityHidden(true)
                ZStack(alignment: .leading) {
                    if query.isEmpty {
                        Text("Add an exercise, or \u{201C}dips 3×10\u{201D}")
                            .font(TrainingStyle.body(15)).foregroundStyle(Palette.faint).allowsHitTesting(false)
                    }
                    TextField("", text: $query)
                        .textFieldStyle(.plain)
                        .font(TrainingStyle.body(15))
                        .foregroundStyle(Palette.text)
                        .tint(Palette.accent)
                        .focused($focused)
                        .accessibilityLabel("Add an exercise, or type one with its numbers")
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        #endif
                }
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(Palette.dim)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear")
                }
            }
            .padding(12)
            .background(Chamfer(cut: 6).fill(Palette.void.opacity(0.6)))
            .overlay(Chamfer(cut: 6).strokeBorder(focused ? Palette.accent.opacity(0.85) : Palette.line, lineWidth: 1))

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    let rows = PlanChange.parse(query)
                    if query.trimmingCharacters(in: .whitespaces).isEmpty {
                        busy
                        recent
                    } else if !rows.isEmpty {
                        typed(rows)
                    } else {
                        matches
                    }
                }
                .padding(.bottom, 20)
            }
        }
        .onAppear {
            // The field is ready to type in as the sheet opens.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { focused = true }
        }
        #if os(iOS)
        .presentationDetents([.large])
        #endif
    }

    // MARK: Empty query

    @ViewBuilder
    private var busy: some View {
        if let plan = model.plan, let current = plan.current, let exercise = model.currentExercise {
            let item = plan.items[current.item]
            let set = item.sets[current.set]
            TPanel(title: "\(exercise.name) busy?", icon: "hourglass", tint: TrainingTint.caution) {
                HStack(spacing: 8) {
                    TButton("Do it later", tint: TrainingTint.load, wide: true, icon: "arrow.down.to.line") {
                        model.later(item.id)
                        onClose()
                    }
                    .accessibilityHint("Moves it to the end of the session")
                    TButton("Skip today", tint: Palette.dim, wide: true, icon: "forward.end") {
                        model.skip(item.id)
                        onClose()
                    }
                    .accessibilityHint("Leaves it out today; the summary lists it")
                }
                let alternatives = PlanChange.alternatives(
                    for: exercise, weight: set.weight, unit: set.unit, in: model.snapshot,
                    excluding: Set(plan.items.map(\.exerciseID)))
                if !alternatives.isEmpty {
                    TLabel("Or do instead · same muscles, same sets", size: 9)
                    VStack(spacing: 0) {
                        ForEach(Array(alternatives.enumerated()), id: \.element.id) { index, alternative in
                            if index > 0 { TRule() }
                            HStack(spacing: 10) {
                                ExerciseTile(exercise: alternative.exercise)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(alternative.exercise.name).font(TrainingStyle.body(14)).foregroundStyle(Palette.text).lineLimit(TextSize.lines)
                                    Text("\(alternative.exercise.equipment.label) · \(alternative.weightLine)")
                                        .font(TrainingStyle.mono(11)).foregroundStyle(Palette.dim).lineLimit(TextSize.lines)
                                }
                                Spacer(minLength: 6)
                                TButton("Swap", tint: TrainingTint.load, icon: "arrow.left.arrow.right") {
                                    model.swap(item.id, to: alternative)
                                    onClose()
                                }
                                .accessibilityLabel("Swap for \(alternative.exercise.name), \(alternative.weightLine)")
                            }
                            .padding(.vertical, TextSize.rowPadding).frame(minHeight: TrainingStyle.minTarget)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var recent: some View {
        let inUse = Set(model.plan?.items.map(\.exerciseID) ?? [])
        let mine = ExerciseSearch.owned("", in: model.snapshot, archived: false, now: model.clock)
            .filter { !inUse.contains($0.id) }.prefix(8)
        if !mine.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                TLabel("Add one · your recent", size: 9)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 6)], spacing: 6) {
                    ForEach(Array(mine), id: \.id) { exercise in
                        Button {
                            model.addExercise(exercise)
                            onClose()
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "plus").font(TrainingStyle.icon(9)).accessibilityHidden(true)
                                Text(exercise.name).font(TrainingStyle.body(13)).lineLimit(1).minimumScaleFactor(0.8)
                                Spacer(minLength: 0)
                            }
                            .foregroundStyle(Palette.text)
                            .padding(.horizontal, 10)
                            .padding(.vertical, TextSize.rowPadding).frame(minHeight: TrainingStyle.minTarget)
                            .background(Chamfer(cut: 5).fill(TrainingTint.load.opacity(0.05)))
                            .overlay(Chamfer(cut: 5).strokeBorder(Palette.line, lineWidth: 1))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Add \(exercise.name) after this one")
                    }
                }
            }
        }
    }

    // MARK: Typed

    /// Library matches, each to do now or later.
    @ViewBuilder
    private var matches: some View {
        let mine = Array(ExerciseSearch.owned(query, in: model.snapshot, archived: false, now: model.clock).prefix(8))
        let standard = Array(ExerciseSearch.standard(query, in: model.snapshot).prefix(8))
        if mine.isEmpty, standard.isEmpty {
            Text("Nothing matches. Type it with numbers to add it anyway: \u{201C}\(query) 3x10\u{201D}.")
                .font(TrainingStyle.body(13)).foregroundStyle(Palette.dim)
                .fixedSize(horizontal: false, vertical: true)
        }
        VStack(spacing: 0) {
            ForEach(Array(mine.enumerated()), id: \.element.id) { index, exercise in
                if index > 0 { TRule() }
                matchRow(exercise, detail: ExercisesView.detail(exercise), badge: true) { exercise }
            }
            if !standard.isEmpty {
                if !mine.isEmpty { TRule() }
                ForEach(Array(standard.enumerated()), id: \.element.id) { index, entry in
                    if index > 0 { TRule() }
                    matchRow(entry.exercise, detail: StandardMovements.detail(entry, in: model.snapshot), badge: false) {
                        model.adopt(entry)
                    }
                }
            }
        }
    }

    private func matchRow(_ exercise: Exercise, detail: String, badge: Bool, take: @escaping () -> Exercise?) -> some View {
        HStack(spacing: 8) {
            ExerciseTile(exercise: exercise, tint: badge ? TrainingTint.yours : Palette.dim)
            VStack(alignment: .leading, spacing: 3) {
                Text(exercise.name).font(TrainingStyle.body(14)).foregroundStyle(Palette.text).lineLimit(TextSize.lines)
                Text(detail).font(TrainingStyle.mono(10)).foregroundStyle(Palette.dim).lineLimit(TextSize.lines)
            }
            Spacer(minLength: 4)
            TButton("Do now", tint: TrainingTint.load) {
                guard let exercise = take() else { return }
                model.addExercise(exercise)
                if let id = model.plan?.items.last(where: { $0.exerciseID == exercise.id })?.id { model.doNow(id) }
                onClose()
            }
            .accessibilityLabel("Do \(exercise.name) now")
            TButton("Later", tint: Palette.dim) {
                guard let exercise = take() else { return }
                model.addExercise(exercise)
                if let id = model.plan?.items.last(where: { $0.exerciseID == exercise.id })?.id { model.later(id) }
                onClose()
            }
            .accessibilityLabel("Add \(exercise.name) at the end")
        }
        .padding(.vertical, TextSize.rowPadding).frame(minHeight: TrainingStyle.minTarget)
    }

    /// A line with numbers: the rows it reads as, then do them now or add
    /// them to the end.
    private func typed(_ rows: [PlanChange.Row]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            TLabel("Reads as", size: 9)
            VStack(spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    if index > 0 { TRule() }
                    let found = PlanChange.resolve(row.name, in: model.snapshot, now: model.clock)
                    HStack(spacing: 10) {
                        ExerciseTile(exercise: found?.exercise, tint: found == nil ? Palette.dim : TrainingTint.load)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(found?.exercise.name ?? row.name.capitalized).font(TrainingStyle.body(14)).foregroundStyle(Palette.text)
                            Text(found == nil ? "new exercise" : (found?.fromCatalog == true ? "standard movement" : "yours"))
                                .font(TrainingStyle.mono(10)).foregroundStyle(Palette.faint)
                        }
                        Spacer()
                        Text(row.figures).font(TrainingStyle.mono(14)).foregroundStyle(TrainingTint.load)
                    }
                    .padding(.vertical, TextSize.rowPadding).frame(minHeight: TrainingStyle.minTarget)
                    .accessibilityElement(children: .combine)
                }
            }
            HStack(spacing: 8) {
                TButton("Do them now", tint: TrainingTint.load, prominent: true, wide: true, icon: "play.fill") {
                    model.addTyped(rows, now: true)
                    onClose()
                }
                TButton("Add \(rows.count) to the end", tint: TrainingTint.load, wide: true, icon: "arrow.down.to.line") {
                    model.addTyped(rows, now: false)
                    onClose()
                }
            }
        }
    }
}
