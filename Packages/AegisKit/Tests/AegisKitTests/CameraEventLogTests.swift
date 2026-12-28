import XCTest
@testable import AegisCore
@testable import AegisKit

@MainActor
final class CameraEventLogTests: XCTestCase {
    private let day = CameraDayLog.day(of: Date())

    private func event(_ id: Int64, after seconds: Double, ended: Bool = true) -> CameraEvent {
        let start = day.start.addingTimeInterval(seconds)
        return CameraEvent(id: id, camera: "a", kinds: [.person], start: start, end: ended ? start.addingTimeInterval(5) : nil)
    }

    private func page(_ events: [CameraEvent], next: String? = nil) -> CameraEventPage {
        CameraEventPage(events: events, next: next, watched: [DateInterval(start: day.start, end: Date())], listening: true, days: 9)
    }

    func testReadsEveryPageOnceAndThenFollowsFrames() async {
        let log = CameraEventLog()
        var asked: [String?] = []
        let read: (String?) async throws -> CameraEventPage = { before in
            asked.append(before)
            return before == nil ? self.page([self.event(3, after: 30), self.event(2, after: 20)], next: "p2") : self.page([self.event(1, after: 10)])
        }
        await log.load(day, page: read)
        await log.load(day, page: read)
        XCTAssertEqual(asked, [nil, "p2"], "read again although nothing was missed")
        XCTAssertEqual(log.days[day.start]?.log.events.map(\.id), [3, 2, 1])
        XCTAssertEqual(log.keeps, 9)
        log.take(CameraEventIn(detection: event(4, after: 40, ended: false)))
        log.take(CameraEventIn(detection: event(4, after: 40)))
        XCTAssertEqual(log.days[day.start]?.log.events.map(\.id), [4, 3, 2, 1])
        log.take(CameraEventIn(listening: false))
        XCTAssertEqual(log.days[day.start]?.log.listening, false)
        log.reconnected()
        await log.load(day, page: read)
        XCTAssertEqual(asked.count, 4, "not read again after a reconnect")
    }

    /// A frame that arrives while the day is being read is not lost to an
    /// answer written before it.
    func testAFrameDuringTheReading() async {
        let log = CameraEventLog()
        await log.load(day) { _ in
            log.take(CameraEventIn(detection: self.event(2, after: 20)))
            log.take(CameraEventIn(detection: self.event(1, after: 10)))
            return self.page([self.event(1, after: 10, ended: false)])
        }
        XCTAssertEqual(log.days[day.start]?.log.events.map(\.id), [2, 1])
        XCTAssertNotNil(log.days[day.start]?.log.events.last?.end)
    }

    func testAFailureKeepsWhatWasThereAndIsTriedAgain() async {
        let log = CameraEventLog()
        await log.load(day) { _ in self.page([self.event(1, after: 10)]) }
        log.reconnected()
        await log.load(day) { _ in throw CameraFailure.upstream }
        XCTAssertEqual(log.days[day.start]?.failure, .upstream)
        XCTAssertEqual(log.days[day.start]?.log.events.count, 1)
        await log.load(day) { _ in self.page([]) }
        XCTAssertNil(log.days[day.start]?.failure)
        log.forget()
        XCTAssertTrue(log.days.isEmpty)
    }

    func testAnEndlessDayIsCutAndSaysSo() async {
        let log = CameraEventLog()
        var id: Int64 = 0
        await log.load(day) { _ in
            id += 1
            return self.page([self.event(id, after: Double(id))], next: "more")
        }
        XCTAssertEqual(id, Int64(CameraEventLog.maxPages))
        XCTAssertEqual(log.days[day.start]?.log.complete, false)
    }
}
