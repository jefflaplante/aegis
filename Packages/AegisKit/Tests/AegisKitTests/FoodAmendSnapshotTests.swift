#if os(macOS)
import AegisDesign
import AppKit
import SwiftUI
import XCTest
@testable import AegisFood

/// The ways into an earlier day of the food log, rendered to PNG files
/// for review when AEGIS_SNAPSHOT_DIR names a directory: the Earlier days
/// calendar, a past day with its arrows and Add to this day, and the log
/// sheet adding to that day.
final class FoodAmendSnapshotTests: XCTestCase {
    @MainActor
    func testRenderAmendScreens() throws {
        guard let directory = ProcessInfo.processInfo.environment["AEGIS_SNAPSHOT_DIR"], !directory.isEmpty else {
            throw XCTSkip("Set AEGIS_SNAPSHOT_DIR to render the food log's earlier days.")
        }
        let out = URL(fileURLWithPath: directory, isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let size = CGSize(width: 393, height: 852)

        try writeHosted(FoodLogSheet(model: FoodModel.standard(demo: true), route: .days), size: size, to: out.appendingPathComponent("food-earlier-days.png"))

        let model = FoodModel.standard(demo: true)
        let yesterday = FoodTime.addDays(model.today, -1)
        try writeHosted(
            NavigationStack { FoodDayView(model: model, day: yesterday) }.preferredColorScheme(.dark), size: size,
            to: out.appendingPathComponent("food-past-day.png"))

        let amending = FoodModel.standard(demo: true)
        let sheet = FoodLogSheet(model: amending, route: .amend)
        if let meal = amending.snapshot.meals.first { amending.add(Plate.plateItem(meal, foods: amending.snapshot.foods)) }
        try writeHosted(sheet, size: size, to: out.appendingPathComponent("food-adding-to-yesterday.png"))
    }

    @MainActor
    private func writeHosted<Content: View>(_ view: Content, size: CGSize, to url: URL) throws {
        let host = NSHostingView(rootView: view.environment(\.colorScheme, .dark))
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(1.5))
        let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        try data.write(to: url)
    }
}
#endif
