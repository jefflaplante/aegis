import XCTest
@testable import AegisCore

// `sig_digits` (home contract v1.7): the formatter, and how the source
// resolver, the unsourced node views' text and the entity readout use it.

private func node(_ json: String) throws -> SceneNode {
    let value = try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
    return try XCTUnwrap(SceneNode(value))
}

final class SignificantDigitsFormatTests: XCTestCase {
    func testRounding() {
        let cases: [(Double, Int, String)] = [
            // Padded so the width holds while a value ticks.
            (1.5, 3, "1.50"), (11, 3, "11.0"), (5, 1, "5"), (5, 4, "5.000"), (17.4375, 3, "17.4"),
            (1234.5678, 6, "1234.57"), (123_456_789, 15, "123456789.000000"),
            // Digits left of the point are never dropped.
            (12345, 3, "12300"), (182, 2, "180"), (15, 1, "20"), (14.9, 1, "10"), (1e20, 3, "100000000000000000000"),
            // Small numbers: leading zeros are not significant.
            (0.0123456, 2, "0.012"), (0.5, 1, "0.5"), (0.5, 3, "0.500"), (0.000_012_345, 3, "0.0000123"),
            // Rounding up across a power of ten.
            (9.996, 3, "10.0"), (99.95, 3, "100"), (999.5, 3, "1000"), (0.000_999_96, 3, "0.00100"), (9.5, 1, "10"),
            // Half away from zero, in decimal as written.
            (2.5, 1, "3"), (3.5, 1, "4"), (0.125, 2, "0.13"), (1.005, 3, "1.01"), (20.5, 2, "21"),
            (2.4999, 1, "2"),
            // Negative numbers mirror the positive ones.
            (-1.5, 3, "-1.50"), (-2.5, 1, "-3"), (-9.996, 3, "-10.0"), (-12345, 3, "-12300"), (-0.0004, 1, "-0.0004"),
            // Zero, with either sign, is padded and never signed.
            (0, 1, "0"), (0, 3, "0.00"), (-0.0, 3, "0.00"), (-0.0, 1, "0"),
        ]
        for (value, digits, want) in cases {
            XCTAssertEqual(SceneFormat.significant(value, digits: digits), want, "\(value) at \(digits)")
        }
    }

    func testRoundingIsStableWhenRepeated() {
        for value in [1.5, 9.996, 12345, 0.0123456, -2.5, 0, 17.4375, 999.5] {
            for digits in 1...6 {
                let once = SceneFormat.significant(value, digits: digits) ?? ""
                XCTAssertEqual(SceneFormat.text(once, sigDigits: digits), once, "\(value) at \(digits)")
            }
        }
    }

    func testNeverScientificNotation() {
        for value in [1e-7, 1.5e-10, 1e15, 1e16, 123_456_789_012_345_678, 1e20, 5e-15] {
            let text = SceneFormat.significant(value, digits: 3) ?? ""
            XCTAssertFalse(text.isEmpty, "\(value)")
            XCTAssertFalse(text.lowercased().contains("e"), text)
        }
        XCTAssertEqual(SceneFormat.significant(1e-7, digits: 2), "0.00000010")
        XCTAssertEqual(SceneFormat.significant(1e16, digits: 2), "10000000000000000")
    }

    func testOutOfReachIsLeftToTheCaller() {
        XCTAssertNil(SceneFormat.significant(1, digits: 0))
        XCTAssertNil(SceneFormat.significant(1, digits: 16))
        XCTAssertNil(SceneFormat.significant(1, digits: -1))
        XCTAssertNil(SceneFormat.significant(.nan, digits: 3))
        XCTAssertNil(SceneFormat.significant(.infinity, digits: 3))
        XCTAssertNil(SceneFormat.significant(1e21, digits: 3), "too long to write out")
        XCTAssertNil(SceneFormat.significant(1e-16, digits: 3))
        // The caller then writes what it wrote before.
        XCTAssertEqual(SceneFormat.number(1e21, sigDigits: 3), SceneFormat.number(1e21))
        XCTAssertEqual(SceneFormat.text("1e21", sigDigits: 3), "1e21")
    }

