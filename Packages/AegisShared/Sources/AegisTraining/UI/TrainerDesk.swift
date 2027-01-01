import AegisCore
import AegisDesign
import SwiftUI
import UniformTypeIdentifiers

/// What the app knows that the trainer's pages should say: in Aegis
/// Health, how old the last backup is.
public struct TrainerNotice {
    let text: String
    let button: String
    let action: () -> Void

    public init(text: String, button: String, action: @escaping () -> Void) {
        (self.text, self.button, self.action) = (text, button, action)
    }
}

/// Training with the trainer tools' switch over it: Mine, Clients,
/// Programs. With the tools off it is the owner's training and nothing
/// else, as if they did not exist: no store of theirs is opened.
public struct TrainerDesk<Mine: View>: View {
    @ObservedObject private var model: TrainingModel
    private let trainer: () -> TrainerModel?
    private let notice: TrainerNotice?
    private let mine: Mine
    @ObservedObject private var inbox = ProgressInbox.shared
    @AppStorage(TrainerTools.key) private var on = false
    @State private var own = TrainerPart.mine
    private let chosen: Binding<TrainerPart>?
    private let listed: Bool

    /// `trainer`: asked for only while the tools are on. Nil: it is not
    /// known yet whose clients they would be. `part`: for an app that
    /// chooses the part itself; `listed`: in its sidebar, where the clients
    /// are too (`ClientsSidebar`), so that the page has no switch and no list.
    public init(
        model: TrainingModel, trainer: @escaping () -> TrainerModel?, notice: TrainerNotice? = nil, part: Binding<TrainerPart>? = nil,
        listed: Bool = false, @ViewBuilder mine: () -> Mine
    ) {
        (chosen, self.listed) = (part, listed)
        self.model = model
        self.trainer = trainer
        self.notice = notice
        self.mine = mine()
    }

    private var selection: Binding<TrainerPart> { chosen ?? $own }
    private var part: TrainerPart {
        get { selection.wrappedValue }
        nonmutating set { selection.wrappedValue = newValue }
    }
    private var shown: TrainerPart { on ? part : .mine }

    public var body: some View {
        ZStack {
            VStack(spacing: 0) {
                // A session or an editor has the screen to itself.
                if on, !listed, shown != .mine || model.route == nil {
                    TSegments(options: TrainerPart.allCases.map { (value: $0, label: $0.title) }, selection: selection)
                        .padding(.bottom, 10)
                }
                if shown == .mine {
                    mine
                } else if let desk = trainer() {
                    TrainerPages(desk: desk, part: selection, notice: notice, listed: listed)
                        .environment(\.clientsOnServer, desk.server.isOn)
                }
            }
            if let file = inbox.file, !on { offer(file) }
        }
        .onChange(of: on) { _, on in if !on { part = .mine } }
        // A received programme is in the owner's own training.
        .onReceive(model.$received) { if $0 != nil { part = .mine } }
        // At once, or when the tools are turned on or it is known whose
        // clients these are.
        .onChange(of: on && inbox.file != nil && trainer() != nil, initial: true) { _, ready in if ready { take() } }
    }

    private func take() {
        guard on, let file = inbox.file, let desk = trainer() else { return }
        inbox.file = nil
        part = .clients
        desk.receive(file)
    }

    /// A progress file opens nowhere but here, so it says so.
    private func offer(_ file: Result<Data, ProgressFile.Failure>) -> some View {
        TOverlay(title: "Progress file", onClose: { inbox.file = nil }) {
            switch file {
            case .failure(let failure): words(failure.message, tint: TrainingTint.caution)
            case .success:
                words("This is a file that someone sends to their trainer. If that is you, turn on Trainer tools: Training then has Clients and Programs beside your own.", tint: Palette.text)
                words("It is not added to your own training, now or later. Settings turns the tools off again.")
                TButton("Turn on and open", prominent: true, wide: true, icon: TrainingIcon.trainer) { on = true }
            }
        }
    }
}

extension EnvironmentValues {
    /// The clients are on the trainer's server too, and not on this device
    /// alone.
    @Entry var clientsOnServer = false
}

