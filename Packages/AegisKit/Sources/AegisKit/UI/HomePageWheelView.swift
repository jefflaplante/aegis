import AegisCore
import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// The home pages on a phone. There is no room for the strip of every page,
// so the page in view is the title above the tiles and the rest are a wheel
// that comes out of a pill at the right edge:
//
// - touch and hold the pill, drag up or down to turn the wheel, let go on
//   the page wanted;
// - or tap the pill and tap a page (VoiceOver's way).
//
// The arithmetic is `HomePageWheel` in AegisCore, the state
// `HomePageWheelModel`.

/// The page in view as the title of the home screen. While the wheel is
/// out it names the page a release would open.
struct HomePageTitle: View {
    let pages: [HomePageTiles]
    /// The id of the page in view.
    let current: String
    @ObservedObject var wheel: HomePageWheelModel

    var body: some View {
        let turnedTo = wheel.isOpen && pages.indices.contains(wheel.selected) ? pages[wheel.selected] : nil
        let shown = turnedTo ?? pages.first { $0.id == current }
        HStack(spacing: 6) {
            if let shown { HomePageChip(page: shown, selected: true) }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(shown?.page.name ?? "")
        .accessibilityValue(shown.map { "page \($0.number) of \(pages.count)" } ?? "")
        .accessibilityAddTraits(.isHeader)
    }
}

/// Where the title and the tiles are on the home screen, for the wheel
/// drawn over both.
struct HomePageWheelFrames {
    var title: Anchor<CGRect>?
    var tiles: Anchor<CGRect>?
}

struct HomePageWheelFramesKey: PreferenceKey {
    static let defaultValue = HomePageWheelFrames()

    static func reduce(value: inout HomePageWheelFrames, nextValue: () -> HomePageWheelFrames) {
        let next = nextValue()
        value.title = next.title ?? value.title
        value.tiles = next.tiles ?? value.tiles
    }
}

/// `--demo-wheel` shows the wheel without a touch, for a picture of it:
/// bare or `=2.4` half way through a turn of that many pages, `=tap` as a
/// tap on the pill opens it.
enum HomePageWheelDemo: Equatable {
    case turned(Double)
    case tapped

    static func parse(_ arguments: [String]) -> HomePageWheelDemo? {
        guard let flag = arguments.first(where: { $0 == "--demo-wheel" || $0.hasPrefix("--demo-wheel=") }) else {
            return nil
        }
        let value = flag.dropFirst("--demo-wheel=".count)
        if value == "tap" { return .tapped }
        return .turned(Double(value) ?? 1.4)
    }
}

/// The pill at the right edge and the wheel it opens, drawn over the home
/// screen. It takes no touches but the pill's own until the wheel is out.
struct HomePageWheelOverlay: View {
    let pages: [HomePageTiles]
    /// The id of the page in view.
    let current: String
    @ObservedObject var wheel: HomePageWheelModel
    /// The title's place and the tiles', in this view's space.
    let title: CGRect?
    let tiles: CGRect
    var demo: HomePageWheelDemo?
    /// Open the page with this id.
    let pick: (String) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// False while the canvas covers the home screen: the pill's touch area
    /// then takes nothing.
    @Environment(\.windowInView) private var windowInView
    @GestureState private var touching = false
    /// A drag across the open wheel is turning it.
    @State private var scrubbing = false

    /// The wheel is a phone's: a compact width on iOS. The Mac and a
    /// full-width iPad keep the strip.
    static func applies(compact: Bool) -> Bool {
        #if os(iOS)
        compact
        #else
        false
        #endif
    }

    private var currentIndex: Int { pages.firstIndex { $0.id == current } ?? 0 }
    private var open: Bool { wheel.isOpen }

