import AegisDesign
import SwiftUI

// The rest between sets: the bar that takes the place of Log at the thumb,
// the toast for the set just logged, and the rest on the whole screen.

/// The effort chips after a set: optional, 7 to 10.
enum EffortChips {
    static let values: [Double] = [7, 8, 9, 10]
}

/// "✓ Bench Press · 180 × 5" with Undo, and "How hard?" with the effort
/// chips. Above the card while the next set waits.
struct LoggedToast: View {
    /// Only asked when something is tapped: what it shows is in `shown`.
    let model: TrainingModel
    let name: String
    let record: SetRecord

    struct Shown: Equatable {
        let name: String
        let figures: String
        let rpe: Double?
    }
    var shown: Shown { Shown(name: name, figures: Self.figures(record), rpe: record.rpe) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: TrainingIcon.done).font(TrainingStyle.icon(12, weight: .bold)).foregroundStyle(TrainingTint.done)
                    .accessibilityHidden(true)
                Text("\(name) · \(Self.figures(record))")
                    .font(TrainingStyle.mono(13)).foregroundStyle(Palette.text).lineLimit(TextSize.lines).minimumScaleFactor(0.8)
                Spacer(minLength: 6)
                TButton("Undo", tint: TrainingTint.caution, icon: "arrow.uturn.backward") { model.undoLastSet() }
                    .accessibilityLabel("Undo the set just logged")
            }
            .accessibilityElement(children: .contain)
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 0) {
                    TLabel("How hard?", color: TrainingTint.effort, size: 9)
                    Text("optional").font(TrainingStyle.mono(9)).foregroundStyle(Palette.faint)
                }
                .fixedSize()
                ForEach(EffortChips.values, id: \.self) { value in
                    TChip(text: Fmt.number(value), selected: record.rpe == value, tint: TrainingTint.effort) { model.rateLast(value) }
                        .accessibilityLabel("Effort \(Fmt.number(value))")
                }
            }
        }
        .padding(10)
        .background(Chamfer(cut: 8).fill(TrainingTint.done.opacity(0.07)))
        .overlay(Chamfer(cut: 8).strokeBorder(TrainingTint.done.opacity(0.45), lineWidth: 1))
    }

    static func figures(_ record: SetRecord) -> String {
        if let seconds = record.seconds, record.reps == nil { return Fmt.clock(seconds) }
        let weight = record.weight ?? 0
        return weight > 0 ? "\(Fmt.number(weight)) × \(record.reps ?? 0)" : "× \(record.reps ?? 0)"
    }
}

/// The rest at the thumb: a thin line, the time left (a tap fills the
/// screen with it), +30 s and Next set.
struct RestBarView: View {
    let model: TrainingModel
    let rest: RestTimer
    let onExpand: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.periodic(from: rest.startedAt, by: reduceMotion ? 1 : 0.25)) { context in
            let left = rest.remainingSeconds(now: context.date)
            VStack(spacing: 8) {
                TBar(fraction: rest.progress(now: context.date), tint: TrainingTint.rest, height: 3)
                HStack(spacing: 8) {
                    Button(action: onExpand) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Image(systemName: TrainingIcon.rest).font(TrainingStyle.icon(12)).accessibilityHidden(true)
                            Text(Fmt.clock(left))
                                .font(TrainingStyle.display(32)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                            Image(systemName: "arrow.up.left.and.arrow.down.right").font(TrainingStyle.icon(9))
                                .foregroundStyle(Palette.faint).accessibilityHidden(true)
                        }
                        .foregroundStyle(TrainingTint.rest)
                        .frame(minHeight: TrainingStyle.scaled(58))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Rest, \(Fmt.clock(left)) left")
                    .accessibilityHint("Shows the rest on the whole screen")
                    Spacer(minLength: 4)
                    TButton("+30 s", tint: TrainingTint.rest) { model.addRest(30) }
                    TButton(TextSize.stacks ? "Next" : "Next set", tint: TrainingTint.load, prominent: true, icon: "forward.fill") { model.skipRest() }
                }
            }
        }
    }
}

/// The rest on the whole screen: the set just logged, a ring counting
/// down, +30 s, Next set now, the effort chips and what comes next.
struct FullRestView: View {
    @ObservedObject var model: TrainingModel
    let plan: SessionPlan
    let rest: RestTimer
    let onClose: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Palette.void.ignoresSafeArea()
            VStack(spacing: 18) {
                HStack {
                    TLabel("Rest", color: TrainingTint.rest, size: 12)
                    Spacer()
                    TIconButton(symbol: "xmark", label: "Close", tint: Palette.dim, action: onClose)
                }
                if let last = model.lastLogged {
                    HStack(spacing: 6) {
                        Image(systemName: TrainingIcon.done).foregroundStyle(TrainingTint.done).accessibilityHidden(true)
                        Text("\(model.snapshot.exerciseName(last.exerciseID)) · \(LoggedToast.figures(last))")
                            .font(TrainingStyle.mono(14)).foregroundStyle(Palette.text)
                    }
                    .accessibilityElement(children: .combine)
                }
                TimelineView(.periodic(from: rest.startedAt, by: reduceMotion ? 1 : 0.1)) { context in
                    let left = rest.remainingSeconds(now: context.date)
                    ZStack {
                        Circle().stroke(Palette.line, lineWidth: 10)
                        Circle()
                            .trim(from: 0, to: CGFloat(1 - rest.progress(now: context.date)))
                            .stroke(TrainingTint.rest, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        VStack(spacing: 2) {
                            Text(Fmt.clock(left)).font(TrainingStyle.display(64)).foregroundStyle(Palette.text).monospacedDigit()
                            TLabel("of \(Fmt.clock(Int(rest.total.rounded())))", size: 10)
                        }
                    }
                    .frame(width: 240, height: 240)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Rest, \(Fmt.clock(left)) left")
                }
                HStack(spacing: 10) {
                    TButton("+30 s", tint: TrainingTint.rest, wide: true) { model.addRest(30) }
                    TButton("Next set now", tint: TrainingTint.load, prominent: true, wide: true, icon: "forward.fill") {
                        model.skipRest()
                        onClose()
                    }
                }
                if let last = model.lastLogged {
                    HStack(spacing: 6) {
                        TLabel("How hard?", color: TrainingTint.effort, size: 9).fixedSize()
                        ForEach(EffortChips.values, id: \.self) { value in
                            TChip(text: Fmt.number(value), selected: last.rpe == value, tint: TrainingTint.effort) { model.rateLast(value) }
                                .accessibilityLabel("Effort \(Fmt.number(value))")
                        }
                    }
                }
                if let next = upNextLine {
                    Text("Up next: \(next)").font(TrainingStyle.mono(13)).foregroundStyle(Palette.dim)
                        .multilineTextAlignment(.center)
                }
                Spacer(minLength: 0)
            }
            .padding(20)
        }
        .accessibilityAddTraits(.isModal)
    }

    /// The set in hand once the rest is over: "Barbell Row · 140 × 8".
    private var upNextLine: String? {
        guard let current = plan.current else { return nil }
        let item = plan.items[current.item]
        let set = item.sets[current.set]
        return "\(model.snapshot.exerciseName(item.exerciseID)) · \(SetPills.figures(set))"
    }
}