/// Says on every page with a client's data that it is that, and not the
/// owner's.
struct ClientDataStrip: View {
    @Environment(\.clientsOnServer) private var onServer

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "lock").font(TrainingStyle.icon(11)).accessibilityHidden(true)
            Text("Client data. \(onServer ? "On your server and your devices" : "On this \(HostApp.device) only"), apart from your own.")
                .font(TrainingStyle.body(12)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .foregroundStyle(TrainingTint.client)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(TrainingTint.client.opacity(0.08))
        .overlay(alignment: .leading) { Rectangle().fill(TrainingTint.client).frame(width: 3) }
    }
}

/// Clients and Programs. On an iPad the list stays at the left and what
/// was opened is beside it.
struct TrainerPages: View {
    @ObservedObject var desk: TrainerModel
    @Binding var part: TrainerPart
    let notice: TrainerNotice?
    var listed = false

    var body: some View {
        if listed {
            GeometryReader { room in
                page(wide: false).environment(\.trainingColumns, TrainingColumns.fit(width: room.size.width))
            }
            .environment(\.clientsListed, true)
        } else if TrainingColumns.possible {
            GeometryReader { room in
                if TrainingColumns.fit(width: room.size.width) {
                    HStack(alignment: .top, spacing: 14) {
                        list(beside: true).frame(width: TrainingStyle.scaled(250))
                        page(wide: true)
                            .environment(\.trainingColumns, TrainingColumns.fit(width: room.size.width - TrainingStyle.scaled(264)))
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    }
                } else {
                    page(wide: false)
                }
            }
        } else {
            page(wide: false)
        }
    }

    @ViewBuilder private func list(beside: Bool) -> some View {
        if part == .programs { ProgramsList(desk: desk, beside: beside) } else { ClientsList(desk: desk, notice: notice, beside: beside) }
    }

