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

struct FoodCopyTab: View {
    @ObservedObject var model: FoodModel
    @State private var note: String?
    /// Off every time the sheet opens: a copy leaves drinks out unless asked.
    @State private var includeDrinks = false

    var body: some View {
        let today = model.today
        let quick: [(title: String, day: String)] = [
            ("Yesterday", FoodTime.addDays(today, -1)),
            ("Same weekday last week", FoodTime.addDays(today, -7)),
            ("Two days ago", FoodTime.addDays(today, -2)),
        ]
        let earlier = model.snapshot.loggedDays.filter { $0 < today }
        FPanel(title: "Copy onto today") {
            VStack(spacing: 0) {
                ForEach(Array(quick.enumerated()), id: \.offset) { index, q in
                    let totals = model.snapshot.totals(on: q.day)
                    if index > 0 { FRule() }
                    Button {
                        let leftOut = includeDrinks ? 0 : model.drinksLeftOut(from: q.day)
                        note = copied(model.copy(from: q.day, includeDrinks: includeDrinks), from: q.title.lowercased(), leftOut: leftOut)
                    } label: {
                        FRow(title: q.title, detail: FoodUI.day(q.day), value: summary(totals), chevron: false)
                    }
                    .buttonStyle(.plain)
                    .disabled(totals.entries == 0)
                }
            }
            FRule()
            FSwitch(title: "Include drinks", isOn: $includeDrinks)
            if let note { FNote(note, color: Palette.text) }
        }
        FoodDrinksPanel(model: model)
        FPanel(title: "Earlier days", trailing: "\(earlier.count)") {
            if earlier.isEmpty { FNote("No earlier days are on this phone yet.") }
            VStack(spacing: 0) {
                ForEach(Array(earlier.enumerated()), id: \.element) { index, day in
                    if index > 0 { FRule() }
                    NavigationLink(value: FoodRoute.copyDay(day)) {
                        FRow(title: FoodUI.day(day), value: summary(model.snapshot.totals(on: day)))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

/// An earlier day: copy all of it, one meal window, or put single entries
/// on the plate.
struct FoodCopyDayView: View {
    @ObservedObject var model: FoodModel
    let day: String
    @State private var note: String?
    @State private var includeDrinks = false

    private static let windows: [(title: String, hours: ClosedRange<Int>)] = [
        ("Morning", 0...10), ("Midday", 11...15), ("Evening", 16...23),
    ]

    var body: some View {
        let entries = model.snapshot.entries(on: day)
        FScreen(model: model, title: FoodUI.day(day)) {
            FPanel(title: "Copy onto today", trailing: summary(model.snapshot.totals(on: day))) {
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
            FPanel(title: "Entries", trailing: "tap to put on the plate") {
                if entries.isEmpty { FNote("Nothing was logged on this day.") }
                FRows(data: entries) { entry in
                    Button {
                        model.add(FoodUI.plateItem(entry, in: model.snapshot))
                    } label: {
                        FRow(title: entry.name, detail: "\(FoodUI.clock(entry.at))  \(FoodUI.line(entry))", chevron: false)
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
        FPanel(title: "Meals", trailing: "per serving") {
            if meals.isEmpty { FNote("No meals yet. A meal is a set of foods you eat together.") }
            FRows(data: meals) { meal in
                HStack(spacing: 8) {
                    Button {
                        model.add(Plate.plateItem(meal, foods: model.snapshot.foods))
                    } label: {
                        FRow(title: meal.name, detail: FoodUI.line(Plate.nutrients(of: meal, foods: model.snapshot.foods)), chevron: false)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Adds one serving to the plate")
                    NavigationLink(value: FoodRoute.mealBuilder(meal.id)) {
                        FLabel("Edit", color: Palette.accent).padding(.horizontal, 10).frame(minHeight: FoodStyle.minTarget)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Edit \(meal.name)")
                }
            }
            NavigationLink(value: FoodRoute.mealBuilder(nil)) {
                FLabel("New meal", color: Palette.accent, size: 11)
                    .frame(maxWidth: .infinity, minHeight: FoodStyle.minTarget)
                    .overlay(FChamfer(cut: 7).strokeBorder(Palette.accent.opacity(0.5), lineWidth: 1))
            }
            .buttonStyle(.plain)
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
        FPanel(title: "Search") {
            HStack(alignment: .bottom, spacing: 8) {
                FField(label: "", placeholder: "Food or meal", text: $query)
                if model.searching { FLabel("Searching", size: 9).frame(height: 36) }
            }
            .onChange(of: query) { _, new in model.search(new) }
            FRows(data: model.hits) { hit in
                Button { model.add(hit) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        FRow(title: hit.name, detail: hitDetail(hit), chevron: false)
                        if let words = conflictWords(hit) {
                            Text(words).font(FoodStyle.body(12)).foregroundStyle(Palette.text).padding(.bottom, 6)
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
                        FLabel("New food", color: Palette.accent, size: 11)
                            .frame(maxWidth: .infinity, minHeight: FoodStyle.minTarget)
                            .overlay(FChamfer(cut: 7).strokeBorder(Palette.accent.opacity(0.5), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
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
        FPanel(title: "Scan a barcode") {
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
                FNote(FoodUI.line(food.nutrients(grams: grams)))
                if food.source == "off", !food.confirmed { FNote("Label data from Open Food Facts; check the figures.", color: Palette.text) }
            }
            if let words = conflictWords(hit) { FNote(words, color: Palette.text) }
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
                FLabel("Create this food", color: Palette.accent, size: 11)
                    .frame(maxWidth: .infinity, minHeight: FoodStyle.minTarget)
                    .overlay(FChamfer(cut: 7).strokeBorder(Palette.accent.opacity(0.5), lineWidth: 1))
            }
            .buttonStyle(.plain)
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
        FPanel(title: "Coffee") {
            FRows(data: Coffee.orders) { order in
                Button {
                    model.log(coffee: order)
                    logged = order.name
                } label: {
                    FRow(title: order.name, detail: detail(order, standard: order.id == Coffee.standard.id), value: "LOG", chevron: false)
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
    @Binding var text: String
    @State private var refusal: String?

    var body: some View {
        FoodCoffeePanel(model: model)
        FPanel(title: "Quick") {
            FField(label: "Name kcal protein carbs fat", placeholder: "Acme oat bar 210 6 30 8", text: $text) { add() }
            if let refusal { FNote(refusal, color: Palette.text) }
            FNote("Only the name and the calories are needed.", color: Palette.faint)
            FButton("Add to plate", wide: true) { add() }.disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
            FRule()
            NavigationLink(value: FoodRoute.drinkBuilder) {
                FRow(title: "Build a drink", detail: "Beer, wine, spirit or cider, by glass or by weight")
            }
            .buttonStyle(.plain)
        }
        .onChange(of: text) { _, _ in refusal = nil }
    }

    private func add() {
        switch QuickLine.parse(text) {
        case .success(let line):
            model.add(PlateItem(.quick(name: line.name, nutrients: line.nutrients)))
            text = ""
            refusal = nil
        case .failure(let refused):
            refusal = refused.reason
        }
    }
}
