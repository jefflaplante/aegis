import AegisDesign
import SwiftUI

// The food screens' controls, in the look of the rest of the app (the dark
// instrument panel: chamfered frames, small-caps monospaced labels). The
// app's own controls live in AegisKit and AegisTraining, which this module
// may not import, so the few it needs are drawn here from the shared palette.
//
// No control here uses the palette's ok, warn or crit: a food figure is
// never right or wrong, only how far.

public enum FoodStyle {
    /// Multiplier on every font size, set by the app from the user's
    /// text-size choice before the sheet is built.
    public static var textScale: CGFloat = 1

    static func scaled(_ length: CGFloat) -> CGFloat { length * textScale }
    static func label(_ size: CGFloat = 10) -> Font { .system(size: scaled(size), weight: .medium, design: .monospaced) }
    static func body(_ size: CGFloat = 13) -> Font { .system(size: scaled(size), weight: .regular, design: .default) }
    static func mono(_ size: CGFloat = 12) -> Font { .system(size: scaled(size), weight: .regular, design: .monospaced) }
    static func display(_ size: CGFloat = 30) -> Font { .system(size: scaled(size), weight: .light, design: .rounded) }

    #if os(iOS)
    static let minTarget: CGFloat = 44
    #else
    static let minTarget: CGFloat = 28
    #endif
}

/// Words and figures the screens share.
enum FoodUI {
    static func kcal(_ n: Nutrients) -> String { "\(FoodFormat.whole(n.kcal)) kcal" }

    static func macros(_ n: Nutrients) -> String {
        "P \(FoodFormat.whole(n.protein))  C \(FoodFormat.whole(n.carbs))  F \(FoodFormat.whole(n.fat))"
    }

    static func line(_ n: Nutrients) -> String { "\(kcal(n))  \(macros(n))" }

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
        Text(text.uppercased()).font(FoodStyle.label(size)).tracking(1.6).foregroundStyle(color).lineLimit(1)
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
    var tint: Color = Palette.accent
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if title != nil || trailing != nil {
                HStack(spacing: 8) {
                    Rectangle().fill(tint).frame(width: 3, height: 10)
                    if let title { FLabel(title, color: tint.opacity(0.9)) }
                    Spacer(minLength: 8)
                    if let trailing { FLabel(trailing, color: Palette.faint, size: 9) }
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
            Text(title.uppercased())
                .font(FoodStyle.label(11)).tracking(1.6).lineLimit(1).minimumScaleFactor(0.7)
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
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(text)
                .font(FoodStyle.label(11)).lineLimit(1).minimumScaleFactor(0.6)
                .padding(.horizontal, 4)
                .frame(maxWidth: .infinity, minHeight: 36)
                .foregroundStyle(selected ? Palette.void : Palette.dim)
                .background(FChamfer(cut: 5).fill(selected ? Palette.accent : Palette.accent.opacity(0.04)))
                .overlay(FChamfer(cut: 5).strokeBorder(selected ? Palette.accent : Palette.line, lineWidth: 1))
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

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                FChip(text: option.label.uppercased(), selected: option.value == selection) { selection = option.value }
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
                    FChamfer(cut: 3).fill(isOn ? Palette.accent : Palette.ghost).frame(width: 18, height: 12).padding(3)
                }
                .frame(width: 44, height: 18)
                .animation(.spring(response: 0.25, dampingFraction: 0.8), value: isOn)
            }
            .frame(minHeight: FoodStyle.minTarget)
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
    var onSubmit: () -> Void = {}

    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !label.isEmpty { FLabel(label, color: focused ? Palette.accent : Palette.dim) }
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
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(FoodStyle.body(14)).foregroundStyle(Palette.text).lineLimit(2).multilineTextAlignment(.leading)
                if let detail {
                    Text(detail).font(FoodStyle.mono(11)).foregroundStyle(Palette.dim).lineLimit(2).multilineTextAlignment(.leading)
                }
            }
            Spacer(minLength: 8)
            if let value { Text(value).font(FoodStyle.mono(12)).foregroundStyle(Palette.dim).lineLimit(1) }
            if chevron {
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.faint)
                    .accessibilityHidden(true)
            }
        }
        .frame(minHeight: FoodStyle.minTarget)
        .contentShape(Rectangle())
        .opacity(enabled ? 1 : 0.4)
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

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Rectangle().fill(Palette.line.opacity(0.7))
                Rectangle().fill(Palette.accent).frame(width: geometry.size.width * CGFloat(min(1, max(0, fraction))))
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
struct FScreen<Content: View>: View {
    @ObservedObject var model: FoodModel
    let title: String
    /// The first screen of the sheet closes it; the others go back.
    var root = false
    @ViewBuilder var content: () -> Content
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            header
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
                Color.clear.frame(width: 64, height: 1)
            } else {
                Button { dismiss() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.left").font(.system(size: FoodStyle.scaled(12), weight: .semibold))
                        FLabel("Back", color: Palette.accent, size: 11)
                    }
                    .foregroundStyle(Palette.accent)
                    .frame(minWidth: 64, minHeight: FoodStyle.minTarget, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Spacer(minLength: 8)
            FLabel(title, color: Palette.text, size: 12)
            Spacer(minLength: 8)
            if root {
                FButton("Done") { dismiss() }.frame(minWidth: 64, alignment: .trailing)
            } else {
                Color.clear.frame(width: 64, height: 1)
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
        HStack(spacing: 6) {
            if showsDay {
                FIconButton(symbol: "chevron.left", label: "\(label), a day earlier", size: 32) { move(days: -1) }
                Text(date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                    .font(FoodStyle.mono(12)).foregroundStyle(Palette.text).frame(minWidth: 84)
                FIconButton(symbol: "chevron.right", label: "\(label), a day later", size: 32) { move(days: 1) }
                Spacer(minLength: 4)
            }
            FIconButton(symbol: "minus", label: "\(label), \(step) minutes earlier", size: 32) { move(minutes: -step) }
            Text(date.formatted(date: .omitted, time: .shortened))
                .font(FoodStyle.mono(13)).foregroundStyle(Palette.text).frame(minWidth: 72)
                .accessibilityLabel("\(label) \(date.formatted(date: .omitted, time: .shortened))")
            FIconButton(symbol: "plus", label: "\(label), \(step) minutes later", size: 32) { move(minutes: step) }
        }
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