    private func page(wide: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let problem = desk.problem { TFigure(symbol: TrainingIcon.caution, text: problem, tint: TrainingTint.caution, size: 11) }
            switch desk.route {
            case .arrival: ArrivalView(desk: desk)
            case .client(let id): ClientPage(desk: desk, clientID: id).id(id)
            case .program(let id): ProgramPage(desk: desk, programID: id).id(id)
            case .newProgram(let client): NewProgramView(desk: desk, clientID: client)
            case .send(let id): SendProgramView(desk: desk, programID: id)
            case nil:
                if listed, part == .clients {
                    NoClientChosen(desk: desk, notice: notice)
                } else if wide {
                    TScreen {
                        ClientDataStrip()
                        TPanel(tint: TrainingTint.client) {
                            words(part == .programs ? "Choose a program, or write a new one." : desk.clients.isEmpty
                                ? "Add a client, write a program for them and send it. Their progress comes back as a file."
                                : "Choose a client to see how they do.")
                        }
                    }
                } else {
                    list(beside: false)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(.easeInOut(duration: 0.18), value: desk.route)
        .onChange(of: part) { _, _ in if !listed, desk.route != .arrival { desk.path = [] } }
    }
}

/// The pages of one client's or the library's own training model: an
/// exercise, a session, a day being edited.
struct ClientRoute<Content: View>: View {
    @ObservedObject var training: TrainingModel
    @ViewBuilder var content: () -> Content

    var body: some View {
        if let route = training.route {
            VStack(spacing: 8) {
                ClientDataStrip()
                TrainingRouteView(model: training, route: route).swipeBack(isEnabled: true, training.leaveScreen)
            }
        } else {
            content()
        }
    }
}

// MARK: Lists

/// The page beside an app's own list of clients while none is open.
private struct NoClientChosen: View {
    @ObservedObject var desk: TrainerModel
    let notice: TrainerNotice?
    @State private var picking = false

    var body: some View {
        TScreen {
            ClientDataStrip()
            TPanel(title: "Clients", icon: TrainingIcon.trainer, tint: TrainingTint.client) {
                words(desk.clients.isEmpty
                    ? "Add a client, write a program for them and send it. Their progress comes back as a file."
                    : "Choose a client at the left to see how they do.")
                TButton("Open a progress file", tint: Palette.dim, icon: "doc") { picking = true }
            }
            if let notice, !desk.clients.isEmpty { NoticePanel(notice: notice) }
        }
        .opensProgress($picking, desk)
    }
}

private struct NoticePanel: View {
    let notice: TrainerNotice

    var body: some View {
        TPanel(tint: TrainingTint.caution) {
            words(notice.text, tint: TrainingTint.caution)
            TButton(notice.button, tint: TrainingTint.caution, icon: TrainingIcon.saved, action: notice.action)
        }
    }
}

private extension View {
    func opensProgress(_ picking: Binding<Bool>, _ desk: TrainerModel) -> some View {
        fileImporter(isPresented: picking, allowedContentTypes: [UTType(filenameExtension: ProgressMark.pathExtension) ?? .data]) { picked in
            if case .success(let url) = picked { desk.receive(ProgressFile.read(url)) }
        }
    }
}

extension TrainerModel {
    /// Whose file came last is first.
    var clientsByFile: [TrainerClient] { clients.sorted { ($0.lastFile ?? "", $0.added) > ($1.lastFile ?? "", $1.added) } }

    /// For an app that opens on its clients: the one at the top, unless
    /// something is open already.
    public func openFirstClient() {
        if path.isEmpty, let first = clientsByFile.first { path = [.client(first.id)] }
    }
}

/// The clients as a part of an app's own sidebar, with New client and the
/// programs under them. The app keeps which part is shown.
public struct ClientsSidebar: View {
    @ObservedObject private var desk: TrainerModel
    private let part: TrainerPart?
    private let onPart: (TrainerPart) -> Void
    @State private var naming = false
    @State private var name = ""
    @State private var picking = false
    @FocusState private var typing: Bool

    /// `part`: what is shown now; nil when it is something else of the app.
    public init(desk: TrainerModel, part: TrainerPart?, onPart: @escaping (TrainerPart) -> Void) {
        (self.desk, self.part, self.onPart) = (desk, part, onPart)
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                TLabel("Clients", color: TrainingTint.client, size: 10)
                Spacer(minLength: 0)
                TIconButton(symbol: "doc", label: "Open a progress file") { picking = true }
            }
            .padding(.leading, 14)
            .padding(.trailing, 4)
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(desk.clientsByFile) { client in row(client) }
                    add
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            SidebarLine(symbol: TrainingIcon.programme, title: "Programs", lit: part == .programs) {
                desk.path = []
                onPart(.programs)
            }
        }
        .opensProgress($picking, desk)
    }

