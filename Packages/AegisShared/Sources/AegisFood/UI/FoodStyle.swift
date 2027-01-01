import AegisDesign
import SwiftUI

// The food screens' controls, in the look of the rest of the app (the dark
// instrument panel: chamfered frames, small-caps monospaced labels). The
// app's own controls live in AegisKit and AegisTraining, which this module
// may not import, so the few it needs are drawn here from the shared palette.
//
// Colour here names things and never judges them: protein is green, carbs
// blue, fat amber and energy the accent, wherever they are drawn (see
// `FMacroTint`). A figure past its target reads exactly like one short of it.

public enum FoodStyle {
    /// A length that grows with the text, as every font here does.
    static func scaled(_ length: CGFloat) -> CGFloat { TextSize.scaled(length) }
    static func label(_ size: CGFloat = 10) -> Font { .system(size: scaled(size), weight: .medium, design: .monospaced) }
    static func body(_ size: CGFloat = 13) -> Font { .system(size: scaled(size), weight: .regular, design: .default) }
    static func mono(_ size: CGFloat = 12) -> Font { .system(size: scaled(size), weight: .regular, design: .monospaced) }
    static func display(_ size: CGFloat = 30) -> Font { .system(size: TextSize.figure(size), weight: .light, design: .rounded) }

    #if os(iOS)
    static let minTarget: CGFloat = 44
    #else
    static let minTarget: CGFloat = 28
    #endif
}

/// Words and figures the screens share.
enum FoodUI {
    /// Puts the keypad away: a number pad has no key of its own for it.
    @MainActor static func dismissKeyboard() {
        #if canImport(UIKit)
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        #elseif canImport(AppKit)
        NSApp.keyWindow?.makeFirstResponder(nil)
        #endif
    }

    static func kcal(_ n: Nutrients) -> String { "\(FoodFormat.whole(n.kcal)) kcal" }

    static func macros(_ n: Nutrients) -> String {
        "P \(FoodFormat.whole(n.protein))  C \(FoodFormat.whole(n.carbs))  F \(FoodFormat.whole(n.fat))"
    }

    static func line(_ n: Nutrients) -> String { "\(kcal(n))  \(macros(n))" }

    /// `line`, with each figure in its own colour.
    static func figures(_ n: Nutrients) -> Text {
        Text(kcal(n)).foregroundColor(FMacroTint.kcal) + Text("  ") + macroFigures(n)
    }

    /// "P 30  C 45  F 12", each in its own colour.
    static func macroFigures(_ n: Nutrients) -> Text {
        Text("P\u{00A0}\(FoodFormat.whole(n.protein))").foregroundColor(FMacroTint.protein)
            + Text("  C\u{00A0}\(FoodFormat.whole(n.carbs))").foregroundColor(FMacroTint.carbs)
            + Text("  F\u{00A0}\(FoodFormat.whole(n.fat))").foregroundColor(FMacroTint.fat)
    }

    /// An entry's figures in colour. A drink says its alcohol where food
    /// says its protein and fat.
    static func figures(_ entry: Entry) -> Text {
        guard entry.isDrink else { return figures(entry.nutrients) }
        return Text(kcal(entry.nutrients)).foregroundColor(FMacroTint.kcal)
            + Text("  alcohol \(FoodFormat.num(entry.nutrients.alcohol)) g").foregroundColor(FMacroTint.alcohol)
            + Text("  C \(FoodFormat.whole(entry.nutrients.carbs))").foregroundColor(FMacroTint.carbs)
    }

    /// The symbol for an entry in a list: what kind of thing it was.
    static func symbol(_ entry: Entry) -> String {
        if entry.isDrink { return "wineglass" }
        if entry.nutrients["caffeine"] ?? 0 > 0, entry.nutrients.kcal < 60 { return "cup.and.saucer" }
        switch entry.kind {
        case "meal": return "fork.knife"
        case "quick": return "bolt"
        default: return "leaf"
        }
    }

