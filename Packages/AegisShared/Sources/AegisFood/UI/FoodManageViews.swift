import AegisDesign
import SwiftUI

/// The owner's foods: every one, to change, archive or bring back.
struct FoodLibraryView: View {
    @ObservedObject var model: FoodModel
    @State private var query = ""
    @State private var showArchived = false
    @State private var asking: String?

    private var foods: [Food] {
        let words = query.lowercased().split(separator: " ")
        return model.snapshot.foods.values
            .filter { food in
                (food.archived ?? false) == showArchived
                    && words.allSatisfy { (food.name + " " + (food.brand ?? "")).lowercased().contains($0) }
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        let list = foods
        FScreen(model: model, title: "Your foods") {
            FPanel(title: showArchived ? "Archived" : "Foods", trailing: "\(list.count)", symbol: "leaf", tint: Palette.ok) {
                FField(label: "", placeholder: "Find a food", text: $query)
                FSegments(options: [(value: false, label: "In use"), (value: true, label: "Archived")], selection: $showArchived)
                if list.isEmpty { FNote(showArchived ? "Nothing archived." : "No foods here yet. Search, Scan and Quick add them.") }
                FRows(data: list) { food in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            NavigationLink(value: FoodRoute.foodEditor(id: food.id, barcode: nil, name: nil, plate: false)) {
                                FRow(
                                    title: food.name, detail: [food.brand, "per 100 g"].compactMap { $0 }.joined(separator: " · "),
                                    symbol: food.drink != nil ? "wineglass" : "leaf",
                                    tint: food.drink != nil ? FMacroTint.alcohol : Palette.ok, figures: FoodUI.figures(food.per100g))
                            }
                            .buttonStyle(.plain)
                            if showArchived {
                                FIconButton(symbol: "arrow.uturn.backward", label: "Bring back \(food.name)", size: 36) { model.restore(food) }
                            } else {
                                FIconButton(symbol: "archivebox", label: "Archive \(food.name)", tint: Palette.dim, size: 36) {
                                    asking = asking == food.id ? nil : food.id
                                }
                            }
                        }
                        if asking == food.id {
                            FConfirm(
                                question: "Archive \(food.name)? Days and meals that use it keep it; it is no longer offered.",
                                action: "Archive", onCancel: { asking = nil },
                                onConfirm: {
                                    model.archive(food)
                                    asking = nil
                                })
                        }
                    }
                }
                NavigationLink(value: FoodRoute.foodEditor(id: nil, barcode: nil, name: query.isEmpty ? nil : query, plate: false)) {
                    FAddLabel("New food")
                }
                .buttonStyle(.plain)
                NavigationLink(value: FoodRoute.bottleEditor(id: nil, barcode: nil, name: query.isEmpty ? nil : query, logs: false)) {
                    FAddLabel("New drink", symbol: "wineglass", tint: FMacroTint.alcohol)
                }
                .buttonStyle(.plain)
                FNote("A food is archived, not deleted: the days it was logged on still need it.", color: Palette.faint)
            }
        }
    }
}

/// Weight and waist typed in by hand: add one, change it, take it back.
struct FoodBodyView: View {
    @ObservedObject var model: FoodModel
    @State private var kind = HandReading.Kind.weight
    @State private var typed = ""
    @State private var at = Date()
    /// The reading being changed; nil adds a new one.
    @State private var editing: HandReading?
    @State private var asking: String?
    @State private var said: String?

    private var metric: Bool { model.units == "metric" }
    private var unit: String { kind == .weight ? (metric ? "kg" : "lb") : (metric ? "cm" : "in") }

    /// What was typed, in kg or cm.
    private var value: Double? {
        guard let v = FoodUI.parse(typed), v > 0 else { return nil }
        if metric { return v }
        return kind == .weight ? v * FoodMath.kgPerLb : v * 2.54
    }

    private func shown(_ r: HandReading) -> String {
        switch r.kind {
        case .weight: return FoodFormat.weight(kg: r.value, units: model.units)
        case .waist: return metric ? "\(FoodFormat.num(r.value)) cm" : "\(FoodFormat.num(r.value / 2.54)) in"
        }
    }

