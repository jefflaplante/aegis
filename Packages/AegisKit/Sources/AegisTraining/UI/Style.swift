import AegisDesign
import SwiftUI

// The pane's own controls, in the look of the rest of the app (the dark
// instrument panel: chamfered frames, small-caps monospaced labels, colour
// for meaning). The app's controls live in AegisKit, which this module may
// not import, so the few it needs are drawn here from the shared palette.

public enum TrainingStyle {
    /// Multiplier on every font size, set by the app from the user's
    /// text-size choice before the pane is built.
    public static var textScale: CGFloat = 1

    static func scaled(_ length: CGFloat) -> CGFloat { length * textScale }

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
        .system(size: scaled(size), weight: .light, design: .rounded)
    }

    static func heading(_ size: CGFloat = 18) -> Font {
        .system(size: scaled(size), weight: .semibold, design: .default)
    }

    /// Smallest comfortable control height on a touch screen.
    #if os(iOS)
    static let minTarget: CGFloat = 44
    #else
    static let minTarget: CGFloat = 28
    #endif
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
            .lineLimit(1)
    }
}

/// The standard frame with its title bar.
struct TPanel<Content: View>: View {
    var title: String?
    var trailing: String?
    var tint: Color = Palette.accent
    var padding: CGFloat = 14
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if title != nil || trailing != nil {
                HStack(spacing: 8) {
                    Rectangle().fill(tint).frame(width: 3, height: 10)
                    if let title { TLabel(title, color: tint.opacity(0.9)) }
                    Spacer(minLength: 8)
                    if let trailing { TLabel(trailing, color: Palette.faint, size: 9) }
                }
            }
            content()
        }
        .padding(padding)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Chamfer(cut: 12).fill(Palette.deep.opacity(0.72)))
        .overlay(
            Chamfer(cut: 12)
                .strokeBorder(
                    LinearGradient(
                        colors: [tint.opacity(0.55), Palette.line, Palette.line, tint.opacity(0.35)],
                        startPoint: .topLeading, endPoint: .bottomTrailing),
                    lineWidth: 1))
    }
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
    let action: () -> Void

    init(_ title: String, tint: Color = Palette.accent, prominent: Bool = false, wide: Bool = false, big: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.tint = tint
        self.prominent = prominent
        self.wide = wide
        self.big = big
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title.uppercased())
                .font(TrainingStyle.label(big ? 15 : 11))
                .tracking(1.8)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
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
                .frame(maxWidth: .infinity, minHeight: 36)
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
                        .frame(width: 18, height: 12)
                        .padding(3)
                }
                .frame(width: 44, height: 18)
                .animation(.spring(response: 0.25, dampingFraction: 0.8), value: isOn)
            }
            .frame(minHeight: TrainingStyle.minTarget)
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
    var chevron = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(TrainingStyle.body(14)).foregroundStyle(tint).lineLimit(1)
                    if let detail {
                        Text(detail).font(TrainingStyle.mono(11)).foregroundStyle(Palette.dim).lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                if let value {
                    Text(value).font(TrainingStyle.mono(12)).foregroundStyle(Palette.dim).lineLimit(1)
                }
                if chevron {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Palette.faint)
                        .accessibilityHidden(true)
                }
            }
            .frame(minHeight: TrainingStyle.minTarget)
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
    @ViewBuilder var value: () -> Value

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            TLabel(label, size: 9)
            value()
                .font(TrainingStyle.display(22))
                .foregroundStyle(color)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
    let onBack: () -> Void
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 10) {
            Button(action: onBack) {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.left").font(.system(size: 12, weight: .semibold))
                    TLabel(backLabel, color: Palette.accent, size: 11)
                }
                .foregroundStyle(Palette.accent)
                .frame(minHeight: TrainingStyle.minTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Spacer(minLength: 8)
            TLabel(title, color: Palette.text, size: 12)
            Spacer(minLength: 8)
            trailing()
        }
    }
}

/// Keeps the title in the middle when nothing is at the far end.
struct THeaderSpacer: View {
    var body: some View { Color.clear.frame(width: 44, height: 1) }
}

extension TScreenHeader where Trailing == THeaderSpacer {
    init(title: String, backLabel: String = "Back", onBack: @escaping () -> Void) {
        self.init(title: title, backLabel: backLabel, onBack: onBack) { THeaderSpacer() }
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
                    TButton("Close", tint: Palette.dim, action: onClose)
                }
                content()
            }
            .padding(16)
            .background(Chamfer(cut: 12).fill(Palette.deep))
            .overlay(Chamfer(cut: 12).strokeBorder(Palette.accent.opacity(0.5), lineWidth: 1))
            .padding(8)
            .frame(maxWidth: 520)
        }
        .transition(.opacity)
    }
}
