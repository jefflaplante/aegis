import AegisCore
import CryptoKit
import Foundation

/// The trainer's clients and programs, for Training's other two parts.
/// Each client has a training store and a `TrainingModel` of their own.
/// The owner's model is asked for two things only: the standard movements
/// with the unit weights are shown in, and the routines the owner picks to
/// copy, without their weights and notes.
@MainActor
public final class TrainerModel: ObservableObject {
    public enum Route: Hashable, Sendable {
        case client(String)
        case program(String)
        case newProgram(client: String?)
        case send(program: String)
        case arrival
    }

    public let store: TrainerStore
    public let isDemo: Bool
    let mine: TrainingModel
    let now: @Sendable () -> Date

    @Published public private(set) var clients: [TrainerClient] = []
    @Published public private(set) var programs: [TrainerProgram] = []
    @Published public private(set) var problem: String?
    @Published public var path: [Route] = []
    /// The progress file in hand.
    @Published public internal(set) var arrival: ClientArrival?
    /// Goes up when something in a client's own store changed.
    @Published var changes = 0

    var models: [String: TrainingModel] = [:]

    /// The server the clients are kept on beside this device, where the
    /// app has one (TrainerModel+Server).
    @Published public internal(set) var server = TrainerServerStatus()
    var link: TrainerServer?
    let gate = TrainerGate()
    var serverRun: Task<Bool, Never>?
    var serverSoon: Task<Void, Never>?
    /// The clients whose training was compared with the server's since
    /// the app started.
    var compared: Set<String> = []

    public init(store: TrainerStore, mine: TrainingModel, isDemo: Bool = false, now: @escaping @Sendable () -> Date = { Date() }) {
        (self.store, self.mine, self.isDemo, self.now) = (store, mine, isDemo, now)
        reload()
    }

    /// The trainer's side beside the owner's training. Nil: its store
    /// could not be opened, and the owner's `problem` says so. `sample`:
    /// with invented clients, as long as there are none. `first`: what is to
    /// be done with the folder before it is opened.
    public static func standard(
        mine: TrainingModel, person: RecordsPerson = .original, demo: Bool = false, sample: Bool = false, first: (URL) throws -> Void = { _ in }
    ) -> TrainerModel? {
        do {
            var root = try TrainerStore.defaultRoot(for: person)
            if demo {
                // The demo keeps nothing.
                root = FileManager.default.temporaryDirectory.appendingPathComponent("Trainer demo", isDirectory: true)
                try? FileManager.default.removeItem(at: root)
            } else {
                try first(root)
            }
            let desk = TrainerModel(store: try TrainerStore(root: root), mine: mine, isDemo: demo)
            if demo || sample { TrainerDemo.load(into: desk) }
            return desk
        } catch {
            mine.problem = "The clients could not be opened."
            return nil
        }
    }

    public var route: Route? { path.last }
    public func open(_ route: Route) {
        path.append(route)
        if case .client(let id) = route, gate.isOpen { training(of: id).requestSync() }
    }
    public func back() { if !path.isEmpty { path.removeLast() } }

    func reload() {
        do {
            let (people, written) = (try store.clients(), try store.programs())
            if people != clients { clients = people }
            if written != programs { programs = written }
        } catch {
            problem = "The clients could not be read."
        }
    }

    @discardableResult
    func attempt(_ what: String, _ work: () throws -> Void) -> Bool {
        defer { reload() }
        do {
            try work()
            if problem != nil { problem = nil }
            tellServerSoon()
            return true
        } catch {
            problem = "\(what) could not be saved."
            return false
        }
    }

    public func client(_ id: String?) -> TrainerClient? { id.flatMap { id in clients.first { $0.id == id } } }
    public func program(_ id: String) -> TrainerProgram? { programs.first { $0.id == id } }

    /// A client's programs, the one sent or written last at the end.
    public func programs(of clientID: String?) -> [TrainerProgram] { programs.filter { $0.clientID == clientID } }

    /// What the client is training by: the program sent last, else the
    /// one being written.
    public func current(of clientID: String) -> TrainerProgram? {
        let all = programs(of: clientID)
        return all.filter { $0.lastSent != nil }.max { ($0.lastSent?.sent ?? .distantPast) < ($1.lastSent?.sent ?? .distantPast) } ?? all.last
    }

