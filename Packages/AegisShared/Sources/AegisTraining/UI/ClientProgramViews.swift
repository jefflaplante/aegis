import AegisCore
import AegisDesign
import SwiftUI

/// One program: its days, what the client will see changed, and sending.
struct ProgramPage: View {
    @ObservedObject var desk: TrainerModel
    let programID: String

    var body: some View {
        if let program = desk.program(programID) {
            let training = desk.training(of: program.clientID)
            ClientRoute(training: training) { ProgramEditor(desk: desk, training: training, program: program) }
        } else {
            words("This program is no longer here.")
        }
    }
}

private struct ProgramEditor: View {
    @ObservedObject var desk: TrainerModel
    @ObservedObject var training: TrainingModel
    let program: TrainerProgram

    @State private var name = ""
    @State private var copying = false
    @State private var chosen: Set<String> = []
    @State private var deleting = false

    var body: some View {
        let days = desk.days(of: program)
        let changes = desk.changes(in: program)
        let unsent = desk.nextVersion(program) != program.lastSent?.number
        let ready = days.contains { !$0.items.isEmpty }
        VStack(spacing: 8) {
            TScreenHeader(title: "Program", onBack: desk.back) {
                TButton("Send", prominent: unsent && ready, icon: TrainingIcon.share) { desk.open(.send(program: program.id)) }.disabled(!ready)
            }
            TScreen {
                ClientDataStrip()
                TPanel(title: for_, icon: TrainingIcon.programme, trailing: desk.standing(of: program), tint: TrainingTint.client) {
                    TField(label: "Name", placeholder: "Strength Base", text: $name)
                        .onAppear { name = program.name }
                        .onChange(of: name) { _, name in
                            let clean = TrainerModel.clean(name)
                            if !clean.isEmpty, clean != program.name { change { $0.name = clean } }
                        }
                    Steps(label: "Sessions a week", value: program.perWeek ?? 3, in: 1...7) { new in change { $0.perWeek = new } }
                    Steps(label: "Weeks", value: program.weeks ?? 0, in: 0...52, zero: "open") { new in change { $0.weeks = new == 0 ? nil : new } }
                }
                TColumns {
                    ForEach(Array(days.enumerated()), id: \.element.id) { index, day in panel(day, index, days.count) }
                    add
                } trailing: {
                    if program.lastSent != nil { changed(changes) }
                    if let clientID = program.clientID, desk.clients.count > 1 || program.lastSent != nil {
                        words("Changes reach \(desk.client(clientID)?.title ?? "the client") when you send the new version. What they lifted stays with these lifts.")
                    }
                    delete
                }
            }
        }
    }

    private var for_: String { desk.client(program.clientID).map { "For \($0.title)" } ?? "For nobody yet" }

    private func change(_ edit: (inout TrainerProgram) -> Void) {
        guard var now = desk.program(program.id) else { return }
        edit(&now)
        if now != program { desk.save(now) }
    }

    private func panel(_ day: Routine, _ index: Int, _ count: Int) -> some View {
        TPanel(title: day.name, icon: TrainingIcon.session, trailing: "\(index + 1) of \(count)") {
            if day.items.isEmpty { words("Nothing in it yet. An empty day is not sent.") }
            ForEach(Array(day.items.enumerated()), id: \.offset) { _, item in
                HStack(spacing: 8) {
                    Text(verbatim: training.snapshot.exerciseName(item.exerciseID)).font(TrainingStyle.body(13)).foregroundStyle(Palette.text)
                        .lineLimit(TextSize.lines)
                    Spacer(minLength: 8)
                    Text(item.summary).font(TrainingStyle.mono(12)).foregroundStyle(TrainingTint.load.opacity(0.9)).lineLimit(TextSize.lines)
                }
                .accessibilityElement(children: .combine)
            }
            HStack(spacing: 8) {
                TButton("Edit", wide: true, icon: "pencil") { training.open(.routineEditor(routineID: day.id)) }
                if index > 0 {
                    TIconButton(symbol: "arrow.up", label: "Move \(day.name) up", tint: Palette.dim) { change { $0.days.swapAt(index, index - 1) } }
                }
                TIconButton(symbol: TrainingIcon.danger, label: "Take \(day.name) out", tint: TrainingTint.danger) {
                    change { $0.days.removeAll { $0 == day.id } }
                }
            }
        }
    }

