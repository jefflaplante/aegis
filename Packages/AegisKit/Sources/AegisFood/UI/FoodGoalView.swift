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
            FPanel(title: "Phase") {
                FSegments(options: Self.kinds.map { (value: $0, label: $0) }, selection: $kind)
                HStack(alignment: .bottom, spacing: 8) {
                    FField(label: "Goal weight", placeholder: "none", text: $goal, keyboard: .decimal).frame(width: 140)
                    Text(unit).font(FoodStyle.mono(12)).foregroundStyle(Palette.dim).padding(.bottom, 12)
                }
                if moves {
                    FLabel("Rate, % of body weight a week", size: 9)
                    FSegments(options: Self.rates.map { (value: $0, label: FoodUI.plain($0)) }, selection: $rate)
                    FNote(rateWords, color: Palette.text)
                }
                FLabel("Protein, g per kg of goal weight", size: 9)
                HStack(spacing: 8) {
                    FIconButton(symbol: "minus", label: "Less protein") { proteinPerKg = max(1.2, ((proteinPerKg - 0.1) * 10).rounded() / 10) }
                    Text(String(format: "%.1f", proteinPerKg)).font(FoodStyle.display(22)).foregroundStyle(Palette.text).monospacedDigit()
                        .frame(width: 60)
                    FIconButton(symbol: "plus", label: "More protein") { proteinPerKg = min(2.4, ((proteinPerKg + 0.1) * 10).rounded() / 10) }
                    Spacer(minLength: 8)
                    Text(proteinG.map { "\(FoodFormat.whole($0)) g a day" } ?? "needs a weight").font(FoodStyle.mono(12))
                        .foregroundStyle(Palette.dim)
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Protein per kilogram")
                .accessibilityValue(String(format: "%.1f", proteinPerKg))
                FSwitch(title: "Training days get 150 kcal more, rest days less; the week sums the same", isOn: $shift)
                FButton("Set phase", prominent: true, wide: true) {
                    model.setPhase(kind: kind, goalKg: goalKg, ratePctWeek: rate, shiftTraining: shift, proteinG: proteinG)
                    model.setProteinPerKg(proteinPerKg)
                    sent = true
                }
                if model.snapshot.outboxCount > 0 {
                    FNote("The change reaches the server at the next sync.")
                } else if sent {
                    FNote("Sent. The new target shows here when the server has worked it out.")
                }
            }
            FPanel(title: "Diet") {
                FSegments(
                    options: Self.diets.map { (value: $0, label: $0) },
                    selection: Binding(get: { model.snapshot.settings.diet }, set: { model.setDiet($0) }))
                FNote("Search marks what a food contains that this leaves out. Nothing is hidden.", color: Palette.faint)
            }
            FPanel(title: "Expenditure") {
                expenditure
                FNote("These figures mean little before about three weeks of logged days and weights.")
            }
        }
    }

    private func summary(_ phase: Phase) -> some View {
        let units = model.units
        let days = FoodTime.date(day: phase.startDay).map { FoodTime.calendar().dateComponents([.day], from: $0, to: Date()).day ?? 0 } ?? 0
        return FPanel(title: phase.kind, trailing: "week \(max(0, days) / 7 + 1) since \(FoodUI.day(phase.startDay))") {
            HStack(alignment: .top) {
                weight("Start", phase.startTrendKg, units)
                weight("Now", model.snapshot.expenditure?.trendKg, units)
                weight("Goal", phase.goalKg, units)
            }
            FNote("Start and now are trend weights, not single readings.", color: Palette.faint)
        }
    }

    private func weight(_ label: String, _ kg: Double?, _ units: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            FLabel(label, size: 9)
            Text(kg.map { FoodFormat.weight(kg: $0, units: units) } ?? "none")
                .font(FoodStyle.display(20)).foregroundStyle(Palette.text).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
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
                Text(FoodFormat.whole(kcal)).font(FoodStyle.display(28)).foregroundStyle(Palette.text).monospacedDigit()
                Text("kcal a day").font(FoodStyle.mono(12)).foregroundStyle(Palette.dim)
                Spacer()
                if e.provisional { FLabel("provisional", color: Palette.text, size: 9) }
            }
            if let held = e.held, !held.isEmpty { FNote(held, color: Palette.text) }
        } else {
            FNote(model.snapshot.expenditure?.held ?? "Not known yet.", color: Palette.text)
        }
    }
}
