import AegisDesign
import SwiftUI

// Drinks on the log sheet: the recent ones under Copy, the builder reached
// from Quick, and the settings fuel keeps for them. A drink is logged like
// food and shown the same way: as figures. Nothing here marks an amount.

/// A figure between a minus and a plus: the app's own control where the
/// system's stepper would be.
struct FStepper: View {
    let value: String
    let less: String
    let more: String
    var canLess = true
    var canMore = true
    var width: CGFloat = 44
    let onLess: () -> Void
    let onMore: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            FIconButton(symbol: "minus", label: less, size: 40, action: onLess).disabled(!canLess)
            Text(value).font(FoodStyle.mono(14)).foregroundStyle(Palette.text).monospacedDigit().lineLimit(1)
                .minimumScaleFactor(0.7).frame(minWidth: width)
            FIconButton(symbol: "plus", label: more, size: 40, action: onMore).disabled(!canMore)
        }
    }
}

/// The drinks logged lately: plus logs one more now, minus removes the
/// latest one logged today.
struct FoodDrinksPanel: View {
    @ObservedObject var model: FoodModel

    var body: some View {
        let recent = model.recentDrinks
        FPanel(title: "Drinks", trailing: recent.isEmpty ? nil : "today", symbol: "wineglass", tint: FMacroTint.alcohol) {
            if recent.isEmpty { FNote("No drinks are on this phone yet.") }
            FRows(data: recent) { drink in
                HStack(spacing: 8) {
                    FSymbol("wineglass", tint: FMacroTint.alcohol)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(drink.entry.name).font(FoodStyle.body(14)).foregroundStyle(Palette.text).lineLimit(2)
                        Text(detail(drink.entry)).font(FoodStyle.mono(11)).foregroundStyle(Palette.dim).lineLimit(2)
                    }
                    Spacer(minLength: 6)
                    FStepper(
                        value: "\(drink.today.count)", less: "Remove the latest \(drink.entry.name) logged today",
                        more: "Log one more \(drink.entry.name) now", canLess: !drink.today.isEmpty, width: 24,
                        onLess: { model.oneLess(drink) }, onMore: { model.oneMore(drink) })
                }
                .padding(.vertical, TextSize.rowPadding).frame(minHeight: FoodStyle.minTarget)
                .padding(.vertical, 2)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("\(drink.entry.name), \(drink.today.count) today")
            }
            if !recent.isEmpty { FRule() }
            NavigationLink(value: FoodRoute.drinkBuilder) {
                FRow(title: "Build a drink", detail: "Beer, wine, spirit or cider, by glass or by weight", symbol: "plus", tint: FMacroTint.alcohol)
            }
            .buttonStyle(.plain)
        }
    }

    private func detail(_ entry: Entry) -> String {
        let n = entry.nutrients
        return [FoodUI.pour(entry, in: model.snapshot.foods), "\(FoodFormat.num(n.alcohol)) g alcohol", FoodUI.kcal(n)]
            .compactMap { $0 }.joined(separator: "  ")
    }
}

/// The drink builder: a kind, a glass or a scale reading, and a strength.
/// It shows the alcohol, standard drinks and energy of the pour, worked
/// out on this phone. The drink becomes one of the owner's foods the first
/// time it is logged.
struct FoodDrinkBuilder: View {
    @ObservedObject var model: FoodModel
    @Environment(\.dismiss) private var dismiss
    @State private var draft: DrinkDraft
    @State private var byWeight = false
    @State private var carbs = ""

    init(model: FoodModel, kind: DrinkKind = .beer) {
        self.model = model
        _draft = State(initialValue: DrinkDraft(kind: kind))
    }

