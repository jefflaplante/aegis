import Foundation

/// The way to fuel on the owner's gateway. AegisFood knows nothing of
/// the network: the app hands it something that carries these two calls.
public protocol FoodGateway: Sendable {
    /// POST the body to fuel's sync tool (the plugin ingest path); the
    /// answer is the tool's data.
    func sync(_ body: Data) async throws -> Data
    /// POST the body to fuel's query tool (the plugin query path).
    func query(_ body: Data) async throws -> Data
}

public enum FoodSyncError: Error, Equatable, Sendable {
    /// No gateway is configured, or it cannot be reached.
    case offline
    /// The gateway or fuel refused, in its own words.
    case refused(String)
}

/// What one sync did.
public struct FoodSyncOutcome: Equatable, Sendable {
    public var sent = 0
    public var pulled = 0
    /// Records or decisions fuel did not take, each with its reason.
    public var refused: [String] = []
    /// Records kept queued because this fuel does not know their kind yet.
    public var held = 0
}

/// Sends what is waiting and takes what changed elsewhere.
public struct FoodSync: Sendable {
    public let store: FoodStore
    public let gateway: FoodGateway
    public var device: String
    public var zone: TimeZone

    /// Records in one request. fuel takes 5000; the phone's queue is
    /// rarely more than a day's worth.
    static let batch = 500

    public init(store: FoodStore, gateway: FoodGateway, device: String = "iPhone", zone: TimeZone = .current) {
        self.store = store
        self.gateway = gateway
        self.device = device
        self.zone = zone
    }

