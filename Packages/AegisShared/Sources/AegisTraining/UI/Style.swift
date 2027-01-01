import AegisDesign
import SwiftUI

// The pane's own controls, in the look of the rest of the app (the dark
// instrument panel: chamfered frames, small-caps monospaced labels, colour
// for meaning). The app's controls live in AegisKit, which this module may
// not import, so the few it needs are drawn here from the shared palette.

public enum TrainingStyle {
    /// A length that grows with the text, as every font here does.
    static func scaled(_ length: CGFloat) -> CGFloat { TextSize.scaled(length) }

    static func label(_ size: CGFloat = 10) -> Font {
        .system(size: scaled(size), weight: .medium, design: .monospaced)
    }

    static func body(_ size: CGFloat = 13) -> Font {
        .system(size: scaled(size), weight: .regular, design: .default)
    }

    static func mono(_ size: CGFloat = 12) -> Font {
        .system(size: scaled(size), weight: .regular, design: .monospaced)
    }

    static func display(_ size: CGFloat = 30) -> Font {
        .system(size: TextSize.figure(size), weight: .light, design: .rounded)
    }

    static func heading(_ size: CGFloat = 18) -> Font {
        .system(size: scaled(size), weight: .semibold, design: .default)
    }

    /// A symbol beside text of `size`: it grows with the text.
    static func icon(_ size: CGFloat = 11, weight: Font.Weight = .semibold) -> Font {
        .system(size: scaled(size), weight: weight)
    }

    /// Smallest comfortable control height on a touch screen.
    #if os(iOS)
    static let minTarget: CGFloat = 44
    #else
    static let minTarget: CGFloat = 28
    #endif
}

/// What each colour of the pane means. A figure, a chip or a mark takes
/// its colour from here and nowhere else, so a colour says one thing on
/// every screen. Each also has a symbol (`TrainingIcon`): nothing is told
/// by colour alone.
enum TrainingTint {
    /// Load: weights, volume, the set in hand. Also what can be pressed.
    static let load = Palette.accent
    /// Done, saved, sent.
    static let done = Palette.ok
    /// A personal record, and the estimated maximum it is read from.
    static let record = Palette.warn
    /// Heart rate.
    static let heart = Palette.crit
    /// Rest, and supersets (which share one).
    static let rest = Palette.info
    /// Effort (RPE).
    static let effort = Palette.pink
    /// A trainer's client: their data, never the owner's.
    static let client = Palette.info
    /// The assistant's hand: a change it or the server made to the programme.
    static let assistant = Palette.violet
    /// A prefill raised over last time's (every rep was got). Always with
    /// an up arrow.
    static let raised = Palette.violet
    /// The owner's own: an exercise of theirs, a revision they wrote. The
    /// colour of load, which is theirs too.
    static let yours = Palette.accent
    /// Warm-ups and whatever else does not count toward the figures.
    static let warmup = Palette.dim
    /// Needs a look: refused, crossed, not saved. Always with a triangle,
    /// which is what tells it from a record.
    static let caution = Palette.warn
    /// A muscle not ready yet. Always with an hourglass.
    static let recovering = Palette.warn
    /// Removes something. A control's colour, never a figure's.
    static let danger = Palette.crit

    static func set(_ kind: SetKind) -> Color { kind == .warmup ? warmup : load }

    /// Who wrote a routine last.
    static func writer(_ by: UpdatedBy) -> Color { by == .device ? yours : assistant }
}

