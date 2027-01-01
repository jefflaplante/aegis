import AegisCore
import AegisDesign
import Charts
import SwiftUI

/// A session's figures, read once for a screen.
struct SessionFigures {
    let session: SessionRecord
    let groups: [(exerciseID: String, sets: [SetRecord])]
    let setCount: Int
    let volumeKg: Double
    let seconds: Int

    init?(_ id: String, in snapshot: TrainingSnapshot, now: Date) {
        guard let session = snapshot.session(id) else { return nil }
        self.session = session
        groups = snapshot.setsByExercise(in: id)
        setCount = groups.reduce(0) { $0 + $1.sets.count }
        volumeKg = Records.volumeKg(sessionID: id, in: snapshot)
        seconds = Int((session.ended ?? now).timeIntervalSince(session.started))
    }

    static func line(_ sets: [SetRecord]) -> String {
        guard let first = sets.first else { return "-" }
        let unit = (first.seconds != nil && first.reps == nil) ? "" : " \(first.unit.rawValue)"
        return sets.map { ($0.kind == .warmup ? "w " : "") + Fmt.set($0) }.joined(separator: ", ") + unit
    }
}

/// What a session came to, shown when it is finished.
struct SummaryView: View {
    @ObservedObject var model: TrainingModel
    let sessionID: String

    @State private var note = ""
    @State private var loaded = false

    var body: some View {
        VStack(spacing: 8) {
            TScreenHeader(title: "Summary", backLabel: "Training", onBack: model.leaveSummary)
            if let figures = SessionFigures(sessionID, in: model.snapshot, now: model.clock) {
                TScreen {
                    if let done = model.finished, done.plan.sessionID == sessionID, !done.committed {
                        HStack(spacing: 8) {
                            TFigure(symbol: TrainingIcon.done, text: "Session finished", tint: TrainingTint.done, size: 13)
                            Spacer()
                            TButton("Undo", tint: TrainingTint.caution, icon: "arrow.uturn.backward") { model.undoFinish() }
                                .accessibilityLabel("Undo finish: reopen the session")
                        }
                    } else {
                        ContinueButton(model: model, sessionID: sessionID)
                    }
                    TPanel(
                        title: model.snapshot.routine(figures.session.routineID)?.name ?? "Open session", icon: TrainingIcon.done,
                        trailing: Fmt.day(figures.session.started), tint: TrainingTint.done
                    ) {
                        SessionMetrics(figures: figures, units: model.settings.units)
                    }

                    if model.trainers.contains(where: { $0.followed(routineID: figures.session.routineID) != nil }) {
                        ProgressCard(model: model)
                    }

                    let records = Records.events(sessionID: sessionID, in: model.snapshot)
                    TPanel(
                        title: "PRs hit", icon: TrainingIcon.record, trailing: records.isEmpty ? nil : "\(records.count)",
                        tint: TrainingTint.record
                    ) {
                        if records.isEmpty {
                            Text("None this time.").font(TrainingStyle.body(12)).foregroundStyle(Palette.dim)
                        } else {
                            VStack(spacing: 0) {
                                ForEach(Array(records.enumerated()), id: \.offset) { index, pr in
                                    if index > 0 { TRule() }
                                    PRRow(pr: pr, name: model.snapshot.exerciseName(pr.exerciseID)) {
                                        model.open(.exerciseDetail(exerciseID: pr.exerciseID))
                                    }
                                }
                            }
                        }
                    }

                    if let done = model.finished, done.plan.sessionID == sessionID {
                        FinishedPlanPanels(model: model, plan: done.plan)
                    }

                    TPanel(title: "Exercises", icon: TrainingIcon.exercise, trailing: "\(figures.groups.count)") {
                        VStack(spacing: 0) {
                            ForEach(Array(figures.groups.enumerated()), id: \.offset) { index, group in
                                if index > 0 { TRule() }
                                TRow(
                                    title: model.snapshot.exerciseName(group.exerciseID), detail: SessionFigures.line(group.sets),
                                    value: "\(group.sets.count)",
                                    icon: TrainingIcon.equipment(model.snapshot.exercise(group.exerciseID)?.equipment ?? .other)
                                ) { model.open(.exerciseDetail(exerciseID: group.exerciseID)) }
                            }
                        }
                    }

                    HeartBySetPanel(sets: figures.groups.flatMap(\.sets))

                    TPanel(title: "Note", icon: TrainingIcon.note) {
                        TField(label: "", placeholder: "How it went", text: $note, multiline: true)
                            .onChange(of: note) { model.setNote(note, sessionID: sessionID) }
                    }

                    SavedPanel(model: model, sessionID: sessionID)

                    TButton("Edit sets", tint: Palette.dim, wide: true, icon: "pencil") { model.open(.sessionDetail(sessionID: sessionID)) }
                    TButton("Done", prominent: true, big: true, icon: TrainingIcon.done, action: model.leaveSummary)
                }
                .onAppear {
                    guard !loaded else { return }
                    loaded = true
                    note = figures.session.note
                }
                // Leaving the summary ends Undo: the workout is saved and
                // the session sent.
                .onDisappear { model.commitFinish() }
            } else {
                Text("This session is no longer here.").font(TrainingStyle.body(13)).foregroundStyle(Palette.dim)
            }
        }
    }

}

