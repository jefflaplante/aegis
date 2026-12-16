import XCTest
@testable import AegisCore

/// `surface.media.v1`: the slider, the playhead and the round buttons, as
/// the wire contract has them.
final class MediaSceneTests: XCTestCase {
    private func node(_ json: String) throws -> SceneNode {
        try XCTUnwrap(SceneNode(try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))))
    }

    private func object(_ frame: some Encodable) throws -> [String: JSONValue] {
        try XCTUnwrap(JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(frame)).objectValue)
    }

    func testTheCapabilityIsDeclaredForOwnersAndMembers() {
        XCTAssertEqual(Capability.surfaceMediaV1, "surface.media.v1")
        XCTAssertTrue(Capability.declared.contains(Capability.surfaceMediaV1))
        let member = MemberAccess(principal: PrincipalInfo(id: "m_x", kind: "member"), features: GatewayFeatures())
        XCTAssertTrue(member.isMember)
        XCTAssertTrue(member.capabilities().contains(Capability.surfaceMediaV1))
    }

    // MARK: Slider

    func testASliderIsReadWithItsDefaults() throws {
        let full = try XCTUnwrap(SliderSpec(try node(#"""
        {"type": "slider", "id": "vol-kitchen", "label": "Kitchen volume",
         "value": 34, "min": 0, "max": 100, "step": 1, "tone": "accent",
         "plugin": {"tool": "volume", "args": {"room": "Kitchen", "level": "{{input.value}}"}}}
        """#)))
        XCTAssertEqual(full.id, "vol-kitchen")
        XCTAssertEqual(full.label, "Kitchen volume")
        XCTAssertEqual(full.value, 34)
        XCTAssertEqual(full.min, 0)
        XCTAssertEqual(full.max, 100)
        XCTAssertEqual(full.step, 1)
        XCTAssertEqual(full.tone, .accent)
        XCTAssertTrue(full.sends)
        XCTAssertEqual(full.text(34), "34")

        let bare = try XCTUnwrap(SliderSpec(try node(#"{"type": "slider", "id": "s", "value": 250}"#)))
        XCTAssertEqual([bare.min, bare.max, bare.step], [0, 100, 1])
        XCTAssertEqual(bare.value, 100, "a value outside the range is drawn at its end")
        XCTAssertNil(bare.label)
        XCTAssertNil(bare.tone)
        XCTAssertFalse(bare.sends, "no plugin call: drawn, not dragged")
    }

    func testASliderThatCannotBeAddressedOrHasNoValueIsNotDrawn() throws {
        XCTAssertNil(SliderSpec(try node(#"{"type": "slider", "value": 3}"#)), "no id")
        XCTAssertNil(SliderSpec(try node(#"{"type": "slider", "id": ""}"#)))
        XCTAssertNil(SliderSpec(try node(#"{"type": "slider", "id": "s"}"#)), "no value")
        XCTAssertNil(SliderSpec(try node(#"{"type": "slider", "id": "s", "value": "3"}"#)))
        XCTAssertNil(SliderSpec(try node(#"{"type": "gauge", "id": "s", "value": 3}"#)))
    }

    func testASliderWithABadRangeOrStepStillWorks() throws {
        let spec = try XCTUnwrap(SliderSpec(try node(
            #"{"type": "slider", "id": "s", "value": 5, "min": 10, "max": 10, "step": 0}"#)))
        XCTAssertGreaterThan(spec.max, spec.min)
        XCTAssertEqual(spec.step, 1)
        XCTAssertEqual(spec.value, 10)
    }

    func testAPlaceOnTheLineIsAValueOnAStepWithinTheRange() throws {
        let volume = try XCTUnwrap(SliderSpec(try node(#"{"type": "slider", "id": "s", "value": 34}"#)))
        XCTAssertEqual(volume.fraction(of: 34), 0.34, accuracy: 1e-9)
        XCTAssertEqual(volume.value(at: 0.414), 41)
        XCTAssertEqual(volume.value(at: -0.2), 0)
        XCTAssertEqual(volume.value(at: 7), 100)
        XCTAssertEqual(volume.snapped(.nan), 0)

        let fives = try XCTUnwrap(SliderSpec(try node(
            #"{"type": "slider", "id": "s", "value": 20, "min": 10, "max": 32, "step": 5}"#)))
        XCTAssertEqual(fives.value(at: 0.5), 20, "21 is nearest the step at 20, counted from min")
        XCTAssertEqual(fives.value(at: 1), 30, "the last step inside the range, never past its end")
        XCTAssertEqual(fives.fraction(of: 21), 0.5, accuracy: 1e-9)

        let tenths = try XCTUnwrap(SliderSpec(try node(
            #"{"type": "slider", "id": "s", "value": 0.3, "min": 0, "max": 1, "step": 0.1}"#)))
        XCTAssertEqual(tenths.value(at: 0.72), 0.7)
        XCTAssertEqual(tenths.text(0.7), "0.7")
    }

    /// VoiceOver's up and down move as far as the legacy form's + and −.
    func testAssistiveStepsAreATwentiethOfTheRangeOnAStep() throws {
        let volume = try XCTUnwrap(SliderSpec(try node(#"{"type": "slider", "id": "s", "value": 34}"#)))
        XCTAssertEqual(volume.bigStep, 5)
        XCTAssertEqual(volume.stepped(from: 34, up: true), 39)
        XCTAssertEqual(volume.stepped(from: 3, up: false), 0)
        XCTAssertEqual(volume.stepped(from: 98, up: true), 100)
        let short = try XCTUnwrap(SliderSpec(try node(
            #"{"type": "slider", "id": "s", "value": 2, "min": 0, "max": 8, "step": 2}"#)))
        XCTAssertEqual(short.bigStep, 2, "never less than one step")
    }

    func testTheSliderFrameIsTheContracts() throws {
        let frame = SurfaceSliderOut(widgetID: "plugin.spot.now", nodeID: "vol-kitchen", value: 41, requestID: "sld_1")
        let sent = try object(frame)
        XCTAssertEqual(sent, [
            "type": .string("surface_slider"), "widget_id": .string("plugin.spot.now"),
            "node_id": .string("vol-kitchen"), "value": .number(41), "request_id": .string("sld_1"),
        ])
        // The value goes as a JSON number, whole when it is whole.
        let text = String(decoding: try JSONEncoder().encode(frame), as: UTF8.self)
        XCTAssertTrue(text.contains(#""value":41"#), text)
        XCTAssertFalse(text.contains("41.0"), text)
    }

    /// A slider waits for its answer where a plugin's button does, under
    /// its node id: the ack's `action_id` is that id.
    func testASliderWaitsLikeAButton() throws {
        var buttons = PluginButtons()
        let now = Date()
        XCTAssertTrue(buttons.begin(requestID: "sld_1", widgetID: "plugin.spot.now", actionID: "vol-kitchen", now: now))
        XCTAssertFalse(buttons.begin(requestID: "sld_2", widgetID: "plugin.spot.now", actionID: "vol-kitchen", now: now))
        XCTAssertTrue(buttons.isBusy(widgetID: "plugin.spot.now", actionID: "vol-kitchen"))
        let frame = try WireCodec.decode(Data(
            #"{"type":"surface_ack","ok":true,"request_id":"sld_1","action_id":"vol-kitchen","widget_id":"plugin.spot.now"}"#.utf8))
        guard case .surfaceAck(let ack) = frame else { return XCTFail("not an ack") }
        XCTAssertEqual(buttons.finish(requestID: ack.requestID)?.actionID, "vol-kitchen")
        XCTAssertFalse(buttons.isBusy(widgetID: "plugin.spot.now", actionID: "vol-kitchen"))
    }

    // MARK: Playhead

    private let asOf = ISO8601DateFormatter().date(from: "2026-12-16T03:10:00Z")!

    private func playhead(position: Double = 108_000, duration: Double = 235_000, playing: Bool = true) -> Playhead {
        Playhead(positionMs: position, durationMs: duration, playing: playing, asOf: asOf)
    }

    func testAPlayheadIsReadFromProgress() throws {
        let read = try XCTUnwrap(Playhead(try node(#"""
        {"type": "progress", "value": 0.46,
         "playhead": {"position_ms": 108000, "duration_ms": 235000, "playing": true,
                      "as_of": "2026-12-16T03:10:00Z"}}
        """#)))
        XCTAssertEqual(read, playhead())
        XCTAssertEqual(read.elapsed(at: asOf), "1:48")
        XCTAssertEqual(read.remaining(at: asOf), "\u{2212}2:07")
        XCTAssertEqual(read.fraction(at: asOf), 108.0 / 235.0, accuracy: 1e-9)
        // Fractional seconds in `as_of` are read too.
        XCTAssertNotNil(Playhead(try node(
            #"{"type": "progress", "value": 0, "playhead": {"position_ms": 0, "duration_ms": 1, "playing": false, "as_of": "2026-12-16T03:10:00.250Z"}}"#)))
    }

    /// Without a playhead, or with one that cannot be read, the bar is the
    /// still one drawn from `value`.
    func testProgressWithoutAUsablePlayheadHasNone() throws {
        XCTAssertNil(Playhead(try node(#"{"type": "progress", "value": 0.46}"#)))
        for broken in [
            #"{"duration_ms": 235000, "playing": true, "as_of": "2026-12-16T03:10:00Z"}"#,
            #"{"position_ms": 1, "playing": true, "as_of": "2026-12-16T03:10:00Z"}"#,
            #"{"position_ms": 1, "duration_ms": 2, "as_of": "2026-12-16T03:10:00Z"}"#,
            #"{"position_ms": 1, "duration_ms": 2, "playing": true}"#,
            #"{"position_ms": 1, "duration_ms": 2, "playing": true, "as_of": "yesterday"}"#,
            #"{"position_ms": -5, "duration_ms": 2, "playing": true, "as_of": "2026-12-16T03:10:00Z"}"#,
            #"{"position_ms": 1, "duration_ms": 2, "playing": "yes", "as_of": "2026-12-16T03:10:00Z"}"#,
        ] {
            XCTAssertNil(Playhead(try node(#"{"type": "progress", "value": 0.4, "playhead": \#(broken)}"#)), broken)
        }
        // Only `progress` carries one.
        XCTAssertNil(Playhead(try node(
            #"{"type": "gauge", "playhead": {"position_ms": 1, "duration_ms": 2, "playing": true, "as_of": "2026-12-16T03:10:00Z"}}"#)))
    }

    func testAPlayingTrackAdvancesWithTheClock() {
        let head = playhead()
        XCTAssertEqual(head.position(at: asOf), 108_000)
        XCTAssertEqual(head.position(at: asOf.addingTimeInterval(12)), 120_000)
        XCTAssertEqual(head.elapsed(at: asOf.addingTimeInterval(12)), "2:00")
        XCTAssertEqual(head.remaining(at: asOf.addingTimeInterval(12)), "\u{2212}1:55")
        XCTAssertEqual(head.position(at: asOf.addingTimeInterval(0.4)), 108_400, accuracy: 0.01)
        XCTAssertTrue(head.moving(at: asOf))
    }

    func testThePositionStopsAtTheEnd() {
        let head = playhead()
        let late = asOf.addingTimeInterval(3600)
        XCTAssertEqual(head.position(at: late), 235_000)
        XCTAssertEqual(head.fraction(at: late), 1)
        XCTAssertEqual(head.elapsed(at: late), "3:55")
        XCTAssertEqual(head.remaining(at: late), "\u{2212}0:00")
        XCTAssertFalse(head.moving(at: late))
    }

    func testAPausedTrackStaysWhereItIs() {
        let head = playhead(playing: false)
        XCTAssertEqual(head.position(at: asOf.addingTimeInterval(500)), 108_000)
        XCTAssertEqual(head.elapsed(at: asOf.addingTimeInterval(500)), "1:48")
        XCTAssertFalse(head.moving(at: asOf))
    }

    /// A device whose clock is behind the gateway's sees `as_of` ahead of
    /// now: that is no time gone by, never a step back.
    func testAnAsOfInTheFutureCountsAsNow() {
        let head = playhead()
        XCTAssertEqual(head.position(at: asOf.addingTimeInterval(-90)), 108_000)
        XCTAssertEqual(head.position(at: asOf.addingTimeInterval(-0.2)), 108_000)
    }

    func testOddPlayheadsAreKeptInRange() throws {
        // A position past the end is the end.
        let past = try XCTUnwrap(Playhead(try node(
            #"{"type": "progress", "value": 1, "playhead": {"position_ms": 9000, "duration_ms": 4000, "playing": true, "as_of": "2026-12-16T03:10:00Z"}}"#)))
        XCTAssertEqual(past.position(at: asOf), 4000)
        // No longer than a day.
        let long = try XCTUnwrap(Playhead(try node(
            #"{"type": "progress", "value": 0, "playhead": {"position_ms": 0, "duration_ms": 999999999, "playing": false, "as_of": "2026-12-16T03:10:00Z"}}"#)))
        XCTAssertEqual(long.durationMs, Playhead.maxDuration)
        // Nothing to divide by.
        let empty = playhead(position: 0, duration: 0)
        XCTAssertEqual(empty.fraction(at: asOf.addingTimeInterval(5)), 0)
        XCTAssertEqual(empty.remaining(at: asOf), "\u{2212}0:00")
    }

    func testTheClockShowsHoursFromOneHourOn() {
        XCTAssertEqual(Playhead.clock(0), "0:00")
        XCTAssertEqual(Playhead.clock(59_999), "0:59")
        XCTAssertEqual(Playhead.clock(600_000), "10:00")
        XCTAssertEqual(Playhead.clock(3_725_000), "1:02:05")
        XCTAssertEqual(Playhead.clock(-4), "0:00")
        XCTAssertEqual(playhead().spoken(at: asOf), "1 minute 48 seconds of 3 minutes 55 seconds")
    }

    /// The two labels always add up to the duration's own label.
    func testElapsedAndRemainingAddUp() {
        let head = playhead(position: 0, duration: 235_400)
        for tenth in stride(from: 0.0, through: 240, by: 0.7) {
            let now = asOf.addingTimeInterval(tenth)
            let gone = Int((head.position(at: now) / 1000).rounded(.down))
            let left = head.remaining(at: now).dropFirst().split(separator: ":").compactMap { Int($0) }
            XCTAssertEqual(gone + left[0] * 60 + left[1], 235, "at \(tenth) s")
        }
    }

    // MARK: Round buttons

    func testEveryIconOfTheContractHasASymbol() throws {
        let names = [
            "play", "pause", "stop", "next", "previous", "heart", "heart-fill", "playlist-add", "speaker",
            "speaker-mute", "shuffle", "move", "group", "plus", "minus",
        ]
        XCTAssertEqual(Set(MediaAction.symbols.keys), Set(names))
        for name in names {
            let action = try node(#"{"type": "action", "action_id": "a", "label": "A", "icon": "\#(name)", "style": "round"}"#)
            XCTAssertNotNil(MediaAction.symbol(action), name)
            XCTAssertTrue(MediaAction.isRound(action), name)
        }
    }

    func testARoundButtonIsReadFromAnAction() throws {
        let pause = try node(#"""
        {"type": "action", "action_id": "pause", "label": "Pause", "icon": "pause",
         "style": "round", "on": true,
         "plugin": {"tool": "transport", "args": {"action": "pause"}}}
        """#)
        XCTAssertTrue(MediaAction.isRound(pause))
        XCTAssertTrue(MediaAction.isOn(pause))
        XCTAssertEqual(MediaAction.symbol(pause), "pause.fill")
        XCTAssertTrue(PluginButtons.isPlugin(pause))

        let next = try node(#"{"type": "action", "action_id": "next", "label": "Next", "icon": "next", "style": "round"}"#)
        XCTAssertFalse(MediaAction.isOn(next))
    }

    /// An icon this build does not know, or none: the plain labelled button.
    func testAnUnknownIconFallsBackToTheLabel() throws {
        let unknown = try node(#"{"type": "action", "action_id": "a", "label": "Cast", "icon": "cast", "style": "round", "on": true}"#)
        XCTAssertNil(MediaAction.symbol(unknown))
        XCTAssertFalse(MediaAction.isRound(unknown))
        let none = try node(#"{"type": "action", "action_id": "a", "label": "Go", "style": "round"}"#)
        XCTAssertFalse(MediaAction.isRound(none))
        // An icon on a button that is not round is drawn before its label.
        let plain = try node(#"{"type": "action", "action_id": "a", "label": "Move music", "icon": "move"}"#)
        XCTAssertEqual(MediaAction.symbol(plain), "arrow.right.arrow.left")
        XCTAssertFalse(MediaAction.isRound(plain))
        // Only an action has one.
        XCTAssertNil(MediaAction.symbol(try node(#"{"type": "icon", "icon": "play"}"#)))
    }
}
