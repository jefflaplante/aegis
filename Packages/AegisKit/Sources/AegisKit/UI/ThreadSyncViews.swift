import AegisCore
import AegisDesign
import AegisScene
import SwiftUI

/// What thread sync puts over the window: the archived threads, the
/// questions before archiving a thread with work running and before
/// stopping a turn that runs on another device, and the rename field.
/// Applied once per window, inside its `DecisionHost`.
struct ThreadSyncChrome: ViewModifier {
    @ObservedObject var model: AppModel
    /// Where this is applied. Questions are shown in one place only: the
    /// menu-bar conversation while it is open, else the window.
    let host: ThreadChromeHost

    private var here: Bool { model.chromeHost == host }

    /// "Archive anyway?" for a thread with work running.
    private var archiveDecision: Decision? {
        guard here, let id = model.archiveConfirmation else { return nil }
        return Decision(
            id: "archive:\(id)",
            label: "Archive",
            title: "Archive \u{201C}\(model.archiveConfirmationTitle ?? "this thread")\u{201D}?",
            message: "Work is running in this thread, maybe on another device. Archiving stops it. "
                + "The thread can be recalled from Archived threads.",
            confirmTitle: "Archive and Stop the Work",
            destructive: true,
            confirm: { _ in model.confirmArchive() },
            cancel: { model.cancelArchive() })
    }

    private var renameDecision: Decision? {
        guard here, let id = model.renamingThread else { return nil }
        return Decision(
            id: "rename:\(id)",
            label: "Rename thread",
            title: "Name this thread",
            message: "A name you give is kept: it is not replaced by one made from the first message.",
            confirmTitle: "Rename",
            field: Decision.Field(label: "Title", text: model.title(ofThread: id)),
            confirm: { model.renameThread(id, to: $0) },
            cancel: { model.renamingThread = nil })
    }

    /// Before stopping (or interrupting) a turn that runs on another
    /// device.
    private var stopDecision: Decision? {
        guard here, let asking = model.stopConfirmation else { return nil }
        return Decision(
            id: "stop:\(asking.id)",
            label: asking.interrupt ? "Interrupt" : "Stop",
            title: asking.question,
            confirmTitle: asking.interrupt ? "Interrupt and send" : "Stop it",
            destructive: true,
            confirm: { _ in model.answerStopConfirmation(true) },
            cancel: { model.answerStopConfirmation(false) })
    }

    func body(content: Content) -> some View {
        content
            .overlay {
                if here, model.archivedOpen, !model.showSettings, !model.kiosk {
                    ArchivedThreadsSheet(model: model)
                }
            }
            .overlay {
                // A held chip's menu. Gone with its thread.
                if here, !model.showSettings, !model.kiosk, let id = model.threadMenu,
                   let index = model.threadList.firstIndex(where: { $0.id == id }) {
                    ThreadMenuPicker(model: model, thread: model.threadList[index], index: index)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: model.threadMenu)
            .onAppear { model.chromeAppeared(host) }
            .onDisappear { model.chromeDisappeared(host) }
            .animation(.easeInOut(duration: 0.2), value: model.archivedOpen)
            .decision(archiveDecision)
            .decision(renameDecision)
            .decision(stopDecision)
    }
}

/// The archived threads: newest first, searchable, each one openable
/// read-only, keepable and restorable.
struct ArchivedThreadsSheet: View {
    @ObservedObject var model: AppModel
    @State private var query = ""

    var body: some View {
        ZStack {
            Theme.void.opacity(0.82).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    HUDLabel(text: "Archived threads", color: Theme.accent, size: 12)
                    Spacer()
                    if model.archivedTranscript == nil {
                        HUDButton(title: "Refresh", tint: Theme.dim, enabled: model.connection == .online) {
                            model.searchArchived(query)
                        }
                        .fixedSize()
                    }
                    HUDButton(title: "Close", tint: Theme.dim) { model.closeArchivedThreads() }
                        .fixedSize()
                }
                if model.memosAvailable, model.archivedTranscript == nil, model.memoList.open == nil {
                    HUDSegments(
                        options: [(value: false, label: "Archived threads"), (value: true, label: "Memos")],
                        selection: Binding(get: { model.showingMemos }, set: { model.showMemos($0) }))
                }
                if let open = model.archivedTranscript {
                    ArchivedTranscriptPanel(model: model, transcript: open)
                        .swipeBack { model.closeArchivedTranscript() }
                } else if model.showingMemos, model.memosAvailable {
                    MemoRecallView(model: model)
                } else {
                    search
                    ScrollView(.vertical, showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 14) {
                            // One section today. Memos of threads whose
                            // messages were deleted (owner decision 8) are
                            // a section of their own below it.
                            threadSection
                        }
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: 620)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            // Escape goes back from a thread, then closes.
            .background(
                Button("Close") {
                    if model.archivedTranscript != nil { model.closeArchivedTranscript() } else { model.closeArchivedThreads() }
                }
                .keyboardShortcut(.cancelAction)
                .opacity(0)
                .frame(width: 0, height: 0)
                .accessibilityHidden(true))
        }
        .transition(.opacity)
        .onAppear { query = model.archivedThreads.query }
    }

