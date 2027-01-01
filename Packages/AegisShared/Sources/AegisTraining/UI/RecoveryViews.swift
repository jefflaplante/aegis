import AegisAnatomy
import AegisDesign
import SwiftUI

// How recovered each muscle group is (`MuscleRecovery`), always as an
// estimate and always with an hourglass.

/// How long a muscle still needs.
struct RecoveryLine: View {
    let text: String
    let nearly: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Image(systemName: TrainingIcon.recovery).font(TrainingStyle.icon(8)).accessibilityHidden(true)
            Text(text).font(TrainingStyle.mono(10)).fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(nearly ? Palette.dim : TrainingTint.recovering)
    }
}

/// Before the next session: whether what it is for has recovered.
struct RoutineReady: View {
    let held: [MuscleRecovery.Muscle]

    init?(_ routine: Routine, _ recovery: MuscleRecovery, in snapshot: TrainingSnapshot) {
        guard let held = recovery.heldUp(routine, in: snapshot) else { return nil }
        self.held = held
    }

    var text: String {
        guard let first = held.first else { return "Its main muscles are ready" }
        let names = held.map(\.group)
        let list = names.count > 1 ? names.dropLast().joined(separator: ", ") + " and " + names.last! : first.group
        return "\(first.hours) until fully recovered: \(list)"
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: held.isEmpty ? TrainingIcon.done : TrainingIcon.recovery).font(TrainingStyle.icon(10)).accessibilityHidden(true)
            Text(text).font(TrainingStyle.mono(11)).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Image(systemName: "chevron.right").font(TrainingStyle.icon(10)).foregroundStyle(Palette.dim).accessibilityHidden(true)
        }
        .foregroundStyle(held.isEmpty ? TrainingTint.done : held[0].isNearly ? Palette.dim : TrainingTint.recovering)
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }
}

/// Every muscle group: what is still recovering, and what is ready.
struct RecoveryView: View {
    @ObservedObject var model: TrainingModel

    var body: some View {
        VStack(spacing: 8) {
            TScreenHeader(title: "Recovery", onBack: model.back)
            TScreen {
                // The hours run down while the screen stays open.
                TimelineView(.periodic(from: .now, by: 60)) { _ in
                    VStack(alignment: .leading, spacing: 12) { content(model.recovery) }
                }
            }
        }
    }

    @ViewBuilder
    private func content(_ recovery: MuscleRecovery?) -> some View {
        let muscles = recovery?.muscles ?? []
        let waiting = muscles.filter { !$0.isReady }, ready = muscles.filter(\.isReady)
        if muscles.isEmpty {
            TPanel(title: "Recovery", icon: TrainingIcon.recovery) { note("No sets in the last five weeks to estimate from.") }
        }
        if !waiting.isEmpty {
            TPanel(title: "Still recovering", icon: TrainingIcon.recovery, trailing: "\(waiting.count) of \(muscles.count)", tint: TrainingTint.recovering) { rows(waiting) }
        }
        if !ready.isEmpty {
            TPanel(title: "Ready", icon: TrainingIcon.done, trailing: "\(ready.count) of \(muscles.count)", tint: TrainingTint.done) { rows(ready) }
        }
        if let unknown = recovery?.unknown, !unknown.isEmpty {
            TPanel(title: "Not counted", icon: TrainingIcon.exercise, tint: Palette.dim) {
                note("No muscles are set for these, so their sets are not in the estimate. Set them on the exercise's own screen.")
                VStack(spacing: 0) {
                    ForEach(unknown, id: \.self) { id in
                        TRow(title: model.snapshot.exerciseName(id)) { model.open(.exerciseDetail(exerciseID: id)) }
                    }
                }
            }
        }
        if !muscles.isEmpty, ExerciseGuide.shared != nil { DrawingCredit() }
        note("An estimate from your logged sets, their RPE and the time since, not a measurement. A set counts half for a muscle that only helps. Sleep, food and other sport are not in it.")
    }

    private func rows(_ muscles: [MuscleRecovery.Muscle]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(muscles.enumerated()), id: \.element.group) { index, muscle in
                if index > 0 { TRule() }
                RecoveryRow(muscle: muscle, snapshot: model.snapshot)
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(TrainingStyle.mono(10)).foregroundStyle(Palette.dim).fixedSize(horizontal: false, vertical: true)
    }
}

/// A muscle group on the body, close up in a square.
struct MuscleTile: View {
    let work: FigureWork
    let side: FigureSide.Name?

    /// Nil for a group the figure does not have, or without the drawings.
    init?(group: String) {
        guard ExerciseGuide.shared != nil, let areas = Self.areas[group] else { return nil }
        work = FigureWork(main: areas, also: [])
        // From the front two of its three parts are seen.
        side = group == "shoulders" ? .front : nil
    }

    static let areas: [String: [String]] = [
        "neck": ["upper_traps"], "traps": ["upper_traps"], "shoulders": ["front_delts", "side_delts", "rear_delts"],
        "chest": ["chest"], "back": ["lats", "mid_back", "lower_back"], "biceps": ["biceps"], "triceps": ["triceps"],
        "forearms": ["forearms"], "core": ["abs", "obliques"], "glutes": ["glutes"], "hips": ["glutes"], "quads": ["quads"],
        "hamstrings": ["hamstrings"], "legs": ["quads", "adductors"], "adductors": ["adductors"], "calves": ["calves"],
    ]

    var body: some View {
        BodyView(closeUp: work, side: side)
            .frame(width: 68, height: 68)
            .background(FigureView.background)
            .clipShape(Chamfer(cut: 6))
            .overlay(Chamfer(cut: 6).strokeBorder(Palette.line, lineWidth: 1))
            .accessibilityHidden(true)
    }
}

struct RecoveryRow: View {
    let muscle: MuscleRecovery.Muscle
    let snapshot: TrainingSnapshot

    var body: some View {
        let tint = muscle.isReady ? TrainingTint.done : muscle.isNearly ? Palette.dim : TrainingTint.recovering
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 12) {
                MuscleTile(group: muscle.group)
                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(muscle.group.prefix(1).uppercased() + muscle.group.dropFirst()).font(TrainingStyle.body(15)).foregroundStyle(Palette.text)
                        Spacer(minLength: 8)
                        Text(muscle.isReady ? "ready" : muscle.hours).font(TrainingStyle.mono(13)).foregroundStyle(tint)
                    }
                    if let at = muscle.readyAt {
                        TBar(fraction: Double(muscle.percent) / 100, tint: tint)
                        line("\(muscle.percent)% recovered, ready \(Self.when(at))")
                    }
                    line(week)
                }
            }
            if !muscle.from.isEmpty {
                line(muscle.from.map { "\(snapshot.exerciseName($0.exerciseID)) \(Fmt.number($0.sets))" }.joined(separator: ", "))
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var week: String {
        "\(Fmt.number(muscle.weekSets)) \(muscle.weekSets == 1 ? "set" : "sets") in 7 days" + (muscle.usualSets.map { ", usually \(Fmt.number($0))" } ?? "")
    }

    /// The hour it will be ready, rounded up: "Sat 2 Jan 15:00".
    static func when(_ date: Date, calendar: Calendar = .current) -> String {
        let hour = calendar.dateInterval(of: .hour, for: date), up = hour.map { $0.start == date ? date : $0.end } ?? date
        return "\(Fmt.day(up, calendar: calendar)) \(Fmt.time(up, calendar: calendar))"
    }

    private func line(_ text: String) -> some View {
        Text(text).font(TrainingStyle.mono(11)).foregroundStyle(Palette.dim).fixedSize(horizontal: false, vertical: true)
    }
}
