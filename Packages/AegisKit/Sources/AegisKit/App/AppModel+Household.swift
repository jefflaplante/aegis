import AegisCore
import Accessibility
import Foundation
import SwiftUI
#if os(macOS)
import AppKit
#elseif os(iOS)
import UIKit
#endif

/// The household space and relay notices on this device (`HouseholdState`
/// and `RelayInbox` in AegisCore; frames in Household.swift).
///
/// The list arrives after the hello when the gateway offers the space to
/// this person and is confirmed again after every reconnect, as saved views
/// are; without it nothing is shown. Reading an item fetches it whole;
/// `shared_changed` asks for the list again (coalesced) and for the open
/// item. Deleting asks first in the view, then sends `shared_delete`. A
/// relay notice goes into an inbox kept in memory and a banner, and to the
/// system's notifications when the app is not in front; it is never put in
/// a conversation and nothing is sent because of it.
extension AppModel {
    /// How long `shared_changed` frames are gathered into one list request.
    static let householdRefreshDelay: TimeInterval = 0.4

    /// Whether the Household entry point is offered: the gateway listed the
    /// household space for this person, and this is not a wall display.
    public var householdAvailable: Bool {
        household.supported && memberAccess.householdSpace && !kiosk
    }

    /// Whether relay notices are shown (the banner and the inbox).
    public var relayAvailable: Bool {
        household.supported && memberAccess.relay && !kiosk
    }

    /// Shift-Command-H, and the Household button.
    public func toggleHousehold() {
        guard householdAvailable || householdOpen else { return }
        withAnimation(.easeInOut(duration: 0.2)) { householdOpen.toggle() }
        if householdOpen { relayInbox.markAllRead() } else { closeSharedItem() }
    }

    public func closeHousehold() {
        withAnimation(.easeInOut(duration: 0.2)) { householdOpen = false }
        closeSharedItem()
    }

    // MARK: Items

    /// Asks for the list again.
    public func refreshHousehold() {
        guard !demoMode, household.supported else { return }
        sendHousehold(.list) { SharedListOut(requestID: $0) }
    }

    /// Opens an item for reading and fetches it whole.
    public func openSharedItem(_ id: String) {
        guard household.openItem(id) else { return }
        guard !demoMode else {
            if let full = HouseholdDemo.item(id) { household.setOpen(full) }
            return
        }
        sendHousehold(.get(id)) { SharedGetOut(requestID: $0, itemID: id) }
    }

    public func closeSharedItem() {
        household.closeItem()
    }

    /// Deletes an item the person may change. The view asks first.
    public func deleteSharedItem(_ id: String) {
        guard household.canDelete(id) else { return }
        if demoMode {
            household.remove(id)
            return
        }
        guard connection == .online, gateway != nil else {
            showSavedViewNotice("Not connected to the gateway, so nothing was deleted.")
            return
        }
        sendHousehold(.delete(id)) { SharedDeleteOut(requestID: $0, itemID: id) }
    }

    private func sendHousehold<T: Encodable & Sendable>(
        _ request: HouseholdState.Request, frame: @escaping (String) -> T
    ) {
        guard let gateway else { return }
        let requestID = HouseholdState.newRequestID()
        household.begin(request, requestID: requestID)
        let message = frame(requestID)
        Task { [weak self] in
            do {
                try await gateway.send(message)
            } catch {
                self?.household.expire(requestID: requestID)
                return
            }
            try? await Task.sleep(nanoseconds: UInt64(HouseholdState.answerWindow * 1_000_000_000))
            self?.household.expire(requestID: requestID)
        }
    }