    private var search: some View {
        HStack(alignment: .bottom, spacing: 8) {
            HUDField(label: "Search titles and messages", placeholder: "Words to find", text: $query) {
                model.searchArchived(query)
            }
            HUDButton(title: "Search", enabled: model.connection == .online || model.demoActive) {
                model.searchArchived(query)
            }
            .fixedSize()
            if model.archivedThreads.isSearch {
                HUDButton(title: "Clear", tint: Theme.dim) {
                    query = ""
                    model.searchArchived("")
                }
                .fixedSize()
            }
        }
    }

    @ViewBuilder
    private var threadSection: some View {
        let list = model.archivedThreads
        HUDPanel(
            title: list.isSearch ? "Matches for \u{201C}\(list.query)\u{201D}" : "Archived",
            trailing: list.entries.isEmpty ? nil : "\(list.entries.count)\(list.next != nil ? "+" : "")"
        ) {
            VStack(alignment: .leading, spacing: 8) {
                if let error = list.error {
                    Text(error).font(Theme.body(12)).foregroundStyle(Theme.crit)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if list.entries.isEmpty {
                    Text(list.loading != nil || !list.loaded
                        ? "Fetching the archive\u{2026}"
                        : (list.isSearch ? "No archived thread matches." : "Nothing is archived. Archiving a thread keeps it here, on every device."))
                        .font(Theme.body(12)).foregroundStyle(Theme.dim)
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(list.entries) { entry in
                    row(entry)
                }
                if list.canLoadMore {
                    HUDButton(title: "Load more", tint: Theme.dim) { model.loadMoreArchived() }
                } else if list.loading != nil, !list.entries.isEmpty {
                    HUDLabel(text: "Loading", color: Theme.faint, size: 9)
                }
            }
        }
    }

    private func row(_ entry: GatewayThread) -> some View {
        HStack(alignment: .center, spacing: 8) {
            openButton(entry)
            BarChip(title: "Unarchive", accessibilityName: "Unarchive \(entry.title)") { model.unarchiveThread(entry) }
        }
    }

    private func openButton(_ entry: GatewayThread) -> some View {
        let retention = ArchivedThreadText.retentionLine(entry)
        let state = ArchivedThreadText.retention(entry)
        return Button { model.openArchivedTranscript(entry) } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(entry.title)
                        .font(Theme.body(13))
                        .foregroundStyle(Theme.text)
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    if !retention.isEmpty {
                        HUDLabel(text: retention, color: color(state), size: 9)
                    }
                }
                Text(ArchivedThreadText.detail(entry))
                    .font(Theme.mono(10))
                    .foregroundStyle(Theme.faint)
                    .lineLimit(1)
                let memo = MemoText.archivedLine(entry.memo)
                if !memo.isEmpty {
                    Text(memo)
                        .font(Theme.mono(10))
                        .foregroundStyle(Theme.dim)
                        .lineLimit(2)
                }
                if let snippet = entry.snippet, !snippet.isEmpty {
                    Text(snippet)
                        .font(Theme.body(11))
                        .foregroundStyle(Theme.dim)
                        .lineLimit(2)
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(ChamferedRect(cut: 6).fill(Theme.accent.opacity(0.04)))
            .overlay(ChamferedRect(cut: 6).strokeBorder(Theme.line, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(entry.title), \(ArchivedThreadText.detail(entry))\(retention.isEmpty ? "" : ", " + retention)")
        .accessibilityHint("Opens the thread read-only")
    }

    private func color(_ state: ArchivedThreadText.Retention) -> Color {
        switch state {
        case .kept, .forever, .summarised, .archivedAutomatically, .deletionOff: return Theme.ok
        case .waitingForSummary, .deleteAfter: return Theme.warn
        case .expires, .unknown: return Theme.dim
        }
    }
}

/// An archived thread opened read-only: its messages, and instead of a
/// message box the way back into the open list.
private struct ArchivedTranscriptPanel: View {
    @ObservedObject var model: AppModel
    let transcript: ArchivedTranscript

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                StatusPill(label: "archived", color: Theme.dim)
                Text(transcript.thread.title)
                    .font(Theme.label(11))
                    .foregroundStyle(Theme.text)
                    .lineLimit(1)
                Spacer(minLength: 4)
                BarChip(title: "Back", accessibilityName: "Back to the archived threads") { model.closeArchivedTranscript() }
            }
            Text([ArchivedThreadText.detail(transcript.thread), ArchivedThreadText.retentionLine(transcript.thread)]
                .filter { !$0.isEmpty }.joined(separator: " \u{00B7} "))
                .font(Theme.mono(10))
                .foregroundStyle(Theme.faint)
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    if transcript.canLoadEarlier {
                        BarChip(
                            title: transcript.loading ? "Loading\u{2026}" : "Earlier messages",
                            accessibilityName: "Load earlier messages") { model.loadEarlierArchived() }
                            .frame(maxWidth: .infinity)
                    } else if transcript.capped {
                        HUDLabel(
                            text: "Only the last \(TranscriptMerge.maxScrolledLines) messages can be read here.",
                            color: Theme.faint, size: 9)
                            .frame(maxWidth: .infinity)
                    }
                    if let failure = transcript.failure {
                        HStack(spacing: 8) {
                            Text(failure)
                                .font(Theme.body(11))
                                .foregroundStyle(Theme.warn)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 4)
                            BarChip(title: "Try again", accessibilityName: "Read the transcript again") {
                                model.retryArchivedTranscript()
                            }
                        }
                    } else if transcript.items.isEmpty {
                        HUDLabel(
                            text: transcript.loading ? "Fetching the transcript" : "Nothing stored",
                            color: Theme.faint)
                    }
                    ForEach(transcript.items) { item in ChatRow(item: item) { model.loadFullMessage($0) }.equatable() }
                }
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .defaultScrollAnchor(.bottom)
            // Where the message box would be: read-only, with the way to
            // write in it again.
            HStack(spacing: 10) {
                Text("Read-only. Unarchive the thread to continue it.")
                    .font(Theme.body(11))
                    .foregroundStyle(Theme.dim)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 6)
                HUDButton(
                    title: transcript.thread.keep ? "Let it expire" : "Keep forever", tint: Theme.dim,
                    enabled: model.connection == .online || model.demoActive
                ) {
                    model.setArchivedKeep(transcript.thread, !transcript.thread.keep)
                }
                .fixedSize()
                HUDButton(title: "Unarchive", prominent: true, enabled: model.connection == .online || model.demoActive) {
                    model.unarchiveThread(transcript.thread)
                }
                .fixedSize()
            }
            .padding(10)
            .background(ChamferedRect(cut: 7).fill(Theme.void.opacity(0.5)))
            .overlay(ChamferedRect(cut: 7).strokeBorder(Theme.line, lineWidth: 1))
        }
    }
}

