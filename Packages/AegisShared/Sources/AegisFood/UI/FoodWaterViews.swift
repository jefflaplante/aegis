import AegisCore
import AegisDesign
import SwiftUI

// Water on the log sheet and in Settings. Water is not food: it is
// logged here with one tap, apart from the plate.

/// Today's water under the day's macros: the figure against the goal, a
/// small step and one glass. A long press takes back the latest.
struct FoodWaterRow: View {
    @ObservedObject var model: FoodModel

    var body: some View {
        let s = model.waterSettings
        let ml = model.todayWater
        let state = model.todayWaterState
        let canUndo = !model.snapshot.waters(on: model.today).isEmpty
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Rectangle().fill(WaterGlanceView.tint).frame(width: 6, height: 6)
                FLabel("Water", size: 9)
                Spacer(minLength: 6)
                Text(WaterFormat.progress(ml, goal: s.goalMl, metric: s.metric)).font(FoodStyle.mono(11))
                    .foregroundStyle(state.met ? Palette.ok : Palette.dim).lineLimit(1).minimumScaleFactor(0.8)
            }
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    FBar(fraction: state.share, tint: state.met ? Palette.ok : WaterGlanceView.tint)
                    Text(WaterGlanceView.pace(state)).font(FoodStyle.mono(9)).foregroundStyle(Palette.faint).lineLimit(TextSize.lines)
                }
                FButton(WaterFormat.add(s.smallMl, metric: s.metric), tint: WaterGlanceView.tint) {
                    model.logWater(ml: s.smallMl, asks: true)
                }
                FButton("+ glass", tint: WaterGlanceView.tint) { model.logWater(ml: s.glassMl, asks: true) }
                    .accessibilityLabel("Log a glass, \(WaterFormat.amount(s.glassMl, metric: s.metric))")
            }
        }
        .contextMenu {
            if canUndo {
                Button("Take back the last water", systemImage: "arrow.uturn.backward") { model.undoWater() }
            }
        }
        .accessibilityAction(named: "Take back the last water") { if canUndo { model.undoWater() } }
    }
}

/// The water settings fuel keeps: the goal, a glass, and the phone's
/// reminders to drink.
struct FoodWaterSettings: View {
    @ObservedObject var model: FoodModel

    /// Minutes one press moves a reminder time.
    private static let clockStep = 30

    var body: some View {
        let s = model.waterSettings
        let goalStep = s.metric ? 250.0 : 8 * WaterFormat.mlPerFlOz
        let glassStep = s.metric ? 50.0 : 2 * WaterFormat.mlPerFlOz
        FPanel(title: "Water", symbol: "drop", tint: WaterGlanceView.tint) {
            row("Goal") {
                FStepper(
                    value: WaterFormat.amount(s.goalMl, metric: s.metric), less: "A smaller water goal", more: "A larger water goal",
                    canLess: s.goalMl - goalStep >= WaterSettings.goalRange.lowerBound,
                    canMore: s.goalMl + goalStep <= WaterSettings.goalRange.upperBound, width: 84,
                    onLess: { model.setWaterGoal(ml: Self.snap(s.goalMl - goalStep, goalStep)) },
                    onMore: { model.setWaterGoal(ml: Self.snap(s.goalMl + goalStep, goalStep)) })
            }
            FRule()
            row("A glass") {
                FStepper(
                    value: WaterFormat.amount(s.glassMl, metric: s.metric), less: "A smaller glass", more: "A larger glass",
                    canLess: s.glassMl - glassStep >= WaterSettings.glassRange.lowerBound,
                    canMore: s.glassMl + glassStep <= WaterSettings.glassRange.upperBound, width: 84,
                    onLess: { model.setWaterGlass(ml: Self.snap(s.glassMl - glassStep, glassStep)) },
                    onMore: { model.setWaterGlass(ml: Self.snap(s.glassMl + glassStep, glassStep)) })
            }
            FRule()
            FSwitch(title: "Remind me when I fall behind", isOn: Binding(get: { s.nudge }, set: { model.setWaterNudge($0) }))
            if s.nudge {
                FRule()
                row("From") {
                    FStepper(
                        value: FoodSettingsView.clock(s.fromMinutes), less: "Reminders start earlier", more: "Reminders start later",
                        canLess: s.fromMinutes >= Self.clockStep,
                        canMore: s.fromMinutes + Self.clockStep + WaterSettings.shortestWindow <= s.toMinutes, width: 84,
                        onLess: { model.setWaterWindow(from: s.fromMinutes - Self.clockStep, to: s.toMinutes) },
                        onMore: { model.setWaterWindow(from: s.fromMinutes + Self.clockStep, to: s.toMinutes) })
                }
                row("To") {
                    FStepper(
                        value: FoodSettingsView.clock(s.toMinutes), less: "Reminders end earlier", more: "Reminders end later",
                        canLess: s.toMinutes - Self.clockStep - WaterSettings.shortestWindow >= s.fromMinutes,
                        canMore: s.toMinutes + Self.clockStep <= 23 * 60 + 59, width: 84,
                        onLess: { model.setWaterWindow(from: s.fromMinutes, to: s.toMinutes - Self.clockStep) },
                        onMore: { model.setWaterWindow(from: s.fromMinutes, to: s.toMinutes + Self.clockStep) })
                }
                row("At most every") {
                    FStepper(
                        value: Self.span(s.everyMinutes), less: "Reminders more often", more: "Reminders less often",
                        canLess: s.everyMinutes - Self.clockStep >= WaterSettings.everyRange.lowerBound,
                        canMore: s.everyMinutes + Self.clockStep <= WaterSettings.everyRange.upperBound, width: 84,
                        onLess: { model.setWaterEvery(minutes: s.everyMinutes - Self.clockStep) },
                        onMore: { model.setWaterEvery(minutes: s.everyMinutes + Self.clockStep) })
                }
            }
            FNote(s.nudge
                ? "The goal is spread evenly from the first time to the last. A reminder comes only when you are half a glass or more behind that pace, and none once the goal is met. Its buttons log water without opening \(HostApp.name). iPhone only."
                : "No reminders. The widgets and the Log water control still log a glass.", color: Palette.faint)
        }
    }

    private func row<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 10) {
            Text(title).font(FoodStyle.body(13)).foregroundStyle(Palette.text)
            Spacer(minLength: 8)
            content()
        }
    }

    /// To the nearest step, so 2957 ml (100 oz) moves to 108 oz, not 108.0x.
    static func snap(_ ml: Double, _ step: Double) -> Double { (ml / step).rounded() * step }

    /// "2 h", "1 h 30 min", "45 min".
    static func span(_ minutes: Int) -> String {
        let h = minutes / 60, m = minutes % 60
        if h == 0 { return "\(m) min" }
        return m == 0 ? "\(h) h" : "\(h) h \(m) min"
    }
}
