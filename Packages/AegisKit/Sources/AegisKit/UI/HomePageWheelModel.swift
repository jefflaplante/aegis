import AegisCore
import AegisScene
import SwiftUI

/// The page wheel's state (see `HomePageWheel` in AegisCore): closed,
/// being turned under a finger held on the pill (or two fingers scrolling
/// over it on a Mac), or open for a tap or a click.
///
/// The home screen holds one and does not watch it: the pill, the wheel and
/// the title above the tiles do, so turning the wheel draws those again and
/// not every tile.
@MainActor
final class HomePageWheelModel: ObservableObject {
    enum Mode: Equatable {
        case closed
        /// A finger is held on the pill: dragging turns, letting go opens
        /// the page in the slot.
        case turning
        /// Opened by a tap: the icons are buttons.
        case tapping
    }

    /// What lifting the finger off the pill came to.
    enum Release: Equatable {
        /// Held and let go: open this page (it may be the one in view).
        case picked(Int)
        /// Let go before the hold: the wheel was opened for a tap, or closed.
        case tapped
    }

    @Published private(set) var mode: Mode = .closed
    /// In pages: see `HomePageWheel`.
    @Published private(set) var rotation = 0.0
    /// A finger is on the pill.
    @Published private(set) var pressed = false

    /// How long a touch rests on the pill before the wheel comes out.
    var holdSeconds = 0.15
    /// The pause between the wheel settling on a page and folding away.
    var settleSeconds = 0.12
    var reduceMotion = false
    /// Felt each time another page comes to the slot.
    var tick: @MainActor () -> Void = { Haptics.wheelTick() }

    private(set) var count = 0
    private var start = 0
    private var drag = 0.0
    private var hold: Task<Void, Never>?
    private var closing: Task<Void, Never>?

    var isOpen: Bool { mode != .closed }
    /// The page in the slot.
    var selected: Int { HomePageWheel.selected(rotation: rotation, count: count) }

    // MARK: The pill

    /// A finger came down on the pill with page `current` (from 0) of
    /// `count` in view. With `timesHold` false the caller says when the
    /// touch has rested long enough, by calling `held()`: the pill's touch
    /// area on a phone does, as it must also decide the touch was not a
    /// scroll.
    func touchDown(current: Int, count: Int, timesHold: Bool = true) {
        guard !pressed, count > 1 else { return }
        closing?.cancel()
        self.count = count
        if mode == .closed { rotation = Double(min(max(current, 0), count - 1)) }
        start = selected
        drag = 0
        pressed = true
        hold?.cancel()
        guard timesHold else { return }
        hold = Task { [weak self, holdSeconds] in
            try? await Task.sleep(nanoseconds: UInt64(holdSeconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.held()
        }
    }

    /// The touch has rested long enough: the wheel is out and follows it.
    func held() {
        guard pressed, mode != .turning else { return }
        hold?.cancel()
        mode = .turning
        turn(to: HomePageWheel.rotation(start: start, drag: drag, count: count))
    }

    /// The finger is `points` below where it came down (above: negative).
    func dragged(_ points: Double) {
        guard pressed else { return }
        drag = points
        guard mode == .turning else { return }
        turn(to: HomePageWheel.rotation(start: start, drag: points, count: count))
    }

    /// The finger left the pill.
    @discardableResult
    func touchUp() -> Release {
        hold?.cancel()
        guard pressed else { return .tapped }
        pressed = false
        switch mode {
        case .turning:
            let page = selected
            settle(on: page)
            return .picked(page)
        case .closed:
            mode = .tapping
            return .tapped
        case .tapping:
            close()
            return .tapped
        }
    }

    /// The touch was taken away (a call, the app switcher): nothing opens.
    func touchCancelled() {
        hold?.cancel()
        guard pressed else { return }
        pressed = false
        if mode == .turning { close() }
    }

    // MARK: Open for a tap

    /// VoiceOver's way in, and a tap's: the wheel with page `current` in
    /// the slot, its icons buttons.
    func open(current: Int, count: Int) {
        guard count > 1 else { return }
        closing?.cancel()
        self.count = count
        rotation = Double(min(max(current, 0), count - 1))
        mode = .tapping
    }

    /// A page's icon was tapped: the wheel turns to it and folds away.
    func pick(_ index: Int) {
        guard mode == .tapping, index >= 0, index < count else { return }
        settle(on: index)
    }

    /// A drag across the open wheel turns it too, so every page of a long
    /// list can be brought round. Nothing opens until an icon is tapped.
    func scrubBegan() {
        guard mode == .tapping else { return }
        start = selected
    }

    func scrubbed(_ points: Double) {
        guard mode == .tapping else { return }
        turn(to: HomePageWheel.rotation(start: start, drag: points, count: count))
    }

    func scrubEnded() {
        guard mode == .tapping else { return }
        let page = Double(selected)
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.18)) { rotation = page }
    }

