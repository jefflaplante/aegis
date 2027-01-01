import AegisCore
import AegisDesign
import SwiftUI

/// One client: how they do in their program, and everything that can be
/// done about them.
struct ClientPage: View {
    @ObservedObject var desk: TrainerModel
    let clientID: String

    var body: some View {
        if let client = desk.client(clientID) {
            let training = desk.training(of: clientID)
            ClientRoute(training: training) { ClientHome(desk: desk, training: training, client: client) }
        } else {
            words("This client is no longer here.")
        }
    }
}

private struct ClientHome: View {
    @ObservedObject var desk: TrainerModel
    @ObservedObject var training: TrainingModel
    let client: TrainerClient
    @Environment(\.clientCoach) private var coach
    @Environment(\.clientsListed) private var listed

    @State private var renaming = false
    @State private var name = ""
    @State private var lift: String?
    @State private var moving: ClientID?
    @State private var deleting = false

    var body: some View {
        let program = desk.current(of: client.id)
        let figures = ClientFigures(training.snapshot, program: program, lastFile: client.lastFile.flatMap(TrainerDates.date), now: desk.now())
        VStack(spacing: 8) {
            TScreenHeader(title: client.title, onBack: back) {
                TIconButton(symbol: "pencil", label: "Rename") {
                    name = client.name
                    renaming.toggle()
                }
            }
            TScreen {
                ClientDataStrip()
                if renaming { rename }
                TPanel(title: program?.name ?? "No program yet", icon: TrainingIcon.programme, trailing: client.code, tint: TrainingTint.client) {
                    words(line(program, figures))
                    HStack(spacing: 8) {
                        if let program {
                            TButton("Program", wide: true, icon: TrainingIcon.programme) { desk.open(.program(program.id)) }
                            if desk.nextVersion(program) != program.lastSent?.number {
                                TButton("Send", prominent: true, wide: true, icon: TrainingIcon.share) { desk.open(.send(program: program.id)) }
                            }
                        } else {
                            TButton("Write a program", prominent: true, wide: true, icon: "plus") { desk.open(.newProgram(client: client.id)) }
                        }
                    }
                    if let coach { TButton(coach.title, tint: TrainingTint.client, wide: true, icon: "text.bubble") { coach.action(client.id) } }
                }
                if training.snapshot.finished.isEmpty {
                    if program?.lastSent != nil {
                        words("Nothing came back yet. When they share their progress, open the file they send you and it lands here.")
                    }
                } else {
                    tiles(figures)
                    if !figures.notes.isEmpty {
                        TPanel(title: "Worth a look", icon: TrainingIcon.caution, tint: TrainingTint.caution) {
                            ForEach(figures.notes, id: \.self) { words($0, tint: Palette.text) }
                        }
                    }
                    if figures.lifts.isEmpty {
                        TColumns { weeks(figures, program) } trailing: { sessions }
                    } else {
                        TColumns { lifts(figures) } trailing: {
                            weeks(figures, program)
                            sessions
                        }
                    }
                }
                phones
                more(program)
            }
        }
    }

    private var back: (() -> Void)? {
        if listed, desk.path.count == 1 { return nil }
        return { desk.back() }
    }

    private func line(_ program: TrainerProgram?, _ figures: ClientFigures) -> String {
        guard let program else { return "Write one, or copy one of yours. Then send it: their first file answers its code." }
        var parts = [desk.standing(of: program)]
        if let week = figures.week { parts.append("week \(week)\(figures.weeks.map { " of \($0)" } ?? "")") }
        if let file = client.lastFile.flatMap(TrainerDates.date) { parts.append("last file \(TrainerDates.near(file, desk.now()))") }
        let text = parts.joined(separator: ", ")
        return text.prefix(1).uppercased() + text.dropFirst() + "."
    }

    private var rename: some View {
        TPanel(title: "Name", icon: "pencil", tint: TrainingTint.client) {
            TField(label: "", placeholder: "First and last name", text: $name, onSubmit: saveName)
            words("Only you see it. It is in no file you send.")
            HStack(spacing: 8) {
                TButton("Cancel", tint: Palette.dim, wide: true) { renaming = false }
                TButton("Save", prominent: true, wide: true, icon: TrainingIcon.done, action: saveName)
            }
        }
    }

    private func saveName() {
        desk.rename(client.id, name)
        renaming = false
    }

