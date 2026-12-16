#if canImport(AppKit)
import AegisCore
import AppKit
import SwiftUI
import XCTest
@testable import AegisKit

/// The home pager and the model's page in view: the page drawn is the page
/// the strip names.
@MainActor
final class HomePagerTests: XCTestCase {
    private struct Host: View {
        @ObservedObject var model: AppModel
        var body: some View { HomeView(model: model).equatable() }
    }

    private var suite = ""

    private func makeModel() throws -> AppModel {
        _ = NSApplication.shared
        suite = "aegis.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        var settings = AppSettings()
        settings.voice.output = .off
        let store = SettingsStore(defaults: defaults)
        store.save(settings)
        let model = AppModel(store: store, token: nil)
        model.loadDemo()
        return model
    }

    private func pagerScroll(in view: NSView) -> NSScrollView? {
        if let scroll = view as? NSScrollView, let doc = scroll.documentView,
           doc.frame.width > scroll.contentView.bounds.width * 1.5 { return scroll }
        for sub in view.subviews { if let found = pagerScroll(in: sub) { return found } }
        return nil
    }

    private func pageDrawn(_ scroll: NSScrollView) -> Double {
        Double(scroll.contentView.bounds.origin.x / scroll.contentView.bounds.width)
    }

    private func spin(_ seconds: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    private func hosted(_ model: AppModel, width: CGFloat) throws -> (NSWindow, NSScrollView) {
        let host = NSHostingView(rootView: Host(model: model).environment(\.colorScheme, .dark))
        host.frame = CGRect(x: 0, y: 0, width: width, height: 700)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
        host.layoutSubtreeIfNeeded()
        spin(1)
        return (window, try XCTUnwrap(pagerScroll(in: host)))
    }

    override func tearDown() async throws {
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    func testThePageDrawnIsTheModelsPage() throws {
        let model = try makeModel()
        let (window, scroll) = try hosted(model, width: 900)
        defer { window.close() }
        XCTAssertEqual(pageDrawn(scroll), 0, accuracy: 0.01)
        model.showHomePage(number: 5)
        spin(1)
        XCTAssertEqual(pageDrawn(scroll), 4, accuracy: 0.01)
        model.showHomePage(number: 7)
        spin(1)
        XCTAssertEqual(pageDrawn(scroll), 6, accuracy: 0.01)
    }

    /// The strip named page 7 over the tiles of page 5: a pager that grew
    /// wider kept its offset, which was another page at the new width.
    func testAPagerThatChangesWidthStaysOnTheModelsPage() throws {
        let model = try makeModel()
        let (window, scroll) = try hosted(model, width: 900)
        defer { window.close() }
        model.showHomePage(number: 7)
        spin(1)
        let page = model.homePageInView.id
        for width in [1300.0, 700.0, 1000.0] {
            window.setContentSize(CGSize(width: width, height: 700))
            spin(1)
            XCTAssertEqual(pageDrawn(scroll), 6, accuracy: 0.01, "at width \(width)")
            XCTAssertEqual(model.homePageInView.id, page, "at width \(width)")
        }
        // The strip and the keys still move it afterwards.
        model.showHomePage(number: 2)
        spin(1)
        XCTAssertEqual(pageDrawn(scroll), 1, accuracy: 0.01)
    }
}
#endif