/// Goes on with a session that ended a short while ago. Nothing for one
/// that ended longer ago, or while another session runs.
struct ContinueButton: View {
    @ObservedObject var model: TrainingModel
    let sessionID: String

    var body: some View {
        if model.canContinue(sessionID) {
            TButton("Continue session", tint: TrainingTint.done, wide: true, icon: "play.fill") {
                model.continueSession(sessionID)
            }
            .accessibilityHint("Reopens it with its logged sets, to log more")
        }
    }
}

/// On the summary of a session just finished: the planned sets that were
/// not logged (with "I did them"), the exercises skipped, and the next
/// routine with its raised weights.
struct FinishedPlanPanels: View {
    @ObservedObject var model: TrainingModel
    let plan: SessionPlan

    var body: some View {
        let unlogged = plan.unloggedSets
        if !unlogged.isEmpty {
            TPanel(title: "Not logged", icon: TrainingIcon.caution, trailing: "\(unlogged.count)", tint: TrainingTint.caution) {
                let names = unlogged.map { model.snapshot.exerciseName($0.item.exerciseID) }
                    .reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
                Text("\(unlogged.count) planned \(unlogged.count == 1 ? "set" : "sets") not logged: \(names.joined(separator: ", ")). They stay off the record.")
                    .font(TrainingStyle.body(13)).foregroundStyle(Palette.text)
                    .fixedSize(horizontal: false, vertical: true)
                TButton("I did them: log as planned", tint: TrainingTint.load, wide: true, icon: TrainingIcon.done) {
                    model.logUnloggedAsPlanned()
                }
            }
        }
        let skipped = plan.skippedItems
        if !skipped.isEmpty {
            TPanel(title: "Skipped today", icon: "forward.end", trailing: "\(skipped.count)", tint: Palette.dim) {
                ForEach(Array(skipped.enumerated()), id: \.element.id) { _, item in
                    TFigure(symbol: "forward.end", text: model.snapshot.exerciseName(item.exerciseID), tint: Palette.dim, size: 13)
                }
            }
        }
        if let next = model.next {
            let preview = SessionPlan.start(routine: next.routine, sessionID: "preview", in: model.snapshot, now: model.clock)
            let raised = preview.items.filter { $0.raised != nil }
            TPanel(title: "Next \(next.routine.name), already set", icon: "arrow.up.circle", tint: TrainingTint.raised) {
                if raised.isEmpty {
                    Text("Same weights as last time.").font(TrainingStyle.body(12)).foregroundStyle(Palette.dim)
                } else {
                    ForEach(Array(raised.enumerated()), id: \.element.id) { _, item in
                        HStack(spacing: 8) {
                            Text(model.snapshot.exerciseName(item.exerciseID)).font(TrainingStyle.body(13)).foregroundStyle(Palette.text)
                                .lineLimit(TextSize.lines)
                            Spacer(minLength: 6)
                            Text(LoadWords.planned(item)).font(TrainingStyle.mono(12)).foregroundStyle(Palette.text)
                            if let raise = item.raised { RaisedBadge(raise: raise) }
                        }
                        .accessibilityElement(children: .combine)
                    }
                    Text(Progression.explainer).font(TrainingStyle.mono(10)).foregroundStyle(Palette.faint)
                }
            }
        }
    }
}

/// A session's figures in a grid: time, sets and volume, and under them
/// the heart rate, when it was measured. A figure nobody measured is not
/// drawn as a dash: it is left out.
struct SessionMetrics: View {
    let figures: SessionFigures
    let units: WeightUnit
    /// A client's: without a heart rate there is nothing to say about it.
    var client = false

    var body: some View {
        let session = figures.session
        HStack(alignment: .top) {
            TMetric(label: "Duration", icon: TrainingIcon.time) { Text(Fmt.clock(figures.seconds)) }
            TMetric(label: "Sets", color: TrainingTint.done, icon: TrainingIcon.sets) { Text("\(figures.setCount)") }
            TMetric(label: "Volume", color: TrainingTint.load, icon: TrainingIcon.volume) {
                Text(Fmt.volume(figures.volumeKg, in: units))
            }
        }
        if session.hrAvg != nil || session.hrMax != nil || session.energyKcal != nil {
            HStack(alignment: .top) {
                if let avg = session.hrAvg {
                    TMetric(label: "Avg heart", color: TrainingTint.heart, icon: TrainingIcon.heart) { Text("\(Int(avg.rounded()))") }
                        .accessibilityLabel("Average heart rate \(Int(avg.rounded())) beats a minute")
                }
                if let peak = session.hrMax {
                    TMetric(label: "Peak heart", color: TrainingTint.heart, icon: "waveform.path.ecg") { Text("\(Int(peak.rounded()))") }
                        .accessibilityLabel("Peak heart rate \(Int(peak.rounded())) beats a minute")
                }
                if let energy = session.energyKcal {
                    TMetric(label: "Energy", icon: "flame.fill") { Text("\(Int(energy.rounded())) kcal") }
                }
            }
        } else if !client {
            TFigure(symbol: "heart.slash", text: "No heart rate was measured.", tint: Palette.dim, size: 11)
        }
    }
}

