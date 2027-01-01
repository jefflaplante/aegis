@testable import AegisHealth
import Foundation
import ImageIO
import XCTest
#if canImport(AegisPlugins)
import AegisPlugins
#endif

final class FakeKeys: CoachKeyStore, @unchecked Sendable {
    var key: String?
    init(_ key: String? = nil) { self.key = key }
    func read() -> String? { key }
    func write(_ key: String?) -> Bool { self.key = key; return true }
}

/// Answers from a script and remembers what it was asked.
final class FakeCoach: CoachEngine, @unchecked Sendable {
    private let lock = NSLock()
    private var waiting: [String] = []
    private var said: [String] = []
    var openAnswer = #"{"ok":true,"handle":7,"id":"a","model":"claude-sonnet-5-6","items":[],"used":{"input":0,"cache_read":0,"cache_write":0,"output":0,"usd":0},"state":"idle"}"#

    var calls: [String] { lock.withLock { said } }
    func events(_ events: String...) { lock.withLock { waiting += events } }
    private func note(_ call: String, _ answer: String = #"{"ok":true}"#) -> Data {
        lock.withLock { said.append(call) }
        return Data(answer.utf8)
    }

    func tell(_ handle: Int64, client: Data) async -> Data { note("tell " + String(decoding: client, as: UTF8.self)) }
    func open(_ request: Data) async -> Data { note("open " + String(decoding: request, as: UTF8.self), openAnswer) }
    func send(_ handle: Int64, text: String, photo: Data?, now: String) async -> Data {
        note("send \(handle) \(text)" + (photo.map { " +\($0.count)" } ?? ""), sendAnswer)
    }
    var sendAnswer = #"{"ok":true}"#
    func next(_ handle: Int64, wait: TimeInterval) async -> Data {
        if let event = lock.withLock({ waiting.isEmpty ? nil : waiting.removeFirst() }) { return Data(event.utf8) }
        try? await Task.sleep(nanoseconds: 5_000_000)
        return Data(#"{"type":"none"}"#.utf8)
    }
    func decide(_ handle: Int64, item: String, accept: Bool) async -> Data { note("decide \(item) \(accept)") }
    func undo(_ handle: Int64, item: String) async -> Data { note("undo \(item)", #"{"ok":false,"error":"The routine has changed since."}"#) }
    func stop(_ handle: Int64) async -> Data { note("stop") }
    func close(_ handle: Int64) async { _ = note("close") }
    func list(_ folder: String) async -> Data {
        note("list", #"{"ok":true,"talks":[{"id":"a","title":"Week","updated":"2026-12-25T10:11:12.123456789Z","used":{"input":10,"cache_read":1200,"cache_write":0,"output":5,"usd":0.12}}]}"#)
    }
    func delete(_ folder: String, id: String) async -> Data { note("delete \(id)") }
    func testKey(_ key: String, model: String, base: String) async -> Data { note("test \(key)", #"{"ok":false,"error":"Anthropic does not take this key."}"#) }
}

@MainActor
final class CoachTests: XCTestCase {
    private var base = URL(fileURLWithPath: "/")
    private var defaults = UserDefaults.standard
    private var suite = ""
    private let engine = FakeCoach()
    private let keys = FakeKeys()
    private let plugins = FakePlugins()

    override func setUp() async throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("coach-\(UUID().uuidString)")
        suite = "coach-\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: base)
    }

    private func coach() -> Coach {
        Coach(engine: engine, keys: keys, plugins: plugins, folder: base.appendingPathComponent("own"),
              also: [base.appendingPathComponent("sample")], defaults: defaults)
    }

    private func until(_ what: String, _ done: () -> Bool) async throws {
        for _ in 0..<400 where !done() { try await Task.sleep(nanoseconds: 5_000_000) }
        XCTAssertTrue(done(), what)
    }

    private var closings: [String] {
        plugins.calls.filter { $0.tool == "access_set" && $0.args["level"] as? String == "off" }.compactMap { $0.args["category"] as? String }
    }

    func testOffItAsksNobodyAnything() async {
        let coach = coach()
        XCTAssertFalse(coach.isOn)
        let answer = await coach.open("")
        XCTAssertFalse(answer.ok)
        let why = await coach.test()
        XCTAssertEqual(why, "There is no key.")
        XCTAssertEqual(engine.calls, [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: coach.folder.path))
    }

    /// The Keychain outlives a deleted app; the agreement does not.
    func testAKeyWithoutTheAgreementIsDropped() {
        keys.key = "sk-old"
        XCTAssertFalse(coach().isOn)
        XCTAssertNil(keys.key)
    }

    func testTurningOnClosesEveryCategoryOnceBeforeTheFirstConversation() async {
        let coach = coach()
        XCTAssertFalse(coach.turnOn(key: "  "))
        XCTAssertTrue(coach.turnOn(key: " sk-mine\n"))
        XCTAssertEqual(keys.key, "sk-mine")
        XCTAssertTrue(self.coach().isOn, "kept over a launch")
        _ = await coach.open("")
        let all = ["activity", "heart", "sleep", "workouts", "body", "vitals", "labs"]
        XCTAssertEqual(closings, all)
        XCTAssertEqual(plugins.calls.first?.context["origin"] as? String, "tap")
        _ = await coach.open("")
        XCTAssertEqual(closings, all, "once")
        coach.storeWasReplaced()
        _ = await coach.open("")
        XCTAssertEqual(closings, all + all, "again for a restored store")
    }

    func testAStoreThatCannotBeClosedIsNotRead() async {
        plugins.answers["access_set"] = #"{"ok":false,"error":"locked"}"#
        let coach = coach()
        XCTAssertTrue(coach.turnOn(key: "sk-mine"))
        let answer = await coach.open("")
        XCTAssertFalse(answer.ok)
        XCTAssertEqual(engine.calls, [])
    }

    func testTurningOffDeletesTheKeyAndEveryConversation() async throws {
        let coach = coach()
        XCTAssertTrue(coach.turnOn(key: "sk-mine"))
        for name in ["own", "sample"] {
            let folder = base.appendingPathComponent(name)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("{}".utf8).write(to: folder.appendingPathComponent("talk.json"))
        }
        await coach.turnOff()
        XCTAssertNil(keys.key)
        XCTAssertFalse(coach.isOn)
        XCTAssertNil(coach.problem)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: base.path), [])
        XCTAssertEqual(closings.count, 7)
        XCTAssertFalse(self.coach().isOn)
    }

    func testAConversationFollowsItsEvents() async throws {
        let coach = coach()
        XCTAssertTrue(coach.turnOn(key: "sk-mine"))
        var changed: [String] = []
        var prepared = 0
        coach.onChanged = { plugin, views in changed.append(plugin + ":" + views.joined(separator: ",")) }
        coach.prepare = { prepared += 1 }
        let chat = CoachChat(coach: coach)
        await chat.open(ask: "How was my week?")
        XCTAssertEqual(chat.modelName, "Claude Sonnet 5.6")
        XCTAssertEqual(prepared, 1)
        XCTAssertEqual(engine.calls.last, "send 7 How was my week?")
        XCTAssertEqual(try URL(fileURLWithPath: coach.folder.path).resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
        await chat.send("while it works")
        XCTAssertEqual(engine.calls.last, "send 7 How was my week?", "one question at a time")
        engine.events(
            #"{"type":"item","item":{"id":"1","kind":"you","text":"How was my week?"}}"#,
            #"{"type":"item","item":{"id":"2","kind":"coach","text":""}}"#,
            #"{"type":"text","id":"2","text":"Three "}"#, #"{"type":"text","id":"2","text":"sessions."}"#,
            #"{"type":"item","item":{"id":"3","kind":"coach","text":"broken off"}}"#, #"{"type":"gone","id":"3"}"#,
            #"{"type":"changed","plugin":"fuel","changed":["today","log"]}"#,
            #"{"type":"item","item":{"id":"4","kind":"card","text":"New target","lines":["2,100 kcal"],"state":"waiting"}}"#,
            #"{"type":"used","used":{"input":100,"cache_read":900,"cache_write":0,"output":50,"usd":0.034}}"#,
            #"{"type":"state","state":"waiting"}"#)
        try await until("the card waits") { chat.state == "waiting" }
        XCTAssertEqual(chat.items.map(\.text), ["How was my week?", "Three sessions.", "New target"])
        XCTAssertEqual(changed, ["fuel:today,log"])
        XCTAssertEqual(chat.used.words, "1,050 tokens, about $0.03")
        await chat.decide(chat.items[2], accept: false)
        XCTAssertEqual(engine.calls.last, "decide 4 false")
        await chat.undo(chat.items[1])
        XCTAssertEqual(chat.problem, "The routine has changed since.")
        engine.events(#"{"type":"state","state":"stuck"}"#)
        try await until("it broke off") { chat.state == "stuck" }
        await chat.tryAgain()
        XCTAssertEqual(engine.calls.last, "send 7 ")
        await chat.delete("a")
        XCTAssertEqual(engine.calls.suffix(4).map { $0.prefix(6) }, ["close", "delete", "list", "open {"], "the open one ends first")
        await chat.close()
        XCTAssertEqual(engine.calls.last, "close")
    }

    /// Who turned the coach on before it could take photos keeps it, key and
    /// all, and is asked before the first one goes.
    func testPhotosNeedTheirOwnAgreement() async throws {
        keys.key = "sk-mine"
        defaults.set(1, forKey: Coach.consentKey)
        defaults.set("turn", forKey: Coach.turnKey)
        let coach = coach()
        XCTAssertTrue(coach.isOn)
        XCTAssertEqual(keys.key, "sk-mine")
        XCTAssertFalse(coach.photosAgreed)
        let chat = CoachChat(coach: coach)
        await chat.open()
        let early = await chat.send("Add it", photo: Data([1, 2, 3]))
        XCTAssertFalse(early)
        XCTAssertFalse(engine.calls.contains { $0.hasPrefix("send") })
        coach.agreeToPhotos()
        XCTAssertTrue(self.coach().photosAgreed, "kept over a launch")
        engine.sendAnswer = #"{"ok":false,"error":"the photo is too large"}"#
        let refused = await chat.send("Add it", photo: Data([1, 2, 3]))
        XCTAssertFalse(refused)
        XCTAssertEqual(chat.problem, "the photo is too large")
        engine.sendAnswer = #"{"ok":true}"#
        let sent = await chat.send("Add it", photo: Data([1, 2, 3]))
        XCTAssertTrue(sent)
        XCTAssertEqual(engine.calls.last, "send 7 Add it +3")
        await chat.close()
        await coach.turnOff()
        XCTAssertFalse(coach.photosAgreed)
        coach.agreeToPhotos()
        XCTAssertFalse(coach.photosAgreed, "nothing to agree to while it is off")
        XCTAssertTrue(coach.turnOn(key: "sk-new"))
        XCTAssertTrue(coach.photosAgreed, "the screen before the key says so")
    }

    func testAPhotoIsMadeSmallAndSaysNothingOfWhereItWasTaken() throws {
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 4000, height: 3000, bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 4000, height: 3000))
        let taken = NSMutableData()
        let to = try XCTUnwrap(CGImageDestinationCreateWithData(taken, "public.jpeg" as CFString, 1, nil))
        CGImageDestinationAddImage(to, try XCTUnwrap(context.makeImage()), [
            kCGImagePropertyOrientation: 6,
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 10.5, kCGImagePropertyGPSLatitudeRef: "N"],
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2026:01:01 10:00:00"],
        ] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(to))
        func properties(_ data: Data) throws -> [CFString: Any] {
            let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
            return try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        }
        XCTAssertNotNil(try properties(taken as Data)[kCGImagePropertyGPSDictionary], "the test's photo has a place")
        let ready = try XCTUnwrap(CoachPhoto.ready(taken as Data))
        let said = try properties(ready)
        XCTAssertNil(said[kCGImagePropertyGPSDictionary])
        XCTAssertNil((said[kCGImagePropertyExifDictionary] as? [CFString: Any])?[kCGImagePropertyExifDateTimeOriginal])
        XCTAssertEqual(said[kCGImagePropertyPixelWidth] as? Int, 1176, "upright")
        XCTAssertEqual(said[kCGImagePropertyPixelHeight] as? Int, 1568)
        XCTAssertEqual(ready.prefix(3), Data([0xFF, 0xD8, 0xFF]))
        XCTAssertLessThan(ready.count, CoachPhoto.most)
        XCTAssertNil(CoachPhoto.ready(Data("no picture".utf8)))
    }

    /// Refused, the box says so and is typed in; nothing is opened, and
    /// speech is not asked for when the microphone was refused.
    func testDictationRefused() async {
        let dictation = Dictation()
        var asked: [String] = []
        dictation.mayListen = { asked.append("microphone"); return false }
        dictation.mayRecognise = { asked.append("speech"); return false }
        func why() async -> String? {
            do { try await dictation.start() } catch { return (error as? LocalizedError)?.errorDescription }
            return nil
        }
        let microphone = await why()
        XCTAssertTrue(microphone?.contains("microphone is off") ?? false)
        XCTAssertEqual(asked, ["microphone"])
        dictation.mayListen = { true }
        let speech = await why()
        XCTAssertTrue(speech?.contains("Speech recognition is off") ?? false)
        XCTAssertFalse(dictation.isListening)
        let said = await dictation.stop()
        XCTAssertNil(said)
    }

    func testTheKeptConversations() async throws {
        let coach = coach()
        let talks = await coach.loadTalks()
        let talk = try XCTUnwrap(talks.first)
        XCTAssertEqual(talk.when, ISO8601DateFormatter().date(from: "2026-12-25T10:11:12Z"))
        XCTAssertEqual(talk.used.cost, "about $0.12")
        XCTAssertEqual(CoachUse(usd: 0.004).cost, "under $0.01")
        await coach.delete("a")
        XCTAssertEqual(engine.calls, ["list", "delete a"])
    }

    func testTheDateNamesItsZone() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        XCTAssertEqual(CoachChat.now(Date(timeIntervalSince1970: 1_798_200_000), zone: zone), "Friday 25 December 2026, 04:00, America/Los_Angeles")
    }
}

#if canImport(AegisPlugins)
/// Swift to Go and back, with nobody at the other end of the network.
final class CoachHostTests: XCTestCase {
    func testAConversationOverTheRealBoundary() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("coach-host-\(UUID().uuidString)")
        let talks = base.appendingPathComponent("talks").path
        try FileManager.default.createDirectory(atPath: talks, withIntermediateDirectories: true)
        await LocalPluginHost.shared.close()
        try await LocalPluginHost.shared.open(dataRoot: base.appendingPathComponent("Plugins"), foodsDB: nil)
        // Port 9 of this Mac: nobody answers.
        let request = try JSONEncoder().encode([
            "dir": talks, "id": "", "model": "claude-opus-5-6", "key": "sk-test", "base_url": "http://127.0.0.1:9",
        ])
        let opened = CoachAnswer.read(await CoachHost.open(request))
        XCTAssertNil(opened.error)
        let handle = try XCTUnwrap(opened.handle)
        let sent = CoachAnswer.read(await CoachHost.send(handle, text: "Hello", photo: nil, now: "today"))
        XCTAssertTrue(sent.ok)
        var items: [CoachItem] = []
        var state = ""
        for _ in 0..<300 where state != "stuck" {
            let event = try JSONDecoder().decode(CoachEvent.self, from: await CoachHost.next(handle, wait: 0.2))
            if let item = event.item { items.append(item) }
            if event.type == "state" { state = event.state ?? "" }
        }
        XCTAssertEqual(state, "stuck")
        XCTAssertEqual(items.first?.kind, .you)
        XCTAssertEqual(items.last?.kind, .note)
        await CoachHost.close(handle)
        let kept = CoachAnswer.read(await CoachHost.list(talks)).talks ?? []
        XCTAssertEqual(kept.map(\.title), ["Hello"])
        let deleted = CoachAnswer.read(await CoachHost.delete(talks, id: try XCTUnwrap(kept.first).id))
        XCTAssertTrue(deleted.ok)
        let left = CoachAnswer.read(await CoachHost.list(talks)).talks ?? []
        XCTAssertEqual(left, [])
        let failed = CoachAnswer.read(await CoachHost.testKey("sk-test", model: "claude-opus-5-6", base: "http://127.0.0.1:9"))
        XCTAssertFalse(failed.ok)
        XCTAssertFalse(failed.error?.contains("sk-test") ?? true)
        await LocalPluginHost.shared.close()
        try? FileManager.default.removeItem(at: base)
    }
}
#endif