    var body: some View {
        GeometryReader { geo in
            // The home screen sits in the middle of the window with the
            // same margin on both sides: the one on the left is how far
            // the screen's right edge is past this view's.
            let gap = min(max(geo.frame(in: .global).minX, 0), 40)
            let edge = geo.size.width + gap
            let centre = CGPoint(x: edge + HomePageWheel.centreOutset, y: tiles.midY)
            let pillCentre = CGPoint(x: edge - Self.pillInset, y: centre.y)
            ZStack(alignment: .topLeading) {
                dim(gap: gap)
                disc(centre, from: pillCentre)
                slot(centre)
                label(centre)
                icons(centre, from: pillCentre)
                titleAbove
                pill(edge: edge, y: centre.y)
                #if canImport(UIKit)
                touchArea(edge: edge, y: centre.y)
                #endif
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
        }
        .onAppear {
            wheel.reduceMotion = reduceMotion
            switch demo {
            case .turned(let by): wheel.preview(current: currentIndex, count: pages.count, turnedBy: by)
            case .tapped: wheel.open(current: currentIndex, count: pages.count)
            case nil: break
            }
        }
        .onChange(of: reduceMotion) { _, reduce in wheel.reduceMotion = reduce }
        .onChange(of: touching) { _, down in
            // A touch that ends without saying so was taken away. After an
            // ordinary lift this finds nothing to do.
            if !down { DispatchQueue.main.async { wheel.touchCancelled() } }
        }
        // Fewer pages than the wheel was opened with: put it away.
        .onChange(of: pages.count) { _, _ in wheel.close() }
    }

    // MARK: Behind the wheel

    /// The home screen goes dark behind the wheel, out to the screen's
    /// edges. A tap on it puts a wheel opened by a tap away; a drag turns it.
    private func dim(gap: CGFloat) -> some View {
        Rectangle()
            .fill(Theme.void.opacity(0.88))
            .padding(.horizontal, -gap)
            .padding(.bottom, -gap)
            .padding(.top, -gap / 2)
            .opacity(open ? 1 : 0)
            .contentShape(Rectangle())
            .onTapGesture { if wheel.mode == .tapping { wheel.close() } }
            .gesture(
                DragGesture(minimumDistance: 8)
                    .onChanged { value in
                        if !scrubbing {
                            scrubbing = true
                            wheel.scrubBegan()
                        }
                        wheel.scrubbed(value.translation.height)
                    }
                    .onEnded { _ in
                        scrubbing = false
                        wheel.scrubEnded()
                    })
            .allowsHitTesting(open)
            .animation(fade, value: open)
            .accessibilityHidden(true)
    }


    /// The part of the wheel on the screen: the rim, and inside it the
    /// rim's blue at 15% where the icons ride, fading to half that at the
    /// centre just past the edge. It grows out of the pill as the wheel
    /// opens and shrinks back into it as it closes.
    private func disc(_ centre: CGPoint, from pill: CGPoint) -> some View {
        let radius = HomePageWheel.radius
        // The pill's centre as a point of the circle's frame: the circle
        // grows from there.
        let anchor = UnitPoint(
            x: (pill.x - (centre.x - radius)) / (radius * 2),
            y: (pill.y - (centre.y - radius)) / (radius * 2))
        return ZStack {
            Circle().fill(RadialGradient(
                stops: [
                    .init(color: Theme.line.opacity(Self.fillCentreOpacity), location: 0),
                    .init(color: Theme.line.opacity(Self.fillOpacity), location: 1),
                ],
                center: .center, startRadius: 0, endRadius: radius))
            Circle().stroke(Theme.line, lineWidth: 1)
        }
        .frame(width: radius * 2, height: radius * 2)
        .scaleEffect(open || reduceMotion ? 1 : 0.02, anchor: anchor)
        .position(centre)
        .opacity(open ? 1 : 0)
        .animation(grow, value: open)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// The bracket round the slot: the page in it is the one that opens.
    private func slot(_ centre: CGPoint) -> some View {
        let side = HomePageWheel.iconSide * HomePageWheel.slotScale + 12
        return ChamferedRect(cut: 12)
            .strokeBorder(Theme.accent.opacity(0.9), lineWidth: 1.5)
            .frame(width: side, height: side)
            .scaleEffect(open ? 1 : 0.6)
            .position(x: centre.x - HomePageWheel.radius, y: centre.y)
            .opacity(open ? 1 : 0)
            .animation(fade, value: open)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    /// The name of the page in the slot, large, to the left of it.
    private func label(_ centre: CGPoint) -> some View {
        let name = pages.indices.contains(wheel.selected) ? pages[wheel.selected].page.name : ""
        let right = centre.x - HomePageWheel.radius - HomePageWheel.iconSide * HomePageWheel.slotScale / 2 - 20
        let width = max(right, 60)
        return VStack(alignment: .trailing, spacing: 5) {
            Text(verbatim: name)
                .font(Theme.heading(24))
                .foregroundStyle(Theme.text)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            Text(verbatim: wheel.mode == .tapping ? "TAP A PAGE" : "RELEASE TO OPEN")
                .font(Theme.mono(9))
                .tracking(1.6)
                .foregroundStyle(Theme.dim)
                .lineLimit(1)
        }
        .frame(width: width, alignment: .trailing)
        .offset(x: open || reduceMotion ? 0 : 16)
        .position(x: width / 2, y: centre.y)
        .opacity(open ? 1 : 0)
        .animation(fade, value: open)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// The title again, above the dark: it stays readable and follows the
    /// wheel.
    @ViewBuilder
    private var titleAbove: some View {
        if let title {
            HomePageTitle(pages: pages, current: current, wheel: wheel)
                .frame(width: title.width, height: title.height, alignment: .leading)
                .position(x: title.midX, y: title.midY)
                .opacity(open ? 1 : 0)
                .animation(fade, value: open)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    // MARK: The pages

    private func icons(_ centre: CGPoint, from pill: CGPoint) -> some View {
        let selected = wheel.selected
        let furthest = max(selected, pages.count - 1 - selected)
        return ZStack(alignment: .topLeading) {
            ForEach(Array(pages.enumerated()), id: \.element.id) { index, page in
                let place = HomePageWheel.offset(of: index, rotation: wheel.rotation)
                let onWheel = CGPoint(x: centre.x + place.x, y: centre.y + place.y)
                let stagger = HomePageWheel.stagger(of: index, selected: selected)
                Button {
                    choose(index)
                } label: {
                    HomePageWheelIcon(page: page, inSlot: index == selected)
                }
                .buttonStyle(.plain)
                .scaleEffect(open ? HomePageWheel.scale(of: index, rotation: wheel.rotation) : (reduceMotion ? 1 : 0.12))
                .opacity(open ? HomePageWheel.opacity(of: index, rotation: wheel.rotation) : 0)
                // Small at the pill's centre, out to its place on the rim
                // growing as it goes, and back.
                .position(open || reduceMotion ? onWheel : pill)
                .animation(reveal(stagger: stagger, furthest: furthest), value: open)
                .zIndex(index == selected ? 1 : 0)
            }
        }
        .allowsHitTesting(wheel.mode == .tapping)
        // Every page, in order, whichever part of the wheel is in view.
        .accessibilityRepresentation {
            if wheel.mode == .tapping {
                VStack {
                    ForEach(Array(pages.enumerated()), id: \.element.id) { index, page in
                        Button(page.spokenName) { choose(index) }
                            .accessibilityAddTraits(page.id == current ? .isSelected : [])
                    }
                    Button("Close") { wheel.close() }
                }
            }
        }
        .accessibilityAction(.escape) { wheel.close() }
    }

    private func choose(_ index: Int) {
        guard pages.indices.contains(index) else { return }
        wheel.pick(index)
        pick(pages[index].id)
    }

    // MARK: The pill

    private func pill(edge: CGFloat, y: CGFloat) -> some View {
        let lit = wheel.pressed || open
        return Capsule()
            .fill(lit ? Theme.accent : Theme.dim)
            .overlay(Capsule().strokeBorder(Theme.void.opacity(0.6), lineWidth: 0.5))
            .frame(width: lit ? 8 : 5, height: lit ? 88 : 72)
            .shadow(color: .black.opacity(0.6), radius: 3, x: -1, y: 0)
            .padding(.trailing, 3)
            .frame(width: 32, height: 124, alignment: .trailing)
            #if canImport(UIKit)
            // Touches are the touch area's (`touchArea`), which is wider.
            .allowsHitTesting(false)
            #else
            .contentShape(Rectangle())
            .gesture(press)
            #endif
            .position(x: edge - 16, y: y)
            .animation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.7), value: lit)
            .accessibilityElement()
            .accessibilityLabel("Pages")
            .accessibilityValue(pages.indices.contains(currentIndex) ? pages[currentIndex].spokenName : "")
            .accessibilityHint(open ? "Closes the list of home pages" : "Opens the list of home pages")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction {
                if open { wheel.close() } else { wheel.open(current: currentIndex, count: pages.count) }
            }
    }

    /// One touch on the pill, from the moment it lands: resting opens the
    /// wheel and the drag turns it; lifting at once is a tap.
    private var press: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .updating($touching) { _, state, _ in state = true }
            .onChanged { value in
                if !wheel.pressed { wheel.touchDown(current: currentIndex, count: pages.count) }
                wheel.dragged(value.translation.height)
            }
            .onEnded { _ in
                if case .picked(let index) = wheel.touchUp(), pages.indices.contains(index) {
                    pick(pages[index].id)
                }
            }
    }

    #if canImport(UIKit)
    /// The pill's touch area: from the screen's edge out over the tiles to
    /// the bar's left, so a case's lip does not stand in the way. Hold and
    /// tap work anywhere in it; a touch that moves before the hold is a
    /// scroll or a page swipe and goes on as one.
    private func touchArea(edge: CGFloat, y: CGFloat) -> some View {
        HomePagePillTouchArea(
            enabled: windowInView,
            hold: wheel.holdSeconds,
            began: { wheel.touchDown(current: currentIndex, count: pages.count, timesHold: false) },
            held: { wheel.held() },
            moved: { wheel.dragged($0) },
            ended: {
                if case .picked(let index) = wheel.touchUp(), pages.indices.contains(index) {
                    pick(pages[index].id)
                }
            },
            cancelled: { wheel.touchCancelled() })
            .frame(width: Self.touchWidth, height: Self.touchHeight)
            .position(x: edge - Self.touchWidth / 2, y: y)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
    #endif

    /// The pill's touch area, from the screen's edge.
    static let touchWidth: CGFloat = 60
    static let touchHeight: CGFloat = 140
    /// From the screen's edge to the middle of the bar.
    static let pillInset: CGFloat = 7
    /// The fill's blue at the rim and at the centre. The line's blue is
    /// dark: faded to nothing the fill could not be seen at all.
    static let fillOpacity = 0.15
    static let fillCentreOpacity = 0.08

    // MARK: Motion

    private var fade: Animation? {
        reduceMotion ? .easeOut(duration: 0.12) : .easeOut(duration: open ? 0.2 : 0.16)
    }

    /// The rim and its fill: out with the first icons, back in after the
    /// last have started home.
    private var grow: Animation? {
        guard !reduceMotion else { return .easeOut(duration: 0.12) }
        return open
            ? .spring(response: 0.34, dampingFraction: 0.82)
            : .easeIn(duration: 0.18).delay(0.05)
    }

    /// Coming out, the pages nearest the selected one go first and spring
    /// into place; going back, the furthest go first.
    private func reveal(stagger: Int, furthest: Int) -> Animation? {
        guard !reduceMotion else { return .easeOut(duration: 0.12) }
        if open {
            return .spring(response: 0.36, dampingFraction: 0.72).delay(0.02 * Double(min(stagger, 6)))
        }
        return .easeIn(duration: 0.16).delay(0.012 * Double(min(max(furthest - stagger, 0), 6)))
    }
}

/// A page on the wheel: a cut square with the page's symbol, or its number
/// when nothing is known about it. Filled when it is in the slot.
struct HomePageWheelIcon: View {
    let page: HomePageTiles
    let inSlot: Bool

    var body: some View {
        ZStack {
            ChamferedRect(cut: 9).fill(inSlot ? Theme.accent : Theme.deep)
            ChamferedRect(cut: 9).strokeBorder(inSlot ? Theme.accent : Theme.line, lineWidth: 1)
            switch HomePageIcon.glyph(id: page.id, name: page.page.name) {
            case .symbol(let symbol):
                Image(systemName: symbol)
                    .font(.system(size: 19, weight: .medium))
            case .splitFlap:
                SplitFlapOutline()
                    .stroke(style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
                    .frame(width: 14, height: 21)
            case nil:
                Text("\(page.number)")
                    .font(.system(size: 17, weight: .medium, design: .monospaced))
                    .monospacedDigit()
            }
        }
        .foregroundStyle(inSlot ? Theme.void : Theme.text)
        .frame(width: HomePageWheel.iconSide, height: HomePageWheel.iconSide)
        .contentShape(Rectangle())
    }
}

/// The tiles of a page opened from the wheel come in with a short fade and
/// a small slide; with Reduce Motion, the fade alone.
struct HomePageArrival: ViewModifier {
    /// Goes up by one for each page opened from the wheel.
    let count: Int
    let reduceMotion: Bool
    @State private var settled = true

    func body(content: Content) -> some View {
        content
            .opacity(settled ? 1 : 0)
            .offset(x: settled || reduceMotion ? 0 : 14)
            .onChange(of: count) { _, _ in
                var now = Transaction()
                now.disablesAnimations = true
                withTransaction(now) { settled = false }
                DispatchQueue.main.async {
                    withAnimation(.easeOut(duration: reduceMotion ? 0.15 : 0.28)) { settled = true }
                }
            }
    }
}

#if canImport(UIKit)
/// The pill's touch area. It lies over the right edge of the tiles, which
/// scroll and swipe sideways, so it cannot take every touch that lands on
/// it the way a SwiftUI view in front of them would. Its recognizer is on
/// the window instead and watches only touches that begin inside it:
///
/// - one that rests for the hold opens the wheel and is then the wheel's;
/// - one that lifts first is a tap on the pill;
/// - one that moves first is let go, and the scroll or the swipe under it
///   goes on as if it had never been looked at.
///
/// Everything else under the touch waits for it to be let go, so a tile's
/// tap or long press in the area is the pill's.
struct HomePagePillTouchArea: UIViewRepresentable {
    var enabled: Bool
    var hold: TimeInterval
    /// A finger came down in the area.
    var began: () -> Void
    /// It rested for the hold.
    var held: () -> Void
    /// Points below where it came down (above: negative).
    var moved: (Double) -> Void
    /// It lifted: after the hold, or as a tap.
    var ended: () -> Void
    /// It was a scroll, or it was taken away.
    var cancelled: () -> Void

    func makeUIView(context: Context) -> HomePagePillTouchView {
        let view = HomePagePillTouchView()
        view.area = self
        return view
    }

    func updateUIView(_ view: HomePagePillTouchView, context: Context) {
        view.area = self
    }

    static func dismantleUIView(_ view: HomePagePillTouchView, coordinator: ()) {
        view.detach()
    }
}

/// Marks where the touch area is and keeps its recognizer on the window.
/// It takes no touches itself.
final class HomePagePillTouchView: UIView, UIGestureRecognizerDelegate {
    var area: HomePagePillTouchArea?
    private lazy var recognizer = HomePagePillRecognizer(view: self)

    init() {
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        backgroundColor = .clear
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        detach()
        if let window {
            recognizer.delegate = self
            window.addGestureRecognizer(recognizer)
        }
    }

    func detach() {
        recognizer.view?.removeGestureRecognizer(recognizer)
    }

    /// Only a touch that begins inside the area, with the home screen in
    /// front: not under the canvas or a sheet.
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        guard let area, area.enabled, let window, !isHidden, alpha > 0 else { return false }
        var front = window.rootViewController
        while let presented = front?.presentedViewController, !presented.isBeingDismissed { front = presented }
        guard front === window.rootViewController else { return false }
        return bounds.contains(touch.location(in: self))
    }
}

/// See `HomePagePillTouchArea`.
final class HomePagePillRecognizer: UIGestureRecognizer {
    /// Movement before the hold that makes a touch a scroll or a swipe.
    static let slop: CGFloat = 10

    private weak var area: HomePagePillTouchView?
    private weak var touch: UITouch?
    private var start = CGPoint.zero
    private var timer: Timer?
    private var turning = false
    /// `began` was said and neither `ended` nor `cancelled` yet.
    private var live = false

    init(view: HomePagePillTouchView) {
        area = view
        super.init(target: nil, action: nil)
        cancelsTouchesInView = true
        delaysTouchesBegan = false
    }

    // Whatever else is under the touch waits until this lets it go.
    override func shouldBeRequiredToFail(by other: UIGestureRecognizer) -> Bool { true }
    override func canBePrevented(by other: UIGestureRecognizer) -> Bool { false }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard touch == nil, let first = touches.first, touches.count == 1, let area = area?.area else {
            // A second finger: the touch is not the pill's.
            for extra in touches { ignore(extra, for: event) }
            if touch != nil { finish(as: turning ? .cancelled : .failed) } else { state = .failed }
            return
        }
        touch = first
        start = first.location(in: nil)
        turning = false
        live = true
        PagerLog.note("wheel: touch at \(Int(start.x)),\(Int(start.y))")
        area.began()
        let timer = Timer(timeInterval: area.hold, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.rested() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func rested() {
        guard state == .possible, touch != nil, !turning else { return }
        turning = true
        PagerLog.note("wheel: held, turning")
        area?.area?.held()
        state = .began
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch, touches.contains(touch) else { return }
        let now = touch.location(in: nil)
        let dx = now.x - start.x, dy = now.y - start.y
        if !turning, hypot(dx, dy) > Self.slop {
            // A scroll or a swipe, not the pill's.
            PagerLog.note("wheel: moved \(Int(dx)),\(Int(dy)), let go")
            return finish(as: .failed)
        }
        area?.area?.moved(Double(dy))
        if turning { state = .changed }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch, touches.contains(touch) else { return }
        timer?.invalidate()
        live = false
        area?.area?.ended()
        // Held and let go, or a tap: either way the touch was the pill's.
        PagerLog.note("wheel: ended (\(turning ? "turn" : "tap"))")
        state = .ended
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let touch, touches.contains(touch) else { return }
        finish(as: turning ? .cancelled : .failed)
    }

    private func finish(as end: UIGestureRecognizer.State) {
        timer?.invalidate()
        if live {
            live = false
            area?.area?.cancelled()
        }
        state = end
    }

    override func reset() {
        super.reset()
        timer?.invalidate()
        timer = nil
        // Failed from outside (another recognizer won): nothing opens.
        if live {
            live = false
            area?.area?.cancelled()
        }
        touch = nil
        turning = false
    }
}
#endif

/// One flap of the split-flap board in outline, for the wheel: the board
/// preview's flap (`FlapBoardStill`, 20 by 30 with corners of 2) with the
/// split across its middle.
struct SplitFlapOutline: Shape {
    func path(in rect: CGRect) -> Path {
        let unit = rect.width / 20
        var path = Path(roundedRect: rect, cornerRadius: 2.6 * unit)
        path.move(to: CGPoint(x: rect.minX, y: rect.midY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        return path
    }
}
