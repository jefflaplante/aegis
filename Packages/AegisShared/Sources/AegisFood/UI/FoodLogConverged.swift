import AegisCore
import AegisDesign
import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

// The log sheet: one box to search, scan, say or write the whole plate
// in, where the day stands in one line, one list to tick any number of
// foods and meals in, and one button under it that logs them all.
// Everything else the food log does is behind More.

/// A state of the sheet to open in, for the demo and screenshots.
public enum FoodLogDemo: String, CaseIterable, Sendable {
    /// Three things ticked.
    case picked
    /// The plate opened, with foods in eggs, tubs and cups.
    case units
    /// Typing a name: the matches, one already ticked.
    case typing
    /// A whole plate written as one line.
    case line
    /// The barcode scanner in place of the list.
    case scan
    /// Just logged: the note with Undo.
    case logged
    /// What else the sheet reaches.
    case more
}

// MARK: Where the day stands

/// The day in one line: energy left, and protein, carbs and fat as thin
/// bars, each with what is ticked drawn lighter after what is logged.
struct FoodDayStrip: View {
    @ObservedObject var model: FoodModel

    var body: some View {
        let day = model.targetDay
        let eaten = model.snapshot.totals(on: day).totals
        let plate = Plate.total(model.plate)
        let target = model.target(on: day)
        let room = day == model.today ? model.todayRoom : nil
        RowOrColumn(spacing: 14) {
            energy(eaten.kcal + plate.kcal, goal: target?.kcal)
            HStack(spacing: 10) {
                bar("Protein", eaten.protein, plate.protein, target?.proteinG, FMacroTint.protein)
                bar("Carbs", eaten.carbs, plate.carbs, room?.carbsG ?? target?.carbsG, FMacroTint.carbs)
                bar("Fat", eaten.fat, plate.fat, room?.fatG ?? target?.fatG, FMacroTint.fat)
            }
        }
    }

    private func energy(_ have: Double, goal: Double?) -> some View {
        let words = goal.map { have <= $0 ? "kcal left" : "kcal past" } ?? "kcal"
        return HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(FoodFormat.whole(goal.map { abs($0 - have) } ?? have)).font(FoodStyle.display(20)).foregroundStyle(FMacroTint.kcal).monospacedDigit()
            Text(words).font(FoodStyle.body(12)).foregroundStyle(Palette.dim)
        }
        .lineLimit(1).fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Energy")
        .accessibilityValue(
            goal.map { "\(FoodFormat.whole(have)) of \(FoodFormat.whole($0)) kilocalories, \(Against.words(have, $0, unit: "kilocalories"))" }
                ?? "\(FoodFormat.whole(have)) kilocalories")
    }

    private func bar(_ label: String, _ eaten: Double, _ plate: Double, _ goal: Double?, _ tint: Color) -> some View {
        let have = eaten + plate
        let g = max(goal ?? 0, 1)
        return VStack(alignment: .leading, spacing: 4) {
            (Text(String(label.prefix(1))).foregroundColor(tint)
                + Text(" " + FoodFormat.whole(have) + (goal.map { "/" + FoodFormat.whole($0) } ?? " g")).foregroundColor(Palette.dim))
                .font(FoodStyle.mono(11)).lineLimit(1).minimumScaleFactor(0.7)
            GeometryReader { geometry in
                let w = geometry.size.width
                let a = goal == nil ? 0 : min(1, eaten / g)
                let b = goal == nil ? 0 : min(1, have / g)
                ZStack(alignment: .leading) {
                    Rectangle().fill(Palette.line.opacity(0.9))
                    Rectangle().fill(tint).frame(width: w * a)
                    Rectangle().fill(tint.opacity(0.38)).frame(width: max(0, w * (b - a))).offset(x: w * a)
                }
            }
            .frame(height: 4)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(goal.map { "\(FoodFormat.whole(have)) of \(FoodFormat.whole($0)) grams" } ?? "\(FoodFormat.whole(have)) grams")
    }
}

// MARK: The box

/// One box: search, a line of the whole plate, the scanner and the
/// microphone.
struct FoodSearchBox: View {
    @Binding var text: String
    @Binding var scanning: Bool
    var focus: FocusState<Bool>.Binding
    /// Nil when the app has no speech to text.
    var listening: Bool?
    var onMic: () -> Void
    var onSubmit: () -> Void
    /// Up (-1) or down (+1) the results, from the keyboard.
    var onMove: (Int) -> Void = { _ in }
    /// Delete in an empty box: the plate's last row comes off.
    var onDeleteEmpty: () -> Void = {}

