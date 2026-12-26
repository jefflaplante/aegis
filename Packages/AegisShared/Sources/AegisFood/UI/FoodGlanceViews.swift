import AegisCore
import AegisDesign
import SwiftUI

// What the food widgets draw, as plain views that are told their size:
// the widget wraps them, and a test can draw them without one.

/// Caffeine today against the day's limit, an estimate of what is still
/// in the body, and when that falls under 50 mg.
public struct CaffeineGlanceView: View {
    private let state: CaffeineState?
    private let family: GlanceFamily
    private let action: AnyView?

    /// `action` is a button for the Home Screen widget's upper right
    /// corner (the widget extension's, which logs a coffee). The Lock
    /// Screen sizes have no room for one and do not take it.
    public init(state: CaffeineState?, family: GlanceFamily, action: AnyView? = nil) {
        self.state = state
        self.family = family
        self.action = action
    }

    public var body: some View {
        if let state {
            Group {
                switch family {
                case .circular: circular(state)
                case .rectangular: rectangular(state)
                case .small, .medium: small(state)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Caffeine")
            .accessibilityValue(Self.spoken(state))
            // Over the figures, not among them, so it stays a button of
            // its own to VoiceOver.
            .overlay(alignment: .topTrailing) { if !family.isLockScreen, let action { action } }
        } else {
            GlanceEmpty("Caffeine", symbol: "cup.and.saucer.fill", hint: "Open \(HostApp.name)", family: family)
        }
    }

    static func spoken(_ state: CaffeineState) -> String {
        var words = "\(FoodFormat.whole(state.today)) of \(FoodFormat.whole(Caffeine.dayLimit)) milligrams today"
        words += ", about \(FoodFormat.whole(state.left)) still in your system"
        if let lowAt = state.lowAt {
            words += ", under \(FoodFormat.whole(Caffeine.low)) by \(lowAt.formatted(date: .omitted, time: .shortened))"
        }
        return words
    }

    private func small(_ state: CaffeineState) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            GlanceLabel("Caffeine")
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(FoodFormat.whole(state.today)).font(GlanceStyle.display(32)).foregroundStyle(Palette.text)
                    .minimumScaleFactor(0.6).lineLimit(1)
                Text("mg").font(GlanceStyle.mono(11)).foregroundStyle(Palette.dim)
            }
            GlanceBar(state.today / Caffeine.dayLimit, tint: state.over ? Palette.warn : Palette.accent)
            Text(state.over
                ? "\(FoodFormat.whole(state.today - Caffeine.dayLimit)) over \(FoodFormat.whole(Caffeine.dayLimit)) today"
                : "of \(FoodFormat.whole(Caffeine.dayLimit)) today")
                .font(GlanceStyle.mono(10)).foregroundStyle(state.over ? Palette.warn : Palette.dim).lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 0)
            line("In system", "≈\(FoodFormat.whole(state.left)) mg")
            HStack(spacing: 4) {
                GlanceLabel("Under \(FoodFormat.whole(Caffeine.low))", color: Palette.faint, size: 9)
                Spacer(minLength: 2)
                if let lowAt = state.lowAt {
                    Text(lowAt, style: .time).font(GlanceStyle.mono(11)).foregroundStyle(Palette.text).lineLimit(1)
                        .multilineTextAlignment(.trailing)
                } else {
                    Text("now").font(GlanceStyle.mono(11)).foregroundStyle(Palette.ok)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func line(_ label: String, _ value: String) -> some View {
        HStack(spacing: 4) {
            GlanceLabel(label, color: Palette.faint, size: 9)
            Spacer(minLength: 2)
            Text(value).font(GlanceStyle.mono(11)).foregroundStyle(Palette.text).lineLimit(1)
        }
    }

    private func circular(_ state: CaffeineState) -> some View {
        Gauge(value: min(state.today, Caffeine.dayLimit), in: 0...Caffeine.dayLimit) {
            Image(systemName: "cup.and.saucer.fill")
        } currentValueLabel: {
            Text(FoodFormat.whole(state.today))
        }
        .gaugeStyle(.accessoryCircular)
    }

    private func rectangular(_ state: CaffeineState) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Label("\(FoodFormat.whole(state.today)) of \(FoodFormat.whole(Caffeine.dayLimit)) mg", systemImage: "cup.and.saucer.fill")
                .font(.headline).lineLimit(1).minimumScaleFactor(0.8)
            Text("About \(FoodFormat.whole(state.left)) mg in system").font(.caption).lineLimit(1)
            if let lowAt = state.lowAt {
                (Text("Under \(FoodFormat.whole(Caffeine.low)) by ") + Text(lowAt, style: .time))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            } else {
                Text("Under \(FoodFormat.whole(Caffeine.low)) now").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Today's energy and macros against the day's targets.
public struct MacrosGlanceView: View {
    private let state: MacroState?
    private let family: GlanceFamily

    public init(state: MacroState?, family: GlanceFamily) {
        self.state = state
        self.family = family
    }

    private struct Row: Identifiable {
        let id: String
        let name: String
        let tint: Color
        let have: Double
        let goal: Double?
    }

    private func rows(_ state: MacroState) -> [Row] {
        [
            Row(id: "P", name: "Protein", tint: FMacroTint.protein, have: state.logged.protein, goal: state.target?.protein),
            Row(id: "C", name: "Carbs", tint: FMacroTint.carbs, have: state.logged.carbs, goal: state.target?.carbs),
            Row(id: "F", name: "Fat", tint: FMacroTint.fat, have: state.logged.fat, goal: state.target?.fat),
        ]
    }

    public var body: some View {
        if let state {
            Group {
                switch family {
                case .rectangular, .circular: rectangular(state)
                case .medium: medium(state)
                case .small: small(state)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Today's food")
            .accessibilityValue(Self.spoken(state))
        } else {
            GlanceEmpty("Today", symbol: "fork.knife", hint: "Open \(HostApp.name)", family: family)
        }
    }

    /// "1,420 left", "80 over" or, with no target, what is logged.
    static func energy(_ state: MacroState) -> (figure: String, label: String, over: Bool) {
        guard let left = state.left?.kcal else { return (FoodFormat.whole(state.logged.kcal), "kcal logged", false) }
        return left >= 0 ? (FoodFormat.whole(left), "kcal left", false) : (FoodFormat.whole(-left), "kcal over", true)
    }

    static func spoken(_ state: MacroState) -> String {
        let energy = energy(state)
        var words = "\(energy.figure) \(energy.label.replacingOccurrences(of: "kcal", with: "kilocalories"))"
        for (name, have, goal) in [
            ("protein", state.logged.protein, state.target?.protein), ("carbohydrate", state.logged.carbs, state.target?.carbs),
            ("fat", state.logged.fat, state.target?.fat),
        ] {
            words += ", \(name) \(FoodFormat.whole(have))"
            if let goal { words += " of \(FoodFormat.whole(goal))" }
            words += " grams"
        }
        return words
    }

    private func headline(_ state: MacroState, size: CGFloat) -> some View {
        let energy = Self.energy(state)
        return VStack(alignment: .leading, spacing: 0) {
            Text(energy.figure).font(GlanceStyle.display(size)).foregroundStyle(energy.over ? Palette.warn : Palette.text)
                .minimumScaleFactor(0.6).lineLimit(1)
            Text(energy.label).font(GlanceStyle.mono(10)).foregroundStyle(energy.over ? Palette.warn : Palette.dim).lineLimit(1)
        }
    }

    private func small(_ state: MacroState) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            GlanceLabel("Today")
            headline(state, size: 30)
            Spacer(minLength: 0)
            ForEach(rows(state)) { row in
                HStack(spacing: 5) {
                    Text(row.id).font(GlanceStyle.label(10)).foregroundStyle(row.tint).frame(width: 9, alignment: .leading)
                    GlanceBar(row.goal.map { $0 > 0 ? row.have / $0 : 0 } ?? 0, tint: row.tint, height: 4)
                    Text(row.goal.map { "\(FoodFormat.whole(row.have))/\(FoodFormat.whole($0))" } ?? "\(FoodFormat.whole(row.have)) g")
                        .font(GlanceStyle.mono(9)).foregroundStyle(Palette.dim).lineLimit(1)
                        .frame(width: 46, alignment: .trailing).minimumScaleFactor(0.7)
                }
            }
            if state.target == nil {
                Text("No target set").font(GlanceStyle.mono(9)).foregroundStyle(Palette.faint)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func medium(_ state: MacroState) -> some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 5) {
                GlanceLabel("Today")
                headline(state, size: 36)
                Spacer(minLength: 0)
                if let target = state.target {
                    GlanceBar(target.kcal > 0 ? state.logged.kcal / target.kcal : 0, tint: FMacroTint.kcal)
                    Text("\(FoodFormat.whole(state.logged.kcal)) of \(FoodFormat.whole(target.kcal))")
                        .font(GlanceStyle.mono(10)).foregroundStyle(Palette.dim).lineLimit(1).minimumScaleFactor(0.8)
                } else {
                    Text("No target set").font(GlanceStyle.mono(10)).foregroundStyle(Palette.faint)
                }
            }
            .frame(width: 112, alignment: .leading)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(rows(state)) { row in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 4) {
                            GlanceLabel(row.name, color: row.tint, size: 9)
                            Spacer(minLength: 4)
                            Text(row.goal.map { "\(FoodFormat.whole(row.have)) of \(FoodFormat.whole($0)) g" } ?? "\(FoodFormat.whole(row.have)) g")
                                .font(GlanceStyle.mono(10)).foregroundStyle(Palette.text).lineLimit(1)
                        }
                        GlanceBar(row.goal.map { $0 > 0 ? row.have / $0 : 0 } ?? 0, tint: row.tint)
                    }
                    if row.id != "F" { Spacer(minLength: 4) }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func rectangular(_ state: MacroState) -> some View {
        let energy = Self.energy(state)
        return VStack(alignment: .leading, spacing: 1) {
            Label("\(energy.figure) \(energy.label)", systemImage: "fork.knife").font(.headline).lineLimit(1).minimumScaleFactor(0.8)
            if let target = state.target {
                let left = target.protein - state.logged.protein
                Text(left >= 0 ? "Protein \(FoodFormat.whole(left)) g left" : "Protein \(FoodFormat.whole(-left)) g over")
                    .font(.caption).lineLimit(1)
                Gauge(value: min(max(state.logged.protein, 0), max(target.protein, 1)), in: 0...max(target.protein, 1)) { EmptyView() }
                    .gaugeStyle(.accessoryLinearCapacity)
            } else {
                Text("Protein \(FoodFormat.whole(state.logged.protein)) g").font(.caption).lineLimit(1)
                Text("No target set").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Today's water against the goal, and where it stands against the day's
/// pace.
public struct WaterGlanceView: View {
    private let state: WaterState?
    private let family: GlanceFamily
    private let action: AnyView?

    /// `action` is the Home Screen widget's button (the widget
    /// extension's, which logs a glass or takes it back). The Lock Screen
    /// sizes take none: there the widget is the button.
    public init(state: WaterState?, family: GlanceFamily, action: AnyView? = nil) {
        self.state = state
        self.family = family
        self.action = action
    }

    public static let tint = Palette.blue

    public var body: some View {
        if let state {
            Group {
                switch family {
                case .circular: circular(state)
                case .rectangular: rectangular(state)
                case .small, .medium: small(state)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Water")
            .accessibilityValue(Self.spoken(state))
            .overlay(alignment: .topTrailing) { if !family.isLockScreen, let action { action } }
        } else {
            GlanceEmpty("Water", symbol: "drop.fill", hint: "Open \(HostApp.name)", family: family)
        }
    }

    static func spoken(_ state: WaterState) -> String {
        var words = WaterFormat.spoken(state.ml, goal: state.goalMl, metric: state.metric) + " today"
        words += state.met ? ", the goal is met" : ", " + pace(state).lowercased()
        return words
    }

    /// "20 oz behind pace", "On pace" or "Goal met".
    static func pace(_ state: WaterState) -> String {
        if state.met { return "Goal met" }
        let behind = state.behindMl
        return behind >= state.glassMl / 4 ? "\(WaterFormat.amount(behind, metric: state.metric)) behind pace" : "On pace"
    }

    private func small(_ state: WaterState) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            GlanceLabel("Water", color: Self.tint)
            HStack(spacing: 10) {
                ZStack {
                    Circle().stroke(Palette.line, lineWidth: 7)
                    Circle().trim(from: 0, to: min(1, max(0, state.share)))
                        .stroke(state.met ? Palette.ok : Self.tint, style: StrokeStyle(lineWidth: 7, lineCap: .butt))
                        .rotationEffect(.degrees(-90))
                    Image(systemName: "drop.fill").font(.system(size: 16)).foregroundStyle(state.met ? Palette.ok : Self.tint)
                }
                .frame(width: 54, height: 54)
                VStack(alignment: .leading, spacing: 0) {
                    Text(WaterFormat.figure(state.ml, metric: state.metric)).font(GlanceStyle.display(30)).foregroundStyle(Palette.text)
                        .minimumScaleFactor(0.6).lineLimit(1)
                    Text("of \(WaterFormat.amount(state.goalMl, metric: state.metric))").font(GlanceStyle.mono(10))
                        .foregroundStyle(Palette.dim).lineLimit(1).minimumScaleFactor(0.8)
                }
            }
            Spacer(minLength: 0)
            Text(Self.pace(state)).font(GlanceStyle.mono(10))
                .foregroundStyle(state.met ? Palette.ok : state.behindMl >= state.glassMl / 4 ? Palette.warn : Palette.dim)
                .lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func circular(_ state: WaterState) -> some View {
        Gauge(value: min(state.ml, state.goalMl), in: 0...max(state.goalMl, 1)) {
            Image(systemName: "drop.fill")
        } currentValueLabel: {
            Text(WaterFormat.figure(state.ml, metric: state.metric))
        }
        .gaugeStyle(.accessoryCircular)
    }

    private func rectangular(_ state: WaterState) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Label(WaterFormat.progress(state.ml, goal: state.goalMl, metric: state.metric), systemImage: "drop.fill")
                    .font(.headline).lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 2)
            }
            Gauge(value: min(state.ml, max(state.goalMl, 1)), in: 0...max(state.goalMl, 1)) { EmptyView() }
                .gaugeStyle(.accessoryLinearCapacity)
            HStack(spacing: 4) {
                Text(Self.pace(state)).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 2)
                Text(WaterFormat.add(state.glassMl, metric: state.metric)).font(.caption.weight(.semibold)).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
