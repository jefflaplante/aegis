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
    @State private var part = TrainerPart.mine

    /// `trainer`: asked for only while the tools are on. Nil: it is not
    /// known yet whose clients they would be.
    public init(
        model: TrainingModel, trainer: @escaping () -> TrainerModel?, notice: TrainerNotice? = nil, @ViewBuilder mine: () -> Mine
    ) {
        self.model = model
        self.trainer = trainer
        self.notice = notice
        self.mine = mine()
    }

    private var shown: TrainerPart { on ? part : .mine }

    public var body: some View {
        ZStack {
            VStack(spacing: 0) {
                // A session or an editor has the screen to itself.
                if on, shown != .mine || model.route == nil {
                    TSegments(options: TrainerPart.allCases.map { (value: $0, label: $0.title) }, selection: $part)
                        .padding(.bottom, 10)
                }
                if shown == .mine {
                    mine
                } else if let desk = trainer() {
                    TrainerPages(desk: desk, part: $part, notice: notice)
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

/// Says on every page with a client's data that it is that, and not the
/// owner's.
struct ClientDataStrip: View {
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "lock").font(TrainingStyle.icon(11)).accessibilityHidden(true)
            Text("Client data. On this \(HostApp.device) only, apart from your own.")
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

    var body: some View {
        if TrainingColumns.possible {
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
                if wide {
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
        .onChange(of: part) { _, _ in if desk.route != .arrival { desk.path = [] } }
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

struct ClientsList: View {
    @ObservedObject var desk: TrainerModel
    let notice: TrainerNotice?
    /// Beside a page that says already whose data this is.
    var beside = false
    @State private var naming = false
    @State private var name = ""
    @State private var picking = false

    var body: some View {
        // Whose file came last is first.
        let clients = desk.clients.sorted { ($0.lastFile ?? "", $0.added) > ($1.lastFile ?? "", $1.added) }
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
            if let notice, !clients.isEmpty {
                TPanel(tint: TrainingTint.caution) {
                    words(notice.text, tint: TrainingTint.caution)
                    TButton(notice.button, tint: TrainingTint.caution, icon: TrainingIcon.saved, action: notice.action)
                }
            }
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
        .fileImporter(isPresented: $picking, allowedContentTypes: [UTType(filenameExtension: ProgressMark.pathExtension) ?? .data]) { picked in
            if case .success(let url) = picked { desk.receive(ProgressFile.read(url)) }
        }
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
        return "\(client.title), \(days), \(desk.standing(of: program))"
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