    static func unit(_ unit: String) -> String { unit == "ug" ? "µg" : unit }

    /// "1 standard drink", "1.5 standard drinks".
    static func standardDrinks(_ n: Double) -> String {
        let text = FoodFormat.num(n)
        return "\(text) standard \(text == "1" ? "drink" : "drinks")"
    }

    /// A day's alcohol: "14.6 g, 1 standard drink, 102 kcal".
    static func alcohol(_ day: Drinks.Day, stdDrinkG: Double) -> String {
        "\(FoodFormat.num(day.alcoholG)) g, \(standardDrinks(day.drinks(stdDrinkG: stdDrinkG))), \(FoodFormat.whole(day.alcoholKcal)) kcal"
    }

    /// What making room took off the targets, in fuel's words.
    static func took(_ room: DayRoom?) -> String? {
        guard let room else { return nil }
        var text = "It took \(FoodFormat.num(room.fromCarbsG)) g from the carbs target"
        if room.fromFatG > 0 { text += " and \(FoodFormat.num(room.fromFatG)) g from fat" }
        return text + "."
    }

    /// An entry's figures for a list. A drink says its alcohol where
    /// food says its protein and fat.
    static func line(_ entry: Entry) -> String {
        guard entry.isDrink else { return line(entry.nutrients) }
        return "\(kcal(entry.nutrients))  alcohol \(FoodFormat.num(entry.nutrients.alcohol)) g  C \(FoodFormat.whole(entry.nutrients.carbs))"
    }

    /// How much of a drink an entry was: millilitres when its food says
    /// how strong it is, else grams.
    static func pour(_ entry: Entry, in foods: [String: Food]) -> String? {
        guard let grams = entry.grams else { return nil }
        if let abv = entry.foodID.flatMap({ foods[$0]?.drink?.abv }) {
            return "\(FoodFormat.num(Alcohol.ml(grams: grams, abv: abv))) ml at \(FoodFormat.num(abv))%"
        }
        return "\(FoodFormat.num(grams)) g"
    }

    static func count(_ n: Int, _ one: String, _ many: String) -> String { "\(n) \(n == 1 ? one : many)" }

    /// A typed figure: a comma is taken as the decimal mark.
    static func parse(_ text: String) -> Double? {
        let t = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard let v = Double(t), v.isFinite, v >= 0 else { return nil }
        return v
    }

    /// At most two decimals, none when whole.
    static func plain(_ v: Double) -> String {
        let r = FoodMath.round2(v)
        return r == r.rounded() ? String(Int(r)) : String(r)
    }

    /// A change of weight with its sign.
    static func change(kg: Double, units: String) -> String {
        let text = FoodFormat.weight(kg: kg, units: units)
        return kg > 0 && !text.hasPrefix("0 ") ? "+" + text : text
    }

    private static let dayFormat: DateFormatter = {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("EEE MMM d")
        return f
    }()

    private static let clockFormat: DateFormatter = {
        let f = DateFormatter()
        f.timeStyle = .short
        f.dateStyle = .none
        return f
    }()

    /// "Mon, Dec 14" for a YYYY-MM-DD day.
    static func day(_ day: String) -> String { FoodTime.date(day: day).map(dayFormat.string(from:)) ?? day }

    static func clock(_ stamp: String) -> String { FoodTime.date(stamp: stamp).map(clockFormat.string(from:)) ?? "" }

    static func hour(_ stamp: String) -> Int {
        FoodTime.date(stamp: stamp).map { FoodTime.calendar().component(.hour, from: $0) } ?? 0
    }