    @ViewBuilder private var add: some View {
        if copying {
            TPanel(title: "Copy from mine", icon: "doc.on.doc") {
                MineChoice(model: desk.mine, chosen: $chosen)
                HStack(spacing: 8) {
                    TButton("Cancel", tint: Palette.dim, wide: true) { copying = false }
                    TButton("Copy", prominent: true, wide: true, icon: TrainingIcon.done) {
                        desk.addDays(.mine(MineChoice.ordered(chosen, desk.mine)), to: program.id)
                        copying = false
                    }
                    .disabled(chosen.isEmpty)
                }
            }
        } else {
            HStack(spacing: 8) {
                TButton("Add a day", wide: true, icon: "plus") { desk.addDays(.empty, to: program.id) }
                TButton("Copy from mine", tint: Palette.dim, wide: true, icon: "doc.on.doc") {
                    chosen = []
                    copying = true
                }
            }
        }
    }

    private func changed(_ changes: [(name: String, lines: [String])]) -> some View {
        TPanel(
            title: "Changed since version \(program.lastSent?.number ?? 1)", icon: TrainingIcon.revision, trailing: "what they will see",
            tint: TrainingTint.client
        ) {
            if changes.isEmpty { words("Nothing in the days.") }
            ForEach(Array(changes.enumerated()), id: \.offset) { _, day in
                TLabel(day.name)
                ForEach(Array(day.lines.enumerated()), id: \.offset) { _, line in words(line, tint: Palette.text) }
            }
        }
    }

    @ViewBuilder private var delete: some View {
        if deleting {
            TPanel(title: "Delete this program?", icon: TrainingIcon.caution, tint: TrainingTint.danger) {
                words(program.clientID == nil ? "Copies you made for clients stay." : "What was done in it stays with the client, and so does the program on their phone. You can no longer send a new version of it.")
                HStack(spacing: 8) {
                    TButton("Keep", tint: Palette.dim, wide: true) { deleting = false }
                    TButton("Delete", tint: TrainingTint.danger, prominent: true, wide: true, icon: TrainingIcon.danger) { desk.deleteProgram(program.id) }
                }
            }
        } else {
            TButton("Delete program", tint: TrainingTint.danger, wide: true, icon: TrainingIcon.danger) { deleting = true }
        }
    }
}

/// A figure with less and more beside it.
private struct Steps: View {
    let label: String
    let value: Int
    let range: ClosedRange<Int>
    var zero: String?
    let set: (Int) -> Void

    init(label: String, value: Int, in range: ClosedRange<Int>, zero: String? = nil, set: @escaping (Int) -> Void) {
        (self.label, self.value, self.range, self.zero, self.set) = (label, value, range, zero, set)
    }

    var body: some View {
        HStack(spacing: 8) {
            Text(label).font(TrainingStyle.body(13)).foregroundStyle(Palette.text)
            Spacer(minLength: 0)
            TIconButton(symbol: "minus", label: "Less", size: 32) { set(value - 1) }.disabled(value <= range.lowerBound)
            Text(value == 0 ? zero ?? "0" : "\(value)").font(TrainingStyle.mono(15)).foregroundStyle(Palette.text)
                .frame(minWidth: TrainingStyle.scaled(40))
            TIconButton(symbol: "plus", label: "More", size: 32) { set(value + 1) }.disabled(value >= range.upperBound)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }
}

/// The owner's routines to copy from. Their weights and notes stay.
private struct MineChoice: View {
    @ObservedObject var model: TrainingModel
    @Binding var chosen: Set<String>

