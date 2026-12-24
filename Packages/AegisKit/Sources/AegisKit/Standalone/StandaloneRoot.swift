import AegisCore
import AegisFitness
import AegisFood
import AegisTraining
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Standalone: Training, Nutrition and Health on this iPhone, with the
/// plugins inside the app, and Settings. Nothing here names a server; the
/// one way to one is the last entry of Settings.
public struct StandaloneRoot: View {
    @ObservedObject var standalone: Standalone
    @Environment(\.scenePhase) private var phase

    public init(standalone: Standalone) {
        self.standalone = standalone
    }

    public var body: some View {
        TabView {
            StandaloneTraining(standalone: standalone)
                .tabItem { Label("Training", systemImage: "dumbbell") }
            StandaloneNutrition(standalone: standalone)
                .tabItem { Label("Nutrition", systemImage: "fork.knife") }
            StandaloneHealth(standalone: standalone)
                .tabItem { Label("Health", systemImage: "heart") }
            StandaloneSettings(standalone: standalone)
                .tabItem { Label("Settings", systemImage: "gearshape") }
        }
        .tint(Theme.accent)
        .preferredColorScheme(.dark)
        .overlay(alignment: .top) {
            if let problem = standalone.problem {
                Text(problem).font(Theme.body(12)).foregroundStyle(Theme.warn).padding(10)
                    .background(Theme.void.opacity(0.9))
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
}

/// The gym logger, and the progress reps draws from it.
struct StandaloneTraining: View {
    let standalone: Standalone
    @State private var showing = 0

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $showing) {
                Text("Log").tag(0)
                Text("Progress").tag(1)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            if showing == 0 {
                TrainingPane(model: standalone.trainingModel())
            } else {
                LocalTilesView(surface: standalone.progress)
            }
        }
        .background(Theme.void.ignoresSafeArea())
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
            .padding(.horizontal, 14)
            .padding(.top, 8)
            LocalTilesView(surface: standalone.nutrition)
        }
        .background(Theme.void.ignoresSafeArea())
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
            .padding(.horizontal, 14)
            .padding(.top, 8)
            LocalTilesView(surface: standalone.health)
        }
        .background(Theme.void.ignoresSafeArea())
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
