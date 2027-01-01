import AegisDesign
import SwiftUI

/// The goal screen: the phase in force, a form for the next one, and the
/// expenditure figure it all rests on. It has no navigation of its own,
/// so it can be pushed from the log sheet or shown by the app.
public struct FoodGoalView: View {
    @ObservedObject var model: FoodModel

    @State private var kind: String
    @State private var goal: String
    @State private var rate: Double
    @State private var proteinPerKg: Double
    @State private var shift: Bool
    @State private var sent = false
    @State private var style: String
    @State private var ending = false
    @State private var asking = false

    private static let rates = [0.25, 0.4, 0.5, 0.75, 1.0]
    private static let kinds = ["cut", "maintain", "bulk", "recomp"]
    private static let diets = ["none", "pescatarian", "vegetarian"]

    public init(model: FoodModel) {
        self.model = model
        let phase = model.snapshot.phase
        _kind = State(initialValue: phase.map(\.kind).flatMap { Self.kinds.contains($0) ? $0 : nil } ?? "maintain")
        _goal = State(initialValue: phase?.goalKg.map { FoodFormat.num(model.units == "metric" ? $0 : $0 / FoodMath.kgPerLb) } ?? "")
        _rate = State(initialValue: phase.map(\.ratePctWeek).flatMap { Self.rates.contains($0) ? $0 : nil } ?? 0.5)
        _proteinPerKg = State(initialValue: min(2.4, max(1.2, model.snapshot.settings.proteinGPerKg ?? 1.6)))
        _shift = State(initialValue: phase?.shiftTraining ?? false)
        _style = State(initialValue: phase?.style == "manual" ? "manual" : "coached")
    }

    private var metric: Bool { model.units == "metric" }
    private var unit: String { metric ? "kg" : "lb" }
    private var goalKg: Double? { FoodUI.parse(goal).flatMap { $0 > 0 ? (metric ? $0 : $0 * FoodMath.kgPerLb) : nil } }
    private var trendKg: Double? { model.snapshot.expenditure?.trendKg ?? model.snapshot.phase?.startTrendKg }
    private var moves: Bool { kind == "cut" || kind == "bulk" }
    /// Protein is set against the goal weight, or the trend when no goal is given.
    private var proteinG: Double? { (goalKg ?? trendKg).map { (proteinPerKg * $0).rounded() } }

