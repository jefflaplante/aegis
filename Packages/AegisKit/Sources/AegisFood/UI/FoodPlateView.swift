import AegisDesign
import SwiftUI

/// The plate, pinned under the log sheet while anything is on it: each
/// item with its amount, a meal's ingredients to change for this once,
/// the day's targets with the plate on them and what would bring it
/// closer, when it was eaten, the split of its energy, the totals, and Log.
struct FoodPlateView: View {
    @ObservedObject var model: FoodModel
    /// Nil is now, read at the moment Log is pressed.
    @State private var at: Date?
    @State private var open: Set<String> = []
    @State private var folded = false
    @State private var targets = true

    var body: some View {
        if !model.plate.isEmpty {
            let total = Plate.total(model.plate)
            VStack(alignment: .leading, spacing: 8) {
                Button { folded.toggle() } label: {
                    HStack(spacing: 8) {
                        Rectangle().fill(Palette.accent).frame(width: 3, height: 10)
                        FLabel("Plate", color: Palette.accent)
                        FLabel(FoodUI.count(model.plate.count, "item", "items"), color: Palette.faint, size: 9)
                        if model.amending { FLabel("onto \(FoodUI.day(model.targetDay))", color: Palette.warn, size: 9) }
                        Spacer()
                        Image(systemName: folded ? "chevron.up" : "chevron.down")
                            .font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.faint)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(folded ? "Show the plate" : "Fold the plate")

                if !folded {
                    // As tall as what is on it, up to a limit; past that it scrolls.
                    ScrollView(.vertical) {
                        VStack(alignment: .leading, spacing: 8) {
                            items
                            if let plan = model.mealPlan(at: at) {
                                FRule()
                                FMealTargets(model: model, plan: plan, open: $targets)
                            }
                        }
                    }
                    .frame(maxHeight: 270)
                    .fixedSize(horizontal: false, vertical: true)
                    // On a narrow phone the day and time take the whole row,
                    // and the label gives way to them.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) {
                            FLabel("Eaten at", size: 9).fixedSize()
                            Spacer(minLength: 4)
                            eatenAt
                        }
                        eatenAt.frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
                FMacroSplit(nutrients: total)
                HStack(spacing: 10) {
                    FoodUI.figures(total).font(FoodStyle.mono(12)).lineLimit(1).minimumScaleFactor(0.7)
                    Spacer(minLength: 8)
                    FButton("Log", prominent: true) {
                        model.logPlate(at: at)
                        at = nil
                        open = []
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(Palette.deep)
            .overlay(alignment: .top) { Rectangle().fill(Palette.accent.opacity(0.5)).frame(height: 1) }
        }
    }

    private var eatenAt: some View {
        // Unset, it shows when Log would put the plate: now, or on the day
        // being amended.
        FTimeStepper(date: Binding(get: { at ?? model.plateMoment }, set: { at = $0 }), showsDay: true, label: "Eaten at")
    }

    private var items: some View {
        VStack(spacing: 0) {
            ForEach(Array(model.plate.enumerated()), id: \.element.id) { index, item in
                if index > 0 { FRule() }
                row(item).padding(.vertical, 4)
            }
        }
    }

    @ViewBuilder
    private func row(_ item: PlateItem) -> some View {
        let foods = model.snapshot.foods
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).font(FoodStyle.body(14)).foregroundStyle(Palette.text).lineLimit(1)
                FoodUI.figures(item.nutrients).font(FoodStyle.mono(11)).lineLimit(1)
                if item.isChanged(foods: foods) { FLabel("changed for this entry", color: Palette.text, size: 9) }
            }
            Spacer(minLength: 6)
            switch item.what {
            case .food(let food, let grams):
                FNumberField(value: Binding(get: { grams }, set: { v in change(item.id) { $0.what = .food(food, grams: v) } }), unit: "g")
                    .frame(width: 88)
            case .meal(_, let servings, _):
                FNumberField(
                    value: Binding(get: { servings }, set: { v in change(item.id) { $0 = Self.withServings($0, v, foods: foods) } }),
                    unit: "serv"
                )
                .frame(width: 88)
                FIconButton(
                    symbol: open.contains(item.id) ? "chevron.up" : "list.bullet",
                    label: open.contains(item.id) ? "Hide the ingredients of \(item.name)" : "Show the ingredients of \(item.name)", size: 32
                ) {
                    if open.contains(item.id) { open.remove(item.id) } else { open.insert(item.id) }
                }
            case .quick:
                EmptyView()
            }
            FIconButton(symbol: "xmark", label: "Take \(item.name) off the plate", size: 32) {
                model.plate.removeAll { $0.id == item.id }
            }
        }
        if case .meal(_, _, let parts) = item.what, open.contains(item.id) {
            VStack(spacing: 4) {
                ForEach(parts, id: \.foodID) { part in
                    HStack(spacing: 8) {
                        Text(part.name).font(FoodStyle.body(12)).foregroundStyle(Palette.dim).lineLimit(1)
                        Spacer(minLength: 6)
                        FNumberField(
                            value: Binding(
                                get: { part.grams },
                                set: { v in
                                    // Nothing typed yet is not "remove": that is the button's.
                                    guard v > 0 else { return }
                                    change(item.id) { $0 = Plate.override($0, foodID: part.foodID, grams: v, foods: foods) }
                                }),
                            unit: "g"
                        )
                        .frame(width: 88)
                        FIconButton(symbol: "minus", label: "Leave \(part.name) out this once", size: 32) {
                            change(item.id) { $0 = Plate.override($0, foodID: part.foodID, grams: 0, foods: foods) }
                        }
                    }
                }
                if parts.isEmpty { FNote("No ingredients left.") }
            }
            .padding(.leading, 12)
        }
    }

    private func change(_ id: String, _ edit: (inout PlateItem) -> Void) {
        guard let index = model.plate.firstIndex(where: { $0.id == id }) else { return }
        edit(&model.plate[index])
    }

    /// A meal for another number of servings. Ingredients changed for
    /// this once keep their change and scale with the rest.
    static func withServings(_ item: PlateItem, _ servings: Double, foods: [String: Food]) -> PlateItem {
        guard case .meal(let meal, let old, let items) = item.what, servings > 0 else { return item }
        var out = item
        if item.isChanged(foods: foods), old > 0 {
            let f = servings / old
            out.what = .meal(meal, servings: servings, items: items.map {
                EntryItem(foodID: $0.foodID, name: $0.name, grams: FoodMath.round2($0.grams * f), nutrients: $0.nutrients.scaled(f))
            })
        } else {
            out.what = .meal(meal, servings: servings, items: Plate.items(of: meal, servings: servings, foods: foods))
        }
        return out
    }
}
