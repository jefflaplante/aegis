import AegisCore
import AegisDesign
import SwiftUI

/// The one line under Training that says where the records are. Every
/// word of it is read from the store: nothing is called synced that the
/// server has not acknowledged.
struct SyncLine {
    var text: String
    var tint: Color

    @MainActor
    init(model: TrainingModel, now: Date = Date()) {
        self.init(
            status: model.syncStatus, isDemo: model.isDemo, canSync: model.canSync, isSyncing: model.isSyncing,
            waiting: model.snapshot.outboxCount, now: now)
    }

    init(status: SyncStatus, isDemo: Bool, canSync: Bool, isSyncing: Bool, waiting: Int, now: Date = Date()) {
        func records(_ count: Int) -> String { "\(count) \(count == 1 ? "record" : "records")" }
        if isDemo {
            text = "Demo: invented sessions, kept until you quit. \(waiting) changed here."
            tint = Palette.dim
            return
        }
        guard canSync, status.enabled else {
            let why = canSync ? "Sync is off in Config." : "On this device only."
            text = waiting == 0 ? why : "\(why) \(records(waiting)) not sent."
            tint = Palette.dim
            return
        }
        var parts: [String] = []
        var tint = Palette.dim
        if !status.conflicts.isEmpty {
            let count = status.conflicts.count
            parts.append("\(count) \(count == 1 ? "change" : "changes") crossed with the server: choose")
            tint = Palette.warn
        }
        if !status.refused.isEmpty {
            parts.append("\(records(status.refused.count)) refused")
            tint = Palette.warn
        }
        if status.pending > 0 { parts.append("\(records(status.pending)) waiting") }
        if isSyncing, let fetched = status.fetchingHistory {
            parts.append("fetching history, \(fetched) \(fetched == 1 ? "session" : "sessions")")
        } else if isSyncing {
            parts.append("syncing")
        } else if let problem = status.problem {
            parts.append(problem)
            if tint == Palette.dim { tint = Palette.warn }
        }
        if let last = status.lastSyncedAt {
            parts.append("last synced \(Self.ago(last, now: now))")
            if parts.count == 1 { tint = Palette.ok }
        } else if parts.isEmpty || (parts.count == 1 && status.pending > 0) {
            parts.append("not synced yet")
        }
        text = parts.map { part in
            part.prefix(1).uppercased() + part.dropFirst() + (part.hasSuffix(".") ? "" : ".")
        }.joined(separator: " ")
        self.tint = tint
    }

    /// "just now", "12 min ago", "3 h ago", "Mon 2 Mar".
    static func ago(_ date: Date, now: Date) -> String {
        let seconds = Int(now.timeIntervalSince(date))
        if seconds < 90 { return "just now" }
        if seconds < 3600 { return "\(seconds / 60) min ago" }
        if seconds < 86_400 { return "\(seconds / 3600) h ago" }
        return Fmt.day(date)
    }
}

/// Where the sync stands, in a line. It says only what is so: what is
/// waiting, what was refused, when the server last answered.
struct SyncLineButton: View {
    @ObservedObject var model: TrainingModel