    func testNumberWithoutSigDigitsIsUnchanged() {
        for value in [0, 3, 20.5, 20.54, 182, 182.4, -7.25, 1e13] {
            XCTAssertEqual(SceneFormat.number(value, sigDigits: nil), SceneFormat.number(value))
        }
        XCTAssertEqual(SceneFormat.number(20.54, sigDigits: 3), "20.5")
        XCTAssertEqual(SceneFormat.number(182, sigDigits: 2), "180")
    }

    func testTextIsRoundedOnlyWhenAllOfItIsANumber() {
        XCTAssertEqual(SceneFormat.text("3.50", sigDigits: 2), "3.5")
        XCTAssertEqual(SceneFormat.text("11.4", sigDigits: 4), "11.40")
        XCTAssertEqual(SceneFormat.text("  17.4375 ", sigDigits: 3), "17.4", "trimmed")
        XCTAssertEqual(SceneFormat.text("-0", sigDigits: 2), "0.0")
        XCTAssertEqual(SceneFormat.text(".5", sigDigits: 2), "0.50")
        XCTAssertEqual(SceneFormat.text("+7", sigDigits: 2), "7.0")
        XCTAssertEqual(SceneFormat.text("1e3", sigDigits: 2), "1000")
        for text in ["SW 18", "85%", "16:16", "", " ", "–", "\u{2014}", "nan", "inf", "-inf", "0x10", "1,234", "-", "+",
                     "e", ".", "1-2", "open", "11 °C", "１２"] {
            XCTAssertEqual(SceneFormat.text(text, sigDigits: 3), text, "'\(text)' is not a number")
        }
        XCTAssertEqual(SceneFormat.text("3.50", sigDigits: nil), "3.50")
    }