    public var body: some View {
        FScreen(model: model, title: "Goal") {
            if let phase = model.snapshot.phase { summary(phase) }
            targetPanel
            FPanel(title: model.snapshot.phase == nil ? "Start a phase" : "Change the phase", symbol: "slider.horizontal.3") {
                FSegments(options: Self.kinds.map { (value: $0, label: $0) }, selection: $kind)
                HStack(alignment: .bottom, spacing: 8) {
                    FField(label: "Goal weight", placeholder: "none", text: $goal, keyboard: .decimal).frame(width: FoodStyle.scaled(140))
                    Text(unit).font(FoodStyle.mono(12)).foregroundStyle(Palette.dim).padding(.bottom, 12)
                }
                if moves {
                    FLabel("Rate, % of body weight a week", size: 9)
                    FSegments(options: Self.rates.map { (value: $0, label: FoodUI.plain($0)) }, selection: $rate)
                    FNote(rateWords, color: Palette.text)
                }
                if kind == "recomp" { recompPreview }
                FLabel("Protein, g per kg of goal weight", size: 9)
                HStack(spacing: 8) {
                    FIconButton(symbol: "minus", label: "Less protein") { proteinPerKg = max(1.2, ((proteinPerKg - 0.1) * 10).rounded() / 10) }
                    Text(String(format: "%.1f", proteinPerKg)).font(FoodStyle.display(22)).foregroundStyle(FMacroTint.protein).monospacedDigit()
                        .frame(width: FoodStyle.scaled(60))
                    FIconButton(symbol: "plus", label: "More protein") { proteinPerKg = min(2.4, ((proteinPerKg + 0.1) * 10).rounded() / 10) }
                    Spacer(minLength: 8)
                    Text(proteinG.map { "\(FoodFormat.whole($0)) g a day" } ?? "needs a weight").font(FoodStyle.mono(12))
                        .foregroundStyle(Palette.dim)
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Protein per kilogram")
                .accessibilityValue(String(format: "%.1f", proteinPerKg))
                FSwitch(title: "Training days get 150 kcal more, rest days less; the week sums the same", isOn: $shift)
                FRule()
                FLabel("Programme", size: 9)
                FSegments(
                    options: [(value: "coached", label: "Coached"), (value: "manual", label: "Manual")], selection: $style,
                    symbols: ["coached": "calendar.badge.clock", "manual": "hand.raised"])
                FNote(
                    style == "coached"
                        ? "A weekly check-in proposes a new target from how the trend moved. Nothing changes until you accept it."
                        : "The target stays as it is until you change it yourself.", color: Palette.faint)
                FButton("Set phase", prominent: true, wide: true) {
                    model.setPhase(kind: kind, goalKg: goalKg, ratePctWeek: rate, shiftTraining: shift, proteinG: proteinG, style: style)
                    model.setProteinPerKg(proteinPerKg)
                    sent = true
                }
                if model.snapshot.outboxCount > 0 {
                    FNote(model.inApp ? "The change is worked out at the next save." : "The change reaches the server at the next sync.")
                } else if sent {
                    FNote(model.inApp ? "Saved. The new target shows here once it is worked out." : "Sent. The new target shows here when the server has worked it out.")
                }
            }
            optionsPanel
            FPanel(title: "Diet", symbol: "leaf", tint: Palette.ok) {
                FSegments(
                    options: Self.diets.map { (value: $0, label: $0) },
                    selection: Binding(get: { model.snapshot.settings.diet }, set: { model.setDiet($0) }))
                FNote("Search marks what a food contains that this leaves out. Nothing is hidden.", color: Palette.faint)
            }
            FPanel(title: "Expenditure", symbol: "flame", tint: Palette.warn) {
                expenditure
                FNote("These figures mean little before about three weeks of logged days and weights.")
            }
        }
        .holdsSwipeBack(whileChanged: [kind, goal, style, "\(rate)", "\(proteinPerKg)", "\(shift)"], saved: sent)
    }

    private func summary(_ phase: Phase) -> some View {
        let units = model.units
        let days = FoodTime.date(day: phase.startDay).map { FoodTime.calendar().dateComponents([.day], from: $0, to: Date()).day ?? 0 } ?? 0
        let out = GoalMath.outlook(
            phase: phase, target: model.snapshot.target, expenditure: model.snapshot.expenditure, today: model.today)
        let tint = Self.tint(phase.kind)
        return FPanel(
            title: phase.kind, trailing: "week \(max(0, days) / 7 + 1) since \(FoodUI.day(phase.startDay))", symbol: Self.symbol(phase.kind),
            tint: tint
        ) {
            HStack(alignment: .top) {
                weight("Start", phase.startTrendKg, units, Palette.dim)
                weight("Now", model.snapshot.expenditure?.trendKg, units, Palette.text)
                weight("Goal", phase.goalKg, units, tint)
            }
            if let start = phase.startTrendKg, let goal = phase.goalKg, let now = model.snapshot.expenditure?.trendKg, start != goal {
                FBar(fraction: (start - now) / (start - goal), tint: tint)
            }
            FRule()
            HStack(alignment: .top) {
                FFigure(
                    label: (out.changedKg ?? 0) > 0 ? "Gain" : "Loss",
                    value: out.changedKg.map { FoodFormat.weight(kg: abs($0), units: units) } ?? "none", tint: Palette.blue, size: 17)
                FFigure(
                    label: (out.balanceKcal ?? 0) > 0 ? "Surplus" : "Deficit",
                    value: out.balanceKcal.map { FoodFormat.whole(abs($0)) } ?? "none", unit: out.balanceKcal == nil ? nil : "kcal",
                    tint: Palette.warn, size: 17)
                FFigure(label: "Goal date", value: out.goalDay.map(FoodUI.day) ?? "none", tint: tint, size: 17)
            }
            FNote("Start and now are trend weights, not single readings. The goal date is the phase's rate carried forward.", color: Palette.faint)
            if ending {
                FConfirm(
                    question: "End this phase as of yesterday? The target stays as it is until you set another.", action: "End phase",
                    onCancel: { ending = false },
                    onConfirm: {
                        model.endPhase()
                        ending = false
                        sent = true
                    })
            } else {
                FButton("End phase", tint: Palette.crit, wide: true) { ending = true }
            }
        }
    }

    private func weight(_ label: String, _ kg: Double?, _ units: String, _ tint: Color) -> some View {
        FFigure(label: label, value: kg.map { FoodFormat.weight(kg: $0, units: units) } ?? "none", tint: tint)
    }

    private static func tint(_ kind: String) -> Color {
        switch kind {
        case "cut": return Palette.blue
        case "bulk": return Palette.warn
        case "recomp": return Palette.violet
        default: return Palette.ok
        }
    }

    private static func symbol(_ kind: String) -> String {
        switch kind {
        case "cut": return "arrow.down.right"
        case "bulk": return "arrow.up.right"
        case "recomp": return "arrow.triangle.2.circlepath"
        default: return "equal"
        }
    }

    /// The target in force: the week's average, and what a training day
    /// and a rest day get.
    @ViewBuilder private var targetPanel: some View {
        FPanel(title: "Target", trailing: model.snapshot.target?.source, symbol: "target", tint: FMacroTint.kcal) {
            if let t = model.snapshot.target {
                FLabel("Average day", color: FMacroTint.kcal, size: 9)
                HStack(alignment: .top) {
                    FFigure(label: "Energy", value: FoodFormat.whole(t.avgKcal), unit: "kcal", tint: FMacroTint.kcal, size: 17)
                    FFigure(label: "Protein", value: FoodFormat.whole(t.proteinG), unit: "g", tint: FMacroTint.protein, size: 17)
                    FFigure(label: "Carbs", value: FoodFormat.whole(t.carbsAverageG), unit: "g", tint: FMacroTint.carbs, size: 17)
                    FFigure(label: "Fat", value: FoodFormat.whole(t.fatG), unit: "g", tint: FMacroTint.fat, size: 17)
                }
                if t.splitsDays, let training = t.trainingKcal, let rest = t.restKcal {
                    Rectangle().fill(Palette.line).frame(height: 1)
                    HStack(alignment: .top) {
                        FFigure(
                            label: "Training day", value: FoodFormat.whole(training), unit: "kcal", tint: Palette.violet, size: 17)
                        FFigure(
                            label: "Training day carbs", value: FoodFormat.whole(t.carbsTrainingG ?? t.carbs(atKcal: training)), unit: "g",
                            tint: FMacroTint.carbs, size: 17)
                    }
                    HStack(alignment: .top) {
                        FFigure(label: "Rest day", value: FoodFormat.whole(rest), unit: "kcal", tint: Palette.dim, size: 17)
                        FFigure(
                            label: "Rest day carbs", value: FoodFormat.whole(t.carbsRestG ?? t.carbs(atKcal: rest)), unit: "g",
                            tint: FMacroTint.carbs, size: 17)
                    }
                }
                if let coach = model.askCoach {
                    FButton("Why did my target change?", wide: true) { asking = true }
                        .sheet(isPresented: $asking) { coach { asking = false } }
                }
            } else {
                FNote("No target yet. A phase works one out, or set one by hand.")
            }
            NavigationLink(value: FoodRoute.target) {
                FRow(title: "Set the target by hand", detail: "Energy, protein and fat, from today", symbol: "pencil")
            }
            .buttonStyle(.plain)
        }
    }

    /// What a recomp comes to: maintenance energy, with protein held high.
    @ViewBuilder private var recompPreview: some View {
        let preview = GoalMath.preview(
            kind: "recomp", ratePctWeek: 0, trendKg: trendKg, expenditure: model.snapshot.expenditure?.kcal ?? model.snapshot.target?.expenditure,
            proteinG: proteinG)
        VStack(alignment: .leading, spacing: 8) {
            FLabel("Recomp preview", color: Palette.violet, size: 9)
            if let preview {
                HStack(alignment: .top) {
                    FFigure(label: "Energy", value: FoodFormat.whole(preview.kcal), unit: "kcal", tint: FMacroTint.kcal, size: 17)
                    FFigure(
                        label: "Protein", value: preview.proteinG.map { FoodFormat.whole($0) } ?? "none", unit: "g", tint: FMacroTint.protein,
                        size: 17)
                    FFigure(label: "Weight", value: "holds", tint: Palette.violet, size: 17)
                }
                FNote("Eating at what you spend, with protein kept up, while training does the work. \(model.inApp ? "The figure worked out from your log" : "The server's own figure") replaces this once the phase is set.", color: Palette.faint)
            } else {
                FNote("A preview needs an expenditure figure and a trend weight; both come with a few weeks of logging.", color: Palette.faint)
            }
        }
        .padding(10)
        .overlay(FChamfer(cut: 6).strokeBorder(Palette.violet.opacity(0.4), lineWidth: 1))
    }

    /// What else decides how the target moves and who may touch the log.
    @ViewBuilder private var optionsPanel: some View {
        let settings = model.snapshot.settings
        FPanel(title: "Options", symbol: "switch.2", tint: Palette.violet) {
            FRow(
                title: "Largest weekly change", detail: "A check-in never moves the target by more than this", value: "100 kcal",
                chevron: false, symbol: "arrow.up.arrow.down", tint: Palette.warn, valueTint: Palette.warn)
            FRule()
            FRow(
                title: "Least fat a day", detail: "Making room for a drink stops here",
                value: (model.snapshot.phase?.fatFloorG).map { "\(FoodFormat.whole($0)) g" } ?? "none", chevron: false, symbol: "drop",
                tint: FMacroTint.fat, valueTint: FMacroTint.fat)
            if !model.inApp { assistantRows(settings) }
        }
    }

    @ViewBuilder
    private func assistantRows(_ settings: FoodSettings) -> some View {
        Group {
            FRule()
            FSwitch(
                title: "The assistant may read the log", isOn: Binding(get: { settings.agentRead ?? false }, set: { model.setAgentRead($0) }))
            FSwitch(
                title: "The assistant may add to the log, drinks included",
                isOn: Binding(get: { settings.agentLog ?? false }, set: { model.setAgentLog($0) }))
            FSwitch(
                title: "It may read in turns nobody is watching",
                isOn: Binding(get: { settings.unattended ?? false }, set: { model.setUnattended($0) }))
            FRule()
            FRow(
                title: "The assistant never changes a goal", detail: "It can describe a check-in's proposal; accepting it is yours",
                chevron: false, symbol: "lock", tint: Palette.dim)
        }
    }

    /// What the chosen rate comes to: energy a day and weight a week.
    private var rateWords: String {
        guard let trendKg else { return "The daily figure needs a trend weight, which comes with a few weigh-ins." }
        let weekKg = rate / 100 * trendKg
        let daily = weekKg * FoodMath.kcalPerKg / 7
        let side = kind == "cut" ? "deficit" : "surplus"
        return "A \(side) of about \(FoodFormat.whole(daily)) kcal a day, \(FoodFormat.weight(kg: weekKg, units: model.units)) a week."
    }

    @ViewBuilder private var expenditure: some View {
        if let e = model.snapshot.expenditure, e.known, let kcal = e.kcal {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(FoodFormat.whole(kcal)).font(FoodStyle.display(28)).foregroundStyle(Palette.warn).monospacedDigit()
                Text("kcal a day").font(FoodStyle.mono(12)).foregroundStyle(Palette.dim)
                Spacer()
                if e.provisional { FBadge("provisional", tint: Palette.warn) }
            }
            if let held = e.held, !held.isEmpty { FNote(held, color: Palette.text) }
        } else {
            FNote(model.snapshot.expenditure?.held ?? "Not known yet.", color: Palette.text)
        }
    }
}
