import SwiftUI
import XCTest
@testable import AegisDesign

final class TextSizeTests: XCTestCase {
    private var rearranges = false

    // The tests run on a Mac, for the phone.
    override func setUp() {
        super.setUp()
        rearranges = TextSize.rearranges
        TextSize.rearranges = true
    }

    override func tearDown() {
        TextSize.rearranges = rearranges
        TextSize.follow(.large)
        TextSize.chosen = 1
        super.tearDown()
    }

    func testTheStandardSizeIsTheDesign() {
        for size in [DynamicTypeSize.xSmall, .small, .medium, .large] {
            TextSize.follow(size)
            XCTAssertEqual(TextSize.scale, 1)
            XCTAssertEqual(TextSize.scaled(13), 13)
            XCTAssertEqual(TextSize.figure(40), 40)
            XCTAssertEqual(TextSize.lines, 1)
            XCTAssertEqual(TextSize.lines(for: "Another routine"), 1)
            XCTAssertEqual(TextSize.rowPadding, 0)
            XCTAssertFalse(TextSize.stacks)
        }
    }

    func testItGrowsWithTheSystemUpToTheCeiling() {
        var before: CGFloat = 1
        for size in [DynamicTypeSize.xLarge, .xxLarge, .xxxLarge, .accessibility1] {
            TextSize.follow(size)
            XCTAssertGreaterThan(TextSize.scale, before)
            before = TextSize.scale
        }
        for size in [DynamicTypeSize.accessibility2, .accessibility3, .accessibility4, .accessibility5] {
            TextSize.follow(size)
            XCTAssertEqual(TextSize.scale, TextSize.ceiling)
        }
        XCTAssertEqual(TextSize.figure(40), 50, "the big figures grow less")
    }

    /// Aegis has a text size of its own, up to 1.75. It counts as before.
    func testTheAppsOwnChoiceIsNeverMadeSmaller() {
        TextSize.chosen = 1.75
        XCTAssertEqual(TextSize.scale, 1.75)
        XCTAssertEqual(TextSize.figure(40), 70)
        TextSize.follow(.accessibility5)
        XCTAssertEqual(TextSize.scale, 1.75)
        TextSize.chosen = 0.85
        TextSize.follow(.large)
        XCTAssertEqual(TextSize.scale, 0.85)
    }

    func testALabelTakesNoMoreLinesThanItHasWords() {
        TextSize.follow(.accessibility3)
        XCTAssertEqual(TextSize.lines(for: "Everything"), 1)
        XCTAssertEqual(TextSize.lines(for: "Just lift"), 2)
        XCTAssertEqual(TextSize.lines(for: "Ask the coach about this week"), 2)
    }

    /// Every size over the standard one that has no room for the design's rows.
    func testRowsStackFromTheThirdSizeOnAndNeverOnAMac() {
        TextSize.follow(.xLarge)
        XCTAssertFalse(TextSize.stacks)
        XCTAssertLessThan(TextSize.shrink, 1)
        for size in [DynamicTypeSize.xxLarge, .xxxLarge, .accessibility5] {
            TextSize.follow(size)
            XCTAssertTrue(TextSize.stacks)
        }
        TextSize.rearranges = false
        XCTAssertFalse(TextSize.stacks)
        XCTAssertEqual(TextSize.lines, 1)
        XCTAssertEqual(TextSize.shrink, 1)
    }

    /// A font with a bare number does not follow the text size. What has a
    /// fixed box says so here: the widgets and the Live Activity (the system
    /// gives them their size), the watch, the header's icons, the page dial,
    /// the flap board, and the focus timer's tape and rings.
    func testEveryFontOfTheScreensFollowsTheTextSize() throws {
        let fixed: Set<String> = [
            "GlanceStyle.swift", "FoodGlanceViews.swift", "RestSurfaces.swift", "PhoneHeaderIcon.swift",
            "HomePageWheelView.swift", "FlapBoardView.swift", "WatchRootView.swift",
            "FocusActivity.swift", "FocusRings.swift", "FocusTapeView.swift",
        ]
        let packages = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let font = #/\.system\(\s*size:\s*([^\n]*)/#
        var seen = 0
        for package in ["AegisShared", "AegisKit", "AegisHealth"] {
            let sources = packages.appendingPathComponent("\(package)/Sources", isDirectory: true)
            let files = try XCTUnwrap(FileManager.default.enumerator(at: sources, includingPropertiesForKeys: nil))
                .compactMap { $0 as? URL }
                .filter { $0.pathExtension == "swift" && !$0.path.contains("/AegisWatchKit/") && !fixed.contains($0.lastPathComponent) }
            XCTAssertFalse(files.isEmpty, "no sources at \(sources.path)")
            for file in files {
                let text = try String(contentsOf: file, encoding: .utf8)
                for match in text.matches(of: font) {
                    seen += 1
                    let size = match.1
                    XCTAssertTrue(
                        size.contains("scaled(") || size.contains("TextSize."),
                        "\(file.lastPathComponent): .system(size: \(size) does not follow the text size. Use Theme, FoodStyle or TrainingStyle, or scaled().")
                }
            }
        }
        XCTAssertGreaterThan(seen, 40)
    }
}