    /// The request for what is waiting now. Foods go before the meals
    /// and entries that use them only by fuel's own ordering; the phone
    /// sends them as queued.
    func request(outbox: [OutboxEntry], actions: [FoodAction], seq: Int) throws -> Data {
        var records: [[String: Any]] = []
        for entry in outbox {
            guard let json = try store.json(entry.type, id: entry.recordID),
                var object = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]
            else { continue }
            object["type"] = entry.type.rawValue
            if entry.type == .meal { object["base_rev"] = entry.baseRev ?? 0 }
            if entry.type == .day { object["id"] = entry.recordID }
            if entry.type == .supplement { for key in Supplement.readOnlyKeys { object[key] = nil } }
            records.append(object)
        }
        var body: [String: Any] = [
            "device": device, "tz": zone.identifier, "have": ["seq": seq], "records": records,
        ]
        if !actions.isEmpty {
            body["actions"] = actions.map { action -> [String: Any] in
                let args = (try? JSONSerialization.jsonObject(with: Data(action.args.utf8))) ?? [String: Any]()
                return ["id": action.id, "tool": action.tool, "args": args]
            }
        }
        return try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
    }

    struct Answer: Decodable {
        struct Refused: Decodable {
            var id: String
            var reason: String
        }
        struct ActionResult: Decodable {
            var id: String
            var ok: Bool
            var error: String?
        }
        /// Which store answered. Nil from a fuel that does not say.
        var store: String?
        var acked: [String]?
        var refused: [Refused]?
        var seq: Int
        var more: Bool?
        var settings: FoodSettings?
        var targets: Target?
        var phase: Phase?
        var checkin: Checkin?
        var expenditure: ExpenditureNow?
        var actions: [ActionResult]?
        /// The day of the log it is now on the server.
        var day: String?
        struct Room: Decodable {
            var alcohol_kcal: Double
            var carbs_g: Double
            var fat_g: Double
            var from_carbs_g: Double
            var from_fat_g: Double
        }
        /// Today's carbohydrate and fat targets as shown: only on a day
        /// with alcohol, and not when making room is off.
        var room: Room?

        var dayRoom: DayRoom? {
            guard let room, let day else { return nil }
            return DayRoom(
                day: day, alcoholKcal: room.alcohol_kcal, carbsG: room.carbs_g, fatG: room.fat_g, fromCarbsG: room.from_carbs_g,
                fromFatG: room.from_fat_g)
        }
    }

    /// One full sync: everything waiting goes up, everything changed
    /// elsewhere comes down. Safe to run again after a failure: fuel
    /// takes a record it already has as no change. When another server
    /// answers than the last time, everything the phone holds goes up to it
    /// and everything it has comes down, in this same run.
    @discardableResult
    public func run(now: Date = Date()) async throws -> FoodSyncOutcome {
        var outcome = FoodSyncOutcome()
        var first = true
        var changed = false
        loop: while true {
            let refill = try store.refill()
            let waiting = refill == .pull ? [] : Array(try store.outbox().prefix(Self.batch))
            let actions = first ? try store.actions() : []
            let seq = try store.seq()
            let data = try await gateway.sync(try request(outbox: waiting, actions: actions, seq: seq))
            let answer: Answer
            do {
                answer = try JSONDecoder().decode(Answer.self, from: data)
            } catch {
                throw FoodSyncError.refused("The answer from fuel could not be read.")
            }
            if let id = answer.store, !id.isEmpty {
                let known = try store.text(FoodStore.serverKey)
                if known == nil {
                    try store.setText(FoodStore.serverKey, id)
                } else if known != id || answer.seq < seq {
                    // Another store, or this one from an older backup. Once
                    // in a run: a server that keeps changing is left, with
                    // everything still queued, until the next.
                    if changed { break loop }
                    changed = true
                    // What it refused may only want a record it is yet to
                    // be sent, so that is not told. The decisions did run.
                    outcome.refused += Self.failed(answer.actions)
                    try store.changeServer(to: id, restored: known == id, actions: actions.map(\.id), now: now)
                    first = false
                    continue
                }
            }
            // The pull, as raw records.
            var pulled: [(type: RecordType, id: String, day: String, json: String)] = []
            if let root = try JSONSerialization.jsonObject(with: data) as? [String: Any], let list = root["pull"] as? [[String: Any]] {
                for object in list {
                    guard let name = object["type"] as? String, let type = RecordType(rawValue: name) else { continue }
                    let day = object["day"] as? String ?? ""
                    guard let id = (object["id"] as? String) ?? (type == .day ? day : nil) else { continue }
                    let json = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
                    pulled.append((type, id, [.entry, .dose, .water, .day].contains(type) ? day : "", String(decoding: json, as: UTF8.self)))
                }
            }
            try store.apply(pulled: pulled, sent: waiting)
            if refill == .pull { try store.rebase(meals: pulled) }
            // A fuel from before a kind of record refuses it as unknown.
            // Such records stay queued, to go once fuel is updated; the
            // owner has nothing to fix.
            let held = Self.held(answer.refused ?? [], waiting: waiting)
            let refused = (answer.refused ?? []).filter { !held.contains($0.id) }
            outcome.refused += refused.map { "\($0.id): \($0.reason)" }
            outcome.refused += Self.failed(answer.actions)
            // They go with every request, so the last one counts them.
            outcome.held = held.count
            // A refused record may differ from fuel's copy: ask for
            // everything again next time, so fuel's copy comes back. The
            // same while a changed server is sent everything: an answer
            // leaves out what was just sent, even where fuel kept its own.
            try store.settle(
                sent: waiting.filter { !held.contains($0.recordID) }, actions: actions.map(\.id),
                seq: refused.isEmpty && refill != .push ? answer.seq : 0, at: now)
            try store.setState(
                settings: answer.settings, target: answer.targets, phase: answer.phase, checkin: answer.checkin,
                expenditure: answer.expenditure, room: answer.dayRoom)
            outcome.sent += waiting.count
            outcome.pulled += pulled.count
            first = false
            let left = try store.outbox().count
            let toSend = left > held.count && waiting.count == Self.batch && held.count < waiting.count
            switch refill {
            case .pull: if !(answer.more ?? false) { try store.setRefill(.push) }
            case .push: if !toSend { try store.setRefill(nil) }
            case nil: if !toSend, !(answer.more ?? false) { break loop }
            }
        }
        try store.prune(today: FoodTime.day(now, zone: zone))
        return outcome
    }

    /// Why each decision that did not work out failed.
    private static func failed(_ actions: [Answer.ActionResult]?) -> [String] {
        (actions ?? []).filter { !$0.ok }.map { $0.error ?? "A change was not taken." }
    }

    /// The ids of the records sent that fuel refused only for not
    /// knowing their kind: water, which a fuel older than it does not.
    static func held(_ refused: [Answer.Refused], waiting: [OutboxEntry]) -> Set<String> {
        let newer: Set<RecordType> = [.water]
        let ids = Set(waiting.filter { newer.contains($0.type) }.map(\.recordID))
        return Set(refused.filter { ids.contains($0.id) && $0.reason.hasPrefix("unknown record type") }.map(\.id))
    }

    // MARK: Lookups

    struct Hits: Decodable {
        var hits: [Hit]
    }

    struct Found: Decodable {
        var found: Bool
        var hit: Hit?
    }

    /// fuel's search: the owner's meals and foods, then reference foods.
    public func search(_ q: String, limit: Int = 25) async throws -> [Hit] {
        let body = try JSONSerialization.data(withJSONObject: ["op": "search", "q": q, "limit": limit])
        return try JSONDecoder().decode(Hits.self, from: try await gateway.query(body)).hits
    }

    /// A product by its barcode, or nil when fuel does not find it.
    public func barcode(_ code: String) async throws -> Hit? {
        let body = try JSONSerialization.data(withJSONObject: ["op": "barcode", "code": code])
        return try JSONDecoder().decode(Found.self, from: try await gateway.query(body)).hit
    }

    /// The kinds a drink food can be built as, as fuel lists them. The
    /// answer is kept, so the form has it with no gateway.
    public func bottleKinds() async throws -> [BottleKind] {
        let body = try JSONSerialization.data(withJSONObject: ["op": "drink_kinds"])
        let data = try await gateway.query(body)
        let kinds = try JSONDecoder().decode(BottleKind.List.self, from: data).kinds
        guard !kinds.isEmpty else { return BottleKind.bundled }
        try store.setText(BottleKind.cacheKey, String(data: try JSONEncoder().encode(BottleKind.List(kinds: kinds)), encoding: .utf8))
        return kinds
    }
}