    /// An earlier entry as something for the plate. It keeps its food or
    /// meal when this phone still has it, and is a plain line otherwise.
    static func plateItem(_ e: Entry, in s: FoodSnapshot) -> PlateItem {
        if e.kind == "food", let id = e.foodID, var food = s.foods[id], let grams = e.grams, grams > 0 {
            // The figures are the entry's own, as it was logged: a food
            // edited since does not change what is copied.
            food.per100g = e.nutrients.mapValues { $0 / grams * 100 }
            return PlateItem(.food(food, grams: grams))
        }
        if e.kind == "meal", let id = e.mealID, let meal = s.meals.first(where: { $0.id == id }), let items = e.items {
            return PlateItem(.meal(meal, servings: e.servings ?? 1, items: items))
        }
        return PlateItem(.quick(name: e.name, nutrients: e.nutrients))
    }
}

/// A rectangle with two opposite corners cut: the app's frame shape.
struct FChamfer: InsettableShape {
    var cut: CGFloat = 10
    var insetAmount: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let r = rect.insetBy(dx: insetAmount, dy: insetAmount)
        let c = min(cut, min(r.width, r.height) / 2)
        var path = Path()
        path.move(to: CGPoint(x: r.minX + c, y: r.minY))
        path.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        path.addLine(to: CGPoint(x: r.maxX, y: r.maxY - c))
        path.addLine(to: CGPoint(x: r.maxX - c, y: r.maxY))
        path.addLine(to: CGPoint(x: r.minX, y: r.maxY))
        path.addLine(to: CGPoint(x: r.minX, y: r.minY + c))
        path.closeSubpath()
        return path
    }

    func inset(by amount: CGFloat) -> FChamfer { FChamfer(cut: cut, insetAmount: insetAmount + amount) }
}

/// Small-caps instrument label.
struct FLabel: View {
    let text: String
    var color: Color = Palette.dim
    var size: CGFloat = 10

    init(_ text: String, color: Color = Palette.dim, size: CGFloat = 10) {
        self.text = text
        self.color = color
        self.size = size
    }

    var body: some View {
        Text(text.capitals).font(FoodStyle.label(size)).tracking(1.6).foregroundStyle(color)
            .lineLimit(TextSize.lines(for: text)).minimumScaleFactor(TextSize.shrink)
    }
}

/// A sentence of explanation under something.
struct FNote: View {
    let text: String
    var color: Color = Palette.dim
    init(_ text: String, color: Color = Palette.dim) {
        self.text = text
        self.color = color
    }

    var body: some View {
        Text(text).font(FoodStyle.body(12)).foregroundStyle(color).fixedSize(horizontal: false, vertical: true)
    }
}

/// The standard frame with its title bar.
struct FPanel<Content: View>: View {
    var title: String?
    var trailing: String?
    /// A small symbol before the title, in the panel's tint.
    var symbol: String?
    var tint: Color = Palette.accent
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if title != nil || trailing != nil {
                HStack(spacing: 8) {
                    Rectangle().fill(tint).frame(width: 3, height: 10)
                    if let symbol {
                        Image(systemName: symbol).font(.system(size: FoodStyle.scaled(11), weight: .semibold))
                            .foregroundStyle(tint).accessibilityHidden(true)
                    }
                    if let title { FLabel(title, color: tint.opacity(0.9)) }
                    Spacer(minLength: 8)
                    if let trailing { FLabel(trailing, color: Palette.faint, size: 9).multilineTextAlignment(TextSize.trailing) }
                }
            }
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(FChamfer(cut: 12).fill(Palette.deep.opacity(0.72)))
        .overlay(
            FChamfer(cut: 12).strokeBorder(
                LinearGradient(
                    colors: [tint.opacity(0.55), Palette.line, Palette.line, tint.opacity(0.35)],
                    startPoint: .topLeading, endPoint: .bottomTrailing),
                lineWidth: 1))
    }
}

struct FButtonStyle: ButtonStyle {
    var tint: Color = Palette.accent
    var prominent = false
    var cut: CGFloat = 7
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        configuration.label
            .foregroundStyle(prominent ? Palette.void : tint.opacity(enabled ? 1 : 0.35))
            .background(
                FChamfer(cut: cut).fill(prominent ? tint.opacity(enabled ? 1 : 0.3) : tint.opacity(pressed ? 0.5 : 0.06)))
            .overlay(FChamfer(cut: cut).strokeBorder(tint.opacity(enabled ? (pressed ? 1 : 0.5) : 0.2), lineWidth: 1))
            .scaleEffect(pressed ? 0.97 : 1)
            .animation(.easeOut(duration: pressed ? 0.07 : 0.3), value: pressed)
            .contentShape(Rectangle())
    }
}

