import AegisDesign
import SwiftUI

/// The plate, pinned under the log sheet while anything is on it: each
/// item with its amount in its own unit (eggs, cups, slices, grams), a
/// meal's ingredients to change for this once, the totals, when it was
/// eaten, saving it as a meal, and Log. Once logged, a line says what
/// went in, with Undo.
struct FoodPlateView: View {
    @ObservedObject var model: FoodModel
    /// Nil is now, read at the moment Log is pressed.
    @State private var at: Date?
    @State private var open: Set<String> = []
    @State private var folded = false
    @State private var showsTime = false
    @State private var showsFit = false
    @State private var targets = true
    @State private var naming = false
    @State private var mealName = ""
    @State private var savedMeal: String?

    var body: some View {
        if !model.plate.isEmpty {
            tray
        } else if !model.lastLogged.isEmpty {
            logged
        }
    }

    // MARK: Logged

    private var logged: some View {
        let entries = model.lastLogged
        let n = Plate.sum(entries.map(\.nutrients))
        return HStack(spacing: 10) {
            Image(systemName: "checkmark").font(.system(size: FoodStyle.scaled(15), weight: .bold)).foregroundStyle(Palette.ok)
            Text("Logged \(FoodUI.count(entries.count, "item", "items")) · \(FoodFormat.whole(n.kcal)) kcal · \(FoodFormat.whole(n.protein)) g protein")
                .font(FoodStyle.body(13)).foregroundStyle(Palette.text).lineLimit(2)
            Spacer(minLength: 6)
            Button { model.undoLog() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.uturn.backward").font(.system(size: FoodStyle.scaled(12), weight: .semibold))
                    Text("Undo").font(FoodStyle.body(14).weight(.medium))
                }
                .foregroundStyle(Palette.text)
                .padding(.horizontal, 12).frame(height: FoodStyle.scaled(40))
                .overlay(Rectangle().strokeBorder(Palette.line, lineWidth: 1))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Undo: take those entries out of the log")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(Palette.deep)
        .overlay(alignment: .top) { Rectangle().fill(Palette.ok).frame(height: 1) }
        // It goes by itself after a while, as such a note does.
        .task(id: entries.map(\.id)) {
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            if !Task.isCancelled, model.lastLogged.map(\.id) == entries.map(\.id) { model.forgetLogged() }
        }
    }

    // MARK: The tray

    private var tray: some View {
        let total = Plate.total(model.plate)
        let n = model.plate.count
        return VStack(alignment: .leading, spacing: 6) {
            Button { folded.toggle() } label: {
                HStack(spacing: 8) {
                    FLabel("Plate", color: Palette.accent)
                    FLabel(FoodUI.count(n, "item", "items"), color: Palette.faint, size: 9)
                    if model.amending { FLabel("onto \(FoodUI.day(model.targetDay))", color: Palette.warn, size: 9) }
                    Spacer()
                    if !folded { Text("count each in its own unit").font(FoodStyle.body(11)).foregroundStyle(Palette.faint) }
                    Image(systemName: folded ? "chevron.up" : "chevron.down")
                        .font(.system(size: FoodStyle.scaled(11), weight: .semibold)).foregroundStyle(Palette.faint)
                }
                .frame(minHeight: FoodStyle.scaled(24))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(folded ? "Show the plate" : "Fold the plate")

            if !folded {
                // As tall as what is on it, up to a limit; past that it scrolls.
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(model.plate) { item in
                            row(item)
                            FRule()
                        }
                        if showsFit, let plan = model.mealPlan(at: at) {
                            FMealTargets(model: model, plan: plan, open: $targets).padding(.top, 6)
                        }
                    }
                }
                .frame(maxHeight: 250)
                .fixedSize(horizontal: false, vertical: true)
                if showsTime {
                    // Unset, it shows when Log would put the plate: now, or on
                    // the day being amended.
                    FTimeStepper(date: Binding(get: { at ?? model.plateMoment }, set: { at = $0 }), showsDay: true, label: "Eaten at")
                }
            }
            totals(total)
            if TextSize.stacks {
                HStack(spacing: 8) { tools }
                log(n)
            } else {
                HStack(spacing: 8) {
                    tools
                    log(n)
                }
            }
            if let savedMeal { FNote("Saved \(savedMeal) to your meals.", color: Palette.text) }
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, 10)
        .background(Palette.deep)
        .overlay(alignment: .top) { Rectangle().fill(Palette.accent.opacity(0.7)).frame(height: 1) }
        .alert("Save the plate as a meal", isPresented: $naming) {
            TextField("Name", text: $mealName)
            Button("Save") {
                if let meal = model.savePlateAsMeal(named: mealName) { savedMeal = meal.name }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("One serving of the meal is what is on the plate now. Quick lines are left out.")
        }
        .onChange(of: model.plate.count) { _, _ in savedMeal = nil }
    }

    /// When it was eaten, save as a meal, how it fits.
    @ViewBuilder private var tools: some View {
        Button { showsTime.toggle() } label: {
            HStack(spacing: 6) {
                Image(systemName: "clock").font(.system(size: FoodStyle.scaled(14)))
                Text(at.map { $0.formatted(date: .omitted, time: .shortened) } ?? (model.amending ? FoodUI.day(model.targetDay) : "Now"))
                    .font(FoodStyle.body(14).weight(.medium)).lineLimit(1)
            }
            .foregroundStyle(showsTime || at != nil ? Palette.accent : Palette.dim)
            .padding(.horizontal, 12).frame(height: Self.bar)
            .overlay(FChamfer(cut: 6).strokeBorder(Palette.line, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Eaten at")
        .accessibilityValue(at.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "now")
        square("square.and.arrow.down", label: "Save the plate as a meal") {
            mealName = ""
            naming = true
        }
        if model.mealPlan(at: at) != nil {
            square("chart.pie", label: showsFit ? "Hide how the plate fits this meal" : "How the plate fits this meal", on: showsFit) {
                showsFit.toggle()
            }
        }
    }

    private func log(_ n: Int) -> some View {
        Button {
            model.logPlate(at: at)
            at = nil
            open = []
            showsTime = false
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "checkmark").font(.system(size: FoodStyle.scaled(15), weight: .bold))
                Text(n == 1 ? "Log 1 item" : "Log all \(n)").font(FoodStyle.body(16).weight(.semibold)).lineLimit(1)
            }
            .foregroundStyle(Palette.void)
            .frame(maxWidth: .infinity, minHeight: Self.bar)
            .background(FChamfer(cut: 6).fill(Palette.accent))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // Command-Return from anywhere in the sheet, the search box too.
        .keyboardShortcut(.return, modifiers: .command)
        .help("Log the plate (⌘↩)")
    }

    /// The height of the bottom row: in large text, not all of the text's
    /// growth, so that the food above keeps some room over the keyboard.
    private static var bar: CGFloat { 48 * min(TextSize.scale, 1.15) }

    private func square(_ symbol: String, label: String, on: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: FoodStyle.scaled(15))).foregroundStyle(on ? Palette.accent : Palette.dim)
                .frame(width: Self.bar, height: Self.bar)
                .overlay(FChamfer(cut: 6).strokeBorder(on ? Palette.accent : Palette.line, lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func totals(_ n: Nutrients) -> some View {
        HStack(spacing: 10) {
            figure(n.kcal, "kcal", FMacroTint.kcal)
            figure(n.protein, "P", FMacroTint.protein)
            figure(n.carbs, "C", FMacroTint.carbs)
            figure(n.fat, "F", FMacroTint.fat)
            Spacer(minLength: 0)
        }
        .font(FoodStyle.mono(12))
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }

    private func figure(_ v: Double, _ unit: String, _ tint: Color) -> some View {
        Text(FoodFormat.whole(v)).foregroundColor(tint) + Text(" \(unit)").foregroundColor(Palette.faint)
    }

    // MARK: A line

    @ViewBuilder
    private func row(_ item: PlateItem) -> some View {
        let foods = model.snapshot.foods
        let amount = FoodUnits.amount(of: item)
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: FoodPickLook.symbol(item)).font(.system(size: FoodStyle.scaled(14))).foregroundStyle(FoodPickLook.tint(item))
                    .frame(width: FoodStyle.scaled(16))
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.name).font(FoodStyle.body(15)).foregroundStyle(Palette.text).lineLimit(TextSize.lines)
                    if item.isChanged(foods: foods) { FLabel("changed for this entry", color: Palette.text, size: 9) }
                }
                Spacer(minLength: 6)
                (Text(FoodFormat.whole(item.nutrients.kcal)).foregroundColor(FMacroTint.kcal)
                    + Text(" kcal").foregroundColor(Palette.faint).font(FoodStyle.mono(11)))
                    .font(FoodStyle.mono(13).weight(.medium))
                Button {
                    model.plate.removeAll { $0.id == item.id }
                } label: {
                    Image(systemName: "xmark").font(.system(size: FoodStyle.scaled(11), weight: .semibold)).foregroundStyle(Palette.faint)
                        .frame(width: FoodStyle.scaled(32), height: FoodStyle.scaled(32)).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Take \(item.name) off the plate")
            }
            if let amount {
                RowOrColumn(spacing: 6) {
                    stepper(item, amount: amount)
                    if !TextSize.stacks { Spacer(minLength: 4) }
                    if case .meal = item.what {
                        Button {
                            if open.contains(item.id) { open.remove(item.id) } else { open.insert(item.id) }
                        } label: {
                            Text(open.contains(item.id) ? "hide" : "ingredients").font(FoodStyle.mono(12))
                                .foregroundStyle(open.contains(item.id) ? Palette.accent : Palette.dim)
                                .padding(.horizontal, 8).frame(height: FoodStyle.scaled(30))
                                .overlay(Rectangle().strokeBorder(Palette.line, lineWidth: 1))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(open.contains(item.id) ? "Hide the ingredients of \(item.name)" : "Show the ingredients of \(item.name)")
                    } else if amount.units.count > 1 {
                        units(item, amount: amount)
                    }
                }
                .padding(.leading, 24)
            }
            if case .meal(_, _, let parts) = item.what, open.contains(item.id) {
                ingredients(item, parts: parts, foods: foods)
            }
        }
        .padding(.vertical, 7)
    }

    private func stepper(_ item: PlateItem, amount: FoodUnits.Amount) -> some View {
        HStack(spacing: 6) {
            stepButton("minus", label: "Less \(item.name)") { change(item.id) { FoodUnits.step($0, by: -1, foods: model.snapshot.foods) } }
                .disabled(amount.quantity <= amount.unit.step + 1e-9)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(FoodUnits.format(amount.quantity)).font(FoodStyle.mono(14).weight(.medium)).foregroundStyle(Palette.text)
                Text(FoodUnits.name(amount.unit, amount.quantity)).font(FoodStyle.mono(11)).foregroundStyle(Palette.dim)
            }
            .frame(minWidth: FoodStyle.scaled(96))
            .accessibilityElement(children: .combine)
            stepButton("plus", label: "More \(item.name)") { change(item.id) { FoodUnits.step($0, by: 1, foods: model.snapshot.foods) } }
        }
    }

