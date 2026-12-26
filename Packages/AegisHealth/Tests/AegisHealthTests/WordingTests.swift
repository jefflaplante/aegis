import XCTest

/// Aegis Health has no server, so nothing it says names one, nor the
/// assistant of the other app. (What the shared screens say here is
/// `HostApp`'s and `syncInApp`/`inApp`'s; what the tiles say, Go's
/// words_test.go.)
final class WordingTests: XCTestCase {
    func testNoTextOfThisAppNamesAServerOrTheOtherApp() throws {
        let sources = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Sources/AegisHealth")
        let literal = try NSRegularExpression(pattern: #""(?:[^"\\]|\\.)*""#)
        let foreign = try NSRegularExpression(
            pattern: #"gateway|server|conduit|jules|standalone|assistant|tailnet"#, options: .caseInsensitive)
        var found: [String] = []
        for file in try FileManager.default.contentsOfDirectory(at: sources, includingPropertiesForKeys: nil)
        where file.pathExtension == "swift" {
            for line in try String(contentsOf: file, encoding: .utf8).split(separator: "\n") {
                guard !line.drop(while: { $0 == " " }).hasPrefix("//") else { continue }
                let text = String(line)
                for match in literal.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                    let words = String(text[Range(match.range, in: text)!])
                        .replacingOccurrences(of: "o server", with: "") // "No account and no server."
                    if foreign.firstMatch(in: words, range: NSRange(words.startIndex..., in: words)) != nil {
                        found.append("\(file.lastPathComponent): \(words)")
                    }
                }
            }
        }
        XCTAssertEqual(found, [])
    }
}
