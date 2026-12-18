import AegisDesign
import SwiftUI

// The five ways onto the plate. Copy and Meals read only the store on
// this phone, so they work with no gateway.

private func copied(_ n: Int, from what: String) -> String {
    n > 0
        ? "Copied \(FoodUI.count(n, "entry", "entries")) from \(what)."
        : "Nothing new to copy from \(what): today already has those entries."
}

/// What a copy says it did: how many entries, and the drinks it left out.
private func copied(_ n: Int, from what: String, leftOut: Int) -> String {
    let text = copied(n, from: what)
    guard leftOut > 0 else { return text }
    let drinks = FoodUI.count(leftOut, "drink", "drinks")
    return n > 0 ? "\(text) \(drinks) left out." : "Nothing copied from \(what): \(drinks) left out."
}

private func summary(_ totals: DayTotals) -> String {
    totals.entries == 0 ? "nothing logged" : "\(FoodUI.count(totals.entries, "entry", "entries")), \(FoodFormat.whole(totals.foodKcal)) kcal"
}

/// A day's figures for a copy row: how many entries and how much protein.
private func copyFigures(_ totals: DayTotals) -> Text? {
    guard totals.entries > 0 else { return nil }
    return Text(FoodUI.count(totals.entries, "entry", "entries")).foregroundColor(Palette.dim)
        + Text(" · ").foregroundColor(Palette.faint)
        + Text("\(FoodFormat.whole(totals.totals.protein)) g protein").foregroundColor(FMacroTint.protein)
}

struct FoodCopyTab: View {
    @ObservedObject var model: FoodModel
    @State private var note: String?
    /// As the phone's setting says when the sheet opens; a copy leaves
    /// drinks out unless asked.
    @State private var includeDrinks: Bool

    init(model: FoodModel) {
        self.model = model
        _includeDrinks = State(initialValue: model.copyIncludesDrinks)
    }

    var body: some View {
        // Relative to the day the sheet adds to: today, or the day amended.
        let target = model.targetDay
        let amending = model.amending
        let quick: [(title: String, day: String, symbol: String)] = [
            (amending ? "The day before, whole day" : "Yesterday, whole day", FoodTime.addDays(target, -1), "arrow.uturn.backward"),
            (amending ? "The \(Self.weekday(target)) before" : "Last \(Self.weekday(target))", FoodTime.addDays(target, -7), "calendar"),
            (amending ? "Two days before" : "Two days ago", FoodTime.addDays(target, -2), "clock.arrow.circlepath"),
        ]
        FPanel(title: amending ? "Copy onto \(FoodUI.day(target))" : "Copy onto today", symbol: "doc.on.doc") {
            VStack(spacing: 0) {
                ForEach(Array(quick.enumerated()), id: \.offset) { index, q in
                    let totals = model.snapshot.totals(on: q.day)
                    if index > 0 { FRule() }
                    Button {
                        let leftOut = includeDrinks ? 0 : model.drinksLeftOut(from: q.day)
                        note = copied(model.copy(from: q.day, includeDrinks: includeDrinks), from: q.title.lowercased(), leftOut: leftOut)
                    } label: {
                        FRow(
                            title: q.title, detail: totals.entries == 0 ? "\(FoodUI.day(q.day)) · nothing logged" : FoodUI.day(q.day),
                            value: totals.entries == 0 ? nil : FoodFormat.whole(totals.foodKcal), chevron: false, symbol: q.symbol,
                            figures: copyFigures(totals), valueTint: FMacroTint.kcal)
                    }
                    .buttonStyle(.plain)
                    .disabled(totals.entries == 0)
                }
            }
            FRule()
            FSwitch(title: "Include drinks", isOn: $includeDrinks)
            if let note { FNote(note, color: Palette.text) }
        }
        FPanel(title: "Pick another day", trailing: "each day's energy", symbol: "calendar") {
            FoodCopyCalendar(model: model)
        }
        // Its counts and buttons are today's: not while amending.
        if !amending { FoodDrinksPanel(model: model) }
    }