    static func offered(_ model: TrainingModel) -> [Routine] {
        let rotation = Programme.rotation(in: model.snapshot)
        let rest = model.snapshot.routines.filter { one in !one.archived && !rotation.contains { $0.id == one.id } }.sorted { $0.name < $1.name }
        return (rotation + rest).filter { !$0.items.isEmpty }
    }

    static func ordered(_ chosen: Set<String>, _ model: TrainingModel) -> [String] { offered(model).map(\.id).filter(chosen.contains) }

    var body: some View {
        let routines = Self.offered(model)
        if routines.isEmpty { words("You have no routines of your own to copy.") }
        VStack(spacing: 0) {
            ForEach(Array(routines.enumerated()), id: \.element.id) { index, routine in
                if index > 0 { TRule() }
                Tick(title: routine.name, detail: "\(routine.items.count) \(routine.items.count == 1 ? "exercise" : "exercises")", isOn: chosen.contains(routine.id)) {
                    chosen.formSymmetricDifference([routine.id])
                }
            }
        }
        words("The exercises, sets, reps and rest are copied. Your weights and notes are not, and later changes on either side stay there.")
    }
}

private struct Tick: View {
    let title: String
    var detail: String?
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        TRow(
            title: title, detail: detail, tint: isOn ? Palette.text : Palette.dim, icon: isOn ? TrainingIcon.done : "circle",
            iconTint: isOn ? TrainingTint.load : Palette.faint, chevron: false, action: action)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

struct NewProgramView: View {
    @ObservedObject var desk: TrainerModel
    let clientID: String?

    private enum Start: Hashable { case empty, mine, program }
    @State private var name = ""
    @State private var start = Start.empty
    @State private var chosen: Set<String> = []
    @State private var other: String?

    var body: some View {
        VStack(spacing: 8) {
            TScreenHeader(title: "New program", onBack: desk.back)
            TScreen {
                ClientDataStrip()
                TPanel(title: desk.client(clientID).map { "For \($0.title)" } ?? "For nobody yet", icon: TrainingIcon.programme, tint: TrainingTint.client) {
                    TField(label: "Name", placeholder: "Strength Base", text: $name)
                    TLabel("Start from")
                    TSegments(
                        options: [(Start.empty, "Empty"), (.mine, "Mine")] + (desk.programs.isEmpty ? [] : [(.program, "A program")]), selection: $start)
                    switch start {
                    case .empty: words("One empty day to begin with.")
                    case .mine: MineChoice(model: desk.mine, chosen: $chosen)
                    case .program:
                        VStack(spacing: 0) {
                            ForEach(Array(desk.programs.enumerated()), id: \.element.id) { index, program in
                                if index > 0 { TRule() }
                                Tick(title: program.name, detail: desk.client(program.clientID)?.title ?? "For nobody yet", isOn: other == program.id) { other = program.id }
                            }
                        }
                        words("A copy: the two are changed and sent apart from each other.")
                    }
                }
                TButton("Create", prominent: true, wide: true, icon: TrainingIcon.done) {
                    guard let source, let made = desk.addProgram(name: title, for: clientID, from: source) else { return }
                    desk.back()
                    desk.open(.program(made.id))
                }
                .disabled(source == nil)
            }
        }
    }

    private var title: String {
        name.isEmpty ? start == .program ? other.flatMap(desk.program)?.name ?? "" : "" : name
    }

    private var source: TrainerModel.ProgramSource? {
        switch start {
        case .empty: return .empty
        case .mine: return chosen.isEmpty ? nil : .mine(MineChoice.ordered(chosen, desk.mine))
        case .program: return other.map { .program($0) }
        }
    }
}

/// Who it goes to and what goes with it, then the share sheet.
struct SendProgramView: View {
    @ObservedObject var desk: TrainerModel
    let programID: String

