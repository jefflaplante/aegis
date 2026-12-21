import AegisDesign
import SwiftUI

/// The ways to put something on the plate. Copy is first: most days
/// repeat an earlier one.
public enum FoodLogTab: String, CaseIterable, Sendable {
    case copy, meals, search, scan, quick

    var symbol: String {
        switch self {
        case .copy: return "doc.on.doc"
        case .meals: return "fork.knife"
        case .search: return "magnifyingglass"
        case .scan: return "barcode.viewfinder"
        case .quick: return "bolt"
        }
    }
}

/// A screen to open on top of the log sheet at once (screenshots).
public enum FoodDemoRoute: String, Sendable {
    case goal, mealBuilder, supplements, supplementEditor, supplementScan, supplementPhoto, supplementChange, reminders, day, drinkBuilder, foodSettings, foods, body, target, bottleEditor
    /// The earlier days to amend, and the sheet adding to yesterday.
    case days, amend
}

/// Where the log sheet can go.
enum FoodRoute: Hashable {
    case goal
    case day(String)
    /// The earlier days, to open one and amend it.
    case days
    case copyDay(String)
    case mealBuilder(String?)
    /// `plate` puts the saved food on the plate.
    case foodEditor(id: String?, barcode: String?, name: String?, plate: Bool)
    /// A drink food built from its kind and strength. `logs` offers to
    /// log one pour with the save.
    case bottleEditor(id: String?, barcode: String?, name: String?, logs: Bool)
    case supplements
    case supplementEditor(String?)
    /// A new supplement, begun from its barcode, a photo of its label or
    /// nothing.
    case supplementNew(SupplementWay)
    case reminders
    case drinkBuilder
    case settings
    /// The owner's foods: the library.
    case foods
    /// Weight and waist typed in by hand.
    case body
    /// The daily target set by hand.
    case target
    /// Scan a barcode into the owner's foods.
    case scanFood
}

/// The log sheet: what is due and where today stands, then Copy, Meals,
/// Search, Scan and Quick, with the plate pinned under them.
public struct FoodLogSheet: View {
    @ObservedObject var model: FoodModel
    @Environment(\.dismiss) private var dismiss
    @State private var path: [FoodRoute]
    @State private var tab: FoodLogTab
    @State private var quickText = ""
    /// Scan saves to the owner's foods and leaves the plate alone. Kept
    /// here so it lasts as long as the sheet, whichever tab is in view.
    @State private var libraryOnly = false

    public init(model: FoodModel, start: FoodLogTab = .copy, route: FoodDemoRoute? = nil) {
        self.model = model
        _tab = State(initialValue: start)
        var first: [FoodRoute] = []
        switch route {
        case .goal: first = [.goal]
        case .mealBuilder: first = [.mealBuilder(model.snapshot.meals.first?.id)]
        case .supplements: first = [.supplements]
        case .supplementScan: first = [.supplements, .supplementNew(.scan)]
        case .supplementPhoto: first = [.supplements, .supplementNew(.photo)]
        case .supplementChange:
            first = [.supplements, .supplementEditor(model.snapshot.supplements.first { $0.proposed != nil }?.id)]
        case .supplementEditor: first = [.supplements, .supplementEditor(model.snapshot.supplements.first?.id)]
        case .reminders: first = [.supplements, .reminders]
        case .day: first = [.day(model.today)]
        case .days: first = [.days]
        case .amend: model.addTo(FoodTime.addDays(model.today, -1))
        case .drinkBuilder: first = [.drinkBuilder]
        case .bottleEditor: first = [.bottleEditor(id: nil, barcode: "0000000000017", name: "Acme bourbon", logs: true)]
        case .foodSettings: first = [.settings]
        case .foods: first = [.foods]
        case .body: first = [.body]
        case .target: first = [.goal, .target]
        case nil: break
        }
        _path = State(initialValue: first)
    }

