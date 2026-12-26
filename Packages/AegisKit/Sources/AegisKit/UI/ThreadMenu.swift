import AegisCore
import AegisScene
import SwiftUI

/// What can be done to a thread from its chip: the list a held chip opens
/// over the window, and a right click's menu on the Mac.
enum ThreadMenu {
    enum Item: String, Identifiable, CaseIterable {
        case rename, keep, moveLeft, moveRight, close, archived

        var id: String { rawValue }

        func title(for thread: ThreadInfo, synced: Bool) -> String {
            switch self {
            case .rename: return "Rename\u{2026}"
            case .keep: return thread.keep ? "Let It Expire When Archived" : "Keep Forever"
            case .moveLeft: return "Move Left"
            case .moveRight: return "Move Right"
            case .close: return synced ? "Archive" : "Close"
            case .archived: return "Archived Threads\u{2026}"
            }
        }

        /// The line under the title in the panel.
        func detail(for thread: ThreadInfo, synced: Bool) -> String {
            switch self {
            case .rename: return "A name you give is kept."
            case .keep:
                return thread.keep
                    ? "Archived, it is removed when the retention time is up."
                    : "Archived, it is never removed."
            case .moveLeft: return "One place toward the main thread."
            case .moveRight: return "One place toward the end of the row."
            case .close:
                return synced
                    ? "Off the row. It can be recalled from Archived threads."
                    : "Takes the thread off this device."
            case .archived: return "Open, keep or restore a thread you archived."
            }
        }
    }

    /// The items for the thread at `index` of `threads`, in menu order.
    /// `synced` is whether the gateway keeps the list; nil when the bar
    /// offers no thread actions at all.
    static func items(for thread: ThreadInfo, in threads: [ThreadInfo], synced: Bool?, at index: Int) -> [Item] {
        guard let synced else { return [] }
        var items: [Item] = []
        if !thread.isMain {
            items.append(.rename)
            if synced, !thread.localOnly { items.append(.keep) }
            if canMove(threads, index, by: -1) { items.append(.moveLeft) }
            if canMove(threads, index, by: 1) { items.append(.moveRight) }
            items.append(.close)
        }
        if synced { items.append(.archived) }
        return items
    }

    /// Main stays first, and threads kept on this device only stay after
    /// the synced ones.
    static func canMove(_ threads: [ThreadInfo], _ index: Int, by offset: Int) -> Bool {
        let target = index + offset
        guard index > 0, target > 0, target < threads.count else { return false }
        return threads[target].localOnly == threads[index].localOnly
    }

    static func perform(_ item: Item, on thread: ThreadInfo, actions: ThreadChipActions, close: () -> Void) {
        switch item {
        case .rename: actions.rename(thread.id)
        case .keep: actions.keep(thread.id, !thread.keep)
        case .moveLeft: actions.move(thread.id, -1)
        case .moveRight: actions.move(thread.id, 1)
        case .close: close()
        case .archived: actions.openArchived()
        }
    }
}

/// A thread's menu, laid over the window like the saved views: opened by
/// holding the thread's chip. Choosing a row closes it and does the thing.
struct ThreadMenuPicker: View {
    @ObservedObject var model: AppModel
    let thread: ThreadInfo
    let index: Int

    var body: some View {
        let threads = model.threadList
        let synced = model.threadsSynced
        let actions = ThreadChipActions(
            synced: synced,
            rename: { model.beginRename($0) },
            keep: { model.setKeep($0, $1) },
            move: { model.moveThread($0, by: $1) },
            openArchived: { model.openArchivedThreads() })
        PickerBackdrop(close: { model.threadMenu = nil }) {
            ThreadMenuPanel(
                thread: thread, synced: synced && !thread.localOnly,
                items: ThreadMenu.items(for: thread, in: threads, synced: synced, at: index),
                pick: { item in
                    model.threadMenu = nil
                    ThreadMenu.perform(item, on: thread, actions: actions) { model.closeThread(thread.id) }
                },
                close: { model.threadMenu = nil })
        }
    }
}

/// The menu's frame and rows, apart from the model so it can be drawn by
/// itself.
struct ThreadMenuPanel: View {
    let thread: ThreadInfo
    /// The gateway keeps this thread: closing it archives it.
    let synced: Bool
    let items: [ThreadMenu.Item]
    let pick: (ThreadMenu.Item) -> Void
    let close: () -> Void

    var body: some View {
        PickerPanel(heading: "Thread", subject: thread.title, close: close) {
            VStack(spacing: 8) {
                ForEach(items) { item in
                    PickerRow(
                        title: item.title(for: thread, synced: synced).replacingOccurrences(of: "\u{2026}", with: ""),
                        detail: item.detail(for: thread, synced: synced),
                        tint: item == .close ? Theme.warn : Theme.accent
                    ) { pick(item) }
                }
            }
            .padding(.vertical, 2)
        }
    }
}
