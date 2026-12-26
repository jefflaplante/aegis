import AegisFood
import AegisCore
@testable import AegisHealth
import XCTest
@testable import AegisFitness
#if canImport(AegisPlugins)
import AegisPlugins
#endif

/// A plugin that answers from a table and remembers what it was asked.
final class FakePlugins: LocalPlugins, @unchecked Sendable {
    var views: [String: String] = [:]
    var answers: [String: String] = [:]
    private(set) var calls: [(plugin: String, tool: String, context: [String: Any], args: [String: Any])] = []
    private(set) var drawn: [(view: String, request: [String: Any])] = []
    private let lock = NSLock()

    func call(_ plugin: String, _ tool: String, context: Data, args: Data) async throws -> Data {
        let ctx = (try JSONSerialization.jsonObject(with: context)) as? [String: Any] ?? [:]
        let a = (try JSONSerialization.jsonObject(with: args)) as? [String: Any] ?? [:]
        lock.withLock { calls.append((plugin, tool, ctx, a)) }
        return Data((answers[tool] ?? #"{"ok":true}"#).utf8)
    }

    func view(_ plugin: String, _ view: String, request: Data) async throws -> Data {
        let r = (try JSONSerialization.jsonObject(with: request)) as? [String: Any] ?? [:]
        lock.withLock { drawn.append((view, r)) }
        return Data((views[view] ?? #"{"ok":false,"error":"no such view"}"#).utf8)
    }
}

@MainActor
final class LocalSurfaceTests: XCTestCase {
    private let tileScene = """
    {"ok":true,"title":"Today","detail":"5,000 steps","span":2,"root":{"type":"vstack","children":[
      {"type":"action","action_id":"more","label":"More","plugin":{"tool":"range_set","args":{"days":"{{input.text}}"}}},
      {"type":"action","action_id":"open","label":"Open","sheet":{"view":"marker","args":{"marker":"all"}}},
      {"type":"list","id":"rows","items":[{"id":"r1","title":"One","ref":"7","sheet":{"view":"marker","args":{"marker":"d"}}}],
       "actions":[{"id":"done","label":"Done","plugin":{"tool":"labs_confirm","args":{"id":"{{item.ref}}","row":"{{item.id}}"}}}],
       "compose":{"placeholder":"Add","plugin":{"tool":"note_add","args":{"text":"{{input.text}}"}}}}]}}
    """

    private func surface(_ fake: FakePlugins) -> LocalSurface {
        fake.views["today"] = tileScene
        fake.views["labs"] = #"{"ok":true,"title":"Labs","root":{"type":"text","value":"none"}}"#
        fake.views["marker"] = #"{"ok":true,"title":"Lab results","root":{"type":"text","value":"sheet"}}"#
        return LocalSurface(plugins: fake, tiles: [.init(plugin: "vitals", view: "today"), .init(plugin: "vitals", view: "labs")])
    }

    func testStartDrawsEveryTileWithTheGatewaysRequest() async throws {
        let fake = FakePlugins()
        let s = surface(fake)
        await s.start()
        XCTAssertEqual(s.tiles.map(\.id), ["plugin.vitals.today", "plugin.vitals.labs"])
        XCTAssertEqual(s.tiles[0].title, "Today")
        XCTAssertEqual(s.tiles[0].detail, "5,000 steps")
        XCTAssertEqual(s.tiles[0].span, 2)
        XCTAssertEqual(s.tiles[0].root?.type, "vstack")
        let request = try XCTUnwrap(fake.drawn.first?.request)
        XCTAssertEqual(request["view"] as? String, "today")
        XCTAssertEqual(request["supports"] as? [String], ["surface.sheet.v1", "surface.rich.v1", "surface.bars.v1"])
    }

    func testAViewThatFailsShowsWhy() async {
        let fake = FakePlugins()
        let s = LocalSurface(plugins: fake, tiles: [.init(plugin: "vitals", view: "gone")])
        await s.start()
        XCTAssertNil(s.tiles[0].root)
        XCTAssertEqual(s.tiles[0].error, "vitals: no such view")
    }

    func testAButtonCallsItsToolAsATapAndRedrawsWhatChanged() async throws {
        let fake = FakePlugins()
        fake.answers["range_set"] = #"{"ok":true,"changed":["labs"]}"#
        let s = surface(fake)
        await s.start()
        let before = fake.drawn.count
        await s.press(tileID: "plugin.vitals.today", actionID: "more", input: "30")
        let call = try XCTUnwrap(fake.calls.last)
        XCTAssertEqual(call.tool, "range_set")
        XCTAssertEqual(call.context["origin"] as? String, "tap")
        XCTAssertEqual(call.context["principal"] as? String, "owner")
        XCTAssertEqual(call.args["days"] as? String, "30")
        // The changed view and the tile the tap came from.
        XCTAssertEqual(Set(fake.drawn[before...].map(\.view)), ["labs", "today"])
        XCTAssertTrue(s.busy.isEmpty)
    }

    func testARowActionFillsTheRowsTemplates() async throws {
        let fake = FakePlugins()
        let s = surface(fake)
        s.undoWindow = 0
        await s.start()
        await s.runRow(tileID: "plugin.vitals.today", listID: "rows", itemID: "r1", actionID: "done")
        let call = try XCTUnwrap(fake.calls.last)
        XCTAssertEqual(call.tool, "labs_confirm")
        XCTAssertEqual(call.args["id"] as? String, "7")
        XCTAssertEqual(call.args["row"] as? String, "r1")
        await s.compose(tileID: "plugin.vitals.today", listID: "rows", text: "{{item.id}} stays text")
        XCTAssertEqual(fake.calls.last?.args["text"] as? String, "{{item.id}} stays text")
    }

    func testARowActionWaitsOutItsUndoWindowAndCanBeTakenBack() async throws {
        let fake = FakePlugins()
        let s = surface(fake)
        s.undoWindow = 0.3
        await s.start()
        await s.runRow(tileID: "plugin.vitals.today", listID: "rows", itemID: "r1", actionID: "done")
        XCTAssertTrue(fake.calls.isEmpty, "nothing is called inside the window")
        XCTAssertEqual(s.rows.states(widgetID: "plugin.vitals.today", nodeID: "rows", gateway: [:])["r1"]?.pending, "done")
        let sent = try XCTUnwrap(s.rows.undoable(widgetID: "plugin.vitals.today", nodeID: "rows", now: Date()))
        s.undo(opID: sent.opID)
        XCTAssertNil(s.rows.undoable(widgetID: "plugin.vitals.today", nodeID: "rows", now: Date()))
        XCTAssertNil(s.rows.states(widgetID: "plugin.vitals.today", nodeID: "rows", gateway: [:])["r1"]?.pending)
        try await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertTrue(fake.calls.isEmpty, "undone: never called")

        await s.runRow(tileID: "plugin.vitals.today", listID: "rows", itemID: "r1", actionID: "done")
        try await Task.sleep(nanoseconds: 600_000_000)
        XCTAssertEqual(fake.calls.last?.tool, "labs_confirm", "called once the window is over")
        XCTAssertNil(s.rows.undoable(widgetID: "plugin.vitals.today", nodeID: "rows", now: Date()))
    }

    func testAnActionsChosenOptionIsLaidOverItsArgs() async throws {
        let fake = FakePlugins()
        fake.views["today"] = """
        {"ok":true,"title":"Today","root":{"type":"list","id":"rows","items":[{"id":"r1","title":"One","ref":"7"}],
         "actions":[{"id":"later","label":"Later","undo":false,"plugin":{"tool":"schedule","args":{"id":"{{item.ref}}","when":"soon"}},
           "options":[{"label":"Next week","args":{"when":"week"}},{"label":"Someday","args":{}}]}]}}
        """
        let s = LocalSurface(plugins: fake, tiles: [.init(plugin: "vitals", view: "today")])
        await s.start()
        await s.runRow(tileID: "plugin.vitals.today", listID: "rows", itemID: "r1", actionID: "later", option: 0)
        XCTAssertEqual(fake.calls.last?.args["when"] as? String, "week")
        XCTAssertEqual(fake.calls.last?.args["id"] as? String, "7")
        await s.runRow(tileID: "plugin.vitals.today", listID: "rows", itemID: "r1", actionID: "later", option: 1)
        XCTAssertEqual(fake.calls.last?.args["when"] as? String, "soon")
        let before = fake.calls.count
        await s.runRow(tileID: "plugin.vitals.today", listID: "rows", itemID: "r1", actionID: "later")
        XCTAssertEqual(fake.calls.count, before, "an action with options needs one")
        XCTAssertNotNil(s.notice)
    }

    func testARefusedRowActionSaysThePluginsWordsOnItsList() async throws {
        let fake = FakePlugins()
        fake.answers["labs_confirm"] = #"{"ok":false,"error":"already confirmed"}"#
        let s = surface(fake)
        s.undoWindow = 0
        await s.start()
        await s.runRow(tileID: "plugin.vitals.today", listID: "rows", itemID: "r1", actionID: "done")
        XCTAssertEqual(s.rows.notice?.text, "already confirmed")
        XCTAssertNil(s.notice)
        XCTAssertNil(s.rows.states(widgetID: "plugin.vitals.today", nodeID: "rows", gateway: [:])["r1"]?.pending)
    }

    func testSheetsOpenWithTheirArgumentsAndRedrawWhenChanged() async throws {
        let fake = FakePlugins()
        let s = surface(fake)
        await s.start()
        await s.press(tileID: "plugin.vitals.today", actionID: "open")
        XCTAssertEqual(s.sheet?.view, "marker")
        XCTAssertEqual(s.sheet?.title, "Lab results")
        XCTAssertEqual((fake.drawn.last?.request["args"] as? [String: String])?["marker"], "all")
        await s.openRow(tileID: "plugin.vitals.today", listID: "rows", itemID: "r1")
        XCTAssertEqual(s.sheet?.args?["marker"], .string("d"))
        let before = fake.drawn.count
        await s.changed("vitals", views: ["marker"])
        XCTAssertEqual(fake.drawn[before...].map(\.view), ["marker"])
        s.closeSheet()
        XCTAssertNil(s.sheet)
    }

    func testAFailedCallLeavesANotice() async {
        let fake = FakePlugins()
        fake.answers["range_set"] = #"{"ok":false,"error":"days must be 7, 30 or 90"}"#
        let s = surface(fake)
        await s.start()
        await s.press(tileID: "plugin.vitals.today", actionID: "more", input: "5")
        XCTAssertEqual(s.notice, "days must be 7, 30 or 90")
    }

    func testLabsGoToLabsAddAndNamedOnesToIngest() async throws {
        let fake = FakePlugins()
        let s = surface(fake)
        var entry = LabEntry(day: Date(timeIntervalSince1970: 1_798_000_000), lines: [LabLine(), LabLine()])
        entry.lines[0].choose(try XCTUnwrap(LabTest.all.first))
        entry.lines[0].value = "31"
        entry.lines[1].name = "Something rare"
        entry.lines[1].value = "4"
        let saved = await s.addLabs(entry, calendar: Calendar(identifier: .gregorian))
        XCTAssertEqual(saved, .init(saved: 2, problem: nil))
        let add = try XCTUnwrap(fake.calls.first { $0.tool == "labs_add" })
        XCTAssertEqual(add.args["marker"] as? String, LabTest.all.first?.id)
        XCTAssertEqual(add.args["value"] as? String, "31")
        XCTAssertEqual(add.context["origin"] as? String, "tap")
        let ingest = try XCTUnwrap(fake.calls.first { $0.tool == "ingest" })
        XCTAssertEqual(ingest.context["origin"] as? String, "device")
        XCTAssertEqual((ingest.args["labs"] as? [[String: Any]])?.count, 1)
        let confirmed = await s.confirmLabs(panel: 3)
        XCTAssertTrue(confirmed)
        XCTAssertEqual(fake.calls.last?.args["id"] as? Double, 3)
    }

    #if canImport(AegisPlugins)
    /// The real vitals in this process: its tiles draw, a lab result typed
    /// in is saved and the Labs tile is drawn again with it.
    func testTheRealVitalsDrawsAndTakesALab() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("local-surface-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let host = LocalPluginHost.shared
        // One host per process: closed before and after, never by a
        // deferred task that could close the next test's.
        await host.close()
        try await host.open(dataRoot: root, foodsDB: nil)
        let s = LocalSurface(plugins: host, tiles: [.init(plugin: "vitals", view: "today"), .init(plugin: "vitals", view: "labs")])
        await s.start()
        XCTAssertNil(s.tiles[0].error)
        XCTAssertNotNil(s.tiles[0].root)
        XCTAssertNotNil(s.tiles[1].root, s.tiles[1].error ?? "")
        var entry = LabEntry(day: Date())
        entry.lines[0].choose(try XCTUnwrap(LabTest.all.first { $0.id == "vitamin_d" } ?? LabTest.all.first))
        entry.lines[0].value = "31"
        entry.lines[0].unit = entry.lines[0].test?.units.first ?? ""
        let saved = await s.addLabs(entry)
        XCTAssertEqual(saved.saved, 1, saved.problem ?? "")
        let labs = try JSONEncoder().encode(JSONValue.object(s.tiles[1].root?.raw ?? [:]))
        XCTAssertTrue(String(decoding: labs, as: UTF8.self).contains("31"))
        await host.close()
    }

    func testTheSampleFoodLogGivesFuelATarget() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("sample-food-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let host = LocalPluginHost.shared
        // One host per process: closed before and after, never by a
        // deferred task that could close the next test's.
        await host.close()
        try await host.open(dataRoot: root, foodsDB: nil)
        let store = try FoodStore()
        try FoodDemo.load(into: store, queued: true)
        XCTAssertGreaterThan(try store.outbox().count, 0, "the sample waits for fuel")
        let model = FoodModel(store: store, gateway: LocalFoodGateway(plugins: host))
        await model.sync()
        XCTAssertEqual(try store.outbox().count, 0, "fuel took all of it")
        let s = LocalSurface(plugins: host, tiles: [.init(plugin: "fuel", view: "today")])
        await s.start()
        let today = try JSONEncoder().encode(JSONValue.object(s.tiles[0].root?.raw ?? [:]))
        let text = String(decoding: today, as: UTF8.self) + (s.tiles[0].detail ?? "")
        XCTAssertFalse(text.contains("No target yet"), text)
        XCTAssertTrue(text.contains("Target"), text)
        await host.close()
    }

    /// Conduit's entries stop at 12 tiles a plugin and so left water out;
    /// the lists here are held against the plugins themselves.
    func testEveryViewIsATileOrLeftOutForAReason() async throws {
        struct Answer: Decodable {
            struct View: Decodable { var name: String; var sheet: Bool? }
            var views: [View]
        }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("tiles-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let host = LocalPluginHost.shared
        await host.close()
        try await host.open(dataRoot: root, foodsDB: nil)
        var known: Set<String> = []
        for plugin in ["fuel", "reps", "vitals"] {
            let views = try JSONDecoder().decode(Answer.self, from: await host.manifest(plugin)).views
            XCTAssertFalse(views.isEmpty)
            known.formUnion(views.filter { $0.sheet != true }.map { "\(plugin).\($0.name)" })
        }
        let tiles = (HealthHome.healthTiles + HealthHome.nutritionTiles + HealthHome.progressTiles).map { "\($0.plugin).\($0.view)" }
        XCTAssertEqual(tiles.count, Set(tiles).count, "none twice")
        XCTAssertEqual(known.subtracting(tiles).subtracting(HealthHome.untiled.keys), [], "views without a tile or a reason")
        XCTAssertEqual(Set(tiles).union(HealthHome.untiled.keys).subtracting(known), [], "tiles the plugins do not have")
        XCTAssertTrue(tiles.contains("fuel.water"))
        await host.close()
    }

    private final class Health: FoodHealth, @unchecked Sendable {
        private let lock = NSLock()
        private var kept: [String: Nutrients] = [:]
        private var writes = 0
        var now: (kept: [String: Nutrients], writes: Int) { lock.withLock { (kept, writes) } }
        func write(id: String, at: Date, nutrients: Nutrients, drinks: Double?) async { lock.withLock { kept[id] = nutrients; writes += 1 } }
        func remove(id: String) async { lock.withLock { kept[id] = nil } }
    }

    /// The Water tile and the phone's food log are one: a tap on the tile
    /// reaches the log, its widgets' figures and Apple Health, once; Undo
    /// takes all of them back; and water logged in the sheet is on the tile.
    func testTheWaterTileAndTheFoodLogAgree() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("water-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let host = LocalPluginHost.shared
        await host.close()
        try await host.open(dataRoot: root, foodsDB: nil)
        let health = Health()
        let model = FoodModel(store: try FoodStore(), gateway: LocalFoodGateway(plugins: host), health: health)
        model.inApp = true
        await model.sync()
        let s = LocalSurface(plugins: host, tiles: [.init(plugin: "fuel", view: "water")])
        s.onWrote = { plugin in if plugin == "fuel" { await model.takeOver() } }
        await s.start()
        let tile = "plugin.fuel.water"
        func text() throws -> String {
            String(decoding: try JSONEncoder().encode(JSONValue.object(s.tiles[0].root?.raw ?? [:])), as: UTF8.self)
        }
        XCTAssertFalse(try text().contains("water.undo"), "nothing to take back yet")

        await s.press(tileID: tile, actionID: "water.glass")
        XCTAssertNil(s.notice)
        XCTAssertEqual(model.todayWater, model.waterGlass, accuracy: 0.5)
        XCTAssertEqual(model.glance().water?.byDay[model.today] ?? 0, model.waterGlass, accuracy: 0.5)
        try await settle { health.now.writes == 1 }
        XCTAssertEqual(health.now.kept.values.first?["water"] ?? 0, model.waterGlass, accuracy: 0.5)
        await model.sync()
        XCTAssertEqual(health.now.writes, 1, "once")

        await s.press(tileID: tile, actionID: "water.undo")
        XCTAssertEqual(model.todayWater, 0)
        try await settle { health.now.kept.isEmpty }

        model.logWater(ml: 300)
        await model.sync()
        await s.changed("fuel", views: ["water"])
        XCTAssertTrue(try text().contains("water.undo"))
        try await settle { health.now.writes == 2 }
        await s.press(tileID: tile, actionID: "water.small")
        XCTAssertGreaterThan(model.todayWater, 500)
        try await settle { health.now.kept.count == 2 }
        XCTAssertEqual(health.now.writes, 3, "the sheet's glass is not written again")
        await host.close()
    }

    private func settle(_ done: () -> Bool, line: UInt = #line) async throws {
        for _ in 0..<100 where !done() { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertTrue(done(), line: line)
    }
    #endif
}