    var body: some View {
        let pour = draft.pour
        let std = model.snapshot.settings.standardDrinkG
        FScreen(model: model, title: "Drink") {
            FPanel(title: "Kind", symbol: "wineglass", tint: FMacroTint.alcohol) {
                FSegments(
                    options: DrinkKind.allCases.map { (value: $0, label: $0.label) },
                    selection: Binding(
                        get: { draft.kind },
                        set: {
                            draft.choose($0)
                            byWeight = false
                            carbs = ""
                        }))
                FField(label: "Name", placeholder: draft.title, text: $draft.name)
            }
            FPanel(title: "Pour", symbol: "drop", tint: Palette.blue) {
                FSegments(
                    options: [(value: false, label: "By glass"), (value: true, label: "By weight (g)")],
                    selection: Binding(
                        get: { byWeight },
                        set: { on in
                            byWeight = on
                            draft.grams = on ? (draft.glass?.grams ?? 0).rounded() : nil
                        }))
                if byWeight {
                    FNumberField(label: "By weight (g)", value: Binding(get: { draft.grams ?? 0 }, set: { draft.grams = $0 }), unit: "g")
                        .frame(width: FoodStyle.scaled(160), alignment: .leading)
                    FNote("The reading of a scale, with the glass's own weight taken off.", color: Palette.faint)
                } else {
                    FLabel("Glass", size: 9)
                    HStack(spacing: 4) {
                        ForEach(draft.kind.glasses, id: \.label) { glass in
                            FChip(text: glass.label.capitals, selected: draft.ml == glass.ml) { draft.ml = glass.ml }
                        }
                    }
                    FNumberField(label: "Or an amount", value: $draft.ml, unit: "ml").frame(width: FoodStyle.scaled(160), alignment: .leading)
                }
                FLabel("Strength, % alcohol by volume", size: 9)
                HStack(spacing: 8) {
                    FIconButton(symbol: "minus", label: "Less strong", size: 40) { step(-1) }
                    FNumberField(value: $draft.abv, unit: "%").frame(width: FoodStyle.scaled(96))
                    FIconButton(symbol: "plus", label: "Stronger", size: 40) { step(1) }
                    Spacer(minLength: 0)
                }
                FField(label: "Carbs in the glass, g", placeholder: "not known", text: $carbs, keyboard: .decimal)
                    .frame(width: 200, alignment: .leading)
                    .onChange(of: carbs) { _, new in draft.carbs = new.trimmingCharacters(in: .whitespaces).isEmpty ? nil : FoodUI.parse(new) }
                if draft.carbs == nil {
                    FNote("With no carbohydrate figure it is counted as 0 and the food is marked partial.", color: Palette.faint)
                }
            }
            FPanel(title: "This pour", trailing: pour.map { "\(FoodFormat.num($0.ml)) ml, \(FoodFormat.num($0.grams)) g" }, symbol: "chart.pie", tint: FMacroTint.kcal) {
                if let pour {
                    HStack(alignment: .top) {
                        figure("Alcohol", "\(FoodFormat.num(pour.alcoholG)) g")
                        figure("Standard drinks", FoodFormat.num(pour.drinks(stdDrinkG: std)))
                        figure("Energy", "\(FoodFormat.whole(pour.kcal)) kcal")
                    }
                    FNote("A standard drink is \(FoodFormat.num(std)) g of alcohol. Energy is 7 kcal a gram of alcohol and 4 a gram of carbohydrate.", color: Palette.faint)
                } else {
                    FNote("Give an amount and a strength from 0 to 100%.")
                }
            }
            FButton("Log now", prominent: true, wide: true) {
                model.log(drink: draft)
                dismiss()
            }
            .disabled(pour == nil)
            FButton("Add to plate", wide: true) {
                if let item = draft.plateItem(in: model.snapshot.foods) { model.add(item) }
                dismiss()
            }
            .disabled(pour == nil)
            FNote("It is saved as one of your foods the first time it is logged.", color: Palette.faint)
        }
        .holdsSwipeBack(whileChanged: draft)
    }

    private func step(_ direction: Double) {
        let by = draft.kind.abvStep
        let next = ((draft.abv / by).rounded() + direction) * by
        draft.abv = min(100, max(by, FoodMath.round2(next)))
    }

