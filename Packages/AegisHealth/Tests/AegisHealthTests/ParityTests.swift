import XCTest

/// What Aegis and Aegis Health both do with training, food and health is
/// one piece of code in AegisShared, and both apps use it. A shared part
/// that only one of them uses is a difference nobody chose.
final class ParityTests: XCTestCase {
    private var root: URL {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { url.deleteLastPathComponent() }
        return url
    }

    private func source(of folder: String) throws -> String {
        let url = root.appendingPathComponent(folder)
        let files = try XCTUnwrap(FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        XCTAssertFalse(files.isEmpty, "no sources at \(url.path)")
        return try files.map { try String(contentsOf: $0, encoding: .utf8) }.joined(separator: "\n")
    }

    /// The shared screens, panels and services an app takes up itself.
    private static let shared = [
        "TrainingPane(", "FoodLogSheet(", "TrainingSettingsPanel(", "TrainerSettingsPanel(", "TrainerDesk(", "HealthHistoryPanel(", "HealthLastSeenPanel(",
        "FoodBridge.wire(", "FoodBridge.readHealth(", "FoodHealthLink", "HealthCategory.allCases", "SupplementReminders.register(",
        "WaterNudges.category(", "GlanceWriter.shared.follow(food:", "FitnessTraining.follow(", "AegisSceneDelegate",
        "GlanceStore.name(in:", "openFoodLog(", "rescheduleReminders()", ".refreshable",
        "SharedProgramme.read(", "ProgressInbox.shared.open(", "TrainerModel.standard(",
    ]

    func testBothAppsUseEverySharedPart() throws {
        let aegis = try source(of: "Packages/AegisKit/Sources/AegisKit")
        let health = try source(of: "Packages/AegisHealth/Sources/AegisHealth")
        for part in Self.shared {
            XCTAssertTrue(aegis.contains(part), "Aegis does not use \(part)")
            XCTAssertTrue(health.contains(part), "Aegis Health does not use \(part)")
        }
    }

    /// Every settings panel in AegisShared is on the list above.
    func testEverySharedSettingsPanelIsListed() throws {
        let text = try source(of: "Packages/AegisShared/Sources/AegisSettings")
        let panels = text.components(separatedBy: "public struct ").dropFirst().map { $0.prefix { $0.isLetter } + "(" }
        XCTAssertFalse(panels.isEmpty)
        for panel in panels { XCTAssertTrue(Self.shared.contains(String(panel)), "\(panel) is not in ParityTests.shared") }
    }

    /// The Home Screen and Lock Screen widgets are one folder in both.
    func testBothWidgetExtensionsCompileTheSameWidgets() throws {
        let spec = try String(contentsOf: root.appendingPathComponent("project.yml"), encoding: .utf8)
        for target in ["AegisWidgets", "AegisHealthWidgets"] {
            let block = try XCTUnwrap(spec.components(separatedBy: "\n  \(target):\n").dropFirst().first?
                .components(separatedBy: "\n    dependencies:").first, "no target \(target)")
            XCTAssertNotNil(block.range(of: #"- (path: )?Apps/iOSWidgets\n"#, options: .regularExpression), "\(target) does not compile Apps/iOSWidgets")
            XCTAssertTrue(block.contains("- Apps/Shared"), "\(target) lacks the Live Activity's buttons")
            XCTAssertFalse(block.contains(".swift"), "\(target) leaves a widget's source out")
        }
    }

    /// What only one app has, and on purpose. Everything else is a gap.
    private static let onlyAegis: Set<String> = [
        // The local network: Aegis Health has no server.
        "NSLocalNetworkUsageDescription",
        // The focus timer.
        "NSAlarmKitUsageDescription",
        // Saving a camera clip: Aegis Health has no cameras.
        "NSPhotoLibraryAddUsageDescription",
    ]
    private static let onlyAegisHealth: Set<String> = ["askCoach"]

    private static let logFood = "UIApplicationShortcutItemType: dev.aegis.ios.logfood"

    /// What the food screens offer only when an app hands it to them.
    func testTheFoodScreensOffersAreInBothApps() throws {
        let model = try source(of: "Packages/AegisShared/Sources/AegisFood/Sync")
        let shared = try source(of: "Packages/AegisShared/Sources/AegisFitness")
        let aegis = try source(of: "Packages/AegisKit/Sources/AegisKit") + shared
        let health = try source(of: "Packages/AegisHealth/Sources/AegisHealth") + shared
        let hook = try NSRegularExpression(pattern: #"public var (\w+): \(.*->.*\)\?"#)
        let names = hook.matches(in: model, range: NSRange(model.startIndex..., in: model)).map { String(model[Range($0.range(at: 1), in: model)!]) }
        XCTAssertGreaterThanOrEqual(names.count, 4)
        for name in names {
            let set = "\(name) = ("
            let setHere = "\(name) = {"
            XCTAssertEqual(aegis.contains(set) || aegis.contains(setHere), !Self.onlyAegisHealth.contains(name), "\(name) in Aegis")
            XCTAssertEqual(health.contains(set) || health.contains(setHere), !Self.onlyAegis.contains(name), "\(name) in Aegis Health")
        }
    }

    /// Quick actions, Live Activities and permissions of the two iPhone
    /// apps, and the Action button of the two watch apps.
    func testTheAppsDeclareTheSame() throws {
        let spec = try String(contentsOf: root.appendingPathComponent("project.yml"), encoding: .utf8)
        func block(_ target: String) throws -> String {
            let rest = try XCTUnwrap(spec.components(separatedBy: "\n  \(target):\n").dropFirst().first, "no target \(target)")
            return rest.components(separatedBy: "\n    settings:").first ?? rest
        }
        func declared(_ target: String) throws -> Set<String> {
            let text = try block(target)
            let key = try NSRegularExpression(pattern: #"NS\w+UsageDescription|NSSupports\w+|UIApplicationShortcutItemType: \S+|com\.apple\.developer\.healthkit[\w.-]*"#)
            return Set(key.matches(in: text, range: NSRange(text.startIndex..., in: text)).map { String(text[Range($0.range, in: text)!]) })
        }
        let aegis = try declared("AegisIOS"), health = try declared("AegisHealthIOS")
        XCTAssertEqual(aegis.subtracting(health).subtracting(Self.onlyAegis), [])
        XCTAssertEqual(health.subtracting(aegis).subtracting(Self.onlyAegisHealth), [Self.logFood])
        // Aegis sets the same quick action while it runs, so that it can
        // take it away on a household member's connection.
        let shared = try source(of: "Packages/AegisShared/Sources/AegisFitness")
        XCTAssertTrue(shared.contains(#"static let type = "dev.aegis.ios.logfood""#))
        XCTAssertTrue(shared.contains("FoodShortcut.offer("))
        XCTAssertTrue(try block("AegisHealthWatch").contains("Apps/watchOS/LiftIntents.swift"))
    }
}
