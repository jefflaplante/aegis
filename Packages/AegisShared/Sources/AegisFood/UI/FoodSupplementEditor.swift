import AegisDesign
import SwiftUI

/// How a supplement's figures get here.
enum SupplementWay: String, CaseIterable, Hashable, Sendable {
    case scan, photo, type

    var title: String {
        switch self {
        case .scan: return "Scan"
        case .photo: return "Photo"
        case .type: return "Type"
        }
    }

    var symbol: String {
        switch self {
        case .scan: return "barcode.viewfinder"
        case .photo: return "camera"
        case .type: return "keyboard"
        }
    }
}

/// A supplement: what the label says a serving holds, how much is taken
/// and when. A new one starts from its barcode or a photo of its label,
/// and one already kept can be read from its label again. Nothing from a
/// label is saved before the owner has seen it here beside its text.
struct FoodSupplementEditor: View {
    @ObservedObject var model: FoodModel
    @Environment(\.dismiss) private var dismiss

    @State private var draft: SupplementDraft
    /// Where a label is being read from, while one is.
    @State private var way: SupplementWay?
    @State private var photo: Data?
    @State private var adding = false
    @State private var asking = false
    /// The owner's supplement that has the barcode just scanned.
    @State private var twin: String?

    init(model: FoodModel, supplementID: String?, way: SupplementWay = .type) {
        self.model = model
        _draft = State(initialValue: SupplementDraft(supplementID.flatMap { model.snapshot.supplementsByID[$0] }, today: model.today))
        _way = State(initialValue: way == .type ? nil : way)
    }

    /// The record as it is now: a decision made here changes it.
    private var kept: Supplement? { draft.original.flatMap { model.snapshot.supplementsByID[$0.id] } }

    var body: some View {
        FScreen(model: model, title: draft.original == nil ? "New supplement" : "Supplement") {
            if let kept { decision(kept) }
            if let way {
                FoodLabelCapture(model: model, way: way, photo: $photo, barcode: draft.barcode) { label, existing in
                    take(label, existing)
                } onCode: { code, existing in
                    draft.barcode = code
                    twin = existing
                } onType: { self.way = nil }
            }
            if let twin, twin != draft.original?.id, let have = model.snapshot.supplementsByID[twin] { twinPanel(have) }
            if way == nil {
                if let label = draft.label { FoodLabelReview(model: model, draft: $draft, label: label, photo: photo) }
                what
                serving
                holds
                when
                if !draft.changes.isEmpty { changes }
                if let problem = draft.problem { FNote(problem, color: Palette.text) }
                FButton("Save", prominent: true, wide: true) {
                    model.save(draft.supplement)
                    dismiss()
                }
                .disabled(draft.problem != nil)
                if draft.original != nil { existing }
            }
        }
        .holdsSwipeBack(whileChanged: draft)
    }

    private func take(_ label: SupplementLabel, _ existing: String?) {
        draft.apply(label)
        twin = existing
        way = nil
    }

    // MARK: A decision to make

    @ViewBuilder private func decision(_ s: Supplement) -> some View {
        if let proposal = s.proposed {
            FPanel(title: "Change to check", symbol: "arrow.left.arrow.right", tint: Palette.warn) {
                FNote("Proposed \(FoodUI.day(String(proposal.at.prefix(10)))). It counts for nothing until you confirm it.", color: Palette.text)
                if let now = proposal.now {
                    FoodChangeRows(changes: SupplementDraft.changes(s, now))
                    FNote(Self.from(proposal.appliesFrom))
                    HStack(spacing: 8) {
                        FButton("Drop", wide: true) { settle(s, accept: false) }
                        FButton("Confirm", prominent: true, wide: true) { settle(s, accept: true) }
                    }
                } else {
                    FNote("It no longer fits this supplement as it is now.")
                    FButton("Drop", wide: true) { settle(s, accept: false) }
                }
            }
        } else if !s.confirmed {
            FPanel(title: "Not checked yet", symbol: "questionmark.circle", tint: Palette.warn) {
                FNote("This was added for you. Compare it with the bottle, then confirm it or change it below.", color: Palette.text)
                FButton("Confirm as it is", prominent: true, wide: true) { settle(s, accept: true) }
            }
        }
    }

    private func settle(_ s: Supplement, accept: Bool) {
        model.decide(s, accept: accept)
        draft = SupplementDraft(model.snapshot.supplementsByID[s.id], today: model.today)
    }

    private static func from(_ day: String?) -> String {
        switch day {
        case nil, "": return "It would count from the day you confirm it. Earlier doses keep the figures they had."
        case Supplement.start: return "It would count for every dose already recorded too."
        case let day?: return "It would count from \(FoodUI.day(day)). Doses before that keep the figures they had."
        }
    }