    private func scheduleHouseholdRefresh() {
        guard !householdRefreshPending else { return }
        householdRefreshPending = true
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Self.householdRefreshDelay * 1_000_000_000))
            guard let self else { return }
            self.householdRefreshPending = false
            self.refreshHousehold()
        }
    }

    private func apply(_ effects: HouseholdEffects) {
        if effects.refreshList { scheduleHouseholdRefresh() }
        for id in effects.fetch {
            sendHousehold(.get(id)) { SharedGetOut(requestID: $0, itemID: id) }
        }
        if let notice = effects.notice { showSavedViewNotice(notice) }
    }

    // MARK: Relay

    /// Mutes or unmutes relays from the sender of a notice.
    public func setRelayMuted(_ sender: String, muted: Bool) {
        let requestID = HouseholdState.newRequestID()
        if demoMode {
            guard relayInbox.beginMute(sender, muted: muted, requestID: requestID) != nil,
                  let outcome = relayInbox.received(SharedResultIn(requestID: requestID, ok: true))
            else { return }
            showSavedViewNotice(outcome.notice)
            return
        }
        guard connection == .online, let gateway,
              let frame = relayInbox.beginMute(sender, muted: muted, requestID: requestID)
        else { return }
        Task { [weak self] in
            do {
                try await gateway.send(frame)
            } catch {
                self?.relayInbox.expire(requestID: requestID)
                self?.showSavedViewNotice("Not connected to the gateway, so nothing was changed.")
                return
            }
            try? await Task.sleep(nanoseconds: UInt64(HouseholdState.answerWindow * 1_000_000_000))
            self?.relayInbox.expire(requestID: requestID)
        }
    }

    /// The banner's close: the notice stays in the inbox, read.
    public func dismissRelayBanner(_ id: String) {
        withAnimation(.easeInOut(duration: 0.2)) { relayInbox.markRead(id) }
    }

    /// Takes a notice out of the inbox.
    public func removeRelayNotice(_ id: String) {
        withAnimation(.easeInOut(duration: 0.2)) { relayInbox.remove(id) }
    }

    private func receiveRelay(_ frame: RelayNoticeIn) {
        guard memberAccess.relay, let notice = relayInbox.receive(frame) else { return }
        // A wall display is not a person's: the message waits in the
        // inbox, which a wall display does not show, and is not announced.
        guard !kiosk else {
            relayInbox.markRead(notice.id)
            return
        }
        if householdOpen { relayInbox.markRead(notice.id) }
        AccessibilityNotification.Announcement("\(notice.heading): \(notice.text)").post()
        guard !appInFront else { return }
        let title = notice.heading
        let body = notice.text
        Task { _ = await SystemNotifier.shared.post(title: title, body: body) }
    }

    private var appInFront: Bool {
        #if os(macOS)
        return NSApp.isActive
        #elseif os(iOS)
        return UIApplication.shared.applicationState == .active
        #else
        return true
        #endif
    }

    // MARK: Frames and the connection

    /// Whether `frame` belongs to the household space or the member's home
    /// screen and was handled here. Nothing here reaches a transcript.
    func householdTake(_ frame: Inbound) -> Bool {
        switch frame {
        case .sharedItems(let items):
            guard !demoMode else { return true }
            household.received(items)
            return true
        case .sharedItem(let item):
            household.received(item)
            return true
        case .sharedResult(let result):
            if let outcome = relayInbox.received(result) {
                showSavedViewNotice(outcome.notice)
            } else if let effects = household.received(result) {
                apply(effects)
            }
            return true
        case .sharedChanged(let change):
            apply(household.changed(change))
            return true
        case .relayNotice(let notice):
            receiveRelay(notice)
            return true
        case .error(let error):
            // A shared tile on a member's home screen is read-only.
            guard let notice = MemberHome.notice(for: error) else { return false }
            showSavedViewNotice(notice)
            return true
        case .surfaceOp(let op):
            if op.scope == HomeBoard.slot, op.op == "snapshot" { householdHelloAnswered() }
            return false
        case .sessionInfo:
            householdHelloAnswered()
            return false
        default:
            return false
        }
    }

    /// The connection is up: the list must be confirmed again.
    func householdCameOnline() {
        guard !demoMode else { return }
        household.connected()
    }

    func householdWentOffline() {
        guard !demoMode else { return }
        household.connectionLost()
        relayInbox.connectionLost()
    }

    private func householdHelloAnswered() {
        guard household.helloAnswered(now: Date()) else { return }
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(HouseholdState.listGrace * 1_000_000_000))
            guard let self else { return }
            self.household.listOverdue()
            if !self.household.supported { self.householdOpen = false }
        }
    }

    /// `gateway_info`: who this connection acts for. A member's connection
    /// hides what a member cannot use; the owner's is as before.
    func adoptAccess(_ info: GatewayInfo) {
        let access = MemberAccess(info)
        guard !demoMode, access != memberAccess else { return }
        memberAccess = access
        if !access.savedViews { savedViews.reset() }
        if !access.homeScreen { clearHome() }
        if !access.entities { resetEntityStore() }
        if !access.imageAttachments { pendingAttachments.removeAll() }
    }
}