struct FButton: View {
    let title: String
    var tint: Color = Palette.accent
    var prominent = false
    var wide = false
    let action: () -> Void

    init(_ title: String, tint: Color = Palette.accent, prominent: Bool = false, wide: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.tint = tint
        self.prominent = prominent
        self.wide = wide
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title.capitals)
                .font(FoodStyle.label(11)).tracking(1.6).lineLimit(TextSize.lines(for: title)).minimumScaleFactor(0.7)
                .padding(.horizontal, 12).padding(.vertical, 9)
                .frame(maxWidth: wide ? .infinity : nil, minHeight: FoodStyle.minTarget)
        }
        .buttonStyle(FButtonStyle(tint: tint, prominent: prominent))
        .accessibilityLabel(title)
    }
}

/// A square button with a symbol.
struct FIconButton: View {
    let symbol: String
    let label: String
    var tint: Color = Palette.dim
    var size: CGFloat = 36
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: FoodStyle.scaled(12), weight: .semibold)).frame(width: size, height: size)
        }
        .buttonStyle(FButtonStyle(tint: tint, cut: 6))
        .accessibilityLabel(label)
    }
}

/// One of a row of choices.
struct FChip: View {
    let text: String
    let selected: Bool
    /// A symbol over the words, for a row of tabs.
    var symbol: String?
    var tint: Color = Palette.accent
    let action: () -> Void

    init(text: String, selected: Bool, symbol: String? = nil, tint: Color = Palette.accent, action: @escaping () -> Void) {
        self.text = text
        self.selected = selected
        self.symbol = symbol
        self.tint = tint
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                if let symbol {
                    Image(systemName: symbol).font(.system(size: FoodStyle.scaled(14), weight: .medium)).accessibilityHidden(true)
                }
                Text(text).font(FoodStyle.label(symbol == nil ? 11 : 9)).lineLimit(1).minimumScaleFactor(0.6)
            }
            .padding(.horizontal, 4)
            .frame(maxWidth: .infinity, minHeight: FoodStyle.scaled(symbol == nil ? 36 : 46))
            .foregroundStyle(selected ? Palette.void : (symbol == nil ? Palette.dim : tint.opacity(0.85)))
            .background(FChamfer(cut: 5).fill(selected ? tint : tint.opacity(0.04)))
            .overlay(FChamfer(cut: 5).strokeBorder(selected ? tint : Palette.line, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(text)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

/// One-of-many, as adjoining cells.
struct FSegments<Value: Hashable>: View {
    let options: [(value: Value, label: String)]
    @Binding var selection: Value
    /// A symbol for each choice, when the row is one of tabs.
    var symbols: [Value: String] = [:]
    /// A tint for each choice; the accent where none is given.
    var tints: [Value: Color] = [:]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                FChip(
                    text: option.label.capitals, selected: option.value == selection, symbol: symbols[option.value],
                    tint: tints[option.value] ?? Palette.accent
                ) { selection = option.value }
            }
        }
    }
}

/// A two-state switch drawn as a sliding lit segment.
struct FSwitch: View {
    let title: String
    @Binding var isOn: Bool