    private func tiles(_ figures: ClientFigures) -> some View {
        TPanel {
            HStack(alignment: .top) {
                TMetric(label: "Sessions", color: TrainingTint.load, icon: TrainingIcon.session) {
                    Text(figures.expected.map { "\(figures.sessions) of \($0)" } ?? "\(figures.sessions)")
                }
                TMetric(label: "Est. 1RM", color: TrainingTint.record, icon: TrainingIcon.record) {
                    Text(figures.change.map(ClientFigures.percent) ?? "-")
                }
                TMetric(label: "Effort", color: TrainingTint.effort, icon: TrainingIcon.effort) {
                    Text(figures.effort.map { String(format: "%.1f", $0) } ?? "-")
                }
            }
        }
    }

    @ViewBuilder private func lifts(_ figures: ClientFigures) -> some View {
        if let shown = figures.lifts.first(where: { $0.id == lift }) ?? figures.lifts.first {
            TPanel(title: shown.name, icon: TrainingIcon.record, trailing: "estimated 1RM", tint: TrainingTint.record) { OneRMChart(series: shown.series) }
            TPanel(title: "Main lifts", icon: TrainingIcon.exercise, trailing: "since the start", tint: TrainingTint.record) {
                VStack(spacing: 0) {
                    ForEach(Array(figures.lifts.enumerated()), id: \.element.id) { index, one in
                        if index > 0 { TRule() }
                        TRow(
                            title: one.name, detail: Fmt.weight(one.best.rounded(), one.unit), value: ClientFigures.percent(one.change),
                            tint: one.id == shown.id ? TrainingTint.record : Palette.text,
                            valueTint: one.change < 0 ? TrainingTint.caution : TrainingTint.done, chevron: one.id == shown.id
                        ) { if one.id == shown.id { training.open(.exerciseDetail(exerciseID: one.id)) } else { lift = one.id } }
                        .accessibilityHint(one.id == shown.id ? "Opens its history" : "Shows it in the chart")
                    }
                }
            }
        }
    }

    private func weeks(_ figures: ClientFigures, _ program: TrainerProgram?) -> some View {
        TPanel(title: "Sessions a week", icon: TrainingIcon.history, trailing: program?.perWeek.map { "\($0) planned" }) {
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(figures.recent) { week in
                    VStack(spacing: 3) {
                        ForEach((0..<max(week.done, 1)).reversed(), id: \.self) { _ in
                            Rectangle().fill(week.done > 0 ? TrainingTint.load : Palette.line.opacity(0.7))
                                .frame(height: week.done > 0 ? 10 : 2)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .accessibilityElement()
                    .accessibilityLabel("Week of \(week.id.formatted(.dateTime.month().day())): \(week.done)")
                }
            }
            .frame(minHeight: 50, alignment: .bottom)
            HStack {
                TLabel(figures.recent.first.map { $0.id.formatted(.dateTime.month(.abbreviated).day()) } ?? "", color: Palette.faint, size: 9)
                Spacer()
                TLabel("This week", color: Palette.faint, size: 9)
            }
            .accessibilityHidden(true)
        }
    }

    private var sessions: some View {
        let all = training.snapshot.finished
        return TPanel(title: "Last sessions", icon: TrainingIcon.session, trailing: "\(all.count) in all") {
            VStack(spacing: 0) {
                ForEach(Array(all.prefix(4).enumerated()), id: \.element.id) { index, session in
                    if index > 0 { TRule() }
                    SessionRow(model: training, session: session)
                }
            }
            TButton("All of it", tint: Palette.dim, wide: true, icon: TrainingIcon.history) { training.open(.history) }
        }
    }

    /// Whose files these are can be put right at any time.
    @ViewBuilder private var phones: some View {
        if !client.phones.isEmpty {
            TPanel(title: client.phones.count == 1 ? "Their phone" : "Their phones", icon: "iphone", tint: Palette.dim) {
                ForEach(client.phones, id: \.id) { phone in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(phone.id.code).font(TrainingStyle.mono(14)).foregroundStyle(Palette.text)
                            words("Since \(TrainerDates.near(phone.since, desk.now())). Files it signs go to \(client.title).")
                        }
                        Spacer(minLength: 0)
                        if moving != phone.id { TButton("Not theirs", tint: Palette.dim) { moving = phone.id } }
                    }
                    if moving == phone.id {
                        words("Everything that phone sent goes to somebody else. Nothing is lost, and you can move it back.", tint: TrainingTint.caution)
                        VStack(spacing: 0) {
                            TRow(title: "A new client", detail: "You can name them next", icon: "plus") { move(phone.id, to: nil) }
                            ForEach(desk.clients.filter { $0.id != client.id }) { other in
                                TRule()
                                TRow(title: other.title, icon: TrainingIcon.trainer, iconTint: TrainingTint.client) { move(phone.id, to: other.id) }
                            }
                        }
                        TButton("Leave it", tint: Palette.dim, wide: true) { moving = nil }
                    }
                }
            }
        }
    }

    private func move(_ phone: ClientID, to other: String?) {
        moving = nil
        if let new = desk.move(phone: phone, from: client.id, to: other) { desk.path = [.client(new.id)] }
    }

    @ViewBuilder private func more(_ program: TrainerProgram?) -> some View {
        if program != nil { TButton("Another program", tint: Palette.dim, wide: true, icon: "plus") { desk.open(.newProgram(client: client.id)) } }
        if deleting {
            TPanel(title: "Delete \(client.title)?", icon: TrainingIcon.caution, tint: TrainingTint.danger) {
                words("Their progress, the programs written for them and the name are deleted from this \(HostApp.device). This cannot be undone. What is on their own phone stays.")
                HStack(spacing: 8) {
                    TButton("Keep", tint: Palette.dim, wide: true) { deleting = false }
                    TButton("Delete", tint: TrainingTint.danger, prominent: true, wide: true, icon: TrainingIcon.danger) { desk.deleteClient(client.id) }
                }
            }
        } else {
            TButton("Delete client", tint: TrainingTint.danger, wide: true, icon: TrainingIcon.danger) { deleting = true }
        }
    }
}