    func close() {
        closing?.cancel()
        hold?.cancel()
        pressed = false
        mode = .closed
    }

    // MARK: Scrolling (the Mac)

    /// Two fingers on the trackpad began to move up or down over the pill:
    /// the wheel is out and turns with them, as under a held finger, and
    /// lifting them opens the page in the slot (`scrollEnded`). Over a wheel
    /// already open for a click they turn it and open the page the same way.
    /// Returns false when the wheel is being turned some other way (a held
    /// click).
    @discardableResult
    func scrollBegan(current: Int, count: Int) -> Bool {
        guard count > 1, mode != .turning else { return false }
        closing?.cancel()
        hold?.cancel()
        if mode == .tapping {
            start = selected
            return true
        }
        self.count = count
        rotation = Double(min(max(current, 0), count - 1))
        start = selected
        pressed = true
        mode = .turning
        return true
    }

    /// The fingers have moved this far since the scroll began (down, or
    /// the content's way down with natural scrolling: positive). Turns the
    /// wheel as a drag of as many points would.
    func scrolled(_ points: Double) {
        guard mode != .closed else { return }
        turn(to: HomePageWheel.rotation(start: start, drag: points, count: count))
    }

    /// The fingers lifted: the page in the slot opens, however the wheel
    /// came out. No click is needed after a scroll.
    func scrollEnded() -> Release {
        guard mode != .closed else { return .tapped }
        pressed = false
        let page = selected
        settle(on: page)
        return .picked(page)
    }

    /// The scroll was taken away. One that brought the wheel out puts it
    /// away; one over a wheel open for a click leaves it open, on a page.
    func scrollCancelled() {
        if mode == .tapping { scrubEnded() } else { touchCancelled() }
    }

    /// One page round, for a click of a mouse's wheel or an arrow key: a
    /// closed wheel opens for a click first. Nothing opens until a page is
    /// clicked or Return is pressed (`pickSelected`).
    func step(_ by: Int, current: Int, count: Int) {
        guard by != 0 else { return }
        if mode == .closed { open(current: current, count: count) }
        guard mode == .tapping else { return }
        let before = selected
        let next = Double(min(max(before + by, 0), self.count - 1))
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.18)) { rotation = next }
        if selected != before { tick() }
    }

    /// Return on a wheel open for a click: the page in the slot, which the
    /// wheel settles on as for a click on it.
    func pickSelected() -> Int? {
        guard mode == .tapping else { return nil }
        let page = selected
        settle(on: page)
        return page
    }

    // MARK: Showing it without a touch

    /// The wheel as it is half way through a turn, for a picture of it
    /// (`--demo-wheel`). Not reachable by hand.
    func preview(current: Int, count: Int, turnedBy pages: Double) {
        guard count > 1 else { return }
        closing?.cancel()
        self.count = count
        start = min(max(current, 0), count - 1)
        pressed = true
        mode = .turning
        rotation = HomePageWheel.clamped(Double(start) + pages, count: count)
    }

    // MARK: -

    private func turn(to next: Double) {
        let before = selected
        rotation = next
        if selected != before { tick() }
    }

    /// The wheel comes to rest on a page, then folds back into the pill.
    private func settle(on page: Int) {
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.16)) { rotation = Double(page) }
        closing?.cancel()
        guard !reduceMotion, settleSeconds > 0 else { return mode = .closed }
        closing = Task { [weak self, settleSeconds] in
            try? await Task.sleep(nanoseconds: UInt64(settleSeconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.mode = .closed
        }
    }
}