    /// Nil: whom the program is for. Else another client's id, or "" for
    /// a new one.
    @State private var other: String?
    @State private var name = ""
    @State private var file: URL?
    @State private var sending: String?
    @State private var failed = false

    var body: some View {
        if let program = desk.program(programID) {
            VStack(spacing: 8) {
                TScreenHeader(title: "Send \(program.name)", onBack: desk.back)
                TScreen {
                    ClientDataStrip()
                    TPanel(title: "For", icon: TrainingIcon.trainer, tint: TrainingTint.client) {
                        VStack(spacing: 0) {
                            if let client = desk.client(program.clientID) {
                                Tick(title: client.title, detail: has(client, program), isOn: other == nil) { other = nil }
                            } else {
                                ForEach(desk.clients) { client in
                                    Tick(title: client.title, detail: "\(client.code). Gets a copy of it.", isOn: other == client.id) { other = client.id }
                                    TRule()
                                }
                            }
                            Tick(title: "A new client", detail: "Gets a copy, with a code of their own. You give the name.", isOn: other == "") { other = "" }
                        }
                        if other == "" { TField(label: "Name, kept on your side", placeholder: "First and last name", text: $name) }
                    }
                    TPanel(title: "What goes with it", icon: TrainingIcon.share) {
                        TSwitch(title: "Include my notes", isOn: Binding(get: { program.notes }, set: { on in change { $0.notes = on } }))
                        words("Notes you wrote in the program. Off, so that nothing personal slips out.")
                        TRule()
                        TSwitch(title: "Ask for heart rate", isOn: Binding(get: { program.asksHeart }, set: { on in change { $0.asksHeart = on } }))
                        words("The client still decides.")
                    }
                    TFigure(symbol: "lock", text: "No names in the file", tint: TrainingTint.client)
                    words("It holds the program, its code and your public key. Your name, the client's name and your own weights aren't in it. Messages and Mail show who sent it.")
                    if failed { words("The file could not be made. Free some space and try again.", tint: TrainingTint.caution) }
                    TButton("Send", prominent: true, big: true, icon: TrainingIcon.share) { send(program) }
                        .disabled(program.clientID == nil && other == nil)
                        .accessibilityHint("Opens the share sheet, with Messages and Mail in it")
                    #if os(macOS)
                    if let file { ShareLink(item: file) { Text("Share \(file.lastPathComponent)") } }
                    #endif
                }
            }
            #if os(iOS)
            .sheet(isPresented: Binding(get: { file != nil }, set: { if !$0 { file = nil } })) {
                if let file {
                    ActivitySheet(url: file) { went in
                        self.file = nil
                        guard let sending else { return }
                        if went { desk.sent(sending) }
                        if went || sending != programID, let client = desk.program(sending)?.clientID { desk.path = [.client(client)] }
                    }
                    .presentationDetents([.medium, .large])
                }
            }
            #endif
        }
    }

    private func has(_ client: TrainerClient, _ program: TrainerProgram) -> String {
        guard let last = program.lastSent?.number else { return "\(client.code). The first version." }
        let next = desk.nextVersion(program)
        return next == last ? "\(client.code), has version \(last). This is the same one." : "\(client.code), has version \(last). This updates it in place."
    }

    private func change(_ edit: (inout TrainerProgram) -> Void) {
        guard var now = desk.program(programID) else { return }
        edit(&now)
        desk.save(now)
    }

    private func send(_ program: TrainerProgram) {
        var target: TrainerProgram? = program
        if let other {
            guard let client = other.isEmpty ? desk.addClient(name: name) : desk.client(other) else { return failed = true }
            target = desk.addProgram(name: program.name, for: client.id, from: .program(program.id))
        }
        guard let target, let made = desk.makeFile(target.id) else { return failed = true }
        (failed, sending, file) = (false, target.id, made)
        #if os(macOS)
        desk.sent(target.id)
        #endif
    }
}