    public var body: some View {
        NavigationStack(path: $path) {
            FScreen(model: model, title: model.amending ? "Amend \(FoodUI.day(model.targetDay))" : "Log food", root: true) {
                // Logging comes first: it is what the sheet is opened for.
                // The check-in, the supplements due and the day follow.
                if model.amending { FoodAmendingBanner(model: model) { path = [.day(model.targetDay)] } }
                FSegments(
                    options: FoodLogTab.allCases.map { (value: $0, label: $0.rawValue) }, selection: $tab,
                    symbols: Dictionary(uniqueKeysWithValues: FoodLogTab.allCases.map { ($0, $0.symbol) }))
                switch tab {
                case .copy: FoodCopyTab(model: model)
                case .meals: FoodMealsTab(model: model)
                case .search: FoodSearchTab(model: model, tab: $tab, quickText: $quickText)
                case .scan: FoodScanTab(model: model, libraryOnly: $libraryOnly)
                case .quick: FoodQuickTab(model: model, text: $quickText)
                }
                if let checkin = model.snapshot.checkin { FoodCheckinCard(model: model, checkin: checkin) }
                FoodDueCard(model: model)
                FoodTodayCard(model: model)
                FoodMoreCard(model: model)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { FoodPlateView(model: model) }
            .navigationDestination(for: FoodRoute.self) { route in
                switch route {
                case .goal: FoodGoalView(model: model)
                case .day(let day):
                    // Adding to a day goes back to the sheet, which then
                    // logs onto that day.
                    FoodDayView(model: model, day: day) { chosen in
                        model.addTo(chosen)
                        path = []
                    }
                case .days: FoodDaysView(model: model)
                case .copyDay(let day): FoodCopyDayView(model: model, day: day)
                case .mealBuilder(let id): FoodMealBuilder(model: model, mealID: id)
                case .foodEditor(let id, let barcode, let name, let plate):
                    // One of the owner's drinks opens as a drink, not as
                    // a food with figures per 100 g to type.
                    if id.flatMap({ model.snapshot.foods[$0]?.drink }) != nil {
                        FoodBottleEditor(model: model, foodID: id, barcode: barcode, name: name, logs: false)
                    } else {
                        FoodEditor(model: model, foodID: id, barcode: barcode, name: name, plate: plate)
                    }
                case .bottleEditor(let id, let barcode, let name, let logs):
                    FoodBottleEditor(model: model, foodID: id, barcode: barcode, name: name, logs: logs)
                case .supplements: FoodSupplementsView(model: model)
                case .supplementEditor(let id): FoodSupplementEditor(model: model, supplementID: id)
                case .supplementNew(let way): FoodSupplementEditor(model: model, supplementID: nil, way: way)
                case .reminders:
                    FScreen(model: model, title: "Reminders") { FoodRemindersPanel(model: model) }
                case .drinkBuilder: FoodDrinkBuilder(model: model)
                case .settings: FoodSettingsView(model: model)
                case .foods: FoodLibraryView(model: model)
                case .body: FoodBodyView(model: model)
                case .target: FoodTargetEditor(model: model)
                case .scanFood: FoodScanIntoLibrary(model: model)
                }
            }
        }
        .tint(Palette.accent)
        .preferredColorScheme(.dark)
        .onDisappear {
            model.forgetRemoved()
            model.addTo(nil)
        }
    }
}

/// The weekly check-in: the proposal beside what is in force. Neither
/// answer is the right one, so the two buttons look alike.
struct FoodCheckinCard: View {
    @ObservedObject var model: FoodModel
    let checkin: Checkin

