import AegisDesign
import SwiftUI

/// A drink food: a bottle built from its kind and its strength, or one of
/// the owner's drinks to change. The kind fills in the usual pour and the
/// carbohydrate; the alcohol and energy are worked out on this phone. It
/// shows figures only.
struct FoodBottleEditor: View {
    @ObservedObject var model: FoodModel
    @Environment(\.dismiss) private var dismiss
    private let original: Food?
    private let barcode: String?
    /// Offer to log one pour with the save (not for a library-only scan).
    private let logs: Bool

    @State private var draft: BottleDraft
    @State private var kinds: [BottleKind]
    @State private var group: String
    @State private var byProof = false
    @State private var unit: PourUnit
    /// What is typed for the carbohydrate; empty takes the kind's figure.
    @State private var carbs: String
    @State private var asking = false

    init(model: FoodModel, foodID: String?, barcode: String?, name: String?, logs: Bool) {
        self.model = model
        self.logs = logs
        let kinds = model.bottleKinds
        let food = foodID.flatMap { model.snapshot.foods[$0] }
        original = food
        self.barcode = barcode ?? food?.barcode
        var draft = food.flatMap { BottleDraft(food: $0, kinds: kinds) } ?? BottleDraft(kind: kinds.first ?? BottleKind.bundled[0])
        if food == nil, let name { draft.name = name }
        _draft = State(initialValue: draft)
        _kinds = State(initialValue: kinds)
        _group = State(initialValue: draft.kind?.group ?? BottleKind.groups[0])
        _unit = State(initialValue: draft.weighed == nil ? .ml : .grams)
        _carbs = State(initialValue: draft.typedCarbs.map(FoodUI.plain) ?? "")
    }

    private var groups: [String] { BottleKind.groups.filter { g in kinds.contains { $0.group == g } } }

