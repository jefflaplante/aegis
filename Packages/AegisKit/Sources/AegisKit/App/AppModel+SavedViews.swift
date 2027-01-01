import AegisCore
import Foundation
import SwiftUI

/// A canvas view as a menu lists it (the View menu on the Mac reads these).
public struct SavedViewMenuItem: Identifiable, Equatable, Sendable {
    /// The view's name, which is also what opening it sends.
    public let id: String
    public let title: String
    /// 1 to 9 for the views the keyboard reaches (Control-Command-digit).
    public let number: Int?
}

/// Saved views on this device (see `SavedViewList` in AegisCore).
///
/// The gateway sends the whole list right behind the home snapshot that
/// answers the hello, and whenever it changes. The list is kept across a
/// reconnect until the new connection confirms or withdraws it, and dropped
/// for another gateway or token. Opening a canvas view sends
/// `surface_view_show` with the session of the thread on screen and a fresh
/// request id; a thread other than Main with no session gets one first,
/// and Main without a session key asks for a message first. The canvas arrives
/// as an ordinary `canvas.set`, which opens the canvas window, and the
/// answer (`surface_view_shown` or `error_response`) is matched by request
/// id. No agent turn runs. A gateway that never sends the list changes
/// nothing on screen.
extension AppModel {
    static let savedViewNoticeLifetime: TimeInterval = 4

    /// Whether saved views are offered (the Canvas button's picker): the gateway lists saved views,
    /// this is not a wall display, and the connection is not a household
    /// member's (saved views are the owner's).
    public var savedViewsAvailable: Bool { savedViews.supported && !kiosk && memberAccess.savedViews }

    /// Opens the picker of saved canvas views over the window. Not over
    /// Config or a status sheet.
    public func openSavedViewPicker() {
        guard savedViewsAvailable, !showSettings, statusSheet == nil else { return }
        savedViewPickerOpen = true
    }

    public func closeSavedViewPicker() {
        guard savedViewPickerOpen else { return }
        savedViewPickerOpen = false
    }

    /// The canvas views, in the gateway's order.
    public var savedViewMenu: [SavedViewMenuItem] {
        savedViews.canvas.enumerated().map { entry in
            SavedViewMenuItem(
                id: entry.element.name, title: entry.element.menuTitle,
                number: entry.offset < SavedViews.keyed ? entry.offset + 1 : nil)
        }
    }

    /// What the saved-view list says when there is no canvas view to open.
    public var savedViewsEmptyText: String {
        savedViews.emptyText(assistant: assistantName) ?? ""
    }

    /// Whether a view can be opened now: the menu is offered, there is a
    /// canvas view, the gateway is reachable (or this is the demo), and
    /// neither Config nor a sheet is open (like the page keys).
    public var savedViewKeysActive: Bool {
        savedViewsAvailable && !savedViews.canvas.isEmpty && !showSettings && statusSheet == nil
            && (demoMode || (connection == .online && gateway != nil))
    }

    /// Control-Command-1 to 9. A number with no view is ignored.
    public func openSavedView(number: Int) {
        guard let view = savedViews.canvas(number: number) else { return }
        openSavedView(view.name)
    }