    var body: some View {
        let p = checkin.proposed
        let units = model.units
        FPanel(title: "Check-in", trailing: "Week of \(FoodUI.day(checkin.weekStart))", symbol: "calendar.badge.clock", tint: Palette.violet) {
            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 6) {
                GridRow {
                    Text("")
                    FLabel("Current", size: 9)
                    FLabel("Proposed", size: 9)
                }
                row("Energy", "\(FoodFormat.whole(p.was.avgKcal)) kcal", "\(FoodFormat.whole(p.now.avgKcal)) kcal", FMacroTint.kcal)
                if p.was.trainingKcal != nil || p.now.trainingKcal != nil {
                    row("Training day", kcal(p.was.trainingKcal), kcal(p.now.trainingKcal))
                }
                if p.was.restKcal != nil || p.now.restKcal != nil {
                    row("Rest day", kcal(p.was.restKcal), kcal(p.now.restKcal))
                }
                row("Protein", "\(FoodFormat.whole(p.was.proteinG)) g", "\(FoodFormat.whole(p.now.proteinG)) g", FMacroTint.protein)
                row("Fat", "\(FoodFormat.whole(p.was.fatG)) g", "\(FoodFormat.whole(p.now.fatG)) g", FMacroTint.fat)
            }
            FNote("Expenditure \(FoodFormat.whole(p.expenditure)) kcal a day\(p.provisional ? ", provisional" : "").")
            if let held = p.held, !held.isEmpty { FNote(held) }
            FNote(
                "Trend next week: \(FoodUI.change(kg: p.predictedDeltaKg, units: units)) with the proposal, "
                    + "\(FoodUI.change(kg: p.predictedKeepKg, units: units)) keeping the current target.")
            HStack(spacing: 8) {
                FButton("Accept", wide: true) { model.decideCheckin(accept: true) }
                FButton("Keep current", wide: true) { model.decideCheckin(accept: false) }
            }
        }
    }

    private func kcal(_ v: Double?) -> String { v.map { "\(FoodFormat.whole($0)) kcal" } ?? "none" }

    private func row(_ label: String, _ was: String, _ now: String, _ tint: Color = Palette.text) -> some View {
        GridRow {
            Text(label).font(FoodStyle.body(13)).foregroundStyle(Palette.dim)
            Text(was).font(FoodStyle.mono(13)).foregroundStyle(Palette.text)
            // What would change is in the figure's own colour.
            Text(now).font(FoodStyle.mono(13)).foregroundStyle(was == now ? Palette.text : tint)
        }
    }
}

/// One supplement in one slot: tap to record it, tap again to take that back.
struct FoodDueRow: View {
    @ObservedObject var model: FoodModel
    let line: Due.Line

    var body: some View {
        Button {
            if line.taken { model.undo(line) } else { model.take(line) }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: line.taken ? "checkmark.square.fill" : "square")
                    .font(.system(size: FoodStyle.scaled(18)))
                    .foregroundStyle(line.taken ? Palette.ok : Palette.violet)
                VStack(alignment: .leading, spacing: 2) {
                    Text(line.supplement.name).font(FoodStyle.body(14)).foregroundStyle(line.taken ? Palette.dim : Palette.text)
                    Text(detail).font(FoodStyle.mono(11)).foregroundStyle(Palette.dim)
                }
                Spacer(minLength: 8)
            }
            .frame(minHeight: FoodStyle.minTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(line.supplement.name), \(Slot.label(line.slot))")
        .accessibilityValue(line.taken ? "Taken. Tap to undo." : "Not recorded. Tap to take.")
    }

    private var detail: String {
        var parts = [Slot.label(line.slot)]
        if !line.supplement.doseLabel.isEmpty { parts.append(line.supplement.doseLabel) }
        if let dose = line.dose { parts.append("taken \(FoodUI.clock(dose.at))") }
        return parts.joined(separator: ", ")
    }
}

/// A set of supplement lines, with "All <slot>" for a slot that has more
/// than one still open.
struct FoodDueLines: View {
    @ObservedObject var model: FoodModel
    let lines: [Due.Line]

    var body: some View {
        FRows(data: lines) { FoodDueRow(model: model, line: $0) }
        let open = Slot.all.filter { slot in lines.filter { $0.slot == slot && !$0.taken }.count > 1 }
        if !open.isEmpty {
            HStack(spacing: 8) {
                ForEach(open, id: \.self) { slot in
                    FButton("All \(Slot.label(slot).lowercased())", wide: true) { model.takeAll(slot: slot) }
                }
            }
        }
    }
}

