import AegisCore
import AegisDesign
import AegisScene
import SwiftUI

// The household space and relay notices (AppModel+Household). Everything
// shown here was written by a person in the household: it is drawn with
// `Text(verbatim:)` after `HouseholdText` cleaned it, so no Markdown, link
// or HTML in it is interpreted and nothing in it can be opened.

/// The Household control in the home screen's header, beside Views. It
/// says how many relayed messages have not been read.
struct HouseholdButton: View {
    @ObservedObject var model: AppModel

    var body: some View {
        let unread = model.relayAvailable ? model.relayInbox.unreadCount : 0
        HUDButton(title: unread > 0 ? "Household (\(unread))" : "Household", tint: unread > 0 ? Theme.ok : Theme.accent) {
            model.toggleHousehold()
        }
        .fixedSize()
        .help("Household notes, lists and messages (Shift-Command-H)")
        .accessibilityLabel(unread > 0 ? "Household, \(unread) unread messages" : "Household")
    }
}

/// The household space laid over the window, like the gateway details: the
/// notes and lists shared with this person, one of them open for reading,
/// and the relayed messages of this session.
struct HouseholdSheetView: View {
    @ObservedObject var model: AppModel
    /// The item whose Delete was tapped once: a second tap deletes.
    @State private var confirmingDelete: String?

