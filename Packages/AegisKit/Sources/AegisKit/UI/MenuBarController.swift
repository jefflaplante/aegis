#if os(macOS)
import AegisCore
import AegisScene
import AppKit
import Combine
import SwiftUI

/// Aegis in the menu bar. A click opens a small conversation with the
/// assistant, without bringing the main window forward. A right-click (or
/// Control-click) opens a menu built for the moment: what needs attention,
/// what is running, what can be shown.
///
/// The app keeps running when its window is closed, so the menu bar item is
/// also how the assistant reaches the user then, and how the window comes
/// back.
@MainActor
public final class MenuBarController: NSObject {
    public static let shared = MenuBarController()

    private var item: NSStatusItem?
    private let popover = NSPopover()
    private weak var model: AppModel?
    private var watching: AnyCancellable?
    /// The icon in the menu bar now, and whether a look at it is due.
    private var shownIcon: MenuBarIcon?
    private var refreshDue = false
    private var reopen: (() -> Void)?

    /// Puts the item in the menu bar. Safe to call again: the window calls
    /// it each time it appears, and only the first call installs anything.
    /// `reopen` opens a new main window when none is left.
    public func install(model: AppModel, reopen: @escaping () -> Void) {
        self.reopen = reopen
        guard item == nil else { return }
        self.model = model

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.target = self
            button.action = #selector(clicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.toolTip = "Aegis: click to talk, right-click for more"
        }
        self.item = item

        popover.behavior = .transient
        popover.animates = true
        popover.contentSize = NSSize(width: 400, height: 460)
        popover.contentViewController = NSHostingController(
            rootView: MenuBarTalkView(model: model, open: { [weak self] in self?.showMainWindow() }))

        // The icon follows what is going on. objectWillChange fires before
        // the change, so look on the next turn of the run loop.
        // Back in front of the user: nothing is waiting any more. The app
        // becoming active covers a switch back to it; a window becoming key
        // covers one brought back from the Dock or another Space while the
        // app was already the active one.
        for name in [NSApplication.didBecomeActiveNotification, NSWindow.didBecomeKeyNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak model] _ in
                Task { @MainActor in model?.replySeen() }
            }
        }

        watching = model.objectWillChange
            .sink { [weak self] _ in self?.iconMayHaveChanged() }
        refreshIcon()
    }

    /// The model changes many times for one thing the user sees: one look
    /// at the icon covers all the changes of this turn of the main actor.
    private func iconMayHaveChanged() {
        guard !refreshDue else { return }
        refreshDue = true
        Task { @MainActor [weak self] in
            self?.refreshDue = false
            self?.refreshIcon()
        }
    }

    private func refreshIcon() {
        guard let button = item?.button, let model else { return }
        let icon = MenuBarIcon.showing(
            attention: model.attention.count, waiting: model.replyWaiting, busy: model.busy,
            online: model.connection == .online)
        // Nearly every change of the model leaves the icon as it is.
        guard icon != shownIcon else { return }
        shownIcon = icon
        button.image = NSImage(systemSymbolName: icon.symbol, accessibilityDescription: icon.label)
        button.image?.isTemplate = true
    }

    @objc private func clicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        let secondary = event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true
        if secondary { showMenu() } else { togglePopover(sender) }
    }

    private func togglePopover(_ button: NSStatusBarButton) {
        if popover.isShown {
            popover.performClose(nil)
            return
        }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        // Typing should go to the message box at once.
        NSApp.activate(ignoringOtherApps: true)
        popover.contentViewController?.view.window?.makeKey()
        model?.replySeen()
    }

    /// The main window, when there is one.
    private var mainWindow: NSWindow? {
        NSApp.windows.first {
            $0.canBecomeMain && !($0 is NSPanel) && $0.contentViewController != nil
                && $0 !== popover.contentViewController?.view.window
        }
    }

    /// Whether the user can see the main window right now: open, not
    /// minimized, on this Space and not wholly covered, in an app that is
    /// not hidden.
    var mainWindowInView: Bool {
        guard !NSApp.isHidden, let window = mainWindow else { return false }
        return window.isVisible && !window.isMiniaturized && window.isOnActiveSpace
            && window.occlusionState.contains(.visible)
    }

    /// The conversation under the menu bar item is open.
    var conversationOpen: Bool { popover.isShown }

    /// Opens the conversation under the menu bar item for a reply that
    /// arrived while the window was out of view. It does not take the
    /// keyboard: the user is doing something else, and a click in it is
    /// enough to answer.
    func showReply() {
        guard let button = item?.button, !popover.isShown else { return }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
    }

    /// Brings the main window forward, opening one when it was closed.
    public func showMainWindow() {
        popover.performClose(nil)
        NSApp.activate(ignoringOtherApps: true)
        if let main = mainWindow {
            if main.isMiniaturized { main.deminiaturize(nil) }
            main.makeKeyAndOrderFront(nil)
        } else {
            reopen?()
        }
    }

    // MARK: The menu

    private func showMenu() {
        guard let item, let model else { return }
        popover.performClose(nil)
        let menu = NSMenu()
        menu.autoenablesItems = false

        let header = NSMenuItem(title: "\(model.assistantName) · \(Self.connectionWord(model.connection))", action: nil, keyEquivalent: "")
        header.isEnabled = false
        menu.addItem(header)

        // What the assistant wants looked at.
        if !model.attention.isEmpty {
            menu.addItem(.separator())
            for entry in model.attention.prefix(5) {
                let id = entry.id
                let line = entry.title.count > 60 ? String(entry.title.prefix(59)) + "\u{2026}" : entry.title
                menu.addItem(ActionItem("\(entry.level == .critical ? "\u{203C} " : "")\(line)") { [weak self] in
                    self?.showMainWindow()
                    model.dismissAttention(id)
                })
            }
            menu.addItem(ActionItem("Dismiss All Notifications") { model.dismissAllAttention() })
        }

        menu.addItem(.separator())
        menu.addItem(ActionItem("Open Aegis") { [weak self] in self?.showMainWindow() })
        if model.busy {
            menu.addItem(ActionItem("Stop \(model.assistantName)\u{2019}s Current Work") { model.stop() })
        }
        if model.hasCanvas {
            menu.addItem(ActionItem(model.canvasPresented ? "Hide Canvas" : "Show Canvas") { [weak self] in
                model.toggleCanvas()
                self?.showMainWindow()
            })
        }
        if model.canAddThread {
            menu.addItem(ActionItem("New Thread") { [weak self] in
                model.newThread()
                self?.showMainWindow()
            })
        }

        menu.addItem(.separator())
        if model.connection != .online {
            menu.addItem(ActionItem("Reconnect") { model.reviveConnection() })
        }
        menu.addItem(ActionItem("Gateway Details\u{2026}") { [weak self] in
            model.statusSheet = .gateway
            self?.showMainWindow()
        })
        menu.addItem(ActionItem("Settings\u{2026}") { [weak self] in
            model.showSettings = true
            self?.showMainWindow()
        })
        menu.addItem(.separator())
        menu.addItem(ActionItem("Quit Aegis") { NSApp.terminate(nil) })

        // The usual way to give a status item a menu for one click only.
        item.menu = menu
        item.button?.performClick(nil)
        item.menu = nil
    }

    private static func connectionWord(_ state: ConnectionState) -> String {
        switch state {
        case .online: return "online"
        case .connecting: return "connecting"
        case .retrying: return "reconnecting"
        case .failed: return "not connected"
        case .idle: return "standby"
        }
    }
}

