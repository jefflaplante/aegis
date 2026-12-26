import SwiftUI

/// A borderless icon in the phone header's corner: at least 44 points to
/// touch, the symbol in the accent with a short bar under it while its
/// pane is open.
public struct PhoneHeaderIcon: View {
    let symbol: String
    let label: String
    var lit = false
    let action: () -> Void

    @State private var pressed = false

    public init(symbol: String, label: String, lit: Bool = false, action: @escaping () -> Void) {
        self.symbol = symbol
        self.label = label
        self.lit = lit
        self.action = action
    }

    public var body: some View {
        let tint = lit ? Theme.accent : Theme.dim
        Image(systemName: symbol)
            .font(.system(size: 18, weight: .semibold))
            .foregroundStyle(tint)
            .shadow(color: lit ? Theme.accent.opacity(0.5) : .clear, radius: 6)
            .frame(width: 44, height: 44)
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
