import AegisCore
import Foundation

/// The coach as a whole: whether it is on, the key, the model, what it may
/// read, and the kept conversations. Off until the owner has read what is
/// sent and given a key of their own; while it is off nothing here reaches
/// Anthropic, and the app is complete without it.
@MainActor
final class Coach: ObservableObject {
    enum Model: String, CaseIterable, Sendable {
        case opus = "claude-opus-5-6"
        case sonnet = "claude-sonnet-5-6"

        var title: String {
            switch self {
            case .opus: "Claude Opus 5.6"
            case .sonnet: "Claude Sonnet 5.6"
            }
        }
    }

    /// How much of a health category the coach may read (vitals' levels).
    enum Level: String, CaseIterable, Sendable {
        case off, summary, detail
    }

    /// vitals' categories, in the order they are listed.
    static let categories: [(id: String, title: String, summary: String)] =
        HealthCategory.allCases.map { ($0.rawValue, $0.title, $0.summary) }
            + [("labs", "Labs", "Results you have added and confirmed")]

    @Published private(set) var isOn = false
    /// Agreed that photos go to Anthropic too.
    @Published private(set) var photosAgreed = false
    @Published var model: Model { didSet { defaults.set(model.rawValue, forKey: Self.modelKey) } }
    @Published private(set) var levels: [String: Level] = [:]
    @Published private(set) var drinks = true
    @Published var problem: String?

    /// Agreed to on the screen that says what is sent. A new wording of what
    /// is sent has a new number and asks again. 2 added photos: who agreed
    /// to 1 keeps the coach, and is asked before the first photo.
    static let consentVersion = 2
    static let consentKey = "aegis.coach.consent"
    static let modelKey = "aegis.coach.model"

    let engine: any CoachEngine
    let folder: URL
    /// The sample's and the owner's: turning the coach off empties both.
    private let folders: [URL]
    private let keys: any CoachKeyStore
    private let plugins: any LocalPlugins
    private let defaults: UserDefaults
    /// Brings the plugins up to date with what was just logged.
    var prepare: () async -> Void = {}
    /// The coach changed these views of a plugin.
    var onChanged: (String, [String]) async -> Void = { _, _ in }
    var onSwitched: (Bool) -> Void = { _ in }
    /// Where a trainer's conversations about clients are: turning the coach
    /// off empties them too.
    var clientFolders: () -> [URL] = { [] }

    init(engine: any CoachEngine, keys: any CoachKeyStore, plugins: any LocalPlugins, folder: URL, also others: [URL] = [], defaults: UserDefaults = .standard) {
        self.engine = engine
        self.keys = keys
        self.plugins = plugins
        self.folder = folder
        folders = [folder] + others
        self.defaults = defaults
        model = defaults.string(forKey: Self.modelKey).flatMap(Model.init) ?? .opus
        if consented {
            isOn = keys.read() != nil
            photosAgreed = defaults.integer(forKey: Self.consentKey) >= 2
        } else {
            // The Keychain outlives the app: one that was deleted and
            // installed again starts without the coach.
            keys.write(nil)
        }
    }

    private var consented: Bool { (1...Self.consentVersion).contains(defaults.integer(forKey: Self.consentKey)) }

    func agreeToPhotos() {
        guard isOn else { return }
        defaults.set(Self.consentVersion, forKey: Self.consentKey)
        photosAgreed = true
    }

    /// In the simulator a test can stand in for Anthropic, on this Mac.
    static var base: String {
        #if targetEnvironment(simulator)
        ProcessInfo.processInfo.environment["AEGIS_COACH_URL"] ?? ""
        #else
        ""
        #endif
    }

    // MARK: On and off

    /// The owner agreed, and gave a key.
    func turnOn(key: String) -> Bool {
        guard set(key: key) else { return false }
        defaults.set(Self.consentVersion, forKey: Self.consentKey)
        defaults.set(UUID().uuidString, forKey: Self.turnKey)
        isOn = true
        photosAgreed = true
        onSwitched(true)
        return true
    }

    /// Another key in place of the one kept.
    @discardableResult
    func set(key: String) -> Bool {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, keys.write(key) else {
            problem = "The key could not be kept in the Keychain."
            return false
        }
        problem = nil
        return true
    }

    /// Nil when Anthropic takes the key, else why not. `key` nil tests the
    /// one that is kept.
    func test(key: String? = nil) async -> String? {
        guard let key = key ?? keys.read() else { return "There is no key." }
        let answer = CoachAnswer.read(await engine.testKey(key, model: model.rawValue, base: Self.base))
        return answer.ok ? nil : answer.error ?? "No answer."
    }

    /// Deletes the key and every conversation, and closes what was opened
    /// to the coach. The caller has closed the open conversation.
    func turnOff() async {
        let gone = keys.write(nil)
        defaults.removeObject(forKey: Self.consentKey)
        isOn = false
        photosAgreed = false
        onSwitched(false)
        let folders = folders + clientFolders()
        for folder in folders { try? FileManager.default.removeItem(at: folder) }
        let left = folders.contains { FileManager.default.fileExists(atPath: $0.path) }
        problem = nil
        let closed = await closeCategories()
        if !gone || left || !closed { problem = "Not everything could be deleted. Turn the coach on and off again." }
    }

