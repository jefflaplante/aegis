#if os(macOS)
@testable import AegisScene
import AppKit
@testable import AegisDesign
import AegisFocus
import SwiftUI
import XCTest
@testable import AegisCore
@testable import AegisKit

/// The phone's header fits the screen whatever its badges say: wider, it
/// pushes the page and the gear off the right edge.
@MainActor
final class PhoneHeaderTests: XCTestCase {
    /// The page's margin on a phone, each side.
    private static let margin: CGFloat = 14
    /// An iPhone SE with Display Zoom and an iPad's narrowest window, an
    /// iPhone SE, a 17, a Pro Max, and a wider iPad window.
    private static let screens: [CGFloat] = [320, 375, 402, 440, 507]

    private static let states: [ConnectionState] = [
        .online, .connecting, .idle,
        .retrying(reason: "Gateway is not answering."),
        .retrying(reason: "Network is offline."),
        .failed(reason: "The gateway rejected the token."),
        .failed(reason: "The gateway refused this device (403). Check the token's role and the tailnet allow-list."),
        .failed(reason: "Refusing to send the token over plain HTTP outside the tailnet. Use https, or turn the tailnet on."),
    ]

    private static let others: [[PhoneBadge]] = [
        [],
        [PhoneBadge(id: "tailnet", label: "Tailnet", color: Theme.accent, opens: .tailnet)],
        [PhoneBadge(id: "member", label: "Bartholomew-Alexander", color: Theme.info),
         PhoneBadge(id: "tailnet", label: "Tailnet needs approval", short: "Approve tailnet", color: Theme.warn,
                    pulsing: true, opens: .tailnet)],
    ]

    private final class Found { var row = CGRect.zero; var icons = CGRect.zero }

    private func row(
        _ badges: [PhoneBadge], name: String, focus: FocusModel, report: @escaping (CGRect) -> Void
    ) -> some View {
        PhoneHeaderRow(
            name: name, badges: badges, presence: "Ready", presenceColor: Theme.accent, open: { _ in }
        ) {
            Color.clear.frame(width: 48, height: 48)
        } icons: {
            HStack(spacing: 0) {
                FocusHeaderIcon(focus: focus, open: false, width: InterfaceView.phoneIconWidth) {}
                PhoneHeaderIcon(symbol: "dumbbell.fill", label: "Training", width: InterfaceView.phoneIconWidth) {}
                PhoneHeaderIcon(symbol: "bolt.fill", label: "Activity", width: InterfaceView.phoneIconWidth) {}
                PhoneHeaderIcon(symbol: "gearshape.fill", label: "Config", width: InterfaceView.phoneIconWidth) {}
            }
            .background(GeometryReader { proxy in
                let _ = report(proxy.frame(in: .global))
                Color.clear
            })
            .padding(.trailing, -8)
        }
    }

    private func layOut(
        _ badges: [PhoneBadge], name: String, screen: CGFloat, focus given: FocusModel? = nil
    ) -> Found {
        let focus = given ?? FocusModel(store: FocusStore(defaults: nil))
        let found = Found()
        func report(_ keep: @escaping (CGRect) -> Void) -> some View {
            GeometryReader { proxy in
                let _ = keep(proxy.frame(in: .global))
                Color.clear
            }
        }
        let row = row(badges, name: name, focus: focus) { found.icons = $0 }
        .background(report { found.row = $0 })
        .padding(.horizontal, Self.margin)
        .frame(width: screen, height: 300, alignment: .topLeading)
        let host = NSHostingView(rootView: row)
        host.frame = CGRect(x: 0, y: 0, width: screen, height: 300)
        host.layoutSubtreeIfNeeded()
        return found
    }

    func testTheHeaderAndItsGearStayOnTheScreen() {
        let was = Theme.textScale
        defer { Theme.textScale = was }
        for scale in [TextScale.standard, TextScale.steps.last!] {
            Theme.textScale = scale
            for screen in Self.screens {
                for state in Self.states {
                    for other in Self.others {
                        let badges = other.filter { $0.id == "member" } + [.gateway(state)] + other.filter { $0.id != "member" }
                        for name in ["Aegis", "Household Assistant"] {
                            let found = layOut(badges, name: name, screen: screen)
                            let at = "\(badges.map(\.label)), \(name), \(Int(screen)) pt at \(scale)"
                            XCTAssertGreaterThan(found.row.width, 0, at)
                            XCTAssertLessThanOrEqual(found.row.width, screen - 2 * Self.margin + 0.5, at)
                            XCTAssertEqual(found.icons.width, 160, accuracy: 0.5, at)
                            XCTAssertLessThanOrEqual(found.icons.maxX, screen - Self.margin + 8.5, at)
                        }
                    }
                }
            }
        }
    }

