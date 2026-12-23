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

    /// Closed and emptied: a closed window's views live on, and go on
    /// building pages (and writing their sizes) into the next test.
    private func putAway(_ window: NSWindow) {
        window.contentView = nil
        window.close()
    }

    override func tearDown() async throws {
        UserDefaults.standard.removePersistentDomain(forName: suite)
    }

    func testThePageDrawnIsTheModelsPage() throws {
        let model = try makeModel()
        let (window, scroll) = try hosted(model, width: 900)
        defer { putAway(window) }
        XCTAssertEqual(pageDrawn(scroll), 0, accuracy: 0.01)
        model.showHomePage(number: 5)
        spin(1)
        XCTAssertEqual(pageDrawn(scroll), 4, accuracy: 0.01)
        model.showHomePage(number: 7)
        spin(1)
        XCTAssertEqual(pageDrawn(scroll), 6, accuracy: 0.01)
    }

    /// The pages that are built, by the position their tiles are drawn at:
    /// a page is a vertical scroll view inside the pager's.
    private func pagesBuilt(_ scroll: NSScrollView) -> [Int] {
        guard let document = scroll.documentView else { return [] }
        let width = scroll.contentView.bounds.width
        func pages(in view: NSView) -> [Int] {
            view.subviews.flatMap { sub -> [Int] in
                if sub is NSScrollView {
                    return [Int((sub.convert(sub.bounds, to: document).minX / width).rounded())]
                }
                return pages(in: sub)
            }
        }
        return Array(Set(pages(in: document))).sorted()
    }

    /// Only the page shown and the ones a swipe can reach have their tiles.
    /// All of them did, and a home screen of a dozen pages cost a dozen.
    func testOnlyThePagesNearTheOneShownAreBuilt() throws {
        let model = try makeModel()
        let (window, scroll) = try hosted(model, width: 900)
        defer { putAway(window) }
        wait(for: "the first pages") { pagesBuilt(scroll) == [0, 1] }
        XCTAssertEqual(pagesBuilt(scroll), [0, 1])
        // A jump: the page is there at once, not after a turn past blanks.
        model.showHomePage(number: 5)
        wait(for: "the page jumped to") { pagesBuilt(scroll).contains(4) }
        XCTAssertEqual(pageDrawn(scroll), 4, accuracy: 0.01)
        wait(for: "the pages beside it") { Set(pagesBuilt(scroll)).isSuperset(of: [3, 5]) }
        XCTAssertTrue(Set(pagesBuilt(scroll)).isSuperset(of: [0, 1, 3, 4, 5]), "built \(pagesBuilt(scroll))")
        // The far ones go once no page has been turned for a while.
        wait(for: "the far pages to go") { Set(pagesBuilt(scroll)).subtracting(staying(model)) == [3, 4, 5] }
    }

    /// Runs until `met`: how long building a page takes is the machine's (the
    /// Macs that run this for GitHub are several times slower).
    private func wait(for what: String, within seconds: TimeInterval = 20, _ met: () -> Bool) {
        let end = Date().addingTimeInterval(seconds)
        while !met(), Date() < end { spin(0.05) }
        XCTAssertTrue(met(), "waited \(seconds) s for \(what)")
    }

    /// Pages that stay for what is on them: here a split-flap board that
    /// has turned, which would turn again.
    private func staying(_ model: AppModel) -> Set<Int> {
        Set(model.homeBoard.enumerated().filter { _, page in
            page.tiles.contains { SceneTree.contains(type: FlapBoardSpec.nodeType, in: $0.widget?.root ?? .null) }
        }.map(\.offset))
    }

    /// The strip named page 7 over the tiles of page 5: a pager that grew
    /// wider kept its offset, which was another page at the new width.
    func testAPagerThatChangesWidthStaysOnTheModelsPage() throws {
        let model = try makeModel()
        let (window, scroll) = try hosted(model, width: 900)
        defer { putAway(window) }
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