    var body: some View {
        let active = scanning || !text.isEmpty || focus.wrappedValue
        HStack(spacing: 2) {
            Image(systemName: "magnifyingglass").font(.system(size: FoodStyle.scaled(15), weight: .medium)).foregroundStyle(Palette.accent)
                .padding(.leading, 12)
            TextField("", text: $text, prompt: Text("Search, or “2 eggs, latte”").foregroundStyle(Palette.faint))
                .textFieldStyle(.plain)
                .font(FoodStyle.body(16))
                .foregroundStyle(Palette.text)
                .tint(Palette.accent)
                .focused(focus)
                .submitLabel(.done)
                .onSubmit(onSubmit)
                #if os(macOS)
                // The Mac's text field takes arrows, Escape and Delete before
                // SwiftUI hears them: a key monitor gets them first.
                .background(FoodBoxKeys(focused: focus.wrappedValue) { key in
                    switch key {
                    case .down: onMove(1); return true
                    case .up: onMove(-1); return true
                    case .escape:
                        guard !text.isEmpty else { return false }
                        text = ""
                        return true
                    case .delete:
                        guard text.isEmpty else { return false }
                        onDeleteEmpty()
                        return true
                    }
                })
                #else
                // A keyboard on an iPad: the same, where UIKit passes them on.
                .onKeyPress(.downArrow) { onMove(1); return .handled }
                .onKeyPress(.upArrow) { onMove(-1); return .handled }
                .onKeyPress(.escape) {
                    guard !text.isEmpty else { return .ignored }
                    text = ""
                    return .handled
                }
                .onKeyPress(.delete) {
                    guard text.isEmpty else { return .ignored }
                    onDeleteEmpty()
                    return .handled
                }
                #endif
                .padding(.leading, 6)
                .frame(minHeight: FoodStyle.scaled(44))
                #if os(iOS)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                #endif
                .accessibilityLabel("Search, or write what you ate")
            if !text.isEmpty {
                boxButton("xmark", label: "Clear", tint: Palette.dim) { text = "" }
            }
            boxButton("barcode.viewfinder", label: scanning ? "Back to search" : "Scan a barcode", tint: scanning ? Palette.void : Palette.dim, fill: scanning) {
                scanning.toggle()
                text = ""
                if scanning { focus.wrappedValue = false }
            }
            .accessibilityAddTraits(scanning ? .isSelected : [])
            if let listening {
                boxButton(listening ? "stop.fill" : "mic", label: listening ? "Stop and use what was said" : "Say it",
                    tint: listening ? Palette.void : Palette.dim, fill: listening, action: onMic)
            }
        }
        .padding(.trailing, 4)
        .frame(height: FoodStyle.scaled(50))
        .background(FChamfer(cut: 8).fill(Palette.deep))
        .overlay(FChamfer(cut: 8).strokeBorder(active ? Palette.accent : Palette.line, lineWidth: 1))
    }

    private func boxButton(_ symbol: String, label: String, tint: Color, fill: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: FoodStyle.scaled(16), weight: .medium)).foregroundStyle(tint)
                .frame(width: FoodStyle.scaled(40), height: FoodStyle.scaled(40))
                .background(fill ? Palette.accent : Color.clear)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

// MARK: The list

enum FoodPickSet: String, CaseIterable {
    case recent, meals, starred

    var label: String {
        switch self {
        case .recent: return "Recent"
        case .meals: return "Meals"
        case .starred: return "Starred"
        }
    }
}

/// The symbol and tint of a food or meal.
enum FoodPickLook {
    static func symbol(isMeal: Bool, isDrink: Bool, food: Food?) -> String {
        if isMeal { return "fork.knife" }
        if isDrink { return "wineglass" }
        if let food, food.per100g["caffeine"] ?? 0 > 0 { return "cup.and.saucer" }
        if food?.barcode != nil { return "barcode" }
        return "leaf"
    }

    static func tint(isMeal: Bool, isDrink: Bool, food: Food?) -> Color {
        if isMeal { return Palette.accent }
        if isDrink { return FMacroTint.alcohol }
        if let food, food.per100g["caffeine"] ?? 0 > 0 { return FMacroTint.caffeine }
        if food?.barcode != nil { return Palette.warn }
        return Palette.ok
    }

    static func food(_ item: PlateItem) -> Food? {
        if case .food(let food, _) = item.what { return food }
        return nil
    }

    static func symbol(_ pick: FoodPick) -> String { symbol(isMeal: pick.isMeal, isDrink: pick.isDrink, food: food(pick.item)) }
    static func tint(_ pick: FoodPick) -> Color { tint(isMeal: pick.isMeal, isDrink: pick.isDrink, food: food(pick.item)) }

    static func symbol(_ item: PlateItem) -> String {
        switch item.what {
        case .food(let food, _): return symbol(isMeal: false, isDrink: food.drink != nil, food: food)
        case .meal: return "fork.knife"
        case .quick: return "bolt"
        }
    }

    static func tint(_ item: PlateItem) -> Color {
        switch item.what {
        case .food(let food, _): return tint(isMeal: false, isDrink: food.drink != nil, food: food)
        case .meal: return Palette.accent
        case .quick: return Palette.violet
        }
    }
}

