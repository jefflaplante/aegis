import AegisDesign
import SwiftUI

/// One day's entries in time order, and its totals. The arrows step to
/// the day before or after; Add to this day sends the log sheet back to
/// log onto it.
struct FoodDayView: View {
    @ObservedObject var model: FoodModel
    @State private var day: String
    /// Makes the sheet add to a day and goes back to it.
    let add: (String) -> Void

    init(model: FoodModel, day: String, add: @escaping (String) -> Void = { _ in }) {
        self.model = model
        _day = State(initialValue: day)
        self.add = add
    }

    /// The entry whose amount is being changed, and the amount typed.
    @State private var editing: String?
    @State private var acting: String?
    @State private var amount = 1.0
    /// The entry whose time or name is being changed.
    @State private var timing: String?
    @State private var time = Date()
    @State private var naming: String?
    @State private var name = ""

    var body: some View {
        let entries = model.snapshot.entries(on: day)
        let totals = model.snapshot.totals(on: day)
        let alcohol = model.snapshot.drinks(on: day)
        let isToday = day == model.today
        FScreen(model: model, title: isToday ? "Today" : FoodUI.day(day)) {
            stepper(isToday: isToday)
            if let removed = model.lastRemoved {
                HStack(spacing: 10) {
                    FSymbol("trash", tint: Palette.crit)
                    FNote("Removed \(removed.name).", color: Palette.text)
                    Spacer(minLength: 6)
                    FButton("Undo", tint: Palette.warn) { model.undoRemove() }
                }
                .padding(10)
                .overlay(FChamfer(cut: 7).strokeBorder(Palette.warn.opacity(0.5), lineWidth: 1))
            }
            FPanel(title: "Entries", trailing: "\(entries.count)", symbol: "list.bullet") {
                if entries.isEmpty { FNote("Nothing logged on this day.") }
                FRows(data: entries) { entry in row(entry) }
                FRule()
                FSwitch(title: "Day complete", isOn: Binding(get: { model.isComplete(day) }, set: { model.setComplete($0, day: day) }))
                FButton(isToday ? "Add to today" : "Add to this day", prominent: true, wide: true) { add(day) }
                    .accessibilityHint("Goes back to logging, onto \(isToday ? "today" : FoodUI.day(day))")
            }
            FPanel(title: "Totals", symbol: "sum") {
                HStack(alignment: .top) {
                    FFigure(label: "Energy", value: FoodFormat.whole(totals.totals.kcal), unit: "kcal", tint: FMacroTint.kcal)
                    FFigure(label: "Protein", value: FoodFormat.whole(totals.totals.protein), unit: "g", tint: FMacroTint.protein)
                    FFigure(label: "Carbs", value: FoodFormat.whole(totals.totals.carbs), unit: "g", tint: FMacroTint.carbs)
                    FFigure(label: "Fat", value: FoodFormat.whole(totals.totals.fat), unit: "g", tint: FMacroTint.fat)
                }
                if !MacroShare.of(totals.totals).isEmpty { FMacroSplit(nutrients: totals.totals) }
                if let fiber = totals.totals["fiber"] { figure("Fiber", fiber, "g", FMacroTint.fiber) }
                if alcohol.alcoholG > 0 {
                    FRule()
                    FoodAlcoholLine(
                        alcohol: alcohol, stdDrinkG: model.snapshot.settings.standardDrinkG, room: isToday ? model.todayRoom : nil)
                }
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

    /// The day before and the day after, as far as this phone holds days
    /// and no further than today.
    private func stepper(isToday: Bool) -> some View {
        let before = FoodTime.addDays(day, -1)
        let after = FoodTime.addDays(day, 1)
        return HStack(spacing: 8) {
            FIconButton(symbol: "chevron.left", label: "The day before, \(FoodUI.day(before))", size: 36) { step(to: before) }
                .disabled(before < model.oldestAmendable)
            Spacer(minLength: 4)
            VStack(spacing: 2) {
                FLabel(isToday ? "Today" : FoodUI.day(day), color: Palette.text, size: 11)
                if !isToday, day == FoodTime.addDays(model.today, -1) { FLabel("Yesterday", size: 8) }
            }
            Spacer(minLength: 4)
            FIconButton(symbol: "chevron.right", label: "The day after, \(FoodUI.day(after))", size: 36) { step(to: after) }
                .disabled(isToday)
        }
    }

    private func step(to other: String) {
        editing = nil
        acting = nil
        timing = nil
        naming = nil
        day = other
    }

    private func figure(_ label: String, _ value: Double, _ unit: String, _ tint: Color? = nil) -> some View {
        HStack(spacing: 6) {
            if let tint { Rectangle().fill(tint).frame(width: 6, height: 6) }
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
                FSymbol(FoodUI.symbol(entry), tint: entry.isDrink ? FMacroTint.alcohol : Palette.accent)
                VStack(alignment: .leading, spacing: 3) {
                    Text(entry.name).font(FoodStyle.body(14)).foregroundStyle(Palette.text).lineLimit(2)
                    (Text("\(FoodUI.clock(entry.at))  ").foregroundColor(Palette.dim) + FoodUI.figures(entry))
                        .font(FoodStyle.mono(11)).lineLimit(TextSize.lines).minimumScaleFactor(0.8)
                }
                Spacer(minLength: 6)
                FIconButton(
                    symbol: "ellipsis", label: "Actions for \(entry.name)",
                    tint: acting == entry.id ? Palette.accent : Palette.dim, size: 40
                ) { acting = acting == entry.id ? nil : entry.id }
            }
            if acting == entry.id {
                // The app's own row of actions where the system's menu would be.
                VStack(spacing: 6) {
                    HStack(spacing: 6) {
                        FButton(day == model.today ? "Again" : "Again today", tint: Palette.ok, wide: true) {
                            model.again(entry)
                            acting = nil
                        }
                        FButton("Amount", wide: true) {
                            amount = was.value
                            editing = entry.id
                            acting = nil
                        }
                        FButton("Time", wide: true) {
                            time = FoodTime.date(stamp: entry.at) ?? Date()
                            timing = entry.id
                            acting = nil
                        }
                    }
                    HStack(spacing: 6) {
                        FButton("Rename", wide: true) {
                            name = entry.name
                            naming = entry.id
                            acting = nil
                        }
                        // No question first: the Undo above the list puts it back.
                        FButton("Remove", tint: Palette.crit, wide: true) {
                            model.remove(entry)
                            acting = nil
                        }
                    }
                }
            }
            if timing == entry.id {
                VStack(alignment: .leading, spacing: 6) {
                    FTimeStepper(date: $time, step: 15, showsDay: true, label: "Eaten")
                    HStack(spacing: 8) {
                        FButton("Set", wide: true) {
                            model.setTime(entry, at: time)
                            timing = nil
                        }
                        FButton("Cancel", tint: Palette.dim) { timing = nil }
                    }
                }
            }
            if naming == entry.id {
                HStack(alignment: .bottom, spacing: 8) {
                    FField(label: "", placeholder: "Name", text: $name)
                    FButton("Set") {
                        model.rename(entry, to: name)
                        naming = nil
                    }
                    FButton("Cancel", tint: Palette.dim) { naming = nil }
                }
            }
            if entry.isEstimate {
                HStack(spacing: 8) {
                    FBadge("Estimate", tint: Palette.warn)
                    Spacer()
                    FButton("Confirm") { model.confirm(entry) }
                }
            }
            if editing == entry.id {
                HStack(spacing: 8) {
                    FNumberField(value: $amount, unit: was.unit).frame(width: FoodStyle.scaled(110))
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