    // MARK: A client's training

    /// A client's training, or with nil the library's. It is made from
    /// their files first when it does not say what they say.
    public func training(of clientID: String?) -> TrainingModel {
        let key = clientID ?? ""
        if let made = models[key] { return made }
        let model: TrainingModel
        do {
            let training = try store.training(clientID)
            let rev = try mine.store.catalogRev()
            if try training.catalogRev() != rev {
                // Not the first weights: those come from the owner's lifts.
                try training.saveCatalog(mine.snapshot.catalog, rev: rev, starts: [])
            }
            var settings = try training.settings()
            settings.units = mine.settings.units
            try training.save(settings)
            model = TrainingModel(store: training, now: now)
        } catch {
            problem = "\(client(clientID)?.title ?? "The library") could not be opened."
            return .nobody()
        }
        model.isClient = true
        model.logsSessions = mine.logsSessions
        models[key] = model
        attachServer(to: model, of: clientID)
        if let clientID, (try? store.isStale(clientID)) ?? false { rebuild(clientID) }
        return model
    }

    /// Not before the program is here that the files are about: the names
    /// of its exercises would be made up, and sent to the server.
    func rebuild(_ clientID: String) {
        guard (try? store.isWaiting(clientID)) != true else { return }
        let model = training(of: clientID)
        attempt("The progress") {
            let sessions = ClientHistory.sessions(try store.files(of: clientID))
            let made = ClientHistory.records(sessions, in: model.snapshot)
            try model.store.replaceHistory(exercises: made.exercises, sessions: made.sessions, sets: made.sets, now: now())
            try store.isFresh(clientID)
        }
        model.reload()
        changes += 1
    }

    // MARK: Clients

    /// A client who was sent nothing yet.
    @discardableResult
    public func addClient(name: String) -> TrainerClient? {
        let client = TrainerClient(name: Self.clean(name), added: now())
        return attempt("The client") { try store.save(client) } ? client : nil
    }

    public func rename(_ clientID: String, _ name: String) {
        guard var client = client(clientID) else { return }
        client.name = Self.clean(name)
        attempt("The name") { try store.save(client) }
    }

    /// Everything of a client, for good: the name, the files, the
    /// training and the programs written for them.
    public func deleteClient(_ clientID: String) {
        models[clientID]?.retire()
        models[clientID] = nil
        attempt("The change") { try store.delete(clientID: clientID) }
        path = []
    }

    static func clean(_ name: String) -> String {
        String(name.split(whereSeparator: \.isWhitespace).joined(separator: " ").prefix(80))
    }

    // MARK: Progress files

    /// Takes a progress file. One from a phone that is known is added at
    /// once; for any other the trainer is asked, and nothing is saved
    /// before they answer.
    public func receive(_ file: Result<Data, ProgressFile.Failure>) {
        path = [.arrival]
        do {
            let data = try file.get()
            arrival = try look(try open(data))
        } catch {
            arrival = .refused(error as? ProgressFile.Failure ?? .unreadable)
        }
    }

    /// With whichever of the trainer's keys it was sealed to.
    private func open(_ data: Data) throws -> ProgressFile.Opened {
        for key in try store.keys() {
            do { return try ProgressFile.open(data, with: key) } catch ProgressFile.Failure.notForYou { continue }
        }
        throw ProgressFile.Failure.notForYou
    }

    private func look(_ opened: ProgressFile.Opened) throws -> ClientArrival {
        let phone = opened.client
        if let client = clients.first(where: { $0.phones.contains { $0.id == phone } }) {
            return .added(try add(opened, to: client, first: false))
        }
        let question: ClientArrival.Question.Kind
        if let client = clients.first(where: { $0.slot == opened.report.slot }) {
            question = client.phones.isEmpty ? .first(client.id) : .otherPhone(client.id, common: try common(opened, client.id))
        } else {
            question = .unknown
        }
        return .asks(.init(kind: question, opened: opened))
    }

