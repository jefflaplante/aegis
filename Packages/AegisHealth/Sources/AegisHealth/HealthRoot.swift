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

/// Training, Nutrition and Health on this device, and Settings: a grid
/// backdrop, a header row whose corner icons choose what is shown, and the
/// page under it inside the same margin. No system tab bar.
///
/// On an iPad with room for it, the header is a list at the left instead,
/// and the coach can stay open at the right. In a narrow window an iPad
/// has the iPhone's layout.
struct HealthRoot: View {
    @ObservedObject var home: HealthHome
    @ObservedObject private var coach: Coach
    @Environment(\.scenePhase) private var phase
    @State private var section: HealthSection = .training
    @State private var asking: CoachStart?
    /// The coach's column, where there is room for one.
    @State private var beside = CoachStart()
    @AppStorage("aegis.health.coach.beside") private var besideShown = true
    @AppStorage("aegis.health.coach.client.beside") private var clientBesideShown = true
    @AppStorage(TrainerTools.key) private var trains = false
    @AppStorage(TrainerTools.coachKey) private var coachesClients = false
    /// Which part of Training, while the trainer tools are on.
    @State private var part = TrainerPart.mine
    @State private var opened = false
    /// The client the coach was asked about, over the page.
    @State private var askingAbout: AskedClient?

    init(home: HealthHome) {
        self.home = home
        coach = home.coach
    }