// MARK: A file that came in

/// What came of opening a progress file. It always lands here: there is
/// no way from a client's file into the owner's own training.
struct ArrivalView: View {
    @ObservedObject var desk: TrainerModel
    @State private var name = ""

    var body: some View {
        VStack(spacing: 8) {
            TScreenHeader(title: "Progress file", onBack: desk.discardArrival)
            TScreen {
                ClientDataStrip()
                switch desk.arrival {
                case .refused(let failure):
                    TPanel(title: "Not opened", icon: TrainingIcon.caution, tint: TrainingTint.caution) { words(failure.message, tint: Palette.text) }
                    TButton("Close", wide: true, action: desk.discardArrival)
                case .asks(let question): asks(question)
                case .added(let added): done(added)
                case nil: EmptyView()
                }
                words("A progress file always opens here. It can't be added to your own training.")
            }
        }
    }

    // MARK: Added

    @ViewBuilder private func done(_ added: ClientArrival.Added) -> some View {
        let client = desk.client(added.clientID), code = added.opened.client.code
        TPanel(title: title(added, client), icon: TrainingIcon.done, trailing: code, tint: TrainingTint.done) {
            fact("Signed by", added.first ? "phone \(code), known from now on" : "the phone you know as \(code)")
            fact("Covers", covers(added.opened.report))
            switch added.standing {
            case .again: words("You opened this file before. Nothing changed.", tint: Palette.text)
            case .older: words("A later file of theirs is here already. Nothing changed.", tint: Palette.text)
            case .later:
                fact("New", count(added.difference.new, "session"))
                if added.difference.corrected > 0 { fact("Corrected", "\(count(added.difference.corrected, "session")) put right") }
                if added.difference.removed > 0 { fact("Removed", "\(count(added.difference.removed, "session")) they took out") }
            }
            fact("Program", programs(added.opened.report, added.clientID))
        }
        words("Opening the same file again changes nothing.")
        TButton("Open \(client?.title ?? "client")", prominent: true, wide: true, icon: TrainingIcon.trainer) { open(added.clientID) }
    }

    private func title(_ added: ClientArrival.Added, _ client: TrainerClient?) -> String {
        added.standing == .later ? "Added to \(client?.title ?? "your client")" : client?.title ?? "Your client"
    }

    private func open(_ id: String) {
        desk.arrival = nil
        desk.path = [.client(id)]
    }

    // MARK: Whose is it