    var body: some View {
        let tint = kind == .weight ? Palette.blue : Palette.violet
        FScreen(model: model, title: "Weight and waist") {
            FPanel(title: editing == nil ? "Add a reading" : "Change a reading", symbol: "scalemass", tint: tint) {
                FSegments(
                    options: [(value: HandReading.Kind.weight, label: "Weight"), (value: .waist, label: "Waist")], selection: $kind,
                    symbols: [.weight: "scalemass", .waist: "ruler"], tints: [.weight: Palette.blue, .waist: Palette.violet]
                )
                .disabled(editing != nil)
                HStack(alignment: .bottom, spacing: 8) {
                    FField(label: kind == .weight ? "Weight" : "Waist", placeholder: kind == .weight ? "80.0" : "85", text: $typed, keyboard: .decimal)
                        .frame(width: FoodStyle.scaled(140))
                    Text(unit).font(FoodStyle.mono(12)).foregroundStyle(Palette.dim).padding(.bottom, 12)
                    Spacer()
                }
                FTimeStepper(date: $at, step: 15, showsDay: true, label: "Taken")
                HStack(spacing: 8) {
                    if editing != nil { FButton("Cancel", tint: Palette.dim, wide: true) { reset() } }
                    FButton(editing == nil ? "Save" : "Save the change", tint: tint, prominent: true, wide: true) { save() }
                        .disabled(value == nil)
                }
                if let said { FNote(said, color: Palette.text) }
                FNote("Readings from a scale come in through Apple Health by themselves. One typed here counts toward the trend the same way.", color: Palette.faint)
            }
            FPanel(title: "Typed on this phone", trailing: "\(model.handReadings.count)", symbol: "list.bullet") {
                if model.handReadings.isEmpty { FNote("None yet.") }
                FRows(data: model.handReadings) { r in
                    let rowTint = r.kind == .weight ? Palette.blue : Palette.violet
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            FRow(
                                title: shown(r), detail: "\(FoodUI.day(String(r.at.prefix(10)))) \(FoodUI.clock(r.at))", chevron: false,
                                symbol: r.kind == .weight ? "scalemass" : "ruler", tint: rowTint)
                            FIconButton(symbol: "pencil", label: "Change this reading", size: 36) { edit(r) }
                            FIconButton(symbol: "trash", label: "Remove this reading", tint: Palette.crit, size: 36) {
                                FoodUI.dismissKeyboard()
                                asking = asking == r.id ? nil : r.id
                            }
                        }
                        if asking == r.id {
                            FConfirm(
                                question: "Remove this reading? It leaves the trend too.", action: "Remove", onCancel: { asking = nil },
                                onConfirm: {
                                    model.remove(r)
                                    asking = nil
                                    if editing?.id == r.id { reset() }
                                })
                        }
                    }
                }
                FNote("Readings from Apple Health are changed in the Health app; the change follows here.", color: Palette.faint)
            }
        }
    }

    private func edit(_ r: HandReading) {
        editing = r
        kind = r.kind
        at = FoodTime.date(stamp: r.at) ?? Date()
        let v = metric ? r.value : (r.kind == .weight ? r.value / FoodMath.kgPerLb : r.value / 2.54)
        typed = FoodFormat.num(v)
        said = nil
    }

    private func reset() {
        editing = nil
        typed = ""
        at = Date()
    }

    private func save() {
        guard let value else { return }
        FoodUI.dismissKeyboard()
        let reading = HandReading(id: editing?.id ?? FoodID.new(), kind: kind, at: FoodTime.stamp(at), value: value)
        if model.save(reading) {
            said = editing == nil ? "Saved." : "Changed."
            reset()
        } else {
            let range = HandReading.allowed(kind)
            said = "That is outside what can be recorded (\(FoodFormat.whole(range.lowerBound)) to \(FoodFormat.whole(range.upperBound)) \(kind == .weight ? "kg" : "cm"))."
        }
    }
}

/// The daily target set by hand, in place of the one a phase or a
/// check-in worked out.
struct FoodTargetEditor: View {
    @ObservedObject var model: FoodModel
    @Environment(\.dismiss) private var dismiss
    @State private var kcal: String
    @State private var protein: String
    @State private var fat: String
    @State private var training: String
    @State private var rest: String