    // MARK: What it may read

    /// Which turning on of the coach a store's levels belong to.
    static let turnKey = "aegis.coach.turn"
    private var settledKey: String { "aegis.coach.settled." + folder.lastPathComponent }

    /// Every category is closed each time the coach is turned on, also in
    /// a store that was not open then (the sample's, or a restored one).
    private func settleAccess() async -> Bool {
        guard let turn = defaults.string(forKey: Self.turnKey) else { return false }
        if defaults.string(forKey: settledKey) == turn { return true }
        guard await closeCategories() else { return false }
        defaults.set(turn, forKey: settledKey)
        return true
    }

    /// The store was restored from a file: what it says was opened counts
    /// no more.
    func storeWasReplaced() { defaults.removeObject(forKey: settledKey) }

    private func closeCategories() async -> Bool {
        var closed = true
        for category in Self.categories where await !setLevel(category.id, .off) { closed = false }
        return closed
    }

    func loadAccess() async {
        guard await settleAccess() else { return }
        if let levels = await call("vitals", "status", [:])?.data?.objectValue?["levels"]?.objectValue {
            self.levels = levels.compactMapValues { $0.stringValue.flatMap(Level.init) }
        }
        if let on = await call("fuel", "status", [:])?.data?.objectValue?["settings"]?.objectValue?["agent_read_drinks"] {
            drinks = on == .bool(true)
        }
    }

    @discardableResult
    func setLevel(_ category: String, _ level: Level) async -> Bool {
        guard await call("vitals", "access_set", ["category": .string(category), "level": .string(level.rawValue)]) != nil
        else { return false }
        levels[category] = level
        return true
    }

    func setDrinks(_ on: Bool) async {
        if await call("fuel", "access_set", ["agent_read_drinks": .bool(on)]) != nil { drinks = on }
    }

    private func call(_ plugin: String, _ tool: String, _ args: [String: JSONValue]) async -> CallAnswer? {
        do {
            let context = try JSONEncoder().encode(JSONValue.object(["origin": .string("tap"), "principal": .string("owner")]))
            let raw = try await plugins.call(plugin, tool, context: context, args: try JSONEncoder().encode(JSONValue.object(args)))
            let answer = try JSONDecoder().decode(CallAnswer.self, from: raw)
            if answer.ok { return answer }
            problem = answer.error
        } catch {
            problem = "That could not be changed."
        }
        return nil
    }

    // MARK: Conversations

    /// The owner's own, or those about a client.
    func loadTalks(about client: CoachClient? = nil) async -> [CoachTalk] {
        CoachAnswer.read(await engine.list((client?.talks ?? folder).path)).talks ?? []
    }

    func delete(_ talk: String, about client: CoachClient? = nil) async {
        let answer = CoachAnswer.read(await engine.delete((client?.talks ?? folder).path, id: talk))
        if !answer.ok { problem = "The conversation could not be deleted." }
    }

    /// Opens a kept conversation, or begins one when `id` is empty. One
    /// about a client is opened on that client's folder and nothing else:
    /// it has no way to the plugins the owner's conversations read.
    func open(_ id: String, about client: CoachClient? = nil) async -> CoachAnswer {
        guard isOn, let key = keys.read() else { return CoachAnswer(ok: false, error: "There is no key. Add one in Settings, Coach.") }
        if let client {
            guard client.name != nil else { return CoachAnswer(ok: false, error: "This client is no longer here.") }
            do {
                try FileManager.default.createDirectory(at: client.talks, withIntermediateDirectories: true)
                return CoachAnswer.read(await engine.open(try JSONEncoder().encode([
                    "dir": client.talks.path, "client": client.folder.path, "id": id, "model": model.rawValue, "key": key, "base_url": Self.base,
                ])))
            } catch {
                return CoachAnswer(ok: false, error: "The conversation could not be opened.")
            }
        }
        guard await settleAccess() else { return CoachAnswer(ok: false, error: "The health categories could not be closed to the coach, so it was not started.") }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            GlanceStore.leaveOutOfBackups(folder)
            return CoachAnswer.read(await engine.open(try JSONEncoder().encode([
                "dir": folder.path, "id": id, "model": model.rawValue, "key": key, "base_url": Self.base,
            ])))
        } catch {
            return CoachAnswer(ok: false, error: "The conversation could not be opened.")
        }
    }
}

/// One open conversation: what the library says, folded into what is shown.
@MainActor
final class CoachChat: ObservableObject {
    @Published private(set) var items: [CoachItem] = []
    /// idle, thinking, waiting (for a card), or stuck (Try again goes on).
    @Published private(set) var state = "opening"
    @Published private(set) var used = CoachUse()
    @Published private(set) var modelName = ""
    /// The open conversation's id.
    private(set) var talk = ""
    @Published var problem: String?

