import XCTest

/// Both apps link this package, and each links one Go library of its own:
/// two Go runtimes in one process are not supported. So nothing here may
/// name an app's package or a Go library.
final class PackageImportsTests: XCTestCase {
    private static let never: Set<String> = ["AegisKit", "AegisHealth", "AegisPlugins", "AegisPluginsC", "TailscaleKit"]

    private var sources: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources", isDirectory: true)
    }

    /// The modules a file names in an `import` or a `canImport`.
    static func modules(in text: String) -> [String] {
        text.split(whereSeparator: \.isNewline).flatMap { line -> [String] in
            let line = line.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("//") { return [] }
            if let at = line.range(of: "canImport(") {
                return [String(line[at.upperBound...].prefix { $0 != ")" })]
            }
            var words = line.split(separator: " ").map(String.init)
            while let first = words.first, first.hasPrefix("@") || ["public", "internal", "private", "package"].contains(first) {
                words.removeFirst()
            }
            guard words.first == "import", words.count >= 2 else { return [] }
            let kinds: Set<String> = ["struct", "class", "enum", "protocol", "typealias", "func", "let", "var"]
            let name = kinds.contains(words[1]) && words.count >= 3 ? words[2] : words[1]
            return name.split(separator: ".").first.map { [String($0)] } ?? []
        }
    }

    func testTheSourcesNeverNameTheOthers() throws {
        let files = try XCTUnwrap(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
            .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
        XCTAssertGreaterThan(files.count, 150, "the sources were not found at \(sources.path)")
        for file in files {
            for name in Self.modules(in: try String(contentsOf: file, encoding: .utf8)) {
                XCTAssertFalse(Self.never.contains(name), "\(file.lastPathComponent) names \(name)")
            }
        }
    }

    func testTheManifestDoesNotLinkTheOthers() throws {
        let manifest = try String(contentsOf: sources.deletingLastPathComponent().appendingPathComponent("Package.swift"), encoding: .utf8)
        let code = manifest.split(whereSeparator: \.isNewline).filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }.joined(separator: "\n")
        for name in Self.never {
            XCTAssertFalse(code.contains("\"\(name)\"") || code.contains("/\(name)"), "Package.swift names \(name)")
        }
    }
}