/// Local search of the phone's own meals and foods: what the log sheet
/// shows before, and without, the gateway.
public enum LocalSearch {
    public static func hits(_ q: String, in snapshot: FoodSnapshot, limit: Int = 25) -> [Hit] {
        let words = q.lowercased().split(separator: " ").map(String.init)
        guard !words.isEmpty else { return [] }
        func matches(_ name: String, _ brand: String? = nil) -> Bool {
            let text = (name + " " + (brand ?? "")).lowercased()
            return words.allSatisfy { text.contains($0) }
        }
        var uses: [String: Int] = [:]
        for entry in snapshot.entries where !entry.isDeleted {
            if let id = entry.mealID ?? entry.foodID { uses[id, default: 0] += 1 }
        }
        let meals = snapshot.meals.filter { matches($0.name) }.sorted { (uses[$0.id] ?? 0, $1.name) > (uses[$1.id] ?? 0, $0.name) }
            .map { meal in
                Hit(
                    kind: "meal", id: meal.id, name: meal.name, food: nil, meal: meal,
                    nutrients: Plate.nutrients(of: meal, foods: snapshot.foods), grams: nil, servings: 1, uses: uses[meal.id],
                    conflicts: nil)
            }
        let foods = snapshot.foods.values.filter { !($0.archived ?? false) && matches($0.name, $0.brand) }
            .sorted { (uses[$0.id] ?? 0, $1.name) > (uses[$1.id] ?? 0, $0.name) }
            .map { food in
                let grams = food.serving.first?.grams ?? 100
                return Hit(
                    kind: "food", id: food.id, name: food.name, food: food, meal: nil, nutrients: food.nutrients(grams: grams),
                    grams: grams, servings: nil, uses: uses[food.id], conflicts: snapshot.settings.conflicts(food.flags))
            }
        return Array((meals + foods).prefix(limit))
    }

    /// Local hits first, then the gateway's that are not already there.
    public static func merge(local: [Hit], remote: [Hit]) -> [Hit] {
        let have = Set(local.map(\.id))
        return local + remote.filter { !have.contains($0.id) }
    }

    /// The ones of an earlier, shorter search that also answer `q`: every
    /// word of it starts a word of the name or brand. They stand in until
    /// the answer to `q` itself comes.
    static func narrowed(_ hits: [Hit], to q: String) -> [Hit] {
        func words(_ text: String) -> [Substring] { text.lowercased().split { !$0.isLetter && !$0.isNumber } }
        let asked = words(q)
        return hits.filter { hit in
            let have = words(hit.name + " " + (hit.food?.brand ?? ""))
            return asked.allSatisfy { a in have.contains { $0.hasPrefix(a) } }
        }
    }
}