    /// How many of a file's sessions the client's other phones told of.
    func common(_ opened: ProgressFile.Opened, _ clientID: String) throws -> Int {
        let held = Set(ClientHistory.sessions(try store.files(of: clientID)).map(\.content))
        return ClientHistory.sessions([.init(phone: opened.client.id, report: opened.report)]).filter { held.contains($0.content) }.count
    }

    private func add(_ opened: ProgressFile.Opened, to client: TrainerClient, first: Bool) throws -> ClientArrival.Added {
        let file = ClientHistory.File(phone: opened.client.id, report: opened.report)
        let before = try store.files(of: client.id)
        let again = try store.has(file)
        let older = before.contains { $0.phone == file.phone && $0.report.isLater(than: file.report) }
        var client = client
        if !client.phones.contains(where: { $0.id == opened.client }) { client.phones.append(.init(id: opened.client, since: now())) }
        if !again { try store.keep([client], file: file, programs: try passedOn(opened.report, to: client.id), now: now()) }
        let after = try store.files(of: client.id)
        reload()
        if !again { rebuild(client.id) }
        return ClientArrival.Added(
            clientID: client.id, opened: opened, first: first,
            difference: ClientHistory.difference(ClientHistory.sessions(before), ClientHistory.sessions(after)),
            standing: again ? .again : older ? .older : .later)
    }

    /// The programs a file is about that were written for another client:
    /// this one got them passed on. They become theirs too, under the same
    /// name in files, so that the next version finds its way.
    private func passedOn(_ report: ProgressReport, to clientID: String) throws -> [TrainerProgram] {
        var out: [TrainerProgram] = []
        for theirs in report.programmes where !programs.contains(where: { $0.fileID == theirs.id && $0.clientID == clientID }) {
            guard let other = programs.first(where: { $0.fileID == theirs.id }) else { continue }
            let source = training(of: other.clientID)
            let shared = SharedProgramme(name: other.name, routineIDs: other.days, in: source.snapshot, notes: true, weights: true)
            // The same ids: their sessions name these routines.
            try training(of: clientID).store.add(.init(exercises: shared.exercises, routines: shared.routines, schedule: nil), now: now())
            training(of: clientID).reload()
            var copy = TrainerProgram(
                clientID: clientID, fileID: other.fileID, name: other.name, days: shared.routines.map(\.id),
                perWeek: other.perWeek, weeks: other.weeks)
            (copy.notes, copy.asksHeart, copy.versions) = (other.notes, other.asksHeart, other.versions)
            out.append(copy)
        }
        return out
    }

    /// The trainer's answer to whose a file is. Nil: someone new.
    @discardableResult
    public func assign(to clientID: String?, name: String? = nil) -> Bool {
        guard case .asks(let question)? = arrival else { return false }
        return attempt("The file") {
            var client = self.client(clientID) ?? TrainerClient(added: now())
            if let name, !Self.clean(name).isEmpty { client.name = Self.clean(name) }
            if self.client(clientID) == nil {
                // Its store has to be there for what was passed on.
                try store.save(client)
                reload()
            }
            arrival = .added(try add(question.opened, to: client, first: true))
        }
    }

    public func discardArrival() {
        arrival = nil
        path.removeAll { $0 == .arrival }
    }

    /// Takes a phone and all its files from a client: it was not theirs.
    /// It goes to another client, or with nil to a new one.
    @discardableResult
    public func move(phone: ClientID, from clientID: String, to otherID: String?, name: String = "") -> TrainerClient? {
        guard var old = client(clientID), let at = old.phones.firstIndex(where: { $0.id == phone }), clientID != otherID else { return nil }
        var new = client(otherID) ?? TrainerClient(name: Self.clean(name), added: now())
        let done = attempt("The change") {
            let reports = try store.files(of: clientID).filter { $0.phone == phone.id }
            if client(otherID) == nil {
                try store.save(new)
                reload()
            }
            var programs: [TrainerProgram] = []
            for file in reports {
                let more = try passedOn(file.report, to: new.id)
                programs += more.filter { one in !programs.contains { $0.fileID == one.fileID } }
            }
            new.phones.append(old.phones.remove(at: at))
            try store.keep([old, new], programs: programs, now: now())
        }
        guard done else { return nil }
        for id in [old.id, new.id] { rebuild(id) }
        return client(new.id)
    }

