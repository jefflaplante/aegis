import XCTest
@testable import AegisCore

final class CameraTimelineTests: XCTestCase {
    private let day = DateInterval(start: Date(timeIntervalSince1970: 1_767_052_800), duration: 86_400)

    private func at(_ hour: Double) -> Date { day.start.addingTimeInterval(hour * 3600) }

    private func event(
        _ id: Int64, _ hour: Double, _ seconds: Double? = 10, camera: String = "a", kinds: [CameraDetection.Kind] = [.person]
    ) -> CameraEvent {
        CameraEvent(id: id, camera: camera, kinds: kinds, start: at(hour), end: seconds.map { at(hour).addingTimeInterval($0) })
    }

    private func node(_ json: String) throws -> SceneNode {
        try XCTUnwrap(SceneNode(try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))))
    }

    func testNode() throws {
        let all = try XCTUnwrap(CameraTimelineSpec(node(#"{"type":"camera_timeline"}"#)))
        XCTAssertEqual(all.kinds, Set(CameraDetection.Kind.allCases))
        XCTAssertTrue(all.wall.cameras.isEmpty)
        let some = try XCTUnwrap(CameraTimelineSpec(node(
            #"{"type":"camera_timeline","cameras":[{"camera":"a","label":" Door "},{"camera":"a"},{"camera":"no id"}],"kinds":["animal","ghost"]}"#)))
        XCTAssertEqual(some.wall.cameras, [.init(camera: "a", label: "Door")])
        XCTAssertEqual(some.kinds, [.animal])
        XCTAssertNil(CameraTimelineSpec(try node(#"{"type":"camera_wall"}"#)))
        XCTAssertNotNil(CameraTimelineSpec.filling(try node(#"{"type":"stack","children":[{"type":"camera_timeline"}]}"#)))
        XCTAssertTrue(Capability.declared.contains(Capability.camerasEventsV1))
    }

    func testPage() throws {
        let page = try CameraEventPage(from: Data(#"""
        {"detections":[
          {"id":2,"camera":"a","kind":"person","kinds":["person","vehicle"],"start":1767052801000,"still":true},
          {"id":3,"camera":"a","kind":"ghost","kinds":["ghost"],"start":1767052801000,"still":true},
          {"id":1,"camera":"b","kind":"animal","kinds":["animal"],"start":1767052800000,"end":1767052812000,"end_unknown":true,"still":false}],
         "next":"x","watched":[{"from":1767052800000,"to":1767052860000}],"listening":true,"days":7}
        """#.utf8))
        XCTAssertEqual(page.events.map(\.id), [2, 1], "a kind without a name here is left out, the rest stays")
        XCTAssertEqual(page.events[0].title, "Person and vehicle")
        XCTAssertNil(page.events[0].end)
        XCTAssertEqual(page.events[1].length(now: .now), "at least 12 s")
        XCTAssertEqual(page.next, "x")
        XCTAssertEqual(page.watched, [DateInterval(start: day.start, duration: 60)])
        XCTAssertEqual(page.days, 7)
        XCTAssertTrue(try CameraEventPage(from: Data("{}".utf8)).events.isEmpty)
    }

    func testFrames() throws {
        func frame(_ json: String) throws -> Inbound { try WireCodec.decode(Data(json.utf8)) }
        guard case .cameraEvent(let new) = try frame(
            #"{"type":"camera_event","detection":{"id":5,"camera":"a","kind":"package","kinds":["package"],"start":1767052801000}}"#)
        else { return XCTFail("not a camera event") }
        XCTAssertEqual(new.detection?.kind, .package)
        XCTAssertNil(new.listening)
        guard case .cameraEvent(let off) = try frame(#"{"type":"camera_event","listening":false}"#) else { return XCTFail("not a camera event") }
        XCTAssertEqual(off, CameraEventIn(listening: false))
    }

    func testLengths() {
        for (seconds, text) in [(0.0, "1 s"), (59, "59 s"), (60, "1 min"), (125, "2 min 5 s"), (3600, "1 h"), (5400, "1 h 30 min")] {
            XCTAssertEqual(event(1, 1, seconds).length(now: at(5)), text)
        }
        XCTAssertEqual(event(1, 1, nil).length(now: at(5)), "now")
    }

    func testADayKeepsOneOfEachNewestFirst() {
        var log = CameraDayLog(day: day)
        log.add(CameraEventPage(events: [event(2, 9), event(1, 8)], watched: [], listening: true))
        log.put(event(3, 10, nil))
        log.put(event(3, 10, 20)) // ended
        log.put(event(4, 8.5))    // came late
        log.put(event(5, 25))     // tomorrow's
        XCTAssertEqual(log.events.map(\.id), [3, 2, 4, 1])
        XCTAssertNotNil(log.events[0].end)
        XCTAssertEqual(CameraDayLog.neighbor(of: 2, in: log.events, later: true)?.id, 3)
        XCTAssertEqual(CameraDayLog.neighbor(of: 2, in: log.events, later: false)?.id, 4)
        XCTAssertNil(CameraDayLog.neighbor(of: 3, in: log.events, later: true))
        log.put(event(6, 11, camera: "b", kinds: [.person, .vehicle]))
        XCTAssertEqual(log.events(cameras: ["a", "b"], kinds: [.vehicle]).map(\.id), [6])
        XCTAssertEqual(log.events(cameras: ["a"], kinds: [.vehicle]), [])
    }

    /// What was not listened to is never shown as quiet.
    func testGaps() {
        var log = CameraDayLog(day: day)
        XCTAssertEqual(log.gaps(now: at(6)), [DateInterval(start: at(0), end: at(6))], "nothing heard at all")
        let spans = [DateInterval(start: at(1), end: at(2)), DateInterval(start: at(2.005), end: at(3)), DateInterval(start: at(4), end: at(5))]
        log.add(CameraEventPage(events: [], watched: spans, listening: true))
        XCTAssertEqual(log.gaps(now: at(6)), [DateInterval(start: at(0), end: at(1)), DateInterval(start: at(3), end: at(4))], "a reconnect is no gap, and it still listens")
        log.listen(false, at: at(7))
        XCTAssertEqual(log.gaps(now: at(8)).last, DateInterval(start: at(7), end: at(8)))
        log.listen(true, at: at(9))
        XCTAssertEqual(log.gaps(now: at(10)).last, DateInterval(start: at(7), end: at(9)))
        XCTAssertEqual(CameraDayLog(day: day).gaps(now: at(-1)), [], "a day to come")
    }

    func testMarks() {
        let lane = CameraLane(range: day, width: 240) // ten points an hour
        let events = [
            event(1, 1), event(2, 1.2), event(3, 1.3, kinds: [.vehicle]), event(4, 6, 7200, kinds: [.animal]), event(5, 23.999, nil),
        ]
        let marks = lane.marks(events, kinds: Set(CameraDetection.Kind.allCases), now: day.end, iconWidth: 12)
        XCTAssertEqual(marks.map(\.kind), [.person, .vehicle, .animal, .person], "two of a kind that touch are one")
        XCTAssertEqual(marks.map(\.icon), [true, false, true, true])
        XCTAssertEqual(marks[2].width, 20, accuracy: 0.1)
        XCTAssertLessThanOrEqual(marks[3].x + marks[3].width, 240.001, "stays on the bar")
        // A filter shows the kind it asks for of an event with several.
        let both = event(9, 3, kinds: [.person, .vehicle])
        XCTAssertEqual(lane.marks([both], kinds: [.vehicle], now: day.end, iconWidth: 12).map(\.kind), [.vehicle])
    }

    func testTaps() {
        let lane = CameraLane(range: day, width: 240)
        let events = [event(2, 6, 10), event(1, 5, 7200)]
        XCTAssertEqual(lane.event(at: 61, in: events, now: day.end, reach: 8)?.id, 2, "the short one inside the long one")
        XCTAssertEqual(lane.event(at: 52, in: events, now: day.end, reach: 8)?.id, 1)
        XCTAssertEqual(lane.event(at: 76, in: events, now: day.end, reach: 8)?.id, 1, "near it")
        XCTAssertNil(lane.event(at: 120, in: events, now: day.end, reach: 8))
    }

    func testHoursOnDaysTheClockChanges() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        for (month, dayOfMonth, hours) in [(3, 8, 23.0), (11, 1, 25), (6, 1, 24)] {
            let noon = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: month, day: dayOfMonth, hour: 12)))
            let day = CameraDayLog.day(of: noon, calendar: calendar)
            XCTAssertEqual(day.duration, hours * 3600)
            let labels = CameraLane(range: day, width: 900).hours(calendar: calendar, apart: 100).map { calendar.component(.hour, from: $0) }
            XCTAssertEqual(labels, [0, 3, 6, 9, 12, 15, 18, 21])
        }
    }
}
