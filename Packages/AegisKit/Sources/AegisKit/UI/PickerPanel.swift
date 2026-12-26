import AegisDesign
import AegisScene
import SwiftUI

/// The frame of a list laid over the window (saved views, a thread's
/// menu): a heading, a Close button and whatever the list holds.
struct PickerPanel<Content: View>: View {
    let heading: String
    /// What the list is about, beside the heading (a thread's title).
    var subject: String?
    let close: () -> Void
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Rectangle().fill(Theme.accent).frame(width: 3, height: 10)
                HUDLabel(text: heading, color: Theme.accent, size: 12).fixedSize()
                if let subject {
                    Text(verbatim: subject)
                        .font(Theme.label(11))
                        .tracking(0.6)
                        .foregroundStyle(Theme.dim)
                        .lineLimit(1)
                }
                Spacer(minLength: 12)
                HUDButton(title: "Close", tint: Theme.dim, action: close)
                    .fixedSize()
            }
            content()
        }
        .padding(16)
        .frame(maxWidth: 440, alignment: .leading)
        .background(ChamferedRect(cut: 14).fill(Theme.deep.opacity(0.96)))
        .overlay(
            ChamferedRect(cut: 14)
                .strokeBorder(
                    LinearGradient(
                        colors: [Theme.accent.opacity(0.7), Theme.line, Theme.line, Theme.accent.opacity(0.45)],
                        startPoint: .topLeading, endPoint: .bottomTrailing),
                    lineWidth: 1))
        .shadow(color: Theme.accent.opacity(0.18), radius: 24)
    }
}

/// One choice in a picker panel: an optional key, a name and a line about
/// it. Lights up and gives off embers under a finger, like the buttons.
struct PickerRow: View {
    /// The row's key ("1"), in a box before the name. Nil: no box.
    var badge: String?
    let title: String
    var detail = ""
    var tint: Color = Theme.accent
    var enabled = true
    let action: () -> Void

    @State private var pressed = false
    @State private var hovering = false

    var body: some View {
        let lit = (pressed || hovering) && enabled
        HStack(alignment: .center, spacing: 12) {
            if let badge {
                Text(badge)
                    .font(Theme.label(11))
                    .foregroundStyle(lit ? Theme.void : tint.opacity(enabled ? 0.9 : 0.35))
                    .frame(width: Theme.scaled(24), height: Theme.scaled(24))
                    .background(ChamferedRect(cut: 5).fill(lit ? tint : tint.opacity(0.08)))
                    .overlay(ChamferedRect(cut: 5).strokeBorder(tint.opacity(enabled ? 0.55 : 0.2), lineWidth: 1))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(title.capitals)
                    .font(Theme.label(12))
                    .tracking(1.6)
                    .foregroundStyle(enabled ? (tint == Theme.accent ? Theme.text : tint) : Theme.faint)
                    .lineLimit(1)
                if !detail.isEmpty {
                    Text(verbatim: detail)
                        .font(Theme.body(12))
                        .foregroundStyle(enabled ? Theme.dim : Theme.ghost)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            Text("\u{25B8}")
                .font(Theme.mono(12))
                .foregroundStyle(lit ? tint : Theme.ghost)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, minHeight: Theme.minTarget, alignment: .leading)
        .background(ChamferedRect(cut: 8).fill(tint.opacity(pressed && enabled ? 0.38 : (lit ? 0.14 : 0.04))))
        .overlay(ChamferedRect(cut: 8).strokeBorder(lit ? tint.opacity(0.85) : Theme.line, lineWidth: 1))
        .shadow(color: tint.opacity(pressed && enabled ? 0.8 : (lit ? 0.35 : 0)), radius: pressed ? 16 : 8)
        .scaleEffect(pressed ? 0.985 : 1)
        .animation(.pressGlow(pressed), value: pressed)
        .animation(.easeOut(duration: 0.15), value: hovering)
        .onHover { hovering = $0 }
        .modifier(PressAction(pressed: $pressed, enabled: enabled, action: action))
        .accessibilityElement()
        .accessibilityLabel(detail.isEmpty ? title : "\(title), \(detail)")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { if enabled { action() } }
    }
}

/// The dimmed backdrop a picker panel sits on: a tap outside the panel or
/// Escape closes it.
struct PickerBackdrop<Panel: View>: View {
    let close: () -> Void
    @ViewBuilder var panel: () -> Panel

    var body: some View {
        ZStack {
            Theme.void.opacity(0.82).ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture(perform: close)
            panel()
                .padding(20)
                .background(
                    Button("Close", action: close)
                        .keyboardShortcut(.cancelAction)
                        .opacity(0)
                        .frame(width: 0, height: 0)
                        .accessibilityHidden(true))
        }
        .transition(.opacity)
        .accessibilityAddTraits(.isModal)
    }
}
