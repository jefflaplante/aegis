#if os(macOS)
import AegisDesign
import AegisFocus
import AegisScene
import AppKit
import Combine
import SwiftUI

/// The focus timer in the menu bar, an item of its own beside Aegis's. A
/// click opens the timer's face, a right-click (or Control-click) a menu.
/// It works with every window closed. When time is up a panel opens under
/// it (`FocusAnswerPanel`).
@MainActor
public final class FocusMenuBar: NSObject, NSPopoverDelegate {
    public static let shared = FocusMenuBar()

    private let focus = FocusModel.shared
    private var item: NSStatusItem?
    private var popover: NSPopover?
    private var outside: Any?
    private let answer = FocusAnswerPanel()
    private var watching: Set<AnyCancellable> = []
    private var ticking: Task<Void, Never>?
    private var shown: FocusStatusLook?
    private var showMain: (() -> Void)?

    /// Puts the item in the menu bar, once. `showMain` brings the main
    /// window forward.
    func install(showMain: @escaping () -> Void) {
        self.showMain = showMain
        guard watching.isEmpty else { return }
        FocusSetup.start()
        focus.onDone = { [weak self] timer in self?.timeIsUp(timer) }
        // Published before the change, so look on the next turn.
        focus.$timer.map { _ in () }.merge(with: focus.$settings.map { _ in () })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.changed() }
            .store(in: &watching)
        changed()
        // It ended while the app was not running.
        if focus.timer.isDone {
            Task { [weak self] in
                // The item has no place on the screen yet.
                try? await Task.sleep(for: .seconds(1))
                guard let self, self.focus.timer.isDone else { return }
                self.timeIsUp(self.focus.timer)
            }
        }
    }

    private func changed() {
        if focus.settings.showsInMenuBar { addItem() } else { removeItem() }
        if !focus.timer.isDone {
            answer.close()
            FocusNotes.remove()
        }
        refresh()
        tick()
    }

    private func addItem() {
        guard item == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.target = self
            button.action = #selector(clicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.toolTip = "Focus timer: click to open, right-click for more"
            button.imagePosition = .imageLeading
        }
        self.item = item
        shown = nil
    }

    private func removeItem() {
        popover?.performClose(nil)
        if let item { NSStatusBar.system.removeStatusItem(item) }
        item = nil
    }

    // MARK: What it shows

    /// Once a second, and only while the timer runs.
    private func tick() {
        ticking?.cancel()
        ticking = nil
        guard item != nil, let endsAt = focus.timer.endsAt else { return }
        ticking = Task { [weak self] in
            while let wait = FocusTick.delay(from: Date(), to: endsAt, every: 1) {
                try? await Task.sleep(
                    until: .now + .milliseconds(Int64((wait * 1000).rounded(.up))), tolerance: .milliseconds(20),
                    clock: .continuous)
                guard !Task.isCancelled else { return }
                self?.refresh()
            }
        }
    }

    private static let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)

    private func refresh() {
        guard let item, let button = item.button else { return }
        let look = FocusStatusLook(focus.timer, at: Date())
        guard look != shown else { return }
        if look.mark != shown?.mark || look.tint != shown?.tint { button.image = Self.image(look) }
        if look.widest != shown?.widest || shown == nil {
            item.length = Self.length(look)
        }
        button.attributedTitle = NSAttributedString(
            string: look.title.isEmpty ? "" : " " + look.title,
            attributes: [.font: Self.font, .foregroundColor: look.tint.map(Self.ink) ?? .labelColor])
        button.setAccessibilityLabel(look.label)
        shown = look
    }

    /// Fixed while a run lasts, so the items beside it stand still.
    static func length(_ look: FocusStatusLook) -> CGFloat {
        guard !look.widest.isEmpty else { return NSStatusItem.squareLength }
        let text = (" " + look.widest as NSString).size(withAttributes: [.font: font]).width
        return (16 + text + 14).rounded(.up)
    }

    /// The phase's colour as it is drawn on the bar: the theme's are made
    /// for a dark ground, so on a light bar they are darker.
    static func ink(_ tint: Color) -> NSColor {
        let bright = NSColor(tint)
        return NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua ? bright.blended(withFraction: 0.5, of: .black) ?? bright : bright
        }
    }

    static func image(_ look: FocusStatusLook) -> NSImage? {
        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        guard look.mark != .timer, let tint = look.tint.map(ink) else {
            let symbol = NSImage(systemSymbolName: "timer", accessibilityDescription: "Focus timer")?
                .withSymbolConfiguration(config)
            symbol?.isTemplate = true
            return symbol
        }
        let image = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { rect in
            let ring = rect.insetBy(dx: 2, dy: 2)
            let track = NSBezierPath(ovalIn: ring)
            track.lineWidth = 2
            tint.withAlphaComponent(0.3).setStroke()
            track.stroke()
            tint.set()
            func line(_ points: [CGPoint], width: CGFloat) {
                let path = NSBezierPath()
                path.lineWidth = width
                path.lineCapStyle = .round
                path.lineJoinStyle = .round
                path.move(to: points[0])
                points.dropFirst().forEach { path.line(to: $0) }
                path.stroke()
            }
            switch look.mark {
            case .timer: break
            case .done:
                track.stroke()
                tint.setStroke()
                track.stroke()
                line([CGPoint(x: 5.4, y: 8), CGPoint(x: 7.3, y: 6), CGPoint(x: 10.8, y: 10)], width: 1.5)
            case .ring(let steps, let paused):
                let arc = NSBezierPath()
                arc.lineWidth = 2
                arc.appendArc(
                    withCenter: CGPoint(x: rect.midX, y: rect.midY), radius: ring.width / 2, startAngle: 90,
                    endAngle: 90 - CGFloat(min(steps, 60)) * 6 + (steps >= 60 ? 0.01 : 0), clockwise: true)
                if steps > 0 { arc.stroke() }
                if paused {
                    line([CGPoint(x: 6.7, y: 6), CGPoint(x: 6.7, y: 10)], width: 1.4)
                    line([CGPoint(x: 9.3, y: 6), CGPoint(x: 9.3, y: 10)], width: 1.4)
                }
            }
            return true
        }
        image.isTemplate = false
        return image
    }

    // MARK: Clicks

    @objc private func clicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        let secondary = event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true
        if secondary { showMenu() } else { togglePopover(sender) }
    }

    private func togglePopover(_ button: NSStatusBarButton) {
        if let popover, popover.isShown {
            popover.performClose(nil)
            return
        }
        answer.close()
        let popover = NSPopover()
        popover.behavior = .transient
        popover.delegate = self
        popover.appearance = NSAppearance(named: .darkAqua)
        let page = NSViewController()
        page.view = FirstClickHost(rootView: FocusPopover(focus: focus) { [weak popover] size in
            if popover?.contentSize != size { popover?.contentSize = size }
        })
        popover.contentViewController = page
        popover.contentSize = page.view.fittingSize
        self.popover = popover
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        // Aegis is not brought forward: a look at the timer leaves the
        // user's window where it is. So a click elsewhere is in another
        // app, and has to be watched for.
        outside = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak popover] _ in
            Task { @MainActor in popover?.performClose(nil) }
        }
    }

    /// The face is let go with the popover: it draws only while open.
    public func popoverDidClose(_ notification: Notification) {
        if let outside { NSEvent.removeMonitor(outside) }
        outside = nil
        popover?.contentViewController = nil
        popover = nil
    }

    private func showMenu() {
        guard let item else { return }
        popover?.performClose(nil)
        let menu = NSMenu()
        menu.autoenablesItems = false
        for (title, enabled, run) in menuItems() {
            let entry = ActionItem(title, run)
            entry.isEnabled = enabled
            menu.addItem(entry)
        }
        menu.insertItem(.separator(), at: menu.numberOfItems - 1)
        item.menu = menu
        item.button?.performClick(nil)
        item.menu = nil
    }

    private func menuItems() -> [(String, Bool, () -> Void)] {
        let focus = self.focus, timer = focus.timer
        let start: String
        switch timer.state {
        case .ready: start = "Start"
        case .running: start = "Pause"
        case .paused: start = "Resume"
        case .done: start = FocusText.startTitle(timer.next)
        }
        return [
            (start, true, { focus.toggle() }),
            ("Reset", timer.isActive, { focus.reset() }),
            ("Skip to \(timer.next.name)", true, { focus.skip() }),
            ("Show Aegis", true, { [weak self] in self?.showMain?() }),
        ]
    }

    // MARK: Time is up

    /// Behind the lock screen nothing is drawn. The panel is there when the
    /// Mac is unlocked.
    private static var isLocked: Bool {
        (CGSessionCopyCurrentDictionary() as? [String: Any])?["CGSSessionScreenIsLocked"] as? Bool ?? false
    }

    private func timeIsUp(_ timer: FocusTimer) {
        // Found long after the end (the Mac was asleep, the app not
        // running), or another device's to ring: shown, without the sound.
        var fresh = false
        if case .done(let end) = timer.state { fresh = Date().timeIntervalSince(end) < 60 }
        if fresh, focus.rings, focus.settings.sound { FocusSetup.playEnd() }
        popover?.performClose(nil)

        let window = item?.button?.window
        let screen = window?.screen ?? NSScreen.main
        let place = FocusAnswerPlace.find(
            shown: item?.isVisible == true, item: window?.frame, screen: screen?.frame,
            drawn: window?.occlusionState.contains(.visible) == true,
            barAway: Self.isLocked || screen.map { $0.visibleFrame.maxY >= $0.frame.maxY } ?? false)
        if case .under(let top) = place, let screen {
            answer.show(focus: focus, under: top, screen: screen.frame)
        } else {
            Task {
                // Not allowed either: the panel, at the top right.
                guard await !FocusNotes.post(timer, after: nil, sound: false), self.focus.timer.isDone, let screen else { return }
                self.answer.show(
                    focus: self.focus, under: CGPoint(x: screen.frame.maxX, y: screen.visibleFrame.maxY), screen: screen.frame)
            }
        }
    }
}

