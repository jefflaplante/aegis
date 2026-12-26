import AegisCore
import AegisFitness
import AegisFood
import AegisScene
import AegisTraining
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Standalone: Training, Nutrition and Health on this iPhone, with the
/// plugins inside the app, and Settings. Nothing here names a server; the
/// one way to one is the last panel of Settings.
///
/// Drawn like the conduit app on a phone (RootView.phone): the grid
/// backdrop, a header row whose corner icons choose what is shown, and the
/// page under it inside the same margin. No system tab bar.
public struct StandaloneRoot: View {
    @ObservedObject var standalone: Standalone
    @Environment(\.scenePhase) private var phase
    @State private var section: StandaloneSection = .training

    public init(standalone: Standalone) {
        self.standalone = standalone
    }

    public var body: some View {
        ZStack {
            Backdrop()
            VStack(spacing: 10) {
                header
                if let problem = standalone.problem {
                    HUDPanel(title: "Not done", tint: Theme.warn) {
                        Text(problem).font(Theme.body(12)).foregroundStyle(Theme.text)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Group {
                    switch section {
                    case .training: StandaloneTraining(standalone: standalone)
                    case .nutrition: StandaloneNutrition(standalone: standalone)
                    case .health: StandaloneHealth(standalone: standalone)
                    case .settings: StandaloneSettings(standalone: standalone)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            .padding(.horizontal, 14)
            .padding(.top, 4)
        }
        .tint(Theme.accent)
        .preferredColorScheme(.dark)
        .modifier(DecisionHost())
        .onOpenURL { url in
            // A Home Screen or Lock Screen widget: its own page.
            switch GlanceStore.name(in: url) {
            case "training": section = .training
            case "caffeine", "food", "water": section = .nutrition
            default: break
            }
        }
        .onChange(of: phase) { _, now in
            // Back in front: what is waiting goes to the plugins, and the
            // timers run while the app does.
            if now == .active {
                standalone.timers.start()
                Task { await standalone.syncAll() }
            } else if now == .background {
                standalone.timers.stop()
            }
        }
        .task {
            standalone.timers.start()
            await standalone.syncAll()
        }
    }

    /// The name and the date, what is shown in words, and the icons that
    /// choose it, as the conduit app's phone header has them.
    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    HUDLabel(text: "Aegis", color: Theme.text, size: 13)
                    HUDLabel(text: "\u{00B7}", color: Theme.ghost, size: 13)
                    Ticking(every: 60) { now in
                        HUDLabel(
                            text: now.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
                                .replacingOccurrences(of: ",", with: ""),
                            color: Theme.dim, size: 9)
                            .fixedSize()
                    }
                }
                HStack(spacing: 6) {
                    Rectangle().fill(Theme.accent).frame(width: 3, height: 10)
                    HUDLabel(text: standalone.sample ? "\(section.title) \u{00B7} sample data" : section.title, color: Theme.accent, size: 9)
                }
            }
            Spacer(minLength: 4)
            HStack(spacing: 0) {
                ForEach(StandaloneSection.allCases, id: \.self) { item in
                    PhoneHeaderIcon(symbol: item.symbol, label: item.title, lit: section == item) { section = item }
                }
            }
            // The icons' touch areas reach into the margin.
            .padding(.trailing, -8)
        }
        .frame(minHeight: 48)
    }
}

/// What standalone shows under its header.
enum StandaloneSection: CaseIterable {
    case training, nutrition, health, settings

    var title: String {
        switch self {
        case .training: "Training"
        case .nutrition: "Nutrition"
        case .health: "Health"
        case .settings: "Settings"
        }
    }

    var symbol: String {
        switch self {
        case .training: "dumbbell.fill"
        case .nutrition: "fork.knife"
        case .health: "heart.fill"
        case .settings: "gearshape.fill"
        }
    }
}

/// The gym logger, and the progress reps draws from it.
struct StandaloneTraining: View {
    let standalone: Standalone
    @State private var showing = 0

    var body: some View {
        VStack(spacing: 0) {
            HUDSegments(options: [(0, "Log"), (1, "Progress")], selection: $showing)
                .padding(.bottom, 10)
            if showing == 0 {
                TrainingPane(model: standalone.trainingModel())
            } else {
                LocalTilesView(surface: standalone.progress)
            }
        }
    }
}

/// fuel's tiles, and the food log over them.
struct StandaloneNutrition: View {
    let standalone: Standalone
    @State private var logging: FoodLogRequest?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                HUDButton(title: "Log food", symbol: "plus", prominent: true) { logging = FoodLogRequest() }
            }
            .padding(.bottom, 2)
            LocalTilesView(surface: standalone.nutrition)
        }
        .sheet(item: $logging, onDismiss: { Task { await standalone.syncFood() } }) { request in
            FoodLogSheet(
                model: FoodBridge.shared.model, start: request.start.flatMap(FoodLogTab.init(rawValue:)),
                route: request.route.flatMap(FoodDemoRoute.init(rawValue:)), onClose: { logging = nil })
        }
    }
}

/// vitals' tiles, and the lab entry.
struct StandaloneHealth: View {
    let standalone: Standalone
    @State private var addingLabs = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                HUDButton(title: "Add lab results", symbol: "plus") { addingLabs = true }
            }
            .padding(.bottom, 2)
            LocalTilesView(surface: standalone.health)
        }
        .sheet(isPresented: $addingLabs) {
            LabEntryView(
                close: { addingLabs = false }, demo: false,
                footnote: "They are kept on this iPhone, in Labs on the Health tab.",
                save: { entry in
                    let saved = await standalone.health.addLabs(entry)
                    if let problem = saved.problem, saved.saved == 0 { return .problem(problem) }
                    return .saved(saved.saved)
                })
        }
    }
}
