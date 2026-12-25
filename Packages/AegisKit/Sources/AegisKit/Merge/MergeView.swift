import AegisCore
import AegisDesign
import AegisFitness
import SwiftUI

/// Settings > Data between modes: the panel that says what it is and opens
/// the screen. Nothing runs until something is started there.
struct MergePanel: View {
    let mode: MergeSide
    /// The merge, made when the screen is first opened.
    let merge: () -> StoreMerge?
    @State private var open: StoreMerge?

    var body: some View {
        HUDPanel(title: "Data between modes") {
            Text(mode == .conduit
                ? "Bring the training, nutrition and health data Aegis kept on this iPhone alone into your Conduit server, or the other way round."
                : "Bring the training, nutrition and health data on this iPhone into your Conduit server, or the server's into this iPhone.")
                .font(Theme.body(11)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
            HUDButton(title: "Merge data", symbol: "arrow.triangle.merge", tint: Theme.dim) { open = merge() }
                .accessibilityHint("Opens the merge screen. Nothing is changed until you confirm a plan there.")
        }
        .sheet(item: $open) { MergeView(merge: $0) { open = nil } }
    }
}

extension StoreMerge: Identifiable {}

/// The merge itself: a direction, the plan with its questions, the
/// progress, what was done, and undo.
struct MergeView: View {
    @ObservedObject var merge: StoreMerge
    /// Whether this iPhone keeps standalone data.
    var hasStandalone: () -> Bool = { StandaloneFiles.exist }
    @State var asking: Question?
    let close: () -> Void
    @State private var records: Records?
    @State private var removal: Removal = .checking
    @State private var waitingInOther = 0
    /// Agreed once, before health data first leaves this iPhone: the same
    /// answer as Health sync's.
    @AppStorage(HealthSyncView.consentKey) private var consented = false

    enum Question: Equatable { case consent, apply, undo, undoEarlier(String), remove }
    enum Removal: Equatable { case checking, no(String), offered, removed, failed(String) }

    /// One count, opened.
    struct Records: Equatable {
        var plugin: MergePlugin
        var outcome: MergeOutcome
    }

    var body: some View {
        ZStack {
            Theme.void.ignoresSafeArea()
            if let records, let part = merge.part(records.plugin) {
                MergeRecordsView(merge: merge, part: part, outcome: records.outcome, done: merge.stage != .planned) { self.records = nil }
            } else {
                page
            }
        }
        .tint(Theme.accent)
        .preferredColorScheme(.dark)
        .decision(decision)
        .modifier(DecisionHost())
        .interactiveDismissDisabled(merge.isBusy || merge.stage == .planned)
        .task {
            await merge.open()
            waitingInOther = merge.hooks.waitingInOther()
            await checkRemoval()
        }
        .onDisappear { Task { await merge.close() } }
        .onChange(of: merge.stage) { _, stage in
            records = nil
            if stage == .finished { Task { await checkRemoval() } }
        }
    }