    var body: some View {
        Button { isOn.toggle() } label: {
            HStack(spacing: 12) {
                Text(title).font(FoodStyle.body()).foregroundStyle(Palette.text).multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 12)
                ZStack(alignment: isOn ? .trailing : .leading) {
                    FChamfer(cut: 4)
                        .fill(isOn ? Palette.accent.opacity(0.16) : Palette.deep)
                        .overlay(FChamfer(cut: 4).strokeBorder(isOn ? Palette.accent.opacity(0.7) : Palette.line, lineWidth: 1))
                    FChamfer(cut: 3).fill(isOn ? Palette.accent : Palette.ghost).frame(width: FoodStyle.scaled(18), height: 12).padding(3)
                }
                .frame(width: FoodStyle.scaled(44), height: FoodStyle.scaled(18))
                .animation(.spring(response: 0.25, dampingFraction: 0.8), value: isOn)
            }
            .padding(.vertical, TextSize.rowPadding).frame(minHeight: FoodStyle.minTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(isOn ? "On" : "Off")
    }
}

enum FKeyboard {
    case text, decimal, digits
}

private extension View {
    func keyboard(_ kind: FKeyboard) -> some View {
        #if os(iOS)
        return keyboardType(kind == .decimal ? .decimalPad : kind == .digits ? .numberPad : .default)
            .autocorrectionDisabled()
        #else
        return self
        #endif
    }
}

/// Text entry in the app's frame.
struct FField: View {
    let label: String
    var placeholder: String = ""
    @Binding var text: String
    var keyboard: FKeyboard = .text
    /// The label's colour when the field names a macro.
    var labelTint: Color?
    var onSubmit: () -> Void = {}

    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !label.isEmpty { FLabel(label, color: labelTint ?? (focused ? Palette.accent : Palette.dim)) }
            TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(Palette.faint))
                .textFieldStyle(.plain)
                .font(FoodStyle.body(14))
                .foregroundStyle(Palette.text)
                .tint(Palette.accent)
                .focused($focused)
                .onSubmit(onSubmit)
                .keyboard(keyboard)
                .padding(10)
                .background(FChamfer(cut: 6).fill(Palette.void.opacity(0.6)))
                .overlay(FChamfer(cut: 6).strokeBorder(focused ? Palette.accent.opacity(0.85) : Palette.line, lineWidth: 1))
        }
    }
}

/// A figure to type, with its unit. What is typed is taken as soon as it
/// reads as a number; an empty field changes nothing.
struct FNumberField: View {
    var label = ""
    @Binding var value: Double
    var unit: String?

    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !label.isEmpty { FLabel(label, color: focused ? Palette.accent : Palette.dim) }
            HStack(spacing: 4) {
                TextField("", text: $text, prompt: Text("0").foregroundStyle(Palette.faint))
                    .textFieldStyle(.plain)
                    .font(FoodStyle.mono(13))
                    .foregroundStyle(Palette.text)
                    .tint(Palette.accent)
                    .multilineTextAlignment(.trailing)
                    .focused($focused)
                    .keyboard(.decimal)
                if let unit { Text(unit).font(FoodStyle.mono(10)).foregroundStyle(Palette.dim) }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 8)
            .background(FChamfer(cut: 5).fill(Palette.void.opacity(0.6)))
            .overlay(FChamfer(cut: 5).strokeBorder(focused ? Palette.accent.opacity(0.85) : Palette.line, lineWidth: 1))
        }
        .onAppear { text = FoodUI.plain(value) }
        .onChange(of: text) { _, new in
            if let v = FoodUI.parse(new), v != value { value = v }
        }
        .onChange(of: value) { _, new in
            // Also while it is being typed in, when the figure was changed
            // from somewhere else (a suggestion that halves it).
            if !focused || FoodUI.parse(text) != new { text = FoodUI.plain(new) }
        }
        .accessibilityLabel(label.isEmpty ? (unit ?? "Amount") : label)
    }
}