    // MARK: Programs

    /// A program with one empty day, or a copy of routines.
    @discardableResult
    public func addProgram(name: String, for clientID: String?, from source: ProgramSource = .empty) -> TrainerProgram? {
        let target = training(of: clientID)
        var program = TrainerProgram(clientID: clientID, name: Self.clean(name).isEmpty ? "Program" : Self.clean(name))
        let done = attempt("The program") {
            switch source {
            case .empty:
                let day = try target.store.save(Routine(name: "Day 1", rev: 0), by: .device, now: now())
                program.days = [day.id]
            case .mine(let ids):
                // The owner's routines without what is the owner's own.
                program.days = try copy(ids, from: mine, notes: false, weights: false, to: target)
            case .program(let id):
                guard let other = self.program(id) else { return }
                program.days = try copy(other.days, from: training(of: other.clientID), notes: true, weights: true, to: target)
                (program.perWeek, program.weeks, program.notes, program.asksHeart) = (other.perWeek, other.weeks, other.notes, other.asksHeart)
            }
            if program.perWeek == nil { program.perWeek = min(max(program.days.count, 1), 7) }
            try store.save(program)
        }
        target.reload()
        return done ? program : nil
    }

    public enum ProgramSource: Equatable, Sendable {
        case empty
        case mine([String])
        case program(String)
    }

    /// Copies routines into another store, each exercise to the one it is
    /// there, and answers their new ids.
    private func copy(_ ids: [String], from source: TrainingModel, notes: Bool, weights: Bool, to target: TrainingModel) throws -> [String] {
        let shared = SharedProgramme(name: "", routineIDs: ids, in: source.snapshot, notes: notes, weights: weights)
        var records = ProgrammeArrival(shared, in: target.snapshot)
            .records(shared, routineIDs: Set(shared.routines.map(\.id)), placement: .aside, in: target.snapshot)
        for (at, routine) in shared.routines.enumerated() { records.routines[at].name = routine.name }
        try target.store.add(records, now: now())
        target.reload()
        return records.routines.map(\.id)
    }

    public func addDays(_ source: ProgramSource, to programID: String) {
        guard var program = program(programID) else { return }
        let target = training(of: program.clientID)
        attempt("The program") {
            switch source {
            case .empty: program.days.append(try target.store.save(Routine(name: "Day \(program.days.count + 1)", rev: 0), by: .device, now: now()).id)
            case .mine(let ids): program.days += try copy(ids, from: mine, notes: false, weights: false, to: target)
            case .program(let id):
                guard let other = self.program(id) else { return }
                program.days += try copy(other.days, from: training(of: other.clientID), notes: true, weights: true, to: target)
            }
            try store.save(program)
        }
        target.reload()
    }

    public func save(_ program: TrainerProgram) { attempt("The program") { try store.save(program) } }

    /// The days stay in the store with what was done in them.
    public func deleteProgram(_ programID: String) {
        attempt("The change") { try store.delete(programID: programID) }
        path.removeAll { $0 == .program(programID) || $0 == .send(program: programID) }
    }

    func days(of program: TrainerProgram) -> [Routine] {
        let snapshot = training(of: program.clientID).snapshot
        return program.days.compactMap(snapshot.routine)
    }

    /// The program as a file would say it now. Nil: it has no exercise.
    func shared(_ program: TrainerProgram, version: Int, key: Data, slot: String) -> SharedProgramme? {
        let snapshot = training(of: program.clientID).snapshot
        let days = program.days.filter { !(snapshot.routine($0)?.items.isEmpty ?? true) }
        guard !days.isEmpty else { return nil }
        // A weight in it was put there for the client.
        var shared = SharedProgramme(name: program.name, routineIDs: days, in: snapshot, notes: program.notes, weights: true)
        shared.trainer = .init(
            programmeID: program.fileID, version: version, key: key, slot: slot, perWeek: program.perWeek, weeks: program.weeks,
            asksHeart: program.asksHeart)
        return shared
    }

    /// Whether the program says something else than the version made last.
    public func isChanged(_ program: TrainerProgram) -> Bool {
        guard let last = program.versions.last, let was = last.programme, let trainer = was.trainer,
              let now = shared(program, version: last.number, key: trainer.key, slot: trainer.slot)
        else { return true }
        return Self.said(now) != Self.said(was)
    }

