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
/// The gateway sends the whole list after `client_hello` and whenever it
/// changes; it is kept across reconnects (the gateway sends it again after
/// the hello) and dropped for another gateway or token. Opening a canvas
/// view sends `surface_view_show` for the thread on screen; the canvas
/// arrives as an ordinary `canvas.set`, which opens the canvas window. No
/// agent turn runs. A gateway that never sends the list (one without saved
/// views) changes nothing on screen.
extension AppModel {
    static let savedViewNoticeLifetime: TimeInterval = 4

    /// Whether the gateway lists saved views at all; the Views menu is
    /// offered only then (with an explanation when the list is empty).
    public var savedViewsAvailable: Bool { savedViews.supported }

    /// The canvas views, in the gateway's order.
    public var savedViewMenu: [SavedViewMenuItem] {
        savedViews.canvas.enumerated().map { entry in
            SavedViewMenuItem(
                id: entry.element.name, title: entry.element.menuTitle,
                number: entry.offset < SavedViews.keyed ? entry.offset + 1 : nil)
        }
    }

    /// What the Views menu says when there are no canvas views.
    public var savedViewsEmptyText: String {
        "No saved views yet. Ask \(assistantName) to save a canvas as a view."
    }

    /// Whether a view can be opened now: there is one, the gateway is
    /// reachable (or this is the demo), and neither Config nor a sheet is
    /// open (like the page keys).
    public var savedViewKeysActive: Bool {
        !savedViews.canvas.isEmpty && !showSettings && statusSheet == nil
            && (demoMode || (connection == .online && gateway != nil))
    }

    /// Control-Command-1 to 9. A number with no view is ignored.
    public func openSavedView(number: Int) {
        guard let view = savedViews.canvas(number: number) else { return }
        openSavedView(view.name)
    }

    /// Opens a canvas view on the thread on screen.
    public func openSavedView(_ name: String) {
        guard savedViewKeysActive, savedViews.canvas.contains(where: { $0.name == name }) else { return }
        if demoMode {
            openDemoView(name)
            return
        }
        guard let gateway, let thread = threads.first(where: { $0.id == activeThreadID }) else { return }
        // An empty key is the connection's active session, which is the
        // main thread's. Another thread without a session of its own yet
        // would have the view land in the main thread's canvas.
        let key = thread.sessionKey ?? ""
        if key.isEmpty, thread.id != Threads.mainID {
            showSavedViewNotice("Send a message in this thread first, then open the view.")
            return
        }
        let sentAt = Date()
        guard savedViews.begin(name, sessionKey: key, now: sentAt) else { return }
        Task { [weak self] in
            do {
                try await gateway.send(SurfaceViewShowOut(name: name, sessionKey: key))
            } catch {
                guard let self else { return }
                self.savedViews.expire(sentAt: sentAt)
                self.showSavedViewNotice("The view could not be sent to the gateway.")
                return
            }
            // No answer in time: forget the show, so a later error is not
            // taken for its answer.
            try? await Task.sleep(nanoseconds: UInt64(SavedViews.answerWindow * 1_000_000_000))
            self?.savedViews.expire(sentAt: sentAt)
        }
    }

    /// A `surface_views` frame: the whole list.
    func handleSurfaceViews(_ frame: SurfaceViewsIn) {
        // The demo's views are not a gateway's.
        guard !demoMode else { return }
        savedViews.replace(with: frame.views)
    }

    /// Whether `error` is the gateway's answer to the view being opened.
    /// Then the view leaves the menu (a fresh list follows from the
    /// gateway), a short notice says so, and the error goes no further.
    func savedViewFailed(_ error: ErrorResponse) -> Bool {
        guard let failure = savedViews.failed(error, now: Date()) else { return false }
        showSavedViewNotice(SavedViews.failureText(failure))
        return true
    }

    func showSavedViewNotice(_ text: String) {
        savedViewNoticeTimer?.cancel()
        withAnimation(.easeInOut(duration: 0.2)) { savedViewNotice = text }
        savedViewNoticeTimer = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Self.savedViewNoticeLifetime * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            withAnimation(.easeInOut(duration: 0.2)) { self.savedViewNotice = nil }
        }
    }

    /// The demo has no gateway: the canvas is set here, as the gateway's
    /// `canvas.set` would set it.
    private func openDemoView(_ name: String) {
        guard let canvas = SavedViewsDemo.canvas(for: name) else {
            showSavedViewNotice(SavedViews.failureText(.notShown(name)))
            return
        }
        apply(SurfaceOp(op: "canvas.set", rev: surface.rev &+ 1, canvas: canvas))
    }
}
