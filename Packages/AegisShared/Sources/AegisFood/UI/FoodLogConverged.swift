import AegisCore
import AegisDesign
import SwiftUI

// The log sheet's one way onto the plate: where the day stands, one box
// to search, scan, say or write the whole plate in, the usual foods as
// tiles to tap, and the plate pinned under it all.

/// A state of the sheet to open in, for the demo and screenshots.
public enum FoodLogDemo: String, CaseIterable, Sendable {
    /// Tiles tapped: three things on the plate.
    case picked
    /// The plate with foods in eggs, tubs and cups.
    case units
    /// Typing a name: the matches, one already ticked.
    case typing
    /// A whole plate written as one line.
    case line
    /// The barcode scanner in place of the tiles.
    case scan
    /// Just logged: the note with Undo.
    case logged
    /// Scrolled down to what else the sheet reaches.
    case more
}

// MARK: Where the day stands

/// Energy left as a ring, and protein, carbs and fat as bars, each with
/// the plate drawn lighter after what is already logged.
struct FoodMacroHeader: View {
    @ObservedObject var model: FoodModel

    var body: some View {
        let day = model.targetDay
        let eaten = model.snapshot.totals(on: day).totals
        let plate = Plate.total(model.plate)
        let target = model.target(on: day)
        let room = day == model.today ? model.todayRoom : nil
        HStack(alignment: .center, spacing: 18) {
            ring(eaten: eaten.kcal, plate: plate.kcal, goal: target?.kcal)
            VStack(spacing: 9) {
                bar("Protein", eaten.protein, plate.protein, target?.proteinG, FMacroTint.protein)
                bar("Carbs", eaten.carbs, plate.carbs, room?.carbsG ?? target?.carbsG, FMacroTint.carbs)
                bar("Fat", eaten.fat, plate.fat, room?.fatG ?? target?.fatG, FMacroTint.fat)
            }
        }
        .padding(.top, 2)
    }

    private func ring(eaten: Double, plate: Double, goal: Double?) -> some View {
        let hasPlate = !model.plate.isEmpty
        let eatF = goal.map { $0 > 0 ? min(1, eaten / $0) : 0 } ?? 0
        let allF = goal.map { $0 > 0 ? min(1, (eaten + plate) / $0) : 0 } ?? 0
        let left = (goal ?? 0) - eaten - plate
        let figure = goal == nil ? eaten + plate : abs(left)
        let words = goal == nil ? (hasPlate ? "kcal after" : "kcal today") : left >= 0 ? (hasPlate ? "left after" : "kcal left") : (hasPlate ? "past after" : "kcal past")
        return ZStack {
            Circle().stroke(Palette.line.opacity(0.9), lineWidth: 7)
            Circle().trim(from: 0, to: eatF).stroke(FMacroTint.kcal, style: StrokeStyle(lineWidth: 7)).rotationEffect(.degrees(-90))
            Circle().trim(from: eatF, to: allF).stroke(FMacroTint.kcal.opacity(0.38), style: StrokeStyle(lineWidth: 7))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 2) {
                Text(FoodFormat.whole(figure)).font(FoodStyle.display(26)).foregroundStyle(Palette.text).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.6)
                FLabel(words.capitals, color: Palette.dim, size: 8)
            }
            .padding(.horizontal, 10)
        }
        // The bars beside it need the width more.
        .frame(width: 104 * min(TextSize.scale, 1.25), height: 104 * min(TextSize.scale, 1.25))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Energy")
        .accessibilityValue(
            goal.map { g in "\(FoodFormat.whole(eaten + plate)) of \(FoodFormat.whole(g)) kilocalories\(hasPlate ? " with the plate" : ""), \(Against.words(eaten + plate, g, unit: "kilocalories"))" }
                ?? "\(FoodFormat.whole(eaten + plate)) kilocalories")
    }

    private func bar(_ label: String, _ eaten: Double, _ plate: Double, _ goal: Double?, _ tint: Color) -> some View {
        let have = eaten + plate
        return VStack(spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(label.capitals).font(FoodStyle.label(12)).foregroundStyle(tint)
                Spacer(minLength: 6)
                Text(goal.map { "\(FoodFormat.whole(have)) of \(FoodFormat.whole($0)) g" } ?? "\(FoodFormat.whole(have)) g")
                    .font(FoodStyle.mono(12)).foregroundStyle(Palette.dim).lineLimit(1).minimumScaleFactor(0.7)
            }
            GeometryReader { geometry in
                let w = geometry.size.width
                let g = max(goal ?? 0, 1)
                let a = goal == nil ? 0 : min(1, eaten / g)
                let b = goal == nil ? 0 : min(1, have / g)
                ZStack(alignment: .leading) {
                    Rectangle().fill(Palette.line.opacity(0.9))
                    Rectangle().fill(tint).frame(width: w * a)
                    Rectangle().fill(tint.opacity(0.38)).frame(width: max(0, w * (b - a))).offset(x: w * a)
                }
            }
            .frame(height: 6)
        }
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

// MARK: Tiles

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