    private func twinPanel(_ have: Supplement) -> some View {
        FPanel(title: "You have this one", symbol: "barcode", tint: Palette.warn) {
            FNote("\(have.name) has this barcode already. Change it instead of adding a second.", color: Palette.text)
            FButton("Change \(have.name)", wide: true) {
                let label = draft.label
                draft = SupplementDraft(have, today: model.today)
                if let label { draft.apply(label) }
                twin = nil
                way = nil
            }
        }
    }

    // MARK: The fields

    private var what: some View {
        FPanel(title: "Supplement", symbol: "pills", tint: Palette.violet) {
            FField(label: "Name", placeholder: "Acme vitamin D3", text: $draft.name)
            FField(label: "Brand", placeholder: "Acme", text: $draft.brand)
            FField(label: "Barcode", placeholder: "none", text: $draft.barcode, keyboard: .digits)
            FField(label: "Note", placeholder: "none", text: $draft.note)
        }
    }

    private var serving: some View {
        FPanel(title: "Serving and dose", symbol: "circle.grid.2x1", tint: Palette.blue) {
            HStack(alignment: .bottom, spacing: 8) {
                FField(label: "A serving on the label", placeholder: "2 capsules", text: $draft.servingLabel)
                FField(label: "Units", placeholder: "2", text: $draft.servingUnits, keyboard: .decimal).frame(width: FoodStyle.scaled(72))
            }
            HStack(alignment: .bottom, spacing: 8) {
                FField(label: "What you take at a time", placeholder: "1 capsule", text: $draft.doseLabel)
                FField(label: "Units", placeholder: "1", text: $draft.doseUnits, keyboard: .decimal).frame(width: FoodStyle.scaled(72))
            }
            FNote("Units are capsules, scoops or drops. Taking 1 of a serving of 2 counts half of what the label lists.")
        }
    }

