#if os(macOS)
@testable import AegisCore
import AegisDesign
@testable import AegisScene
import AppKit
import SwiftUI
import XCTest
@testable import AegisKit

/// A row's details open in a sheet sized to the window, and follow the
/// window when it is resized. With AEGIS_SNAPSHOT_DIR set, what is on
/// screen is also written there.
@MainActor
final class DetailSheetTests: XCTestCase {
    private struct Host: View {
        let item: ListItem
        @State var shown = true

        var body: some View {
            Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
                .sheet(isPresented: $shown) {
                    ListDetailSheet(item: item, pending: nil, actions: [], run: { _ in }, close: {})
                }
                .modifier(WindowRoomReader())
        }
    }

    private var window: NSWindow?

    override func tearDown() async throws {
        await MainActor.run {
            if let window, let sheet = window.attachedSheet { window.endSheet(sheet) }
            window?.orderOut(nil)
            window = nil
        }
    }

    private func settle(_ seconds: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    private func open(_ item: ListItem, in size: CGSize) throws -> NSWindow {
        let window = NSWindow(
            contentRect: CGRect(origin: .zero, size: size), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.alphaValue = 0
        window.contentView = NSHostingView(rootView: Host(item: item))
        window.setContentSize(size)
        window.orderFront(nil)
        self.window = window
        let end = Date().addingTimeInterval(5)
        while window.attachedSheet == nil, Date() < end { settle(0.02) }
        let sheet = try XCTUnwrap(window.attachedSheet, "the sheet did not open")
        sheet.alphaValue = 0
        settle(0.6)
        return sheet
    }

    private func snapshot(_ sheet: NSWindow, _ name: String) throws {
        guard let directory = ProcessInfo.processInfo.environment["AEGIS_SNAPSHOT_DIR"], !directory.isEmpty,
              let view = sheet.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        let out = URL(fileURLWithPath: directory, isDirectory: true)
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        try rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent(name))
    }

    /// The article of the demo's reading list.
    private func article() throws -> ListItem {
        let tile = try XCTUnwrap(DemoContent.home(now: Date()).widgets?.first { $0.id == "reading" })
        return try XCTUnwrap(ListSpec(try XCTUnwrap(SceneNode(tile.root))).items.first { $0.id == "r4" })
    }

    func testAnArticleIsSizedToTheWindowAndFollowsIt() throws {
        let item = try article()
        let sheet = try open(item, in: CGSize(width: 1100, height: 700))
        func check(_ size: CGSize, line: UInt = #line) {
            let most = DetailSheetSize.fitted(in: size), got = sheet.contentLayoutRect.size
            XCTAssertEqual(got.width, most.width, line: line)
            XCTAssertLessThanOrEqual(got.height, most.height, line: line)
            XCTAssertGreaterThan(got.height, most.height / 2, line: line)
        }
        check(CGSize(width: 1100, height: 700))
        try snapshot(sheet, "details-article.png")
        window?.setContentSize(CGSize(width: 800, height: 640))
        settle(0.8)
        check(CGSize(width: 800, height: 640))
    }

    func testARowWithLittleToSayGetsAShortSheet() throws {
        var item = try article()
        item.detail = "Moved to Friday."
        let window = CGSize(width: 1100, height: 700)
        let sheet = try open(item, in: window)
        XCTAssertEqual(sheet.contentLayoutRect.width, DetailSheetSize.fitted(in: window).width)
        XCTAssertLessThan(sheet.contentLayoutRect.height, 350)
        try snapshot(sheet, "details-short.png")
    }

    /// A plugin's sheet over the window, long and short, as pictures.
    func testRenderPluginSheets() throws {
        guard let directory = ProcessInfo.processInfo.environment["AEGIS_SNAPSHOT_DIR"], !directory.isEmpty else {
            throw XCTSkip("Set AEGIS_SNAPSHOT_DIR to render plugin sheets.")
        }
        defer { TextSize.chosen = 1 }
        for (name, text) in [("mail", 1), ("short", 1), ("recipe", 1), ("recipe", 1.5), ("cook", 1)] as [(String, CGFloat)] {
            let model = AppModel()
            // After the model, which sets the size the app was left at.
            TextSize.chosen = text
            model.loadDemo()
            model.openDemoSheet(name)
            XCTAssertNotNil(model.sheetWidget(model.openSheet?.sheetID))
            let window = NSWindow(
                contentRect: CGRect(x: 0, y: 0, width: 1320, height: 820), styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.alphaValue = 0
            window.contentView = NSHostingView(rootView: PluginSheetView(model: model).modifier(WindowRoomReader()).background(Backdrop()))
            window.orderFront(nil)
            self.window = window
            settle(1.5)
            try snapshot(window, "plugin-sheet-\(name)\(text == 1 ? "" : "-large-text").png")
            window.orderOut(nil)
        }
    }
}
#endif
