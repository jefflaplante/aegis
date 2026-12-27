import AegisFocus
import AegisScene
import SwiftUI

/// The timer's face over the window: a sheet as tall as what is in it on
/// an iPhone; elsewhere laid over the window as the connection details and
/// Config are.
struct FocusHost: ViewModifier {
    @ObservedObject var model: AppModel

    func body(content: Content) -> some View {
        #if os(iOS)
        if PhoneLayout.applies {
            content.sheet(isPresented: $model.focusOpen) {
                FocusSheet(focus: .shared, editing: FocusDemo.current?.editing == true)
            }
        } else {
            overlaid(content)
        }
        #else
        overlaid(content)
        #endif
    }

    private func overlaid(_ content: Content) -> some View {
        content
            .overlay {
                if model.focusOpen, !model.showSettings {
                    FocusOverlay(focus: .shared) { model.focusOpen = false }
                        .id(RootView.buildIdentity(model))
                        .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: model.focusOpen)
    }
}

#if os(iOS)
private struct FocusSheet: View {
    let focus: FocusModel
    let editing: Bool
    @State private var height: CGFloat = 260

    var body: some View {
        FocusFace(focus: focus, editing: editing)
            .padding(.horizontal, 18)
            .padding(.top, 22)
            .padding(.bottom, 12)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            .frame(maxHeight: .infinity, alignment: .top)
            .presentationDetents([.height(height)])
            .presentationDragIndicator(.visible)
            .presentationBackground(Theme.deep)
            .preferredColorScheme(.dark)
    }
}
#endif

private struct FocusOverlay: View {
    let focus: FocusModel
    let close: () -> Void

    var body: some View {
        ZStack {
            Theme.void.opacity(0.82).ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture(perform: close)
            FocusFace(focus: focus, close: close)
                .padding(18)
                .background(ChamferedRect(cut: 12).fill(Theme.deep))
                .overlay(ChamferedRect(cut: 12).strokeBorder(Theme.accent.opacity(0.35), lineWidth: 1))
                .contentShape(Rectangle())
                .onTapGesture {}
                .frame(maxWidth: 440)
                .padding(20)
        }
        .accessibilityAddTraits(.isModal)
    }
}

// MARK: The header

/// The timer's icon in the phone's header: a timer, or while one is active
/// the ring emptying around the whole minutes left. It watches the timer
/// itself, so the header around it is not built again for it.
struct FocusHeaderIcon: View {
    @ObservedObject var focus: FocusModel
    let open: Bool
    let width: CGFloat
    let action: () -> Void

    var body: some View {
        let timer = focus.timer
        FocusTicking(endsAt: timer.endsAt, every: 5) { now in
            PhoneHeaderIcon(label: FocusText.spoken(timer, at: now), lit: open, width: width, action: action) {
                if timer.isActive {
                    FocusMinutesRing(timer: timer, now: now, size: 27)
                } else {
                    PhoneHeaderSymbol(name: "timer", lit: open)
                }
            }
        }
    }
}

/// The ring with the whole minutes left in it, or a check.
struct FocusMinutesRing: View {
    let timer: FocusTimer
    let now: Date
    let size: CGFloat

    var body: some View {
        if timer.isDone {
            FocusDoneRing(color: timer.tint, size: size)
        } else {
            let minutes = FocusText.wholeMinutes(timer.remaining(at: now))
            FocusRing(fraction: timer.fractionLeft(at: now), color: timer.tint, lineWidth: 2.2)
                .overlay {
                    Text("\(minutes)")
                        .font(.system(size: size * (minutes > 99 ? 0.3 : 0.4), weight: .semibold, design: .monospaced))
                        .foregroundStyle(timer.tint)
                        .fixedSize()
                }
                .frame(width: size, height: size)
        }
    }
}

/// The timer's button in the window's corner (iPad and Mac): a timer, or
/// while one is active the ring and the time left.
struct FocusCornerButton: View {
    @ObservedObject var focus: FocusModel
    let open: Bool
    let action: () -> Void

    var body: some View {
        let timer = focus.timer
        if timer.isActive {
            FocusTicking(endsAt: timer.endsAt) { now in
                HUDIconButton(label: FocusText.spoken(timer, at: now), tint: timer.tint, lit: open, action: action) {
                    HStack(spacing: 6) {
                        if timer.isDone {
                            FocusDoneRing(color: timer.tint, size: Theme.scaled(14))
                        } else {
                            FocusRing(fraction: timer.fractionLeft(at: now), color: timer.tint, lineWidth: 2)
                                .frame(width: Theme.scaled(14), height: Theme.scaled(14))
                        }
                        // As wide as the full time, so the row stands still.
                        Text(FocusText.clock(timer.span))
                            .hidden()
                            .overlay(alignment: .trailing) { Text(FocusText.clock(timer.remaining(at: now))).fixedSize() }
                            .font(Theme.label(11).monospacedDigit())
                    }
                    .padding(.horizontal, 8)
                }
            }
        } else {
            HUDIconButton(
                symbol: "timer", label: "Focus timer", tint: open ? Theme.accent : Theme.dim, lit: open, action: action)
        }
    }
}
