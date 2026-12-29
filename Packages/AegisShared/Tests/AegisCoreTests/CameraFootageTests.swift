@testable import AegisCore
import XCTest

final class CameraFootageTests: XCTestCase {
    private let day = DateInterval(start: Date(timeIntervalSince1970: 1_767_225_600), duration: 86_400)
    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    func testTheListIsRead() throws {
        let body = #"{"state":"ok","max_clip_ms":120000,"cameras":[{"id":"cam1","from":1767000000000,"always":true,"gaps":[{"from":1767230000000,"to":1767230060000},{"from":5,"to":5}]},{"id":"cam2","from":0,"always":false},{"id":"../x"}]}"#
        let footage = try CameraFootage(from: Data(body.utf8))
        XCTAssertEqual(footage.cameras.count, 2)
        XCTAssertEqual(footage.longestClip, 120)
        XCTAssertNil(footage.trouble)
        let first = try XCTUnwrap(footage.cameras["cam1"])
        XCTAssertEqual(first.missing(in: day, now: day.end), [DateInterval(start: Date(timeIntervalSince1970: 1_767_230_000), duration: 60)])
        XCTAssertEqual(footage.cameras["cam2"]?.missing(in: day, now: day.start.addingTimeInterval(60)), [DateInterval(start: day.start, duration: 60)])
        let troubles = try ["refused", "no_right", "unreadable", "no_answer", "new"].map {
            try XCTUnwrap(CameraFootage(from: Data(#"{"state":"\#($0)"}"#.utf8)).trouble)
        }
        XCTAssertEqual(Set(troubles).count, 4)
        // Before the oldest recording there is nothing.
        let late = CameraFootage.Camera(from: day.start.addingTimeInterval(3600))
        XCTAssertEqual(late.missing(in: day, now: day.end), [DateInterval(start: day.start, duration: 3600)])
    }

    func testAStreamIsRead() throws {
        let info = try JSONDecoder().decode(CameraPlayInfo.self, from: Data(#"{"session":"ab12","asked":1,"start":1767230000500,"skip":1.4,"accuracy_ms":250,"width":3840,"height":2160,"codec":"h264","audio":true}"#.utf8))
        XCTAssertEqual(info, CameraPlayInfo(session: "ab12", start: Date(timeIntervalSince1970: 1_767_230_000.5), skip: 1.4, width: 3840, height: 2160, audio: true))
        XCTAssertThrowsError(try JSONDecoder().decode(CameraPlayInfo.self, from: Data(#"{"session":"a/b","start":1767230000500}"#.utf8)))
    }

    func testTheWindowZoomsAboutAMoment() {
        var window = CameraTimeWindow(day: day)
        XCTAssertTrue(window.whole)
        let noon = day.start.addingTimeInterval(43_200)
        window.zoom(by: 24, at: noon)
        XCTAssertEqual(window.range.duration, 3600, accuracy: 0.01)
        XCTAssertEqual(window.range.start.addingTimeInterval(1800), noon)
        XCTAssertEqual(window.name, "1 h")
        window.zoom(by: 1000, at: noon)
        XCTAssertEqual(window.range.duration, CameraTimeWindow.closest)
        // One minute is a third of the bar: easy to hit on a phone.
        XCTAssertGreaterThan(CameraLane(range: window.range, width: 360).x(window.range.start.addingTimeInterval(60)), 100)
        // It stays within the day.
        window.show(3600, with: day.start)
        XCTAssertEqual(window.range.start, day.start)
        window.move(by: -500)
        XCTAssertEqual(window.range.start, day.start)
        window.move(by: 1e6)
        XCTAssertEqual(window.range.end, day.end)
        window.zoom(by: 0.0001, at: noon)
        XCTAssertTrue(window.whole)
    }

    func testTheStepsGoThereAndBack() {
        var window = CameraTimeWindow(day: day)
        let at = day.start.addingTimeInterval(50_000)
        var names = [window.name]
        for _ in 0..<5 { window.step(closer: true, about: at); names.append(window.name); XCTAssertTrue(window.range.contains(at)) }
        XCTAssertEqual(names, ["24 h", "6 h", "1 h", "15 min", "3 min", "3 min"])
        for _ in 0..<4 { window.step(closer: false, about: at) }
        XCTAssertTrue(window.whole)
    }

    func testTheWindowFollowsThePlayhead() {
        var window = CameraTimeWindow(day: day)
        window.show(180, with: day.start.addingTimeInterval(1000))
        let before = window
        window.follow(day.start.addingTimeInterval(1010))
        XCTAssertEqual(window, before)
        window.follow(day.start.addingTimeInterval(1088))
        XCTAssertTrue(window.range.contains(day.start.addingTimeInterval(1200)))
        window.follow(day.start.addingTimeInterval(9000))
        XCTAssertTrue(window.range.contains(day.start.addingTimeInterval(9000)))
    }

    func testTicks() {
        var window = CameraTimeWindow(day: day)
        let roomy = window.ticks(width: 1200, apart: 40, calendar: utc)
        XCTAssertEqual(roomy.count, 144)
        XCTAssertEqual(roomy.filter(\.named).count, 24)
        let hours = window.ticks(width: 600, apart: 24, calendar: utc)
        XCTAssertEqual(hours.count, 24)
        XCTAssertTrue(hours.allSatisfy(\.named))
        window.show(180, with: day.start.addingTimeInterval(3600))
        let close = window.ticks(width: 360, apart: 50, calendar: utc)
        XCTAssertEqual(close.filter(\.named).count, 6)
        XCTAssertEqual(close.count, 18)
        for length in [180.0, 900, 3600, 21600, 86400] {
            window.show(length, with: day.start.addingTimeInterval(40_000))
            let named = window.ticks(width: 340, apart: 50, calendar: utc).filter(\.named)
            XCTAssertGreaterThan(named.count, 1, "\(length)")
            XCTAssertLessThan(window.ticks(width: 340, apart: 50, calendar: utc).count, 90)
            for (a, b) in zip(named, named.dropFirst()) {
                XCTAssertGreaterThanOrEqual(b.date.timeIntervalSince(a.date) / length * 340, 49)
            }
        }
    }

    private func clip(_ at: Date, event: CameraEvent? = nil, missing: [DateInterval] = [], now: Date? = nil) throws -> CameraClipRange {
        try XCTUnwrap(CameraClipRange(around: at, event: event, longest: 300, day: day, missing: missing, now: now ?? day.end.addingTimeInterval(60)))
    }

    func testAClipBeginsAroundWhatIsWatched() throws {
        let at = day.start.addingTimeInterval(4000)
        XCTAssertEqual(try clip(at).interval, DateInterval(start: at.addingTimeInterval(-15), duration: 30))
        var event = CameraEvent(id: 1, camera: "a", kinds: [.person], start: at, end: at.addingTimeInterval(20))
        XCTAssertEqual(try clip(at, event: event).interval, DateInterval(start: at.addingTimeInterval(-5), duration: 30))
        // One too long to save whole: around what is shown of it.
        event.end = at.addingTimeInterval(1200)
        let shown = at.addingTimeInterval(600)
        XCTAssertEqual(try clip(shown, event: event).interval, DateInterval(start: shown.addingTimeInterval(-15), duration: 30))
        // Not later than what is recorded already.
        event.end = nil
        for event in [event, nil] {
            var new = try clip(at, event: event, now: at.addingTimeInterval(10))
            XCTAssertEqual(new.interval, DateInterval(start: at.addingTimeInterval(-35), duration: 30))
            // More comes in while it is chosen, up to where the video ends.
            new.move(.end, to: at.addingTimeInterval(20))
            XCTAssertEqual(new.end, at.addingTimeInterval(-5))
            new.grow(now: at.addingTimeInterval(60))
            new.move(.end, to: at.addingTimeInterval(20))
            XCTAssertEqual(new.end, at.addingTimeInterval(20))
            new.grow(now: day.end.addingTimeInterval(500))
            XCTAssertEqual(new.within.end, day.end)
        }
        XCTAssertNil(CameraClipRange(around: at, event: nil, longest: 300, day: day, missing: [], now: day.start.addingTimeInterval(16)))
        XCTAssertNil(CameraClipRange(around: at, event: nil, longest: 300, day: day, missing: [day], now: day.end))
    }

    func testTheHandlesStopAtTheirLimits() throws {
        let at = day.start.addingTimeInterval(4000)
        var range = try clip(at)
        XCTAssertNil(range.stop(.end))
        range.move(.end, to: at.addingTimeInterval(1000))
        XCTAssertEqual(range.length, 300)
        XCTAssertEqual(range.stop(.end), .longest)
        range.move(.start, to: at.addingTimeInterval(-1000))
        XCTAssertEqual(range.length, 300)
        range.move(.start, to: at.addingTimeInterval(1000))
        XCTAssertEqual(range.length, CameraClipRange.shortest)
        // Not over a part without video.
        let holes = [DateInterval(start: at.addingTimeInterval(-60), duration: 40), DateInterval(start: at.addingTimeInterval(50), duration: 10)]
        range = try clip(at, missing: holes)
        range.move(.start, to: at.addingTimeInterval(-100))
        range.move(.end, to: at.addingTimeInterval(100))
        XCTAssertEqual(range.interval, DateInterval(start: holes[0].end, end: holes[1].start))
        XCTAssertEqual(range.stop(.start), .recorded)
        XCTAssertEqual(range.stop(.end), .recorded)
        // Moved as a whole it keeps its length.
        range.move(.start, to: at)
        range.move(.whole, to: at.addingTimeInterval(-500))
        XCTAssertEqual(range.interval, DateInterval(start: holes[0].end, duration: 50))
        range.move(.whole, to: at.addingTimeInterval(500))
        XCTAssertEqual(range.interval, DateInterval(start: at, duration: 50))
    }

    func testMarkingAtThePlayhead() throws {
        let at = day.start.addingTimeInterval(4000)
        var range = try clip(at)
        range.mark(.start, at: at)
        XCTAssertEqual(range.interval, DateInterval(start: at, duration: 15))
        // Beyond the end, the end goes along.
        range.mark(.start, at: at.addingTimeInterval(60))
        XCTAssertEqual(range.interval, DateInterval(start: at.addingTimeInterval(60), duration: 15))
        range.mark(.end, at: at)
        XCTAssertEqual(range.interval, DateInterval(start: at.addingTimeInterval(-15), duration: 15))
        range.mark(.end, at: at.addingTimeInterval(1000))
        XCTAssertEqual(range.interval, DateInterval(start: at.addingTimeInterval(700), duration: 300))
        range.mark(.end, at: day.end.addingTimeInterval(100))
        XCTAssertEqual(range.end, day.end)
        XCTAssertEqual(range.length, 300)
    }

    func testFindingTheHandles() throws {
        typealias R = CameraClipRange
        XCTAssertEqual(R.part(at: 90, start: 100, end: 160, handle: 44), .start)
        XCTAssertEqual(R.part(at: 130, start: 100, end: 160, handle: 44), .whole)
        XCTAssertEqual(R.part(at: 170, start: 100, end: 160, handle: 44), .end)
        XCTAssertNil(R.part(at: 40, start: 100, end: 160, handle: 44))
        // However short it is, each handle has its 44 points.
        for width in [1.0, 4, 20, 200] {
            let at = stride(from: 0.0, to: 500, by: 0.5).map { R.part(at: $0, start: 200, end: 200 + width, handle: 44) }
            XCTAssertGreaterThanOrEqual(at.filter { $0 == .start }.count, 88, "\(width)")
            XCTAssertGreaterThanOrEqual(at.filter { $0 == .end }.count, 88, "\(width)")
        }
        let at = day.start.addingTimeInterval(4000), marks = [at, at.addingTimeInterval(3)]
        XCTAssertEqual(R.snap(at.addingTimeInterval(2), to: marks, reach: 2), marks[1])
        XCTAssertEqual(R.snap(at.addingTimeInterval(6), to: marks, reach: 2), at.addingTimeInterval(6))
        let window = try clip(at).window(day: day)
        XCTAssertEqual(window.range.duration, 180)
        XCTAssertTrue(window.range.contains(at))
    }

    func testSteppingThroughDetectionsFromAMoment() {
        let events = [300.0, 200, 100].enumerated().map { i, at in
            CameraEvent(id: Int64(i), camera: "a", kinds: [.person], start: day.start.addingTimeInterval(at), end: nil)
        }
        func from(_ at: Double, _ later: Bool) -> Int64? { CameraStage.next(from: day.start.addingTimeInterval(at), in: events, later: later)?.id }
        XCTAssertEqual(from(150, true), 1)
        XCTAssertEqual(from(150, false), 2)
        // Playback of a detection begins 3 s before it: the next one is
        // another.
        XCTAssertEqual(from(197, true), 0)
        XCTAssertEqual(from(201, false), 2)
        XCTAssertNil(from(301, true))
    }

    func testTheStripCoversTheDayEarly() throws {
        let start = Date(timeIntervalSince1970: 1_767_225_600), day = DateInterval(start: start, duration: 86_400)
        let hole = DateInterval(start: start.addingTimeInterval(3600), duration: 1800)
        let dates = CameraStrip.dates(in: day, step: 900, missing: [hole], now: start.addingTimeInterval(43_200 + 60))
        XCTAssertEqual(Set(dates).count, dates.count)
        XCTAssertEqual(dates.count, 49 - 2)
        XCTAssertFalse(dates.contains { hole.start <= $0 && $0 < hole.end })
        // The first few are two hours apart, the latest first.
        XCTAssertEqual(dates.prefix(7).map { $0.timeIntervalSince(start) / 3600 }, [12, 10, 8, 6, 4, 2, 0])
        XCTAssertEqual(CameraStrip.dates(in: day, step: 0, missing: [], now: day.end), [])
        XCTAssertEqual(CameraStrip.dates(in: day, step: 900, missing: [], now: start.addingTimeInterval(-5)), [])
        XCTAssertEqual(try CameraFootage(from: Data(#"{"strip_ms":900000}"#.utf8)).strip, 900)
        XCTAssertNil(try CameraFootage(from: Data("{}".utf8)).strip)
    }
}