    private func figure(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            FLabel(label, size: 9)
            Text(value).font(FoodStyle.display(22)).foregroundStyle(Palette.text).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// The settings fuel keeps for drinks and for when a day ends. Each
/// change goes to fuel as a `settings_set` with the next sync.
struct FoodSettingsView: View {
    @ObservedObject var model: FoodModel

    /// Minutes one press moves the day's end.
    private static let dayEndStep = 30

    var body: some View {
        let settings = model.snapshot.settings
        let std = settings.standardDrinkG
        let end = settings.dayEndMinutes
        FScreen(model: model, title: "Settings") {
            FPanel(title: "Drinks", symbol: "wineglass", tint: FMacroTint.alcohol) {
                FSwitch(
                    title: "Copying a day takes its drinks along",
                    isOn: Binding(get: { model.copyIncludesDrinks }, set: { model.setCopyIncludesDrinks($0) }))
                FNote("Off, a copy leaves drinks out unless \"Include drinks\" is switched on for that copy. A choice of this phone's. Drinks are tracked whenever one is logged; there is nothing to switch on.", color: Palette.faint)
            }
            FoodWaterSettings(model: model)
            if let health = model.healthSwitch {
                FPanel(title: "Apple Health", symbol: "heart", tint: Palette.pink) {
                    FSwitch(title: "Write what is logged to Apple Health", isOn: Binding(get: { health.isOn() }, set: { health.set($0) }))
                    FNote("Energy, the macros, caffeine and the vitamins and minerals of each entry; a drink's alcohol too; water as dietary water. Weight, height, sex and birth year are only read.", color: Palette.faint)
                }
            }
            FPanel(title: "Standard drink", symbol: "drop", tint: FMacroTint.alcohol) {
                HStack(spacing: 10) {
                    FStepper(
                        value: "\(FoodFormat.num(std)) g", less: "A smaller standard drink", more: "A larger standard drink",
                        canLess: std > Alcohol.stdDrinkRange.lowerBound, canMore: std < Alcohol.stdDrinkRange.upperBound, width: 56,
                        onLess: { model.setStdDrink(std - 1) }, onMore: { model.setStdDrink(std + 1) })
                    Spacer(minLength: 8)
                    Text("of alcohol").font(FoodStyle.mono(12)).foregroundStyle(Palette.dim)
                }
                FNote("What counts as one standard drink, from 5 to 30 g. 14 g is the US figure; 10 g and 8 g are used elsewhere.")
            }
            FPanel(title: "Make room", symbol: "arrow.left.arrow.right", tint: FMacroTint.carbs) {
                FSwitch(
                    title: "On a day with alcohol, show the carbs target lower by its energy",
                    isOn: Binding(get: { settings.makesRoom }, set: { model.setMakesRoom($0) }))
                FNote("What carbs cannot give comes off the fat target, down to the phase's fat floor. Energy and protein do not move, and the stored target is unchanged.")
            }
            FPanel(title: "A day ends at", symbol: "moon") {
                HStack(spacing: 10) {
                    FStepper(
                        value: Self.clock(end), less: "The day ends \(Self.dayEndStep) minutes earlier",
                        more: "The day ends \(Self.dayEndStep) minutes later", canLess: end > DayEnd.range.lowerBound,
                        canMore: end < DayEnd.range.upperBound, width: 84,
                        onLess: { model.setDayEnd(minutes: end - Self.dayEndStep) }, onMore: { model.setDayEnd(minutes: end + Self.dayEndStep) })
                    Spacer(minLength: 8)
                }
                FNote("Food, supplements and drinks logged earlier than this on the clock count toward the day before. Days already logged stay where they are. Weight and waist keep their calendar date.")
            }
            if !model.inApp { assistantPanel(settings) }
            if model.snapshot.outboxCount > 0, !model.inApp { FNote("The change reaches the server at the next sync.") }
        }
    }

    private func assistantPanel(_ settings: FoodSettings) -> some View {
            FPanel(title: "Assistant", symbol: "sparkles", tint: Palette.violet) {
                FSwitch(
                    title: "The assistant may read the log",
                    isOn: Binding(get: { settings.agentRead ?? false }, set: { model.setAgentRead($0) }))
                FRule()
                FSwitch(
                    title: "The assistant may add to the log, drinks included",
                    isOn: Binding(get: { settings.agentLog ?? false }, set: { model.setAgentLog($0) }))
                FRule()
                FSwitch(
                    title: "It may read in turns nobody is watching",
                    isOn: Binding(get: { settings.unattended ?? false }, set: { model.setUnattended($0) }))
                FRule()
                FSwitch(
                    title: "What the assistant reads includes drinks",
                    isOn: Binding(get: { settings.agentReadsDrinks }, set: { model.setAgentReadDrinks($0) }))
                FRule()
                FSwitch(
                    title: "The assistant may bring up drinks without being asked",
                    isOn: Binding(get: { settings.agentMentionDrinks ?? false }, set: { model.setAgentMentionDrinks($0) }))
                FNote("With reading drinks off, the assistant is answered as if no drink had been logged. What it adds is marked an estimate until you confirm it. It never changes a goal or a target: it can only describe a check-in's proposal, and accepting is yours.")
            }
    }

    /// A time of day in the phone's own style.
    static func clock(_ minutes: Int) -> String {
        let calendar = FoodTime.calendar()
        let start = calendar.startOfDay(for: Date(timeIntervalSinceReferenceDate: 0))
        guard let date = calendar.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: start) else {
            return DayEnd.format(minutes)
        }
        return date.formatted(date: .omitted, time: .shortened)
    }
}

#Preview("Drink") {
    NavigationStack { FoodDrinkBuilder(model: FoodModel.standard(demo: true)) }.preferredColorScheme(.dark)
}

#Preview("Settings") {
    NavigationStack { FoodSettingsView(model: FoodModel.standard(demo: true)) }.preferredColorScheme(.dark)
}
