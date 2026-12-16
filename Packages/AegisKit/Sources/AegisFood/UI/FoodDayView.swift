import AegisDesign
import SwiftUI

/// One day's entries in time order, and its totals.
struct FoodDayView: View {
    @ObservedObject var model: FoodModel
    let day: String

    /// The entry whose amount is being changed, and the amount typed.
    @State private var editing: String?
    @State private var amount = 1.0

    var body: some View {
        let entries = model.snapshot.entries(on: day)
        let totals = model.snapshot.totals(on: day)
        let isToday = day == model.today
        FScreen(model: model, title: isToday ? "Today" : FoodUI.day(day)) {
            FPanel(title: "Entries", trailing: "\(entries.count)") {
                if entries.isEmpty { FNote("Nothing logged on this day.") }
                FRows(data: entries) { entry in row(entry) }
                FRule()
                FSwitch(title: "Day complete", isOn: Binding(get: { model.isComplete(day) }, set: { model.setComplete($0, day: day) }))
            }
            FPanel(title: "Totals") {
                figure("Energy", totals.totals.kcal, "kcal")
                figure("Protein", totals.totals.protein, "g")
                figure("Carbohydrate", totals.totals.carbs, "g")
                figure("Fat", totals.totals.fat, "g")
                if let fiber = totals.totals["fiber"] { figure("Fiber", fiber, "g") }
                let micros = NutrientInfo.all.filter { $0.micro && totals.totals[$0.key] != nil }
                if !micros.isEmpty {
                    FRule()
                    FLabel("Vitamins and minerals", size: 9)
                    ForEach(micros, id: \.key) { info in
                        figure(info.label, totals.totals[info.key] ?? 0, FoodUI.unit(info.unit))
                    }
                }
                FoodFloorNote(share: totals.microShare, of: isToday ? "today's" : "this day's")
            }
        }
    }

    private func figure(_ label: String, _ value: Double, _ unit: String) -> some View {
        HStack {
            Text(label).font(FoodStyle.body(13)).foregroundStyle(Palette.dim)
            Spacer()
            Text("\(value >= 100 ? FoodFormat.whole(value) : FoodFormat.num(value)) \(unit)")
                .font(FoodStyle.mono(13)).foregroundStyle(Palette.text)
        }
        .accessibilityElement(children: .combine)
    }

    /// What an entry's amount is counted in.
    private func measure(_ entry: Entry) -> (value: Double, unit: String) {
        if let grams = entry.grams { return (grams, "g") }
        if let servings = entry.servings { return (servings, "serv") }
        return (1, "times")
    }

    @ViewBuilder
    private func row(_ entry: Entry) -> some View {
        let was = measure(entry)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(entry.name).font(FoodStyle.body(14)).foregroundStyle(Palette.text).lineLimit(2)
                    Text("\(FoodUI.clock(entry.at))  \(FoodUI.line(entry.nutrients))")
                        .font(FoodStyle.mono(11)).foregroundStyle(Palette.dim).lineLimit(1).minimumScaleFactor(0.8)
                }
                Spacer(minLength: 6)
                Menu {
                    if entry.isEstimate { Button("Confirm") { model.confirm(entry) } }
                    Button("Again") { model.again(entry) }
                    Button("Change amount") {
                        amount = was.value
                        editing = entry.id
                    }
                    Button("Remove") { model.remove(entry) }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: FoodStyle.scaled(14), weight: .semibold))
                        .foregroundStyle(Palette.dim).frame(width: 40, height: FoodStyle.minTarget).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Actions for \(entry.name)")
            }
            if entry.isEstimate {
                HStack(spacing: 8) {
                    FLabel("Estimate", color: Palette.text, size: 9)
                    Spacer()
                    FButton("Confirm") { model.confirm(entry) }
                }
            }
            if editing == entry.id {
                HStack(spacing: 8) {
                    FNumberField(value: $amount, unit: was.unit).frame(width: 110)
                    FButton("Set", wide: true) {
                        if amount > 0, was.value > 0 { model.setAmount(entry, factor: amount / was.value) }
                        editing = nil
                    }
                    FButton("Cancel", tint: Palette.dim) { editing = nil }
                }
            }
        }
        .padding(.vertical, 4)
    }
}