/// The symbol that goes with each meaning, and with each screen.
enum TrainingIcon {
    static let load = "scalemass.fill"
    static let volume = "chart.bar.fill"
    static let done = "checkmark"
    static let record = "trophy.fill"
    static let heart = "heart.fill"
    static let rest = "timer"
    static let effort = "bolt.fill"
    static let assistant = "sparkles"
    static let warmup = "flame"
    static let caution = "exclamationmark.triangle.fill"
    static let danger = "trash"
    static let superset = "link"
    static let time = "clock"
    static let sets = "square.stack.3d.up.fill"
    static let session = "figure.strengthtraining.traditional"
    static let exercise = "dumbbell.fill"
    /// How an exercise is done and what it works.
    static let body = "figure.stand"
    static let history = "calendar"
    static let programme = "list.bullet.rectangle"
    static let rotation = "arrow.triangle.2.circlepath"
    /// A routine fixed to a weekday.
    static let pin = "pin.fill"
    static let note = "note.text"
    static let share = "square.and.arrow.up"
    static let saved = "externaldrive.fill"
    static let recovery = "hourglass"
    static let revision = "clock.arrow.circlepath"
    static let yours = "person.fill"
    /// A trainer, and the people they train.
    static let trainer = "person.2.fill"
    static let standard = "books.vertical.fill"

    static func equipment(_ equipment: Equipment) -> String {
        switch equipment {
        case .barbell, .dumbbell: return "dumbbell.fill"
        case .machine: return "gearshape.fill"
        case .cable: return "cable.connector"
        case .bodyweight: return "figure.strengthtraining.functional"
        case .other: return "circle.grid.2x2.fill"
        }
    }

    static func writer(_ by: UpdatedBy) -> String {
        switch by {
        case .device: return "iphone"
        case .agent: return assistant
        case .cli: return "terminal.fill"
        }
    }
}

/// A rectangle with two opposite corners cut: the app's frame shape.
struct Chamfer: InsettableShape {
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

    func inset(by amount: CGFloat) -> Chamfer {
        Chamfer(cut: cut, insetAmount: insetAmount + amount)
    }
}

/// Small-caps instrument label.
struct TLabel: View {
    let text: String
    var color: Color = Palette.dim
    var size: CGFloat = 10

    init(_ text: String, color: Color = Palette.dim, size: CGFloat = 10) {
        self.text = text
        self.color = color
        self.size = size
    }

    var body: some View {
        Text(text.uppercased())
            .font(TrainingStyle.label(size))
            .tracking(1.6)
            .foregroundStyle(color)
            .lineLimit(TextSize.lines(for: text))
            .minimumScaleFactor(TextSize.shrink)
    }
}

/// The standard frame with its title bar.
struct TPanel<Content: View>: View {
    var title: String?
    /// A symbol before the title, in the panel's colour.
    var icon: String?
    var trailing: String?
    var tint: Color = Palette.accent
    var padding: CGFloat = 14
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if title != nil || trailing != nil {
                HStack(spacing: 8) {
                    Rectangle().fill(tint).frame(width: 3, height: 10)
                    if let icon {
                        Image(systemName: icon).font(TrainingStyle.icon(10)).foregroundStyle(tint)
                            .accessibilityHidden(true)
                    }
                    if let title { TLabel(title, color: tint.opacity(0.9)).accessibilityAddTraits(.isHeader) }
                    Spacer(minLength: 8)
                    if let trailing { TLabel(trailing, color: Palette.faint, size: 9).multilineTextAlignment(TextSize.trailing) }
                }
            }
            content()
        }
        .padding(padding)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Chamfer(cut: 12).fill(Palette.deep.opacity(0.72)))
        .overlay(
            LinearGradient(
                colors: [tint.opacity(0.55), Palette.line, Palette.line, tint.opacity(0.35)],
                startPoint: .topLeading, endPoint: .bottomTrailing)
                .clipShape(ChamferEdge(cut: 12))
                .allowsHitTesting(false))
    }
}

/// The line along a chamfer's inside, as an area. A gradient cut to it is
/// drawn by the GPU; stroked with a gradient, the line is painted into a
/// picture of the whole panel by the CPU each time the panel's size changes.
struct ChamferEdge: Shape {
    var cut: CGFloat = 10
    var width: CGFloat = 1

    func path(in rect: CGRect) -> Path {
        Chamfer(cut: cut, insetAmount: width / 2).path(in: rect).strokedPath(StrokeStyle(lineWidth: width))
    }
}