    private func stepButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: FoodStyle.scaled(12), weight: .medium)).foregroundStyle(Palette.text)
                .frame(width: FoodStyle.scaled(36), height: FoodStyle.scaled(34))
                .overlay(Rectangle().strokeBorder(Palette.line, lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    /// Up to three of the food's units and grams: switching keeps the amount.
    private func units(_ item: PlateItem, amount: FoodUnits.Amount) -> some View {
        let shown = Array(amount.units.filter { $0.name != "g" }.prefix(3)) + amount.units.filter { $0.name == "g" }
        return HStack(spacing: 4) {
            ForEach(shown) { unit in
                let on = unit.name == amount.unit.name
                Button {
                    change(item.id) { FoodUnits.switchUnit($0, to: unit.name) }
                } label: {
                    Text(unit.name).font(FoodStyle.mono(12).weight(.medium)).lineLimit(1)
                        .foregroundStyle(on ? Palette.void : Palette.dim)
                        .padding(.horizontal, 8).frame(minWidth: FoodStyle.scaled(34), minHeight: FoodStyle.scaled(30))
                        .background(on ? Palette.accent : Color.clear)
                        .overlay(Rectangle().strokeBorder(on ? Palette.accent : Palette.line, lineWidth: 1))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Count \(item.name) in \(unit.name == "g" ? "grams" : unit.name)")
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }

    private func ingredients(_ item: PlateItem, parts: [EntryItem], foods: [String: Food]) -> some View {
        VStack(spacing: 4) {
            ForEach(parts, id: \.foodID) { part in
                HStack(spacing: 8) {
                    Text(part.name).font(FoodStyle.body(12)).foregroundStyle(Palette.dim).lineLimit(TextSize.lines)
                    Spacer(minLength: 6)
                    FNumberField(
                        value: Binding(
                            get: { part.grams },
                            set: { v in
                                // Nothing typed yet is not "remove": that is the button's.
                                guard v > 0 else { return }
                                change(item.id) { Plate.override($0, foodID: part.foodID, grams: v, foods: foods) }
                            }),
                        unit: "g"
                    )
                    .frame(width: FoodStyle.scaled(88))
                    FIconButton(symbol: "minus", label: "Leave \(part.name) out this once", size: 32) {
                        change(item.id) { Plate.override($0, foodID: part.foodID, grams: 0, foods: foods) }
                    }
                }
            }
            if parts.isEmpty { FNote("No ingredients left.") }
        }
        .padding(.leading, 24)
    }

    private func change(_ id: String, _ edit: (PlateItem) -> PlateItem) {
        guard let index = model.plate.firstIndex(where: { $0.id == id }) else { return }
        model.plate[index] = edit(model.plate[index])
    }

    /// A meal for another number of servings. Ingredients changed for
    /// this once keep their change and scale with the rest.
    static func withServings(_ item: PlateItem, _ servings: Double, foods: [String: Food]) -> PlateItem {
        guard case .meal(_, let old, _) = item.what, servings > 0, old > 0 else { return item }
        return Plate.scaled(item, by: servings / old, foods: foods)
    }
}