    var body: some View {
        let pour = draft.pour
        let std = model.snapshot.settings.standardDrinkG
        FScreen(model: model, title: original == nil ? "New drink" : "Drink") {
            FPanel(title: "Drink", trailing: barcode.map { "barcode \($0)" }, symbol: "wineglass", tint: FMacroTint.alcohol) {
                FField(label: "Name", placeholder: "Acme bourbon", text: $draft.name)
                FField(label: "Brand", placeholder: "Acme", text: $draft.brand)
            }
            FPanel(title: "Kind", trailing: draft.kind?.name, symbol: "square.grid.2x2", tint: FMacroTint.alcohol) {
                FSegments(options: groups.map { (value: $0, label: BottleKind.groupLabel($0)) }, selection: $group)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: FoodStyle.scaled(96)), spacing: 4)], alignment: .leading, spacing: 4) {
                    ForEach(kinds.filter { $0.group == group }) { kind in
                        FChip(text: kind.name.capitals, selected: draft.kind?.id == kind.id, tint: FMacroTint.alcohol) {
                            draft.choose(kind)
                            carbs = ""
                        }
                        .accessibilityLabel(kind.name)
                    }
                }
                if draft.kind == nil { FNote("Pick a kind to have its usual carbohydrate filled in.", color: Palette.faint) }
            }
            FPanel(title: "Strength", symbol: "percent", tint: FMacroTint.alcohol) {
                FSegments(options: [(value: false, label: "% by volume"), (value: true, label: "Proof")], selection: $byProof)
                HStack(spacing: 8) {
                    FIconButton(symbol: "minus", label: "Less strong", size: 40) { step(-1) }
                    if byProof {
                        FNumberField(
                            value: Binding(get: { Proof.of(abv: draft.abv) }, set: { draft.abv = Proof.abv(proof: $0) }), unit: "proof"
                        )
                        .frame(width: FoodStyle.scaled(120))
                    } else {
                        FNumberField(value: $draft.abv, unit: "%").frame(width: FoodStyle.scaled(120))
                    }
                    FIconButton(symbol: "plus", label: "Stronger", size: 40) { step(1) }
                    Spacer(minLength: 0)
                }
                FNote(
                    byProof
                        ? "\(FoodFormat.num(Proof.of(abv: draft.abv))) proof is \(FoodFormat.num(draft.abv))% alcohol by volume: US proof is twice the percentage."
                        : "\(FoodFormat.num(draft.abv))% alcohol by volume is \(FoodFormat.num(Proof.of(abv: draft.abv))) US proof.",
                    color: Palette.faint)
            }
            FPanel(title: "One pour", symbol: "drop", tint: Palette.blue) {
                FSegments(options: [(value: PourUnit.ml, label: "ml"), (value: .ounces, label: "fl oz"), (value: .grams, label: "g")], selection: $unit)
                HStack(alignment: .bottom, spacing: 8) {
                    switch unit {
                    case .ml:
                        FNumberField(label: "Pour", value: Binding(get: { draft.ml }, set: { draft.pour(ml: $0) }), unit: "ml")
                            .frame(width: FoodStyle.scaled(140))
                    case .ounces:
                        FNumberField(
                            label: "Pour",
                            value: Binding(
                                get: { FoodMath.round2(FluidOunce.of(ml: draft.ml)) },
                                set: { draft.pour(ml: FoodMath.round2(FluidOunce.ml(oz: $0))) }),
                            unit: "fl oz"
                        )
                        .frame(width: FoodStyle.scaled(140))
                    case .grams:
                        FNumberField(
                            label: "Pour, weighed",
                            value: Binding(get: { FoodMath.round2(draft.grams) }, set: { draft.pour(grams: $0) }), unit: "g"
                        )
                        .frame(width: FoodStyle.scaled(140))
                    }
                    Text(unit == .ml ? "\(FoodFormat.num(FluidOunce.of(ml: draft.ml))) fl oz" : "\(FoodFormat.num(draft.ml)) ml")
                        .font(FoodStyle.mono(12)).foregroundStyle(Palette.dim).padding(.bottom, 10)
                    Spacer(minLength: 0)
                }
                .onChange(of: unit) { _, new in
                    // By weight: the weight is what is held from here on.
                    if new == .grams { draft.pour(grams: FoodMath.round2(draft.grams)) } else { draft.pour(ml: draft.ml) }
                }
                if unit == .grams {
                    FNote("The weight on a scale. The volume is worked out from the strength, and the weight stays if the strength changes.", color: Palette.faint)
                }
                FField(
                    label: "Carbs in one pour, g", placeholder: FoodUI.plain(draft.carbsG), text: $carbs, keyboard: .decimal,
                    labelTint: FMacroTint.carbs
                )
                .frame(width: 200, alignment: .leading)
                .onChange(of: carbs) { _, new in
                    draft.typedCarbs = new.trimmingCharacters(in: .whitespaces).isEmpty ? nil : FoodUI.parse(new)
                }
                FNote(carbsNote, color: draft.carbsEstimated ? Palette.text : Palette.faint)
            }
            FPanel(
                title: "This pour", trailing: pour.map { "\(FoodFormat.num($0.ml)) ml, \(FoodFormat.num($0.grams)) g" }, symbol: "chart.pie",
                tint: FMacroTint.kcal
            ) {
                if let pour {
                    HStack(alignment: .top) {
                        FFigure(label: "Alcohol", value: FoodFormat.num(pour.alcoholG), unit: "g", tint: FMacroTint.alcohol, size: 18)
                        FFigure(label: "Std drinks", value: FoodFormat.num(pour.drinks(stdDrinkG: std)), size: 18)
                        FFigure(label: "Energy", value: FoodFormat.whole(pour.kcal), unit: "kcal", tint: FMacroTint.kcal, size: 18)
                        FFigure(
                            label: draft.carbsEstimated ? "Carbs, est." : "Carbs", value: FoodFormat.num(pour.carbsG), unit: "g",
                            tint: FMacroTint.carbs, size: 18)
                    }
                    FNote(
                        "A standard drink is \(FoodFormat.num(std)) g of alcohol. Energy is 7 kcal a gram of alcohol and 4 a gram of carbohydrate.",
                        color: Palette.faint)
                } else {
                    FNote("Give a pour and a strength from 0 to 100%.")
                }
            }
            if logs {
                HStack(spacing: 8) {
                    FButton("Save", wide: true) { save(log: false) }.disabled(!draft.canSave)
                    FButton("Save and log", prominent: true, wide: true) { save(log: true) }.disabled(!draft.canSave)
                }
                FNote("Save and log records one pour now.", color: Palette.faint)
            } else {
                FButton("Save", prominent: true, wide: true) { save(log: false) }.disabled(!draft.canSave)
            }
            if !draft.canSave { FNote("A drink needs a name, a pour and its strength.", color: Palette.faint) }
            if barcode != nil, original == nil {
                FNote("It is saved as one of your foods under this barcode, so the next scan finds it.", color: Palette.faint)
            }
            if let original, model.snapshot.foods[original.id] != nil, !(original.archived ?? false) {
                if asking {
                    FConfirm(
                        question: "Archive \(original.name)? Days and meals that use it keep it; it is no longer offered.",
                        action: "Archive", onCancel: { asking = false },
                        onConfirm: {
                            model.archive(original)
                            dismiss()
                        })
                } else {
                    FButton("Archive", tint: Palette.crit, wide: true) { asking = true }
                }
            }
        }
        .holdsSwipeBack(whileChanged: draft)
        .task {
            // fuel's list, when it can be had; what is picked stays picked.
            let fresh = await model.refreshBottleKinds()
            if fresh != kinds { kinds = fresh }
        }
    }

    private var carbsNote: String {
        if draft.typedCarbs != nil { return "Your figure. Clear it to use the kind's." }
        guard let kind = draft.kind else { return "With no figure it is counted as 0 and the food is marked partial." }
        if kind.exact { return "A distilled spirit carries no carbohydrate at any strength." }
        return "An estimate: the usual figure for \(kind.name.lowercased()), \(FoodFormat.num(kind.carbsPer100g)) g per 100 g (USDA). Type the label's figure if the bottle gives one."
    }

    private func step(_ direction: Double) {
        let by = byProof ? 0.5 : (draft.abv >= 20 ? 1 : 0.5)
        let next = ((draft.abv / by).rounded() + direction) * by
        draft.abv = min(100, max(by, FoodMath.round2(next)))
    }

    private func save(log: Bool) {
        guard let food = draft.food(editing: original, barcode: barcode) else { return }
        FoodUI.dismissKeyboard()
        if log { model.saveAndLog(drink: food) } else { model.save(food) }
        dismiss()
    }
}

/// How the pour is given.
enum PourUnit: Hashable { case ml, ounces, grams }

#Preview("New drink") {
    NavigationStack {
        FoodBottleEditor(model: FoodModel.standard(demo: true), foodID: nil, barcode: "0000000000017", name: nil, logs: true)
    }
    .preferredColorScheme(.dark)
}