    var body: some View {
        ZStack {
            Theme.void.opacity(0.82).ignoresSafeArea()
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 10) {
                        HUDLabel(text: "Household", color: Theme.accent, size: 12)
                        Spacer()
                        if model.household.open == nil {
                            HUDButton(title: "Refresh", tint: Theme.dim, enabled: model.connection == .online) {
                                model.refreshHousehold()
                            }
                            .fixedSize()
                        }
                        HUDButton(title: "Close", tint: Theme.dim) { model.closeHousehold() }
                            .fixedSize()
                    }
                    if let item = model.household.open {
                        detail(item)
                    } else {
                        itemList
                        if model.relayAvailable {
                            messages
                            mutedSenders
                        }
                    }
                }
                .padding(20)
                .frame(maxWidth: 560)
                .contentShape(Rectangle())
                .onTapGesture {}
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                .onTapGesture { model.closeHousehold() }
            }
            .swipeBack(isEnabled: model.household.open != nil, closeItem)
            // Escape goes back from an item, then closes.
            .background(
                Button("Close") {
                    if model.household.open != nil { model.closeSharedItem() } else { model.closeHousehold() }
                }
                .keyboardShortcut(.cancelAction)
                .opacity(0)
                .frame(width: 0, height: 0)
                .accessibilityHidden(true))
        }
        .transition(.opacity)
    }

    // MARK: The list

    @ViewBuilder
    private var itemList: some View {
        let items = model.household.items ?? []
        HUDPanel(title: "Shared with you", trailing: items.isEmpty ? nil : "\(items.count)") {
            if items.isEmpty {
                Text(verbatim: "Nothing is shared with you yet. Ask \(model.assistantName) to add a note or a list to the household space.")
                    .font(Theme.body(12))
                    .foregroundStyle(Theme.dim)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                TimelineView(.everyMinute) { context in
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(items) { item in
                            row(item, now: context.date)
                        }
                    }
                }
            }
        }
    }

    private func row(_ item: SharedItem, now: Date) -> some View {
        let title = HouseholdState.displayTitle(item)
        let byline = HouseholdState.byline(item, now: now)
        let preview = item.isNote ? HouseholdText.preview(item.body) : ""
        return Button { model.openSharedItem(item.id) } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: item.isList ? "checklist" : "note.text")
                    .font(.system(size: Theme.scaled(13)))
                    .foregroundStyle(Theme.accent)
                    .frame(width: Theme.scaled(18))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(verbatim: title)
                            .font(Theme.body(14))
                            .fontWeight(.semibold)
                            .foregroundStyle(Theme.text)
                            .lineLimit(2)
                        if item.pinned { HUDLabel(text: "pinned", color: Theme.faint, size: 8) }
                    }
                    Text(verbatim: byline)
                        .font(Theme.body(11))
                        .foregroundStyle(Theme.dim)
                        .lineLimit(TextSize.lines)
                    if !preview.isEmpty {
                        Text(verbatim: preview)
                            .font(Theme.body(12))
                            .foregroundStyle(Theme.text.opacity(0.75))
                            .lineLimit(2)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: Theme.minTarget, alignment: .leading)
            .background(ChamferedRect(cut: 7).fill(Theme.accent.opacity(0.04)))
            .overlay(ChamferedRect(cut: 7).strokeBorder(Theme.line, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(item.isList ? "List" : "Note"): \(title). \(byline)")
        .accessibilityHint("Opens it")
        .accessibilityAddTraits(.isButton)
    }

    // MARK: One item

    private func closeItem() {
        confirmingDelete = nil
        model.closeSharedItem()
    }

    private func detail(_ item: SharedItem) -> some View {
        let title = HouseholdState.displayTitle(item)
        let audience = item.audienceNames.map { HouseholdText.line($0, limit: 40) }.filter { !$0.isEmpty }
        return HUDPanel(title: item.isList ? "List" : "Note") {
            VStack(alignment: .leading, spacing: 10) {
                Text(verbatim: title)
                    .font(Theme.heading(17))
                    .foregroundStyle(Theme.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                TimelineView(.everyMinute) { context in
                    Text(verbatim: HouseholdState.byline(item, now: context.date))
                        .font(Theme.body(11))
                        .foregroundStyle(Theme.dim)
                }
                if !audience.isEmpty {
                    Text(verbatim: "Shared with " + audience.joined(separator: ", "))
                        .font(Theme.body(11))
                        .foregroundStyle(Theme.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if item.isList {
                    entries(item)
                } else {
                    Text(verbatim: HouseholdText.block(item.body))
                        .font(Theme.body(13))
                        .foregroundStyle(Theme.text)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    if item.truncated {
                        HUDLabel(text: "loading the rest", color: Theme.faint, size: 9)
                    }
                }
                HStack(spacing: 10) {
                    HUDButton(title: "Back", tint: Theme.dim, action: closeItem)
                    .fixedSize()
                    Spacer(minLength: 0)
                    if model.household.canDelete(item.id) {
                        deleteButton(item, title: title)
                    } else if model.household.deleting.contains(item.id) {
                        HUDLabel(text: "deleting", color: Theme.faint, size: 9)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func entries(_ item: SharedItem) -> some View {
        if item.entries.isEmpty {
            Text(verbatim: item.entriesShown == 0 ? "This list is empty." : "Loading \(item.entriesShown) entries\u{2026}")
                .font(Theme.body(12))
                .foregroundStyle(Theme.dim)
        } else {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(item.entries) { entry in
                    let text = HouseholdState.displayTitle(entry)
                    HStack(alignment: .firstTextBaseline, spacing: 9) {
                        // Read-only: entries are ticked by asking the
                        // assistant, not here.
                        Image(systemName: entry.checked ? "checkmark.square.fill" : "square")
                            .font(.system(size: Theme.scaled(13)))
                            .foregroundStyle(entry.checked ? Theme.ok : Theme.faint)
                            .accessibilityHidden(true)
                        Text(verbatim: text)
                            .font(Theme.body(13))
                            .strikethrough(entry.checked, color: Theme.dim)
                            .foregroundStyle(entry.checked ? Theme.dim : Theme.text)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(entry.checked ? "Done: \(text)" : "Not done: \(text)")
                }
            }
        }
    }

    private func deleteButton(_ item: SharedItem, title: String) -> some View {
        let armed = confirmingDelete == item.id
        return HUDButton(title: armed ? "Delete \u{201C}\(HouseholdText.line(title, limit: 24))\u{201D}?" : "Delete", tint: Theme.crit, prominent: armed) {
            guard armed else {
                confirmingDelete = item.id
                Task {
                    try? await Task.sleep(nanoseconds: 4_000_000_000)
                    if confirmingDelete == item.id { confirmingDelete = nil }
                }
                return
            }
            confirmingDelete = nil
            model.deleteSharedItem(item.id)
        }
        .fixedSize()
        .accessibilityHint(armed ? "Deletes it for everyone it is shared with" : "Asks to confirm")
    }

    // MARK: Muted senders

    /// The gateway's list of muted senders, with Unmute. A gateway that does
    /// not send the list gets a hint instead: the assistant can list and
    /// unmute (Relay `mutes`, `unmute`).
    @ViewBuilder
    private var mutedSenders: some View {
        if let muted = model.relayInbox.mutedList {
            if !muted.isEmpty {
                HUDPanel(title: "Muted senders", trailing: "\(muted.count)", tint: Theme.dim) {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(muted) { entry in
                            let name = HouseholdText.line(entry.name, limit: 40)
                            HStack(spacing: 10) {
                                Text(verbatim: name.isEmpty ? "Someone in the household" : name)
                                    .font(Theme.body(13))
                                    .foregroundStyle(Theme.text)
                                    .lineLimit(1)
                                Spacer(minLength: 8)
                                HUDButton(
                                    title: "Unmute", tint: Theme.dim,
                                    enabled: !model.relayInbox.isChangingMute(entry.sender)
                                ) {
                                    model.setRelayMuted(entry.sender, muted: false)
                                }
                                .fixedSize()
                                .accessibilityLabel("Unmute \(name.isEmpty ? "this sender" : name)")
                            }
                        }
                    }
                }
            }
        } else {
            Text(verbatim: "Muted someone from another device? Ask \(model.assistantName) to list your muted senders or unmute one.")
                .font(Theme.body(11))
                .foregroundStyle(Theme.faint)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Relayed messages

    private var messages: some View {
        let notices = model.relayInbox.notices
        return HUDPanel(title: "Messages", trailing: notices.isEmpty ? nil : "\(notices.count)", tint: Theme.ok) {
            if notices.isEmpty {
                Text(verbatim: "Messages someone in the household asks their assistant to pass on to you appear here while the app is open.")
                    .font(Theme.body(12))
                    .foregroundStyle(Theme.dim)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(notices) { notice in
                        RelayNoticeCard(model: model, notice: notice, onClose: { model.removeRelayNotice(notice.id) })
                    }
                }
            }
        }
    }
}

/// One relayed message: who it is from and through which assistant, the
/// text exactly as the sender confirmed it, and Mute or Unmute.
struct RelayNoticeCard: View {
    @ObservedObject var model: AppModel
    let notice: RelayNotice
    let onClose: () -> Void
    var showsOpen = false

    var body: some View {
        let muted = model.relayInbox.isMuted(notice.from)
        HStack(alignment: .top, spacing: 12) {
            Rectangle().fill(Theme.ok).frame(width: 3)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Text(verbatim: notice.heading)
                        .font(Theme.label(10))
                        .foregroundStyle(Theme.ok)
                        .lineLimit(2)
                    // Kept current while the card is on screen.
                    TimelineView(.everyMinute) { context in
                        if let age = HomeBoard.age(updatedAt: notice.at, now: context.date) {
                            HUDLabel(text: age, color: Theme.faint, size: 9)
                        }
                    }
                }
                Text(verbatim: notice.text)
                    .font(Theme.body(14))
                    .foregroundStyle(Theme.text)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                RowOrColumn(spacing: 8) {
                    if showsOpen {
                        HUDButton(title: "Household", tint: Theme.dim) {
                            model.dismissRelayBanner(notice.id)
                            model.toggleHousehold()
                        }
                        .fixedSize()
                    }
                    if RelayInbox.canMute(notice.from) {
                        HUDButton(
                            title: muted ? "Unmute sender" : "Mute sender", tint: Theme.dim,
                            enabled: !model.relayInbox.isChangingMute(notice.from)
                        ) {
                            model.setRelayMuted(notice.from, muted: !muted)
                        }
                        .fixedSize()
                        .accessibilityHint(muted
                            ? "Lets this person's messages through again"
                            : "Stops messages from this person until you unmute them")
                    }
                }
            }
            Spacer(minLength: 8)
            PanelCloseMark(name: "message", action: onClose)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ChamferedRect(cut: 8).fill(Theme.deep))
        .overlay(ChamferedRect(cut: 8).strokeBorder(Theme.ok.opacity(0.6), lineWidth: 1))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(notice.heading): \(notice.text)")
    }
}

/// The newest relayed message not read yet, at the top of the window until
/// closed. It is a notice, not a chat message: it is not in any
/// conversation and nothing is sent because of it.
struct RelayBanner: View {
    @ObservedObject var model: AppModel

    var body: some View {
        if model.relayAvailable, !model.householdOpen, !model.showSettings, !model.showHealthSync, let notice = model.relayInbox.banner {
            RelayNoticeCard(model: model, notice: notice, onClose: { model.dismissRelayBanner(notice.id) }, showsOpen: true)
                // As tall as its text: laid over the window, the card's bar
                // would otherwise stretch it to the window's height.
                .fixedSize(horizontal: false, vertical: true)
                .shadow(color: Theme.ok.opacity(0.35), radius: 18)
                .shadow(color: .black.opacity(0.6), radius: 24, y: 8)
                .padding(.horizontal, 24)
                .padding(.top, 18)
                .frame(maxWidth: 620)
                .transition(.move(edge: .top).combined(with: .opacity))
                .id(notice.id)
        }
    }
}

#if !os(macOS)
/// Shift-Command-H opens and closes the household space with a hardware
/// keyboard on iPad and iPhone (the Mac has it in the View menu). Never
/// visible; off when the gateway does not offer it, and while Config or a
/// sheet is open.
struct HouseholdKey: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Button("Household") { model.toggleHousehold() }
            .keyboardShortcut("h", modifiers: [.command, .shift])
            .disabled(!(model.householdAvailable || model.householdOpen) || model.showSettings || model.statusSheet != nil)
            .buttonStyle(.plain)
            .frame(width: 0, height: 0)
            .opacity(0)
            .accessibilityHidden(true)
    }
}
#endif