    /// The largest text size of the iPhone, on every screen.
    func testTheHeaderFitsTheLargestSystemText() {
        let was = TextSize.rearranges
        defer { TextSize.rearranges = was; TextSize.follow(.large) }
        TextSize.rearranges = true
        TextSize.follow(.accessibility5)
        for screen in Self.screens {
            for state in Self.states {
                let found = layOut([.gateway(state)], name: "Household Assistant", screen: screen)
                XCTAssertLessThanOrEqual(found.row.width, screen - 2 * Self.margin + 0.5, "\(screen)")
                XCTAssertEqual(found.icons.width, 160, accuracy: 0.5, "\(screen)")
                XCTAssertLessThanOrEqual(found.icons.maxX, screen - Self.margin + 8.5, "\(screen)")
            }
        }
    }

    /// Online on the tailnet, as most days are: the two badges stand beside
    /// each other and the header is as low as with one of them. (A 375 pt
    /// phone has no room for both.)
    func testTheTwoUsualBadgesShareARow() {
        let tailnet = PhoneBadge(id: "tailnet", label: "Tailnet", color: Theme.accent, opens: .tailnet)
        for screen: CGFloat in [390, 393, 402, 420, 430, 440] {
            let one = layOut([.gateway(.online)], name: "Aegis", screen: screen)
            let two = layOut([.gateway(.online), tailnet], name: "Aegis", screen: screen)
            XCTAssertEqual(two.row.height, one.row.height, accuracy: 0.5, "\(screen)")
        }
    }

    /// PNG files of the header (AEGIS_SNAPSHOT_DIR).
    func testRenderTheHeader() throws {
        guard let directory = ProcessInfo.processInfo.environment["AEGIS_SNAPSHOT_DIR"], !directory.isEmpty else {
            throw XCTSkip("Set AEGIS_SNAPSHOT_DIR to render the header.")
        }
        let was = TextSize.rearranges
        defer { TextSize.rearranges = was; TextSize.follow(.large) }
        TextSize.rearranges = true
        for (name, size) in [("default", DynamicTypeSize.large), ("largest", .accessibility5)] {
            TextSize.follow(size)
            for screen in [390.0, 402.0, 440.0] {
                let both = row([.gateway(.online), PhoneBadge(id: "tailnet", label: "Tailnet", color: Theme.accent, opens: .tailnet)],
                               name: "Aegis", focus: FocusModel(store: FocusStore(defaults: nil)), report: { _ in })
                    .padding(.horizontal, Self.margin).padding(.vertical, 8)
                    .frame(width: screen).background(Theme.void)
                try FocusTimerUITests.write(both, to: URL(fileURLWithPath: directory)
                    .appendingPathComponent("header-both-\(Int(screen))-\(name).png"))
            }
            for screen in [320.0, 402.0] {
                for state in ["ready", "running", "paused", "done"] {
                    let focus = FocusModel(store: FocusStore(defaults: nil))
                    focus.show(FocusDemo.parse(["--demo", "--demo-focus=\(state)"])!.timer(settings: focus.settings, now: Date()))
                    let view = row([.gateway(.online)], name: "Aegis", focus: focus, report: { _ in })
                        .padding(.horizontal, Self.margin).padding(.vertical, 8)
                        .frame(width: screen).background(Theme.void)
                    try FocusTimerUITests.write(view, to: URL(fileURLWithPath: directory)
                        .appendingPathComponent("header-\(Int(screen))-\(name)-\(state).png"))
                }
            }
        }
    }

    /// The timer's icon is as wide with a run in it, long or short.
    func testTheHeaderStandsStillWhateverTheTimerDoes() {
        for state in ["ready", "running", "paused", "break", "done"] {
            let focus = FocusModel(store: FocusStore(defaults: nil))
            var settings = focus.settings
            settings.focusMinutes = 180
            focus.update(settings)
            focus.show(FocusDemo.parse(["--demo", "--demo-focus=\(state)"])!.timer(settings: settings, now: Date()))
            let found = layOut([.gateway(.online)], name: "Aegis", screen: 320, focus: focus)
            XCTAssertEqual(found.icons.width, 160, accuracy: 0.5, state)
            XCTAssertLessThanOrEqual(found.row.width, 320 - 2 * Self.margin + 0.5, state)
        }
    }

    /// Shortened, a badge still has the whole message for VoiceOver.
    func testAReasonIsKeptWholeBesideItsShortWord() {
        let reason = "Gateway is not answering."
        let retrying = PhoneBadge.gateway(.retrying(reason: reason))
        XCTAssertEqual(retrying.label, reason)
        XCTAssertEqual(retrying.short, "Offline")
        let failed = PhoneBadge.gateway(.failed(reason: reason))
        XCTAssertEqual(failed.label, reason)
        XCTAssertEqual(failed.short, "Not connected")
    }
}
#endif