/// A part of a screen that is made again only when what it shows is
/// another: a tap that changes one figure leaves the rest of the screen
/// alone. Everything `content` shows must come from `value` (or from the
/// environment); what it does when tapped may ask `owner`.
struct TPart<Value: Equatable & Sendable, Content: View>: View, Equatable {
    let value: Value
    let owner: ObjectIdentifier
    let content: (Value) -> Content

    init(_ value: Value, of owner: AnyObject, @ViewBuilder content: @escaping (Value) -> Content) {
        self.value = value
        self.owner = ObjectIdentifier(owner)
        self.content = content
    }

    nonisolated static func == (a: Self, b: Self) -> Bool { a.owner == b.owner && a.value == b.value }

    var body: some View { content(value) }
}

/// How a pressed control lights: filled with its own colour.
struct TButtonStyle: ButtonStyle {
    var tint: Color = Palette.accent
    var prominent = false
    var cut: CGFloat = 7
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        configuration.label
            .foregroundStyle(prominent ? Palette.void : tint.opacity(enabled ? 1 : 0.35))
            .background(
                Chamfer(cut: cut)
                    .fill(prominent ? tint.opacity(enabled ? 1 : 0.3) : tint.opacity(pressed ? 0.5 : 0.06))
                    .brightness(pressed && prominent ? 0.18 : 0))
            .overlay(Chamfer(cut: cut).strokeBorder(tint.opacity(enabled ? (pressed ? 1 : 0.5) : 0.2), lineWidth: pressed ? 1.5 : 1))
            .shadow(color: tint.opacity(pressed ? 0.8 : 0), radius: pressed ? 14 : 0)
            .scaleEffect(pressed ? 0.97 : 1)
            .animation(.easeOut(duration: pressed ? 0.07 : 0.4), value: pressed)
            .contentShape(Rectangle())
    }
}

/// A labelled button, like the app's.
struct TButton: View {
    let title: String
    var tint: Color = Palette.accent
    var prominent = false
    /// Takes the full width.
    var wide = false
    /// The one big button of a screen.
    var big = false
    /// A symbol before the title.
    var icon: String?
    let action: () -> Void

    init(
        _ title: String, tint: Color = Palette.accent, prominent: Bool = false, wide: Bool = false, big: Bool = false,
        icon: String? = nil, action: @escaping () -> Void
    ) {
        self.title = title
        self.tint = tint
        self.prominent = prominent
        self.wide = wide
        self.big = big
        self.icon = icon
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let icon {
                    Image(systemName: icon).font(TrainingStyle.icon(big ? 14 : 10)).accessibilityHidden(true)
                }
                Text(title.uppercased())
                    .font(TrainingStyle.label(big ? 15 : 11))
                    .tracking(1.8)
                    .lineLimit(TextSize.lines(for: title))
                    .minimumScaleFactor(TextSize.stacks ? 0.6 : 0.7)
            }
                .padding(.horizontal, big ? 20 : 14)
                .padding(.vertical, big ? 16 : 9)
                .frame(maxWidth: wide || big ? .infinity : nil, minHeight: big ? 58 : TrainingStyle.minTarget)
        }
        .buttonStyle(TButtonStyle(tint: tint, prominent: prominent, cut: big ? 10 : 7))
        .accessibilityLabel(title)
    }
}

/// A square button with a symbol: the steppers' ends, the arrows.
struct TIconButton: View {
    let symbol: String
    let label: String
    var tint: Color = Palette.accent
    var size: CGFloat = 44
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: TrainingStyle.scaled(size > 40 ? 16 : 12), weight: .semibold))
                .frame(width: max(size, TrainingStyle.minTarget), height: max(size, TrainingStyle.minTarget))
        }
        .buttonStyle(TButtonStyle(tint: tint, cut: 6))
        .accessibilityLabel(label)
    }
}