/// Recent, Meals and Starred, and the chosen one's foods as a list. Any
/// number can be ticked; the button under the list logs them together.
struct FoodUsual: View {
    @ObservedObject var model: FoodModel
    @Binding var set: FoodPickSet
    /// A food was ticked, or another list chosen.
    var used: () -> Void = {}

    /// Rows are short, so more fit than tiles did.
    static let recentLimit = 14

    var body: some View {
        let picks: [FoodPick] = switch set {
        case .recent: FoodPicks.recent(in: model.snapshot, usage: model.usage, limit: Self.recentLimit)
        case .meals: FoodPicks.meals(in: model.snapshot, usage: model.usage)
        case .starred: FoodPicks.starred(model.starred, in: model.snapshot, usage: model.usage)
        }
        VStack(alignment: .leading, spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(FoodPickSet.allCases, id: \.self) { s in
                        Button {
                            set = s
                            used()
                        } label: { chip(s.label, on: s == set) }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(s == set ? .isSelected : [])
                    }
                    NavigationLink(value: FoodRoute.copyDays) { chip("Copy a day", symbol: "doc.on.doc") }.buttonStyle(.plain)
                }
            }
            if picks.isEmpty {
                FNote(
                    set == .starred
                        ? "Nothing starred yet. Press and hold a food to star it."
                        : set == .meals ? "No meals yet. Tick foods, open the plate and save it as a meal." : "Nothing logged lately. Search or scan to begin.",
                    color: Palette.faint)
            } else {
                FoodPickList(items: picks) { pick, _ in
                    FoodPickRow(
                        model: model, id: pick.id, name: Text(pick.name).foregroundColor(Palette.text), pick: pick,
                        item: model.plateItem(pick.id)
                    ) {
                        model.toggle(pick)
                        used()
                    }
                }
            }
        }
    }

    private func chip(_ label: String, symbol: String? = nil, on: Bool = false) -> some View {
        HStack(spacing: 5) {
            if let symbol { Image(systemName: symbol).font(.system(size: FoodStyle.scaled(11))) }
            Text(label).font(FoodStyle.body(13).weight(.medium)).lineLimit(1).fixedSize()
        }
        .foregroundStyle(on ? Palette.void : symbol == nil ? Palette.text : Palette.dim)
        .padding(.horizontal, 12).frame(height: FoodStyle.scaled(34))
        .background(on ? Palette.accent : Color.clear)
        .overlay(Rectangle().strokeBorder(on ? Palette.accent : Palette.line, lineWidth: 1))
        .contentShape(Rectangle())
    }
}

/// The frame both lists stand in: the usual foods and what a search finds.
struct FoodPickList<Item: Identifiable, Row: View>: View {
    let items: [Item]
    @ViewBuilder var row: (Item, Int) -> Row

    var body: some View {
        // Lazy: only the rows on the screen are made.
        LazyVStack(spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                VStack(spacing: 0) {
                    if index > 0 { FRule() }
                    row(item, index)
                }
            }
        }
        .padding(.horizontal, 12)
        .background(FChamfer(cut: 10).fill(Palette.deep))
        .overlay(FChamfer(cut: 10).strokeBorder(Palette.line, lineWidth: 1))
    }
}

/// A food or meal to tick. Ticked, its amount can be changed right here.
struct FoodPickRow: View {
    @ObservedObject var model: FoodModel
    let id: String
    let name: Text
    let pick: FoodPick?
    /// Its line on the plate while it is ticked.
    let item: PlateItem?
    var tag: String?
    var conflicts: [String] = []
    /// A reference food is not the owner's yet: it has no menu.
    var menu = true
    /// The keyboard is on it.
    var highlighted = false
    let toggle: () -> Void
    @State private var hovered = false

    var body: some View {
        let on = item != nil
        let n = item?.nutrients ?? pick?.nutrients ?? [:]
        VStack(alignment: .leading, spacing: 0) {
            Button(action: toggle) {
                HStack(spacing: 12) {
                    FoodTick(on: on, size: 26)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            name.font(FoodStyle.body(15)).lineLimit(2).multilineTextAlignment(.leading)
                            if model.isStarred(id) {
                                Image(systemName: "star.fill").font(.system(size: FoodStyle.scaled(9))).foregroundStyle(Palette.warn)
                            }
                        }
                        let detail = [on ? nil : pick?.amount, tag].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
                        if !detail.isEmpty {
                            Text(detail).font(FoodStyle.body(12)).foregroundStyle(Palette.dim).lineLimit(TextSize.lines)
                        }
                        if !conflicts.isEmpty {
                            Text("Contains " + conflicts.joined(separator: ", ")).font(FoodStyle.body(12)).foregroundStyle(Palette.warn)
                        }
                    }
                    Spacer(minLength: 6)
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(FoodFormat.whole(n.kcal) + " kcal").font(FoodStyle.mono(12).weight(.medium)).foregroundStyle(FMacroTint.kcal)
                        Text("\(FoodFormat.whole(n.protein)) g P").font(FoodStyle.mono(11)).foregroundStyle(FMacroTint.protein)
                    }
                    .fixedSize()
                }
                .padding(.vertical, 7)
                .frame(minHeight: FoodStyle.scaled(50))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(on ? "Ticked. Tap to take it off." : "Tap to tick it.")
            .accessibilityAddTraits(on ? .isSelected : [])
            if let item, let amount = FoodUnits.amount(of: item) {
                FoodStepper(model: model, item: item, amount: amount).padding(.leading, 38).padding(.bottom, 9)
            }
        }
        .background {
            Palette.accent.opacity(highlighted ? 0.14 : on ? 0.08 : hovered ? 0.05 : 0).padding(.horizontal, -12)
        }
        .onHover { hovered = $0 }
        .contextMenu { if menu { FoodPickMenu(model: model, id: id, isMeal: pick?.isMeal ?? false) } }
    }
}

