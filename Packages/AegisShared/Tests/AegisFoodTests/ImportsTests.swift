import XCTest

/// AegisFood stands on AegisCore, AegisDesign and GRDB and nothing else
/// of ours: it reaches the gateway only through a protocol the app fills
/// in, and it never reads Apple Health itself. This reads every source
/// file of the target and fails on any other import.
final class ImportsTests: XCTestCase {
    private static let allowed: Set<String> = [
        "Foundation", "SwiftUI", "Combine", "Charts", "UserNotifications", "UIKit", "AppKit", "VisionKit", "AVFoundation", "WidgetKit", "os",
        "OSLog", "Vision", "PhotosUI", "ImageIO", "CoreGraphics",
        "AegisCore", "AegisDesign", "GRDB",
    ]

    private static let never: Set<String> = ["AegisKit", "AegisTraining", "HealthKit"]

    private var sources: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/AegisFood", isDirectory: true)
    }

    static func imports(in text: String) -> [String] {
        text.split(whereSeparator: \.isNewline).compactMap { line -> String? in
            var words = line.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
            // "@testable import X", "@_exported import X", "public import X".
            while let first = words.first, first.hasPrefix("@") || ["public", "internal", "private", "package"].contains(first) {
                words.removeFirst()
            }
            guard words.first == "import", words.count >= 2 else { return nil }
            // "import struct Foundation.Date": the module is before the dot.
            let kinds: Set<String> = ["struct", "class", "enum", "protocol", "typealias", "func", "let", "var"]
            let name = kinds.contains(words[1]) && words.count >= 3 ? words[2] : words[1]
            return name.split(separator: ".").first.map(String.init)
        }
    }

    func testTheParserSeesEveryFormOfImport() {
        let text = """
        import Foundation
        @testable import AegisKit
          import struct GRDB.Row
        @_exported public import HealthKit
        // import Nothing
        let important = 1
        """
        XCTAssertEqual(Self.imports(in: text), ["Foundation", "AegisKit", "GRDB", "HealthKit"])
    }

    func testAegisFoodImportsOnlyWhatItMay() throws {
        let files = try XCTUnwrap(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        XCTAssertGreaterThanOrEqual(files.count, 7, "the sources were not found at \(sources.path)")
        var seen: Set<String> = []
        for file in files {
            for name in Self.imports(in: try String(contentsOf: file, encoding: .utf8)) {
                seen.insert(name)
                XCTAssertFalse(Self.never.contains(name), "\(file.lastPathComponent) imports \(name), which AegisFood must never do")
                XCTAssertTrue(
                    Self.allowed.contains(name),
                    "\(file.lastPathComponent) imports \(name). AegisFood may import AegisCore, AegisDesign, GRDB and Apple's frameworks only.")
            }
        }
        // The check is looking at the real thing.
        XCTAssertTrue(seen.contains("GRDB"))
        XCTAssertTrue(seen.contains("UserNotifications"))
    }
}
