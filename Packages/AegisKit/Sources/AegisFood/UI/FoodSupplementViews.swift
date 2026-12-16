import AegisDesign
import SwiftUI

/// Today's supplements by slot, the list of them, and the reminders.
struct FoodSupplementsView: View {
    @ObservedObject var model: FoodModel

    var body: some View {
        let lines = model.dueToday
        FScreen(model: model, title: "Supplements") {
            FPanel(title: "Today", symbol: "checklist", tint: Palette.violet) {
                if lines.isEmpty { FNote("Nothing is due today.") }
                ForEach(Slot.all.filter { slot in lines.contains { $0.slot == slot } }, id: \.self) { slot in
                    FLabel(Slot.label(slot), size: 9)
                    FoodDueLines(model: model, lines: lines.filter { $0.slot == slot })
                }
            }
            FPanel(title: "Your supplements", trailing: "\(model.snapshot.supplements.count)", symbol: "pills", tint: Palette.violet) {
                FRows(data: model.snapshot.supplements) { s in
                    NavigationLink(value: FoodRoute.supplementEditor(s.id)) {
                        FRow(title: s.name, detail: Self.detail(s), symbol: "pills", tint: Palette.violet)
                    }
                    .buttonStyle(.plain)
                }
                NavigationLink(value: FoodRoute.supplementEditor(nil)) {
                    FAddLabel("New supplement", tint: Palette.violet)
                }
                .buttonStyle(.plain)
            }
            FoodRemindersPanel(model: model)
        }
    }

    static func detail(_ s: Supplement) -> String {
        let slots = Slot.all.filter(s.schedule.slots.contains).map { Slot.label($0).lowercased() }.joined(separator: ", ")
        let days: String
        switch s.schedule.days.lowercased() {
        case "", "all": days = "every day"
        case "training": days = "training days"
        case "rest": days = "rest days"
        default: days = s.schedule.days
        }
        return [s.doseLabel, slots, days].filter { !$0.isEmpty }.joined(separator: "  ")
    }
}

/// When each slot's reminder fires, and whether it does.
struct FoodRemindersPanel: View {
    @ObservedObject var model: FoodModel

    var body: some View {
        FPanel(title: "Reminders", symbol: "bell", tint: Palette.warn) {
            ForEach(Slot.all, id: \.self) { slot in
                let time = model.reminders.time(slot)
                HStack(spacing: 10) {
                    FSwitch(title: Slot.label(slot), isOn: Binding(get: { time.on }, set: { on in set(slot) { $0.on = on } }))
                    FTimeStepper(
                        date: Binding(
                            get: {
                                FoodTime.calendar().date(bySettingHour: time.hour, minute: time.minute, second: 0, of: Date()) ?? Date()
                            },
                            set: { date in
                                let c = FoodTime.calendar().dateComponents([.hour, .minute], from: date)
                                set(slot) {
                                    $0.hour = c.hour ?? $0.hour
                                    $0.minute = c.minute ?? $0.minute
                                }
                            }),
                        step: 15, label: "\(Slot.label(slot)) reminder")
                    .disabled(!time.on)
                    .opacity(time.on ? 1 : 0.4)
                }
            }
            FNote("A reminder is not sent for a slot already recorded. \"Taken\" on the notification records the doses.")
        }
    }

    private func set(_ slot: String, _ edit: (inout ReminderSettings.SlotTime) -> Void) {
        var all = model.reminders
        var time = all.time(slot)
        edit(&time)
        all.slots[slot] = time
        model.setReminders(all)
    }
}

/// A supplement: what it is, when it is due, and what a dose carries.
struct FoodSupplementEditor: View {
    @ObservedObject var model: FoodModel
    @Environment(\.dismiss) private var dismiss
    private let original: Supplement?

    @State private var name: String
    @State private var brand: String
    @State private var doseLabel: String
    @State private var slots: Set<String>
    @State private var days: String
    @State private var weekdays: Set<String>
    /// What a dose carries: nutrient keys in the order added, and what is typed.
    @State private var keys: [String]
    @State private var adding = false
    @State private var asking = false
    @State private var amounts: [String: String]

    private static let week = ["mon", "tue", "wed", "thu", "fri", "sat", "sun"]

