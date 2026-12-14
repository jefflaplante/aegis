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
struct Breathing<Content: View>: View {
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
    @ViewBuilder let content: () -> Content

    var body: some View {
        BreathingHost(
            fade: BreathingFade(active: active, low: low, period: period), fills: fills, content: content())
    }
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
    let fills: Bool
    let content: Content

    func makeNSView(context: Context) -> BreathingView<Content> {
        BreathingView(content: content, fade: fade)
    }

    func updateNSView(_ view: BreathingView<Content>, context: Context) {
        view.hosted.rootView = content
        view.fade = fade
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: BreathingView<Content>, context: Context) -> CGSize? {
        fills ? proposal.replacingUnspecifiedDimensions() : nsView.hosted.fittingSize
    }
}

final class BreathingView<Content: View>: NSView {
    let hosted: NSHostingView<Content>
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
    let fills: Bool
    let content: Content

    func makeUIView(context: Context) -> BreathingView<Content> {
        BreathingView(content: content, fade: fade)
    }

    func updateUIView(_ view: BreathingView<Content>, context: Context) {
        view.hosted.rootView = content
        view.fade = fade
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: BreathingView<Content>, context: Context) -> CGSize? {
        if fills { return proposal.replacingUnspecifiedDimensions() }
        return uiView.hosted.sizeThatFits(in: CGSize(width: CGFloat.infinity, height: .infinity))
    }
}

final class BreathingView<Content: View>: UIView {
    let hosted: UIHostingController<Content>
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
