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
            TScreenHeader(title: "Summary", backLabel: "Training", onBack: close)
            if let figures = SessionFigures(sessionID, in: model.snapshot, now: model.clock) {
                TScreen {
                    TPanel(title: model.snapshot.routine(figures.session.routineID)?.name ?? "Open session", trailing: Fmt.day(figures.session.started), tint: Palette.ok) {
                        HStack(alignment: .top) {
                            TMetric(label: "Duration") { Text(Fmt.clock(figures.seconds)) }
                            TMetric(label: "Sets") { Text("\(figures.setCount)") }
                        }
                        HStack(alignment: .top) {
                            TMetric(label: "Volume") { Text(Fmt.volume(figures.volumeKg, in: model.settings.units)) }
                            TMetric(label: "Heart", color: Palette.dim) {
                                Text(figures.session.hrAvg.map { "\(Int($0)) avg" } ?? "--")
                            }
                        }
                    }

                    let records = Records.events(sessionID: sessionID, in: model.snapshot)
                    TPanel(title: "PRs hit", trailing: records.isEmpty ? nil : "\(records.count)", tint: Palette.ok) {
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

                    TPanel(title: "Exercises", trailing: "\(figures.groups.count)") {
                        VStack(spacing: 0) {
                            ForEach(Array(figures.groups.enumerated()), id: \.offset) { index, group in
                                if index > 0 { TRule() }
                                TRow(
                                    title: model.snapshot.exerciseName(group.exerciseID), detail: SessionFigures.line(group.sets),
                                    value: "\(group.sets.count)"
                                ) { model.open(.exerciseDetail(exerciseID: group.exerciseID)) }
                            }
                        }
                    }

                    HeartBySetPanel(sets: figures.groups.flatMap(\.sets))

                    TPanel(title: "Note") {
                        TField(label: "", placeholder: "How it went", text: $note, multiline: true)
                            .onChange(of: note) { model.setNote(note, sessionID: sessionID) }
                    }

                    TPanel(title: "Saved to") {
                        SavedRow(place: "This iPhone", state: "Saved", tint: Palette.ok, symbol: "checkmark")
                        TRule()
                        // Nothing sends the outbox yet.
                        SavedRow(place: "Server", state: "Waiting", tint: Palette.warn, symbol: "clock")
                        TRule()
                        SavedRow(place: "Health", state: "Not yet", tint: Palette.dim, symbol: "minus")
                    }

                    TButton("Edit sets", tint: Palette.dim, wide: true) { model.open(.sessionDetail(sessionID: sessionID)) }
                    TButton("Done", prominent: true, big: true, action: close)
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
    }

    private func close() {
        if model.path.count > 1 { model.back() } else { model.home() }
    }
}

private struct SavedRow: View {
    let place: String
    let state: String
    let tint: Color
    let symbol: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 10, weight: .bold)).foregroundStyle(tint).frame(width: 16)
                .accessibilityHidden(true)
            Text(place).font(TrainingStyle.body(13)).foregroundStyle(Palette.text)
            Spacer()
            TLabel(state, color: tint)
        }
        .frame(minHeight: 34)
        .accessibilityElement(children: .combine)
    }
}

/// Heart rate over each set. Empty until a workout session measures it.
struct HeartBySetPanel: View {
    let sets: [SetRecord]

    var body: some View {
        let measured = sets.enumerated().compactMap { index, set in set.hrAvg.map { (index + 1, $0, set.hrPeak ?? $0) } }
        TPanel(title: "Heart rate by set") {
            if measured.isEmpty {
                VStack(spacing: 6) {
                    HStack(alignment: .bottom, spacing: 5) {
                        ForEach(0..<max(4, min(sets.count, 16)), id: \.self) { _ in
                            Rectangle().fill(Palette.line.opacity(0.5)).frame(height: 6)
                        }
                    }
                    .frame(height: 40, alignment: .bottom)
                    .accessibilityHidden(true)
                    Text("No heart rate was measured for this session.")
                        .font(TrainingStyle.body(11)).foregroundStyle(Palette.dim)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                Chart(measured, id: \.0) { point in
                    BarMark(x: .value("Set", "\(point.0)"), yStart: .value("Average", point.1), yEnd: .value("Peak", point.2))
                        .foregroundStyle(Palette.crit)
                }
                .frame(height: 120)
            }
        }
    }
}

/// The last five weeks at a glance, and the sessions in them.
struct HistoryView: View {
    @ObservedObject var model: TrainingModel
    @State private var shown = 12