    init(model: FoodModel, supplementID: String?) {
        self.model = model
        let s = supplementID.flatMap { model.snapshot.supplementsByID[$0] }
        original = s
        _name = State(initialValue: s?.name ?? "")
        _brand = State(initialValue: s?.brand ?? "")
        _doseLabel = State(initialValue: s?.doseLabel ?? "")
        _slots = State(initialValue: Set(s?.schedule.slots ?? ["morning"]))
        let stored = (s?.schedule.days ?? "all").lowercased()
        let chosen = Set(stored.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }).intersection(Self.week)
        _days = State(initialValue: ["all", "training", "rest"].contains(stored) ? stored : chosen.isEmpty ? "all" : "weekdays")
        _weekdays = State(initialValue: chosen)
        let per = s?.perDose ?? [:]
        _keys = State(initialValue: NutrientInfo.all.map(\.key).filter { per[$0] != nil })
        _amounts = State(initialValue: per.mapValues(FoodUI.plain))
    }

    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty && !slots.isEmpty && (days != "weekdays" || !weekdays.isEmpty)
    }

    var body: some View {
        FScreen(model: model, title: original == nil ? "New supplement" : "Supplement") {
            FPanel(title: "Supplement", symbol: "pills", tint: Palette.violet) {
                FField(label: "Name", placeholder: "Acme vitamin D3", text: $name)
                FField(label: "Brand", placeholder: "Acme", text: $brand)
                FField(label: "Dose", placeholder: "1 softgel", text: $doseLabel)
            }
            FPanel(title: "When", symbol: "clock", tint: Palette.blue) {
                FLabel("Slots", size: 9)
                HStack(spacing: 4) {
                    ForEach(Slot.all, id: \.self) { slot in
                        FChip(text: Slot.label(slot).uppercased(), selected: slots.contains(slot)) { toggle(&slots, slot) }
                    }
                }
                FLabel("Days", size: 9)
                FSegments(
                    options: [(value: "all", label: "Every day"), (value: "training", label: "Training"), (value: "rest", label: "Rest"),
                              (value: "weekdays", label: "Chosen")],
                    selection: $days)
                if days == "weekdays" {
                    HStack(spacing: 4) {
                        ForEach(Self.week, id: \.self) { day in
                            FChip(text: day.uppercased(), selected: weekdays.contains(day)) { toggle(&weekdays, day) }
                        }
                    }
                }
            }
            FPanel(title: "A dose carries", symbol: "list.bullet", tint: Palette.ok) {
                if keys.isEmpty { FNote("Nothing yet. Add what the label lists, or leave it empty.") }
                ForEach(keys, id: \.self) { key in
                    let info = NutrientInfo.info(key)
                    HStack(spacing: 8) {
                        Text(info?.label ?? key).font(FoodStyle.body(13)).foregroundStyle(Palette.dim)
                        Spacer(minLength: 8)
                        FField(label: "", text: Binding(get: { amounts[key] ?? "" }, set: { amounts[key] = $0 }), keyboard: .decimal)
                            .frame(width: 96)
                            .accessibilityLabel(info?.label ?? key)
                        Text(FoodUI.unit(info?.unit ?? "")).font(FoodStyle.mono(10)).foregroundStyle(Palette.dim)
                            .frame(width: 30, alignment: .leading)
                        FIconButton(symbol: "minus", label: "Remove \(info?.label ?? key)", size: 32) {
                            keys.removeAll { $0 == key }
                            amounts[key] = nil
                        }
                    }
                }
                Button { adding.toggle() } label: {
                    FLabel(adding ? "Close the list" : "Add a nutrient", color: Palette.accent, size: 11)
                        .frame(maxWidth: .infinity, minHeight: FoodStyle.minTarget)
                        .overlay(FChamfer(cut: 7).strokeBorder(Palette.accent.opacity(0.5), lineWidth: 1))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if adding {
                    // The app's own list where the system's menu would be.
                    VStack(spacing: 0) {
                        ForEach(NutrientInfo.all.filter { !keys.contains($0.key) && $0.key != Alcohol.key }, id: \.key) { info in
                            Button {
                                keys.append(info.key)
                                adding = false
                            } label: {
                                HStack {
                                    Text(info.label).font(FoodStyle.body(13)).foregroundStyle(Palette.text)
                                    Spacer(minLength: 8)
                                    Text(FoodUI.unit(info.unit)).font(FoodStyle.mono(10)).foregroundStyle(Palette.dim)
                                }
                                .frame(minHeight: 36)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            FRule()
                        }
                    }
                    .padding(.horizontal, 10)
                    .overlay(FChamfer(cut: 7).strokeBorder(Palette.line, lineWidth: 1))
                }
            }
            FButton("Save", prominent: true, wide: true) { save() }.disabled(!canSave)
            if original != nil {
                if asking {
                    FConfirm(
                        question: "Archive \(original?.name ?? "this supplement")? Doses already recorded stay; it is no longer due.",
                        action: "Archive", onCancel: { asking = false },
                        onConfirm: {
                            if let original { model.archive(original) }
                            dismiss()
                        })
                } else {
                    FButton("Archive", tint: Palette.crit, wide: true) { asking = true }
                }
            }
        }
    }

    private func toggle(_ set: inout Set<String>, _ value: String) {
        if set.contains(value) { set.remove(value) } else { set.insert(value) }
    }

    private func save() {
        var per: Nutrients = [:]
        for key in keys {
            if let v = FoodUI.parse(amounts[key] ?? ""), v > 0 { per[key] = v }
        }
        let schedule = Schedule(
            slots: Slot.all.filter(slots.contains),
            days: days == "weekdays" ? Self.week.filter(weekdays.contains).joined(separator: ",") : days)
        var s = original ?? Supplement(name: "", schedule: schedule)
        s.name = name.trimmingCharacters(in: .whitespaces)
        let brandText = brand.trimmingCharacters(in: .whitespaces)
        s.brand = brandText.isEmpty ? nil : brandText
        s.doseLabel = doseLabel.trimmingCharacters(in: .whitespaces)
        s.perDose = per
        s.schedule = schedule
        model.save(s)
        dismiss()
    }
}
