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

    /// Shift-Command-H, and the Household button. Nothing while Config or a
    /// status sheet covers the window, so notices are not marked read
    /// unseen.
    public func toggleHousehold() {
        guard householdAvailable || householdOpen, !showSettings, statusSheet == nil else { return }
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
            // Still unanswered: say so when someone waits on it.
            guard let self, let notice = self.household.expire(requestID: requestID) else { return }
            self.showSavedViewNotice(notice)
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
            guard let self, self.relayInbox.pendingMutes[requestID] != nil else { return }
            self.relayInbox.expire(requestID: requestID)
            self.showSavedViewNotice("No answer from the gateway; the mute may not have changed.")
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
        // A summary only: the text is someone else's and is shown in the
        // app, never read out or put on a lock screen.
        let summary = notice.summary
        AccessibilityNotification.Announcement(summary).post()
        guard !appInFront else { return }
        // Never the first notification permission prompt: a relay is
        // remote content. Without permission it is shown in the app only.
        Task { _ = await SystemNotifier.shared.post(title: summary, body: "Open Aegis to read it.", askPermission: false) }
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
        guard HouseholdRouting.owns(frame) else {
            switch frame {
            case .surfaceOp(let op):
                if op.scope == HomeBoard.slot, op.op == "snapshot" { householdHelloAnswered() }
            case .sessionInfo:
                householdHelloAnswered()
            default:
                break
            }
            return false
        }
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
        case .relayMutes(let mutes):
            guard !demoMode else { return true }
            relayInbox.applyMutes(mutes)
            return true
        case .error(let error):
            // A shared tile on a member's home screen is read-only: said on
            // the tile when the gateway names it and it is on screen.
            guard let notice = MemberHome.notice(for: error) else { return false }
            if let id = error.widgetID, homeTiles.contains(where: { $0.id == id }) {
                showTileNotice(notice, on: id)
            } else {
                showSavedViewNotice(notice)
            }
            return true
        default:
            return false
        }
    }

    /// A short note on one home tile; goes away by itself.
    func showTileNotice(_ text: String, on id: String) {
        tileNoticeTimers[id]?.cancel()
        withAnimation(.easeInOut(duration: 0.2)) { tileNotices[id] = text }
        AccessibilityNotification.Announcement(text).post()
        tileNoticeTimers[id] = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Self.savedViewNoticeLifetime * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            self.tileNoticeTimers.removeValue(forKey: id)
            withAnimation(.easeInOut(duration: 0.2)) { _ = self.tileNotices.removeValue(forKey: id) }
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
        // Asked with every session report, about one a second while a turn
        // works: only a change is set, since setting it redraws the app.
        var answered = household
        guard answered.helloAnswered(now: Date()) else { return }
        household = answered
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(HouseholdState.listGrace * 1_000_000_000))
            guard let self else { return }
            self.household.listOverdue()
            if !self.household.supported { self.householdOpen = false }
        }
    }

    /// `gateway_info`: who this connection acts for, at connect and again
    /// when a member's features change (contract item 4). A member's
    /// connection hides what a member cannot use at once; the owner's is
    /// as before. When the capabilities the app would now declare differ
    /// from what this connection's hello declared, it reconnects so the
    /// gateway hears them.
    func adoptAccess(_ info: GatewayInfo) {
        guard !demoMode else { return }
        let access = MemberAccess(info)
        let uploads = personalUploads
        learnRecords(info)
        defer {
            applyPersonalAccess()
            sendHeldPersonalRecords(before: uploads)
        }
        // The owner's threads follow the owner to a new token or address
        // (AppModel+Identity); that reloads everything and reconnects.
        if carryOwnerState(isMember: access.isMember) {
            memberAccess = access
            saveAccess()
            return
        }
        if access != memberAccess {
            let changes = access.changes(from: memberAccess)
            memberAccess = access
            if changes.resetSavedViews { savedViews.reset() }
            if changes.clearHome || !access.homeScreen { clearHome() }
            if changes.resetEntities { resetEntityStore() }
            if changes.dropAttachments { pendingAttachments.removeAll() }
            if changes.hideHousehold {
                household.reset()
                householdOpen = false
            }
        }
        saveAccess()
        if let declared = helloBox.value, declared != access.helloSignature {
            Task { @MainActor [weak self] in self?.connect() }
        }
    }

    /// Where speech is recognized and spoken on this connection: the stored
    /// choice, except that gateway voice falls back to the device where the
    /// connection may not use it. The stored choice is left as it is, for
    /// when the role changes back.
    var voiceInput: SpeechInputMode {
        VoicePolicy.effective(settings.voice.input, server: .server, device: .onDevice, access: memberAccess)
    }

    var voiceOutput: SpeechOutputMode {
        VoicePolicy.effective(settings.voice.output, server: .server, device: .onDevice, access: memberAccess)
    }

    /// Demo only (`--demo-member`): the app as a household member sees it,
    /// with a home screen of their own and the owner's shared tiles.
    public func loadDemoMember() {
        guard demoMode else { return }
        memberAccess = MemberAccess(principal: HouseholdDemo.member, features: HouseholdDemo.memberFeatures)
        applyPersonalAccess()
        savedViews.reset()
        var demoHome = SurfaceState()
        demoHome.apply(HouseholdDemo.memberHome(now: Date()))
        home = demoHome
        relayInbox = RelayInbox()
        relayInbox.receive(HouseholdDemo.ownerNotice, id: "demo-relay", now: Date().addingTimeInterval(-300))
        relayInbox.applyMutes(HouseholdDemo.mutes)
    }
}