    @ViewBuilder private var add: some View {
        if naming {
            VStack(alignment: .leading, spacing: 8) {
                TField(label: "New client", placeholder: "First and last name", text: $name, onSubmit: save)
                words("Only you see the name.")
                HStack(spacing: 8) {
                    TButton("Cancel", tint: Palette.dim, wide: true) { naming = false }
                    TButton("Add", prominent: true, wide: true, action: save)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        } else {
            TButton("New client", tint: TrainingTint.client, wide: true, icon: "plus") {
                name = ""
                naming = true
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
        }
    }

    private func save() {
        guard let client = desk.addClient(name: name) else { return }
        naming = false
        open(client)
    }

    private func open(_ client: TrainerClient) {
        desk.path = [.client(client.id)]
        onPart(.clients)
    }

    private func row(_ client: TrainerClient) -> some View {
        let lit = part == .clients && desk.clientInView?.id == client.id
        let figures = ClientFigures(
            desk.training(of: client.id).snapshot, program: desk.current(of: client.id), lastFile: client.lastFile.flatMap(TrainerDates.date),
            now: desk.now())
        let worth = !figures.notes.isEmpty
        return Button { open(client) } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: client.title).font(TrainingStyle.body(14)).foregroundStyle(lit ? Palette.text : Palette.text.opacity(0.85))
                        .lineLimit(TextSize.lines)
                    Text(detail(client, figures)).font(TrainingStyle.body(11)).foregroundStyle(worth ? TrainingTint.caution : Palette.dim)
                        .lineLimit(TextSize.lines)
                }
                Spacer(minLength: 0)
                if let change = figures.change {
                    Text(ClientFigures.percent(change)).font(TrainingStyle.mono(11)).foregroundStyle(change < 0 ? TrainingTint.caution : TrainingTint.done)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .frame(minHeight: TrainingStyle.minTarget)
            .background(lit ? TrainingTint.client.opacity(0.12) : .clear)
            .overlay(alignment: .leading) { Rectangle().fill(lit ? TrainingTint.client : .clear).frame(width: 3) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        #if os(iOS)
        .hoverEffect()
        #endif
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(lit ? [.isButton, .isSelected] : .isButton)
    }

    /// "today, 16 of 18": how new the file is, and what is done.
    private func detail(_ client: TrainerClient, _ figures: ClientFigures) -> String {
        guard let file = client.lastFile.flatMap(TrainerDates.date) else {
            return desk.current(of: client.id)?.lastSent == nil ? "nothing sent yet" : "nothing yet"
        }
        let day = TrainerDates.near(file, desk.now())
        return figures.expected.map { "\(day), \(figures.sessions) of \($0)" } ?? day
    }
}

private struct SidebarLine: View {
    let symbol: String
    let title: String
    let lit: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 11) {
                Image(systemName: symbol).font(.system(size: TrainingStyle.scaled(14)))
                    .foregroundStyle(lit ? TrainingTint.client : Palette.dim).frame(width: 22).accessibilityHidden(true)
                Text(title).font(TrainingStyle.body(14)).foregroundStyle(lit ? Palette.text : Palette.dim)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: TrainingStyle.minTarget)
            .background(lit ? TrainingTint.client.opacity(0.12) : .clear)
            .overlay(alignment: .leading) { Rectangle().fill(lit ? TrainingTint.client : .clear).frame(width: 3) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        #if os(iOS)
        .hoverEffect()
        #endif
        .accessibilityAddTraits(lit ? .isSelected : [])
    }
}

struct ClientsList: View {
    @ObservedObject var desk: TrainerModel
    let notice: TrainerNotice?
    /// Beside a page that says already whose data this is.
    var beside = false
    @State private var naming = false
    @State private var name = ""
    @State private var picking = false

    var body: some View {
        let clients = desk.clientsByFile
        TScreen {
            if !beside { ClientDataStrip() }
            TPanel(
                title: clients.isEmpty ? "Clients" : "\(clients.count) \(clients.count == 1 ? "client" : "clients")", icon: TrainingIcon.trainer,
                trailing: clients.count > 1 && !beside ? "newest file first" : nil, tint: TrainingTint.client
            ) {
                if clients.isEmpty { words("No clients yet. Add one, write a program for them, and send it. Their progress comes back as a file.") }
                VStack(spacing: 0) {
                    ForEach(Array(clients.enumerated()), id: \.element.id) { index, client in
                        if index > 0 { TRule() }
                        ClientRow(desk: desk, client: client)
                    }
                }
            }
            if let notice, !clients.isEmpty { NoticePanel(notice: notice) }
            if naming {
                TPanel(title: "New client", icon: TrainingIcon.trainer, tint: TrainingTint.client) {
                    TField(label: "Name", placeholder: "First and last name", text: $name, onSubmit: add)
                    words("Only you see the name. It is in no file you send.")
                    HStack(spacing: 8) {
                        TButton("Cancel", tint: Palette.dim, wide: true) { naming = false }
                        TButton("Add", prominent: true, wide: true, icon: TrainingIcon.done, action: add)
                    }
                }
            } else {
                HStack(spacing: 8) {
                    TButton("Open file", tint: Palette.dim, wide: true, icon: "doc") { picking = true }
                    TButton("New client", wide: true, icon: "plus") {
                        name = ""
                        naming = true
                    }
                }
            }
        }
        .opensProgress($picking, desk)
    }

    private func add() {
        guard let client = desk.addClient(name: name) else { return }
        naming = false
        desk.path = [.client(client.id)]
    }
}

private struct ClientRow: View {
    @ObservedObject var desk: TrainerModel
    let client: TrainerClient

    var body: some View {
        let program = desk.current(of: client.id)
        let figures = ClientFigures(
            desk.training(of: client.id).snapshot, program: program, lastFile: client.lastFile.flatMap(TrainerDates.date), now: desk.now())
        let file = client.lastFile.flatMap(TrainerDates.date).map { "File of \(TrainerDates.near($0, desk.now()))" }
        Button { desk.path = [.client(client.id)] } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(verbatim: client.title).font(TrainingStyle.body(15))
                        .foregroundStyle(desk.path.first == .client(client.id) ? TrainingTint.client : Palette.text).lineLimit(TextSize.lines)
                    Spacer(minLength: 4)
                    if let change = figures.change { TBadge(ClientFigures.percent(change), tint: TrainingTint.record) }
                }
                words(detail(program, figures))
                if let file {
                    HStack(spacing: 8) {
                        words(file)
                        Spacer(minLength: 4)
                        if let expected = figures.expected {
                            Text("\(figures.sessions) of \(expected)").font(TrainingStyle.mono(12))
                                .foregroundStyle(figures.notes.isEmpty ? Palette.dim : TrainingTint.caution)
                        }
                    }
                }
            }
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    private func detail(_ program: TrainerProgram?, _ figures: ClientFigures) -> String {
        guard let program else { return "No program yet" }
        if let week = figures.week { return "\(program.name), week \(week)\(figures.weeks.map { " of \($0)" } ?? "")" }
        guard let sent = program.lastSent?.sent else { return "\(program.name), not sent yet" }
        return "\(program.name), sent \(TrainerDates.near(sent, desk.now())), nothing yet"
    }
}

struct ProgramsList: View {
    @ObservedObject var desk: TrainerModel
    var beside = false

