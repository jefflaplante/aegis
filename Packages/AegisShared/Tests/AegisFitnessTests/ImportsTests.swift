import XCTest

/// AegisFitness sends nothing itself: the uploads and syncs it starts go
/// through protocols AegisKit fills in (the vitals uploader, the food log's
/// gateway client, the Training transport). This reads every source file
/// of the target and fails on an import of AegisKit or of a network
/// framework, and on a URL session or request made here.
final class ImportsTests: XCTestCase {
    private static let allowed: Set<String> = [
        "Foundation", "SwiftUI", "Combine", "UIKit", "AppKit", "WidgetKit", "HealthKit", "os", "OSLog",
        // The answer to a reminder's button (FoodReminderTap); local, no push.
        "UserNotifications",
        "AegisCore", "AegisDesign", "AegisTraining", "AegisFood", "AegisPlugins",
    ]

    private static let never: Set<String> = ["AegisKit", "Network", "TailscaleKit"]

    /// What would mean a connection made here.
    private static let networkWords = ["URLSession", "URLRequest", "NWConnection", "NWPathMonitor"]

    private var sources: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/AegisFitness", isDirectory: true)
    }

    static func imports(in text: String) -> [String] {
        text.split(whereSeparator: \.isNewline).compactMap { line -> String? in
            var words = line.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
            while let first = words.first, first.hasPrefix("@") || ["public", "internal", "private", "package"].contains(first) {
                words.removeFirst()
            }
            guard words.first == "import", words.count >= 2 else { return nil }
            let kinds: Set<String> = ["struct", "class", "enum", "protocol", "typealias", "func", "let", "var"]
            let name = kinds.contains(words[1]) && words.count >= 3 ? words[2] : words[1]
            return name.split(separator: ".").first.map(String.init)
        }
    }

    func testAegisFitnessImportsOnlyWhatItMay() throws {
        let files = try XCTUnwrap(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        XCTAssertGreaterThanOrEqual(files.count, 8, "the sources were not found at \(sources.path)")
        var seen: Set<String> = []
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            for name in Self.imports(in: text) {
                seen.insert(name)
                XCTAssertFalse(Self.never.contains(name), "\(file.lastPathComponent) imports \(name), which AegisFitness must never do")
                XCTAssertTrue(Self.allowed.contains(name), "\(file.lastPathComponent) imports \(name)")
            }
            for word in Self.networkWords {
                XCTAssertFalse(text.contains(word), "\(file.lastPathComponent) uses \(word): AegisFitness makes no connection")
            }
        }
        // The check is looking at the real thing.
        XCTAssertTrue(seen.contains("HealthKit"))
        XCTAssertTrue(seen.contains("AegisTraining"))
    }
}
