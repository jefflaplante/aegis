import SwiftUI
#if os(iOS)
import UIKit
#endif

// Going back with a swipe, on every screen that has a back button: a drag
// to the right from anywhere on it, not only from the edge, where a phone's
// case is in the way. The button stays.

extension View {
    /// A swipe to the right does what the screen's back button does. Only
    /// on iPhone and iPad.
    public func swipeBack(isEnabled: Bool = true, _ action: @escaping () -> Void) -> some View {
        modifier(SwipeBack(isEnabled: isEnabled, leaves: false, action: action))
    }

    /// The same where the system moves the screen away itself, as a
    /// navigation stack does.
    public func swipeBackInStack(isEnabled: Bool = true, _ action: @escaping () -> Void) -> some View {
        modifier(SwipeBack(isEnabled: isEnabled, leaves: true, action: action))
    }

    /// No going back by swipe while this is so: something lies over the
    /// screen, or what was typed would be lost to a careless one.
    public func holdsSwipeBack(_ held: Bool = true) -> some View {
        transformPreference(SwipeBackHeld.self) { $0 = $0 || held }.transformEnvironment(\.swipeBackHeld) { $0 = $0 || held }
    }

    /// As long as a draft is not what it was when the screen came up, and
    /// has not been saved.
    public func holdsSwipeBack(whileChanged draft: some Equatable, saved: Bool = false) -> some View {
        modifier(HeldByDraft(draft: draft, saved: saved))
    }
}

/// What a drag means, apart from any view.
public enum SwipeBackRule {
    /// Plainly to the right; the rest is the scroll's, or a row's.
    public static func claims(_ dx: CGFloat, _ dy: CGFloat) -> Bool { dx > 0 && dx > abs(dy) * 1.5 }

    /// Far enough, or fast enough, when the finger lifts. One that is on
    /// its way back to the left is not.
    public static func goes(travel: CGFloat, velocity: CGFloat, width: CGFloat) -> Bool {
        guard travel > 24, velocity > -100 else { return false }
        return velocity > 500 || travel > min(width * 0.35, 220)
    }
}

private struct SwipeBackHeld: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

extension EnvironmentValues {
    @Entry fileprivate var swipeBackHeld = false
}

private struct HeldByDraft<Draft: Equatable>: ViewModifier {
    let draft: Draft
    let saved: Bool
    @State private var first: Draft

    init(draft: Draft, saved: Bool) {
        (self.draft, self.saved) = (draft, saved)
        _first = State(initialValue: draft)
    }

    func body(content: Content) -> some View { content.holdsSwipeBack(!saved && draft != first) }
}

private struct SwipeBack: ViewModifier {
    let isEnabled: Bool
    let leaves: Bool
    let action: () -> Void

    @Environment(\.swipeBackHeld) private var heldAround
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var held = false
    @State private var travel: CGFloat = 0
    @State private var width: CGFloat = 400

    func body(content: Content) -> some View {
        #if os(iOS)
        if #available(iOS 18.0, *) { swiped(content) } else { content }
        #else
        content
        #endif
    }

    #if os(iOS)
    @available(iOS 18.0, *)
    private func swiped(_ content: Content) -> some View {
        content
            .onPreferenceChange(SwipeBackHeld.self) { [$held] in $held.wrappedValue = $0 }
            .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = max($0, 1) }
            .offset(x: reduceMotion ? 0 : travel)
            .opacity(1 - 0.7 * min(1, max(0, travel / width)))
            .contentShape(Rectangle())
            .gesture(
                BackPan(
                    claims: { isEnabled && !held && !heldAround && SwipeBackRule.claims($0, $1) },
                    onDrag: { travel = max(0, $0) }, onDrop: drop, onCancel: settle))
    }

    private func settle() {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { travel = 0 }
    }

    private func drop(_ total: CGFloat, _ velocity: CGFloat) {
        guard isEnabled, SwipeBackRule.goes(travel: total, velocity: velocity, width: width) else { return settle() }
        if leaves {
            // The stack takes the screen on from where the finger left it.
            action()
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 600_000_000)
                travel = 0
            }
            return
        }
        var still = Transaction()
        still.disablesAnimations = true
        guard !reduceMotion else {
            // At once: a fade would first show this one bright again.
            return withTransaction(still) {
                travel = 0
                action()
            }
        }
        // This one leaves to the right, then the one before comes in from
        // the left.
        withAnimation(.easeOut(duration: 0.14)) {
            travel = width
        } completion: {
            withTransaction(still) {
                travel = -width * 0.2
                action()
            }
            withAnimation(.easeOut(duration: 0.18)) { travel = 0 }
        }
    }
    #endif
}

#if os(iOS)
/// The drag itself. UIKit's, because it can say before it begins whether
/// it wants a drag, and have the scroll views wait for that.
@available(iOS 18.0, *)
private struct BackPan: UIGestureRecognizerRepresentable {
    let claims: (CGFloat, CGFloat) -> Bool
    let onDrag: (CGFloat) -> Void
    let onDrop: (CGFloat, CGFloat) -> Void
    let onCancel: () -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator(claims) }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        return pan
    }

    func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) {
        context.coordinator.claims = claims
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        let travel = recognizer.translation(in: nil).x
        switch recognizer.state {
        case .began, .changed: onDrag(travel)
        case .ended: onDrop(travel, recognizer.velocity(in: nil).x)
        case .cancelled, .failed: onCancel()
        default: break
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var claims: (CGFloat, CGFloat) -> Bool

        init(_ claims: @escaping (CGFloat, CGFloat) -> Bool) { self.claims = claims }

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return false }
            let speed = pan.velocity(in: nil)
            return claims(speed.x, speed.y) && isFree(pan)
        }

        /// Nothing under the finger has a use of its own for going
        /// sideways: a slider, text being edited, a strip that scrolls.
        private func isFree(_ pan: UIPanGestureRecognizer) -> Bool {
            guard let window = pan.view?.window else { return true }
            var view = window.hitTest(pan.location(in: window), with: nil)
            while let here = view {
                if here is UISlider { return false }
                if here is UITextInput, here.isFirstResponder { return false }
                if let scroll = here as? UIScrollView, scroll.isScrollEnabled, scroll.contentSize.width > scroll.bounds.width + 1,
                   !(here is UITextInput) { return false }
                view = here.superview
            }
            return true
        }

        /// What can be turned by hand inside the screen, the exercise's
        /// figure, goes first.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRequireFailureOf other: UIGestureRecognizer) -> Bool {
            guard other is UIPanGestureRecognizer, let inner = other.view, let mine = recognizer.view else { return false }
            return !(inner is UIScrollView) && inner !== mine && inner.isDescendant(of: mine)
        }

        /// Every scroll view waits until this has begun or declined.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other is UIPanGestureRecognizer && other.view is UIScrollView
        }
    }
}
#endif
