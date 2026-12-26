import SwiftUI

#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Something small that fades down to `low` and back for as long as it is
/// shown: the dot of a thread at work, the lit edge of one that waits.
///
/// The fade is the system's own layer animation, which costs the app
/// nothing while it runs. Drawn again by the app for every step (a
/// `TimelineView`), each step had the whole interface looked over, twenty
/// times a second for as long as anything was at work (see `RootView`).
///
/// The content is drawn once, as a view tree of its own: hand it what it
/// needs, it sees no environment. It takes no touches or clicks.
///
/// Its size is asked for often: a row that tries one layout and then
/// another (`ViewThatFits`), inside stacks that ask again for each of
/// their own passes, asks hundreds of times for one pass of the window,
/// and nothing remembers the answer for a platform view. So the answer
/// must cost nothing. Give `size` where the content's size is known (a
/// dot); otherwise the content is measured once each time it changes and
/// the answer kept. It was once measured through Auto Layout on every
/// ask, which with a few threads at work took the whole main thread (see
/// docs/performance.md, "The thread bar's dots").
public struct Breathing<Content: View>: View {
    /// False holds it steady at full (nothing going on; Reduce Motion
    /// where the caller says so).
    var active = true
    /// The opacity at the bottom of the fade.
    var low: Double = 0.45
    /// Seconds for one fade down and back.
    var period: Double
    /// True takes the room it is given (an overlay); false is the size of
    /// the content.
    var fills = false
    /// The content's size, where the caller knows it: it is then never
    /// measured.
    var size: CGSize?
    @ViewBuilder let content: () -> Content

    public init(
        active: Bool = true, low: Double = 0.45, period: Double, fills: Bool = false, size: CGSize? = nil,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.active = active
        self.low = low
        self.period = period
        self.fills = fills
        self.size = size
        self.content = content
    }

    public var body: some View {
        BreathingHost(
            fade: BreathingFade(active: active, low: low, period: period),
            sizing: fills ? .fills : size.map(BreathingSizing.fixed) ?? .content, content: content())
    }
}

/// How a breathing view answers when asked its size.
enum BreathingSizing: Equatable {
    /// The room it is given.
    case fills
    /// This, whatever the content.
    case fixed(CGSize)
    /// The content's own size, measured when the content changes.
    case content

    /// The answer, measuring only when nothing else gives it. `kept` is
    /// the last measurement, nil when the content has changed since.
    func size(proposed: ProposedViewSize, kept: CGSize?, measure: () -> CGSize) -> (size: CGSize, measured: Bool) {
        switch self {
        case .fills: return (proposed.replacingUnspecifiedDimensions(), false)
        case .fixed(let size): return (size, false)
        case .content:
            if let kept { return (kept, false) }
            return (measure(), true)
        }
    }
}

/// How many times content was measured, for the tests that keep it rare.
enum BreathingMeasurements {
    @MainActor public static var count = 0
}

struct BreathingFade: Equatable {
    var active: Bool
    var low: Double
    var period: Double

    /// The layer animation for it: full to `low` in half the period, eased
    /// both ways and back again, which is near enough a sine. Nil when
    /// there is nothing to animate.
    var animation: CABasicAnimation? {
        guard active, period > 0, low < 1 else { return nil }
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = 1
        animation.toValue = max(0, low)
        animation.duration = period / 2
        animation.autoreverses = true
        animation.repeatCount = .infinity
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        // Still there when the app comes back to the front.
        animation.isRemovedOnCompletion = false
        return animation
    }

    static let key = "aegis.breathing"

    func apply(to layer: CALayer?, inWindow: Bool) {
        guard let layer else { return }
        layer.removeAnimation(forKey: Self.key)
        layer.opacity = 1
        guard inWindow, let animation else { return }
        // From a whole period on the layer's clock, so everything that
        // pulses at one rate does so together.
        let now = layer.convertTime(CACurrentMediaTime(), from: nil)
        animation.beginTime = now - now.truncatingRemainder(dividingBy: period)
        layer.add(animation, forKey: Self.key)
    }
}

#if os(macOS)
private struct BreathingHost<Content: View>: NSViewRepresentable {
    let fade: BreathingFade
    let sizing: BreathingSizing
    let content: Content

    func makeNSView(context: Context) -> BreathingView<Content> {
        BreathingView(content: content, fade: fade)
    }

    func updateNSView(_ view: BreathingView<Content>, context: Context) {
        view.hosted.rootView = content
        view.kept = nil
        view.fade = fade
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: BreathingView<Content>, context: Context) -> CGSize? {
        let answer = sizing.size(proposed: proposal, kept: nsView.kept) {
            // The hosting view's own answer, from its view tree. Not
            // `fittingSize`: that builds an Auto Layout engine for every
            // ask, and leaves it to be freed when the run loop turns.
            nsView.hosted.intrinsicContentSize
        }
        if answer.measured {
            nsView.kept = answer.size
            BreathingMeasurements.count += 1
        }
        return answer.size
    }
}

final class BreathingView<Content: View>: NSView {
    let hosted: NSHostingView<Content>
    /// The content's size as last measured; nil when it has changed since.
    var kept: CGSize?
    var fade: BreathingFade {
        didSet { if fade != oldValue { fade.apply(to: layer, inWindow: window != nil) } }
    }

    init(content: Content, fade: BreathingFade) {
        hosted = NSHostingView(rootView: content)
        self.fade = fade
        super.init(frame: .zero)
        wantsLayer = true
        // A glow reaches past the edge.
        layer?.masksToBounds = false
        addSubview(hosted)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        hosted.frame = bounds
    }

    // A layer's animations go when it leaves a window.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        fade.apply(to: layer, inWindow: window != nil)
    }
}
#else
private struct BreathingHost<Content: View>: UIViewRepresentable {
    let fade: BreathingFade
    let sizing: BreathingSizing
    let content: Content

    func makeUIView(context: Context) -> BreathingView<Content> {
        BreathingView(content: content, fade: fade)
    }

    func updateUIView(_ view: BreathingView<Content>, context: Context) {
        view.hosted.rootView = content
        view.kept = nil
        view.fade = fade
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: BreathingView<Content>, context: Context) -> CGSize? {
        let answer = sizing.size(proposed: proposal, kept: uiView.kept) {
            uiView.hosted.sizeThatFits(in: CGSize(width: CGFloat.infinity, height: .infinity))
        }
        if answer.measured {
            uiView.kept = answer.size
            BreathingMeasurements.count += 1
        }
        return answer.size
    }
}

final class BreathingView<Content: View>: UIView {
    let hosted: UIHostingController<Content>
    /// The content's size as last measured; nil when it has changed since.
    var kept: CGSize?
    var fade: BreathingFade {
        didSet { if fade != oldValue { fade.apply(to: layer, inWindow: window != nil) } }
    }
    private var returning: NSObjectProtocol?

    init(content: Content, fade: BreathingFade) {
        hosted = UIHostingController(rootView: content)
        self.fade = fade
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        backgroundColor = .clear
        hosted.view.backgroundColor = .clear
        hosted.safeAreaRegions = []
        addSubview(hosted.view)
        // The system drops layer animations when the app leaves the
        // screen.
        returning = NotificationCenter.default.addObserver(
            forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.fade.apply(to: self.layer, inWindow: self.window != nil)
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    deinit {
        if let returning { NotificationCenter.default.removeObserver(returning) }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        hosted.view.frame = bounds
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        fade.apply(to: layer, inWindow: window != nil)
    }
}
#endif
