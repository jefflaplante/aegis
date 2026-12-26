import AegisCore
import AegisFitness
import AegisFood
import AegisScene
import AegisTraining
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Training, Nutrition and Health on this iPhone, and Settings: a grid
/// backdrop, a header row whose corner icons choose what is shown, and the
/// page under it inside the same margin. No system tab bar.
struct HealthRoot: View {
    @ObservedObject var home: HealthHome
    @Environment(\.scenePhase) private var phase
    @State private var section: HealthSection = .training

    var body: some View {
        ZStack {
            Backdrop()
            if home.restarting { RestartCover() } else { page }
        }
        .tint(Theme.accent)
        .preferredColorScheme(.dark)
        .modifier(DecisionHost())
        .sheet(item: $home.foodLog, onDismiss: { Task { await home.syncFood() } }) { request in
            FoodLogSheet(
                model: FoodBridge.shared.model, start: request.start.flatMap(FoodLogTab.init(rawValue:)),
                route: request.route.flatMap(FoodDemoRoute.init(rawValue:)), onClose: { home.foodLog = nil })
        }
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
            guard !home.restarting else { return }
            if now == .active {
                home.checkBackup()
                home.timers.start()
                Task { await home.syncAll() }
            } else if now == .background {
                home.timers.stop()
            }
        }
        .task {
            home.timers.start()
            await home.syncAll()
        }
    }

    private var page: some View {
        VStack(spacing: 10) {
            header
            if let problem = home.problem {
                HUDPanel(title: "Not done", tint: Theme.warn) {
                    Text(problem).font(Theme.body(12)).foregroundStyle(Theme.text)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if home.backupDue, section != .settings {
                BackupLine(onOpen: { section = .settings }, onLater: {
                    BackupReminder().putOff()
                    home.checkBackup()
                })
            }
            Group {
                switch section {
                case .training: TrainingTab(home: home)
                case .nutrition: NutritionTab(home: home)
                case .health: HealthTab(home: home)
                case .settings: HealthSettings(home: home)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .padding(.horizontal, 14)
        .padding(.top, 4)
    }

    /// The name and the date, what is shown in words, and the icons that
    /// choose it.
    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                HUDLabel(text: HostApp.name, color: Theme.text, size: 13)
                    .fixedSize()
                HStack(spacing: 6) {
                    Rectangle().fill(Theme.accent).frame(width: 3, height: 10)
                    HUDLabel(text: home.sample ? "\(section.title) \u{00B7} sample data" : section.title, color: Theme.accent, size: 9)
                        .fixedSize()
                    if !home.sample {
                        Ticking(every: 60) { now in
                            HUDLabel(
                                text: now.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
                                    .replacingOccurrences(of: ",", with: ""),
                                color: Theme.dim, size: 9)
                                .fixedSize()
                        }
                    }
                }
            }
            Spacer(minLength: 4)
            HStack(spacing: 0) {
                ForEach(HealthSection.allCases, id: \.self) { item in
                    PhoneHeaderIcon(symbol: item.symbol, label: item.title, lit: section == item) { section = item }
                }
            }
            // The icons' touch areas reach into the margin.
            .padding(.trailing, -8)
        }
        .frame(minHeight: 48)
    }
}

/// What home shows under its header.
enum HealthSection: CaseIterable {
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
struct TrainingTab: View {
    let home: HealthHome
    @State private var showing = 0

    var body: some View {
        VStack(spacing: 0) {
            HUDSegments(options: [(0, "Log"), (1, "Progress")], selection: $showing)
                .padding(.bottom, 10)
            if showing == 0 {
                TrainingPane(model: home.trainingModel())
            } else {
                LocalTilesView(surface: home.progress)
            }
        }
    }
}

/// fuel's tiles, and the food log over them.
struct NutritionTab: View {
    let home: HealthHome

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                HUDButton(title: "Log food", symbol: "plus", prominent: true) { home.foodLog = FoodLogRequest() }
            }
            .padding(.bottom, 2)
            LocalTilesView(surface: home.nutrition)
        }
    }
}

/// vitals' tiles, and the lab entry.
struct HealthTab: View {
    let home: HealthHome
    @State private var addingLabs = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                HUDButton(title: "Add lab results", symbol: "plus") { addingLabs = true }
            }
            .padding(.bottom, 2)
            LocalTilesView(surface: home.health)
        }
        .sheet(isPresented: $addingLabs) {
            LabEntryView(
                close: { addingLabs = false }, demo: false,
                footnote: "They are kept on this iPhone, in Labs on the Health tab.",
                save: { entry in
                    let saved = await home.health.addLabs(entry)
                    if let problem = saved.problem, saved.saved == 0 { return .problem(problem) }
                    return .saved(saved.saved)
                })
        }
    }
}