/// Where a finished session is kept. Every line is read from the store:
/// the server is named as holding it only once it has acknowledged every
/// record, and Health only when a workout was written.
struct SavedPanel: View {
    @ObservedObject var model: TrainingModel
    let sessionID: String

    var body: some View {
        let saved = model.saved(sessionID)
        TPanel(title: "Saved to", icon: TrainingIcon.saved) {
            SavedRow(place: "This \(HostApp.device)", state: "Saved", tint: TrainingTint.done, symbol: TrainingIcon.done)
            if !model.syncInApp {
                TRule()
                server(saved)
            }
            if saved.inHealth {
                TRule()
                SavedRow(place: "Apple Health", state: "Workout written", tint: TrainingTint.done, symbol: TrainingIcon.done)
            }
        }
    }

    private func server(_ saved: SessionSaved) -> SavedRow {
        if model.isDemo {
            return SavedRow(place: "Server", state: "Demo: not sent", tint: Palette.dim, symbol: "minus")
        }
        guard model.canSync else {
            return SavedRow(place: "Server", state: "None on this device", tint: Palette.dim, symbol: "minus")
        }
        guard model.settings.syncEnabled else {
            return SavedRow(place: "Server", state: "Sync is off", tint: Palette.dim, symbol: "minus")
        }
        if saved.refused {
            return SavedRow(place: "Server", state: "Refused: see Sync", tint: TrainingTint.caution, symbol: TrainingIcon.caution)
        }
        if saved.waiting > 0 {
            let records = "\(saved.waiting) \(saved.waiting == 1 ? "record" : "records")"
            return SavedRow(place: "Server", state: "Waiting, \(records)", tint: Palette.text, symbol: TrainingIcon.time)
        }
        if saved.onServer {
            return SavedRow(place: "Server", state: "Synced", tint: TrainingTint.done, symbol: TrainingIcon.done)
        }
        return SavedRow(place: "Server", state: "Not sent", tint: Palette.dim, symbol: "minus")
    }
}

private struct SavedRow: View {
    let place: String
    let state: String
    let tint: Color
    let symbol: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).font(TrainingStyle.icon(10, weight: .bold)).foregroundStyle(tint).frame(width: TrainingStyle.scaled(16))
                .accessibilityHidden(true)
            Text(place).font(TrainingStyle.body(13)).foregroundStyle(Palette.text)
            Spacer()
            TLabel(state, color: tint)
        }
        .frame(minHeight: TrainingStyle.scaled(34))
        .accessibilityElement(children: .combine)
    }
}

/// Heart rate over each set, as small bars: the solid part is the average
/// over the set, the pale part above it reaches the peak. Drawn only when
/// a workout session measured it; with nothing measured there is no panel.
struct HeartBySetPanel: View {
    let sets: [SetRecord]

    private struct Bar: Identifiable {
        let id: Int
        let avg: Double
        let peak: Double
        let warmup: Bool
    }

