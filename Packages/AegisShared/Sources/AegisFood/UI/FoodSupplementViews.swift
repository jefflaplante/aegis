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
                        FRow(title: s.name, detail: Self.detail(s), value: Self.state(s), symbol: "pills", tint: Palette.violet)
                    }
                    .buttonStyle(.plain)
                }
                FLabel("Add", size: 9)
                HStack(spacing: 8) {
                    ForEach(SupplementWay.allCases, id: \.self) { way in
                        NavigationLink(value: FoodRoute.supplementNew(way)) {
                            FAddLabel(way.title, symbol: way.symbol, tint: Palette.violet)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Add a supplement: \(way.title)")
                    }
                }
            }
            if !model.snapshot.archivedSupplements.isEmpty {
                FPanel(title: "Archived", trailing: "\(model.snapshot.archivedSupplements.count)", symbol: "archivebox", tint: Palette.dim) {
                    FRows(data: model.snapshot.archivedSupplements) { s in
                        NavigationLink(value: FoodRoute.supplementEditor(s.id)) {
                            FRow(title: s.name, detail: s.brand ?? s.doseLabel, symbol: "pills", tint: Palette.dim)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            FoodRemindersPanel(model: model)
        }
    }

    /// What the owner still has to look at.
    static func state(_ s: Supplement) -> String? {
        s.proposed != nil ? "Change to check" : s.confirmed ? nil : "Not checked"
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
                RowOrColumn(spacing: 10) {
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