/// A menu item that runs a closure.
private final class ActionItem: NSMenuItem {
    private let run: () -> Void

    init(_ title: String, _ run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
        isEnabled = true
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("not used") }

    @objc private func fire() { run() }
}

/// What the menu bar item shows: the most pressing of something to look
/// at, a reply waiting, work running, and the connection.
struct MenuBarIcon: Equatable {
    var symbol: String
    var label: String

    static func showing(attention: Int, waiting: ReplyCue.Kind?, busy: Bool, online: Bool) -> MenuBarIcon {
        if attention > 0 {
            return MenuBarIcon(symbol: "bell.badge.fill", label: "Aegis, \(attention) to look at")
        }
        if let waiting {
            return waiting == .question
                ? MenuBarIcon(symbol: "questionmark.bubble.fill", label: "Aegis, waiting for your answer")
                : MenuBarIcon(symbol: "text.bubble.fill", label: "Aegis, replied")
        }
        if busy { return MenuBarIcon(symbol: "ellipsis.circle.fill", label: "Aegis, working") }
        if online { return MenuBarIcon(symbol: "shield.lefthalf.filled", label: "Aegis") }
        return MenuBarIcon(symbol: "shield.slash", label: "Aegis, not connected")
    }
}

/// The popover: the conversation on screen, with its message box and
/// microphone, at menu bar size.
private struct MenuBarTalkView: View {
    @ObservedObject var model: AppModel
    let open: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                HUDLabel(text: model.assistantName, color: Theme.accent, size: 11)
                if model.busy { HUDLabel(text: "working", color: Theme.info, size: 9) }
                Spacer()
                HUDButton(title: "Open Aegis", tint: Theme.dim) { open() }
            }
            if let top = model.attention.first {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(top.title)
                        .font(Theme.body(12))
                        .foregroundStyle(top.level == .critical ? Theme.crit : Theme.warn)
                        .lineLimit(2)
                    Spacer(minLength: 6)
                    PanelCloseMark(name: "notification") { model.dismissAttention(top.id) }
                }
            }
            // Built again at another text size, as the window is: fonts
            // are sized when a view is built.
            ChatView(model: model).id("\(model.activeThreadID)-\(RootView.buildIdentity(model))")
            if let notice = model.currentNotice {
                // The window's notices, here too while this is open.
                NoticeBar(notice: notice) { model.performNoticeAction(notice.id) }
            }
        }
        .padding(12)
        .frame(width: 400, height: 460)
        // Archive anyway, rename and the archive, asked here while open.
        .modifier(ThreadSyncChrome(model: model, host: .menuBar))
        .background(Theme.void)
        .modifier(DecisionHost())
        .environment(\.mediaFetch, MediaFetch(owner: model, load: model.mediaFetcher))
        .environment(\.sceneLinksEnabled, true)
        .preferredColorScheme(.dark)
    }
}
#endif
