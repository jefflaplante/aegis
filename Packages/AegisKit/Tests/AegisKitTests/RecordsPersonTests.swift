import AegisCore
import AegisFitness
import AegisFood
import AegisTraining
import XCTest
@testable import AegisKit

/// Training, food and health records are of a person on a gateway, not of
/// the phone. `Fixtures/stores-0.34` are stores as version 0.34.0 wrote
/// them, with invented records: two waiting in Training's queue, one in
/// the food log's, and a position in Health.
@MainActor
final class RecordsPersonTests: XCTestCase {
    private let owner = PrincipalInfo(id: "owner", kind: "owner")
    private let alice = PrincipalInfo(id: "m_alice", kind: "member")
    private let bob = PrincipalInfo(id: "m_bob", kind: "member")
    private var root: URL!
    private var saved: [String: Any] = [:]

    override func setUp() async throws {
        saved = UserDefaults.standard.dictionaryRepresentation()
        UserDefaults.standard.removeObject(forKey: RecordsBook.key)
        UserDefaults.standard.removeObject(forKey: OwnerCarryOver.lastOwnerKey)
        root = FileManager.default.temporaryDirectory.appendingPathComponent("records-\(UUID().uuidString)")
        let fixture = try XCTUnwrap(Bundle.module.url(forResource: "Fixtures/stores-0.34", withExtension: nil))
        try FileManager.default.copyItem(at: fixture, to: root)
        StoreRoot.override = root
        // A food log left open by the test before is in a folder that is gone.
        FoodBridge.setPerson(nil)
        FoodBridge.setPerson(.original)
    }

    override func tearDown() async throws {
        FoodBridge.setPerson(.original)
        StoreRoot.override = nil
        try? FileManager.default.removeItem(at: root)
        for key in UserDefaults.standard.dictionaryRepresentation().keys where key.hasPrefix("aegis.") {
            UserDefaults.standard.set(saved[key], forKey: key)
        }
    }

    private func app(_ identity: String) -> AppModel {
        let model = AppModel(store: SettingsStore.shared, token: nil)
        model.identity = identity
        model.settings.endpoint.baseURL = "https://conduit.example.ts.net"
        return model
    }

    private func info(_ who: PrincipalInfo?, plugins: [String]? = nil) -> GatewayInfo {
        var info = GatewayInfo(assistantName: "Rex", principal: who, plugins: plugins)
        info.gatewayID = "g1"
        return info
    }

    private func signIn(_ model: AppModel, _ identity: String, _ who: PrincipalInfo, plugins: [String]? = nil) {
        model.identity = identity
        model.loadIdentityState()
        model.adoptAccess(info(who, plugins: plugins))
    }

    private func checkTheOwnersStores(_ line: UInt = #line) throws {
        let training = try TrainingStore(url: TrainingStore.defaultURL())
        XCTAssertEqual(try training.outbox().count, 2, line: line)
        XCTAssertNotNil(try training.activePlan(), line: line)
        let food = try FoodStore(url: FoodStore.defaultURL())
        XCTAssertEqual(try food.snapshot().waters.map(\.ml).sorted(), [250, 500], line: line)
        XCTAssertEqual(try food.outbox().count, 1, "what was sent is not sent again", line: line)
        XCTAssertEqual(try food.seq(), 7, line: line)
        let health = try HealthStateFile.standard().load()
        XCTAssertTrue(health.enabled, line: line)
        XCTAssertEqual(health.anchors, ["weight": Data([1, 2, 3])], "Health is not read again from the start", line: line)
        XCTAssertEqual(health.storeID, "store-a", line: line)
    }

    func testAnUpdateLeavesTheOwnersRecordsWhereTheyAre() throws {
        let applied = ["1 records", "2 active session", "3 sync", "4 trainers"]
        XCTAssertEqual(try TrainingStore(url: TrainingStore.defaultURL()).appliedMigrations(), applied)
        try checkTheOwnersStores()
        // Nothing moved, so the version before finds its own files again.
        let files = try XCTUnwrap(FileManager.default.subpathsOfDirectory(atPath: root.path))
        XCTAssertFalse(files.contains { $0.hasPrefix(RecordsPerson.folder) })
    }

