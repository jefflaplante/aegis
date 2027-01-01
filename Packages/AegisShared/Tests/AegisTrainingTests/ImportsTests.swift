import XCTest

/// AegisTraining stands on AegisAnatomy, AegisCore, AegisDesign and GRDB and nothing
/// else of ours: it must build for the watch, and it must never reach the
/// gateway. This reads every source file of the target and fails on any
/// other import.
final class ImportsTests: XCTestCase {
    /// Apple's frameworks the target may use, and the four modules.
    private static let allowed: Set<String> = [
        "Foundation", "SwiftUI", "Combine", "CryptoKit", "Charts", "ActivityKit", "WidgetKit", "UserNotifications", "UIKit", "AppKit",
        "WatchKit", "os", "OSLog", "UniformTypeIdentifiers",
        "AegisAnatomy", "AegisCore", "AegisDesign", "GRDB",
    ]

    private var sources: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/AegisTraining", isDirectory: true)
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
        @_exported public import SwiftUI
        // import Nothing
        let important = 1
        """
        XCTAssertEqual(Self.imports(in: text), ["Foundation", "AegisKit", "GRDB", "SwiftUI"])
    }

    func testAegisTrainingImportsOnlyWhatItMay() throws {
        let files = try XCTUnwrap(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        XCTAssertGreaterThan(files.count, 10, "the sources were not found at \(sources.path)")
        var seen: Set<String> = []
        for file in files {
            for name in Self.imports(in: try String(contentsOf: file, encoding: .utf8)) {
                seen.insert(name)
                XCTAssertTrue(
                    Self.allowed.contains(name),
                    "\(file.lastPathComponent) imports \(name). AegisTraining may import AegisAnatomy, AegisCore, AegisDesign, GRDB and Apple's frameworks only.")
                XCTAssertNotEqual(name, "AegisKit", "\(file.lastPathComponent) imports AegisKit")
            }
        }
        // The check is looking at the real thing.
        XCTAssertTrue(seen.contains("GRDB"))
        XCTAssertTrue(seen.contains("AegisDesign"))
    }
}
