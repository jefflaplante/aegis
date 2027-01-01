import AegisCore
import AegisScene
import SwiftUI

// Sheets a plugin draws (`surface.sheet.v1`, AegisCore/ListSheet.swift): a
// tap on a row that carries `sheet`, or on a button that does
// (`surface.rich.v1`), asks the gateway for it, and the sheet is shown over
// the window until it is closed. One at a time. A row or a button of a
// sheet may open another, which takes its place.

extension AppModel {
    /// How long an answer is waited for before the sheet says so.
    static let sheetPatience: TimeInterval = 10

    /// Whether rows that carry `sheet` open it: the gateway takes row
    /// actions and said it opens sheets.
    var sheetsOffered: Bool {
        listActionsOffered && PluginSheet.available(supports: gatewaySupports)
    }

    /// The sheet's widget as the gateway last sent it.
    func sheetWidget(_ id: String?) -> SurfaceWidget? {
        guard let id else { return nil }
        return home.sheets.first { $0.id == id }
    }

    /// Whether buttons that carry `sheet` open it.
    var sheetButtonsOffered: Bool {
        listActionsOffered && PluginSheet.buttonsAvailable(supports: gatewaySupports)
    }

    /// Opens the sheet of one row. From a row of the sheet that is up,
    /// that sheet stays until the new one arrives.
    func openListSheet(_ key: ListRowKey, title: String) {
        guard sheetsOffered else { return }
        guard connection == .online, gateway != nil else {
            withAnimation(.easeInOut(duration: 0.2)) {
                listOutbox.note("Not connected. Nothing was opened", key: key, now: Date())
            }
            scheduleListExpiry()
            return
        }
        requestSheet(.row(key), title: title)
    }

    /// Opens the sheet of the button `actionID` on a tile, or on the sheet
    /// that is up.
    func openButtonSheet(widgetID: String, actionID: String, title: String) {
        guard sheetButtonsOffered else { return }
        guard connection == .online, gateway != nil else {
            showTileNotice("Not connected. Nothing was opened", on: widgetID)
            return
        }
        requestSheet(.button(widgetID: widgetID, actionID: actionID), title: title)
    }

    /// Asks the gateway for the sheet `origin` opens, and waits for it.
    private func requestSheet(_ origin: SheetOrigin, title: String) {
        guard let gateway else { return }
        let requestID = UUID().uuidString.lowercased()
        if var sheet = openSheet, let shown = sheet.sheetID, shown == origin.widgetID {
            sheet.next = OpenSheet.Pending(origin: origin, requestID: requestID, title: title)
            openSheet = sheet
        } else {
            if let old = openSheet?.sheetID { releaseSheet(old) }
            openSheet = OpenSheet(origin: origin, requestID: requestID, title: title)
        }
        sendSheetOpen(origin, requestID: requestID, over: gateway)
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Self.sheetPatience * 1_000_000_000))
            self?.handleSurfaceSheet(SurfaceSheetIn(requestID: requestID, ok: false, code: "no_answer"))
        }
    }

    private func sendSheetOpen(_ origin: SheetOrigin, requestID: String, over gateway: GatewayConnection) {
        perfSheetAsked(requestID)
        Task {
            try? await gateway.send(SurfaceSheetOpenOut(origin: origin, requestID: requestID)) {
                Perf.sheets.sent(requestID, now: Perf.registry.now())
            }
        }
    }

    /// The gateway's answer to `surface_sheet_open`.
    ///
    /// Nothing here is written inside `withAnimation`: the sheet's view
    /// animates what changed (`PluginSheetView`). A change said to be
    /// animated, right behind one that is not (`home`, with the contents),
    /// has the system bring the views up to date for the first before it
    /// takes the second, and it does so while the second is announced and
    /// not yet made. The sheet was then built as still waiting, and stood
    /// at "Opening..." until it was built again.
    func handleSurfaceSheet(_ frame: SurfaceSheetIn) {
        guard var sheet = openSheet, let waited = sheet.waiting(for: frame.requestID) else {
            // Nobody waits for it: the sheet was closed meanwhile.
            if frame.ok, let id = frame.sheetID, openSheet?.sheetID != id { releaseSheet(id) }
            return
        }
        perfSheetHandled(frame)
        guard frame.ok, let id = frame.sheetID else {
            let why = frame.code == "no_answer"
                ? "No answer from the gateway" : PluginSheet.reason(code: frame.code, message: frame.message)
            if sheet.next != nil, let shown = sheet.sheetID {
                // The sheet it was asked from stays, and says why.
                sheet.next = nil
                openSheet = sheet
                showTileNotice(why, on: shown)
            } else {
                sheet.failure = why
                openSheet = sheet
            }
            return
        }
        if let widget = frame.widget, sheetWidget(id) == nil {
            var next = home
            next.hold(sheet: widget, itemStates: frame.itemStates)
            home = next
        }
        let old = sheet.sheetID
        sheet.origin = waited.origin
        sheet.requestID = waited.requestID
        sheet.title = waited.title
        sheet.sheetID = id
        sheet.next = nil
        sheet.failure = nil
        openSheet = sheet
        if let old, old != id { releaseSheet(old) }
    }

    /// The user closed the sheet.
    func closeSheet() {
        guard let sheet = openSheet else { return }
        Perf.sheets.end(nil, .closed, now: Perf.registry.now())
        openSheet = nil
        if let id = sheet.sheetID { releaseSheet(id) }
    }

    /// Tells the gateway this device no longer shows a sheet, and forgets it.
    private func releaseSheet(_ id: String) {
        var next = home
        next.drop(sheet: id)
        home = next
        guard connection == .online, let gateway else { return }
        Task { try? await gateway.send(SurfaceSheetCloseOut(sheetID: id)) }
    }

    /// A home snapshot arrived. After a reconnect the gateway no longer
    /// holds this device's sheet: it is asked for again, from the row or
    /// button that opened it.
    func sheetAfterSnapshot() {
        guard var sheet = openSheet, let id = sheet.sheetID, sheetWidget(id) == nil else { return }
        guard sheetsOffered, connection == .online, let gateway else { return }
        let requestID = UUID().uuidString.lowercased()
        sheet.requestID = requestID
        sheet.sheetID = nil
        sheet.next = nil
        openSheet = sheet
        let origin = sheet.origin
        sendSheetOpen(origin, requestID: requestID, over: gateway)
    }
}