/// A figure between a minus and a plus.
struct TStepper: View {
    let label: String
    let value: String
    var unit: String?
    var size: CGFloat = 44
    let onMinus: () -> Void
    let onPlus: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !label.isEmpty { TLabel(label) }
            HStack(spacing: 6) {
                TIconButton(symbol: "minus", label: "Less \(label)", size: size, action: onMinus)
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(value)
                        .font(TrainingStyle.display(size > 40 ? 28 : 18))
                        .foregroundStyle(Palette.text)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    if let unit {
                        Text(unit).font(TrainingStyle.mono(11)).foregroundStyle(Palette.dim)
                    }
                }
                .frame(maxWidth: .infinity)
                TIconButton(symbol: "plus", label: "More \(label)", size: size, action: onPlus)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
        .accessibilityValue(unit.map { "\(value) \($0)" } ?? value)
    }
}

/// One of a row of choices (the RPE chips, a set kind).
struct TChip: View {
    let text: String
    let selected: Bool
    var tint: Color = Palette.accent
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(text)
                .font(TrainingStyle.label(11))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 4)
                .frame(maxWidth: .infinity, minHeight: TrainingStyle.scaled(36))
                .foregroundStyle(selected ? Palette.void : Palette.dim)
                .background(Chamfer(cut: 5).fill(selected ? tint : tint.opacity(0.04)))
                .overlay(Chamfer(cut: 5).strokeBorder(selected ? tint : Palette.line, lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(text)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

/// One-of-many, as adjoining cells.
struct TSegments<Value: Hashable>: View {
    let options: [(value: Value, label: String)]
    @Binding var selection: Value

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                TChip(text: option.label.uppercased(), selected: option.value == selection) { selection = option.value }
            }
        }
    }
}

/// A two-state switch drawn as a sliding lit segment.
struct TSwitch: View {
    let title: String
    @Binding var isOn: Bool

    var body: some View {
        Button { isOn.toggle() } label: {
            HStack(spacing: 12) {
                Text(title).font(TrainingStyle.body()).foregroundStyle(Palette.text)
                Spacer(minLength: 12)
                ZStack(alignment: isOn ? .trailing : .leading) {
                    Chamfer(cut: 4)
                        .fill(isOn ? Palette.accent.opacity(0.16) : Palette.deep)
                        .overlay(Chamfer(cut: 4).strokeBorder(isOn ? Palette.accent.opacity(0.7) : Palette.line, lineWidth: 1))
                    Chamfer(cut: 3)
                        .fill(isOn ? Palette.accent : Palette.ghost)
                        .frame(width: TrainingStyle.scaled(18), height: 12)
                        .padding(3)
                }
                .frame(width: TrainingStyle.scaled(44), height: TrainingStyle.scaled(18))
                .animation(.spring(response: 0.25, dampingFraction: 0.8), value: isOn)
            }
            .padding(.vertical, TextSize.rowPadding).frame(minHeight: TrainingStyle.minTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(isOn ? "On" : "Off")
    }
}

/// Text entry in the app's frame.
struct TField: View {
    let label: String
    var placeholder: String = ""
    @Binding var text: String
    /// Grows to several lines.
    var multiline = false
    var onSubmit: () -> Void = {}

    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !label.isEmpty { TLabel(label, color: focused ? Palette.accent : Palette.dim) }
            ZStack(alignment: .topLeading) {
                if text.isEmpty {
                    Text(placeholder).font(TrainingStyle.body(14)).foregroundStyle(Palette.faint).allowsHitTesting(false)
                }
                Group {
                    if multiline {
                        TextField("", text: $text, axis: .vertical).lineLimit(2...6)
                    } else {
                        TextField("", text: $text)
                    }
                }
                .textFieldStyle(.plain)
                .font(TrainingStyle.body(14))
                .foregroundStyle(Palette.text)
                .tint(Palette.accent)
                .focused($focused)
                .onSubmit(onSubmit)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 10)
            .background(Chamfer(cut: 6).fill(Palette.void.opacity(0.6)))
            .overlay(Chamfer(cut: 6).strokeBorder(focused ? Palette.accent.opacity(0.85) : Palette.line, lineWidth: 1))
        }
    }
}

