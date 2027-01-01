import AegisCore
import AegisDesign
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
    @ObservedObject private var coach: Coach
    @Environment(\.scenePhase) private var phase
    @State private var section: HealthSection = .training
    @State private var asking: CoachStart?

    init(home: HealthHome) {
        self.home = home
        coach = home.coach
    }

    var body: some View {
        ZStack {
            Backdrop()
            if home.restarting { RestartCover() } else { page }
        }
        .tint(Theme.accent)
        .preferredColorScheme(.dark)
        // The size of the window, for the sheets of details over it.
        .modifier(WindowRoomReader())
        .modifier(DecisionHost())
        .sheet(item: $home.foodLog, onDismiss: {
            if let next = home.coachNext {
                home.coachNext = nil
                asking = next
            }
            Task { await home.syncFood() }
        }) { request in
            FoodLogSheet(
                model: FoodBridge.shared.model, start: request.start.flatMap(FoodLogTab.init(rawValue:)),
                route: request.route.flatMap(FoodDemoRoute.init(rawValue:)), onClose: { home.foodLog = nil })
        }
        .sheet(item: $asking) { start in
            if coach.isOn {
                CoachSheet(coach: coach, start: start, onClose: { asking = nil })
            } else {
                // Once it is on, the conversation takes this place.
                CoachSetup(coach: coach, why: CoachSetup.photoNeedsIt) { if !coach.isOn { asking = nil } }
            }
        }
        .onOpenURL { url in
            // A programme someone sent, from Messages or Files.
            if HealthLaunch.shared.openProgramme(url) {
                section = .training
                home.foodLog = nil
                asking = nil
                return
            }
            // A Home Screen or Lock Screen widget: its own page.
            switch GlanceStore.name(in: url) {
            case "training": section = .training
            case "caffeine", "food", "water":
                section = .nutrition
                asking = nil
                home.openFoodLog(start: nil, route: nil)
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
            // Training is what is shown first.
            HealthLaunch.shared.showWaiting()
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
                case .training: TrainingTab(home: home, top: weekCard)
                case .nutrition: NutritionTab(home: home, top: weekCard)
                case .health: HealthTab(home: home)
                case .settings: HealthSettings(home: home)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .padding(.horizontal, 14)
        .padding(.top, 4)
    }

    private var weekCard: AnyView? {
        guard coach.isOn else { return nil }
        return AnyView(CoachWeekCard(coach: coach) { asking = CoachStart(question: CoachStart.week) })
    }

    /// The name and the date, what is shown in words, and the icons that
    /// choose it.
    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                HUDLabel(text: HostApp.name, color: Theme.text, size: 13, single: true)
                    .lineLimit(1).minimumScaleFactor(0.6)
                HStack(spacing: 6) {
                    Rectangle().fill(Theme.accent).frame(width: 3, height: 10)
                    HUDLabel(text: home.sample ? "\(section.title) \u{00B7} sample data" : section.title, color: Theme.accent, size: 9)
                        .lineLimit(TextSize.stacks ? 2 : 1).minimumScaleFactor(0.6)
                    if !home.sample, !TextSize.stacks { date }
                }
                // In large text it has a line of its own.
                if !home.sample, TextSize.stacks { date }
            }
            Spacer(minLength: 4)
            HStack(spacing: 0) {
                if coach.isOn {
                    PhoneHeaderIcon(symbol: "text.bubble", label: "Coach") { asking = CoachStart() }
                }
                ForEach(HealthSection.allCases, id: \.self) { item in
                    PhoneHeaderIcon(symbol: item.symbol, label: item.title, lit: section == item) { section = item }
                }
            }
            // With the coach's there are five: the words give way.
            .layoutPriority(1)
            // The icons' touch areas reach into the margin.
            .padding(.trailing, -8)
        }
        .frame(minHeight: 48)
    }

    private var date: some View {
        Ticking(every: 60) { now in
            HUDLabel(
                text: now.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
                    .replacingOccurrences(of: ",", with: ""),
                color: Theme.dim, size: 9, single: true)
                .lineLimit(1).minimumScaleFactor(0.6)
        }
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
    var top: AnyView?
    @State private var showing = 0

    var body: some View {
        VStack(spacing: 0) {
            HUDSegments(options: [(0, "Log"), (1, "Progress")], selection: $showing)
                .padding(.bottom, 10)
            if showing == 0 {
                TrainingPane(model: home.trainingModel())
            } else {
                LocalTilesView(surface: home.progress, top: top, refresh: { await home.syncAll() })
            }
        }
        // A received programme is in the log.
        .onReceive(home.trainingModel().$received) { if $0 != nil { showing = 0 } }
    }
}

/// fuel's tiles, and the food log over them.
struct NutritionTab: View {
    let home: HealthHome
    var top: AnyView?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                HUDButton(title: "Log food", symbol: "plus", prominent: true) { home.openFoodLog(start: nil, route: nil) }
            }
            .padding(.bottom, 2)
            LocalTilesView(surface: home.nutrition, top: top, refresh: { await home.syncAll() })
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
            LocalTilesView(surface: home.health, refresh: { await home.syncAll() })
        }
        .sheet(isPresented: $addingLabs) {
            LabEntryView(
                close: { addingLabs = false }, demo: false,
                footnote: "They are kept on this \(HostApp.device), in Labs on the Health tab.",
                save: { entry in
                    let saved = await home.health.addLabs(entry)
                    if let problem = saved.problem, saved.saved == 0 { return .problem(problem) }
                    return .saved(saved.saved)
                })
        }
    }
}