struct FoodDueCard: View {
    @ObservedObject var model: FoodModel

    var body: some View {
        let lines = model.dueNow
        FPanel(title: "Supplements", trailing: lines.isEmpty ? nil : "due now", symbol: "pills", tint: Palette.violet) {
            if !lines.isEmpty {
                FoodDueLines(model: model, lines: lines)
                FRule()
            }
            NavigationLink(value: FoodRoute.supplements) {
                FRow(
                    title: "Supplements", detail: FoodUI.count(model.snapshot.supplements.count, "supplement", "supplements"),
                    symbol: "pills", tint: Palette.violet)
            }
            .buttonStyle(.plain)
        }
    }
}

/// Where today stands. Past a target reads exactly like short of it. On
/// a day with alcohol there is a line of its figures, with no bar, and
/// the carbohydrate and fat targets are the ones fuel shows with room made
/// for it.
struct FoodTodayCard: View {
    @ObservedObject var model: FoodModel

    var body: some View {
        let totals = model.todayTotals
        let n = totals.totals
        let target = model.todayTarget
        let alcohol = model.todayDrinks
        let room = model.todayRoom
        FPanel(title: "Today", trailing: target.map { $0.training ? "training day" : "rest day" }, symbol: "flame") {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(FoodFormat.whole(n.kcal)).font(FoodStyle.display(30)).foregroundStyle(FMacroTint.kcal).monospacedDigit()
                Text(target.map { "of \(FoodFormat.whole($0.kcal)) kcal" } ?? "kcal").font(FoodStyle.mono(12)).foregroundStyle(Palette.dim)
                Spacer(minLength: 8)
                if let target {
                    Text(Against.words(n.kcal, target.kcal, unit: "kcal")).font(FoodStyle.mono(12)).foregroundStyle(Palette.text)
                }
            }
            if let target, target.kcal > 0 { FBar(fraction: n.kcal / target.kcal) }
            FoodMacroBar(label: "Protein", have: n.protein, goal: target?.proteinG, tint: FMacroTint.protein)
            FoodMacroBar(label: "Carbs", have: n.carbs, goal: room?.carbsG ?? target?.carbsG, tint: FMacroTint.carbs)
            FoodMacroBar(label: "Fat", have: n.fat, goal: room?.fatG ?? target?.fatG, tint: FMacroTint.fat)
            if alcohol.alcoholG > 0 {
                FoodAlcoholLine(alcohol: alcohol, stdDrinkG: model.snapshot.settings.standardDrinkG, room: room)
            }
            FoodFloorNote(share: totals.microShare, of: "today's")
            FRule()
            NavigationLink(value: FoodRoute.day(model.today)) {
                FRow(title: "Today's entries", detail: "Change an amount or a time, remove, log again", value: "\(totals.entries)", symbol: "list.bullet")
            }
            .buttonStyle(.plain)
            FRule()
            NavigationLink(value: FoodRoute.days) {
                FRow(title: "Earlier days", detail: "Open a day to change, remove or add to it", symbol: "calendar")
            }
            .buttonStyle(.plain)
        }
    }
}

/// What the sheet adds to while an earlier day is being amended: the
/// plate, a copy and Coffee all go onto it until Back to today.
struct FoodAmendingBanner: View {
    @ObservedObject var model: FoodModel
    let open: () -> Void

    var body: some View {
        let day = model.targetDay
        let totals = model.snapshot.totals(on: day)
        FPanel(title: "Adding to \(FoodUI.day(day))", trailing: "\(FoodFormat.whole(totals.foodKcal)) kcal", symbol: "calendar.badge.plus", tint: Palette.warn) {
            FNote("What you log here goes onto that day, not today.", color: Palette.text)
            HStack(spacing: 8) {
                FButton("Its entries", wide: true, action: open)
                FButton("Back to today", tint: Palette.warn, wide: true) { model.addTo(nil) }
            }
        }
    }
}

