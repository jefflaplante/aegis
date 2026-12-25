import AegisCore
import AegisDesign
import AegisFitness
import SwiftUI

/// What a merge does, by outcome, each with what it is about. A count
/// opens its records where the plugin lists them.
struct MergeCounts: View {
    let report: MergeReport
    let plugin: MergePlugin
    let to: MergeSide
    let done: Bool
    /// The records are at hand.
    var listed = true
    let open: (MergeOutcome) -> Void

    var body: some View {
        let counts = report.counts ?? [:]
        VStack(alignment: .leading, spacing: 10) {
            if report.isEmpty { MergeText.note(done ? "There was nothing to change." : "Nothing to change.", color: Theme.text, size: 13) }
            ForEach(MergeOutcome.allCases, id: \.self) { outcome in
                let n = counts.values.reduce(0) { $0 + ($1[outcome.rawValue] ?? 0) }
                if n > 0 { row(outcome, n, MergeWords.kinds(counts, outcome)) }
            }
            if let rows = report.rows, !rows.isEmpty { health(rows) }
        }
    }

    @ViewBuilder
    private func row(_ outcome: MergeOutcome, _ n: Int, _ detail: String) -> some View {
        // Records that stay as they are, are counted and not listed.
        let opens = listed && ![.same, .keep].contains(outcome)
        let content = HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(n)").font(Theme.mono(15)).foregroundStyle(outcome == .delete ? Theme.warn : Theme.text)
                .frame(minWidth: Theme.scaled(48), alignment: .trailing)
            VStack(alignment: .leading, spacing: 2) {
                Text(done ? outcome.done : outcome.title).font(Theme.body(13)).foregroundStyle(Theme.text)
                MergeText.note(detail)
            }
            Spacer(minLength: 4)
            if opens { Image(systemName: "chevron.right").font(.system(size: Theme.scaled(11), weight: .semibold)).foregroundStyle(Theme.accent) }
        }
        .contentShape(Rectangle())
        if opens {
            Button { open(outcome) } label: { content }
                .buttonStyle(.plain)
                .accessibilityHint("Shows the records")
        } else {
            content.accessibilityElement(children: .combine)
        }
    }

    private func health(_ rows: [String: MergeRows]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HUDLabel(text: "Apple Health readings")
            ForEach(rows.keys.sorted { MergeWords.category($0) < MergeWords.category($1) }, id: \.self) { name in
                let row = rows[name]!
                VStack(alignment: .leading, spacing: 2) {
                    Text(MergeWords.category(name)).font(Theme.body(13)).foregroundStyle(Theme.text)
                    MergeText.note(Self.words(row, done: done))
                    if let n = row.omitted, n > 0 {
                        MergeText.note("\(n) not copied: \(MergeWords.category(name)) is switched off \(to == .conduit ? "on Conduit" : "on this iPhone").", color: Theme.warn)
                    }
                }
                .accessibilityElement(children: .combine)
            }
            MergeText.note("Health readings are counted by category, not listed one by one.")
        }
    }

    static func words(_ row: MergeRows, done: Bool) -> String {
        var parts: [String] = []
        if let n = row.added, n > 0 { parts.append("\(n) \(done ? "added" : "to add")") }
        if let n = row.replaced, n > 0 { parts.append("\(n) \(done ? "replaced" : "to replace") by fuller ones") }
        if let n = row.removed, n > 0 { parts.append("\(n) \(done ? "deleted" : "to delete"), as deleted in Apple Health") }
        if let n = row.kept, n > 0 { parts.append("\(n) differ and stay") }
        return parts.isEmpty ? "Nothing to add" : parts.joined(separator: ", ")
    }
}

/// One plugin's plan, with everything the owner can decide in it.
struct MergePlanPanel: View {
    let merge: StoreMerge
    let part: MergePart
    let open: (MergeOutcome) -> Void
    @State private var allPairs = false
    @State private var allAsked = false
    @State private var allEdited = false
    /// Records listed before "Show all".
    private static let few = 5

    var body: some View {
        if let report = part.report {
            let asked = part.items.filter { part.asked.contains($0.id) }
            let own = part.items.filter { $0.isConflict && !part.asked.contains($0.id) }
            let plan = own.first { $0.kind == part.plugin.planKind }
            let settings = own.filter { $0.kind == "setting" }
            let edited = own.filter { $0.kind != "setting" && $0.kind != part.plugin.planKind }
            let pairs = part.items.filter { $0.isAlike && !part.asked.contains($0.id) }
            HUDPanel(title: part.plugin.title, trailing: part.replanning ? "updating" : nil) {
                MergeCounts(report: report, plugin: part.plugin, to: merge.to, done: false, open: open)
                if !asked.isEmpty {
                    section("Your decision", "Changed on both sides, with nothing to say which is right. The suggestion is marked; pick another if you want.")
                    if asked.count > 1 {
                        MergeText.note("Answer all \(asked.count) at once:")
                        HStack(spacing: 8) {
                            HUDButton(title: "iPhone's", tint: Theme.dim) { merge.answerAll(part.plugin, .standalone) }
                            HUDButton(title: "Conduit's", tint: Theme.dim) { merge.answerAll(part.plugin, .conduit) }
                        }
                        HUDButton(title: "As suggested", tint: Theme.dim) { merge.answerAll(part.plugin, nil) }
                    }
                    ForEach(allAsked ? asked : Array(asked.prefix(Self.few))) { question($0) }
                    more(asked.count, $allAsked)
                }
                if let plan { planChoice(plan, settings: !settings.isEmpty) }
                if !edited.isEmpty {
                    section("Edited on both sides", "The later edit is used.")
                    ForEach(allEdited ? edited : Array(edited.prefix(Self.few))) { MergeItemRow(item: $0, from: merge.from, to: merge.to, versions: true) }
                    more(edited.count, $allEdited)
                }
                if !pairs.isEmpty {
                    section("Looks the same", "\(pairs.count) \(pairs.count == 1 ? "pair" : "pairs"). Both are kept unless you pick one to stand for the two.")
                    ForEach(allPairs ? pairs : Array(pairs.prefix(Self.few))) { question($0) }
                    more(pairs.count, $allPairs)
                }
                if !settings.isEmpty {
                    section("Settings that differ", "\(merge.to.title) keeps its own. Switch on the ones to take from \(merge.from.inText).")
                    ForEach(settings) { setting($0) }
                }
                if part.next > 0, part.report?.conflicts ?? 0 > 0 || part.report?.alike ?? 0 > 0, part.items.last.map({ $0.isConflict || $0.isAlike }) == true {
                    HUDButton(title: "Show the rest", tint: Theme.dim) { Task { await merge.loadAll(part.plugin) } }
                }
            }
        }
    }

