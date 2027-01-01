import AegisDesign
import SwiftUI

// The pieces of the exercise card: the set pills, the two big figures, the
// drawn bar with its plates, and the lines under them.

/// How each plate is drawn: its colour and size go with its weight, so a
/// bar can be read from across the gym.
enum PlateStyle {
    /// 45 cyan, 35 amber, 25 green, 10 light, 5 pink, 2.5 violet (and the
    /// kilogram plates by the same rank: 20, 15, 10, 5, 2.5, 1.25).
    static let colours: [Color] = [
        Color(hex: 0x5BE1FF), Color(hex: 0xFFB85C), Color(hex: 0x4FF2B8), Color(hex: 0xD9ECF7), Color(hex: 0xFF8FD0),
        Color(hex: 0xB58CFF),
    ]
    /// Against the largest plate.
    static let heights: [CGFloat] = [1, 0.86, 0.74, 0.56, 0.44, 0.36]
    static let widths: [CGFloat] = [11, 10, 9, 7, 6, 5]

    static func rank(_ plate: Double, unit: WeightUnit) -> Int {
        let plates = Plates.available(unit)
        return plates.firstIndex { abs($0 - plate) < 0.001 } ?? plates.count - 1
    }

    static func colour(_ plate: Double, unit: WeightUnit) -> Color {
        colours[min(rank(plate, unit: unit), colours.count - 1)]
    }
}

/// A barbell drawn from the side: the plates on each end, heaviest
/// nearest the middle.
struct PlateBarView: View {
    let load: PlateLoad
    var height: CGFloat = 54

    var body: some View {
        Canvas { context, size in
            let mid = size.height / 2
            let shaft = max(3, size.height * 0.07)
            let centre = size.width / 2
            // The grip, then the sleeves where the plates go.
            let grip = size.width * 0.18
            context.fill(
                Path(CGRect(x: centre - grip, y: mid - shaft / 2, width: grip * 2, height: shaft)),
                with: .color(Palette.dim.opacity(0.8)))
            let sleeve = shaft * 1.6
            context.fill(
                Path(CGRect(x: 2, y: mid - sleeve / 2, width: centre - grip - 2, height: sleeve)), with: .color(Palette.ghost))
            context.fill(
                Path(CGRect(x: centre + grip, y: mid - sleeve / 2, width: centre - grip - 2, height: sleeve)),
                with: .color(Palette.ghost))
            // Collars.
            let collar = CGSize(width: 4, height: size.height * 0.34)
            for x in [centre - grip - collar.width, centre + grip] {
                context.fill(
                    Path(roundedRect: CGRect(x: x, y: mid - collar.height / 2, width: collar.width, height: collar.height), cornerRadius: 1),
                    with: .color(Palette.dim))
            }
            // The plates, squeezed thinner when many are on.
            let room = centre - grip - collar.width - 6
            let gap: CGFloat = 1.5
            let natural = load.perSide.reduce(CGFloat(0)) { $0 + PlateStyle.widths[min(PlateStyle.rank($1, unit: load.unit), 5)] + gap }
            let squeeze = natural > room && natural > 0 ? room / natural : 1
            var right = centre + grip + collar.width + 1
            var left = centre - grip - collar.width - 1
            for plate in load.perSide {
                let rank = min(PlateStyle.rank(plate, unit: load.unit), 5)
                let width = PlateStyle.widths[rank] * squeeze
                let plateHeight = size.height * PlateStyle.heights[rank]
                let colour = PlateStyle.colours[rank]
                for rect in [
                    CGRect(x: right, y: mid - plateHeight / 2, width: width, height: plateHeight),
                    CGRect(x: left - width, y: mid - plateHeight / 2, width: width, height: plateHeight),
                ] {
                    context.fill(Path(roundedRect: rect, cornerRadius: min(2, width / 3)), with: .color(colour))
                }
                right += width + gap * squeeze
                left -= width + gap * squeeze
            }
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityLabel("Barbell: \(Fmt.number(load.bar)) bar and \(load.sideLine)")
    }
}

/// The plate legend: each plate's colour and weight, for those on the bar.
struct PlateCounts: View {
    let load: PlateLoad

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(load.counts.enumerated()), id: \.offset) { _, entry in
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 2).fill(PlateStyle.colour(entry.plate, unit: load.unit))
                        .frame(width: 12, height: TrainingStyle.scaled(18))
                        .accessibilityHidden(true)
                    Text("\(entry.count) × \(Fmt.number(entry.plate))")
                        .font(TrainingStyle.mono(15)).foregroundStyle(Palette.text)
                    Text(load.unit.rawValue).font(TrainingStyle.mono(11)).foregroundStyle(Palette.dim)
                    Spacer()
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

/// W, 1, 2, 3: done (a tick), in hand (a dot) or to do. A tap goes to a
/// set to do, or opens one that is logged.
struct SetPills: View {
    let item: PlanItem
    let current: Int
    let onTap: (PlanSet) -> Void

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(item.sets.enumerated()), id: \.element.id) { index, set in
                SetPill(
                    set: set, state: set.isLogged ? .done : (index == current ? .current : .planned),
                    tag: set.kind == .warmup ? "W" : "\(item.sets[...index].filter { $0.kind != .warmup }.count)", onTap: onTap)
                    .equatable()
            }
            Spacer(minLength: 0)
        }
    }

    static func figures(_ set: PlanSet) -> String {
        set.weight > 0 ? "\(Fmt.weight(set.weight, set.unit)) × \(set.reps)" : "× \(set.reps)"
    }
}

