import SwiftUI

/// A borderless icon in the phone header's corner: at least 44 points to
/// touch (`width` narrower where four share the corner), the symbol in the
/// accent with a short bar under it while its pane is open.
public struct PhoneHeaderIcon<Mark: View>: View {
    let label: String
    var lit = false
    var width: CGFloat = 44
    let action: () -> Void
    let mark: Mark

    @State private var pressed = false

    /// With a mark of its own in place of a symbol.
    public init(
        label: String, lit: Bool = false, width: CGFloat = 44, action: @escaping () -> Void, @ViewBuilder mark: () -> Mark
    ) {
        self.label = label
        self.lit = lit
        self.width = width
        self.action = action
        self.mark = mark()
    }

    public var body: some View {
        mark
            .shadow(color: lit ? Theme.accent.opacity(0.5) : .clear, radius: 6)
            .frame(width: width, height: 44)
            .overlay(alignment: .bottom) {
                Capsule()
                    .fill(Theme.accent)
                    .frame(width: 16, height: 2)
                    .shadow(color: Theme.accent.opacity(0.9), radius: 4)
                    .padding(.bottom, 5)
                    .opacity(lit ? 1 : 0)
            }
            .brightness(pressed ? 0.25 : 0)
            .scaleEffect(pressed ? 0.92 : 1)
            .animation(.pressGlow(pressed), value: pressed)
            .animation(.easeOut(duration: 0.15), value: lit)
            .contentShape(Rectangle())
            .modifier(PressAction(pressed: $pressed, enabled: true, action: action))
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityAddTraits(lit ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { action() }
    }
}

/// A header icon's symbol, in the accent while lit.
public struct PhoneHeaderSymbol: View {
    let name: String
    let lit: Bool

    public init(name: String, lit: Bool) {
        self.name = name
        self.lit = lit
    }

    public var body: some View {
        Image(systemName: name)
            .font(.system(size: 18, weight: .semibold))
            .foregroundStyle(lit ? Theme.accent : Theme.dim)
    }
}

extension PhoneHeaderIcon where Mark == PhoneHeaderSymbol {
    public init(symbol: String, label: String, lit: Bool = false, width: CGFloat = 44, action: @escaping () -> Void) {
        self.init(label: label, lit: lit, width: width, action: action) { PhoneHeaderSymbol(name: symbol, lit: lit) }
    }
}
