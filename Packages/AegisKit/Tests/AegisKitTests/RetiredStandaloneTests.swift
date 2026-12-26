@testable import AegisKit
import XCTest

final class RetiredStandaloneTests: XCTestCase {
    /// An update from a test build that ran in standalone mode: its folders
    /// and the chosen mode go, and the server side's stores stay as they are.
    func testOnlyStandalonesOwnFoldersAndTheModeGo() throws {
        let files = FileManager.default
        let support = files.temporaryDirectory.appendingPathComponent("retired-\(UUID().uuidString)", isDirectory: true)
        defer { try? files.removeItem(at: support) }
        let name = "retired-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set("standalone", forKey: "aegis.mode")
        defaults.set(true, forKey: "aegis.mode.sample")
        defaults.set("kept", forKey: "aegis.other")
        let gone = ["Standalone/Plugins/fuel/fuel.db", "Standalone-Sample/Food/food.sqlite", "Plugins/reps/reps.db", "Aegis/merge/state.json"]
        let kept = ["Food/food.sqlite", "Training/training.sqlite", "Aegis/health/state.json", "Aegis/hangs/one.txt"]
        for path in gone + kept {
            let url = support.appendingPathComponent(path)
            try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(path.utf8).write(to: url)
        }

        RetiredStandalone.remove(in: support, defaults: defaults)
        RetiredStandalone.remove(in: support, defaults: defaults)

        for path in gone { XCTAssertFalse(files.fileExists(atPath: support.appendingPathComponent(path).path), path) }
        for path in kept { XCTAssertEqual(try Data(contentsOf: support.appendingPathComponent(path)), Data(path.utf8), path) }
        XCTAssertNil(defaults.object(forKey: "aegis.mode"))
        XCTAssertNil(defaults.object(forKey: "aegis.mode.sample"))
        XCTAssertEqual(defaults.string(forKey: "aegis.other"), "kept")
    }
}
