import AegisCore
import AegisDesign
import SwiftUI

/// Sending routines to someone: which ones, what goes with them, and the
/// system's share sheet, where Messages is.
struct ShareProgrammeView: View {
    @ObservedObject var model: TrainingModel
    /// The one routine asked for. Nil: those of the rotation.
    let routineID: String?

    @State private var name: String
    @State private var chosen: Set<String>
    @State private var notes = false
    @State private var weights = false
    @State private var file: URL?
    @State private var failed = false

    init(model: TrainingModel, routineID: String?) {
        self.model = model
        self.routineID = routineID
        let offered = Self.offered(in: model.snapshot)
        let rotation = Set(Programme.rotation(in: model.snapshot).map(\.id))
        let first = offered.filter { routine in
            if let routineID { return routine.id == routineID }
            return rotation.isEmpty || rotation.contains(routine.id)
        }
        _chosen = State(initialValue: Set(first.map(\.id)))
        _name = State(initialValue: first.count == 1 ? first[0].name : "My programme")
    }

    /// The rotation in its order, then the others by name. Nothing
    /// archived, and nothing without an exercise.
    private static func offered(in snapshot: TrainingSnapshot) -> [Routine] {
        let rotation = Programme.rotation(in: snapshot)
        let others = snapshot.routines.filter { routine in !routine.archived && !rotation.contains { $0.id == routine.id } }
            .sorted { $0.name < $1.name }
        return (rotation + others).filter { !$0.items.isEmpty }
    }

    private var ids: [String] { Self.offered(in: model.snapshot).map(\.id).filter(chosen.contains) }
    private var title: String {
        let typed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return typed.isEmpty ? "Programme" : typed
    }
    private var programme: SharedProgramme {
        SharedProgramme(name: title, routineIDs: ids, in: model.snapshot, notes: notes, weights: weights)
    }