    var body: some View {
        ZStack {
            Backdrop()
            if home.restarting {
                RestartCover()
            } else if HealthLayout.possible {
                GeometryReader { room in content(HealthLayout(width: room.size.width)) }
            } else {
                content(HealthLayout(width: 0))
            }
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
        .sheet(item: $askingAbout) { asked in
            if let desk = home.trainer() {
                CoachSheet(coach: coach, client: CoachClient(asked.id, desk: desk), start: CoachStart(), onClose: { askingAbout = nil })
            }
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
                askingAbout = nil
                return
            }
            // Progress someone sent to their trainer: Training shows it.
            if ProgressInbox.shared.open(url) {
                section = .training
                home.foodLog = nil
                asking = nil
                askingAbout = nil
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

    /// The page is one view in every layout, so that it keeps its place
    /// when the window changes size.
    private func content(_ layout: HealthLayout) -> some View {
        HStack(spacing: 0) {
            if layout.list {
                HealthSidebar(
                    home: home, coach: coach, section: $section, part: $part, desk: trains ? home.trainer() : nil,
                    coachOpen: layout.coach && besideShown && !onClients
                ) {
                    guard layout.coach else { return asking = CoachStart() }
                    // Never beside a client: theirs is another conversation.
                    if onClients { (part, besideShown) = (.mine, true) } else { besideShown.toggle() }
                }
                .frame(width: HealthLayout.listWidth)
                divider
            }
            page(layout)
            if layout.coach, onClients {
                if let desk = home.trainer(), coach.isOn, coachesClients, clientBesideShown {
                    ClientCoachColumn(desk: desk, coach: coach) { clientBesideShown = false }
                }
            } else if layout.coach, coach.isOn, besideShown {
                divider
                CoachSheet(coach: coach, start: beside, beside: true, onClose: { besideShown = false })
                    .id(beside.id)
                    .frame(width: HealthLayout.coachWidth)
            }
        }
    }

    /// The page is about clients, not about the owner.
    private var onClients: Bool { trains && section == .training && part != .mine }

    /// The button on a client's page, while there is a conversation to open.
    private func clientCoach(_ layout: HealthLayout) -> ClientCoachAction? {
        guard coach.isOn, coachesClients, !(layout.coach && clientBesideShown) else { return nil }
        return ClientCoachAction(title: "Ask the coach") { id in
            if layout.coach { clientBesideShown = true } else { askingAbout = AskedClient(id: id) }
        }
    }

    private var divider: some View { Rectangle().fill(Theme.line.opacity(0.5)).frame(width: 1).ignoresSafeArea() }

    /// A question from a card: to the column where there is one.
    private func ask(_ start: CoachStart, _ layout: HealthLayout) {
        if layout.coach {
            beside = start
            besideShown = true
        } else {
            asking = start
        }
    }

    private func page(_ layout: HealthLayout) -> some View {
        VStack(spacing: 10) {
            if !layout.list { header.besideWindowControls() }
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
                case .training:
                    TrainingTab(
                        home: home, top: weekCard(layout), bleed: layout.list ? 0 : nil, part: $part, listed: layout.list,
                        onBackup: { section = .settings })
                        .environment(\.clientCoach, clientCoach(layout))
                case .nutrition: NutritionTab(home: home, top: weekCard(layout))
                case .health: HealthTab(home: home)
                case .settings: HealthSettings(home: home).frame(maxWidth: layout.list ? 680 : .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .padding(.horizontal, 14)
        .padding(.top, layout.list ? 14 : 4)
        .onAppear {
            // With the trainer tools on, an iPad opens on the clients.
            guard !opened, layout.list, trains, section == .training, let desk = home.trainer() else { return opened = true }
            opened = true
            part = .clients
            desk.openFirstClient()
        }
    }

    private func weekCard(_ layout: HealthLayout) -> AnyView? {
        guard coach.isOn else { return nil }
        return AnyView(CoachWeekCard(coach: coach) { ask(CoachStart(question: CoachStart.week), layout) })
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

    private var date: some View { HealthDate() }
}

struct AskedClient: Identifiable {
    let id: String
}

/// The conversation about the client whose page is open, and no other: for
/// another client it is another column, and without one there is none.
private struct ClientCoachColumn: View {
    @ObservedObject var desk: TrainerModel
    let coach: Coach
    let onClose: () -> Void

    var body: some View {
        if let client = desk.clientInView {
            Rectangle().fill(Theme.line.opacity(0.5)).frame(width: 1).ignoresSafeArea()
            CoachSheet(coach: coach, client: CoachClient(client.id, desk: desk), start: CoachStart(), beside: true, onClose: onClose)
                .id(client.id)
                .frame(width: HealthLayout.coachWidth)
        }
    }
}

struct HealthDate: View {
    var body: some View {
        Ticking(every: 60) { now in
            HUDLabel(
                text: now.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
                    .replacingOccurrences(of: ",", with: ""),
                color: Theme.dim, size: 9, single: true)
                .lineLimit(1).minimumScaleFactor(0.6)
        }
    }
}

/// How the window's width is used.
struct HealthLayout: Equatable {
    /// The list at the left in place of the header's icons.
    let list: Bool
    /// Room for the coach beside the page.
    let coach: Bool

    static let listWidth: CGFloat = 220
    static let coachWidth: CGFloat = 320
    /// An iPhone keeps its one column, on its side too.
    static let possible = HostApp.device == "iPad"

    /// The page beside the list is then at least as wide as a phone's
    /// screen, and larger text needs more room.
    init(width: CGFloat) {
        list = width >= Self.listWidth + Theme.scaled(440)
        coach = list && width >= Self.listWidth + Self.coachWidth + Theme.scaled(460)
    }
}

/// The iPad's list: the same four pages as the header's icons, and the
/// coach. For a trainer the clients come first, and these are theirs below.
struct HealthSidebar: View {
    @ObservedObject var home: HealthHome
    @ObservedObject var coach: Coach
    @Binding var section: HealthSection
    @Binding var part: TrainerPart
    /// Nil: the trainer tools are off.
    let desk: TrainerModel?
    let coachOpen: Bool
    let onCoach: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            VStack(alignment: .leading, spacing: 5) {
                HUDLabel(text: HostApp.name, color: Theme.text, size: 14)
                if home.sample { HUDLabel(text: "sample data", color: Theme.accent, size: 9) } else { HealthDate() }
            }
            .padding(.horizontal, 14)
            .besideWindowControls()
            .padding(.bottom, 12)
            if let desk {
                ClientsSidebar(desk: desk, part: section == .training ? part : nil) { chosen in (section, part) = (.training, chosen) }
                    .frame(maxHeight: .infinity, alignment: .top)
                HUDLabel(text: "Mine", color: Theme.accent, size: 10)
                    .padding(.horizontal, 14).padding(.top, 14).padding(.bottom, 4)
            }
            ForEach(HealthSection.allCases, id: \.self) { item in
                if item != .settings { row(item) }
            }
            if coach.isOn {
                SidebarRow(symbol: "text.bubble", title: "Coach", lit: false, open: coachOpen, action: onCoach)
            }
            if desk == nil { Spacer(minLength: 0) }
            row(.settings)
        }
        .padding(.top, 14)
        .padding(.bottom, 10)
        .frame(maxHeight: .infinity, alignment: .top)
        // The keyboard is for the page or the coach: over the list, it
        // would otherwise squeeze the clients away.
        .ignoresSafeArea(.keyboard)
    }

    private func row(_ item: HealthSection) -> some View {
        let lit = section == item && (item != .training || desk == nil || part == .mine)
        return SidebarRow(symbol: item.symbol, title: item.title, lit: lit) {
            section = item
            if item == .training { part = .mine }
        }
    }
}

struct SidebarRow: View {
    let symbol: String
    let title: String
    let lit: Bool
    /// Shown beside the page, which has its own row.
    var open = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 11) {
                Image(systemName: symbol).font(.system(size: Theme.scaled(14)))
                    .foregroundStyle(lit || open ? Theme.accent : Theme.dim).frame(width: 22).accessibilityHidden(true)
                Text(title).font(Theme.body(14)).foregroundStyle(lit ? Theme.text : Theme.dim)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: Theme.minTarget)
            .background(lit ? Theme.accent.opacity(0.12) : .clear)
            .overlay(alignment: .leading) { Rectangle().fill(lit ? Theme.accent : .clear).frame(width: 3) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        #if os(iOS)
        .hoverEffect()
        #endif
        .accessibilityAddTraits(lit || open ? .isSelected : [])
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
    /// As `TrainingPane`'s: 0 beside something else.
    var bleed: CGFloat?
    @Binding var part: TrainerPart
    /// The app's sidebar has the clients.
    let listed: Bool
    let onBackup: () -> Void
    @State private var showing = 0

    var body: some View {
        TrainerDesk(model: home.trainingModel(), trainer: home.trainer, notice: home.clientsNotBackedUp(onBackup), part: $part, listed: listed) {
            HUDSegments(options: [(0, "Log"), (1, "Progress")], selection: $showing)
                .padding(.bottom, 10)
            if showing == 0 {
                TrainingPane(model: home.trainingModel(), bleed: bleed)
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

private extension View {
    /// On an iPad a window that does not fill the screen has its close and
    /// resize buttons over its own top left corner.
    @ViewBuilder func besideWindowControls() -> some View {
        #if os(iOS)
        if #available(iOS 26.0, *), HealthLayout.possible {
            containerCornerOffset(.leading, sizeToFit: true)
        } else {
            self
        }
        #else
        self
        #endif
    }
}