/// The inside of a row that opens or does something: a title, a detail
/// under it, a value and a chevron. Put it in a Button or a NavigationLink.
struct FRow: View {
    let title: String
    var detail: String?
    var value: String?
    var chevron = true
    /// A symbol in a small frame before the title.
    var symbol: String?
    var tint: Color = Palette.accent
    /// Coloured figures under the title (and under `detail`, if both).
    var figures: Text?
    var valueTint: Color = Palette.dim
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        HStack(spacing: 10) {
            if let symbol { FSymbol(symbol, tint: tint) }
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(FoodStyle.body(14)).foregroundStyle(Palette.text).lineLimit(TextSize.stacks ? 4 : 2).multilineTextAlignment(.leading)
                if let detail {
                    Text(detail).font(FoodStyle.mono(11)).foregroundStyle(Palette.dim).lineLimit(TextSize.stacks ? 4 : 2).multilineTextAlignment(.leading)
                }
                // Beside a long title it would leave neither room.
                if TextSize.stacks, let value { valueText(value) }
                if let figures {
                    figures.font(FoodStyle.mono(11)).lineLimit(TextSize.lines).minimumScaleFactor(0.75)
                }
            }
            Spacer(minLength: 8)
            if !TextSize.stacks, let value { valueText(value) }
            if chevron {
                Image(systemName: "chevron.right").font(.system(size: FoodStyle.scaled(11), weight: .semibold)).foregroundStyle(Palette.faint)
                    .accessibilityHidden(true)
            }
        }
        // Three lines need air above and below the rules.
        .padding(.vertical, figures == nil ? 0 : 5)
        .padding(.vertical, TextSize.rowPadding).frame(minHeight: FoodStyle.minTarget)
        .contentShape(Rectangle())
        .opacity(enabled ? 1 : 0.4)
    }

    private func valueText(_ value: String) -> some View {
        Text(value).font(FoodStyle.mono(12)).foregroundStyle(valueTint).lineLimit(TextSize.lines)
    }
}

/// A symbol in a small chamfered frame: what a row or a card is about.
struct FSymbol: View {
    let name: String
    var tint: Color = Palette.accent
    var size: CGFloat = 30

    init(_ name: String, tint: Color = Palette.accent, size: CGFloat = 30) {
        self.name = name
        self.tint = tint
        self.size = size
    }

    var body: some View {
        Image(systemName: name)
            .font(.system(size: FoodStyle.scaled(size * 0.43), weight: .medium))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(FChamfer(cut: 5).fill(tint.opacity(0.10)))
            .overlay(FChamfer(cut: 5).strokeBorder(tint.opacity(0.35), lineWidth: 1))
            .accessibilityHidden(true)
    }
}

/// A word in a small coloured frame: "YOURS", "ESTIMATE", "TRAINING DAY".
struct FBadge: View {
    let text: String
    var tint: Color = Palette.accent

    init(_ text: String, tint: Color = Palette.accent) {
        self.text = text
        self.tint = tint
    }

    var body: some View {
        Text(text.capitals).font(FoodStyle.label(8)).tracking(1.2).lineLimit(TextSize.lines)
            .foregroundStyle(tint)
            .padding(.horizontal, 6).padding(.vertical, 3)
            .background(FChamfer(cut: 3).fill(tint.opacity(0.10)))
            .overlay(FChamfer(cut: 3).strokeBorder(tint.opacity(0.45), lineWidth: 1))
    }
}

/// A figure under its label, in a colour of its own: one of a row of them.
struct FFigure: View {
    let label: String
    let value: String
    var unit: String?
    var tint: Color = Palette.text
    var size: CGFloat = 20

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            FLabel(label, size: 9)
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value).font(FoodStyle.display(size)).foregroundStyle(tint).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                    .layoutPriority(TextSize.stacks ? 1 : 0)
                if let unit { Text(unit).font(FoodStyle.mono(10)).foregroundStyle(Palette.dim).lineLimit(1).minimumScaleFactor(TextSize.stacks ? 0.4 : 1) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// A button as wide as its panel with a symbol and a dashed-free outline:
/// "New meal", "New food".
struct FAddLabel: View {
    let title: String
    var symbol = "plus"
    var tint: Color = Palette.accent

    init(_ title: String, symbol: String = "plus", tint: Color = Palette.accent) {
        self.title = title
        self.symbol = symbol
        self.tint = tint
    }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).font(.system(size: FoodStyle.scaled(11), weight: .semibold)).foregroundStyle(tint)
                .accessibilityHidden(true)
            FLabel(title, color: tint, size: 11)
        }
        .padding(.vertical, TextSize.rowPadding).frame(maxWidth: .infinity, minHeight: FoodStyle.minTarget)
        .background(FChamfer(cut: 7).fill(tint.opacity(0.05)))
        .overlay(FChamfer(cut: 7).strokeBorder(tint.opacity(0.5), lineWidth: 1))
        .contentShape(Rectangle())
    }
}

