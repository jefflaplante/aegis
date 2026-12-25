import AegisFitness
@testable import AegisKit
import XCTest

final class PushModeTests: XCTestCase {
    /// Choosing standalone stops registering at once, while the process
    /// still runs in conduit mode; coming back starts it again.
    @MainActor
    func testRegistersOnlyWhileConduitIsChosen() throws {
        let name = "PushModeTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertTrue(AppModel.registersForPush(defaults: defaults), "an app from before the choice has a server")
        AppMode.choose(.standalone, defaults: defaults)
        XCTAssertFalse(AppModel.registersForPush(defaults: defaults))
        AppMode.choose(.conduit, defaults: defaults)
        XCTAssertTrue(AppModel.registersForPush(defaults: defaults))
    }
}
