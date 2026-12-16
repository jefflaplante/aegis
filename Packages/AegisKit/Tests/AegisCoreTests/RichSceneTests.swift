import XCTest
@testable import AegisCore

/// `surface.rich.v1`: a tile's detail, a row's thumbnail, lead and value,
/// a button that opens a sheet, the chip, the action icons, a ring's
/// centre and a chart's additions, as the wire contract has them.
final class RichSceneTests: XCTestCase {
    private func node(_ json: String) throws -> SceneNode {
        try XCTUnwrap(SceneNode(try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))))
    }

    private func object(_ frame: some Encodable) throws -> [String: JSONValue] {
        try XCTUnwrap(JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(frame)).objectValue)
    }

    private let media = "0123456789abcdef0123456789abcdef"

    func testTheCapabilityIsDeclaredForOwnersAndMembers() {
        XCTAssertEqual(Capability.surfaceRichV1, "surface.rich.v1")
        XCTAssertTrue(Capability.declared.contains(Capability.surfaceRichV1))
        let member = MemberAccess(principal: PrincipalInfo(id: "m_x", kind: "member"), features: GatewayFeatures())
        XCTAssertTrue(member.capabilities().contains(Capability.surfaceRichV1))
    }

    // MARK: Tile detail

    func testAWidgetsDetailIsReadLeniently() throws {
        func widget(_ json: String) throws -> SurfaceWidget {
            try JSONDecoder().decode(SurfaceWidget.self, from: Data(json.utf8))
        }
        let with = try widget(#"{"id": "plugin.spot.rooms", "title": "Rooms", "detail": "2 rooms", "root": {"type": "stack"}}"#)
        XCTAssertEqual(with.detail, "2 rooms")
        XCTAssertNil(try widget(#"{"id": "w", "root": {"type": "stack"}}"#).detail)
        XCTAssertNil(try widget(#"{"id": "w", "detail": "", "root": {"type": "stack"}}"#).detail)
        XCTAssertNil(try widget(#"{"id": "w", "detail": 3, "root": {"type": "stack"}}"#).detail, "not a string: left out")
        // Kept when a tile is written out again (the home cache).
        let again = try JSONDecoder().decode(SurfaceWidget.self, from: JSONEncoder().encode(with))
        XCTAssertEqual(again, with)
        XCTAssertNil(try object(try widget(#"{"id": "w", "root": {"type": "stack"}}"#))["detail"])
    }

    // MARK: Rows

    func testARowsThumbnailLeadAndValueAreRead() throws {
        let spec = ListSpec(try node(#"""
        {"type": "list", "items": [
          {"id": "t1", "title": "Paper Lanterns", "subtitle": "The Tin Kites",
           "image": {"url": "https://covers.example.com/a.jpg", "alt": "Cover", "media": "\#(media)",
                     "media_type": "image/jpeg", "w": 300, "h": 200},
           "lead": "7:30", "value": "3:42", "value_detail": "11 plays", "meta": "new"},
          {"id": "t2", "title": "Low Tide", "image": {"url": "https://covers.example.com/b.jpg", "alt": "Cover"},
           "lead": "10:05", "value_detail": "alone"},
          {"id": "t3", "title": "Plain"}]}
        """#))
        let first = spec.items[0]
        XCTAssertEqual(first.image, ListThumb(media: media, alt: "Cover", width: 300, height: 200))
        XCTAssertEqual(first.lead, "7:30")
        XCTAssertEqual(first.value, "3:42")
        XCTAssertEqual(first.valueDetail, "11 plays")
        XCTAssertEqual(first.meta, "new")
        // No stored picture: no thumbnail. A detail without a value is dropped.
        XCTAssertNil(spec.items[1].image)
        XCTAssertEqual(spec.items[1].lead, "10:05")
        XCTAssertNil(spec.items[1].value)
        XCTAssertNil(spec.items[1].valueDetail)
        // A row without any of it is the row it always was.
        XCTAssertEqual(spec.items[2], ListItem(id: "t3", title: "Plain"))
        XCTAssertEqual(ListSpec.leadSlot(spec.items), "10:05")
        XCTAssertNil(ListSpec.leadSlot([spec.items[2]]))
    }

    func testAThumbnailIsDrawnAsASquareCoverImage() throws {
        let thumb = try XCTUnwrap(ListThumb(.object(["media": .string(media), "alt": .string("Cover"), "w": .number(64), "h": .number(64)])))
        let image = thumb.node
        XCTAssertEqual(image.type, "image")
        XCTAssertEqual(image.string("media"), media)
        XCTAssertEqual(image.string("fit"), "cover")
        XCTAssertEqual(image.number("height"), ListThumb.side)
        XCTAssertEqual(image.string("alt"), "Cover")
        XCTAssertNil(ListThumb(.object(["media": .string("not-an-id")])))
        XCTAssertNil(ListThumb(.string(media)))
        XCTAssertNil(ListThumb(nil))
    }

    func testOverlongRowTextIsCutToTheContractsLimits() throws {
        let spec = ListSpec(try node(#"""
        {"type": "list", "items": [{"id": "a", "title": "A", "lead": "12345678901234567890",
          "value": "1234567890123456789012345678", "value_detail": "  ", "preview": "kept"}]}
        """#))
        XCTAssertEqual(spec.items[0].lead?.count, ListItem.maxLead)
        XCTAssertEqual(spec.items[0].value?.count, ListItem.maxValue)
        XCTAssertNil(spec.items[0].valueDetail, "only spaces")
    }

    // MARK: Buttons that open sheets

    func testAButtonWithASheetIsNamedByItsActionID() throws {
        let move = try node(#"""
        {"type": "action", "action_id": "move", "label": "Move music…", "tone": "accent",
         "sheet": {"view": "rooms_sheet", "args": {"mode": "move"}}}
        """#)
        XCTAssertEqual(SheetButton.actionID(move), "move")
        XCTAssertTrue(SheetButton.opensSheet(move))
        XCTAssertTrue(SheetButton.isProminent(move))
        XCTAssertEqual(SheetButton.title(move), "Move music")
        let group = try node(#"{"type": "action", "action_id": "group", "label": "Group...", "sheet": {"view": "rooms_sheet"}}"#)
        XCTAssertFalse(SheetButton.isProminent(group))
        XCTAssertEqual(SheetButton.title(group), "Group")
        XCTAssertNil(SheetButton.actionID(try node(#"{"type": "action", "action_id": "go", "label": "Go"}"#)))
        XCTAssertNil(SheetButton.actionID(try node(#"{"type": "action", "label": "Go", "sheet": {"view": "v"}}"#)), "no id")
        XCTAssertNil(SheetButton.actionID(try node(#"{"type": "action", "action_id": "go", "sheet": {}}"#)), "no view")
        XCTAssertNil(SheetButton.actionID(try node(#"{"type": "text", "action_id": "go", "sheet": {"view": "v"}}"#)))
    }

    func testOpeningAButtonsSheetSendsItsActionIDAndNoRow() throws {
        let frame = try object(SurfaceSheetOpenOut(widgetID: "plugin.spot.rooms", actionID: "move", requestID: "q1"))
        XCTAssertEqual(frame, [
            "type": .string("surface_sheet_open"), "scope": .string("home"),
            "widget_id": .string("plugin.spot.rooms"), "action_id": .string("move"), "request_id": .string("q1"),
        ])
        // A row's frame is what it was: no `action_id`.
        let row = try object(SurfaceSheetOpenOut(widgetID: "w", nodeID: "list", itemID: "gifts", requestID: "q2"))
        XCTAssertEqual(row, [
            "type": .string("surface_sheet_open"), "scope": .string("home"), "widget_id": .string("w"),
            "node_id": .string("list"), "item_id": .string("gifts"), "request_id": .string("q2"),
        ])
        XCTAssertEqual(
            SurfaceSheetOpenOut(origin: .button(widgetID: "plugin.spot.rooms", actionID: "move"), requestID: "q1"),
            SurfaceSheetOpenOut(widgetID: "plugin.spot.rooms", actionID: "move", requestID: "q1"))
        XCTAssertEqual(
            SurfaceSheetOpenOut(origin: .row(ListRowKey(widgetID: "w", nodeID: "list", itemID: "gifts")), requestID: "q2"),
            SurfaceSheetOpenOut(widgetID: "w", nodeID: "list", itemID: "gifts", requestID: "q2"))
    }

    func testASheetOpenedFromAButtonWaitsLikeARows() {
        let origin = SheetOrigin.button(widgetID: "plugin.spot.rooms", actionID: "move")
        XCTAssertEqual(origin.widgetID, "plugin.spot.rooms")
        var sheet = OpenSheet(origin: origin, requestID: "q1", title: "Move music")
        XCTAssertEqual(sheet.waiting(for: "q1")?.origin, origin)
        sheet.sheetID = "plugin.spot.rooms_sheet.0123456789ab"
        XCTAssertNil(sheet.waiting(for: "q1"))
        let next = SheetOrigin.button(widgetID: "plugin.spot.rooms_sheet.0123456789ab", actionID: "group")
        sheet.next = OpenSheet.Pending(origin: next, requestID: "q2", title: "Group")
        XCTAssertEqual(sheet.waiting(for: "q2")?.origin, next)
    }

    func testButtonsOpenSheetsOnlyWhenTheGatewayKnowsBoth() {
        XCTAssertTrue(PluginSheet.buttonsAvailable(supports: ["surface.sheet.v1", "surface.rich.v1"]))
        XCTAssertFalse(PluginSheet.buttonsAvailable(supports: ["surface.sheet.v1"]))
        XCTAssertFalse(PluginSheet.buttonsAvailable(supports: ["surface.rich.v1"]))
        XCTAssertFalse(PluginSheet.buttonsAvailable(supports: nil))
    }

    // MARK: Chip, icon, gauge

    func testTheChipStyleIsATextNodesOnly() throws {
        XCTAssertTrue(ChipText.isChip(try node(#"{"type": "text", "value": "KITCHEN", "style": "chip", "tone": "accent"}"#)))
        XCTAssertFalse(ChipText.isChip(try node(#"{"type": "text", "value": "Kitchen", "style": "label"}"#)))
        XCTAssertFalse(ChipText.isChip(try node(#"{"type": "badge", "style": "chip"}"#)))
    }

    func testAnIconNodeTakesWeatherAndActionNames() {
        XCTAssertEqual(RichIcon.symbol("speaker"), "speaker.wave.2.fill")
        XCTAssertEqual(RichIcon.symbol("speaker-mute"), "speaker.slash.fill")
        XCTAssertEqual(RichIcon.symbol("rain"), "cloud.rain.fill")
        XCTAssertNil(RichIcon.symbol("no-such-icon"))
        XCTAssertNil(RichIcon.symbol(nil))
        XCTAssertTrue(RichIcon.isWeather("rain"))
        XCTAssertFalse(RichIcon.isWeather("speaker"))
        XCTAssertEqual(RichIcon.spoken("speaker-mute"), "speaker mute")
        // Every action icon is one an icon node draws, and none hides a weather symbol.
        for name in MediaAction.symbols.keys {
            XCTAssertNotNil(RichIcon.symbol(name), name)
            XCTAssertNil(WeatherIcon.symbol(name), name)
        }
    }

    /// The gateway's `surface.RichIcons`, name for name: one table for the
    /// `icon` node, a metric, a kv pair and a list row.
    func testTheFoodAndTrainingSymbolsAreDrawnEverywhereAnIconIs() {
        let names = [
            "flame", "fork", "drop", "cup", "pill", "scale", "target", "calendar",
            "dumbbell", "trophy", "timer", "chart-up", "bolt", "leaf",
        ]
        XCTAssertEqual(Set(RichIcon.symbols.keys), Set(names))
        for name in names {
            XCTAssertNotNil(RichIcon.symbol(name), name)
            XCTAssertEqual(RichIcon.listSymbol(name), RichIcon.symbol(name), name)
            XCTAssertFalse(RichIcon.isWeather(name), name)
            // No name means two things.
            XCTAssertNil(WeatherIcon.symbol(name), name)
            XCTAssertNil(MediaAction.symbols[name], name)
            XCTAssertNil(ListIcon.symbol(name), name)
        }
        // A list row keeps the list's own names, and takes the others.
        XCTAssertEqual(RichIcon.listSymbol("archive"), ListIcon.symbol("archive"))
        XCTAssertEqual(RichIcon.listSymbol("rain"), "cloud.rain.fill")
        XCTAssertEqual(RichIcon.listSymbol("speaker"), "speaker.wave.2.fill")
        XCTAssertNil(RichIcon.listSymbol("no-such-icon"))
        XCTAssertEqual(RichIcon.spoken("chart-up"), "chart up")
    }

    func testARingGaugesCentreReplacesTheNumber() throws {
        let ring = try node(#"""
        {"type": "gauge", "style": "ring", "value": 1140, "max": 2000, "center": {"value": "860", "label": "kcal left"}}
        """#)
        XCTAssertEqual(GaugeCenter(ring), GaugeCenter(value: "860", label: "kcal left"))
        XCTAssertEqual(GaugeCenter(ring)?.spoken, "860 kcal left")
        let bare = try node(#"{"type": "gauge", "style": "ring", "value": 3, "center": {"value": 12}}"#)
        XCTAssertEqual(GaugeCenter(bare), GaugeCenter(value: "12"))
        XCTAssertNil(GaugeCenter(try node(#"{"type": "gauge", "value": 3, "center": {"value": "860"}}"#)), "an arc")
        XCTAssertNil(GaugeCenter(try node(#"{"type": "gauge", "style": "ring", "value": 3}"#)))
        XCTAssertNil(GaugeCenter(try node(#"{"type": "gauge", "style": "ring", "value": 3, "center": {"label": "left"}}"#)))
        XCTAssertNil(GaugeCenter(try node(#"{"type": "gauge", "style": "ring", "value": 3, "center": {"value": " "}}"#)))
    }

    // MARK: Chart

    func testAChartWithoutTheAdditionsIsDrawnAsBefore() throws {
        let line = RichChart(try node(#"{"type": "chart", "series": [{"values": [1, 2]}, {"values": [2, 3]}]}"#))
        XCTAssertEqual(line.marks, [.line, .line])
        XCTAssertNil(line.highlight)
        XCTAssertTrue(line.axis)
        XCTAssertTrue(line.legend)
        XCTAssertFalse(line.hasBars)
        XCTAssertEqual(line.strength(0), 1)
        XCTAssertEqual([0, 1, 2].map { line.position($0, count: 3, slots: 3) }, [0, 0.5, 1])
        XCTAssertEqual(line.position(0, count: 1, slots: 1), 0.5)

        let bars = RichChart(try node(#"{"type": "chart", "kind": "bar", "series": [{"values": [1]}, {"values": [2]}]}"#))
        XCTAssertEqual(bars.marks, [.bar, .bar])
        XCTAssertTrue(bars.hasBars)
        XCTAssertEqual(bars.barPlace(1).place, 1)
        XCTAssertEqual(bars.barPlace(1).count, 2)

        let unknown = RichChart(try node(#"{"type": "chart", "kind": "candles", "series": [{"values": [1], "kind": "pie"}]}"#))
        XCTAssertEqual(unknown.marks, [.line], "kinds this build does not know are lines")
        XCTAssertEqual(RichChart(try node(#"{"type": "chart", "kind": "area", "series": [{"values": [1]}]}"#)).marks, [.area])
    }

    func testAChartsDotsSeriesKindsHighlightAxisAndLegend() throws {
        let chart = RichChart(try node(#"""
        {"type": "chart", "kind": "bar", "highlight": 3, "axis": false, "legend": false, "series": [
          {"name": "kcal", "values": [1800, 2100, 1950, 2240]},
          {"name": "protein", "kind": "dots", "values": [90, 110, 95, 120]},
          {"name": "goal", "kind": "line", "values": [2000, 2000, 2000, 2000]}]}
        """#))
        XCTAssertEqual(chart.marks, [.bar, .dots, .line])
        XCTAssertEqual(chart.highlight, 3)
        XCTAssertFalse(chart.axis)
        XCTAssertFalse(chart.legend)
        XCTAssertTrue(chart.hasBars)
        XCTAssertEqual(chart.barPlace(0).count, 1, "one series of bars has the slot to itself")
        XCTAssertEqual(chart.strength(3), 1)
        XCTAssertEqual(chart.strength(0), RichChart.quiet)
        // Over bars every point is in the middle of its slot.
        XCTAssertEqual(chart.position(0, count: 4, slots: 4), 0.125)
        XCTAssertEqual(chart.position(3, count: 4, slots: 4), 0.875)

        let dots = RichChart(try node(#"{"type": "chart", "kind": "dots", "series": [{"values": [1, 2]}]}"#))
        XCTAssertEqual(dots.marks, [.dots])
        XCTAssertFalse(dots.hasBars)
    }

    func testARangeChartTakesNoSeriesKindsAndOddValuesFallBack() throws {
        let range = RichChart(try node(#"""
        {"type": "chart", "kind": "range", "highlight": 1, "series": [{"kind": "bar", "low": [1, 2], "high": [3, 4]}]}
        """#))
        XCTAssertTrue(range.ranged)
        XCTAssertFalse(range.hasBars)
        XCTAssertEqual(range.highlight, 1)
        XCTAssertEqual(range.strength(0), RichChart.quiet)

        for odd in [#""highlight": -1"#, #""highlight": 1.5"#, #""highlight": "2""#, #""axis": "no", "legend": 0"#] {
            let chart = RichChart(try node("{\"type\": \"chart\", \(odd), \"series\": [{\"values\": [1, 2]}]}"))
            XCTAssertNil(chart.highlight, odd)
            XCTAssertTrue(chart.axis, odd)
            XCTAssertTrue(chart.legend, odd)
        }
    }
}