/// Asks before something is taken away: the words, then Cancel beside the
/// button that does it. Drawn in place, where the system would put an alert.
struct FConfirm: View {
    let question: String
    let action: String
    var tint: Color = Palette.crit
    let onCancel: () -> Void
    let onConfirm: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            FNote(question, color: Palette.text)
            HStack(spacing: 8) {
                FButton("Cancel", tint: Palette.dim, wide: true, action: onCancel)
                FButton(action, tint: tint, wide: true, action: onConfirm)
            }
        }
        .padding(10)
        .overlay(FChamfer(cut: 6).strokeBorder(tint.opacity(0.45), lineWidth: 1))
    }
}

/// A hairline between rows.
struct FRule: View {
    var body: some View { Rectangle().fill(Palette.line.opacity(0.6)).frame(height: 1) }
}

/// A thin bar, filled from the left. It stops at full; the words beside
/// it say how far past.
struct FBar: View {
    let fraction: Double
    var tint: Color = Palette.accent

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Rectangle().fill(Palette.line.opacity(0.7))
                Rectangle().fill(tint).frame(width: geometry.size.width * CGFloat(min(1, max(0, fraction))))
            }
        }
        .frame(height: 4)
        .accessibilityHidden(true)
    }
}

/// Rows with a hairline between them.
struct FRows<Data: RandomAccessCollection, Row: View>: View where Data.Element: Identifiable {
    let data: Data
    @ViewBuilder var row: (Data.Element) -> Row

    var body: some View {
        VStack(spacing: 0) {
            ForEach(Array(data.enumerated()), id: \.element.id) { index, element in
                if index > 0 { FRule() }
                row(element)
            }
        }
    }
}

/// A screen of the food log: its title, the last problem as a line that
/// can be put away, and the panels under it.
/// Closes the whole log sheet. Done on the first screen uses it: inside
/// the sheet's NavigationStack, `dismiss` on the Mac pops nothing and
/// leaves the sheet up, where on the iPhone it closes the sheet.
private struct FoodCloseKey: EnvironmentKey {
    static let defaultValue: (@MainActor () -> Void)? = nil
}

extension EnvironmentValues {
    var foodClose: (@MainActor () -> Void)? {
        get { self[FoodCloseKey.self] }
        set { self[FoodCloseKey.self] = newValue }
    }
}

struct FScreen<Content: View>: View {
    @ObservedObject var model: FoodModel
    let title: String
    /// The first screen of the sheet closes it; the others go back.
    var root = false
    /// In the bar's left corner on the first screen.
    var leading: AnyView? = nil
    /// Under the bar, above what scrolls.
    var pinned: AnyView? = nil
    @ViewBuilder var content: () -> Content
    @Environment(\.dismiss) private var dismiss
    @Environment(\.foodClose) private var close

