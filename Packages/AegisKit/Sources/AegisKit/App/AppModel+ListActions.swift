import AegisCore
import AegisScene
import SwiftUI

// Actions on the rows of lists on the gateway's home tiles
// (`surface.list.v1`, ListLive.swift). A swipe is sent to the gateway and
// shown at once; from its answer on, the gateway's word about the row is
// what is drawn. Nothing here runs in the demo, whose lists change on this
// device only.

extension AppModel {
    /// Whether rows of home tile lists offer their actions: the gateway
    /// said it takes them. Stays true while the connection is down, when a
    /// swipe springs back with a word about why.
    var listActionsOffered: Bool {
        !demoMode && memberAccess.tileActions && gatewaySupports?.contains(Capability.surfaceListV1) == true
    }

    /// What a list on a home tile needs to draw and run its rows' actions.
    func listLive(widgetID: String) -> SceneListLive {
        SceneListLive(
            states: { [home, listOutbox] nodeID in
                listOutbox.states(widgetID: widgetID, nodeID: nodeID, gateway: home.itemStates)
            },
            undoable: { [listOutbox] nodeID in
                listOutbox.undoable(widgetID: widgetID, nodeID: nodeID, now: Date())
            },
            notice: { [listOutbox] nodeID in
                guard let notice = listOutbox.notice, notice.key.widgetID == widgetID, notice.key.nodeID == nodeID
                else { return nil }
                return notice.text
            },
            run: { [weak self] nodeID, item, action, option, text, form in
                self?.runListAction(
                    ListRowKey(widgetID: widgetID, nodeID: nodeID, itemID: item.id), item: item, action: action,
                    option: option, text: text, form: form)
            },
            board: { [weak self] nodeID, action, text, align, form in
                self?.sendBoardAction(
                    widgetID: widgetID, nodeID: nodeID, action: action, text: text, align: align, form: form) ?? false
            },
            boardSending: { [listOutbox] nodeID in listOutbox.boardSending(widgetID: widgetID, nodeID: nodeID) },
            compose: { [weak self] nodeID, text in
                self?.sendListCompose(widgetID: widgetID, nodeID: nodeID, text: text) ?? false
            },
            composing: { [listOutbox] nodeID in listOutbox.composing(widgetID: widgetID, nodeID: nodeID) },
            undo: { [weak self] opID in self?.undoListAction(opID: opID) },
            openSheet: sheetsOffered
                ? { [weak self] nodeID, item in
                    self?.openListSheet(
                        ListRowKey(widgetID: widgetID, nodeID: nodeID, itemID: item.id), title: item.title)
                }
                : nil,
            openButtonSheet: sheetButtonsOffered
                ? { [weak self] actionID, title in
                    self?.openButtonSheet(widgetID: widgetID, actionID: actionID, title: title)
                }
                : nil,
            askApproval: { [weak self] nodeID, item, action in
                self?.askListApproval(ListRowKey(widgetID: widgetID, nodeID: nodeID, itemID: item.id), action: action)
            })
    }

    /// Asks the assistant, in Main, to put the tile again: that is what
    /// raises the prompt to approve a chain, which a swipe never does.
    func askListApproval(_ key: ListRowKey, action: ListAction) {
        let title = home.widgets.first { $0.id == key.widgetID }?.title ?? ""
        let text = ListOutbox.approvalRequest(tileTitle: title, tileID: key.widgetID, action: action.label)
        var sent = false
        withThread(Threads.mainID) { sent = send(text, source: .tile, requestID: nil) }
        withAnimation(.easeInOut(duration: 0.2)) {
            if sent {
                listOutbox.approvalAsked(for: key)
                listOutbox.note("Asked in Main. Approve the prompt there, then swipe again", key: key, now: Date())
            } else {
                listOutbox.note("Not connected. Nothing was sent", key: key, now: Date())
            }
        }
        scheduleListExpiry()
    }

    /// Sends one action on one row. Offline nothing is sent or shown as
    /// done: the row stays as it is and the list says why.
    func runListAction(
        _ key: ListRowKey, item: ListItem, action: ListAction, option: Int? = nil, text: String? = nil,
        form: [String: String]? = nil
    ) {
        guard listActionsOffered else { return }
        guard connection == .online, let gateway else {
            withAnimation(.easeInOut(duration: 0.2)) {
                listOutbox.note("Not connected. Nothing was sent", key: key, now: Date())
            }
            scheduleListExpiry()
            return
        }
        var frame: SurfaceItemActionOut?
        withAnimation(.easeInOut(duration: 0.25)) {
            frame = listOutbox.begin(
                opID: UUID().uuidString.lowercased(), key: key, action: action, itemTitle: item.title, option: option,
                text: text, form: form)
        }
        guard let frame else { return }
        Task { try? await gateway.send(frame) }
    }

