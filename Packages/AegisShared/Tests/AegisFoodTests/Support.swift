import Foundation
import XCTest
@testable import AegisFood

/// Invented fixtures. Every food, meal and figure here is made up, and
/// fits a pescatarian diet.
enum Fixture {
    static let utc = TimeZone(identifier: "UTC")!
    static let la = TimeZone(identifier: "America/Los_Angeles")!

    /// 2 March 2026 is a Monday.
    static func at(_ day: Int, _ hour: Int = 12, _ minute: Int = 0, month: Int = 3, zone: TimeZone = utc) -> Date {
        FoodTime.calendar(zone).date(from: DateComponents(year: 2026, month: month, day: day, hour: hour, minute: minute))!
    }

    static func day(_ day: Int, month: Int = 3) -> String { String(format: "2026-%02d-%02d", month, day) }

    static func id(_ kind: Int, _ n: Int) -> String { String(format: "f0000000-0000-4000-8000-%02d%010d", kind, n) }

    static let lentils = Food(
        id: id(1, 1), name: "Acme lentils", brand: "Acme", serving: [Serving(label: "1 cup", grams: 200)],
        per100g: ["kcal": 120, "protein": 9, "carbs": 20, "fat": 0.5, "iron": 3])
    static let rice = Food(
        id: id(1, 2), name: "Acme brown rice", per100g: ["kcal": 130, "protein": 3, "carbs": 28, "fat": 1])
    static let salmon = Food(
        id: id(1, 3), name: "Acme salmon fillet", serving: [Serving(label: "1 fillet", grams: 150)],
        per100g: ["kcal": 200, "protein": 22, "carbs": 0, "fat": 12, "vitamin_d": 10], flags: ["fish"])
    static let oil = Food(id: id(1, 4), name: "Acme olive oil", per100g: ["kcal": 900, "protein": 0, "carbs": 0, "fat": 100])

    static let foods: [String: Food] = [lentils.id: lentils, rice.id: rice, salmon.id: salmon, oil.id: oil]

    /// 300 g lentils, 200 g rice and 10 g oil make two servings.
    static let bowl = Meal(
        id: id(2, 1), name: "Acme lentil bowl",
        items: [MealItem(foodID: lentils.id, grams: 300), MealItem(foodID: rice.id, grams: 200), MealItem(foodID: oil.id, grams: 10)],
        servings: 2)

    static let d3 = Supplement(
        id: id(3, 1), name: "Acme vitamin D3", doseLabel: "1 softgel", perDose: ["vitamin_d": 50], schedule: Schedule(slots: ["morning"]))
    static let omega = Supplement(
        id: id(3, 2), name: "Acme algae omega-3", doseLabel: "2 capsules", perDose: ["kcal": 10, "fat": 1],
        schedule: Schedule(slots: ["morning"]))
    static let creatine = Supplement(
        id: id(3, 3), name: "Acme creatine", doseLabel: "1 scoop", schedule: Schedule(slots: ["midday"], days: "training"))
    static let magnesium = Supplement(
        id: id(3, 4), name: "Acme magnesium", doseLabel: "1 capsule", perDose: ["magnesium": 200], schedule: Schedule(slots: ["bed"]))
    static let zinc = Supplement(
        id: id(3, 5), name: "Acme zinc", doseLabel: "1 tablet", perDose: ["zinc": 15], schedule: Schedule(slots: ["evening"], days: "rest"))

    /// A quick entry with its own figures.
    static func entry(
        _ id: String, day: Int, hour: Int = 12, minute: Int = 0, name: String = "Acme oat bar",
        nutrients: Nutrients = ["kcal": 210, "protein": 8, "carbs": 30, "fat": 6], month: Int = 3, zone: TimeZone = utc
    ) -> Entry {
        Entry(
            id: id, day: Fixture.day(day, month: month),
            at: FoodTime.stamp(at(day, hour, minute, month: month, zone: zone), zone: zone), kind: "quick", name: name, nutrients: nutrients)
    }

    /// A store in memory holding the four foods and the bowl, nothing queued.
    static func store(now: Date = at(2, 8)) throws -> FoodStore {
        let store = try FoodStore()
        for food in [lentils, rice, salmon, oil] { try store.save(food, now: now) }
        try store.save(bowl, now: now)
        try store.settle(sent: try store.outbox(), actions: [], seq: nil, at: now)
        return store
    }

    static func decode<T: Decodable>(_ json: String) throws -> T {
        try JSONDecoder().decode(T.self, from: Data(json.utf8))
    }

    static func object<T: Encodable>(_ value: T) throws -> [String: Any] {
        try XCTUnwrap(try JSONSerialization.jsonObject(with: try JSONEncoder().encode(value)) as? [String: Any])
    }