/// A row that opens something: a title, a detail under it, a value and a
/// chevron at the end.
struct TRow: View {
    let title: String
    var detail: String?
    var value: String?
    var tint: Color = Palette.text
    /// A symbol in a small frame before the title.
    var icon: String?
    var iconTint: Color = Palette.accent
    /// An exercise's muscles in its place, or its equipment's symbol.
    var exercise: Exercise?
    /// A small chip after the title ("Yours").
    var badge: String?
    var badgeTint: Color = Palette.accent
    var badgeIcon: String?
    var valueTint: Color = Palette.dim
    var chevron = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                if let exercise {
                    ExerciseTile(exercise: exercise, tint: iconTint)
                } else if let icon {
                    TIconTile(symbol: icon, tint: iconTint)
                }
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(title).font(TrainingStyle.body(14)).foregroundStyle(tint).lineLimit(TextSize.lines)
                        if let badge { TBadge(badge, tint: badgeTint, icon: badgeIcon) }
                    }
                    if let detail {
                        Text(detail).font(TrainingStyle.mono(11)).foregroundStyle(Palette.dim).lineLimit(TextSize.lines)
                    }
                }
                Spacer(minLength: 8)
                if let value {
                    Text(value).font(TrainingStyle.mono(12)).foregroundStyle(valueTint).lineLimit(TextSize.lines)
                }
                if chevron {
                    Image(systemName: "chevron.right")
                        .font(.system(size: TrainingStyle.scaled(11), weight: .semibold))
                        .foregroundStyle(Palette.faint)
                        .accessibilityHidden(true)
                }
            }
            .padding(.vertical, TextSize.rowPadding).frame(minHeight: TrainingStyle.minTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// A hairline between rows.
struct TRule: View {
    var body: some View {
        Rectangle().fill(Palette.line.opacity(0.6)).frame(height: 1)
    }
}

/// A figure with its label above: the header metrics.
struct TMetric<Value: View>: View {
    let label: String
    var color: Color = Palette.text
    /// A symbol before the label, in the figure's colour.
    var icon: String?
    @ViewBuilder var value: () -> Value

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                if let icon {
                    Image(systemName: icon).font(TrainingStyle.icon(9)).foregroundStyle(color == Palette.text ? Palette.dim : color)
                        .accessibilityHidden(true)
                }
                TLabel(label, size: 9)
            }
            value()
                .font(TrainingStyle.display(22))
                .foregroundStyle(color)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// A symbol in a small cut frame: what a row is about, at a glance.
struct TIconTile: View {
    let symbol: String
    var tint: Color = Palette.accent
    var size: CGFloat = 26

    var body: some View {
        Image(systemName: symbol)
            .font(TrainingStyle.icon(11))
            .foregroundStyle(tint)
            .frame(width: TrainingStyle.scaled(size), height: TrainingStyle.scaled(size))
            .background(Chamfer(cut: 5).fill(tint.opacity(0.10)))
            .overlay(Chamfer(cut: 5).strokeBorder(tint.opacity(0.45), lineWidth: 1))
            .accessibilityHidden(true)
    }
}

/// A word in a small lit frame, with its symbol: "Yours", "PR", "RPE 8".
/// It only says something; it cannot be pressed.
struct TBadge: View {
    let text: String
    var tint: Color = Palette.accent
    var icon: String?

    init(_ text: String, tint: Color = Palette.accent, icon: String? = nil) {
        self.text = text
        self.tint = tint
        self.icon = icon
    }

    var body: some View {
        HStack(spacing: 3) {
            if let icon {
                Image(systemName: icon).font(TrainingStyle.icon(8)).accessibilityHidden(true)
            }
            Text(text.uppercased()).font(TrainingStyle.label(9)).tracking(1).lineLimit(TextSize.lines)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 5)
        .padding(.vertical, 2)
        .background(Chamfer(cut: 3).fill(tint.opacity(0.12)))
        .overlay(Chamfer(cut: 3).strokeBorder(tint.opacity(0.5), lineWidth: 1))
        .fixedSize()
        .accessibilityLabel(text)
    }
}

/// A figure with its symbol, in the colour of what it measures
/// ("heart 142", "rest 2:30").
struct TFigure: View {
    let symbol: String
    let text: String
    var tint: Color = Palette.text
    var size: CGFloat = 12

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).font(TrainingStyle.icon(size - 2)).accessibilityHidden(true)
            Text(text).font(TrainingStyle.mono(size)).monospacedDigit().lineLimit(TextSize.lines)
        }
        .foregroundStyle(tint)
    }
}