    var body: some View {
        VStack(spacing: 8) {
            TScreenHeader(title: "History", onBack: model.back)
            TScreen {
                let days = TrainingCalendar.days(weeks: 5, now: model.clock, in: model.snapshot)
                let count = days.reduce(0) { $0 + $1.sessionIDs.count }
                TPanel(title: "Five weeks", trailing: "\(count) sessions") {
                    HStack(spacing: 6) {
                        ForEach(days.prefix(7)) { day in
                            TLabel(Self.letter(day.date), color: Palette.faint, size: 9).frame(maxWidth: .infinity)
                        }
                    }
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

                let sessions = model.snapshot.finished
                TPanel(title: "Sessions", trailing: "\(sessions.count)") {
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
        TRow(
            title: model.snapshot.routine(session.routineID)?.name ?? "Open session",
            detail: "\(Fmt.day(session.started)), \(sets.count) sets, \(Fmt.volume(volume, in: model.settings.units))",
            value: session.ended.map { Fmt.duration(Int($0.timeIntervalSince(session.started))) }
        ) { model.open(.sessionDetail(sessionID: session.id)) }
    }
}

/// One session, set by set. Any set can be corrected or removed here.
struct SessionDetailView: View {
    @ObservedObject var model: TrainingModel
    let sessionID: String

    @State private var editing: String?
    @State private var confirmingRemoval = false

    var body: some View {
        ZStack {
            VStack(spacing: 8) {
                TScreenHeader(title: "Session", onBack: model.back)
                if let figures = SessionFigures(sessionID, in: model.snapshot, now: model.clock) {
                    TScreen {
                        TPanel(title: model.snapshot.routine(figures.session.routineID)?.name ?? "Open session", trailing: Fmt.day(figures.session.started)) {
                            HStack(alignment: .top) {
                                TMetric(label: "Duration") { Text(Fmt.clock(figures.seconds)) }
                                TMetric(label: "Sets") { Text("\(figures.setCount)") }
                                TMetric(label: "Volume") { Text(Fmt.volume(figures.volumeKg, in: model.settings.units)) }
                            }
                            if figures.session.device == .imported {
                                TLabel("Imported", color: Palette.faint, size: 9)
                            }
                            if !figures.session.note.isEmpty {
                                Text(figures.session.note).font(TrainingStyle.body(12)).foregroundStyle(Palette.dim)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        ForEach(Array(figures.groups.enumerated()), id: \.offset) { _, group in
                            TPanel(title: model.snapshot.exerciseName(group.exerciseID), trailing: "tap a set to edit") {
                                VStack(spacing: 0) {
                                    ForEach(Array(group.sets.enumerated()), id: \.element.id) { index, set in
                                        if index > 0 { TRule() }
                                        TRow(
                                            title: "\(set.kind == .warmup ? "W" : "\(index + 1)")   \(Fmt.set(set))\(set.seconds != nil && set.reps == nil ? "" : " \(set.unit.rawValue)")",
                                            value: Fmt.rpe(set.rpe)
                                        ) { editing = set.id }
                                    }
                                }
                                TButton("Exercise history", tint: Palette.dim, wide: true) {
                                    model.open(.exerciseDetail(exerciseID: group.exerciseID))
                                }
                            }
                        }
                        if figures.groups.isEmpty {
                            Text("Every set of this session was removed.").font(TrainingStyle.body(12)).foregroundStyle(Palette.dim)
                        }
                        if model.plan?.sessionID != sessionID {
                            if confirmingRemoval {
                                TPanel(title: "Remove this session?", tint: Palette.warn) {
                                    Text("The session and its \(figures.setCount) \(figures.setCount == 1 ? "set" : "sets") are removed here\(model.canSync ? " and on your server" : ""). This cannot be undone.")
                                        .font(TrainingStyle.body(12)).foregroundStyle(Palette.dim)
                                        .fixedSize(horizontal: false, vertical: true)
                                    HStack(spacing: 10) {
                                        TButton("Keep it", tint: Palette.dim, wide: true) { confirmingRemoval = false }
                                        TButton("Remove", tint: Palette.warn, prominent: true, wide: true) { model.removeSession(sessionID) }
                                    }
                                }
                            } else {
                                TButton("Remove session", tint: Palette.dim, wide: true) { confirmingRemoval = true }
                            }
                        }
                    }
                } else {
                    Text("This session is no longer here.").font(TrainingStyle.body(13)).foregroundStyle(Palette.dim)
                }
            }
            if let editing, let set = model.snapshot.sets.first(where: { $0.id == editing }) {
                SetEditor(model: model, set: set) { self.editing = nil }
            }
        }
        .animation(.easeInOut(duration: 0.15), value: editing)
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
                TButton("Edit", tint: Palette.dim) { model.open(.exerciseEditor(exerciseID: exerciseID)) }
            }
            TScreen {
                TPanel(title: "Estimated 1RM", trailing: series.last.map { Fmt.weight(($0.value * 10).rounded() / 10, unit) }) {
                    if series.count < 2 {
                        Text(series.isEmpty ? "No work sets of ten reps or fewer yet." : "One session so far. The line starts with the second.")
                            .font(TrainingStyle.body(12)).foregroundStyle(Palette.dim)
                            .frame(maxWidth: .infinity, minHeight: 80, alignment: .leading)
                    } else {
                        OneRMChart(series: series)
                    }
                }

                TPanel(title: "Records", tint: Palette.ok) {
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
                                        Text(Fmt.weight(pr.value, pr.unit)).font(TrainingStyle.mono(13)).foregroundStyle(Palette.text)
                                        Spacer()
                                        Text("\(pr.reps ?? 0) reps").font(TrainingStyle.mono(13)).foregroundStyle(Palette.ok)
                                        Text(Fmt.day(pr.at)).font(TrainingStyle.mono(10)).foregroundStyle(Palette.faint)
                                            .frame(width: 84, alignment: .trailing)
                                    }
                                    .frame(minHeight: 30)
                                }
                            }
                        }
                    }
                }

                let past = pastSessions
                TPanel(title: "Past sessions", trailing: "\(past.count)") {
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
                .foregroundStyle(Palette.accent)
                .interpolationMethod(.linear)
            PointMark(x: .value("Date", point.at), y: .value("Est 1RM", point.value))
                .foregroundStyle(Palette.accent)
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
