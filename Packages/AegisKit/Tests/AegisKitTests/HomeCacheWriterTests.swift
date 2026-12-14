import XCTest
@testable import AegisCore
@testable import AegisKit

@MainActor
final class HomeCacheWriterTests: XCTestCase {
    private var folder: URL!
    private var defaults: UserDefaults!
    private var suite: String!

    private let widgetsKey = "aegis.home.cache.v1@one"
    private let pagesKey = "aegis.home.pages.cache.v1@one"

    override func setUp() {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("aegis-home-\(UUID().uuidString)", isDirectory: true)
        suite = "aegis.tests.home.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: folder)
        defaults.removePersistentDomain(forName: suite)
    }

    private func snapshot(_ ids: String..., pages: [HomePage]? = nil) -> HomeCacheSnapshot {
        HomeCacheSnapshot(
            widgets: ids.map { SurfaceWidget(id: $0, slot: "home", root: .object(["type": .string("divider")])) },
            pages: pages)
    }

    private func writer(quiet: TimeInterval = 0.15, ceiling: TimeInterval = 10) -> HomeCacheWriter {
        HomeCacheWriter(directory: folder, quiet: quiet, ceiling: ceiling, observesApp: false)
    }

    private func load(_ writer: HomeCacheWriter, _ identity: String = "one") -> HomeCacheSnapshot? {
        writer.load(identity: identity, defaults: defaults, legacyWidgets: widgetsKey, legacyPages: pagesKey)
    }

    /// The file as it is on disk now, without asking the writer (which
    /// would write what is waiting first).
    private func onDisk(_ identity: String = "one") -> HomeCacheSnapshot? {
        (try? Data(contentsOf: folder.appendingPathComponent("\(identity).json"))).flatMap(HomeCacheSnapshot.decode)
    }

    func testABurstOfOpsIsOneWriteAfterTheyPause() async throws {
        let writer = writer()
        for count in 1...20 {
            writer.schedule(snapshot("a", "tile-\(count)"), identity: "one")
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertNil(onDisk(), "nothing is written while the ops keep coming")
        try await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertEqual(onDisk()?.widgets.map(\.id), ["a", "tile-20"], "the last state, once")
    }

    func testOpsThatNeverPauseAreStillWritten() async throws {
        let writer = writer(quiet: 0.2, ceiling: 0.4)
        for count in 1...12 {
            writer.schedule(snapshot("tile-\(count)"), identity: "one")
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        XCTAssertNotNil(onDisk(), "written while they were still coming")
    }

    func testGoingToTheBackgroundWritesAtOnce() {
        let writer = writer(quiet: 60)
        writer.schedule(snapshot("a", "b"), identity: "one")
        XCTAssertNil(onDisk())
        writer.flush()
        XCTAssertEqual(onDisk()?.widgets.map(\.id), ["a", "b"])
    }

    func testEachIdentityHasItsOwnHomeScreen() {
        let writer = writer(quiet: 60)
        writer.schedule(snapshot("mine"), identity: "one")
        // Another identity's ops do not replace what waits for the first.
        writer.schedule(snapshot("theirs"), identity: "two")
        XCTAssertEqual(load(writer, "one")?.widgets.map(\.id), ["mine"])
        XCTAssertEqual(load(writer, "two")?.widgets.map(\.id), ["theirs"])
        XCTAssertNil(load(writer, "three"))
        XCTAssertNil(load(writer, "../one"), "only an identity names a file")
    }

    func testTheOldDefaultsValuesMoveToTheFileOnce() throws {
        let pages = [HomePage(id: "main", name: "Main")]
        let old = snapshot("kept", pages: pages)
        defaults.set(try JSONEncoder().encode(old.widgets), forKey: widgetsKey)
        defaults.set(try JSONEncoder().encode(pages), forKey: pagesKey)
        let writer = writer()
        // The first launch after the update still shows the home screen.
        XCTAssertEqual(load(writer), old)
        XCTAssertEqual(onDisk(), old)
        XCTAssertNil(defaults.object(forKey: widgetsKey), "the old values are gone")
        XCTAssertNil(defaults.object(forKey: pagesKey))
        // And from then on it is the file that is read.
        XCTAssertEqual(load(self.writer()), old)
    }

    func testTheFileWinsOverOldValuesLeftBehind() throws {
        let writer = writer(quiet: 60)
        writer.schedule(snapshot("new"), identity: "one")
        defaults.set(try JSONEncoder().encode(snapshot("old").widgets), forKey: widgetsKey)
        XCTAssertEqual(load(writer)?.widgets.map(\.id), ["new"])
        XCTAssertNil(defaults.object(forKey: widgetsKey))
    }

    func testClearingForgetsTheFileAndWhatWasWaiting() {
        let writer = writer(quiet: 60)
        writer.schedule(snapshot("a"), identity: "one")
        writer.flush()
        writer.schedule(snapshot("a", "b"), identity: "one")
        writer.clear(identity: "one")
        XCTAssertNil(load(writer))
        XCTAssertNil(onDisk())
    }

    func testTheOwnersHomeScreenIsCarriedToANewIdentity() {
        let writer = writer(quiet: 60)
        writer.schedule(snapshot("a", "b"), identity: "one")
        writer.carry(from: "one", to: "two")
        XCTAssertEqual(load(writer, "two")?.widgets.map(\.id), ["a", "b"])
        XCTAssertEqual(load(writer, "one")?.widgets.map(\.id), ["a", "b"], "the source is left as it is")
        writer.carry(from: "nobody", to: "two")
        XCTAssertEqual(load(writer, "two")?.widgets.map(\.id), ["a", "b"], "nothing kept, nothing copied")
    }
}