    var body: some View {
        VStack(spacing: 0) {
            header
            if let pinned {
                pinned.padding(.horizontal, 14).padding(.vertical, 10)
                    .overlay(alignment: .bottom) { Rectangle().fill(Palette.line.opacity(0.6)).frame(height: 1) }
            }
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 12) {
                    if let problem = model.problem {
                        HStack(alignment: .top, spacing: 10) {
                            FNote(problem, color: Palette.text)
                            Spacer(minLength: 8)
                            FButton("Dismiss", tint: Palette.dim) { model.problem = nil }
                        }
                        .padding(10)
                        .overlay(FChamfer(cut: 6).strokeBorder(Palette.line, lineWidth: 1))
                    }
                    content()
                }
                .padding(.horizontal, 14)
                .padding(.top, 8)
                .padding(.bottom, 24)
            }
        }
        .swipeBackInStack(isEnabled: !root) { dismiss() }
        .background(Palette.void.ignoresSafeArea())
        #if os(iOS)
        // The app's own bar, not the system's: see `header`.
        .toolbar(.hidden, for: .navigationBar)
        .scrollDismissesKeyboard(.interactively)
        #endif
    }

    /// The bar at the top: back (or nothing on the first screen), what
    /// this is, and Done on the first screen.
    private var header: some View {
        HStack(spacing: 10) {
            if root {
                if let leading { leading } else { Color.clear.frame(width: FoodStyle.scaled(64), height: 1) }
            } else {
                Button { dismiss() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.left").font(.system(size: FoodStyle.scaled(12), weight: .semibold))
                        FLabel("Back", color: Palette.accent, size: 11)
                    }
                    .foregroundStyle(Palette.accent)
                    .frame(minWidth: FoodStyle.scaled(64), minHeight: FoodStyle.minTarget, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                // Escape goes back, as Done closes on the first screen.
                .keyboardShortcut(.cancelAction)
            }
            Spacer(minLength: 8)
            FLabel(title, color: Palette.text, size: 12).layoutPriority(1)
            Spacer(minLength: 8)
            if root {
                FButton("Done") { if let close { close() } else { dismiss() } }.frame(minWidth: FoodStyle.scaled(64), alignment: .trailing)
                    .keyboardShortcut(.cancelAction)
            } else {
                // In large text a long title needs this room.
                Color.clear.frame(width: TextSize.stacks ? 0 : FoodStyle.scaled(64), height: 1)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, 6)
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.line).frame(height: 1) }
    }
}

/// A time (and, when asked, its day) moved by its two buttons: the app's
/// own control where the system's date picker would be.
struct FTimeStepper: View {
    @Binding var date: Date
    /// Minutes one press moves it.
    var step = 5
    var showsDay = false
    var label = "Time"

    var body: some View {
        if showsDay, TextSize.stacks {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) { dayStep }
                HStack(spacing: 6) { timeStep }
            }
        } else {
            HStack(spacing: 6) {
                if showsDay {
                    dayStep
                    Spacer(minLength: 4)
                }
                timeStep
            }
        }
    }

    @ViewBuilder private var dayStep: some View {
        FIconButton(symbol: "chevron.left", label: "\(label), a day earlier", size: 32) { move(days: -1) }
        Text(date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
            .font(FoodStyle.mono(12)).foregroundStyle(Palette.text).frame(minWidth: FoodStyle.scaled(84))
        FIconButton(symbol: "chevron.right", label: "\(label), a day later", size: 32) { move(days: 1) }
    }

    @ViewBuilder private var timeStep: some View {
        FIconButton(symbol: "minus", label: "\(label), \(step) minutes earlier", size: 32) { move(minutes: -step) }
        Text(date.formatted(date: .omitted, time: .shortened))
            .font(FoodStyle.mono(13)).foregroundStyle(Palette.text).frame(minWidth: FoodStyle.scaled(72))
            .accessibilityLabel("\(label) \(date.formatted(date: .omitted, time: .shortened))")
        FIconButton(symbol: "plus", label: "\(label), \(step) minutes later", size: 32) { move(minutes: step) }
    }

    private func move(minutes: Int) {
        // To the nearest step first, so 6:52 goes to 6:50 or 6:55.
        let calendar = FoodTime.calendar()
        let minute = calendar.component(.minute, from: date)
        let off = minute % step
        let delta = off == 0 ? minutes : (minutes > 0 ? step - off : -off)
        date = calendar.date(byAdding: .minute, value: delta, to: date) ?? date
    }

    private func move(days: Int) {
        date = FoodTime.calendar().date(byAdding: .day, value: days, to: date) ?? date
    }
}