    /// Opens a canvas view on the canvas of the thread on screen.
    public func openSavedView(_ name: String) {
        guard savedViewKeysActive, savedViews.canOpen(name) else { return }
        if demoMode {
            openDemoView(name)
            return
        }
        guard let thread = threads.first(where: { $0.id == activeThreadID }) else { return }
        switch SavedViews.target(
            sessionKey: thread.sessionKey, isMain: thread.id == Threads.mainID,
            online: connection == .online && gateway != nil
        ) {
        case .offline:
            showSavedViewNotice("Not connected to the gateway, so \u{201C}\(name)\u{201D} was not opened.")
        case .mainNeedsMessage:
            showSavedViewNotice(
                "Send a message in \(Threads.mainTitle) first, then open the view. \(Threads.mainTitle) has no session on the gateway yet.")
        case .session(let key):
            sendSavedView(name, sessionKey: key)
        case .needsSession:
            // The path a message in a new thread (not Main) takes: the
            // gateway makes the thread's session, and the view follows it.
            let threadID = thread.id
            savedViews.wait(thread: threadID, for: name)
            requestSession(for: threadID)
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(SavedViews.sessionWait * 1_000_000_000))
                guard let self, self.savedViews.sessionOverdue(thread: threadID, name: name) else { return }
                self.showSavedViewNotice(
                    "The gateway did not start a session for this thread in time, so \u{201C}\(name)\u{201D} was not opened.")
            }
        }
    }

    private func sendSavedView(_ name: String, sessionKey: String) {
        guard let gateway else { return }
        let requestID = SavedViews.newRequestID()
        guard savedViews.begin(name, sessionKey: sessionKey, requestID: requestID) else { return }
        Task { [weak self] in
            do {
                try await gateway.send(SurfaceViewShowOut(requestID: requestID, name: name, sessionKey: sessionKey))
            } catch {
                guard let self else { return }
                self.savedViews.expire(requestID: requestID)
                self.showSavedViewNotice("\u{201C}\(name)\u{201D} could not be sent to the gateway.")
                return
            }
            // A gateway from before wire revision 2 never answers: only
            // the id is forgotten.
            try? await Task.sleep(nanoseconds: UInt64(SavedViews.answerWindow * 1_000_000_000))
            self?.savedViews.expire(requestID: requestID)
        }
    }

    /// A thread's session was made (session_switch "created"): a view that
    /// was waiting for it goes out now.
    func savedViewSessionCreated(thread threadID: String, sessionKey: String) {
        guard let name = savedViews.sessionCreated(thread: threadID) else { return }
        sendSavedView(name, sessionKey: sessionKey)
    }

    // MARK: Frames

    /// A `surface_views` frame: the whole list.
    func handleSurfaceViews(_ frame: SurfaceViewsIn) {
        // The demo's views are not a gateway's.
        guard !demoMode else { return }
        savedViews.replace(with: frame.views)
    }

    /// Whether `frame` belongs to saved views and was handled here. An
    /// answer to one of this app's opens (by request id) never reaches a
    /// transcript or turn state; anything else is left alone.
    func savedViewsTake(_ frame: Inbound) -> Bool {
        switch frame {
        case .surfaceViews(let list):
            handleSurfaceViews(list)
            return true
        case .surfaceViewShown(let shown):
            // Ours, or one whose id was already forgotten: either way it
            // concerns saved views only.
            _ = savedViews.shown(shown)
            return true
        case .error(let error):
            guard let failure = savedViews.failed(error) else { return false }
            showSavedViewNotice(failure.notice)
            return true
        case .surfaceOp(let op):
            if op.scope == HomeBoard.slot, op.op == "snapshot" { helloAnswered() }
            return false
        case .sessionInfo:
            helloAnswered()
            return false
        default:
            return false
        }
    }

    /// The connection is up: the list must be confirmed again.
    func savedViewsCameOnline() {
        guard !demoMode else { return }
        savedViews.connected()
    }

    /// The connection dropped.
    func savedViewsWentOffline() {
        let lost = savedViews.connectionLost()
        if let name = lost.first {
            showSavedViewNotice("The connection dropped, so \u{201C}\(name)\u{201D} was not opened.")
        }
    }

    /// The hello's answer arrived: the list must follow within the grace.
    private func helloAnswered() {
        // Asked with every session report, about one a second while a turn
        // works: only a change is set, since setting it redraws the app.
        var answered = savedViews
        guard answered.helloAnswered(now: Date()) else { return }
        savedViews = answered
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(SavedViews.listGrace * 1_000_000_000))
            self?.savedViews.listOverdue()
        }
    }

    /// A short line at the bottom of the window; several in a row are
    /// shown one after another (AppModel+ThreadList).
    func showSavedViewNotice(_ text: String) {
        pushNotice(text)
    }

    /// The demo has no gateway: the canvas is set here, as the gateway's
    /// `canvas.set` would set it.
    private func openDemoView(_ name: String) {
        guard let canvas = SavedViewsDemo.canvas(for: name) else {
            showSavedViewNotice("\u{201C}\(name)\u{201D} has no canvas in the demo.")
            return
        }
        apply(SurfaceOp(op: "canvas.set", rev: surface.rev &+ 1, canvas: canvas))
    }
}