    init(model: FoodModel) {
        self.model = model
        let t = model.snapshot.target
        // Plain digits: a grouped "2,350" would not read back as a number.
        func text(_ v: Double?) -> String { v.map { $0 > 0 ? FoodUI.plain($0.rounded()) : "" } ?? "" }
        _kcal = State(initialValue: text(t?.avgKcal))
        _protein = State(initialValue: text(t?.proteinG))
        _fat = State(initialValue: text(t?.fatG))
        _training = State(initialValue: text(t?.trainingKcal))
        _rest = State(initialValue: text(t?.restKcal))
    }

    /// Carbs are what is left of the energy once protein and fat are paid for.
    private var carbs: Double? {
        guard let e = FoodUI.parse(kcal), let p = FoodUI.parse(protein), let f = FoodUI.parse(fat) else { return nil }
        return max(0, (e - p * 4 - f * 9) / 4)
    }

    /// Carbs on a training day and on a rest day, once both are typed.
    private var dayCarbs: String? {
        guard let p = FoodUI.parse(protein), let f = FoodUI.parse(fat), let t = FoodUI.parse(training), let r = FoodUI.parse(rest),
              t > 0, r > 0 else { return nil }
        let target = Target(avgKcal: 0, proteinG: p, fatG: f)
        return "Carbs: \(FoodFormat.whole(target.carbs(atKcal: t))) g on a training day, \(FoodFormat.whole(target.carbs(atKcal: r))) g on a rest day."
    }

    var body: some View {
        FScreen(model: model, title: "Target") {
            FPanel(title: "Average day", symbol: "target", tint: FMacroTint.kcal) {
                FField(label: "Energy, kcal", placeholder: "2400", text: $kcal, keyboard: .decimal, labelTint: FMacroTint.kcal)
                HStack(alignment: .bottom, spacing: 8) {
                    FField(label: "Protein, g", placeholder: "150", text: $protein, keyboard: .decimal, labelTint: FMacroTint.protein)
                    FField(label: "Fat, g", placeholder: "70", text: $fat, keyboard: .decimal, labelTint: FMacroTint.fat)
                }
                HStack(spacing: 6) {
                    Rectangle().fill(FMacroTint.carbs).frame(width: 6, height: 6)
                    FLabel("Carbs", color: FMacroTint.carbs, size: 9)
                    Spacer()
                    Text(carbs.map { "\(FoodFormat.whole($0)) g on an average day" } ?? "what the energy leaves")
                        .font(FoodStyle.mono(11)).foregroundStyle(Palette.dim)
                }
            }
            FPanel(title: "Training and rest days", trailing: "optional", symbol: "figure.strengthtraining.traditional", tint: Palette.violet) {
                HStack(alignment: .bottom, spacing: 8) {
                    FField(label: "Training day, kcal", placeholder: "same", text: $training, keyboard: .decimal)
                    FField(label: "Rest day, kcal", placeholder: "same", text: $rest, keyboard: .decimal)
                }
                if let split = dayCarbs { FNote(split, color: Palette.dim) }
                FNote("Left empty, every day gets the same energy.", color: Palette.faint)
            }
            FButton("Set target", prominent: true, wide: true) {
                guard let e = FoodUI.parse(kcal) else { return }
                model.setTarget(
                    avgKcal: e, proteinG: FoodUI.parse(protein), fatG: FoodUI.parse(fat), trainingKcal: FoodUI.parse(training),
                    restKcal: FoodUI.parse(rest))
                dismiss()
            }
            .disabled((FoodUI.parse(kcal) ?? 0) <= 0)
            FNote("It holds from today. A coached phase proposes a new one at the next weekly check-in; a target cannot be cleared, only replaced.", color: Palette.faint)
        }
    }
}

/// Scan a barcode into the owner's foods, from the meal builder.
struct FoodScanIntoLibrary: View {
    @ObservedObject var model: FoodModel
    @State private var libraryOnly = true

    var body: some View {
        FScreen(model: model, title: "Scan a food") {
            FoodScanTab(model: model, libraryOnly: $libraryOnly)
            FNote("What is scanned is saved to your foods. Go back and it is in the list to add.", color: Palette.faint)
        }
    }
}