    /// Sends a line typed into a list's compose line. False when nothing
    /// was sent (offline, or nothing left of the text): the field keeps
    /// what was typed.
    func sendListCompose(widgetID: String, nodeID: String, text: String) -> Bool {
        let key = ListRowKey(widgetID: widgetID, nodeID: nodeID, itemID: ListInput.composeItemID)
        guard listActionsOffered else { return false }
        guard let line = ListInput.clean(text) else {
            withAnimation(.easeInOut(duration: 0.2)) {
                listOutbox.note(SurfaceItemResultIn.reason(code: "bad_input"), key: key, now: Date())
            }
            scheduleListExpiry()
            return false
        }
        guard connection == .online, let gateway else {
            withAnimation(.easeInOut(duration: 0.2)) {
                listOutbox.note("Not connected. Nothing was sent", key: key, now: Date())
            }
            scheduleListExpiry()
            return false
        }
        var frame: SurfaceComposeOut?
        withAnimation(.easeInOut(duration: 0.2)) {
            frame = listOutbox.compose(
                opID: UUID().uuidString.lowercased(), widgetID: widgetID, nodeID: nodeID, text: line)
        }
        guard let frame else { return false }
        Task { try? await gateway.send(frame) }
        return true
    }

    /// Sends a press of a button under a board's compose field. False
    /// when nothing was sent: the field keeps what was typed either way,
    /// until the plugin says its draft changed.
    func sendBoardAction(
        widgetID: String, nodeID: String, action: FlapComposeSpec.Action, text: String?, align: FlapAlign,
        form: [String: String]?
    ) -> Bool {
        let key = ListRowKey(widgetID: widgetID, nodeID: nodeID, itemID: ListInput.composeItemID)
        guard listActionsOffered else { return false }
        guard connection == .online, let gateway else {
            withAnimation(.easeInOut(duration: 0.2)) {
                listOutbox.note("Not connected. Nothing was sent", key: key, now: Date())
            }
            scheduleListExpiry()
            return false
        }
        var frame: SurfaceBoardActionOut?
        withAnimation(.easeInOut(duration: 0.2)) {
            frame = listOutbox.board(
                opID: UUID().uuidString.lowercased(), widgetID: widgetID, nodeID: nodeID, action: action.id,
                label: action.label, text: text, align: align, form: form)
        }
        guard let frame else { return false }
        Task { try? await gateway.send(frame) }
        return true
    }

    // MARK: Buttons that call a plugin's tool

    /// The answer to a tap on a plugin tile's button: the button stops
    /// being busy, and a refusal is said on its tile.
    func pluginButtonTake(_ frame: Inbound) -> Bool {
        switch frame {
        case .surfaceAck(let ack):
            guard let tap = pluginButtons.finish(requestID: ack.requestID) else { return false }
            FormDrafts.shared.done(PluginButtons.key(widgetID: tap.widgetID, actionID: tap.actionID))
            sliderAnswered(tap)
            return true
        case .error(let error):
            guard let tap = pluginButtons.finish(requestID: error.requestID) else { return false }
            FormDrafts.shared.refused(PluginButtons.key(widgetID: tap.widgetID, actionID: tap.actionID))
            showTileNotice(error.message.isEmpty ? "It did not go through" : error.message, on: tap.widgetID)
            sliderAnswered(tap)
            return true
        default:
            return false
        }
    }

    /// Lets go of a button whose tap was never answered.
    func schedulePluginButtonExpiry() {
        pluginButtonExpiry?.cancel()
        guard !pluginButtons.waiting.isEmpty else { return }
        pluginButtonExpiry = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64((PluginButtons.patience + 0.5) * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            self.pluginButtons.expire(now: Date())
            self.slidersExpired()
            self.schedulePluginButtonExpiry()
        }
    }

    func undoListAction(opID: String) {
        guard connection == .online, let gateway else { return }
        withAnimation(.easeInOut(duration: 0.2)) { listOutbox.undoRequested(opID: opID) }
        Task { try? await gateway.send(SurfaceItemUndoOut(opID: opID)) }
    }

    func handleSurfaceItemResult(_ result: SurfaceItemResultIn) {
        withAnimation(.easeInOut(duration: 0.25)) { listOutbox.apply(result, now: Date()) }
        scheduleListExpiry()
    }

    /// A home op was applied: the gateway's word replaces this device's
    /// guesses, and after a snapshot (a reconnect, a resync) every action
    /// it never answered is sent again under the same id.
    func listStatesChanged(by op: SurfaceOp) {
        if op.op == "snapshot" { sheetAfterSnapshot() }
        guard !listOutbox.sent.isEmpty else { return }
        switch op.op {
        case "item.state":
            if let widgetID = op.widgetID, let nodeID = op.nodeID, let itemID = op.itemID {
                listOutbox.gatewaySpoke(of: ListRowKey(widgetID: widgetID, nodeID: nodeID, itemID: itemID))
            }
        case "widget.put":
            if let id = op.widget?.id { listOutbox.gatewaySent(widgetID: id) }
        case "snapshot":
            listOutbox.gatewaySent(widgetID: nil)
            let again = listOutbox.unanswered()
            guard !again.isEmpty, connection == .online, let gateway else { return }
            Task { for frame in again { try? await gateway.send(frame) } }
        default:
            break
        }
    }

    /// Wakes when the next undo window or notice runs out.
    func scheduleListExpiry() {
        listExpiry?.cancel()
        guard let next = listOutbox.nextExpiry() else { return }
        let wait = max(0.05, next.timeIntervalSinceNow)
        listExpiry = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            withAnimation(.easeInOut(duration: 0.2)) { self.listOutbox.expire(now: Date()) }
            self.scheduleListExpiry()
        }
    }
}