    private var holds: some View {
        FPanel(title: "A serving holds", symbol: "list.bullet", tint: Palette.ok) {
            if draft.keys.isEmpty { FNote("Nothing yet. Add what the label lists, or leave it empty.") }
            ForEach(draft.keys, id: \.self) { key in nutrient(key) }
            Button { adding.toggle() } label: {
                FLabel(adding ? "Close the list" : "Add a nutrient", color: Palette.accent, size: 11)
                    .padding(.vertical, TextSize.rowPadding).frame(maxWidth: .infinity, minHeight: FoodStyle.minTarget)
                    .overlay(FChamfer(cut: 7).strokeBorder(Palette.accent.opacity(0.5), lineWidth: 1))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if adding { nutrientList }
            if !draft.other.isEmpty {
                FRule()
                FLabel("Also in it, counted in nothing", size: 9)
                ForEach(Array(draft.other.enumerated()), id: \.offset) { index, item in
                    HStack(spacing: 8) {
                        Text(SupplementDraft.words(item)).font(FoodStyle.body(13)).foregroundStyle(Palette.dim)
                        Spacer(minLength: 8)
                        FIconButton(symbol: "minus", label: "Remove \(item.name)", size: 32) { draft.other.remove(at: index) }
                    }
                }
            }
        }
    }

    private func nutrient(_ key: String) -> some View {
        let info = NutrientInfo.info(key)
        let title = info?.label ?? key
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(FoodStyle.body(13)).foregroundStyle(Palette.text)
                if let form = draft.forms[key], !form.isEmpty {
                    Text("as \(form)").font(FoodStyle.body(11)).foregroundStyle(Palette.dim).lineLimit(2)
                } else if let whole = info?.partOf.flatMap({ $0 == "omega3" ? nil : NutrientInfo.info($0) }) {
                    Text("part of the \(whole.label.lowercased())").font(FoodStyle.body(11)).foregroundStyle(Palette.dim)
                }
            }
            Spacer(minLength: 8)
            FField(label: "", text: Binding(get: { draft.amounts[key] ?? "" }, set: { draft.amounts[key] = $0 }), keyboard: .decimal)
                .frame(width: FoodStyle.scaled(96))
                .accessibilityLabel(title)
            Text(FoodUI.unit(info?.unit ?? "")).font(FoodStyle.mono(10)).foregroundStyle(Palette.dim)
                .frame(width: FoodStyle.scaled(30), alignment: .leading)
            FIconButton(symbol: "minus", label: "Remove \(title)", size: 32) { draft.remove(key) }
        }
    }

    /// The app's own list where the system's menu would be.
    private var nutrientList: some View {
        VStack(spacing: 0) {
            ForEach(NutrientInfo.all.filter { !draft.keys.contains($0.key) && $0.key != Alcohol.key }, id: \.key) { info in
                Button {
                    draft.set(info.key, "")
                    adding = false
                } label: {
                    HStack {
                        Text(info.label).font(FoodStyle.body(13)).foregroundStyle(Palette.text)
                        Spacer(minLength: 8)
                        Text(FoodUI.unit(info.unit)).font(FoodStyle.mono(10)).foregroundStyle(Palette.dim)
                    }
                    .frame(minHeight: FoodStyle.scaled(36))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                FRule()
            }
        }
        .padding(.horizontal, 10)
        .overlay(FChamfer(cut: 7).strokeBorder(Palette.line, lineWidth: 1))
    }

    private var when: some View {
        FPanel(title: "When", symbol: "clock", tint: Palette.blue) {
            FLabel("Slots", size: 9)
            HStack(spacing: 4) {
                ForEach(Slot.all, id: \.self) { slot in
                    FChip(text: Slot.label(slot).capitals, selected: draft.slots.contains(slot)) { toggle(&draft.slots, slot) }
                }
            }
            FLabel("Days", size: 9)
            FSegments(
                options: [(value: "all", label: "Every day"), (value: "training", label: "Training"), (value: "rest", label: "Rest"),
                          (value: "weekdays", label: "Chosen")],
                selection: $draft.days)
            if draft.days == "weekdays" {
                HStack(spacing: 4) {
                    ForEach(SupplementDraft.week, id: \.self) { day in
                        FChip(text: day.capitals, selected: draft.weekdays.contains(day)) { toggle(&draft.weekdays, day) }
                    }
                }
            }
        }
    }

    private func toggle(_ set: inout Set<String>, _ value: String) {
        if set.contains(value) { set.remove(value) } else { set.insert(value) }
    }

    // MARK: One already kept

    private var changes: some View {
        FPanel(title: "What changes", trailing: "for one dose", symbol: "arrow.left.arrow.right", tint: Palette.warn) {
            FoodChangeRows(changes: draft.changes)
            if draft.changesAmounts {
                FLabel("Counts from", size: 9)
                FSegments(
                    options: [(value: SupplementDraft.From.today, label: "Today"), (value: .day, label: "A day"), (value: .start, label: "The start")],
                    selection: $draft.from)
                switch draft.from {
                case .today: FNote("For a new bottle. Doses before today keep the figures they had.")
                case .start: FNote("For a mistake put right. Every dose already recorded counts the new figures.")
                case .day:
                    HStack(spacing: 6) {
                        FIconButton(symbol: "chevron.left", label: "A day earlier", size: 32) { move(-1) }
                        Text(FoodUI.day(draft.fromDay)).font(FoodStyle.mono(12)).foregroundStyle(Palette.text).frame(minWidth: FoodStyle.scaled(110))
                        FIconButton(symbol: "chevron.right", label: "A day later", size: 32) { move(1) }
                            .disabled(draft.fromDay >= model.today)
                    }
                    FNote("Doses before that day keep the figures they had.")
                }
            }
        }
    }

    private func move(_ days: Int) {
        guard let date = FoodTime.date(day: draft.fromDay), let to = FoodTime.calendar().date(byAdding: .day, value: days, to: date) else { return }
        draft.fromDay = min(FoodTime.day(to), model.today)
    }

    @ViewBuilder private var existing: some View {
        FPanel(title: "Label", symbol: "text.viewfinder", tint: Palette.violet) {
            if let s = draft.original, let from = SupplementSource.label(s.source) {
                FNote("Figures from \(from)\(s.sourceDate.map { ", \(FoodUI.day($0))" } ?? "").")
            }
            FNote("A new bottle, or a doubt? Read the label again and compare before you save.")
            HStack(spacing: 8) {
                ForEach([SupplementWay.scan, .photo], id: \.self) { w in
                    Button { way = w } label: { FAddLabel(w == .scan ? "Scan again" : "Label photo", symbol: w.symbol, tint: Palette.violet) }
                        .buttonStyle(.plain)
                }
            }
        }
        if let s = draft.original {
            if s.isArchived {
                FButton("Bring back", wide: true) {
                    model.restore(s)
                    dismiss()
                }
            } else if asking {
                FConfirm(
                    question: "Archive \(s.name)? Doses already recorded stay and stay counted; it is no longer due.",
                    action: "Archive", onCancel: { asking = false },
                    onConfirm: {
                        model.archive(s)
                        dismiss()
                    })
            } else {
                FButton("Archive", tint: Palette.crit, wide: true) { asking = true }
            }
        }
    }
}