    /// What a file says, for comparing: written and read once more, so
    /// that both went the same way.
    private static func said(_ programme: SharedProgramme) -> Data? {
        guard let data = try? programme.data(), let again = try? SharedProgramme(data: data) else { return nil }
        return try? again.data()
    }

    /// The version a file made now would have.
    public func nextVersion(_ program: TrainerProgram) -> Int {
        let last = program.versions.last?.number ?? 0
        return isChanged(program) ? last + 1 : max(last, 1)
    }

    /// What changed since the version the client was sent, day by day, in
    /// the words they will read.
    func changes(in program: TrainerProgram) -> [(name: String, lines: [String])] {
        guard let was = program.lastSent?.programme else { return [] }
        let snapshot = training(of: program.clientID).snapshot
        // Names of exercises as they are now, and of those that are gone.
        var with = TrainingSnapshot(exercises: snapshot.exercises)
        with.exercises += was.exercises.filter { snapshot.exercise($0.id) == nil }
        let days = days(of: program).filter { !$0.items.isEmpty }
        var out: [(String, [String])] = []
        for day in days {
            guard let old = was.routines.first(where: { $0.id == day.id }) else {
                out.append((day.name, ["New day."]))
                continue
            }
            var lines = old.name == day.name ? [] : ["Was called \(old.name)."]
            let now = program.notes ? day.items : day.items.map { item in
                var item = item
                item.note = nil
                return item
            }
            if now != old.items { lines += Programme.diff(from: old.items, to: now, in: with) }
            if !lines.isEmpty { out.append((day.name, lines)) }
        }
        for old in was.routines where !days.contains(where: { $0.id == old.id }) { out.append((old.name, ["Taken out."])) }
        return out
    }

    /// The public key for a client's files. Their app knows the trainer by
    /// it, so it stays the one of the first file they were sent.
    private func key(for clientID: String) throws -> Data? {
        let used = programs(of: clientID).flatMap(\.versions).sorted { $0.made < $1.made }.lazy.compactMap { $0.programme?.trainer?.key }.first
        let held = try store.keys().map(\.publicKey.x963Representation)
        if let used, held.contains(used) { return used }
        return try store.key(make: true, now: now())?.publicKey.x963Representation
    }

    /// Makes the file for a client. It holds the program, the client's
    /// code and the trainer's public key: no name.
    public func makeFile(_ programID: String) -> URL? {
        guard var program = program(programID), let client = client(program.clientID) else { return nil }
        let number = nextVersion(program)
        var url: URL?
        attempt("The program") {
            guard let key = try key(for: client.id),
                  let shared = shared(program, version: number, key: key, slot: client.slot) else { return }
            if program.versions.last?.number != number {
                program.versions.append(.init(number: number, made: now(), sent: nil, file: try shared.data()))
                try store.save(program)
            }
            url = try shared.write()
        }
        return url
    }

    /// The share sheet says it went.
    public func sent(_ programID: String) {
        guard var program = program(programID), !program.versions.isEmpty else { return }
        program.versions[program.versions.count - 1].sent = now()
        save(program)
    }

}

/// What came of opening a progress file.
public enum ClientArrival: Equatable, Sendable {
    case refused(ProgressFile.Failure)
    /// It is not known whose it is. Nothing of it is saved.
    case asks(Question)
    case added(Added)

    public struct Question: Equatable, Sendable {
        public enum Kind: Equatable, Sendable {
            /// The first answer to the code sent to this client.
            case first(String)
            /// It answers a client's code, and another phone made it.
            /// `common`: the sessions that phone told of too.
            case otherPhone(String, common: Int)
            /// Its code is not one that is known here.
            case unknown
        }

        public var kind: Kind
        var opened: ProgressFile.Opened
    }

    public struct Added: Equatable, Sendable {
        public enum Standing: Equatable, Sendable { case later, older, again }

        public var clientID: String
        var opened: ProgressFile.Opened
        /// The first of this phone.
        public var first: Bool
        var difference: ClientHistory.Difference
        public var standing: Standing
    }
}