    /// The kept ones, once they were asked for.
    @Published private(set) var talks: [CoachTalk] = []

    private let coach: Coach
    /// Who it is about, when it is a trainer's. It never changes: another
    /// client's is another chat.
    let client: CoachClient?
    private var handle: Int64?
    private var listening: Task<Void, Never>?

    init(coach: Coach, client: CoachClient? = nil) { (self.coach, self.client) = (coach, client) }

    func loadTalks() async { talks = await coach.loadTalks(about: client) }

    var busy: Bool { state == "thinking" || state == "waiting" || state == "opening" }

    /// Opens a conversation (a new one for ""), and asks `question` in it.
    func open(_ id: String = "", ask question: String? = nil) async {
        await close()
        state = "opening"
        items = []
        used = CoachUse()
        problem = nil
        let answer = await coach.open(id, about: client)
        guard answer.ok, let handle = answer.handle else {
            problem = answer.error ?? "The conversation could not be opened."
            state = "closed"
            return
        }
        // Closed while it was opened.
        if Task.isCancelled {
            await coach.engine.close(handle)
            return
        }
        self.handle = handle
        talk = answer.id ?? ""
        items = answer.items ?? []
        used = answer.used ?? CoachUse()
        modelName = answer.model.flatMap(Coach.Model.init)?.title ?? ""
        state = answer.state ?? "idle"
        listening = Task { [weak self, engine = coach.engine] in
            while !Task.isCancelled {
                let raw = await engine.next(handle, wait: 1)
                guard let event = try? JSONDecoder().decode(CoachEvent.self, from: raw), event.type != "closed" else { return }
                guard !Task.isCancelled, let self else { return }
                await self.take(event)
            }
        }
        if let question { await send(question) }
    }

    /// Deletes a kept conversation. If it is the open one, a new one takes
    /// its place: its work must end before its file goes.
    func delete(_ id: String) async {
        let open = id == talk
        if open { await close() }
        await coach.delete(id, about: client)
        await loadTalks()
        if open { await self.open() }
    }

    /// False when it was not sent.
    @discardableResult
    func send(_ text: String, photo: Data? = nil) async -> Bool {
        guard let handle, !busy, photo == nil || coach.photosAgreed else { return false }
        state = "thinking"
        problem = nil
        if let client {
            guard photo == nil, let training = client.training() else { return stays("Their training could not be read.") }
            let told = CoachAnswer.read(await coach.engine.tell(handle, client: training))
            guard told.ok else { return stays(told.error) }
        } else {
            await coach.prepare()
        }
        let answer = CoachAnswer.read(await coach.engine.send(handle, text: text, photo: photo, now: Self.now()))
        return answer.ok || stays(answer.error)
    }

    /// It was not sent.
    private func stays(_ why: String?) -> Bool {
        problem = why
        state = "idle"
        return false
    }

    /// The photo that was sent with a message.
    func photo(_ item: CoachItem) -> Data? {
        item.photo.flatMap { try? Data(contentsOf: coach.folder.appendingPathComponent(($0 as NSString).lastPathComponent)) }
    }

    /// Goes on with a turn that broke off.
    func tryAgain() async { await send("") }

    func decide(_ item: CoachItem, accept: Bool) async {
        await said { await $0.decide($1, item: item.id, accept: accept) }
    }

    func undo(_ item: CoachItem) async {
        await said { await $0.undo($1, item: item.id) }
    }

    func stop() async {
        await said { await $0.stop($1) }
    }

    private func said(_ work: (any CoachEngine, Int64) async -> Data) async {
        guard let handle else { return }
        let answer = CoachAnswer.read(await work(coach.engine, handle))
        problem = answer.ok ? nil : answer.error
    }

    func close() async {
        listening?.cancel()
        listening = nil
        guard let handle else { return }
        self.handle = nil
        await coach.engine.close(handle)
    }

    func take(_ event: CoachEvent) async {
        switch event.type {
        case "item":
            guard let item = event.item else { return }
            if let at = items.firstIndex(where: { $0.id == item.id }) { items[at] = item } else { items.append(item) }
        case "text":
            guard let at = items.firstIndex(where: { $0.id == event.id }) else { return }
            items[at].text += event.text ?? ""
        case "gone":
            items.removeAll { $0.id == event.id }
        case "state":
            state = event.state ?? "idle"
        case "used":
            used = event.used ?? used
        case "changed":
            if let client {
                if let program = event.program, !client.take(program) { problem = "The change could not be saved in the program." }
            } else if let plugin = event.plugin { await coach.onChanged(plugin, event.changed ?? []) }
        default:
            break
        }
    }

    /// The date and time as the coach is told them.
    static func now(_ date: Date = Date(), zone: TimeZone = .current) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = zone
        format.dateFormat = "EEEE d MMMM yyyy, HH:mm"
        return "\(format.string(from: date)), \(zone.identifier)"
    }
}