    @ViewBuilder
    private func more(_ count: Int, _ all: Binding<Bool>) -> some View {
        if count > Self.few, !all.wrappedValue {
            HUDButton(title: "Show all \(count)", tint: Theme.dim) { all.wrappedValue = true }
        }
    }

    private func section(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HUDLabel(text: title, color: Theme.accent, lines: nil)
            MergeText.note(text)
        }
        .padding(.top, 6)
    }

    private func sides(both: Bool) -> [(value: MergeSide?, label: String)] {
        (both ? [(value: MergeSide?.none, label: "Keep both")] : [])
            + [(value: .standalone, label: "iPhone's"), (value: .conduit, label: "Conduit's")]
    }

    private func question(_ item: MergeItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            MergeItemRow(item: item, from: merge.from, to: merge.to, versions: true)
            HUDSegments(
                options: sides(both: item.canBoth || item.isAlike),
                selection: Binding(get: { merge.answered(part, item) }, set: { merge.answer(part.plugin, item, $0) }))
        }
        .padding(.bottom, 4)
    }

    private func planChoice(_ item: MergeItem, settings: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            section(part.plugin.planTitle, "One side's is used whole. The other's is not merged into it.")
            HUDSegments(
                options: [(value: MergeSide.standalone, label: "iPhone's"), (value: .conduit, label: "Conduit's")],
                selection: Binding(get: { merge.planSide(part) }, set: { merge.usePlan(part.plugin, of: $0) }))
            let losing = merge.planSide(part).other
            let body = losing == merge.from ? item.source : item.destination
            MergeText.note("Not used, from \(losing.inText): \(MergeWords.contents(body)).", color: Theme.warn)
            if part.plugin == .fuel {
                MergeText.note("Height, sex and birth year are settings, not part of the plan\(settings ? ": see below" : ""). A plan taken without them may have no expenditure figure.")
            }
        }
    }

    private func setting(_ item: MergeItem) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HUDSwitch(title: MergeWords.setting(item), isOn: Binding(
                get: { merge.takes(part, setting: item) }, set: { merge.take(part.plugin, setting: item, $0) }))
            MergeText.note("\(merge.from.title): \(MergeWords.contents(item.source)). \(merge.to.title): \(MergeWords.contents(item.destination)).")
        }
    }
}

/// One record: its name, why, and how two versions differ.
struct MergeItemRow: View {
    let item: MergeItem
    let from: MergeSide
    let to: MergeSide
    var versions = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: item.kind == "setting" ? MergeWords.setting(item) : item.title)
                .font(Theme.body(13)).foregroundStyle(Theme.text).fixedSize(horizontal: false, vertical: true)
            if let reason = item.reason, !reason.isEmpty { MergeText.note(reason.prefix(1).uppercased() + reason.dropFirst()) }
            if versions {
                if item.source == nil || item.destination == nil {
                    MergeText.note("Removed on \(item.source == nil ? from.inText : to.inText).")
                }
                ForEach(MergeWords.differences(item.source, item.destination), id: \.field) { line in
                    MergeText.note("\(line.field): \(from.title) \(line.source), \(to.title) \(line.destination)")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// The records behind one count.
struct MergeRecordsView: View {
    let merge: StoreMerge
    let part: MergePart
    let outcome: MergeOutcome
    let done: Bool
    let back: () -> Void

    var body: some View {
        let items = part.items.filter { $0.outcome == outcome }
        ScrollView(.vertical, showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: 12) {
                HStack {
                    HUDLabel(text: "\(part.plugin.title) \u{00B7} \(done ? outcome.done : outcome.title)", color: Theme.accent, size: 12, lines: nil)
                    Spacer()
                    HUDButton(title: "Back", tint: Theme.dim, action: back)
                }
                ForEach(items) { item in
                    VStack(alignment: .leading, spacing: 2) {
                        HUDLabel(text: MergeWords.kind(item.kind, 1), size: 9)
                        MergeItemRow(item: item, from: merge.from, to: merge.to, versions: item.isConflict)
                    }
                }
                if part.next > 0 {
                    MergeText.note("Reading the rest of the list.")
                } else if items.isEmpty {
                    MergeText.note("None.")
                }
            }
            .padding(20)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
        .task(id: part.report?.plan_token) { await merge.loadAll(part.plugin) }
    }
}