/// Takes the first click though Aegis is not the app in front.
final class FirstClickHost<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private struct FocusPopover: View {
    let focus: FocusModel
    let resized: (CGSize) -> Void

    var body: some View {
        FocusFace(focus: focus)
            .padding(16)
            .frame(width: 340)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { resized($0) }
            // Under the popover's arrow too.
            .background(Theme.deep.padding(-20))
            .preferredColorScheme(.dark)
    }
}

// MARK: The panel

/// The panel that opens under the timer's item when time is up. It never
/// takes the keyboard or brings Aegis forward, is there on every space, over
/// full-screen windows too, and stays until it is answered.
@MainActor
final class FocusAnswerPanel {
    private var panel: NSPanel?

    private final class QuietPanel: NSPanel {
        override var canBecomeKey: Bool { false }
        override var canBecomeMain: Bool { false }
    }

    func show(focus: FocusModel, under top: CGPoint, screen: CGRect) {
        close()
        let host = FirstClickHost(rootView: FocusAnswerView(focus: focus))
        let size = host.fittingSize
        let panel = QuietPanel(
            contentRect: FocusAnswerPlace.frame(size: size, under: top, screen: screen),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.contentView = host
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.setAccessibilityTitle("Focus timer")
        panel.orderFrontRegardless()
        self.panel = panel
        // Nothing is focused, so it is said.
        NSAccessibility.post(element: panel, notification: .announcementRequested, userInfo: [
            .announcement: "Time is up. \(FocusText.doneTitle(focus.timer.phase)).",
            .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
    }

    func close() {
        panel?.orderOut(nil)
        panel = nil
    }
}

/// "TIME IS UP", what is over, and the three answers.
struct FocusAnswerView: View {
    @ObservedObject var focus: FocusModel

    var body: some View {
        let timer = focus.timer
        VStack(alignment: .leading, spacing: 14) {
            HUDLabel(text: "Time is up", color: timer.phase.tint, size: 11)
            HStack(spacing: 14) {
                FocusDoneRing(color: timer.phase.tint, size: 44)
                VStack(alignment: .leading, spacing: 3) {
                    Text(FocusText.doneTitle(timer.phase))
                        .font(Theme.heading(17))
                        .foregroundStyle(Theme.text)
                    Text(FocusText.doneLine(timer))
                        .font(Theme.body(13))
                        .foregroundStyle(Theme.dim)
                }
                Spacer(minLength: 0)
            }
            FocusDoneButtons(focus: focus)
        }
        .padding(16)
        .frame(width: 360)
        .fixedSize(horizontal: false, vertical: true)
        .background(ChamferedRect(cut: 12).fill(Theme.deep))
        .overlay(ChamferedRect(cut: 12).strokeBorder(timer.phase.tint.opacity(0.55), lineWidth: 1))
        .preferredColorScheme(.dark)
    }
}
#endif