    var body: some View {
        let line = SyncLine(model: model)
        Button {
            if model.canSync { model.open(.sync) }
        } label: {
            HStack(spacing: 8) {
                Circle().fill(line.tint).frame(width: 6, height: 6)
                Text(line.text).font(TrainingStyle.mono(11)).foregroundStyle(line.tint == Palette.dim ? Palette.faint : line.tint)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                if model.canSync {
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right").font(.system(size: TrainingStyle.scaled(10), weight: .semibold)).foregroundStyle(Palette.faint)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 4)
            .frame(minHeight: model.canSync ? TrainingStyle.minTarget : nil)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint(model.canSync ? "Opens sync" : "")
    }
}

/// Sync: what is waiting, what the server refused and why, and any change
/// that crossed with one made on the server.
struct SyncView: View {
    @ObservedObject var model: TrainingModel

    var body: some View {
        let status = model.syncStatus
        VStack(spacing: 8) {
            TScreenHeader(title: "Sync", onBack: model.back)
            TScreen {
                TPanel(title: "Server", icon: TrainingIcon.saved, trailing: status.enabled ? (model.isSyncing ? "syncing" : "on") : "off") {
                    HStack(alignment: .top) {
                        TMetric(label: "Last synced", color: status.lastSyncedAt == nil ? Palette.text : TrainingTint.done, icon: TrainingIcon.done) {
                            Text(status.lastSyncedAt.map { SyncLine.ago($0, now: model.clock) } ?? "never")
                        }
                        TMetric(label: "Waiting", icon: TrainingIcon.time) { Text("\(status.pending)") }
                        TMetric(
                            label: "Refused", color: status.refused.isEmpty ? Palette.text : TrainingTint.caution,
                            icon: TrainingIcon.caution
                        ) {
                            Text("\(status.refused.count)")
                        }
                    }
                    if let problem = status.problem {
                        Text(problem).font(TrainingStyle.body(12)).foregroundStyle(Palette.warn)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Text(status.enabled
                        ? "Sessions and sets go to the reps plugin on your gateway. Everything is kept on this \(HostApp.device) first, so logging never waits for it."
                        : "Sync is off: nothing leaves this \(HostApp.device). Turn it on in Config > Training.")
                        .font(TrainingStyle.body(12)).foregroundStyle(Palette.dim)
                        .fixedSize(horizontal: false, vertical: true)
                    if status.enabled {
                        TButton(model.isSyncing ? "Syncing" : "Sync now", prominent: true, wide: true, icon: TrainingIcon.rotation) {
                            model.requestSync(byHand: true)
                        }
                        .disabled(model.isSyncing)
                    }
                }
                ForEach(status.conflicts) { conflict in
                    ConflictCard(model: model, conflict: conflict)
                }
                if !status.refused.isEmpty {
                    TPanel(
                        title: "Refused by the server", icon: TrainingIcon.caution, trailing: "\(status.refused.count)",
                        tint: TrainingTint.caution
                    ) {
                        Text("These stay on this \(HostApp.device). Sync now sends them again; changing one sends the new copy.")
                            .font(TrainingStyle.body(12)).foregroundStyle(Palette.dim)
                            .fixedSize(horizontal: false, vertical: true)
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(status.refused.enumerated()), id: \.element.id) { index, refusal in
                                if index > 0 { TRule() }
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(refusal.label).font(TrainingStyle.body(14)).foregroundStyle(Palette.text)
                                    Text(refusal.reason).font(TrainingStyle.mono(11)).foregroundStyle(Palette.warn)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                .padding(.vertical, 8)
                                .accessibilityElement(children: .combine)
                            }
                        }
                    }
                }
            }
        }
    }
}

/// A routine (or the rotation) that was changed here and on the server.
struct ConflictCard: View {
    @ObservedObject var model: TrainingModel
    let conflict: SyncConflict

    var body: some View {
        TPanel(title: "Changed in two places", icon: TrainingIcon.caution, trailing: conflict.name, tint: TrainingTint.caution) {
            Text(explanation).font(TrainingStyle.body(13)).foregroundStyle(Palette.text)
                .fixedSize(horizontal: false, vertical: true)
            Text(conflict.detail).font(TrainingStyle.mono(11)).foregroundStyle(Palette.dim)
            HStack(spacing: 10) {
                TButton("Keep mine", tint: Palette.accent, prominent: true, wide: true) { model.resolve(conflict, keepMine: true) }
                TButton("Take server's", tint: Palette.dim, wide: true) { model.resolve(conflict, keepMine: false) }
            }
            Text("Keep mine sends your version on top of the server's. Take server's replaces yours; your version stays in the routine's earlier versions.")
                .font(TrainingStyle.body(11)).foregroundStyle(Palette.dim)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var explanation: String {
        let who: String
        switch conflict.serverBy {
        case .agent: who = HostApp.agent
        case .cli: who = "the command line"
        case .device: who = "another device"
        case nil: who = "the server"
        }
        let what = conflict.type == .schedule ? "The rotation" : conflict.name
        return "\(what) was changed here and by \(who) before this \(HostApp.device) had synced. The server kept its version (revision \(conflict.serverRev))."
    }
}