    func testOwnerThenMemberThenOwner() throws {
        UserDefaults.standard.set("own", forKey: OwnerCarryOver.lastOwnerKey)
        let model = app("own")
        signIn(model, "own", owner)
        XCTAssertEqual(model.records, .original)
        XCTAssertTrue(model.trainingOffered && model.foodOffered && model.healthOffered)
        XCTAssertEqual(try FoodBridge.shared.model.store.snapshot().waters.count, 2)
        let ownersTraining = model.training()
        XCTAssertNotNil(ownersTraining.plan)

        // Another token: nothing until the gateway has said whose it is.
        model.identity = "ali"
        model.loadIdentityState()
        XCTAssertNil(model.records)
        XCTAssertFalse(model.trainingOffered || model.foodOffered || model.healthOffered)
        XCTAssertNil(model.training().plan)
        XCTAssertEqual(try FoodBridge.shared.model.store.snapshot().waters.count, 0)

        model.adoptAccess(info(alice, plugins: ["fuel", "reps", "vitals"]))
        let hers = try XCTUnwrap(model.records)
        XCTAssertFalse(hers.isOriginal)
        XCTAssertTrue(model.trainingOffered && model.foodOffered && model.healthOffered)
        XCTAssertFalse(model.training() === ownersTraining)
        XCTAssertNil(model.training().plan, "the owner's workout is not hers")
        XCTAssertEqual(try model.training().store.allSets().count, 0)
        XCTAssertEqual(try FoodBridge.shared.model.store.outbox().count, 0)
        try FoodBridge.shared.model.store.save([Water(day: "2026-01-06", at: "2026-01-06T10:00:00Z", ml: 111)], now: Date())
        XCTAssertFalse(try HealthStateFile.standard(for: hers).load().enabled, "off until switched on by its person")
        try checkTheOwnersStores()

        signIn(model, "own", owner)
        XCTAssertEqual(model.records, .original)
        XCTAssertEqual(try FoodBridge.shared.model.store.snapshot().waters.count, 2)
        XCTAssertNotNil(model.training().plan, "the workout waits where it was")
        try checkTheOwnersStores()

        // Bob sees neither; Alice, with a new token, hers again.
        signIn(model, "bob", bob, plugins: ["fuel"])
        XCTAssertEqual(try FoodBridge.shared.model.store.snapshot().waters.count, 0)
        XCTAssertFalse(model.trainingOffered || model.healthOffered)
        signIn(model, "ali2", alice, plugins: ["fuel"])
        XCTAssertEqual(model.records, hers)
        XCTAssertEqual(try FoodBridge.shared.model.store.snapshot().waters.map(\.ml), [111])
        // Signing out does not show the owner's.
        model.identity = IdentityScope.none
        model.loadIdentityState()
        XCTAssertEqual(model.records, hers)
    }

    /// An upload names its person and goes only with that person's token.
    func testUploadsGoOnlyAsTheirPerson() throws {
        var settings = AppSettings()
        settings.endpoint.baseURL = "https://conduit.example.ts.net"
        func identity(_ token: String) -> String {
            AppModel.identityDigest(endpoint: settings.endpoint.normalizedBase, token: token)
        }
        let model = app(identity("own"))
        signIn(model, identity("own"), owner)
        signIn(model, identity("ali"), alice, plugins: ["fuel"])
        let hers = try XCTUnwrap(model.records)
        func state(_ plugin: DataPlugin, _ person: RecordsPerson, _ token: String?) -> PersonalSync {
            PersonalUploads.state(plugin, of: person, settings: settings, token: token)
        }
        for plugin in DataPlugin.allCases {
            XCTAssertEqual(state(plugin, .original, "own"), .allowed)
            XCTAssertEqual(state(plugin, .original, "ali"), .notOffered)
            XCTAssertEqual(state(plugin, hers, "own"), .notOffered)
            XCTAssertEqual(state(plugin, hers, "ali"), plugin == .food ? .allowed : .notOffered)
            XCTAssertEqual(state(plugin, hers, "new"), .unknown, "a token nobody has been told about")
            XCTAssertEqual(state(plugin, .original, nil), .unknown)
            XCTAssertEqual(state(plugin, .nobody, "own"), .notOffered)
        }
        XCTAssertEqual(hers.principal, "m_alice")
        XCTAssertEqual(PersonalUploads.header, "X-Conduit-Principal")
    }

    /// A programme opened from Messages at a cold start waits until it is
    /// known whose Training it would be added to.
    func testAReceivedProgrammeWaitsForWhoIsSignedIn() throws {
        func file() throws -> URL {
            let exercise = Exercise(id: "x", name: "Back Squat")
            let routine = Routine(id: "r", name: "Lower", items: [RoutineItem(exerciseID: "x", sets: [SetTarget(reps: 5)])])
            return try SharedProgramme(
                name: "Lower", routineIDs: ["r"], in: TrainingSnapshot(exercises: [exercise], routines: [routine])
            ).write(in: root.appendingPathComponent("Shared"))
        }
        let model = app("ali")
        model.loadIdentityState()
        XCTAssertNil(model.records)
        XCTAssertFalse(model.openProgramme(URL(string: "aegis://widget/training")!))
        XCTAssertTrue(model.openProgramme(try file()))
        XCTAssertEqual(model.programmesShown, 0)

        model.adoptAccess(info(alice, plugins: ["reps"]))
        XCTAssertEqual(model.programmesShown, 1)
        XCTAssertEqual(model.training().route, .received)
        XCTAssertEqual(try model.training().received?.get().name, "Lower")
        XCTAssertTrue(model.training().snapshot.routines.isEmpty)

        // Someone without Training is told, and nothing is kept for later.
        signIn(model, "bob", bob, plugins: ["fuel"])
        XCTAssertTrue(model.openProgramme(try file()))
        XCTAssertEqual(model.programmesShown, 1)
        XCTAssertNil(model.waitingProgramme)
        XCTAssertNotNil(model.currentNotice)
    }
}