    private var page: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    HUDLabel(text: "Data between modes", color: Theme.accent, size: 12, lines: nil)
                    Spacer()
                    HUDButton(title: "Close", tint: Theme.dim, enabled: !merge.isWriting, action: close)
                }
                if let problem = merge.problem { note(problem, color: Theme.warn, size: 13) }
                switch merge.stage {
                case .idle: start
                case .preparing: preparing
                case .planned: plan
                case .applying, .undoing: writing
                case .finished: finished
                }
            }
            .padding(20)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
            .environment(\.pressesLetScroll, true)
        }
    }

    // MARK: Start

    @ViewBuilder
    private var start: some View {
        HUDPanel(title: "Copy from") {
            HUDSegments(
                options: [(MergeSide.standalone, "This iPhone"), (MergeSide.conduit, "Conduit")],
                selection: Binding(get: { merge.from }, set: { merge.choose(from: $0) }))
            direction
            note(merge.from == .standalone
                ? "What Aegis kept on this iPhone alone goes into your Conduit server. What is on this iPhone stays as it is."
                : "What your Conduit server has goes into the copy Aegis keeps on this iPhone alone. What is on the server stays as it is.")
            note("You see a plan first. No record changes until you confirm it, and a merge can be undone.")
            if waitingInOther > 0 {
                note("\(waitingInOther) \(waitingInOther == 1 ? "change" : "changes") logged in the other mode never reached its store and would be left out. Open Aegis in that mode once first to include them.", color: Theme.warn)
            }
            HUDButton(title: "Make a plan", prominent: true) {
                if merge.from == .standalone, !consented { asking = .consent } else { merge.prepare() }
            }
        }
        earlier
        if merge.mode == .conduit, hasStandalone() || removal == .removed { removalPanel }
    }

    /// Its own line, not the end of a panel's heading: there it was cut at
    /// the larger text sizes.
    private var direction: some View {
        HStack(spacing: 8) {
            HUDLabel(text: merge.from.title, color: Theme.text, size: 11)
            Image(systemName: "arrow.right").font(.system(size: Theme.scaled(11), weight: .semibold)).foregroundStyle(Theme.accent)
            HUDLabel(text: merge.to.title, color: Theme.text, size: 11)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(merge.from.title) to \(merge.to.inText)")
    }

    private var earlier: some View {
        HUDPanel(title: "Earlier merges") {
            if let problem = merge.historyProblem { note(problem, color: Theme.warn) }
            ForEach(merge.history) { entry in
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("\(entry.from.title) to \(entry.from.other.inText)").font(Theme.body(13)).foregroundStyle(Theme.text)
                        Spacer()
                        Text(entry.at?.formatted(date: .abbreviated, time: .shortened) ?? "").font(Theme.mono(11)).foregroundStyle(Theme.dim)
                    }
                    ForEach(MergePlugin.allCases.filter { entry.parts[$0] != nil }) { plugin in
                        note("\(plugin.title): \(MergeText.receipt(entry.parts[plugin]!))")
                    }
                    if !entry.standing.isEmpty {
                        HUDButton(title: "Undo", tint: Theme.warn) { asking = .undoEarlier(entry.id) }
                            .accessibilityLabel("Undo this merge")
                    }
                }
                .padding(.bottom, 6)
            }
            if merge.history.isEmpty, !merge.loadingHistory { note("Both copies keep a list of what was merged.") }
            HUDButton(title: merge.loadingHistory ? "Looking" : "Show earlier merges", tint: Theme.dim, enabled: !merge.loadingHistory) {
                Task { await merge.loadHistory() }
            }
        }
    }

    @ViewBuilder
    private var removalPanel: some View {
        HUDPanel(title: "Standalone data") {
            switch removal {
            case .checking: note("Checking whether it was merged into Conduit.")
            case .no(let why): note(why)
            case .failed(let why): note(why, color: Theme.warn)
            case .removed: note("The standalone data was removed from this iPhone.")
            case .offered:
                note("It was merged into Conduit and nothing was added since. You can keep it, or remove it from this iPhone.")
                if !merge.onlyHere.isEmpty {
                    note("Not in Conduit, or there in another version: \(merge.onlyHere.formatted()). These versions exist only on this iPhone.", color: Theme.warn)
                }
                HUDButton(title: "Remove standalone data", tint: Theme.crit) { asking = .remove }
            }
        }
    }

    private func checkRemoval() async {
        guard merge.mode == .conduit, hasStandalone(), !merge.isBusy else { return }
        // Asked of Conduit only when there is a merge to ask about.
        removal = await merge.removalProblem().map(Removal.no) ?? .offered
    }

    // MARK: Progress

    private var preparing: some View {
        HUDPanel(title: "Making a plan") {
            direction
            ForEach(merge.parts) { progress($0) }
            note("Copying to compare. No record has changed.")
            HUDButton(title: "Cancel", tint: Theme.dim) { merge.cancel() }
        }
    }

    private var writing: some View {
        HUDPanel(title: merge.stage == .undoing ? "Undoing" : "Merging") {
            direction
            ForEach(merge.parts) { progress($0) }
            note("Keep Aegis open until this is done.")
        }
    }

    private func progress(_ part: MergePart) -> some View {
        HStack {
            Text(part.plugin.title).font(Theme.body(13)).foregroundStyle(Theme.text)
            Spacer()
            Text(MergeText.progress(part)).font(Theme.mono(11)).foregroundStyle(MergeText.tint(part.state))
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: The plan

    @ViewBuilder
    private var plan: some View {
        note("What a merge from \(merge.from.inText) into \(merge.to.inText) would do. \(merge.parts.contains { $0.state == .applied } ? "Nothing more" : "Nothing") has changed yet.", size: 13)
        ForEach(merge.parts) { part in
            switch part.state {
            case .planned:
                MergePlanPanel(merge: merge, part: part) { records = Records(plugin: part.plugin, outcome: $0) }
            case .applied:
                HUDPanel(title: part.plugin.title, trailing: "merged already") { note("This part was merged before and is not done again.") }
            default:
                HUDPanel(title: part.plugin.title, trailing: "not in this merge", tint: Theme.warn) { trouble(part) }
            }
        }
        HStack(spacing: 10) {
            HUDButton(title: "Cancel", tint: Theme.dim) { merge.cancel() }
            Spacer(minLength: 0)
            HUDButton(title: merge.parts.contains { $0.replanning } ? "Updating" : "Merge", prominent: true, enabled: merge.canApply) {
                asking = .apply
            }
        }
    }

    private func trouble(_ part: MergePart) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let problem = part.problem { note(problem, color: Theme.warn, size: 12) }
            if let lines = part.configLines {
                Text(lines).font(Theme.mono(11)).foregroundStyle(Theme.text).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: Afterwards

    @ViewBuilder
    private var finished: some View {
        if merge.interrupted {
            note("Aegis was closed during this merge. This is what was done.", color: Theme.warn, size: 13)
        }
        if merge.isPartial {
            let done = merge.parts.filter { $0.state == .applied }.map(\.plugin.title).formatted()
            let not = merge.parts.filter { ![.applied, .undone, .unknown].contains($0.state) }.map(\.plugin.title).formatted()
            let open = merge.parts.filter { $0.state == .unknown }.map(\.plugin.title).formatted()
            HUDPanel(title: "Merged in part", tint: Theme.warn) {
                note(
                    "Merged: \(done)." + (not.isEmpty ? "" : " Not merged: \(not).") + (open.isEmpty ? "" : " Not known yet: \(open).")
                        + (open.isEmpty ? " Each stands by itself: continue with the rest, or undo what was merged." : " Check again before anything else."),
                    size: 13)
            }
        }
        ForEach(merge.parts) { part in
            HUDPanel(title: part.plugin.title, trailing: MergeText.progress(part), tint: MergeText.tint(part.state)) {
                trouble(part)
                if part.state == .applied, let report = part.report {
                    MergeCounts(report: report, plugin: part.plugin, to: merge.to, done: true, listed: !part.items.isEmpty || part.next > 0) {
                        records = Records(plugin: part.plugin, outcome: $0)
                    }
                }
            }
        }
        if merge.parts.contains(where: { $0.state == .applied && $0.plugin == .vitals }), merge.to == merge.mode {
            note("Where Aegis reads Apple Health, it reads the categories that changed again now.")
        }
        if merge.parts.contains(where: { $0.state == .unknown }) {
            HUDButton(title: "Check again", prominent: true) { Task { await merge.checkUnknown() } }
        } else if merge.parts.contains(where: { [.waiting, .failed].contains($0.state) }) {
            HUDButton(title: merge.isPartial ? "Continue with the rest" : "Try again", prominent: true) { merge.prepareRest() }
        }
        HStack(spacing: 10) {
            if merge.parts.contains(where: { $0.state == .applied }), !merge.hasUnknown {
                HUDButton(title: "Undo", tint: Theme.warn) { asking = .undo }
            }
            Spacer(minLength: 0)
            if !merge.hasUnknown { HUDButton(title: "Done", tint: Theme.accent) { merge.reset() } }
        }
        if merge.mode == .conduit, removal == .offered || removal == .removed { removalPanel }
    }

    // MARK: Questions

    private var decision: Decision? {
        let cancel = { asking = nil }
        switch asking {
        case nil: return nil
        case .consent:
            return Decision(
                id: "merge.consent", label: "Health data", title: HealthSyncView.consentTitle,
                message: "The plan is made on your own Conduit server, so a copy of this iPhone's training, nutrition and health data is sent there, and to nobody else. The assistant on that server may pass what is merged to the AI service you set it up with.",
                wholeMessage: true, confirmTitle: "Send to my server",
                confirm: { _ in
                    asking = nil
                    consented = true
                    merge.prepare()
                }, cancel: cancel)
        case .apply:
            let names = merge.parts.filter { $0.state == .planned }.map(\.plugin.title).formatted()
            let deletes = merge.parts.filter { $0.state == .planned }
                .reduce(0) { $0 + ($1.report?.count(.delete) ?? 0) + ($1.report?.rows ?? [:]).values.reduce(0) { $0 + ($1.removed ?? 0) } }
            return Decision(
                id: "merge.apply", label: "Merge", title: "Merge \(names) into \(merge.to.inText)?",
                message: (deletes > 0 ? "\(deletes) \(deletes == 1 ? "record is" : "records are") deleted there, as listed. " : "")
                    + "A backup of each is made first. You can undo it as long as what it wrote was not changed.",
                wholeMessage: true, confirmTitle: "Merge",
                confirm: { _ in
                    asking = nil
                    Task { await merge.apply() }
                }, cancel: cancel)
        case .undo, .undoEarlier:
            let entry: MergeHistory? = { if case .undoEarlier(let id) = asking { return merge.history.first { $0.id == id } } else { return nil } }()
            let side = entry.map { $0.from.other } ?? merge.to
            return Decision(
                id: "merge.undo", label: "Undo", title: "Undo this merge?",
                message: "\(side.title) goes back to what it had before. If something the merge wrote was changed since, that part is left as it is and you are told.",
                wholeMessage: true, confirmTitle: "Undo", destructive: true,
                confirm: { _ in
                    asking = nil
                    Task { if let entry { await merge.undo(entry) } else { await merge.undo() } }
                }, cancel: cancel)
        case .remove:
            let left = merge.onlyHere
            return Decision(
                id: "merge.remove", label: "Standalone data", title: "Remove the standalone data from this iPhone?",
                message: (left.isEmpty ? "" : "These versions exist only on this iPhone and are lost: \(left.formatted()). ")
                    + "This deletes the copy on this iPhone for good. If you undo the merge into Conduit afterwards, what it added is gone from both. Apple Health is not touched.",
                wholeMessage: true, confirmTitle: "Remove", destructive: true,
                confirm: { _ in
                    asking = nil
                    Task {
                        // Looked at once more, right before.
                        if let why = await merge.removalProblem() {
                            removal = .no(why)
                            return
                        }
                        do {
                            try await MergeSetup.removeStandalone()
                            removal = .removed
                        } catch {
                            removal = .failed("It could not be removed: \(error.localizedDescription)")
                        }
                    }
                }, cancel: cancel)
        }
    }

    private func note(_ text: String, color: Color = Theme.dim, size: CGFloat = 11) -> some View {
        MergeText.note(text, color: color, size: size)
    }
}

/// How the merge screens word and colour things.
enum MergeText {
    static func note(_ text: String, color: Color = Theme.dim, size: CGFloat = 11) -> some View {
        Text(verbatim: text).font(Theme.body(size)).foregroundStyle(color).fixedSize(horizontal: false, vertical: true)
    }

    static func progress(_ part: MergePart) -> String {
        switch part.state {
        case .waiting: return "waiting"
        case .copying:
            if part.pages == 0 { return "reading" }
            return part.page < part.pages ? "copying \(part.page) of \(part.pages)" : "comparing"
        case .planned: return "planned"
        case .failed: return "not merged"
        case .applying: return "merging"
        case .unknown: return "not known"
        case .applied: return "merged"
        case .undoing: return "undoing"
        case .undone: return "undone"
        }
    }

    static func tint(_ state: MergePartState) -> Color {
        switch state {
        case .failed, .unknown: return Theme.warn
        case .waiting, .undone: return Theme.dim
        default: return Theme.accent
        }
    }

    /// "42 changes" or "undone", for the list of earlier merges.
    static func receipt(_ report: MergeReport) -> String {
        let n = (report.changes ?? 0) + report.rowChanges
        let changes = n == 0 ? "nothing to change" : "\(n) \(n == 1 ? "change" : "changes")"
        return report.state == "undone" ? "\(changes), undone" : changes
    }
}
