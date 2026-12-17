import AegisCore
import SwiftUI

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
            ZStack(alignment: .topLeading) {
                dim(gap: gap)
                rim(centre)
                slot(centre)
                label(centre)
                icons(centre, edge: edge)
                titleAbove
                pill(edge: edge, y: centre.y)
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


    private func rim(_ centre: CGPoint) -> some View {
        Circle()
            .stroke(Theme.line, lineWidth: 1)
            .frame(width: HomePageWheel.radius * 2, height: HomePageWheel.radius * 2)
            .position(centre)
            .opacity(open ? 1 : 0)
            .animation(fade, value: open)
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

    private func icons(_ centre: CGPoint, edge: CGFloat) -> some View {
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
                .scaleEffect(open ? HomePageWheel.scale(of: index, rotation: wheel.rotation) : (reduceMotion ? 1 : 0.35))
                .opacity(open ? HomePageWheel.opacity(of: index, rotation: wheel.rotation) : 0)
                // Out of the pill and back into it.
                .position(open || reduceMotion ? onWheel : CGPoint(x: edge - 8, y: centre.y))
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
            .contentShape(Rectangle())
            .gesture(press)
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

    // MARK: Motion

    private var fade: Animation? {
        reduceMotion ? .easeOut(duration: 0.12) : .easeOut(duration: open ? 0.2 : 0.16)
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
            if let symbol = HomePageIcon.symbol(id: page.id, name: page.page.name) {
                Image(systemName: symbol)
                    .font(.system(size: 19, weight: .medium))
            } else {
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
