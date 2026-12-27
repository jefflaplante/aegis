import AegisDesign
import SwiftUI

// A meal's macros as pictures: the split of its energy, where the plate
// puts the day against its targets, and what would bring it closer.

/// One tint for each figure, the same wherever it is drawn: energy in
/// the accent, protein green, carbs blue, fat amber. They tell the
/// figures apart and say nothing about good or bad.
enum FMacroTint {
    static let kcal = Palette.accent
    static let protein = Palette.ok
    // The same blue the server's tiles draw carbs in (their "info" tone).
    static let carbs = Palette.info
    static let fat = Palette.warn
    static let alcohol = Palette.pink
    static let fiber = Palette.violet
    static let caffeine = Palette.blue

    /// The tint of a nutrient by its key; plain text for the rest.
    static func of(_ key: String) -> Color {
        switch key {
        case "kcal": return kcal
        case "protein": return protein
        case "carbs": return carbs
        case "fat": return fat
        case "fiber": return fiber
        case "caffeine": return caffeine
        case Alcohol.key: return alcohol
        default: return Palette.text
        }
    }
}

/// The energy split of some figures: one stacked bar, and under it the
/// letters, percents and grams, so the colours are never the only way to
/// read it.
struct FMacroSplit: View {
    let nutrients: Nutrients

    private struct Part: Identifiable {
        let id: String
        let name: String
        let fraction: Double
        let grams: Double
        let tint: Color
    }

    private var parts: [Part] {
        let share = MacroShare.of(nutrients)
        var out = [
            Part(id: "P", name: "protein", fraction: share.protein, grams: nutrients.protein, tint: FMacroTint.protein),
            Part(id: "C", name: "carbohydrate", fraction: share.carbs, grams: nutrients.carbs, tint: FMacroTint.carbs),
            Part(id: "F", name: "fat", fraction: share.fat, grams: nutrients.fat, tint: FMacroTint.fat),
        ]
        if share.alcohol > 0 {
            out.append(Part(id: "A", name: "alcohol", fraction: share.alcohol, grams: nutrients.alcohol, tint: FMacroTint.alcohol))
        }
        return out
    }

    var body: some View {
        let parts = parts
        VStack(alignment: .leading, spacing: 5) {
            GeometryReader { geometry in
                let gaps = CGFloat(max(0, parts.filter { $0.fraction > 0 }.count - 1)) * 2
                HStack(spacing: 2) {
                    ForEach(parts) { part in
                        if part.fraction > 0 {
                            Rectangle().fill(part.tint).frame(width: max(1, (geometry.size.width - gaps) * CGFloat(part.fraction)))
                        }
                    }
                    if parts.allSatisfy({ $0.fraction <= 0 }) { Rectangle().fill(Palette.line.opacity(0.7)) }
                }
            }
            .frame(height: 8)
            legend(parts).font(FoodStyle.mono(11)).lineLimit(1).minimumScaleFactor(0.6)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Energy split")
        .accessibilityValue(
            parts.map { "\($0.name) \(MacroShare.percent($0.fraction)) percent, \(FoodFormat.whole($0.grams)) grams" }.joined(separator: ", "))
    }

    private func legend(_ parts: [Part]) -> Text {
        var text = Text("")
        for (index, part) in parts.enumerated() {
            if index > 0 { text = text + Text(" · ").foregroundColor(Palette.faint) }
            text = text + Text(part.id).foregroundColor(part.tint)
                + Text(" \(MacroShare.percent(part.fraction))% ").foregroundColor(Palette.text)
                + Text("\(FoodFormat.whole(part.grams)) g").foregroundColor(Palette.dim)
        }
        return text
    }
}

/// The day against its targets with this plate on it: for energy and
/// each macro, what is logged (solid), the plate (the same tint,
/// lighter) and what is left (empty), with a tick where this meal's
/// budget ends.
struct FMacroTargets: View {
    let plan: MealPlan

    var body: some View {
        VStack(spacing: 7) {
            row("Energy", "kcal", FMacroTint.kcal, \.kcal)
            row("Protein", "g", FMacroTint.protein, \.protein)
            row("Carbs", "g", FMacroTint.carbs, \.carbs)
            row("Fat", "g", FMacroTint.fat, \.fat)
        }
    }