/// Settings: how long archived threads are kept, for every device.
struct ThreadRetentionPanel: View {
    @ObservedObject var model: AppModel

    var body: some View {
        HUDPanel(title: "Archived threads") {
            if let settings = model.threadSettings {
                let offered = ThreadRetention.offered(settings)
                HUDLabel(text: "Keep archived threads for")
                HUDSegments(
                    options: offered.map { (value: $0, label: ThreadRetention.label($0)) },
                    selection: Binding(
                        get: { settings.retentionDays },
                        set: { model.setThreadRetention($0) }))
                Text(ThreadRetention.summary(settings))
                    .font(Theme.body(11)).foregroundStyle(Theme.dim)
                    .fixedSize(horizontal: false, vertical: true)
                if let deletion = settings.deletionStatus {
                    // The deletion mode is the owner's configuration: shown,
                    // never set here.
                    Text(MemoText.deletionSummary(deletion))
                        .font(Theme.body(11))
                        .foregroundStyle(deletion.clockAnomaly == nil ? Theme.dim : Theme.warn)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let note = model.threadSettingsNote {
                    Text(note).font(Theme.body(11)).foregroundStyle(Theme.warn)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text(model.connection == .online ? "Reading the setting from the gateway\u{2026}" : "Connect to the gateway to see this setting.")
                    .font(Theme.body(11)).foregroundStyle(Theme.dim)
            }
        }
    }
}

/// The notice at the bottom of the window, with its action when it has one.
struct NoticeBar: View {
    let notice: NoticeQueue<NoticeAction>.Notice
    let onAction: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Text(notice.text)
                .font(Theme.body(12))
                .foregroundStyle(Theme.warn)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            if let title = notice.actionTitle {
                BarChip(title: title, accessibilityName: title, action: onAction)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(ChamferedRect(cut: 7).fill(Theme.void.opacity(0.92)))
        .overlay(ChamferedRect(cut: 7).strokeBorder(Theme.warn.opacity(0.6), lineWidth: 1))
        .padding(.horizontal, 24)
        .padding(.bottom, 24)
        .allowsHitTesting(notice.actionTitle != nil)
        .transition(.opacity)
        .id(notice.id)
        .onAppear { AccessibilityNotification.Announcement(notice.text).post() }
    }
}