    /// "Wednesday" for a YYYY-MM-DD day.
    private static func weekday(_ day: String) -> String {
        FoodTime.date(day: day).map { $0.formatted(.dateTime.weekday(.wide)) } ?? "week"
    }
}

/// A month of days, each with the energy logged on it. To copy, a day
/// with entries opens it, to copy all of it, a part of it or single
/// entries; to amend, any earlier day this phone holds opens its entries.
struct FoodCopyCalendar: View {
    enum Opens { case copy, amend }

    @ObservedObject var model: FoodModel
    var opens: Opens = .copy
    /// How many months back from today's is shown.
    @State private var back = 0

    private struct Cell: Identifiable {
        let id: Int
        /// Nil is a blank before the 1st.
        let day: String?
        let number: Int
    }

    var body: some View {
        let calendar = FoodTime.calendar()
        let today = model.today
        let anchor = FoodTime.date(day: today) ?? Date()
        let month = calendar.date(byAdding: .month, value: -back, to: anchor) ?? anchor
        let cells = Self.cells(of: month, calendar: calendar)
        let logged = Set(model.snapshot.loggedDays)
        // The phone keeps about two months of entries: there is nothing to show before.
        let oldest = opens == .amend ? model.oldestAmendable : model.snapshot.loggedDays.last ?? today
        let canBack = FoodTime.day(calendar.date(from: calendar.dateComponents([.year, .month], from: month)) ?? month) > oldest
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                FIconButton(symbol: "chevron.left", label: "The month before", size: 32) { back += 1 }.disabled(!canBack)
                Spacer(minLength: 4)
                FLabel(month.formatted(.dateTime.month(.wide).year()), color: Palette.text, size: 11)
                Spacer(minLength: 4)
                FIconButton(symbol: "chevron.right", label: "The month after", size: 32) { back = max(0, back - 1) }.disabled(back == 0)
            }
            HStack(spacing: 3) {
                ForEach(Self.weekdays(calendar), id: \.self) { name in
                    FLabel(name, color: Palette.faint, size: 8).frame(maxWidth: .infinity)
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: 7), spacing: 3) {
                ForEach(cells) { cell in
                    if let day = cell.day {
                        let has = logged.contains(day) && day < today
                        let opensDay = opens == .copy ? has : day < today && day >= oldest
                        NavigationLink(value: opens == .copy ? FoodRoute.copyDay(day) : FoodRoute.day(day)) {
                            dayCell(cell.number, kcal: has ? model.snapshot.totals(on: day).foodKcal : nil, today: day == today, open: opensDay)
                        }
                        .buttonStyle(.plain)
                        .disabled(!opensDay)
                        .accessibilityLabel(FoodUI.day(day))
                        .accessibilityValue(
                            has ? "\(FoodFormat.whole(model.snapshot.totals(on: day).foodKcal)) kilocalories"
                                : opens == .copy ? "nothing to copy" : opensDay ? "nothing logged" : "not held on this phone")
                    } else {
                        Color.clear.frame(height: 42)
                    }
                }
            }
            FNote(
                opens == .copy
                    ? "Days this phone still holds. A day opens to copy all of it, a part of it, or single entries."
                    : "Days this phone still holds, the last \(FoodStore.keepDays). A day opens to change, remove or add to its entries.",
                color: Palette.faint)
        }
    }

    private func dayCell(_ number: Int, kcal: Double?, today: Bool, open: Bool) -> some View {
        VStack(spacing: 2) {
            Text("\(number)").font(FoodStyle.mono(11)).foregroundStyle(kcal == nil && !open ? Palette.ghost : Palette.text)
            Text(kcal.map { FoodFormat.whole($0) } ?? " ").font(FoodStyle.label(8)).foregroundStyle(FMacroTint.kcal)
                .lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, minHeight: 42)
        .background(FChamfer(cut: 4).fill(kcal == nil ? Color.clear : FMacroTint.kcal.opacity(0.07)))
        .overlay(FChamfer(cut: 4).strokeBorder(today ? Palette.text.opacity(0.7) : (kcal == nil ? Palette.line.opacity(0.4) : FMacroTint.kcal.opacity(0.4)), lineWidth: 1))
        .contentShape(Rectangle())
    }

    private static func weekdays(_ calendar: Calendar) -> [String] {
        let names = calendar.veryShortStandaloneWeekdaySymbols
        let first = calendar.firstWeekday - 1
        // With their place, so two days that share a letter stay apart.
        return (0..<7).map { "\(names[(first + $0) % 7])\(String(repeating: "\u{200B}", count: $0))" }
    }

    private static func cells(of month: Date, calendar: Calendar) -> [Cell] {
        guard let start = calendar.date(from: calendar.dateComponents([.year, .month], from: month)),
            let days = calendar.range(of: .day, in: .month, for: start)
        else { return [] }
        let lead = (calendar.component(.weekday, from: start) - calendar.firstWeekday + 7) % 7
        var out = (0..<lead).map { Cell(id: -1 - $0, day: nil, number: 0) }
        for n in days {
            let date = calendar.date(byAdding: .day, value: n - 1, to: start) ?? start
            out.append(Cell(id: n, day: FoodTime.day(date), number: n))
        }
        return out
    }
}