/// Recent, Meals and Starred, and a grid of tiles under them. A tap puts
/// one on the plate at its usual amount; a second tap takes it off.
struct FoodTiles: View {
    @ObservedObject var model: FoodModel
    @Binding var set: FoodPickSet

    var body: some View {
        let hour = model.hourNow
        let picks: [FoodPick] = switch set {
        case .recent: FoodPicks.recent(in: model.snapshot, hour: hour)
        case .meals: FoodPicks.meals(in: model.snapshot, hour: hour)
        case .starred: FoodPicks.starred(model.starred, in: model.snapshot, hour: hour)
        }
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                ForEach(FoodPickSet.allCases, id: \.self) { s in
                    Button { set = s } label: {
                        Text(s.label).font(FoodStyle.body(13).weight(.medium)).lineLimit(1).fixedSize()
                            .foregroundStyle(s == set ? Palette.void : Palette.text)
                            .padding(.horizontal, 12).frame(height: FoodStyle.scaled(34))
                            .background(s == set ? Palette.accent : Color.clear)
                            .overlay(Rectangle().strokeBorder(s == set ? Palette.accent : Palette.line, lineWidth: 1))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(s == set ? .isSelected : [])
                }
                Spacer(minLength: 6)
                if !TextSize.stacks { FLabel("Tap several", color: Palette.faint, size: 9) }
            }
            if picks.isEmpty {
                FNote(
                    set == .starred
                        ? "Nothing starred yet. Press and hold a tile or a found food to star it."
                        : set == .meals ? "No meals yet. Put foods on the plate and save it as a meal." : "Nothing logged lately. Search or scan to begin.",
                    color: Palette.faint)
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                ForEach(picks) { pick in FoodTile(model: model, pick: pick) }
            }
        }
    }
}

/// A food or meal's tile.
struct FoodTile: View {
    @ObservedObject var model: FoodModel
    let pick: FoodPick
    @State private var hovered = false