    var body: some View {
        let routines = Self.offered(in: model.snapshot)
        let holds = SharedProgramme.holds(routineIDs: ids, in: model.snapshot)
        VStack(spacing: 8) {
            TScreenHeader(title: "Share", onBack: model.back)
            TScreen {
                TPanel(title: "Routines", icon: TrainingIcon.programme, trailing: "\(ids.count) of \(routines.count)") {
                    VStack(spacing: 0) {
                        ForEach(Array(routines.enumerated()), id: \.element.id) { index, routine in
                            if index > 0 { TRule() }
                            RoutineTick(
                                title: routine.name, detail: "\(routine.items.count) \(routine.items.count == 1 ? "exercise" : "exercises")",
                                isOn: chosen.contains(routine.id)
                            ) { chosen.formSymmetricDifference([routine.id]) }
                        }
                    }
                }
                TPanel(title: "What is sent", icon: TrainingIcon.share) {
                    TField(label: "Name", placeholder: "My programme", text: $name)
                    if holds.weights { TSwitch(title: "Include fixed weights", isOn: $weights) }
                    if holds.notes { TSwitch(title: "Include notes", isOn: $notes) }
                    Text("Sets, reps, rest, supersets and fixed days are sent. Your sessions, weights lifted and records are not.")
                        .font(TrainingStyle.body(12)).foregroundStyle(Palette.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let file {
                    ShareLink(item: file, subject: Text(title), message: Text(message)) {
                        HStack(spacing: 6) {
                            Image(systemName: TrainingIcon.share).font(TrainingStyle.icon(14)).accessibilityHidden(true)
                            Text("Send".uppercased()).font(TrainingStyle.label(15)).tracking(1.8)
                        }
                        .padding(.horizontal, 20).padding(.vertical, 16)
                        .frame(maxWidth: .infinity, minHeight: 58)
                    }
                    .buttonStyle(TButtonStyle(prominent: true, cut: 10))
                    .accessibilityLabel("Send")
                    .accessibilityHint("Opens the share sheet, with Messages in it")
                }
                Text(failed ? "The file could not be made. Free some space and try again."
                     : ids.isEmpty ? "Choose a routine to send."
                     : "Pick Messages and a person. They need Aegis or Aegis Health, and no server: they open the file, look at it, and add it to their own.")
                    .font(TrainingStyle.body(12)).foregroundStyle(failed ? TrainingTint.caution : Palette.dim)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        // The file is made ahead: the share sheet takes one that exists.
        .task(id: programme) {
            // Not at every letter of the name.
            if file != nil { try? await Task.sleep(nanoseconds: 250_000_000) }
            guard !Task.isCancelled else { return }
            file = ids.isEmpty ? nil : try? programme.write()
            failed = !ids.isEmpty && file == nil
        }
    }

    private var message: String {
        "\(title), \(ids.count == 1 ? "a training routine" : "\(ids.count) training routines"). Open the file in Aegis or Aegis Health to add it to yours."
    }
}

/// A routine with a box to tick.
private struct RoutineTick: View {
    let title: String
    let detail: String
    let isOn: Bool
    var badge: String?
    let action: () -> Void

    var body: some View {
        TRow(
            title: title, detail: detail, tint: isOn ? Palette.text : Palette.dim,
            icon: isOn ? TrainingIcon.done : "circle", iconTint: isOn ? TrainingTint.load : Palette.faint,
            badge: badge, badgeTint: Palette.dim, chevron: false, action: action)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// A programme someone sent: everything in it, before any of it is added.
struct ReceivedProgrammeView: View {
    @ObservedObject var model: TrainingModel

    /// Nil until the owner changes what is ticked.
    @State private var picked: Set<String>?
    @State private var placement: ProgrammeArrival.Placement = .after

    var body: some View {
        VStack(spacing: 8) {
            TScreenHeader(title: (try? model.received?.get())?.trainer == nil ? "Shared with you" : "From your trainer", backLabel: "Close", onBack: model.closeReceived)
            TScreen {
                switch model.received {
                case .success(let programme):
                    if let arrival = TrainerArrival(programme, links: model.trainers, in: model.snapshot) {
                        TrainerProgrammeView(model: model, programme: programme, arrival: arrival)
                    } else {
                        content(programme, ProgrammeArrival(programme, in: model.snapshot))
                    }
                case .failure(let failure):
                    TPanel(title: "Not opened", icon: TrainingIcon.caution, tint: TrainingTint.caution) { words(failure.message) }
                case nil: EmptyView()
                }
            }
        }
        // Another one was opened over this one.
        .onChange(of: try? model.received?.get()) { _, _ in picked = nil }
    }

    private func words(_ text: String) -> some View {
        Text(text).font(TrainingStyle.body(12)).foregroundStyle(Palette.dim).fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private func content(_ programme: SharedProgramme, _ arrival: ProgrammeArrival) -> some View {
        let chosen = picked ?? Set(programme.routines.map(\.id)).subtracting(arrival.alreadyHere)
        let hasRotation = !Programme.rotation(in: model.snapshot).isEmpty
        let place = hasRotation ? placement : .instead
        let fits = ProgrammeArrival.fits(chosen.count, place, in: model.snapshot)

        TPanel(title: "Programme", icon: TrainingIcon.programme, trailing: "\(programme.routines.count) \(programme.routines.count == 1 ? "routine" : "routines")") {
            Text(programme.name).font(TrainingStyle.heading(20)).foregroundStyle(Palette.text)
            words("Nothing is added until you say so.\(model.isDemo ? " This is the demo: what you add here is not kept." : "")")
        }
        ForEach(programme.routines) { routine in
            TPanel(title: nil, icon: nil) {
                RoutineTick(
                    title: routine.name,
                    detail: "\(routine.items.count) \(routine.items.count == 1 ? "exercise" : "exercises"), \(Programme.about(seconds(routine, programme)))\(days(routine, programme))",
                    isOn: chosen.contains(routine.id), badge: arrival.alreadyHere.contains(routine.id) ? "You have it" : nil
                ) { picked = chosen.symmetricDifference([routine.id]) }
                if !routine.note.isEmpty { note(routine.note) }
                ForEach(Array(routine.items.enumerated()), id: \.offset) { _, item in
                    row(item, arrival.movements[item.exerciseID], notes: programme.exercises.first { $0.id == item.exerciseID }?.notes ?? "")
                }
            }
        }
        if hasRotation {
            TPanel(title: "Your rotation", icon: TrainingIcon.rotation) {
                TSegments(options: [(.after, "Add to it"), (.instead, "Replace it"), (.aside, "Leave it")], selection: $placement)
                words(explain(programme))
            }
        }
        if !fits {
            TFigure(symbol: TrainingIcon.caution, text: "A rotation holds \(ProgrammeArrival.longestRotation) routines at most.", tint: TrainingTint.caution)
        }
        TButton(
            chosen.isEmpty ? "Nothing chosen" : "Add \(chosen.count) \(chosen.count == 1 ? "routine" : "routines")",
            prominent: true, big: true, icon: "plus"
        ) { model.addReceived(routineIDs: chosen, placement: place) }
            .disabled(chosen.isEmpty || !fits)
        TButton("Not now", tint: Palette.dim, wide: true) { model.closeReceived() }
    }

    private func explain(_ programme: SharedProgramme) -> String {
        switch placement {
        case .after: return "They come after the routines you have."
        case .instead:
            let days = programme.days.isEmpty ? "Your fixed days are cleared." : "Your fixed days are replaced by the programme's."
            return "They become your rotation. \(days) Your own routines are kept, under Not in the rotation."
        case .aside: return "They are kept under Not in the rotation, and you can start them from there."
        }
    }

    private func seconds(_ routine: Routine, _ programme: SharedProgramme) -> Int {
        Programme.estimatedSeconds(routine, in: TrainingSnapshot(exercises: programme.exercises, settings: model.settings))
    }

    private func days(_ routine: Routine, _ programme: SharedProgramme) -> String {
        let names = Schedule.weekdays.filter { programme.days[$0] == routine.id }.map(Schedule.dayName)
        return names.isEmpty ? "" : ", \(names.joined(separator: ", "))"
    }

    private func note(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: TrainingIcon.note).font(TrainingStyle.icon(9)).accessibilityHidden(true)
            // Someone else's words, as they wrote them.
            Text(verbatim: text).font(TrainingStyle.body(12)).fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(Palette.dim)
    }

    private func row(_ item: RoutineItem, _ movement: ProgrammeArrival.Movement?, notes: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                // Items of a superset share a bar.
                Rectangle().fill(item.group?.isEmpty == false ? TrainingTint.rest : Color.clear)
                    .frame(width: 2, height: TrainingStyle.scaled(14))
                Text(verbatim: movement?.exercise.name ?? "").font(TrainingStyle.body(13)).foregroundStyle(Palette.text)
                    .lineLimit(TextSize.lines)
                if movement?.origin == .new { TBadge("New", tint: TrainingTint.load) }
                Spacer(minLength: 8)
                Text(item.summary + Self.load(item)).font(TrainingStyle.mono(12)).foregroundStyle(TrainingTint.load.opacity(0.9))
                    .lineLimit(TextSize.lines).multilineTextAlignment(TextSize.trailing)
            }
            .accessibilityElement(children: .combine)
            if let text = item.note, !text.isEmpty { note(text).padding(.leading, 10) }
            // An exercise of the owner's keeps its own notes.
            if movement?.origin == .new, !notes.isEmpty { note(notes).padding(.leading, 10) }
        }
    }

    /// " · 80%" or " · 185 lb", when the sets ask for a load.
    private static func load(_ item: RoutineItem) -> String {
        guard let set = item.sets.first(where: { $0.kind != .warmup }) ?? item.sets.first else { return "" }
        if set.weightRule == .pct1RM, let pct = set.pct { return " · \(Fmt.number(pct))%" }
        if let weight = set.weight, let unit = set.unit { return " · \(Fmt.weight(weight, unit))" }
        return ""
    }
}