/// An earlier day: copy all of it, one meal window, or put single entries
/// on the plate.
struct FoodCopyDayView: View {
    @ObservedObject var model: FoodModel
    let day: String
    @State private var note: String?
    @State private var includeDrinks: Bool

    init(model: FoodModel, day: String) {
        self.model = model
        self.day = day
        _includeDrinks = State(initialValue: model.copyIncludesDrinks)
    }

    private static let windows: [(title: String, hours: ClosedRange<Int>)] = [
        ("Morning", 0...10), ("Midday", 11...15), ("Evening", 16...23),
    ]

    var body: some View {
        let entries = model.snapshot.entries(on: day)
        FScreen(model: model, title: FoodUI.day(day)) {
            FPanel(
                title: model.amending ? "Copy onto \(FoodUI.day(model.targetDay))" : "Copy onto today", trailing: summary(model.snapshot.totals(on: day)),
                symbol: "doc.on.doc"
            ) {
                FButton("Whole day", wide: true) {
                    let leftOut = includeDrinks ? 0 : model.drinksLeftOut(from: day)
                    note = copied(model.copy(from: day, includeDrinks: includeDrinks), from: "that day", leftOut: leftOut)
                }
                .disabled(entries.isEmpty)
                HStack(spacing: 8) {
                    ForEach(Self.windows, id: \.title) { window in
                        let count = entries.filter { window.hours.contains(FoodUI.hour($0.at)) }.count
                        FButton("\(window.title) (\(count))", wide: true) {
                            let leftOut = includeDrinks ? 0 : model.drinksLeftOut(from: day, hours: window.hours)
                            note = copied(
                                model.copy(from: day, hours: window.hours, includeDrinks: includeDrinks),
                                from: "the \(window.title.lowercased())", leftOut: leftOut)
                        }
                        .disabled(count == 0)
                    }
                }
                FNote("Morning is before 11, midday 11 to 16, evening from 16.", color: Palette.faint)
                FSwitch(title: "Include drinks", isOn: $includeDrinks)
                if let note { FNote(note, color: Palette.text) }
            }
            FPanel(title: "Entries", trailing: "tap to put on the plate", symbol: "list.bullet") {
                if entries.isEmpty { FNote("Nothing was logged on this day.") }
                FRows(data: entries) { entry in
                    Button {
                        model.add(FoodUI.plateItem(entry, in: model.snapshot))
                    } label: {
                        FRow(
                            title: entry.name, detail: FoodUI.clock(entry.at), chevron: false, symbol: FoodUI.symbol(entry),
                            tint: entry.isDrink ? FMacroTint.alcohol : Palette.accent, figures: FoodUI.figures(entry))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { FoodPlateView(model: model) }
    }
}

struct FoodMealsTab: View {
    @ObservedObject var model: FoodModel

    var body: some View {
        let meals = model.snapshot.meals
        let foods = model.snapshot.foods
        FPanel(title: "Your meals", trailing: "per serving", symbol: "fork.knife") {
            if meals.isEmpty { FNote("No meals yet. A meal is a set of foods you eat together.") }
            FRows(data: meals) { meal in
                let n = Plate.nutrients(of: meal, foods: foods)
                let uses = model.uses(of: meal)
                HStack(spacing: 8) {
                    Button {
                        model.add(Plate.plateItem(meal, foods: foods))
                    } label: {
                        FRow(
                            title: meal.name,
                            detail: uses == 0 ? "not logged lately" : "logged \(FoodUI.count(uses, "time", "times")) lately",
                            value: FoodFormat.whole(n.kcal), chevron: false, symbol: "fork.knife", figures: FoodUI.macroFigures(n),
                            valueTint: FMacroTint.kcal)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Adds one serving to the plate")
                    NavigationLink(value: FoodRoute.mealBuilder(meal.id)) {
                        Image(systemName: "pencil").font(.system(size: FoodStyle.scaled(13), weight: .semibold))
                            .foregroundStyle(Palette.accent).frame(width: 40, height: 40)
                            .overlay(FChamfer(cut: 6).strokeBorder(Palette.accent.opacity(0.4), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Edit \(meal.name)")
                }
            }
            NavigationLink(value: FoodRoute.mealBuilder(nil)) { FAddLabel("Build a meal") }
                .buttonStyle(.plain)
            FNote("\"Lately\" is the two months of log this phone holds.", color: Palette.faint)
        }
    }
}

/// What kind a hit is and what the owner's diet leaves out of it, in words.
private func hitDetail(_ hit: Hit) -> String {
    var parts: [String] = []
    switch hit.kind {
    case "meal": parts.append("Meal")
    case "ref": parts.append("Reference food")
    default: parts.append("Your food")
    }
    if let brand = hit.food?.brand, !brand.isEmpty { parts.append(brand) }
    if let n = hit.nutrients {
        let amount = hit.grams.map { "\(FoodUI.plain($0)) g" } ?? hit.servings.map { FoodUI.count(Int($0.rounded()), "serving", "servings") }
        parts.append([amount, FoodUI.kcal(n)].compactMap { $0 }.joined(separator: ", "))
    }
    return parts.joined(separator: "  ")
}

private func hitSymbol(_ hit: Hit) -> String {
    switch hit.kind {
    case "meal": return "fork.knife"
    case "ref": return "books.vertical"
    default: return hit.food?.drink != nil ? "wineglass" : "leaf"
    }
}

private func hitTint(_ hit: Hit) -> Color {
    switch hit.kind {
    case "meal": return Palette.accent
    case "ref": return Palette.dim
    default: return Palette.ok
    }
}

private func conflictWords(_ hit: Hit) -> String? {
    guard let conflicts = hit.conflicts, !conflicts.isEmpty else { return nil }
    return "Contains " + conflicts.joined(separator: ", ")
}

struct FoodSearchTab: View {
    @ObservedObject var model: FoodModel
    @Binding var tab: FoodLogTab
    @Binding var quickText: String
    @State private var query = ""

    var body: some View {
        let asked = query.trimmingCharacters(in: .whitespaces)
        FPanel(title: "Search", symbol: "magnifyingglass") {
            HStack(alignment: .bottom, spacing: 8) {
                FField(label: "", placeholder: "Food or meal", text: $query)
                if model.searching { FLabel("Searching", size: 9).frame(height: 36) }
            }
            .onChange(of: query) { _, new in model.search(new) }
            FRows(data: model.hits) { hit in
                Button { model.add(hit) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            FRow(
                                title: hit.name, detail: hitDetail(hit), chevron: false, symbol: hitSymbol(hit), tint: hitTint(hit),
                                figures: hit.nutrients.map(FoodUI.macroFigures))
                            if hit.kind != "ref" { FBadge(hit.kind == "meal" ? "Meal" : "Yours", tint: hitTint(hit)) }
                        }
                        if let words = conflictWords(hit) {
                            Text(words).font(FoodStyle.body(12)).foregroundStyle(Palette.warn).padding(.bottom, 6)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if asked.isEmpty {
                FNote("Your meals and foods are searched on this phone; reference foods come from the gateway when it can be reached.")
            } else if model.hits.isEmpty, !model.searching {
                FNote("Nothing found for \"\(asked)\".")
                HStack(spacing: 8) {
                    FButton("Quick entry", wide: true) {
                        quickText = asked + " "
                        tab = .quick
                    }
                    NavigationLink(value: FoodRoute.foodEditor(id: nil, barcode: nil, name: asked, plate: true)) {
                        FAddLabel("New food")
                    }
                    .buttonStyle(.plain)
                }
                NavigationLink(value: FoodRoute.bottleEditor(id: nil, barcode: nil, name: asked, logs: true)) {
                    FAddLabel("New drink", symbol: "wineglass", tint: FMacroTint.alcohol)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct FoodScanTab: View {
    @ObservedObject var model: FoodModel
    /// Scanned foods go to the owner's foods and not onto the plate.
    @Binding var libraryOnly: Bool

    enum Looked: Equatable {
        case nothing, looking
        case found(Hit)
        case notFound(String)
        case offline
    }

    @State private var digits = ""
    @State private var looked = Looked.nothing
    @State private var grams = 100.0
    @State private var canScan = false
    /// What the last scan saved, in words.
    @State private var saved: String?

    var body: some View {
        FPanel(title: "Scan a barcode", symbol: "barcode.viewfinder") {
            FSwitch(title: "Library only", isOn: $libraryOnly)
            if libraryOnly { FNote("Scanned foods are saved to your foods and not added to the plate.") }
            FRule()
            #if os(iOS)
            if canScan {
                FoodBarcodeScanner { code in look(code) }
                    .frame(height: 200)
                    .clipShape(FChamfer(cut: 10))
                    .accessibilityLabel("Camera, looking for a barcode")
            } else {
                FNote("The camera cannot scan here. Type the digits under the barcode.")
            }
            #else
            FNote("Scanning needs the iPhone's camera. Type the digits under the barcode.")
            #endif
            HStack(alignment: .bottom, spacing: 8) {
                FField(label: "Barcode digits", placeholder: "0000000000000", text: $digits, keyboard: .digits) { look(digits) }
                FButton("Look up") { look(digits) }.disabled(digits.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if let saved, looked == .nothing { FNote(saved, color: Palette.text) }
            result
        }
        .onChange(of: libraryOnly) { _, _ in saved = nil }
        .onChange(of: model.snapshot.foods.count) { _, _ in
            // Back from building the food or the drink: the barcode that
            // was not found is one of the owner's now.
            guard case .notFound(let code) = looked,
                  let food = model.snapshot.foods.values.first(where: { $0.barcode == code && !($0.archived ?? false) }) else { return }
            saved = "Saved \(food.name). The next scan of \(code) finds it."
            looked = .nothing
            digits = ""
        }
        #if os(iOS)
        .task { canScan = await FoodBarcodeScanner.ready() }
        #endif
    }

    @ViewBuilder private var result: some View {
        switch looked {
        case .nothing: EmptyView()
        case .looking:
            HStack(spacing: 8) {
                FLabel("Looking it up", size: 9)
                FNote("Looking it up.")
            }
        case .found(let hit):
            FRule()
            Text(hit.name).font(FoodStyle.body(15)).foregroundStyle(Palette.text)
            if let brand = hit.food?.brand, !brand.isEmpty { FNote(brand) }
            if let food = hit.food {
                FoodUI.figures(food.nutrients(grams: grams)).font(FoodStyle.mono(12))
                if food.source == "off", !food.confirmed { FNote("Label data from Open Food Facts; check the figures.", color: Palette.text) }
            }
            if let words = conflictWords(hit) { FNote(words, color: Palette.warn) }
            if libraryOnly {
                if let food = hit.food, !model.inLibrary(hit) {
                    FButton("Save to library", wide: true) {
                        model.save(food)
                        saved = "Saved \(food.name)."
                        looked = .nothing
                        digits = ""
                    }
                } else {
                    FNote("In your library.", color: Palette.text)
                }
            } else {
                HStack(alignment: .bottom, spacing: 8) {
                    if hit.food != nil { FNumberField(label: "Amount", value: $grams, unit: "g").frame(width: 120) }
                    FButton("Add to plate", wide: true) {
                        var h = hit
                        if h.food != nil { h.grams = grams }
                        model.add(h)
                        looked = .nothing
                        digits = ""
                    }
                }
            }
        case .notFound(let code):
            FRule()
            FNote("Not found: \(code).", color: Palette.text)
            NavigationLink(value: FoodRoute.foodEditor(id: nil, barcode: code, name: nil, plate: !libraryOnly)) {
                FAddLabel("Create this food")
            }
            .buttonStyle(.plain)
            NavigationLink(value: FoodRoute.bottleEditor(id: nil, barcode: code, name: nil, logs: !libraryOnly)) {
                FAddLabel("Build as a drink", symbol: "wineglass", tint: FMacroTint.alcohol)
            }
            .buttonStyle(.plain)
            FNote("A bottle: pick its kind, give its strength, and the alcohol, energy and usual carbs are worked out.", color: Palette.faint)
        case .offline:
            FRule()
            FNote("The gateway cannot be reached, so the barcode could not be looked up. Foods you have scanned before are still found.", color: Palette.text)
        }
    }

    private func look(_ raw: String) {
        let code = raw.filter(\.isNumber)
        guard !code.isEmpty, looked != .looking else { return }
        digits = code
        saved = nil
        looked = .looking
        Task {
            switch await model.scan(code) {
            case .found(let hit):
                grams = hit.grams ?? hit.food?.serving.first?.grams ?? 100
                looked = .found(hit)
            case .notFound: looked = .notFound(code)
            case .offline: looked = .offline
            }
        }
    }
}

/// The coffee orders, the standard one first. A tap logs one now.
struct FoodCoffeePanel: View {
    @ObservedObject var model: FoodModel
    @State private var logged: String?

    private func detail(_ order: Coffee.Order, standard: Bool) -> String {
        let n = order.nutrients
        return (standard ? "Standard · " : "") + "\(FoodFormat.whole(order.caffeine)) mg caffeine · \(FoodFormat.whole(n.kcal)) kcal"
    }

    var body: some View {
        FPanel(title: "Coffee", symbol: "cup.and.saucer", tint: FMacroTint.caffeine) {
            FRows(data: Coffee.orders) { order in
                Button {
                    model.log(coffee: order)
                    logged = order.name
                } label: {
                    FRow(
                        title: order.name, detail: detail(order, standard: order.id == Coffee.standard.id), value: "LOG",
                        chevron: false, symbol: "cup.and.saucer", tint: FMacroTint.caffeine, valueTint: FMacroTint.caffeine)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Log \(order.name)")
                .accessibilityHint(detail(order, standard: order.id == Coffee.standard.id))
            }
            if let logged { FNote("Logged \(logged).", color: Palette.text) }
        }
    }
}

struct FoodQuickTab: View {
    @ObservedObject var model: FoodModel
    /// The name: Search hands over what was typed there.
    @Binding var text: String
    @State private var kcal = ""
    @State private var protein = ""
    @State private var carbs = ""
    @State private var fat = ""
    @State private var said: String?

    private var name: String { text.trimmingCharacters(in: .whitespaces) }

    /// The figures typed. Energy is needed; an empty macro is none.
    private var nutrients: Nutrients? {
        guard let energy = FoodUI.parse(kcal) else { return nil }
        var n: Nutrients = ["kcal": energy]
        for (key, typed) in [("protein", protein), ("carbs", carbs), ("fat", fat)] {
            if let v = FoodUI.parse(typed) { n[key] = v }
        }
        return n
    }

    private var ready: Bool { !name.isEmpty && nutrients != nil }

    var body: some View {
        FPanel(title: "Quick entry", symbol: "bolt") {
            FField(label: "Name", placeholder: "Acme oat bar", text: $text)
            HStack(alignment: .bottom, spacing: 6) {
                FField(label: "kcal", placeholder: "210", text: $kcal, keyboard: .decimal, labelTint: FMacroTint.kcal)
                FField(label: "Protein", placeholder: "6", text: $protein, keyboard: .decimal, labelTint: FMacroTint.protein)
                FField(label: "Carbs", placeholder: "30", text: $carbs, keyboard: .decimal, labelTint: FMacroTint.carbs)
                FField(label: "Fat", placeholder: "8", text: $fat, keyboard: .decimal, labelTint: FMacroTint.fat)
            }
            FNote("Only the name and the calories are needed. Macros are in grams.", color: Palette.faint)
            HStack(spacing: 8) {
                FButton("Add to plate", prominent: true, wide: true) { add(saving: false) }.disabled(!ready)
                FButton("Save as a food", wide: true) { add(saving: true) }.disabled(!ready)
            }
            if let said { FNote(said, color: Palette.text) }
        }
        .onAppear(perform: split)
        FoodCoffeePanel(model: model)
        FPanel(title: "Drinks", symbol: "wineglass", tint: FMacroTint.alcohol) {
            NavigationLink(value: FoodRoute.drinkBuilder) {
                FRow(
                    title: "Build a drink", detail: "Beer, wine, spirit or cider, by glass or by weight", symbol: "wineglass",
                    tint: FMacroTint.alcohol)
            }
            .buttonStyle(.plain)
        }
    }

    /// A whole line handed over from Search ("Acme oat bar 210 6 30 8")
    /// goes into the fields it names.
    private func split() {
        guard kcal.isEmpty, case .success(let line) = QuickLine.parse(text) else { return }
        text = line.name
        kcal = FoodUI.plain(line.nutrients.kcal)
        protein = line.nutrients["protein"].map(FoodUI.plain) ?? ""
        carbs = line.nutrients["carbs"].map(FoodUI.plain) ?? ""
        fat = line.nutrients["fat"].map(FoodUI.plain) ?? ""
    }

    /// Puts the line on the plate. `saving` keeps it as one of the owner's
    /// foods too, with these figures as one serving, so it is found by
    /// Search the next time.
    private func add(saving: Bool) {
        guard let nutrients, !name.isEmpty else { return }
        if saving {
            let food = Food(name: name, serving: [Serving(label: "1 serving", grams: 100)], per100g: nutrients)
            model.save(food)
            model.add(PlateItem(.food(food, grams: 100)))
            said = "Saved \(name) to your foods, with these figures as one serving, and put it on the plate."
        } else {
            model.add(PlateItem(.quick(name: name, nutrients: nutrients)))
            said = nil
        }
        text = ""
        kcal = ""
        protein = ""
        carbs = ""
        fat = ""
    }
}