    var body: some View {
        let bars = sets.enumerated().compactMap { index, set in
            set.hrAvg.map { Bar(id: index + 1, avg: $0, peak: max($0, set.hrPeak ?? $0), warmup: set.kind == .warmup) }
        }
        if !bars.isEmpty {
            let low = (bars.map(\.avg).min() ?? 0) - 12
            let high = max((bars.map(\.peak).max() ?? 1), low + 1)
            let top = bars.max { $0.peak < $1.peak }
            TPanel(title: "Heart rate by set", icon: TrainingIcon.heart, trailing: "avg and peak", tint: TrainingTint.heart) {
                HStack(alignment: .bottom, spacing: 3) {
                    ForEach(bars) { bar in
                        VStack(spacing: 3) {
                            GeometryReader { geometry in
                                ZStack(alignment: .bottom) {
                                    Rectangle().fill(TrainingTint.heart.opacity(0.28))
                                        .frame(height: geometry.size.height * CGFloat((bar.peak - low) / (high - low)))
                                    Rectangle().fill(TrainingTint.heart.opacity(bar.warmup ? 0.55 : 1))
                                        .frame(height: geometry.size.height * CGFloat((bar.avg - low) / (high - low)))
                                }
                                .frame(maxHeight: .infinity, alignment: .bottom)
                            }
                            // The numbers crowd when there are many sets.
                            if bars.count <= 14 {
                                Text("\(bar.id)").font(TrainingStyle.label(8)).foregroundStyle(Palette.faint).lineLimit(TextSize.lines)
                            }
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .frame(height: TrainingStyle.scaled(72))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(
                    "Heart rate over \(bars.count) sets: averages from \(Int(bars.map(\.avg).min() ?? 0)) to \(Int(bars.map(\.avg).max() ?? 0)), highest peak \(Int(top?.peak ?? 0)) on set \(top?.id ?? 0)")
                HStack(spacing: 12) {
                    TFigure(symbol: "square.fill", text: "average", tint: TrainingTint.heart, size: 10)
                    TFigure(symbol: "square.fill", text: "peak", tint: TrainingTint.heart.opacity(0.45), size: 10)
                    Spacer()
                    if let top {
                        TFigure(symbol: "waveform.path.ecg", text: "\(Int(top.peak.rounded())) on set \(top.id)", tint: TrainingTint.heart, size: 10)
                    }
                }
                .accessibilityHidden(true)
            }
        }
    }
}

/// The last five weeks at a glance, the best lifts, and the sessions.
struct HistoryView: View {
    @ObservedObject var model: TrainingModel
    @State private var shown = 12
    @State private var allLifts = false

    var body: some View {
        VStack(spacing: 8) {
            TScreenHeader(title: "History", onBack: model.back)
            TScreen {
                let days = TrainingCalendar.days(weeks: 5, now: model.clock, in: model.snapshot)
                let figures = TrainingCalendar.figures(days, in: model.snapshot)
                TPanel(title: "Five weeks", icon: TrainingIcon.history) {
                    HStack(alignment: .top) {
                        TMetric(label: "Sessions", color: TrainingTint.load, icon: TrainingIcon.session) { Text("\(figures.sessions)") }
                        TMetric(label: "Per week", icon: "chart.line.uptrend.xyaxis") {
                            Text(String(format: "%.1f", figures.perWeek))
                        }
                        // Only when weekdays are pinned: the rotation
                        // alone names no day that could be missed.
                        if let missed = figures.missed {
                            TMetric(
                                label: "Missed", color: missed > 0 ? TrainingTint.caution : TrainingTint.done,
                                icon: missed > 0 ? TrainingIcon.caution : TrainingIcon.done
                            ) { Text("\(missed)") }
                        }
                    }
                    HStack(spacing: 6) {
                        ForEach(days.prefix(7)) { day in
                            TLabel(Self.letter(day.date), color: Palette.faint, size: 9).frame(maxWidth: .infinity)
                        }
                    }
                    .accessibilityHidden(true)
                    VStack(spacing: 6) {
                        ForEach(0..<(days.count / 7), id: \.self) { week in
                            HStack(spacing: 6) {
                                ForEach(days[(week * 7)..<(week * 7 + 7)]) { day in
                                    DayCell(day: day) {
                                        if let id = day.sessionIDs.last { model.open(.sessionDetail(sessionID: id)) }
                                    }
                                }
                            }
                        }
                    }
                }

                let bests = Records.bestOneRMs(in: model.snapshot)
                TPanel(
                    title: "Estimated 1RM", icon: TrainingIcon.record, trailing: bests.isEmpty ? nil : "best of each exercise",
                    tint: TrainingTint.record
                ) {
                    if bests.isEmpty {
                        Text("No work sets of ten reps or fewer yet.").font(TrainingStyle.body(12)).foregroundStyle(Palette.dim)
                    }
                    VStack(spacing: 0) {
                        ForEach(Array(bests.prefix(allLifts ? bests.count : 5).enumerated()), id: \.element.id) { index, pr in
                            if index > 0 { TRule() }
                            TRow(
                                title: model.snapshot.exerciseName(pr.exerciseID),
                                detail: "\(pr.reps ?? 0) \(pr.reps == 1 ? "rep" : "reps"), \(Fmt.day(pr.at))",
                                value: Fmt.weight((pr.value * 10).rounded() / 10, pr.unit),
                                icon: TrainingIcon.equipment(model.snapshot.exercise(pr.exerciseID)?.equipment ?? .other),
                                iconTint: TrainingTint.record, valueTint: TrainingTint.record
                            ) { model.open(.exerciseDetail(exerciseID: pr.exerciseID)) }
                            .accessibilityHint("Opens the exercise's history")
                        }
                    }
                    if bests.count > 5, !allLifts {
                        TButton("Show all \(bests.count)", tint: Palette.dim, wide: true) { allLifts = true }
                    }
                }

                let sessions = model.snapshot.finished
                TPanel(title: "Sessions", icon: TrainingIcon.session, trailing: "\(sessions.count)") {
                    if sessions.isEmpty {
                        Text("No finished session yet.").font(TrainingStyle.body(12)).foregroundStyle(Palette.dim)
                    }
                    VStack(spacing: 0) {
                        ForEach(Array(sessions.prefix(shown).enumerated()), id: \.element.id) { index, session in
                            if index > 0 { TRule() }
                            SessionRow(model: model, session: session)
                        }
                    }
                    if sessions.count > shown {
                        TButton("Show more", tint: Palette.dim, wide: true) { shown += 24 }
                    }
                }
            }
        }
    }

    static func letter(_ date: Date) -> String {
        ["S", "M", "T", "W", "T", "F", "S"][Calendar.current.component(.weekday, from: date) - 1]
    }
}

struct SessionRow: View {
    @ObservedObject var model: TrainingModel
    let session: SessionRecord

    var body: some View {
        let sets = model.snapshot.sets(in: session.id)
        let volume = Records.volumeKg(sessionID: session.id, in: model.snapshot)
        let records = Records.events(sessionID: session.id, in: model.snapshot).count
        TRow(
            title: model.snapshot.routine(session.routineID)?.name ?? "Open session",
            detail: "\(Fmt.day(session.started)), \(sets.count) sets, \(Fmt.volume(volume, in: model.settings.units))",
            value: session.ended.map { Fmt.duration(Int($0.timeIntervalSince(session.started))) },
            icon: session.device == .imported ? "square.and.arrow.down" : TrainingIcon.session,
            badge: records > 0 ? "\(records) PR" : nil, badgeTint: TrainingTint.record, badgeIcon: TrainingIcon.record
        ) { model.open(.sessionDetail(sessionID: session.id)) }
    }
}

/// One session, set by set. Any set can be corrected or removed here, a
/// set or an exercise that was never logged can be added, and its times,
/// its routine and the note can be changed.
struct SessionDetailView: View {
    @ObservedObject var model: TrainingModel
    let sessionID: String

    @State private var editing: String?
    @State private var picking = false
    @State private var confirmingRemoval = false
    @State private var note = ""
    @State private var loaded = false

    /// The session that is running is changed on its own screen.
    private var isRunning: Bool { model.plan?.sessionID == sessionID }

    var body: some View {
        ZStack {
            VStack(spacing: 8) {
                TScreenHeader(title: "Session", onBack: model.back)
                if let figures = SessionFigures(sessionID, in: model.snapshot, now: model.clock) {
                    TScreen {
                        TPanel(
                            title: model.snapshot.routine(figures.session.routineID)?.name ?? "Open session",
                            icon: TrainingIcon.session, trailing: Fmt.day(figures.session.started)
                        ) {
                            SessionMetrics(figures: figures, units: model.settings.units, client: model.isClient)
                            if figures.session.device == .imported {
                                TBadge("Imported", tint: Palette.dim, icon: "square.and.arrow.down")
                            }
                        }
                        if !model.isClient { ContinueButton(model: model, sessionID: sessionID) }
                        if !isRunning, !model.isClient, figures.session.isFinished {
                            SessionWhenPanel(model: model, session: figures.session)
                        }
                        ForEach(Array(figures.groups.enumerated()), id: \.offset) { _, group in
                            TPanel(
                                title: model.snapshot.exerciseName(group.exerciseID),
                                icon: TrainingIcon.equipment(model.snapshot.exercise(group.exerciseID)?.equipment ?? .other),
                                trailing: model.isClient ? nil : "tap a set to edit"
                            ) {
                                VStack(spacing: 0) {
                                    ForEach(Array(group.sets.enumerated()), id: \.element.id) { index, set in
                                        if index > 0 { TRule() }
                                        LoggedSetRow(set: set, number: group.sets[...index].filter { $0.kind != .warmup }.count) {
                                            editing = set.id
                                        }
                                        .disabled(model.isClient)
                                    }
                                }
                                HStack(spacing: 6) {
                                    if !isRunning, !model.isClient {
                                        TButton("Add set", tint: Palette.dim, wide: true, icon: "plus") {
                                            editing = model.addSet(toSession: sessionID, exerciseID: group.exerciseID)?.id
                                        }
                                    }
                                    TButton("History", tint: Palette.dim, wide: true, icon: TrainingIcon.history) {
                                        model.open(.exerciseDetail(exerciseID: group.exerciseID))
                                    }
                                }
                            }
                        }
                        if figures.groups.isEmpty {
                            Text("Every set of this session was removed.").font(TrainingStyle.body(12)).foregroundStyle(Palette.dim)
                        }
                        if !isRunning, !model.isClient {
                            TButton("Add exercise", tint: Palette.dim, wide: true, icon: "plus") { picking = true }
                            TPanel(title: "Note", icon: TrainingIcon.note) {
                                TField(label: "", placeholder: "How it went", text: $note, multiline: true)
                                    .onChange(of: note) { model.setNote(note, sessionID: sessionID) }
                            }
                            SavedPanel(model: model, sessionID: sessionID)
                            if confirmingRemoval {
                                TPanel(title: "Remove this session?", icon: TrainingIcon.caution, tint: TrainingTint.danger) {
                                    Text("The session and its \(figures.setCount) \(figures.setCount == 1 ? "set" : "sets") are removed here\(model.hasServer ? " and on your server" : ""), with its workout in Health. This cannot be undone.")
                                        .font(TrainingStyle.body(12)).foregroundStyle(Palette.dim)
                                        .fixedSize(horizontal: false, vertical: true)
                                    HStack(spacing: 10) {
                                        TButton("Keep it", tint: Palette.dim, wide: true) { confirmingRemoval = false }
                                        TButton("Remove", tint: TrainingTint.danger, prominent: true, wide: true, icon: TrainingIcon.danger) {
                                            model.removeSession(sessionID)
                                        }
                                    }
                                }
                            } else {
                                TButton("Remove session", tint: TrainingTint.danger, wide: true, icon: TrainingIcon.danger) {
                                    confirmingRemoval = true
                                }
                            }
                        } else if !figures.session.note.isEmpty {
                            Text(figures.session.note).font(TrainingStyle.body(12)).foregroundStyle(Palette.dim)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .onAppear {
                        guard !loaded else { return }
                        loaded = true
                        note = figures.session.note
                    }
                } else {
                    Text("This session is no longer here.").font(TrainingStyle.body(13)).foregroundStyle(Palette.dim)
                }
            }
            if let editing, let set = model.snapshot.sets.first(where: { $0.id == editing }) {
                SetEditor(model: model, set: set) { self.editing = nil }
            }
            if picking {
                // A new exercise in a past session starts with one set,
                // opened at once to be corrected.
                ExercisePicker(
                    model: model, title: "Add exercise", inUse: model.snapshot.setsByExercise(in: sessionID).map(\.exerciseID),
                    onClose: { picking = false }
                ) { exercise in
                    picking = false
                    editing = model.addSet(toSession: sessionID, exerciseID: exercise.id)?.id
                }
            }
        }
        .animation(.easeInOut(duration: 0.15), value: editing)
        .animation(.easeInOut(duration: 0.15), value: picking)
    }
}

/// When a finished session began and ended and the routine it counts
/// under, with a way to put them right after the fact: a session ended
/// hours late, or started under the wrong routine. Nothing is written
/// until Save, and Cancel leaves the session as it was.
struct SessionWhenPanel: View {
    @ObservedObject var model: TrainingModel
    let session: SessionRecord

    @State private var editing = false
    @State private var started = Date()
    @State private var ended = Date()
    @State private var routineID: String?
    @State private var pickingRoutine = false
    /// Why the last Save did nothing.
    @State private var refusal: String?

    var body: some View {
        TPanel(title: "When", icon: TrainingIcon.time, trailing: editing ? "not saved yet" : nil) {
            if editing {
                editor
            } else {
                TFigure(symbol: TrainingIcon.history, text: Self.span(session.started, session.ended ?? session.started), tint: Palette.text)
                TFigure(
                    symbol: TrainingIcon.programme, text: model.snapshot.routine(session.routineID)?.name ?? "No routine",
                    tint: session.routineID == nil ? Palette.dim : Palette.text)
                TButton("Change times or routine", tint: Palette.dim, wide: true, icon: "pencil") { begin() }
            }
        }
    }

    /// "Mon 2 Mar, 18:05 to 19:10"; the end's day too when it is another.
    static func span(_ started: Date, _ ended: Date) -> String {
        let sameDay = Calendar.current.isDate(started, inSameDayAs: ended)
        return "\(Fmt.day(started)), \(Fmt.time(started)) to \(sameDay ? "" : "\(Fmt.day(ended)), ")\(Fmt.time(ended))"
    }

    private func begin() {
        started = session.started
        ended = session.ended ?? session.started
        routineID = session.routineID
        refusal = nil
        pickingRoutine = false
        editing = true
    }

    private var changed: Bool {
        started != session.started || ended != session.ended || routineID != session.routineID
    }

    @ViewBuilder
    private var editor: some View {
        let problem = SessionEdit.problem(started: started, ended: ended, now: model.clock)
        let sameDay = Calendar.current.isDate(started, inSameDayAs: ended)
        // The day moves the whole session; each time moves on its own.
        TStepper(label: "Day", value: Fmt.day(started), size: 32, onMinus: { moveDay(-1) }, onPlus: { moveDay(1) })
        HStack(alignment: .bottom, spacing: 10) {
            TStepper(
                label: "Started", value: Fmt.time(started), size: 32,
                onMinus: { started = SessionEdit.step(started, by: -1) }, onPlus: { started = SessionEdit.step(started, by: 1) })
            TStepper(
                label: "Ended", value: Fmt.time(ended), unit: sameDay ? nil : Fmt.day(ended), size: 32,
                onMinus: { ended = SessionEdit.step(ended, by: -1) }, onPlus: { ended = SessionEdit.step(ended, by: 1) })
        }
        if let problem {
            TFigure(symbol: TrainingIcon.caution, text: problem, tint: TrainingTint.caution, size: 11)
        } else {
            TFigure(symbol: TrainingIcon.time, text: "Lasts \(Fmt.duration(Int(ended.timeIntervalSince(started))))", tint: Palette.dim, size: 11)
        }

        TLabel("Routine", size: 9)
        TRow(
            title: model.snapshot.routine(routineID)?.name ?? "No routine", value: pickingRoutine ? "close" : "change",
            tint: routineID == nil ? Palette.dim : Palette.text, icon: TrainingIcon.programme, chevron: false
        ) { pickingRoutine.toggle() }
        .accessibilityHint(pickingRoutine ? "Closes the routines" : "Opens the routines to choose from")
        if pickingRoutine {
            VStack(spacing: 6) {
                choice("No routine", id: nil)
                ForEach(offered) { routine in choice(routine.name, id: routine.id) }
            }
        }

        if let refusal {
            TFigure(symbol: TrainingIcon.caution, text: refusal, tint: TrainingTint.caution, size: 11)
        }
        Text(note).font(TrainingStyle.body(11)).foregroundStyle(Palette.faint)
            .fixedSize(horizontal: false, vertical: true)
        HStack(spacing: 8) {
            TButton("Cancel", tint: Palette.dim, wide: true) { editing = false }
            TButton("Save", prominent: changed && problem == nil, wide: true, icon: TrainingIcon.done) { save() }
                .disabled(!changed || problem != nil)
        }
    }

    /// What a change here does not reach, said before it is made.
    private var note: String {
        var text = "A new start moves the sets with it, so a record keeps to the session's day."
        if model.saved(session.id).inHealth { text += " The workout in Apple Health keeps the times it was written with." }
        return text
    }

    /// The routines a session can be counted under: every one that is not
    /// archived, and the session's own even when it is.
    private var offered: [Routine] {
        model.snapshot.routines
            .filter { !$0.archived || $0.id == session.routineID }
            .sorted { $0.name < $1.name }
    }

    private func choice(_ name: String, id: String?) -> some View {
        let chosen = id == routineID
        return TButton(name, tint: chosen ? TrainingTint.load : Palette.dim, prominent: chosen, wide: true, icon: chosen ? TrainingIcon.done : nil) {
            routineID = id
            pickingRoutine = false
        }
        .accessibilityLabel("\(name)\(chosen ? ", chosen" : "")")
    }

    private func moveDay(_ days: Int) {
        let calendar = Calendar.current
        started = calendar.date(byAdding: .day, value: days, to: started) ?? started
        ended = calendar.date(byAdding: .day, value: days, to: ended) ?? ended
    }

    private func save() {
        refusal = model.editSession(session.id, started: started, ended: ended, routineID: routineID)
        if refusal == nil { editing = false }
    }
}

/// A logged set in a past session: its number (a flame for a warm-up),
/// its figures, and what was measured or said of it.
struct LoggedSetRow: View {
    let set: SetRecord
    /// The set's place among those that are not warm-ups, from 1.
    let number: Int
    let action: () -> Void

    var body: some View {
        let warmup = set.kind == .warmup
        let tint = TrainingTint.set(set.kind)
        let timed = set.seconds != nil && set.reps == nil
        let figures = "\(Fmt.set(set))\(timed ? "" : " \(set.unit.rawValue)")"
        Button(action: action) {
            HStack(spacing: 10) {
                Group {
                    if warmup {
                        Image(systemName: TrainingIcon.warmup).font(TrainingStyle.icon(11))
                    } else {
                        Text("\(number)").font(TrainingStyle.label(11))
                    }
                }
                .foregroundStyle(tint)
                .frame(width: TrainingStyle.scaled(24), height: TrainingStyle.scaled(24))
                .background(Chamfer(cut: 5).fill(tint.opacity(0.08)))
                .overlay(Chamfer(cut: 5).strokeBorder(tint.opacity(0.6), lineWidth: 1))
                Text(figures).font(TrainingStyle.mono(14)).foregroundStyle(warmup ? Palette.dim : Palette.text).monospacedDigit()
                    .lineLimit(TextSize.lines)
                if set.kind == .drop || set.kind == .failure { TBadge(set.kind.label, tint: TrainingTint.load) }
                Spacer(minLength: 6)
                if let heart = set.hrAvg {
                    TFigure(symbol: TrainingIcon.heart, text: "\(Int(heart.rounded()))", tint: TrainingTint.heart, size: 11)
                }
                if let rpe = Fmt.rpe(set.rpe) { TBadge(rpe, tint: TrainingTint.effort, icon: TrainingIcon.effort) }
                Image(systemName: "chevron.right").font(TrainingStyle.icon(10)).foregroundStyle(Palette.faint)
            }
            .padding(.vertical, TextSize.rowPadding).frame(minHeight: TrainingStyle.minTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            "\(warmup ? "Warm-up" : "Set \(number)"), \(figures)\(Fmt.rpe(set.rpe).map { ", \($0)" } ?? "")\(set.hrAvg.map { ", heart rate \(Int($0.rounded()))" } ?? "")")
        .accessibilityHint("Opens the set to correct or remove it")
        .accessibilityAddTraits(.isButton)
    }
}

/// One exercise over time: the estimated maximum, its records, and every
/// session it was done in.
struct ExerciseDetailView: View {
    @ObservedObject var model: TrainingModel
    let exerciseID: String

    var body: some View {
        let exercise = model.snapshot.exercise(exerciseID)
        let unit = model.settings.units
        let series = Records.oneRMSeries(exerciseID: exerciseID, in: model.snapshot, unit: unit)
        let records = Records.records(exerciseID: exerciseID, in: model.snapshot)
        VStack(spacing: 8) {
            TScreenHeader(title: exercise?.name ?? "Exercise", onBack: model.back) {
                if !model.isClient {
                    TButton("Edit", tint: Palette.dim, icon: "pencil") { model.open(.exerciseEditor(exerciseID: exerciseID)) }
                }
            }
            TScreen {
                TEditColumns(model: model) {
                    if let exercise {
                        HStack(spacing: 6) {
                            TBadge(exercise.equipment.label, tint: TrainingTint.load, icon: TrainingIcon.equipment(exercise.equipment))
                            ForEach(exercise.muscles.prefix(3), id: \.self) { TBadge($0, tint: Palette.dim) }
                            if exercise.archived { TBadge("Archived", tint: Palette.dim, icon: "archivebox") }
                            Spacer(minLength: 0)
                        }
                        if let move = exercise.drawing { MovementPanel(move: move) }
                }
                } trailing: {
                // Below the fold, made once scrolled to. The figure's panel
                // is not: whether it plays is its own to remember.
                LazyVStack(alignment: .leading, spacing: 12) {
                    TPanel(
                        title: "Estimated 1RM", icon: TrainingIcon.record,
                        trailing: series.last.map { Fmt.weight(($0.value * 10).rounded() / 10, unit) }, tint: TrainingTint.record
                    ) {
                        if series.count < 2 {
                            Text(series.isEmpty ? "No work sets of ten reps or fewer yet." : "One session so far. The line starts with the second.")
                                .font(TrainingStyle.body(12)).foregroundStyle(Palette.dim)
                                .frame(maxWidth: .infinity, minHeight: TrainingStyle.scaled(80), alignment: .leading)
                        } else {
                            OneRMChart(series: series)
                        }
                    }

                    TPanel(title: "Records", icon: TrainingIcon.record, tint: TrainingTint.record) {
                        if records.isEmpty {
                            Text("None yet.").font(TrainingStyle.body(12)).foregroundStyle(Palette.dim)
                        } else {
                            VStack(spacing: 0) {
                                ForEach(Array([records.heaviest, records.best1RM, records.volume].compactMap { $0 }.enumerated()), id: \.offset) { index, pr in
                                    if index > 0 { TRule() }
                                    PRRow(pr: pr, name: "", showName: false) { model.open(.sessionDetail(sessionID: pr.sessionID)) }
                                }
                            }
                            if !records.repsAtWeight.isEmpty {
                                TLabel("Most reps at each weight", size: 9).padding(.top, 4)
                                VStack(spacing: 0) {
                                    ForEach(Array(records.repsAtWeight.prefix(6).enumerated()), id: \.offset) { index, pr in
                                        if index > 0 { TRule() }
                                        HStack {
                                            Text(Fmt.weight(pr.value, pr.unit)).font(TrainingStyle.mono(13)).foregroundStyle(TrainingTint.load)
                                            Spacer()
                                            Text("\(pr.reps ?? 0) reps").font(TrainingStyle.mono(13)).foregroundStyle(TrainingTint.record)
                                            Text(Fmt.day(pr.at)).font(TrainingStyle.mono(10)).foregroundStyle(Palette.faint)
                                                .frame(width: TrainingStyle.scaled(84), alignment: .trailing)
                                        }
                                        .frame(minHeight: TrainingStyle.scaled(30))
                                        .accessibilityElement(children: .combine)
                                    }
                                }
                            }
                        }
                    }

                    let past = pastSessions
                    TPanel(title: "Past sessions", icon: TrainingIcon.history, trailing: "\(past.count)") {
                        if past.isEmpty {
                            Text("Not done yet.").font(TrainingStyle.body(12)).foregroundStyle(Palette.dim)
                        }
                        VStack(spacing: 0) {
                            ForEach(Array(past.prefix(20).enumerated()), id: \.offset) { index, entry in
                                if index > 0 { TRule() }
                                TRow(title: Fmt.day(entry.session.started), detail: SessionFigures.line(entry.sets)) {
                                    model.open(.sessionDetail(sessionID: entry.session.id))
                                }
                            }
                        }
                    }
                }
                }
            }
        }
    }

    private var pastSessions: [(session: SessionRecord, sets: [SetRecord])] {
        var groups: [String: [SetRecord]] = [:]
        for set in model.snapshot.sets where set.exerciseID == exerciseID && set.counts {
            groups[set.sessionID, default: []].append(set)
        }
        return groups.compactMap { id, sets in
            model.snapshot.session(id).map { ($0, sets.sorted { $0.ord < $1.ord }) }
        }
        .sorted { $0.session.started > $1.session.started }
    }
}

/// The estimated one-rep maximum, a session at a point.
struct OneRMChart: View {
    let series: [OneRMPoint]

    var body: some View {
        let values = series.map(\.value)
        let low = (values.min() ?? 0) * 0.97
        let high = (values.max() ?? 1) * 1.02
        Chart(series) { point in
            LineMark(x: .value("Date", point.at), y: .value("Est 1RM", point.value))
                .foregroundStyle(TrainingTint.record)
                .interpolationMethod(.linear)
            PointMark(x: .value("Date", point.at), y: .value("Est 1RM", point.value))
                .foregroundStyle(TrainingTint.record)
                .symbolSize(18)
        }
        .chartYScale(domain: low...high)
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine().foregroundStyle(Palette.line.opacity(0.5))
                AxisValueLabel(format: .dateTime.day().month(.abbreviated))
                    .foregroundStyle(Palette.dim)
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine().foregroundStyle(Palette.line.opacity(0.5))
                AxisValueLabel().foregroundStyle(Palette.dim)
            }
        }
        .frame(height: 170)
        .accessibilityLabel("Estimated one-rep maximum over \(series.count) sessions")
    }
}