    @ViewBuilder private func asks(_ question: ClientArrival.Question) -> some View {
        let report = question.opened.report, code = question.opened.client.code
        switch question.kind {
        case .first(let id):
            let client = desk.client(id)
            let sent = desk.current(of: id)?.lastSent?.sent
            TPanel(title: "First file from \(client?.title ?? "your client")", icon: TrainingIcon.trainer, trailing: code, tint: TrainingTint.client) {
                words("Matched by the one-time code in the program you sent\(sent.map { " \(on($0))" } ?? "").", tint: Palette.text)
                fact("Covers", covers(report))
                fact("Program", programs(report, id))
                TField(label: "Who is this? Only you see the name", placeholder: "First and last name", text: $name)
                    .onAppear { name = client?.name ?? "" }
                words("From now on this phone's signature is how the app knows them.")
                TButton("Save and open", prominent: true, wide: true, icon: TrainingIcon.done) {
                    if desk.assign(to: id, name: name) { open(id) }
                }
                TButton("It is someone else", tint: Palette.dim, wide: true) { asNew() }
            }
        case .otherPhone(let id, let common):
            let client = desk.client(id), who = client?.title ?? "your client"
            TPanel(title: "Whose file is this?", icon: TrainingIcon.caution, trailing: code, tint: TrainingTint.caution) {
                words("It answers the program you sent to \(who), but another phone made it. \(who) may have a new phone, or may have passed the program on.", tint: Palette.text)
                fact("Covers", covers(report))
                fact("\(who) so far", so(far: id))
                fact("Same sessions", common == 0 ? "none in common, so a different person is more likely"
                    : "\(count(common, "session")) in common, so the same person is more likely")
                TField(label: "Name, if it is someone new", placeholder: "First and last name", text: $name)
                TButton("Different person, add as new", wide: true, icon: "plus") { asNew() }
                TButton("\(who)'s new phone", wide: true, icon: "iphone") { if desk.assign(to: id) { arrived() } }
                TButton("Discard", tint: Palette.dim, wide: true, action: desk.discardArrival)
            }
            words("Nothing is saved until you choose. A wrong choice can be undone from the client's page.")
        case .unknown:
            TPanel(title: "Whose file is this?", icon: TrainingIcon.caution, trailing: code, tint: TrainingTint.caution) {
                words("It was made for you, but its code is of no client you have now.", tint: Palette.text)
                fact("Covers", covers(report))
                TField(label: "Name, if it is someone new", placeholder: "First and last name", text: $name)
                TButton("Add as a new client", wide: true, icon: "plus") { asNew() }
                if !desk.clients.isEmpty {
                    TLabel("Or it is from")
                    VStack(spacing: 0) {
                        ForEach(Array(desk.clients.enumerated()), id: \.element.id) { index, client in
                            if index > 0 { TRule() }
                            TRow(title: client.title, detail: so(far: client.id), icon: TrainingIcon.trainer, iconTint: TrainingTint.client) {
                                if desk.assign(to: client.id) { arrived() }
                            }
                        }
                    }
                }
                TButton("Discard", tint: Palette.dim, wide: true, action: desk.discardArrival)
            }
            words("Nothing is saved until you choose. A wrong choice can be undone from the client's page.")
        }
    }

    private func asNew() { if desk.assign(to: nil, name: name) { arrived() } }

    private func arrived() { if case .added(let added)? = desk.arrival { open(added.clientID) } }

    private func so(far id: String) -> String {
        let all = desk.training(of: id).snapshot.finished
        guard let first = all.last?.started, let last = all.first?.started else { return "no sessions" }
        let (from, to) = (TrainerDates.near(first, desk.now()), TrainerDates.near(last, desk.now()))
        return "\(count(all.count, "session")), \(from == to ? to : "\(from) to \(to)")"
    }

    private func on(_ date: Date) -> String {
        let day = TrainerDates.near(date, desk.now())
        return ["today", "yesterday"].contains(day) ? day : "on \(day)"
    }

    private func covers(_ report: ProgressReport) -> String {
        guard let first = report.sessions.first?.day, let last = report.sessions.last?.day else { return "no session" }
        return ProgressLinesView.day(first) + (first == last ? "" : " to \(ProgressLinesView.day(last))") + ", \(count(report.sessions.count, "session"))"
    }

    private func programs(_ report: ProgressReport, _ id: String) -> String {
        report.programmes.map { theirs in
            let known = desk.programs.first { $0.fileID == theirs.id && $0.clientID == id } ?? desk.programs.first { $0.fileID == theirs.id }
            return "\(known?.name ?? "one you no longer have"), version \(theirs.version)"
        }.joined(separator: "; ")
    }

    private func count(_ n: Int, _ what: String) -> String { "\(n) \(what)\(n == 1 ? "" : "s")" }

    private func fact(_ label: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            TLabel(label, size: 9)
            words(text, tint: Palette.text)
        }
        .accessibilityElement(children: .combine)
    }
}