    private func row(_ label: String, _ unit: String, _ tint: Color, _ key: KeyPath<MacroFigures, Double>) -> some View {
        let target = plan.target[keyPath: key]
        let logged = plan.logged[keyPath: key]
        let plate = plan.plate[keyPath: key]
        let budget = plan.budget[keyPath: key]
        let have = logged + plate
        let words = "\(FoodFormat.whole(have)) of \(FoodFormat.whole(target)) \(unit) · "
            + (have > target ? "over by \(FoodFormat.whole(have - target))" : "\(FoodFormat.whole(target - have)) left")
        return VStack(spacing: 3) {
            HStack(spacing: 6) {
                Rectangle().fill(tint).frame(width: 6, height: 6)
                FLabel(label, size: 9)
                Spacer(minLength: 6)
                Text(words).font(FoodStyle.mono(11)).foregroundStyle(have > target ? Palette.text : Palette.dim)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            GeometryReader { geometry in
                let width = geometry.size.width
                let scale = target > 0 ? width / CGFloat(target) : 0
                let solid = min(width, CGFloat(logged) * scale)
                let light = max(0, min(width - solid, CGFloat(plate) * scale))
                ZStack(alignment: .leading) {
                    Rectangle().fill(Palette.line.opacity(0.7))
                    HStack(spacing: 0) {
                        Rectangle().fill(tint).frame(width: solid)
                        Rectangle().fill(tint.opacity(0.45)).frame(width: light)
                    }
                    if target > 0, budget > 0 {
                        Rectangle().fill(Palette.text).frame(width: 1.5, height: 9)
                            .offset(x: min(width - 1.5, CGFloat(logged + budget) * scale))
                    }
                }
                .frame(height: 9, alignment: .center)
            }
            .frame(height: 9)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(
            "\(words). \(FoodFormat.whole(logged)) logged, \(FoodFormat.whole(plate)) on the plate, "
                + "this meal's share \(FoodFormat.whole(budget)) \(unit).")
    }
}

/// What to add to the plate, or halve on it, to meet the meal's share of
/// the day. Nothing when there is nothing useful to say.
struct FMealSuggestions: View {
    @ObservedObject var model: FoodModel
    let plan: MealPlan

    var body: some View {
        if !plan.suggestions.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                FLabel("To meet your targets", size: 9)
                ForEach(plan.suggestions) { suggestion in
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            if suggestion.isTrim {
                                FNote(suggestion.reason, color: Palette.text)
                            } else {
                                Text("\(suggestion.name), \(suggestion.amount)")
                                    .font(FoodStyle.body(13)).foregroundStyle(Palette.text).lineLimit(1).minimumScaleFactor(0.8)
                                Text(suggestion.reason).font(FoodStyle.mono(11)).foregroundStyle(Palette.dim).lineLimit(TextSize.lines)
                            }
                        }
                        Spacer(minLength: 6)
                        FButton(suggestion.isTrim ? "Halve" : "Add") { model.apply(suggestion) }
                            .accessibilityLabel(
                                suggestion.isTrim
                                    ? "Halve \(suggestion.name)" : "Add \(suggestion.name), \(suggestion.amount), to the plate")
                    }
                }
            }
        } else if plan.fits {
            FNote("This meal fits today's targets.", color: Palette.text)
        }
    }
}

/// The plate's targets and suggestions under one heading that folds.
struct FMealTargets: View {
    @ObservedObject var model: FoodModel
    let plan: MealPlan
    @Binding var open: Bool

    private var part: String {
        switch plan.part {
        case .morning: return "morning"
        case .midday: return "midday"
        case .evening: return "evening"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { open.toggle() } label: {
                HStack(spacing: 8) {
                    FLabel("Targets", color: Palette.accent, size: 9)
                    FLabel("\(part) share \(FoodFormat.whole(plan.budget.kcal)) kcal", color: Palette.faint, size: 9)
                    Spacer(minLength: 6)
                    Image(systemName: open ? "chevron.up" : "chevron.down")
                        .font(.system(size: FoodStyle.scaled(10), weight: .semibold)).foregroundStyle(Palette.faint)
                }
                .frame(minHeight: FoodStyle.scaled(28))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(open ? "Hide the targets" : "Show the targets")
            if open {
                FMacroTargets(plan: plan)
                FMealSuggestions(model: model, plan: plan)
            }
        }
    }
}