/// What was, struck through, and what is now.
struct FoodChangeRows: View {
    let changes: [SupplementDraft.Change]

    var body: some View {
        if changes.isEmpty { FNote("Nothing about it is different.") }
        ForEach(changes) { change in
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(change.title).font(FoodStyle.body(13)).foregroundStyle(Palette.dim)
                Spacer(minLength: 8)
                Text(change.was).font(FoodStyle.mono(12)).foregroundStyle(Palette.dim).strikethrough().multilineTextAlignment(.trailing)
                Image(systemName: "arrow.right").font(FoodStyle.mono(9)).foregroundStyle(Palette.dim)
                Text(change.now).font(FoodStyle.mono(12)).foregroundStyle(Palette.text).multilineTextAlignment(.trailing)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(change.title), was \(change.was), now \(change.now)")
        }
    }
}

/// The label's own text beside what is kept of it, with what needs the
/// owner's eye first.
struct FoodLabelReview: View {
    @ObservedObject var model: FoodModel
    @Binding var draft: SupplementDraft
    let label: SupplementLabel
    let photo: Data?
    @State private var showsAll = false

    var body: some View {
        let rows = label.rows ?? []
        let marked = rows.filter { $0.review != nil }
        let open = marked.filter { !answered($0) }
        FPanel(title: "Compare with the label", trailing: open.isEmpty ? nil : "\(open.count) to check", symbol: "text.viewfinder", tint: Palette.violet) {
            FNote("Read from \(SupplementSource.label(label.source) ?? "the label")\(label.sourceDate.map { ", \(FoodUI.day($0))" } ?? ""). Nothing is saved yet.", color: Palette.text)
            if label.offMarket ?? false { FNote("The database says this label is no longer sold. Compare it with your bottle.", color: Palette.warn) }
            ForEach(Array(marked.enumerated()), id: \.offset) { _, row in line(row) }
            ForEach(draft.questions, id: \.key) { question in
                FLabel("\(NutrientInfo.info(question.key)?.label ?? question.key): form?", size: 9)
                HStack(spacing: 6) {
                    ForEach(question.answers, id: \.label) { answer in
                        FChip(text: answer.label, selected: draft.answered[question.key] == answer.label) { draft.answer(question, answer) }
                    }
                }
            }
            let rest = rows.filter { $0.review == nil }
            if !rest.isEmpty {
                Button { showsAll.toggle() } label: {
                    FLabel(showsAll ? "Hide the rows that read cleanly" : "Show the \(rest.count) that read cleanly", color: Palette.accent, size: 10)
                        .padding(.vertical, TextSize.rowPadding).frame(maxWidth: .infinity, minHeight: FoodStyle.minTarget, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if showsAll { ForEach(Array(rest.enumerated()), id: \.offset) { _, row in line(row) } }
            }
            if !label.unread.isEmpty {
                FLabel("Text that was no row", size: 9)
                ForEach(Array(label.unread.enumerated()), id: \.offset) { _, text in FNote(text) }
            }
            FoodAskAssistant(model: model, photo: photo)
        }
    }

    /// Whether the owner has said what the row's label left out.
    private func answered(_ row: LabelRead) -> Bool {
        row.key.map { draft.answered[$0] != nil } ?? false
    }

    private func line(_ row: LabelRead) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if row.review != nil, answered(row) {
                    Image(systemName: "checkmark").font(FoodStyle.mono(11)).foregroundStyle(Palette.ok)
                        .accessibilityLabel("Answered")
                } else if row.review != nil {
                    Image(systemName: "exclamationmark.triangle").font(FoodStyle.mono(11)).foregroundStyle(Palette.warn)
                        .accessibilityLabel("Check")
                }
                Text(row.text).font(FoodStyle.mono(12)).foregroundStyle(Palette.text)
                Spacer(minLength: 8)
                Text(kept(row)).font(FoodStyle.mono(12)).foregroundStyle(Palette.dim).multilineTextAlignment(.trailing)
            }
            if let words = row.review ?? row.note { FNote(words) }
        }
        .accessibilityElement(children: .combine)
    }

    private func kept(_ row: LabelRead) -> String {
        if answered(row), let key = row.key, let amount = draft.amounts[key] {
            return "\(amount) \(FoodUI.unit(NutrientInfo.info(key)?.unit ?? ""))"
        }
        guard let key = row.key, let amount = row.amount, amount > 0 else { return row.key == nil ? "not counted" : "no figure" }
        return "\(SupplementDraft.fine(amount)) \(FoodUI.unit(row.unit ?? NutrientInfo.info(key)?.unit ?? ""))"
    }
}