    var body: some View {
        let on = model.onPlate(pick.id)
        let n = pick.nutrients
        Button { model.toggle(pick) } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .top) {
                    Image(systemName: FoodPickLook.symbol(pick)).font(.system(size: FoodStyle.scaled(15))).foregroundStyle(FoodPickLook.tint(pick))
                    if model.isStarred(pick.id) {
                        Image(systemName: "star.fill").font(.system(size: FoodStyle.scaled(9))).foregroundStyle(Palette.warn)
                    }
                    Spacer(minLength: 4)
                    FoodTick(on: on, size: 26)
                }
                Text(pick.name).font(FoodStyle.body(14).weight(.medium)).foregroundStyle(Palette.text).lineLimit(2)
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Text(pick.amount).font(FoodStyle.mono(11)).foregroundStyle(Palette.dim).lineLimit(TextSize.lines)
                (Text(FoodFormat.whole(n.kcal)).foregroundColor(FMacroTint.kcal) + Text(" kcal · ").foregroundColor(Palette.faint)
                    + Text("\(FoodFormat.whole(n.protein)) g").foregroundColor(FMacroTint.protein) + Text(" P").foregroundColor(Palette.faint))
                    .font(FoodStyle.mono(11)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: FoodStyle.scaled(104), alignment: .topLeading)
            .background(FChamfer(cut: 8).fill(on ? Palette.accent.opacity(0.08) : hovered ? Palette.accent.opacity(0.04) : Palette.deep))
            .overlay(FChamfer(cut: 8).strokeBorder(on ? Palette.accent : hovered ? Palette.accent.opacity(0.5) : Palette.line, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .contextMenu { FoodPickMenu(model: model, id: pick.id, isMeal: pick.isMeal) }
        .accessibilityLabel("\(pick.name), \(pick.amount), \(FoodFormat.whole(n.kcal)) kilocalories")
        .accessibilityValue(on ? "On the plate. Tap to take it off." : "Tap to put it on the plate.")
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
    var quick: (String) -> Void
    @State private var hovered: String?

    var body: some View {
        let asked = query.trimmingCharacters(in: .whitespaces)
        VStack(alignment: .leading, spacing: 8) {
            if !model.hits.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(model.hits.enumerated()), id: \.element.id) { index, hit in
                        if index > 0 { FRule() }
                        row(hit)
                            .background {
                                if highlight == index || hovered == hit.id {
                                    Palette.accent.opacity(highlight == index ? 0.14 : 0.07).padding(.horizontal, -12)
                                }
                            }
                            .onHover { hovered = $0 ? hit.id : (hovered == hit.id ? nil : hovered) }
                    }
                }
                .padding(.horizontal, 12)
                .background(FChamfer(cut: 10).fill(Palette.deep))
                .overlay(FChamfer(cut: 10).strokeBorder(Palette.line, lineWidth: 1))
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
            } else {
                FNote("Tip: write the whole plate, with commas: “2 eggs, toast, latte”.", color: Palette.faint)
            }
        }
    }

    private func pick(_ hit: Hit) -> FoodPick? {
        if let p = FoodPicks.pick(hit.food?.id ?? hit.id, in: model.snapshot, hour: model.hourNow) { return p }
        if let food = hit.food { return FoodPicks.pick(food: food, usage: nil) }
        if let meal = hit.meal { return FoodPicks.pick(meal: meal, usage: nil, foods: model.snapshot.foods) }
        return nil
    }

    private func row(_ hit: Hit) -> some View {
        let p = pick(hit)
        let on = model.onPlate(hit.id) || hit.food.map { model.onPlate($0.id) } == true
        let n = p?.nutrients ?? hit.nutrients ?? [:]
        let tag: String = switch hit.kind {
        case "meal": "your meal"
        case "ref": hit.food?.brand.flatMap { $0.isEmpty ? nil : $0 } ?? "reference"
        default: (hit.uses ?? 0) > 0 ? "yours, \(hit.uses ?? 0)×" : "yours"
        }
        return Button { model.toggle(hit) } label: {
            HStack(spacing: 10) {
                Image(systemName: p.map(FoodPickLook.symbol) ?? (hit.kind == "ref" ? "books.vertical" : "leaf"))
                    .font(.system(size: FoodStyle.scaled(15))).foregroundStyle(p.map(FoodPickLook.tint) ?? Palette.dim).frame(width: FoodStyle.scaled(20))
                VStack(alignment: .leading, spacing: 2) {
                    highlighted(hit.name).font(FoodStyle.body(15)).lineLimit(2)
                    Text([p?.amount, tag].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(FoodStyle.body(12)).foregroundStyle(Palette.dim).lineLimit(TextSize.lines)
                    if let conflicts = hit.conflicts, !conflicts.isEmpty {
                        Text("Contains " + conflicts.joined(separator: ", ")).font(FoodStyle.body(12)).foregroundStyle(Palette.warn)
                    }
                }
                Spacer(minLength: 6)
                VStack(alignment: .trailing, spacing: 1) {
                    Text(FoodFormat.whole(n.kcal)).font(FoodStyle.mono(13).weight(.medium)).foregroundStyle(FMacroTint.kcal)
                    Text("\(FoodFormat.whole(n.protein)) g P").font(FoodStyle.mono(11)).foregroundStyle(FMacroTint.protein)
                }
                FoodTick(on: on, size: 34)
            }
            .padding(.vertical, 8)
            .frame(minHeight: FoodStyle.scaled(56))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            if hit.kind != "ref" { FoodPickMenu(model: model, id: hit.id, isMeal: hit.kind == "meal") }
        }
        .accessibilityValue(on ? "On the plate. Tap to take it off." : "Tap to put it on the plate.")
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

/// The camera where the tiles were, while the barcode button is on. A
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

/// What the log sheet reaches besides the plate.
struct FoodMoreList: View {
    @ObservedObject var model: FoodModel

    var body: some View {
        let foods = model.snapshot.foods.values.filter { !($0.archived ?? false) }.count
        FPanel(title: "More", symbol: "square.grid.2x2") {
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

    var body: some View {
        let text = query.trimmingCharacters(in: .whitespaces)
        let isLine = !scanning && LineReader.isLine(text)
        let parts = isLine ? LineReader.read(text, in: model.snapshot, hour: model.hourNow) : []
        FScreen(model: model, title: model.amending ? "Amend \(FoodUI.day(model.targetDay))" : "Log food", root: true) {
            if model.amending { FoodAmendingBanner(model: model) { path = [.day(model.targetDay)] } }
            FoodMacroHeader(model: model)
            // The day's alcohol, and the room made for it in carbs and fat,
            // as the Today card had it (the vitamin floor is in Today's entries).
            if !model.amending, model.todayDrinks.alcoholG > 0 {
                FoodAlcoholLine(alcohol: model.todayDrinks, stdDrinkG: model.snapshot.settings.standardDrinkG, room: model.todayRoom)
            }
            if !model.amending { FoodWaterRow(model: model) }
            FoodSearchBox(
                text: $query, scanning: $scanning, focus: focus, listening: model.dictation == nil ? nil : listening, onMic: mic,
                onSubmit: { submit(isLine: isLine, parts: parts) },
                onMove: move, onDeleteEmpty: removeLast)
            if scanning {
                FoodScanArea(model: model)
            } else if text.isEmpty {
                FoodTiles(model: model, set: $set)
                if let checkin = model.snapshot.checkin { FoodCheckinCard(model: model, checkin: checkin) }
                if !model.dueNow.isEmpty {
                    FPanel(title: "Supplements", trailing: "due now", symbol: "pills", tint: Palette.violet) {
                        FoodDueLines(model: model, lines: model.dueNow)
                    }
                }
                FoodMoreList(model: model)
            } else if isLine, parts.contains(where: { !$0.words.isEmpty }) {
                FoodLineCard(model: model, parts: parts, search: { query = $0 }, add: { addLine(parts) })
            } else {
                FoodFound(model: model, query: text, highlight: highlight) { name in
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
        }
        .onAppear { shown = true }
        .onDisappear {
            // Left while it listens: the microphone goes off.
            shown = false
            if listening { mic() }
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
            model.toggle(model.hits[highlight])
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
import AppKit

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