/// A thin bar, filled from the left.
struct TBar: View {
    let fraction: Double
    var tint: Color = Palette.accent
    var height: CGFloat = 4

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Rectangle().fill(Palette.line.opacity(0.7))
                Rectangle().fill(tint).frame(width: geometry.size.width * CGFloat(min(1, max(0, fraction))))
            }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

/// The bar at the top of every screen but the first: back, and what this is.
struct TScreenHeader<Trailing: View>: View {
    let title: String
    var backLabel = "Back"
    /// Nil: there is nothing to go back to.
    let onBack: (() -> Void)?
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 10) {
            if let onBack {
                Button(action: onBack) {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.left").font(.system(size: TrainingStyle.scaled(12), weight: .semibold))
                        TLabel(backLabel, color: Palette.accent, size: 11)
                    }
                    .foregroundStyle(Palette.accent)
                    .padding(.vertical, TextSize.rowPadding).frame(minHeight: TrainingStyle.minTarget)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .macShortcut("[")
                Spacer(minLength: 8)
            }
            TLabel(title, color: Palette.text, size: 12)
            Spacer(minLength: 8)
            trailing()
        }
    }
}

/// Keeps the title in the middle when nothing is at the far end.
struct THeaderSpacer: View {
    var body: some View { Color.clear.frame(width: TrainingStyle.scaled(44), height: 1) }
}

extension TScreenHeader where Trailing == THeaderSpacer {
    init(title: String, backLabel: String = "Back", onBack: @escaping () -> Void) {
        self.init(title: title, backLabel: backLabel, onBack: onBack) { THeaderSpacer() }
    }
}

extension View {
    /// Command and a key, on a Mac.
    @ViewBuilder func macShortcut(_ key: KeyEquivalent) -> some View {
        #if os(macOS)
        keyboardShortcut(key, modifiers: .command)
        #else
        self
        #endif
    }

    /// Escape presses it, on a Mac.
    @ViewBuilder func closesOnEscape() -> some View {
        #if os(macOS)
        keyboardShortcut(.cancelAction)
        #else
        self
        #endif
    }
}

/// A panel floated over the screen for a short task (pick an exercise,
/// correct a set), dimming what is behind it.
struct TOverlay<Content: View>: View {
    let title: String
    let onClose: () -> Void
    @ViewBuilder var content: () -> Content

    var body: some View {
        ZStack {
            Palette.void.opacity(0.86).ignoresSafeArea().onTapGesture(perform: onClose)
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    TLabel(title, color: Palette.accent, size: 12)
                    Spacer()
                    TButton("Close", tint: Palette.dim, action: onClose).closesOnEscape()
                }
                content()
            }
            .padding(16)
            .background(Chamfer(cut: 12).fill(Palette.deep))
            .overlay(Chamfer(cut: 12).strokeBorder(Palette.accent.opacity(0.5), lineWidth: 1))
            .padding(8)
            .frame(maxWidth: 520)
        }
        .holdsSwipeBack()
        .transition(.opacity)
    }
}