    var body: some View {
        TScreen {
            if !beside { ClientDataStrip() }
            section("For nobody yet", desk.programs(of: nil), empty: "Programs written here can be sent to any client, a copy for each.")
            section("For a client", desk.programs.filter { $0.clientID != nil }, empty: "None yet.")
            TButton("New program", wide: true, icon: "plus") { desk.path = [.newProgram(client: nil)] }
        }
    }

    private func section(_ title: String, _ programs: [TrainerProgram], empty: String) -> some View {
        TPanel(title: title, icon: TrainingIcon.programme, trailing: programs.isEmpty ? nil : "\(programs.count)", tint: TrainingTint.client) {
            if programs.isEmpty { words(empty) }
            VStack(spacing: 0) {
                ForEach(Array(programs.enumerated()), id: \.element.id) { index, program in
                    if index > 0 { TRule() }
                    TRow(
                        title: program.name, detail: detail(program),
                        tint: desk.path.first == .program(program.id) ? TrainingTint.client : Palette.text
                    ) { desk.path = [.program(program.id)] }
                }
            }
        }
    }

    private func detail(_ program: TrainerProgram) -> String {
        let days = "\(program.days.count) \(program.days.count == 1 ? "day" : "days")"
        guard let client = desk.client(program.clientID) else { return days }
        return "\(client.title), \(desk.standing(of: program))"
    }
}

/// Days as a trainer reads them. What a file says is a day and no time.
enum TrainerDates {
    static func date(_ day: String) -> Date? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return Calendar.current.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
    }

    /// "today", "yesterday", "Dec 30".
    static func near(_ date: Date, _ now: Date) -> String {
        let calendar = Calendar.current
        switch calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: now)).day {
        case 0: return "today"
        case 1: return "yesterday"
        default: return date.formatted(.dateTime.month(.abbreviated).day())
        }
    }
}

extension TrainerModel {
    /// "version 3, not sent", "version 2".
    func standing(of program: TrainerProgram) -> String {
        let next = nextVersion(program)
        return next == program.lastSent?.number ? "version \(next)" : "version \(next), not sent"
    }
}