    func testSigDigitsOfANode() throws {
        XCTAssertEqual(SceneFormat.sigDigits(try node(#"{"type": "metric", "sig_digits": 3}"#)), 3)
        XCTAssertEqual(SceneFormat.sigDigits(try node(#"{"type": "metric", "sig_digits": 3.0}"#)), 3)
        XCTAssertEqual(SceneFormat.sigDigits(try node(#"{"type": "metric", "sig_digits": 1}"#)), 1)
        XCTAssertEqual(SceneFormat.sigDigits(try node(#"{"type": "metric", "sig_digits": 15}"#)), 15)
        for bad in ["0", "16", "-3", "2.5", #""3""#, "true", "null", "[3]"] {
            XCTAssertNil(SceneFormat.sigDigits(try node(#"{"type": "metric", "sig_digits": \#(bad)}"#)), bad)
        }
        XCTAssertNil(SceneFormat.sigDigits(try node(#"{"type": "metric"}"#)))
    }

    func testMetricTextOfAnUnsourcedNode() throws {
        XCTAssertEqual(SceneFormat.metricText(try node(#"{"type": "metric", "value": "1.2345", "sig_digits": 3}"#)), "1.23")
        XCTAssertEqual(SceneFormat.metricText(try node(#"{"type": "metric", "value": "SW 18", "sig_digits": 3}"#)), "SW 18")
        XCTAssertEqual(SceneFormat.metricText(try node(#"{"type": "metric", "value": "1.2345"}"#)), "1.2345")
        XCTAssertEqual(SceneFormat.metricText(try node(#"{"type": "metric", "value": "1.2345", "sig_digits": 2.5}"#)), "1.2345")
        XCTAssertNil(SceneFormat.metricText(try node(#"{"type": "metric", "sig_digits": 3}"#)))
    }
}

final class SignificantDigitsSourceTests: XCTestCase {
    private let flow = EntityState(
        id: "sensor.water_flow", name: "Water flow", state: "3.50", attributes: ["unit": .string("L/min")])
    private let hallway = EntityState(
        id: "climate.hallway", name: "Hallway", state: "heat",
        attributes: [
            "temperature": .number(20.5), "unit": .string("°C"), "setpoint_text": .string("19.4375"),
            "hvac_action": .string("heating"),
        ],
        capabilities: ["target_temperature"], controllable: true)
    private let door = EntityState(id: "sensor.garage_door_word", name: "Garage door", state: "open")
    private let power = EntityState(
        id: "sensor.desk_plug_power", name: "Desk plug power", state: "182.4375", attributes: ["unit": .string("W")])

    private var store: EntityStore { EntityStore(states: [flow, hallway, door, power]) }

    func testMetricRoundsAStateSentAsText() throws {
        let two = try node(#"{"type": "metric", "sig_digits": 2, "source": {"entity": "sensor.water_flow"}}"#)
        let shown = EntitySourceResolver.resolve(two, store: store)
        XCTAssertEqual(shown.text, "3.5")
        XCTAssertEqual(shown.unit, "L/min")
        XCTAssertTrue(shown.isLive)
        XCTAssertEqual(shown.sigDigits, 2)
        XCTAssertEqual(EntitySourceResolver.spoken(shown, type: "metric"), "3.5 L/min")

        let four = try node(#"{"type": "metric", "sig_digits": 4, "source": {"entity": "sensor.water_flow"}}"#)
        XCTAssertEqual(EntitySourceResolver.resolve(four, store: store).text, "3.500")

        let plain = try node(#"{"type": "metric", "source": {"entity": "sensor.water_flow"}}"#)
        let unrounded = EntitySourceResolver.resolve(plain, store: store)
        XCTAssertEqual(unrounded.text, "3.50", "without sig_digits, as the gateway wrote it")
        XCTAssertNil(unrounded.sigDigits)
    }

    func testMetricRoundsAnAttributeSentAsANumberOrAsText() throws {
        let number = try node(#"{"type": "metric", "sig_digits": 2, "source": {"entity": "climate.hallway", "attribute": "temperature"}}"#)
        XCTAssertEqual(EntitySourceResolver.resolve(number, store: store).text, "21", "half away from zero")
        let three = try node(#"{"type": "metric", "sig_digits": 3, "source": {"entity": "climate.hallway", "attribute": "temperature"}}"#)
        XCTAssertEqual(EntitySourceResolver.resolve(three, store: store).text, "20.5")
        let text = try node(#"{"type": "metric", "sig_digits": 3, "source": {"entity": "climate.hallway", "attribute": "setpoint_text"}}"#)
        XCTAssertEqual(EntitySourceResolver.resolve(text, store: store).text, "19.4")
    }

    func testAReadingThatIsNotANumberIsLeftAlone() throws {
        let word = try node(#"{"type": "metric", "sig_digits": 3, "source": {"entity": "sensor.garage_door_word"}}"#)
        let shown = EntitySourceResolver.resolve(word, store: store)
        XCTAssertEqual(shown.text, "open")
        XCTAssertEqual(EntitySourceResolver.spoken(shown, type: "metric"), "open")

        let mode = try node(#"{"type": "metric", "sig_digits": 3, "source": {"entity": "climate.hallway", "attribute": "hvac_action"}}"#)
        XCTAssertEqual(EntitySourceResolver.resolve(mode, store: store).text, "heating")
    }

    func testFallbackValueIsRoundedWhenItIsANumber() throws {
        var offline = flow
        offline.available = false
        let held = EntityStore(states: [offline])

        let numeric = try node(#"{"type": "metric", "value": "1.2345", "sig_digits": 3, "source": {"entity": "sensor.water_flow"}}"#)
        let a = EntitySourceResolver.resolve(numeric, store: held)
        XCTAssertEqual(a.text, "1.23")
        XCTAssertTrue(a.usesFallback)
        XCTAssertTrue(a.isDimmed)
        XCTAssertEqual(EntitySourceResolver.spoken(a, type: "metric"), "1.23 L/min, unavailable")

        let words = try node(#"{"type": "metric", "value": "SW 18", "sig_digits": 3, "source": {"entity": "sensor.water_flow"}}"#)
        XCTAssertEqual(EntitySourceResolver.resolve(words, store: held).text, "SW 18")

        let bare = try node(#"{"type": "metric", "sig_digits": 3, "source": {"entity": "sensor.water_flow"}}"#)
        let b = EntitySourceResolver.display(bare, store: held)
        XCTAssertEqual(b.node.string("value"), EntitySourceResolver.emDash)
        XCTAssertEqual(SceneFormat.metricText(b.node), EntitySourceResolver.emDash, "the dash is drawn as it is")
        XCTAssertEqual(EntitySourceResolver.spoken(b.value, type: "metric"), "No value, unavailable")
    }

    func testUnsourcedMetricIsRoundedToo() throws {
        let item = try node(#"{"type": "metric", "value": "1.2345", "unit": "kW", "sig_digits": 2}"#)
        let shown = EntitySourceResolver.resolve(item, store: store)
        XCTAssertEqual(shown.text, "1.2")
        XCTAssertEqual(shown.unit, "kW")
        XCTAssertEqual(SceneFormat.metricText(item), "1.2", "what the view draws")
    }

    func testDisplayedMetricDrawsAndSpeaksTheSameText() throws {
        let metric = try node(#"{"type": "metric", "label": "Power", "sig_digits": 3, "source": {"entity": "sensor.desk_plug_power"}}"#)
        let shown = EntitySourceResolver.display(metric, store: store)
        XCTAssertEqual(shown.node.string("value"), "182")
        // The view rounds the filled node again; that changes nothing.
        XCTAssertEqual(SceneFormat.metricText(shown.node), "182")
        XCTAssertEqual(EntitySourceResolver.spoken(shown.value, type: "metric"), "182 W")
    }

    func testGaugeKeepsTheExactNumberForTheDialAndRoundsTheFigure() throws {
        let gauge = try node(#"{"type": "gauge", "min": 0, "max": 400, "sig_digits": 2, "source": {"entity": "sensor.desk_plug_power"}}"#)
        let shown = EntitySourceResolver.display(gauge, store: store)
        XCTAssertEqual(shown.value.number, 182.4375, "the dial follows the exact value")
        XCTAssertEqual(shown.node.number("value"), 182.4375)
        // What GaugeView writes, and what VoiceOver reads.
        let figure = SceneFormat.number(shown.node.number("value") ?? 0, sigDigits: SceneFormat.sigDigits(shown.node))
        XCTAssertEqual(figure, "180")
        XCTAssertEqual(EntitySourceResolver.spoken(shown.value, type: "gauge"), "180 W")

        let plain = try node(#"{"type": "gauge", "source": {"entity": "sensor.desk_plug_power"}}"#)
        XCTAssertEqual(
            EntitySourceResolver.spoken(EntitySourceResolver.resolve(plain, store: store), type: "gauge"), "182 W",
            "without sig_digits, as before")

        let unsourced = try node(#"{"type": "gauge", "value": 61.257, "unit": "%", "sig_digits": 3}"#)
        let own = EntitySourceResolver.resolve(unsourced, store: store)
        XCTAssertEqual(own.number, 61.257)
        XCTAssertEqual(EntitySourceResolver.spoken(own, type: "gauge"), "61.3%")
    }

    func testSparkKeepsTheExactLineAndRoundsTheLatestValue() throws {
        let live = store

        let spark = try node(#"{"type": "spark", "sig_digits": 2, "source": {"entity": "sensor.desk_plug_power"}}"#)
        let shown = EntitySourceResolver.display(spark, store: live)
        XCTAssertEqual(shown.node.numbers("values"), [182.4375], "the line uses the readings as they are")
        let latest = shown.node.numbers("values").last.map {
            SceneFormat.number($0, sigDigits: SceneFormat.sigDigits(shown.node))
        }
        XCTAssertEqual(latest, "180")
        XCTAssertEqual(EntitySourceResolver.spoken(shown.value, type: "spark"), "180 W")

        let own = try node(#"{"type": "spark", "values": [1.25, 2.5, 3.14159], "sig_digits": 3}"#)
        let unsourced = EntitySourceResolver.resolve(own, store: live)
        XCTAssertEqual(unsourced.series, [1.25, 2.5, 3.14159])
        XCTAssertEqual(EntitySourceResolver.spoken(unsourced, type: "spark"), "3.14")
    }

    func testAnInvalidSigDigitsChangesNothing() throws {
        for bad in ["0", "16", "2.5", #""3""#] {
            let item = try node(#"{"type": "metric", "sig_digits": \#(bad), "source": {"entity": "sensor.water_flow"}}"#)
            let shown = EntitySourceResolver.resolve(item, store: store)
            XCTAssertEqual(shown.text, "3.50", bad)
            XCTAssertNil(shown.sigDigits, bad)
        }
    }
}

final class SignificantDigitsEntityTests: XCTestCase {
    private let attic = EntityState(
        id: "sensor.attic_temperature", name: "Attic", state: "17.4375", attributes: ["unit": .string("°C")])

    func testEntityNodeSpecReadsSigDigits() throws {
        let spec = try XCTUnwrap(EntityNodeSpec(try node(#"{"type": "entity", "entity": "sensor.attic_temperature", "sig_digits": 3}"#)))
        XCTAssertEqual(spec.sigDigits, 3)
        let plain = try XCTUnwrap(EntityNodeSpec(try node(#"{"type": "entity", "entity": "sensor.attic_temperature"}"#)))
        XCTAssertNil(plain.sigDigits)
        let bad = try XCTUnwrap(EntityNodeSpec(try node(#"{"type": "entity", "entity": "sensor.attic_temperature", "sig_digits": 2.5}"#)))
        XCTAssertNil(bad.sigDigits)
    }

    func testSensorReadoutIsRoundedAndSpokenAsDrawn() {
        XCTAssertEqual(EntityControl.readout(attic), "17.4375 °C", "without sig_digits, as before")
        XCTAssertEqual(EntityControl.readout(attic, sigDigits: 3), "17.4 °C")
        XCTAssertEqual(EntityControl.readout(attic, sigDigits: 1), "20 °C")
        XCTAssertEqual(
            EntityControl.spoken(name: "Attic", state: attic, id: attic.id, sigDigits: 3), "Attic, sensor, 17.4 °C")

        let humidity = EntityState(
            id: "sensor.attic_humidity", name: "Humidity", state: "41.666", attributes: ["unit": .string("%")])
        XCTAssertEqual(EntityControl.readout(humidity, sigDigits: 2), "42%")
        XCTAssertEqual(
            EntityControl.spoken(name: "Humidity", state: humidity, id: humidity.id, sigDigits: 2),
            "Humidity, sensor, 42 percent")

        let bare = EntityState(id: "sensor.count", name: "Count", state: "1234.5")
        XCTAssertEqual(EntityControl.readout(bare, sigDigits: 2), "1200")
    }

    func testOtherReadoutsAreUnchanged() {
        let word = EntityState(id: "sensor.garage_door_word", name: "Garage door", state: "open")
        XCTAssertEqual(EntityControl.readout(word, sigDigits: 3), "open")
        let light = EntityState(
            id: "light.kitchen_ceiling", name: "Kitchen ceiling", state: "on", attributes: ["brightness": .number(62)],
            capabilities: ["on_off", "brightness"], controllable: true)
        XCTAssertEqual(EntityControl.readout(light, sigDigits: 1), EntityControl.readout(light))
        let hallway = EntityState(
            id: "climate.hallway", name: "Hallway", state: "heat",
            attributes: ["temperature": .number(20.5), "unit": .string("°C")], controllable: true)
        XCTAssertEqual(EntityControl.readout(hallway, sigDigits: 1), EntityControl.readout(hallway))
    }
}
