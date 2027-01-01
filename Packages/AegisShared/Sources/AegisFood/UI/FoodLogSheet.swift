import AegisDesign
import SwiftUI

/// Where the log sheet can open: the old tabs' names, kept so a link or
/// a flag that names one still lands where it meant. Search is the box,
/// Scan its barcode button, Meals a set of the list; Copy and Quick are
/// screens the sheet reaches.
public enum FoodLogTab: String, CaseIterable, Sendable {
    case copy, meals, search, scan, quick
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
    /// Water, supplements due, the check-in and the other screens.
    case more
    /// Copy yesterday, last week or another day.
    case copyDays
    case copyDay(String)
    /// A name and its figures, the coffee orders and the drink builder.
    case quick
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

/// The log sheet: one box to search, scan, say or write the plate in,
/// where the day stands, a list to tick any number of foods in, and the
/// button that logs them pinned under it. The rest is under More.
public struct FoodLogSheet: View {
    @ObservedObject var model: FoodModel
    @Environment(\.dismiss) private var dismiss
    @State private var path: [FoodRoute]
    @State private var query: String
    @State private var scanning: Bool
    @State private var set: FoodPickSet
    @State private var quickText = ""
    @FocusState private var searchFocused: Bool
    /// The box takes the keyboard when the sheet opens.
    private let focusOnOpen: Bool
    /// The plate starts open (a screenshot's state).
    private let plateOpened: Bool
    /// What closes the sheet, from whoever presented it (the Mac needs it:
    /// see `foodClose`); nil uses the sheet's own dismiss.
    private let onClose: (@MainActor () -> Void)?

    /// Done, or Escape, on the first screen.
    private func close() {
        if let onClose { onClose() } else { dismiss() }
    }

    public init(
        model: FoodModel, start: FoodLogTab? = nil, route: FoodDemoRoute? = nil, demo: FoodLogDemo? = nil,
        onClose: (@MainActor () -> Void)? = nil
    ) {
        self.model = model
        self.onClose = onClose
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
        switch start {
        case .copy: first.insert(.copyDays, at: 0)
        case .quick: first.insert(.quick, at: 0)
        default: break
        }
        if demo == .more { first = [.more] }
        var query = ""
        var set = start == .meals ? FoodPickSet.meals : .recent
        if let demo, model.isDemo { Self.prepare(demo, model: model, query: &query, set: &set) }
        _path = State(initialValue: first)
        _query = State(initialValue: query)
        _scanning = State(initialValue: start == .scan || demo == .scan)
        _set = State(initialValue: set)
        plateOpened = demo == .units
        focusOnOpen = route == nil && demo == nil && (start == nil || start == .search)
    }

    public var body: some View {
        NavigationStack(path: $path) {
            FoodLogMain(
                model: model, path: $path, query: $query, scanning: $scanning, set: $set, quickText: $quickText, focus: $searchFocused
            )
            .safeAreaInset(edge: .bottom, spacing: 0) { FoodPlateView(model: model, opened: plateOpened) }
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
                case .more: FoodMoreView(model: model)
                case .copyDays:
                    FScreen(model: model, title: "Copy a day") { FoodCopyTab(model: model) }
                        .safeAreaInset(edge: .bottom, spacing: 0) { FoodPlateView(model: model) }
                case .copyDay(let day): FoodCopyDayView(model: model, day: day)
                case .quick:
                    FScreen(model: model, title: "Quick figures") { FoodQuickTab(model: model, text: $quickText) }
                        .safeAreaInset(edge: .bottom, spacing: 0) { FoodPlateView(model: model) }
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
        .environment(\.foodClose, close)
        .tint(Palette.accent)
        .preferredColorScheme(.dark)
        .task {
            guard focusOnOpen else { return }
            // After the sheet has come up, or the keyboard fights it.
            try? await Task.sleep(nanoseconds: 450_000_000)
            searchFocused = true
        }
        .onDisappear {
            model.forgetRemoved()
            model.forgetLogged()
            model.forgetSearches()
            model.addTo(nil)
        }
    }

    /// The demo models already put in their state. SwiftUI makes the sheet
    /// again whenever its host draws, and the plate is set (and the logged
    /// state logs) once, not each time.
    @MainActor private static var prepared: Set<ObjectIdentifier> = []

    /// Puts the demo in one of the states the screenshots show. Invented
    /// foods only: the demo store's.
    static func prepare(_ demo: FoodLogDemo, model: FoodModel, query: inout String, set: inout FoodPickSet) {
        switch demo {
        case .typing: query = "yog"
        case .line: query = "2 eggs, 1 slice bread, half a banana, latte"
        default: break
        }
        guard prepared.insert(ObjectIdentifier(model)).inserted else { return }
        let s = model.snapshot
        let hour = model.hourNow
        func item(_ n: Int, _ quantity: Double, unit: String? = nil) -> PlateItem? {
            guard var pick = FoodPicks.pick(FoodDemo.id(1, n), in: s, hour: hour)?.item else { return nil }
            if let unit { pick = FoodUnits.switchUnit(pick, to: unit) }
            return FoodUnits.set(pick, quantity: quantity, foods: s.foods)
        }
        model.plate = []
        switch demo {
        case .picked, .logged:
            model.plate = [item(8, 2), item(9, 1), item(16, 1, unit: "cup")].compactMap { $0 }
            if demo == .logged { model.logPlate() }
        case .units:
            model.plate = [item(8, 3), item(2, 1), item(1, 0.5, unit: "cup"), item(3, 15, unit: "g")].compactMap { $0 }
            if let first = s.meals.first { model.plate.append(Plate.plateItem(first, servings: 1, foods: s.foods)) }
        case .typing:
            model.plate = [item(1, 0.5, unit: "cup")].compactMap { $0 }
            model.search(query)
        case .scan:
            model.plate = [item(16, 1, unit: "cup")].compactMap { $0 }
        case .line, .more:
            break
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
            .padding(.vertical, TextSize.rowPadding).frame(minHeight: FoodStyle.minTarget)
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
                    .lineLimit(TextSize.lines).minimumScaleFactor(0.8)
            }
            if let took = FoodUI.took(room) { FNote(took, color: Palette.faint) }
        }
        .accessibilityElement(children: .combine)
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
