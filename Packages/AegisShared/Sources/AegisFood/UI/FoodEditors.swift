import AegisDesign
import SwiftUI

/// A meal: its name, how many servings the recipe makes, and its
/// ingredients. Saving makes the next revision; days already logged keep
/// the figures they were logged with.
struct FoodMealBuilder: View {
    @ObservedObject var model: FoodModel
    @Environment(\.dismiss) private var dismiss
    @State private var draft: Meal
    @State private var query = ""
    @State private var asking = false
    private let existing: Bool

    init(model: FoodModel, mealID: String?) {
        self.model = model
        let meal = mealID.flatMap { id in model.snapshot.meals.first { $0.id == id } }
        existing = meal != nil
        _draft = State(initialValue: meal ?? Meal(name: "", items: []))
    }

    private var canSave: Bool { !draft.name.trimmingCharacters(in: .whitespaces).isEmpty && !draft.items.isEmpty && draft.servings > 0 }

    var body: some View {
        let foods = model.snapshot.foods
        let per = Plate.nutrients(of: draft, foods: foods)
        FScreen(model: model, title: existing ? "Meal" : "New meal") {
            FPanel(title: "Meal", trailing: existing ? "rev \(draft.rev)" : nil, symbol: "fork.knife") {
                FField(label: "Name", placeholder: "Acme lentil bowl", text: $draft.name)
                FNumberField(label: "Servings the recipe makes", value: $draft.servings).frame(width: 200, alignment: .leading)
            }
            FPanel(title: "Ingredients", trailing: "\(draft.items.count)", symbol: "list.bullet", tint: Palette.ok) {
                if draft.items.isEmpty { FNote("Add the foods this meal is made of.") }
                VStack(spacing: 0) {
                    ForEach(Array(draft.items.enumerated()), id: \.element.foodID) { index, item in
                        if index > 0 { FRule() }
                        HStack(spacing: 8) {
                            Text(foods[item.foodID]?.name ?? "A food not on this phone")
                                .font(FoodStyle.body(14)).foregroundStyle(Palette.text).lineLimit(2)
                            Spacer(minLength: 6)
                            FNumberField(
                                value: Binding(get: { item.grams }, set: { v in set(item.foodID) { $0.grams = v } }), unit: "g"
                            )
                            .frame(width: FoodStyle.scaled(88))
                            FIconButton(symbol: "trash", label: "Remove \(foods[item.foodID]?.name ?? "ingredient")", tint: Palette.crit, size: 32) {
                                draft.items.removeAll { $0.foodID == item.foodID }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            FPanel(title: "Per serving", symbol: "chart.pie", tint: FMacroTint.kcal) {
                HStack(alignment: .top) {
                    FFigure(label: "Energy", value: FoodFormat.whole(per.kcal), unit: "kcal", tint: FMacroTint.kcal, size: 18)
                    FFigure(label: "Protein", value: FoodFormat.whole(per.protein), unit: "g", tint: FMacroTint.protein, size: 18)
                    FFigure(label: "Carbs", value: FoodFormat.whole(per.carbs), unit: "g", tint: FMacroTint.carbs, size: 18)
                    FFigure(label: "Fat", value: FoodFormat.whole(per.fat), unit: "g", tint: FMacroTint.fat, size: 18)
                }
                if !MacroShare.of(per).isEmpty { FMacroSplit(nutrients: per) }
                HStack(alignment: .top) {
                    FFigure(label: "Fiber", value: per["fiber"].map { FoodFormat.num($0) } ?? "not known", unit: per["fiber"] == nil ? nil : "g", tint: FMacroTint.fiber, size: 15)
                    FFigure(label: "Iron", value: per["iron"].map { FoodFormat.num($0) } ?? "not known", unit: per["iron"] == nil ? nil : "mg", tint: Palette.pink, size: 15)
                }
                FNote("Fiber and iron count only the ingredients whose labels give them.", color: Palette.faint)
            }
            FPanel(title: "Add an ingredient", symbol: "plus") {
                FField(label: "", placeholder: "Search your foods", text: $query)
                FRows(data: candidates) { food in
                    Button {
                        draft.items.append(MealItem(foodID: food.id, grams: food.serving.first?.grams ?? 100))
                        query = ""
                    } label: {
                        FRow(title: food.name, detail: "per 100 g", chevron: false, symbol: "leaf", tint: Palette.ok, figures: FoodUI.figures(food.per100g))
                    }
                    .buttonStyle(.plain)
                }
                NavigationLink(value: FoodRoute.foodEditor(id: nil, barcode: nil, name: query.isEmpty ? nil : query, plate: false)) {
                    FRow(title: "New food", detail: "Then come back and add it here", symbol: "plus")
                }
                .buttonStyle(.plain)
                FRule()
                NavigationLink(value: FoodRoute.scanFood) {
                    FRow(title: "Scan one", detail: "A barcode, saved to your foods", symbol: "barcode.viewfinder")
                }
                .buttonStyle(.plain)
            }
            HStack(spacing: 8) {
                FButton("Save", wide: true) {
                    draft.name = draft.name.trimmingCharacters(in: .whitespaces)
                    model.save(draft)
                    dismiss()
                }
                .disabled(!canSave)
                FButton("Save and log", prominent: true, wide: true) {
                    draft.name = draft.name.trimmingCharacters(in: .whitespaces)
                    model.saveAndLog(draft)
                    dismiss()
                }
                .disabled(!canSave)
            }
            FNote("Save and log records one serving now.", color: Palette.faint)
            if existing {
                if asking {
                    FConfirm(
                        question: "Archive \(draft.name)? The days it was logged on keep it; it is no longer offered.", action: "Archive",
                        onCancel: { asking = false },
                        onConfirm: {
                            model.archive(draft)
                            dismiss()
                        })
                } else {
                    FButton("Archive", tint: Palette.crit, wide: true) { asking = true }
                }
            }
        }
        .holdsSwipeBack(whileChanged: draft)
    }

    /// The owner's foods that match and are not in the meal yet.
    private var candidates: [Food] {
        let words = query.lowercased().split(separator: " ")
        let used = Set(draft.items.map(\.foodID))
        return model.snapshot.foods.values
            .filter { food in
                !(food.archived ?? false) && !used.contains(food.id)
                    && words.allSatisfy { (food.name + " " + (food.brand ?? "")).lowercased().contains($0) }
            }
            .sorted { $0.name < $1.name }
            .prefix(query.isEmpty ? 6 : 12)
            .map { $0 }
    }

    private func set(_ foodID: String, _ edit: (inout MealItem) -> Void) {
        guard let index = draft.items.firstIndex(where: { $0.foodID == foodID }) else { return }
        edit(&draft.items[index])
    }
}

/// A food: what the label says per 100 g. A figure left empty is not
/// known, which is not the same as none.
struct FoodEditor: View {
    @ObservedObject var model: FoodModel
    @Environment(\.dismiss) private var dismiss
    private let original: Food?
    private let barcode: String?
    private let plate: Bool

    @State private var name: String
    @State private var brand: String
    @State private var servingLabel: String
    @State private var servingGrams: String
    /// What is typed for each nutrient, by key.
    @State private var figures: [String: String]
    @State private var flags: Set<String>
    @State private var showMicros = false
    @State private var asking = false

    // Caffeine is here so a coffee made by hand counts toward the day's.
    private static let basics = ["kcal", "protein", "carbs", "fat", "fiber", "caffeine"]
    private static let dietFlags = ["meat", "fish", "shellfish", "gelatin"]

    init(model: FoodModel, foodID: String?, barcode: String?, name: String?, plate: Bool) {
        self.model = model
        self.plate = plate
        let food = foodID.flatMap { model.snapshot.foods[$0] }
        original = food
        self.barcode = barcode ?? food?.barcode
        _name = State(initialValue: food?.name ?? name ?? "")
        _brand = State(initialValue: food?.brand ?? "")
        _servingLabel = State(initialValue: food?.serving.first?.label ?? "")
        _servingGrams = State(initialValue: food?.serving.first.map { FoodUI.plain($0.grams) } ?? "")
        _figures = State(initialValue: (food?.per100g ?? [:]).mapValues(FoodUI.plain))
        _flags = State(initialValue: Set(food?.flags ?? []))
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty && FoodUI.parse(figures["kcal"] ?? "") != nil
    }

    var body: some View {
        FScreen(model: model, title: original == nil ? "New food" : "Food") {
            FPanel(title: "Food", trailing: barcode.map { "barcode \($0)" }, symbol: "leaf", tint: Palette.ok) {
                FField(label: "Name", placeholder: "Acme rolled oats", text: $name)
                FField(label: "Brand", placeholder: "Acme", text: $brand)
                HStack(alignment: .bottom, spacing: 8) {
                    FField(label: "Serving", placeholder: "1/2 cup", text: $servingLabel)
                    FField(label: "Grams", placeholder: "40", text: $servingGrams, keyboard: .decimal).frame(width: FoodStyle.scaled(100))
                }
                if let original, original.source == "off", !original.confirmed {
                    FNote("Label data from Open Food Facts; check the figures. Saving marks them as checked.", color: Palette.text)
                }
            }
            FPanel(title: "Per 100 g", symbol: "chart.pie", tint: FMacroTint.kcal) {
                ForEach(NutrientInfo.all.filter { Self.basics.contains($0.key) }, id: \.key) { field($0) }
                Button { showMicros.toggle() } label: {
                    FRow(
                        title: "Vitamins and minerals", detail: "Leave empty what the label does not say",
                        value: showMicros ? "hide" : "\(NutrientInfo.all.filter { $0.micro && FoodUI.parse(figures[$0.key] ?? "") != nil }.count) filled",
                        chevron: false)
                }
                .buttonStyle(.plain)
                if showMicros {
                    ForEach(NutrientInfo.all.filter(\.micro), id: \.key) { field($0) }
                }
            }
            FPanel(title: "Contains", symbol: "exclamationmark.triangle", tint: Palette.warn) {
                ForEach(Self.dietFlags, id: \.self) { flag in
                    FSwitch(title: flag.capitalized, isOn: Binding(
                        get: { flags.contains(flag) },
                        set: { on in if on { flags.insert(flag) } else { flags.remove(flag) } }))
                }
            }
            FButton(plate ? "Save and add to plate" : "Save", prominent: true, wide: true) { save() }.disabled(!canSave)
            if !canSave { FNote("A food needs a name and its energy per 100 g.", color: Palette.faint) }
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
        .holdsSwipeBack(whileChanged: [name, brand, servingLabel, servingGrams, flags.sorted().joined(), figures.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined()])
    }

    private func field(_ info: NutrientInfo) -> some View {
        HStack(spacing: 8) {
            Rectangle().fill(FMacroTint.of(info.key).opacity(info.micro ? 0 : 1)).frame(width: 6, height: 6)
            Text(info.label).font(FoodStyle.body(13)).foregroundStyle(info.micro ? Palette.dim : FMacroTint.of(info.key))
            Spacer(minLength: 8)
            FField(label: "", text: Binding(get: { figures[info.key] ?? "" }, set: { figures[info.key] = $0 }), keyboard: .decimal)
                .frame(width: FoodStyle.scaled(96))
                .accessibilityLabel(info.label)
            Text(FoodUI.unit(info.unit)).font(FoodStyle.mono(10)).foregroundStyle(Palette.dim).frame(width: FoodStyle.scaled(30), alignment: .leading)
        }
    }

    private func save() {
        var per: Nutrients = [:]
        for (key, text) in figures {
            if let v = FoodUI.parse(text) { per[key] = v }
        }
        var food = original ?? Food(name: "", per100g: [:])
        food.name = name.trimmingCharacters(in: .whitespaces)
        let brandText = brand.trimmingCharacters(in: .whitespaces)
        food.brand = brandText.isEmpty ? nil : brandText
        food.barcode = barcode
        food.per100g = per
        if let grams = FoodUI.parse(servingGrams), grams > 0 {
            let label = servingLabel.trimmingCharacters(in: .whitespaces)
            let first = Serving(label: label.isEmpty ? "1 serving" : label, grams: grams)
            food.serving = [first] + food.serving.dropFirst()
        } else if original == nil {
            food.serving = []
        }
        // The owner's switches decide the four diet flags; any other flag stays.
        food.flags = food.flags.filter { !Self.dietFlags.contains($0) && $0 != "unknown" } + Self.dietFlags.filter(flags.contains)
        food.confirmed = true
        model.save(food)
        if plate { model.add(PlateItem(.food(food, grams: food.serving.first?.grams ?? 100))) }
        dismiss()
    }
}