/// Less and more of one line of the plate, in its own unit.
struct FoodStepper: View {
    @ObservedObject var model: FoodModel
    let item: PlateItem
    let amount: FoodUnits.Amount

    var body: some View {
        HStack(spacing: 6) {
            button("minus", label: "Less \(item.name)", by: -1).disabled(amount.quantity <= amount.unit.step + 1e-9)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(FoodUnits.format(amount.quantity)).font(FoodStyle.mono(14).weight(.medium)).foregroundStyle(Palette.text)
                Text(FoodUnits.name(amount.unit, amount.quantity)).font(FoodStyle.mono(11)).foregroundStyle(Palette.dim)
            }
            .frame(minWidth: FoodStyle.scaled(96))
            .accessibilityElement(children: .combine)
            button("plus", label: "More \(item.name)", by: 1)
        }
    }

    private func button(_ symbol: String, label: String, by presses: Int) -> some View {
        Button {
            model.change(item.id) { FoodUnits.step($0, by: presses, foods: model.snapshot.foods) }
        } label: {
            Image(systemName: symbol).font(.system(size: FoodStyle.scaled(12), weight: .medium)).foregroundStyle(Palette.text)
                .frame(width: FoodStyle.scaled(40), height: FoodStyle.scaled(34))
                .overlay(Rectangle().strokeBorder(Palette.line, lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// Star, and for a meal, change it.
struct FoodPickMenu: View {
    @ObservedObject var model: FoodModel
    let id: String
    let isMeal: Bool

    var body: some View {
        Button { model.toggleStar(id) } label: {
            Label(model.isStarred(id) ? "Unstar" : "Star", systemImage: model.isStarred(id) ? "star.slash" : "star")
        }
        if isMeal {
            NavigationLink(value: FoodRoute.mealBuilder(id)) { Label("Change this meal", systemImage: "pencil") }
        } else if model.snapshot.foods[id] != nil {
            NavigationLink(value: FoodRoute.foodEditor(id: id, barcode: nil, name: nil, plate: false)) {
                Label("Change this food", systemImage: "pencil")
            }
        }
    }
}

/// On the plate (a tick) or not (a plus).
struct FoodTick: View {
    let on: Bool
    var size: CGFloat = 26

    var body: some View {
        Image(systemName: on ? "checkmark" : "plus")
            .font(.system(size: FoodStyle.scaled(size * 0.5), weight: on ? .bold : .medium))
            .foregroundStyle(on ? Palette.void : Palette.accent)
            .frame(width: size, height: size)
            .background(on ? Palette.accent : Color.clear)
            .overlay(Rectangle().strokeBorder(on ? Palette.accent : Palette.line, lineWidth: 1))
            .accessibilityHidden(true)
    }
}

// MARK: Type-ahead

/// What the box finds as it is typed in: the owner's own first, then the
/// gateway's reference foods. A tap ticks one onto the plate.
struct FoodFound: View {
    @ObservedObject var model: FoodModel
    let query: String
    /// The row the keyboard is on (arrows, then Return); nil until used.
    var highlight: Int? = nil
    var toggle: (Hit) -> Void
    var quick: (String) -> Void

    var body: some View {
        let asked = query.trimmingCharacters(in: .whitespaces)
        VStack(alignment: .leading, spacing: 8) {
            if !model.hits.isEmpty {
                FoodPickList(items: model.hits) { hit, index in row(hit, highlighted: highlight == index) }
            }
            if model.searching { FLabel("Searching the reference foods", size: 9) }
            if model.hits.isEmpty, !model.searching {
                FNote("Nothing of yours is called “\(asked)”. Scan it, or type figures after the name: “burrito 750 35 80 25”.", color: Palette.text)
                if case .success(let line) = QuickLine.parse(asked) {
                    FButton("Add \(line.name), \(FoodFormat.whole(line.nutrients.kcal)) kcal", prominent: true, wide: true) {
                        model.add(PlateItem(.quick(name: line.name, nutrients: line.nutrients)))
                        quick("")
                    }
                }
                HStack(spacing: 8) {
                    Button { quick(asked) } label: { FAddLabel("Quick figures", symbol: "bolt") }.buttonStyle(.plain)
                    NavigationLink(value: FoodRoute.foodEditor(id: nil, barcode: nil, name: asked, plate: true)) { FAddLabel("New food") }
                        .buttonStyle(.plain)
                }
                NavigationLink(value: FoodRoute.bottleEditor(id: nil, barcode: nil, name: asked, logs: true)) {
                    FAddLabel("New drink", symbol: "wineglass", tint: FMacroTint.alcohol)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func row(_ hit: Hit, highlighted on: Bool) -> some View {
        let tag: String = switch hit.kind {
        case "meal": "your meal"
        case "ref": hit.food?.brand.flatMap { $0.isEmpty ? nil : $0 } ?? "reference"
        default: (hit.uses ?? 0) > 0 ? "yours, \(hit.uses ?? 0)×" : "yours"
        }
        return FoodPickRow(
            model: model, id: hit.id, name: highlighted(hit.name), pick: model.pick(hit),
            item: model.plateItem(hit.id) ?? hit.food.flatMap { model.plateItem($0.id) }, tag: tag, conflicts: hit.conflicts ?? [],
            menu: hit.kind != "ref", highlighted: on
        ) { toggle(hit) }
    }

    /// The name with what was typed underlined in the accent, where it is.
    private func highlighted(_ name: String) -> Text {
        let words = query.lowercased().split(separator: " ").map(String.init).filter { !$0.isEmpty }
        let lower = name.lowercased()
        guard let word = words.first(where: { lower.contains($0) }), let range = lower.range(of: word) else {
            return Text(name).foregroundColor(Palette.text)
        }
        let start = name.index(name.startIndex, offsetBy: lower.distance(from: lower.startIndex, to: range.lowerBound))
        let end = name.index(start, offsetBy: word.count)
        return Text(name[..<start]).foregroundColor(Palette.text)
            + Text(name[start..<end]).foregroundColor(Palette.accent).underline(true, color: Palette.accent)
            + Text(name[end...]).foregroundColor(Palette.text)
    }
}

// MARK: One line

/// A whole plate written in the box, read part by part.
struct FoodLineCard: View {
    @ObservedObject var model: FoodModel
    let parts: [LineReader.Part]
    /// Searches for a part that was not found.
    var search: (String) -> Void
    var add: () -> Void

    var body: some View {
        let known = parts.filter(\.known).count
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "sparkle").font(.system(size: FoodStyle.scaled(12))).foregroundStyle(Palette.violet)
                FLabel("Read from your line", color: Palette.violet, size: 9)
            }
            .padding(.vertical, 8)
            ForEach(parts) { part in
                row(part)
                FRule()
            }
            if known > 0 {
                Button(action: add) {
                    HStack(spacing: 8) {
                        Image(systemName: "plus").font(.system(size: FoodStyle.scaled(13), weight: .semibold))
                        Text("Add \(FoodUI.count(known, "line", "lines")) to the plate").font(FoodStyle.body(14).weight(.semibold))
                    }
                    .foregroundStyle(Palette.accent)
                    .frame(maxWidth: .infinity, minHeight: FoodStyle.scaled(44))
                    .overlay(Rectangle().strokeBorder(Palette.accent, lineWidth: 1))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.top, 10)
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 12)
        .background(Palette.deep)
        .overlay(Rectangle().strokeBorder(Palette.violet, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
    }

    private func row(_ part: LineReader.Part) -> some View {
        let amount = part.item.flatMap(FoodUnits.amount(of:))
        let tint = part.known ? Palette.ok : Palette.warn
        return Button {
            if !part.known { search(part.words.isEmpty ? part.text : part.words) }
        } label: {
            HStack(spacing: 10) {
                Text(amount.map { FoodUnits.format($0.quantity) } ?? "?")
                    .font(FoodStyle.mono(13).weight(.medium)).foregroundStyle(tint)
                    .frame(minWidth: FoodStyle.scaled(30), minHeight: FoodStyle.scaled(30)).padding(.horizontal, 2)
                    .overlay(Rectangle().strokeBorder(tint, lineWidth: 1))
                VStack(alignment: .leading, spacing: 2) {
                    Text(part.name ?? "“\(part.text)”").font(FoodStyle.body(15)).foregroundStyle(Palette.text).lineLimit(TextSize.lines)
                    Text(part.known ? amount.map { FoodUnits.label($0.quantity, $0.unit) } ?? "" : "Not one of yours: tap to search for it")
                        .font(FoodStyle.body(12)).foregroundStyle(Palette.dim).lineLimit(TextSize.lines)
                }
                Spacer(minLength: 6)
                if let item = part.item {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(FoodFormat.whole(item.nutrients.kcal)).font(FoodStyle.mono(13).weight(.medium)).foregroundStyle(FMacroTint.kcal)
                        Text("\(FoodFormat.whole(item.nutrients.protein)) g P").font(FoodStyle.mono(11)).foregroundStyle(FMacroTint.protein)
                    }
                }
            }
            .padding(.vertical, 8)
            .frame(minHeight: FoodStyle.scaled(50))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(part.known)
    }
}

// MARK: The scanner

/// The camera where the list was, while the barcode button is on. A
/// product found goes on the plate at one serving.
struct FoodScanArea: View {
    @ObservedObject var model: FoodModel
    @State private var canScan = false
    @State private var digits = ""
    @State private var looking = false
    @State private var said: String?
    @State private var missing: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .bottom) {
                #if os(iOS)
                if canScan {
                    FoodBarcodeScanner { code in look(code) }
                        .accessibilityLabel("Camera, looking for a barcode")
                } else {
                    placeholder
                }
                #else
                placeholder
                #endif
                Text("Hold a barcode in the box. Tap the barcode icon again for search.")
                    .font(FoodStyle.body(12)).foregroundStyle(Palette.text).multilineTextAlignment(.center)
                    .padding(.horizontal, 12).padding(.bottom, 10)
            }
            .frame(height: 230)
            .clipShape(FChamfer(cut: 10))
            .overlay(FChamfer(cut: 10).strokeBorder(Palette.accent, lineWidth: 1))
            HStack(alignment: .bottom, spacing: 8) {
                FField(label: canScan ? "" : "No camera here: the digits", placeholder: "0000000000000", text: $digits, keyboard: .digits) { look(digits) }
                FButton("Look up") { look(digits) }.disabled(digits.trimmingCharacters(in: .whitespaces).isEmpty || looking)
            }
            if looking { FNote("Looking it up.") }
            if let said { FNote(said, color: Palette.text) }
            if let missing {
                FNote("Not found: \(missing).", color: Palette.text)
                HStack(spacing: 8) {
                    NavigationLink(value: FoodRoute.foodEditor(id: nil, barcode: missing, name: nil, plate: true)) { FAddLabel("Create this food") }
                        .buttonStyle(.plain)
                    NavigationLink(value: FoodRoute.bottleEditor(id: nil, barcode: missing, name: nil, logs: false)) {
                        FAddLabel("As a drink", symbol: "wineglass", tint: FMacroTint.alcohol)
                    }
                    .buttonStyle(.plain)
                }
            }
            NavigationLink(value: FoodRoute.scanFood) {
                FRow(title: "Scan into your foods", detail: "Save products without putting them on the plate", symbol: "tray.and.arrow.down")
            }
            .buttonStyle(.plain)
        }
        #if os(iOS)
        .task { canScan = await FoodBarcodeScanner.ready() }
        #endif
    }

    private var placeholder: some View {
        ZStack {
            Palette.deep
            Rectangle().strokeBorder(Palette.accent, lineWidth: 2).frame(width: 230, height: FoodStyle.scaled(110))
            Rectangle().fill(Palette.warn).frame(width: 214, height: 2)
        }
        .accessibilityHidden(true)
    }

    private func look(_ raw: String) {
        let code = raw.filter(\.isNumber)
        guard !code.isEmpty, !looking else { return }
        looking = true
        said = nil
        missing = nil
        Task {
            let result = await model.scan(code)
            looking = false
            switch result {
            case .found(let hit):
                if !(model.onPlate(hit.id) || hit.food.map { model.onPlate($0.id) } == true) { model.toggle(hit) }
                said = "Put \(hit.name) on the plate. Scan the next one, or tap the barcode icon for search."
                digits = ""
            case .notFound: missing = code
            case .offline: said = HostApp.words("The gateway cannot be reached, so the barcode could not be looked up. Foods you have scanned before are still found.", local: "The barcode could not be looked up. That needs the internet. Foods you have scanned before are still found.")
            }
        }
    }
}

// MARK: The rest of the sheet

/// What does not belong to logging a meal: the day's alcohol, water,
/// supplements due, the weekly check-in, and every other screen.
struct FoodMoreView: View {
    @ObservedObject var model: FoodModel

    var body: some View {
        FScreen(model: model, title: "More") {
            // The day's alcohol, and the room made for it in carbs and fat,
            // as the Today card has it.
            if model.todayDrinks.alcoholG > 0 {
                FoodAlcoholLine(alcohol: model.todayDrinks, stdDrinkG: model.snapshot.settings.standardDrinkG, room: model.todayRoom)
            }
            if !model.amending { FoodWaterRow(model: model) }
            if let checkin = model.snapshot.checkin { FoodCheckinCard(model: model, checkin: checkin) }
            if !model.dueNow.isEmpty {
                FPanel(title: "Supplements", trailing: "due now", symbol: "pills", tint: Palette.violet) {
                    FoodDueLines(model: model, lines: model.dueNow)
                }
            }
            FoodMoreList(model: model)
        }
    }

    /// Whether something in here waits for the owner.
    @MainActor static func waits(_ model: FoodModel) -> Bool {
        model.snapshot.checkin != nil || model.dueNow.contains { !$0.taken }
    }
}

/// The screens the log sheet reaches.
struct FoodMoreList: View {
    @ObservedObject var model: FoodModel

    var body: some View {
        let foods = model.snapshot.foods.values.filter { !($0.archived ?? false) }.count
        FPanel(title: "Go to", symbol: "square.grid.2x2") {
            VStack(spacing: 0) {
                link(.copyDays, "Copy a day", "Yesterday, last week, or any day the phone holds", "doc.on.doc")
                FRule()
                link(.quick, "Quick figures, coffee and drinks", "A name and its calories, a coffee order, a drink", "bolt")
                FRule()
                link(.day(model.today), "Today's entries", "Change an amount or a time, remove, log again", "list.bullet",
                    value: "\(model.todayTotals.entries)")
                FRule()
                link(.days, "Earlier days", "Open a day to change, remove or add to it", "calendar")
                FRule()
                link(.supplements, "Supplements", FoodUI.count(model.snapshot.supplements.count, "supplement", "supplements"), "pills", tint: Palette.violet)
                FRule()
                link(.goal, "Goal", model.snapshot.phase.map { $0.kind.capitalized } ?? "No phase set", "target", tint: Palette.ok)
                FRule()
                link(.foods, "Your foods", "\(FoodUI.count(foods, "food", "foods")) to change or archive", "leaf", tint: Palette.ok)
                FRule()
                link(.mealBuilder(nil), "Build a meal", "A set of foods you eat together", "fork.knife")
                FRule()
                link(.body, "Weight and waist", "Type a reading in, or take one back", "scalemass", tint: Palette.blue)
                FRule()
                link(.settings, "Settings", model.inApp ? "Water, drinks, when a day ends" : "Water, drinks, when a day ends, the assistant", "gearshape", tint: Palette.dim)
            }
        }
    }

    private func link(_ route: FoodRoute, _ title: String, _ detail: String, _ symbol: String, tint: Color = Palette.accent, value: String? = nil) -> some View {
        NavigationLink(value: route) { FRow(title: title, detail: detail, value: value, symbol: symbol, tint: tint) }
            .buttonStyle(.plain)
    }
}

/// The log sheet's first screen.
struct FoodLogMain: View {
    @ObservedObject var model: FoodModel
    @Binding var path: [FoodRoute]
    @Binding var query: String
    @Binding var scanning: Bool
    @Binding var set: FoodPickSet
    @Binding var quickText: String
    var focus: FocusState<Bool>.Binding
    @State private var listening = false
    @State private var shown = false
    /// The result the arrow keys are on. On the Mac the first is on from
    /// the start, so Return takes it; elsewhere only once an arrow is used.
    @State private var highlight: Int?
    /// Something was ticked since the last letter: the next one typed
    /// begins a new search.
    @State private var ticked = false

    var body: some View {
        let text = query.trimmingCharacters(in: .whitespaces)
        let isLine = !scanning && LineReader.isLine(text)
        let parts = isLine ? LineReader.read(text, in: model.snapshot, usage: model.usage) : []
        FScreen(
            model: model, title: model.amending ? "Amend \(FoodUI.day(model.targetDay))" : "Log food", root: true,
            leading: AnyView(more),
            pinned: AnyView(
                VStack(spacing: 10) {
                    FoodSearchBox(
                        text: $query, scanning: $scanning, focus: focus, listening: model.dictation == nil ? nil : listening, onMic: mic,
                        onSubmit: { submit(isLine: isLine, parts: parts) },
                        onMove: move, onDeleteEmpty: removeLast)
                    FoodDayStrip(model: model)
                })
        ) {
            if model.amending { FoodAmendingBanner(model: model) { path = [.day(model.targetDay)] } }
            if scanning {
                FoodScanArea(model: model)
            } else if text.isEmpty {
                FoodUsual(model: model, set: $set, used: putKeyboardAway)
            } else if isLine, parts.contains(where: { !$0.words.isEmpty }) {
                FoodLineCard(model: model, parts: parts, search: { query = $0 }, add: { addLine(parts) })
            } else {
                FoodFound(model: model, query: text, highlight: highlight, toggle: tick) { name in
                    if name.isEmpty {
                        query = ""
                    } else {
                        quickText = name + " "
                        path.append(.quick)
                    }
                }
            }
        }
        .onChange(of: query) { _, new in
            let t = new.trimmingCharacters(in: .whitespaces)
            // A line of the whole plate is read here; only a name is searched.
            model.search(LineReader.isLine(t) ? "" : t)
            highlight = Self.startsHighlighted ? 0 : nil
            ticked = false
        }
        // Back in the box after ticking: what is typed next replaces the
        // last search.
        .onChange(of: focus.wrappedValue) { _, focused in
            if focused, ticked { selectBox() }
        }
        // Logged: back to the usual foods.
        .onChange(of: model.lastLogged.map(\.id)) { _, logged in
            guard !logged.isEmpty else { return }
            query = ""
            putKeyboardAway()
        }
        .onAppear { shown = true }
        .onDisappear {
            // Left while it listens: the microphone goes off.
            shown = false
            if listening { mic() }
        }
    }

    private var more: some View {
        NavigationLink(value: FoodRoute.more) {
            HStack(spacing: 5) {
                FLabel("More", color: Palette.accent, size: 11)
                if FoodMoreView.waits(model) { Circle().fill(Palette.warn).frame(width: 6, height: 6) }
            }
            .frame(minWidth: FoodStyle.scaled(64), minHeight: FoodStyle.minTarget, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("More")
        .accessibilityValue(FoodMoreView.waits(model) ? "Something is waiting for you" : "")
    }

    /// Picking from the list needs the room the keyboard takes. The Mac's
    /// box keeps the keys: nothing is covered there.
    private func putKeyboardAway() {
        #if os(iOS)
        focus.wrappedValue = false
        #endif
    }

    /// Ticks or unticks a result. The results stay, to tick another; the
    /// words in the box are selected, so typing begins the next search.
    private func tick(_ hit: Hit) {
        model.toggle(hit)
        ticked = true
        if focus.wrappedValue { selectBox() }
    }

    private func selectBox() {
        // After the field has the keyboard.
        DispatchQueue.main.async {
            #if os(iOS)
            UIApplication.shared.sendAction(#selector(UIResponder.selectAll(_:)), to: nil, from: nil, for: nil)
            #elseif os(macOS)
            NSApp.sendAction(#selector(NSResponder.selectAll(_:)), to: nil, from: nil)
            #endif
        }
    }

    #if os(macOS)
    static let startsHighlighted = true
    #else
    static let startsHighlighted = false
    #endif

    /// Return in the box: a line goes on the plate; otherwise the result
    /// the keyboard is on is ticked (or unticked), and the box stays for
    /// the next one.
    private func submit(isLine: Bool, parts: [LineReader.Part]) {
        if isLine {
            addLine(parts)
        } else if let highlight, model.hits.indices.contains(highlight) {
            tick(model.hits[highlight])
        }
        focus.wrappedValue = true
    }

    private func move(_ by: Int) {
        guard !model.hits.isEmpty else { return }
        let at = (highlight ?? (by > 0 ? -1 : model.hits.count)) + by
        highlight = min(max(at, 0), model.hits.count - 1)
    }

    private func removeLast() {
        guard !model.plate.isEmpty else { return }
        model.plate.removeLast()
    }

    /// The parts read put on the plate, each once, and the box cleared.
    private func addLine(_ parts: [LineReader.Part]) {
        let items = parts.compactMap(\.item)
        guard !items.isEmpty else { return }
        let ids = Set(items.compactMap(\.sourceID))
        model.plate.removeAll { $0.sourceID.map(ids.contains) ?? false }
        model.plate.append(contentsOf: items)
        // What was not found stays in the box, to search for it.
        query = parts.filter { !$0.known }.map(\.text).joined(separator: ", ")
    }

    private func mic() {
        guard let dictation = model.dictation else { return }
        if listening {
            listening = false
            Task {
                if let said = await dictation.stop(), !said.isEmpty {
                    query = query.isEmpty ? said : query + ", " + said
                }
            }
        } else {
            Task {
                do {
                    try await dictation.start()
                    // Left while the permission was asked for.
                    guard shown else { return _ = await dictation.stop() }
                    listening = true
                } catch {
                    model.problem = (error as? LocalizedError)?.errorDescription
                        ?? "The microphone could not be used. Speech needs the microphone and speech recognition allowed in Settings."
                }
            }
        }
    }
}

#if os(macOS)
/// Keys for the search box on the Mac, heard before the text field: up and
/// down walk the results, Escape empties the box (an empty box lets Escape
/// close the sheet), Delete in an empty box takes the plate's last row off.
/// Only while the box has focus, in this view's window, with no modifier.
struct FoodBoxKeys: NSViewRepresentable {
    enum Key { case up, down, escape, delete }
    var focused: Bool
    /// True when the key was used.
    var handle: (Key) -> Bool

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        context.coordinator.view = view
        context.coordinator.monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak coordinator = context.coordinator] event in
            guard let coordinator, coordinator.focused, let window = coordinator.view?.window, event.window === window,
                  event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty
            else { return event }
            let key: Key? = switch event.keyCode {
            case 125: .down
            case 126: .up
            case 53: .escape
            case 51: .delete
            default: nil
            }
            guard let key, coordinator.handle?(key) == true else { return event }
            return nil
        }
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        context.coordinator.focused = focused
        context.coordinator.handle = handle
    }

    static func dismantleNSView(_ view: NSView, coordinator: Coordinator) {
        if let monitor = coordinator.monitor { NSEvent.removeMonitor(monitor) }
        coordinator.monitor = nil
    }

    final class Coordinator {
        weak var view: NSView?
        var monitor: Any?
        var focused = false
        var handle: ((Key) -> Bool)?
    }
}
#endif