    static func object(_ json: String) throws -> [String: Any] {
        try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
    }
}

/// The same keys, and each figure the same to a hundredth.
func assertNutrients(_ have: Nutrients, _ want: Nutrients, _ message: String = "", file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertEqual(Set(have.keys), Set(want.keys), "keys \(message)", file: file, line: line)
    for (key, value) in want {
        XCTAssertEqual(have[key] ?? .nan, value, accuracy: 0.005, "\(key) \(message)", file: file, line: line)
    }
}

/// fuel, as far as the phone can tell: it keeps records by type and id
/// under a running seq, answers a sync in fuel's JSON shape, and keeps
/// every request it was sent.
final class FakeFuel: FoodGateway, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [String: [String: (seq: Int, object: [String: Any])]] = [:]
    private var counter = 0
    private var bodies: [[String: Any]] = []
    private var took: [[String: Any]] = []

    /// The id of this fuel's store. Nil: a fuel that does not name it.
    var storeID: String? = "fake-fuel"
    /// True: also refuses a meal without its foods and a dose without its
    /// supplement, and keeps its own copy of a food, supplement or entry
    /// that is newer than the one sent, as fuel does.
    var strict = false
    /// The record types this fuel takes.
    var known: Set<String> = ["food", "meal", "supplement", "entry", "dose", "day", "weight", "waist", "intake_ext", "water"]
    /// True: the gateway cannot be reached.
    var offline = false
    /// Runs while a request is in flight, before fuel answers.
    var during: (() throws -> Void)?
    var settings: [String: Any] = [
        "units": "us", "diet": "pescatarian", "agent_read": true, "agent_log": true, "unattended": false, "ext_off": [String](),
        "activity": 1.4, "training_days": "mon,wed,fri", "checkin_weekday": "mon", "protein_g_per_kg": 1.8,
        "std_drink_g": 14, "alcohol_room": "carbs_then_fat", "day_end": "04:00", "agent_read_drinks": true,
        "agent_mention_drinks": false,
    ]
    /// The day of the log it is on the server, and the room made for
    /// that day's alcohol, when the answer is to carry them.
    var day: String?
    var room: [String: Any]?
    var targets: [String: Any]?
    var phase: [String: Any]?
    var checkin: [String: Any]?
    var expenditure: [String: Any]?
    var hits: [[String: Any]] = []
    /// What a barcode finds, as fuel's hit. Nil: nothing.
    var product: Hit?

    var requests: [[String: Any]] { lock.withLock { bodies } }
    var seq: Int { lock.withLock { counter } }
    /// How many requests came. For `during`, which runs under the lock.
    var count: Int { bodies.count }
    var actions: [[String: Any]] { lock.withLock { took } }

    func record(_ type: String, _ id: String) -> [String: Any]? { lock.withLock { stored[type]?[id]?.object } }

    /// The records of one request.
    func records(in request: Int) -> [[String: Any]] { (requests[request]["records"] as? [[String: Any]]) ?? [] }

    func haveSeq(in request: Int) -> Int? { (requests[request]["have"] as? [String: Any])?["seq"] as? Int }

    func ids(_ type: String) -> Set<String> { lock.withLock { Set((stored[type] ?? [:]).keys) } }

    /// What the store holds now, and the store put back to that: a server
    /// restored from a backup.
    func backup() -> () -> Void {
        let (rows, seq) = lock.withLock { (stored, counter) }
        return { self.lock.withLock { (self.stored, self.counter) = (rows, seq) } }
    }

    /// Why a strict fuel refuses a record, nil when it does not.
    private func missing(_ type: String, _ record: [String: Any]) -> String? {
        if type == "meal" {
            for item in (record["items"] as? [[String: Any]]) ?? [] {
                guard let food = item["food_id"] as? String, stored["food"]?[food] == nil else { continue }
                return "ingredient food \(food) is not in the store: send the food too"
            }
        }
        if type == "dose", let id = record["supplement_id"] as? String, stored["supplement"]?[id] == nil {
            return "the dose's supplement is not in the store: send the supplement too"
        }
        return nil
    }

    /// Whether fuel's copy was changed after the one sent.
    private func isNewer(_ have: [String: Any]?, than record: [String: Any]) -> Bool {
        guard let mine = (have?["updated_at"] as? String).flatMap(FoodTime.date(stamp:)),
            let theirs = (record["updated_at"] as? String).flatMap(FoodTime.date(stamp:))
        else { return false }
        return mine > theirs
    }

    private static let mealKeys = ["name", "items", "servings", "note", "archived"]

    private func sameMeal(_ a: [String: Any]?, _ b: [String: Any]) -> Bool {
        guard let a else { return false }
        return Self.mealKeys.allSatisfy { (a[$0] as? NSObject) == (b[$0] as? NSObject) }
    }

    /// A change made somewhere else (another device, the assistant).
    func put(_ type: String, id: String, _ json: String) throws {
        var object = try Fixture.object(json)
        object["type"] = type
        lock.withLock {
            counter += 1
            stored[type, default: [:]][id] = (counter, object)
        }
    }

    func sync(_ body: Data) async throws -> Data { try answer(body) }

    func query(_ body: Data) async throws -> Data {
        if offline { throw FoodSyncError.offline }
        let request = (try JSONSerialization.jsonObject(with: body) as? [String: Any]) ?? [:]
        if request["op"] as? String == "barcode" {
            guard let product else { return Data(#"{"found":false}"#.utf8) }
            let hit = try JSONSerialization.jsonObject(with: JSONEncoder().encode(product))
            return try JSONSerialization.data(withJSONObject: ["found": true, "hit": hit])
        }
        return try JSONSerialization.data(withJSONObject: ["hits": hits])
    }

    private func answer(_ body: Data) throws -> Data {
        lock.lock()
        defer { lock.unlock() }
        if offline { throw FoodSyncError.offline }
        guard let request = try JSONSerialization.jsonObject(with: body) as? [String: Any] else {
            throw FoodSyncError.refused("not a JSON object")
        }
        bodies.append(request)
        try during?()
        let have = ((request["have"] as? [String: Any])?["seq"] as? Int) ?? 0
        var acked: [String] = []
        var refused: [[String: Any]] = []
        var sent: Set<String> = []
        // fuel stores what others point at first, whatever the order sent.
        let order = ["food": 0, "meal": 1, "supplement": 1]
        let records = ((request["records"] as? [[String: Any]]) ?? []).enumerated().sorted {
            (order[$0.element["type"] as? String ?? ""] ?? 2, $0.offset) < (order[$1.element["type"] as? String ?? ""] ?? 2, $1.offset)
        }
        for var record in records.map(\.element) {
            let type = record["type"] as? String ?? ""
            let id = (record["id"] as? String) ?? (record["day"] as? String) ?? ""
            guard known.contains(type) else {
                refused.append(["id": id, "reason": "unknown record type \"\(type)\""])
                continue
            }
            if type == "meal", sameMeal(stored["meal"]?[id]?.object, record) {
                acked.append(id)
                sent.insert("meal:" + id)
                continue
            }
            if strict, let reason = missing(type, record) {
                refused.append(["id": id, "reason": reason])
                continue
            }
            if strict, ["food", "supplement", "entry"].contains(type), isNewer(stored[type]?[id]?.object, than: record) {
                acked.append(id)
                sent.insert(type + ":" + id)
                continue
            }
            if type == "meal" {
                let rev = (stored["meal"]?[id]?.object["rev"] as? Int) ?? 0
                guard let base = record["base_rev"] as? Int, base == rev else {
                    refused.append(["id": id, "reason": "the meal changed elsewhere: it is at rev \(rev)"])
                    continue
                }
                record["rev"] = base + 1
                record["base_rev"] = nil
            }
            if type == "day" { record["id"] = nil }
            counter += 1
            stored[type, default: [:]][id] = (counter, record)
            acked.append(id)
            sent.insert(type + ":" + id)
        }
        var results: [[String: Any]] = []
        for action in (request["actions"] as? [[String: Any]]) ?? [] {
            took.append(action)
            if action["tool"] as? String == "checkin_decide" { checkin = nil }
            if action["tool"] as? String == "settings_set", let args = action["args"] as? [String: Any] {
                settings.merge(args) { _, new in new }
            }
            results.append(["id": action["id"] ?? "", "ok": true])
        }
        var pull: [(seq: Int, object: [String: Any])] = []
        for (type, byID) in stored {
            for (id, row) in byID where row.seq > have && !sent.contains(type + ":" + id) { pull.append(row) }
        }
        var out: [String: Any] = [
            "acked": acked, "refused": refused, "seq": counter,
            "pull": pull.sorted { $0.seq < $1.seq }.map(\.object), "settings": settings, "actions": results,
        ]
        if let storeID { out["store"] = storeID }
        if let targets { out["targets"] = targets }
        if let phase { out["phase"] = phase }
        if let checkin { out["checkin"] = checkin }
        if let expenditure { out["expenditure"] = expenditure }
        if let day { out["day"] = day }
        if let room { out["room"] = room }
        return try JSONSerialization.data(withJSONObject: out, options: [.sortedKeys])
    }
}