/// One pill, made again only when it is another. What a tap does goes by
/// the set it is given, never by the pill's own idea of the others.
private struct SetPill: View, Equatable {
    let set: PlanSet
    let state: SetRow.State
    let tag: String
    let onTap: (PlanSet) -> Void

    nonisolated static func == (a: Self, b: Self) -> Bool { a.set == b.set && a.state == b.state && a.tag == b.tag }

    var body: some View {
        Button { onTap(set) } label: {
            HStack(spacing: 3) {
                Text(tag).font(TrainingStyle.label(12))
                Image(systemName: state == .done ? "checkmark" : (state == .current ? "circle.fill" : "circle"))
                    .font(.system(size: TrainingStyle.scaled(state == .current ? 6 : 8), weight: .bold))
            }
            .foregroundStyle(state == .current ? Palette.void : (state == .done ? TrainingTint.done : Palette.dim))
            .frame(minWidth: TrainingStyle.scaled(40), minHeight: TrainingStyle.minTarget * 0.82)
            .background(Chamfer(cut: 5).fill(
                state == .current ? TrainingTint.load : (state == .done ? TrainingTint.done.opacity(0.1) : Color.clear)))
            .overlay(Chamfer(cut: 5).strokeBorder(
                state == .current ? TrainingTint.load : (state == .done ? TrainingTint.done.opacity(0.5) : Palette.line),
                lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(
            "\(tag == "W" ? "Warm-up" : "Set \(tag)"), \(SetPills.figures(set)), \(state == .done ? "done" : (state == .current ? "in hand" : "to do"))")
        .accessibilityHint(state == .done ? "Opens it to correct" : (state == .current ? "" : "Makes it the set in hand"))
    }
}

/// A big figure that opens the keypad: the weight or the reps.
struct NumberTile: View {
    let label: String
    let value: String
    var unit: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                TLabel(label, size: 9)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(value)
                        .font(TrainingStyle.display(40))
                        .foregroundStyle(Palette.text)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                    if let unit { Text(unit).font(TrainingStyle.mono(13)).foregroundStyle(Palette.dim).lineLimit(1).fixedSize() }
                    Spacer(minLength: 0)
                    Image(systemName: "keyboard").font(TrainingStyle.icon(10)).foregroundStyle(Palette.faint)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, maxHeight: TextSize.stacks ? .infinity : nil, alignment: .leading)
            .background(Chamfer(cut: 8).fill(TrainingTint.load.opacity(0.06)))
            .overlay(Chamfer(cut: 8).strokeBorder(TrainingTint.load.opacity(0.45), lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(unit.map { "\(value) \($0)" } ?? value)
        .accessibilityHint("Opens a keypad")
    }
}

/// A small chip that changes the set in hand: "−5 lb", "+1 rep".
struct NudgeChip: View {
    let text: String
    var tint: Color = TrainingTint.load
    var label: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(text)
                .font(TrainingStyle.label(12))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .foregroundStyle(tint)
                .padding(.horizontal, 4)
                .frame(maxWidth: .infinity, minHeight: TrainingStyle.minTarget * 0.86)
                .background(Chamfer(cut: 5).fill(tint.opacity(0.05)))
                .overlay(Chamfer(cut: 5).strokeBorder(tint.opacity(0.4), lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label ?? text)
    }
}

/// The lines that describe a load on the card.
enum LoadWords {
    /// "175 × 5, 5, 5" (one weight) or "175 × 5, 180 × 4": last time's
    /// work sets.
    static func lastTime(_ sets: [SetRecord]) -> String? {
        let work = sets.filter { $0.kind != .warmup }
        guard let first = work.first else { return nil }
        if work.allSatisfy({ $0.seconds != nil && $0.reps == nil }) {
            return work.map { Fmt.clock($0.seconds ?? 0) }.joined(separator: ", ")
        }
        let weights = Set(work.map { $0.weight ?? 0 })
        if weights.count == 1 {
            let reps = work.map { "\($0.reps ?? 0)" }.joined(separator: ", ")
            return (first.weight ?? 0) > 0 ? "\(Fmt.number(first.weight ?? 0)) × \(reps)" : "× \(reps)"
        }
        return work.map { "\(Fmt.number($0.weight ?? 0)) × \($0.reps ?? 0)" }.joined(separator: ", ")
    }

    /// What the weight is in the hand, for what is not a barbell: "a pair
    /// of 55s", "stack 30 lb", "bodyweight".
    static func equipment(_ exercise: Exercise?, weight: Double, unit: WeightUnit) -> String? {
        guard let exercise else { return nil }
        switch exercise.kind {
        case .timed: return nil
        case .bodyweightLoad: return weight > 0 ? "bodyweight + \(Fmt.weight(weight, unit))" : "bodyweight"
        case .weightReps: break
        }
        switch exercise.equipment {
        case .dumbbell: return exercise.perSide ? "one \(Fmt.number(weight))" : "a pair of \(Fmt.number(weight))s"
        case .machine, .cable: return "stack \(Fmt.weight(weight, unit))"
        case .bodyweight: return weight > 0 ? "bodyweight + \(Fmt.weight(weight, unit))" : "bodyweight"
        case .barbell, .other: return nil
        }
    }

    /// "3×8 · 140", the plan of an exercise in a line.
    static func planned(_ item: PlanItem) -> String {
        let work = item.sets.filter { $0.kind != .warmup && !$0.isLogged }
        let sets = work.isEmpty ? item.sets.filter { !$0.isLogged } : work
        guard let first = sets.first else { return "done" }
        let reps = Set(sets.map(\.reps)).count == 1 ? "\(first.reps)" : sets.map { "\($0.reps)" }.joined(separator: "/")
        let weight = first.weight > 0 ? " · \(Fmt.number(first.weight))" : ""
        return "\(sets.count)×\(reps)\(weight)"
    }
}

/// The raised badge: violet, with an arrow.
struct RaisedBadge: View {
    let raise: Raise

    var body: some View {
        TBadge(raise.badge, tint: TrainingTint.assistant, icon: "arrow.up")
            .accessibilityLabel("Raised \(raise.badge)")
    }
}