/// The earlier days this phone holds, a month at a time, each with its
/// energy. Any of them opens, empty ones too: an empty day may be the one
/// to fill in.
struct FoodDaysView: View {
    @ObservedObject var model: FoodModel

    var body: some View {
        FScreen(model: model, title: "Earlier days") {
            FPanel(title: "Pick a day", trailing: "each day's energy", symbol: "calendar") {
                FoodCopyCalendar(model: model, opens: .amend)
            }
        }
    }
}

/// The rest of what the sheet reaches: the goal, the library, the body
/// readings and the settings.
struct FoodMoreCard: View {
    @ObservedObject var model: FoodModel

    var body: some View {
        let foods = model.snapshot.foods.values.filter { !($0.archived ?? false) }.count
        FPanel(title: "More", symbol: "square.grid.2x2") {
            NavigationLink(value: FoodRoute.goal) {
                FRow(
                    title: "Goal", detail: model.snapshot.phase.map { $0.kind.capitalized } ?? "No phase set", symbol: "target",
                    tint: Palette.ok)
            }
            .buttonStyle(.plain)
            FRule()
            NavigationLink(value: FoodRoute.foods) {
                FRow(title: "Your foods", detail: "\(FoodUI.count(foods, "food", "foods")) to change or archive", symbol: "leaf", tint: Palette.ok)
            }
            .buttonStyle(.plain)
            FRule()
            NavigationLink(value: FoodRoute.body) {
                FRow(title: "Weight and waist", detail: "Type a reading in, or take one back", symbol: "scalemass", tint: Palette.blue)
            }
            .buttonStyle(.plain)
            FRule()
            NavigationLink(value: FoodRoute.settings) {
                FRow(title: "Settings", detail: "Drinks, when a day ends, the assistant", symbol: "gearshape", tint: Palette.dim)
            }
            .buttonStyle(.plain)
        }
    }
}

/// A day's alcohol as figures: grams, standard drinks, energy, and what
/// it took from the carbohydrate and fat targets when room was made. No
/// bar: there is nothing to fill.
struct FoodAlcoholLine: View {
    let alcohol: Drinks.Day
    let stdDrinkG: Double
    var room: DayRoom?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Rectangle().fill(FMacroTint.alcohol).frame(width: 6, height: 6)
                FLabel("Alcohol", size: 9)
                Spacer()
                Text(FoodUI.alcohol(alcohol, stdDrinkG: stdDrinkG)).font(FoodStyle.mono(11)).foregroundStyle(Palette.dim)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            if let took = FoodUI.took(room) { FNote(took, color: Palette.faint) }
        }
        .accessibilityElement(children: .combine)
    }
}

struct FoodMacroBar: View {
    let label: String
    let have: Double
    let goal: Double?
    var tint: Color = Palette.accent

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 6) {
                Rectangle().fill(tint).frame(width: 6, height: 6)
                FLabel(label, color: tint, size: 9)
                Spacer()
                Text(words).font(FoodStyle.mono(11)).foregroundStyle(Palette.dim).lineLimit(1).minimumScaleFactor(0.75)
            }
            if let goal, goal > 0 { FBar(fraction: have / goal, tint: tint) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label), \(words)")
    }

    private var words: String {
        guard let goal, goal > 0 else { return "\(FoodFormat.whole(have)) g" }
        return "\(FoodFormat.whole(have)) of \(FoodFormat.whole(goal)) g, \(Against.words(have, goal, unit: "g"))"
    }
}

/// Why vitamin and mineral totals are a floor: only part of the day's
/// energy came with figures for them.
struct FoodFloorNote: View {
    let share: Double
    let of: String

    var body: some View {
        FNote("Vitamins and minerals: figures for \(Int((share * 100).rounded()))% of \(of) energy, so totals are a floor.", color: Palette.faint)
    }
}

#Preview("Log") {
    FoodLogSheet(model: FoodModel.standard(demo: true))
}

#Preview("Goal") {
    NavigationStack { FoodGoalView(model: FoodModel.standard(demo: true)) }.preferredColorScheme(.dark)
}
