@testable import AegisScene
import XCTest

/// The watchdog that writes every thread's stack when the main thread
/// stops answering.
final class HangWatchdogTests: XCTestCase {
    func testAHangIsSaidOnceAfterEnoughSilence() {
        var judge = HangJudge(silence: 3)
        XCTAssertEqual(judge.tick(answered: true), .waiting)
        XCTAssertEqual(judge.tick(answered: false), .waiting)
        XCTAssertEqual(judge.tick(answered: false), .waiting)
        XCTAssertEqual(judge.tick(answered: false), .hung(3))
        // Still silent: not said again.
        XCTAssertEqual(judge.tick(answered: false), .waiting)
        XCTAssertEqual(judge.tick(answered: false), .waiting)
        XCTAssertEqual(judge.tick(answered: true), .answered(5))
        XCTAssertEqual(judge.tick(answered: true), .waiting)
    }

    /// A hang still going is looked at twice more: at twice and four
    /// times the silence, then not again.
    func testAHangStillGoingIsLookedAtAgainTwice() {
        var judge = HangJudge(silence: 3)
        var verdicts: [HangJudge.Verdict] = []
        for _ in 0..<20 { verdicts.append(judge.tick(answered: false)) }
        XCTAssertEqual(verdicts.filter { $0 != .waiting }, [.hung(3), .still(6), .still(12)])
        XCTAssertEqual(judge.tick(answered: true), .answered(20))
    }

    func testAShortSilenceIsNotAHang() {
        var judge = HangJudge(silence: 3)
        for _ in 0..<10 {
            XCTAssertEqual(judge.tick(answered: false), .waiting)
            XCTAssertEqual(judge.tick(answered: false), .waiting)
            XCTAssertEqual(judge.tick(answered: true), .waiting)
        }
    }

    func testOnlyTheNewestReportsAreKept() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("hangs-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        for index in 0..<(HangWatchdog.kept + 4) {
            XCTAssertNotNil(HangWatchdog.write("report \(index)", in: directory, now: start.addingTimeInterval(Double(index))))
        }
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()
        XCTAssertEqual(names.count, HangWatchdog.kept)
        XCTAssertEqual(names.first, HangWatchdog.fileName(start.addingTimeInterval(4)))
    }

    /// Another thread's stack is read while it waits, with the function it
    /// waits in named.
    func testAnotherThreadsStackIsRead() throws {
        #if arch(arm64) || arch(x86_64)
        let parked = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        let thread = Thread {
            parked.signal()
            release.wait()
        }
        thread.name = "aegis.test.parked"
        thread.start()
        parked.wait()
        defer { release.signal() }
        Thread.sleep(forTimeInterval: 0.05)
        let stacks = HangWatchdog.stacks(main: 0)
        let found = try XCTUnwrap(stacks.first { $0.name == "aegis.test.parked" })
        XCTAssertGreaterThan(found.frames.count, 3)
        let lines = found.frames.enumerated().map { HangWatchdog.line($0.offset, $0.element) }.joined(separator: "\n")
        XCTAssertTrue(lines.contains("semaphore"), lines)
        #else
        throw XCTSkip("stacks are read on arm64 and x86_64")
        #endif
    }

    /// The whole of it: the main thread kept busy, a report on disk with
    /// the main thread's stack first, and the note that it answered again.
    @MainActor
    func testAStuckMainThreadLeavesAReport() throws {
        #if arch(arm64) || arch(x86_64)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("hangs-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let watchdog = HangWatchdog()
        watchdog.watch(directory: directory, interval: 0.05, silence: 4)
        defer { watchdog.stop() }
        // Answering: nothing is written.
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        XCTAssertEqual((try? FileManager.default.contentsOfDirectory(atPath: directory.path))?.count ?? 0, 0)
        // Stuck for well over eight looks (twice the silence), with room
        // for writing the first report on a busy machine.
        Thread.sleep(forTimeInterval: 2)
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        XCTAssertEqual(names.count, 1)
        let text = try String(contentsOf: directory.appendingPathComponent(try XCTUnwrap(names.first)), encoding: .utf8)
        XCTAssertTrue(text.contains("The main thread has not answered"), text)
        let main = try XCTUnwrap(text.range(of: "\nmain thread\n"))
        let rest = text[main.upperBound...]
        let stack = rest.range(of: "\n\n").map { rest[..<$0.lowerBound] } ?? rest
        XCTAssertTrue(stack.contains("sleep"), String(stack))
        // Looked at again while still stuck, its stack added.
        XCTAssertTrue(text.contains("Still silent after"), text)
        XCTAssertTrue(text.contains("\nmain thread, again\n"), text)
        XCTAssertTrue(text.contains("answered again"), text)
        #else
        throw XCTSkip("stacks are read on arm64 and x86_64")
        #endif
    }

    func testTheTrailKeepsTheLastNotesAndCountsRepeats() {
        let trail = HangTrail()
        let start = Date()
        for index in 0..<100 { trail.note("frame kind\(index)", now: start.addingTimeInterval(Double(index))) }
        let piece = start.addingTimeInterval(100)
        for step in 0..<30 { trail.note("frame streamDelta", now: piece.addingTimeInterval(Double(step) * 0.01)) }
        let lines = trail.lines(now: piece.addingTimeInterval(2))
        XCTAssertEqual(lines.count, HangTrail.kept)
        XCTAssertTrue(lines.last?.hasSuffix("frame streamDelta x30") ?? false, lines.last ?? "")
        XCTAssertTrue(lines.first?.contains("frame kind21") ?? false, lines.first ?? "")
        XCTAssertTrue(lines.last?.contains("2.00") ?? false)
    }

    func testAReportSaysWhatCameBefore() {
        HangTrail.shared.clear()
        HangTrail.shared.note("thread chosen, 12 rows in it, 5 threads open")
        let text = HangWatchdog.report(silent: 5, main: mach_thread_self())
        HangTrail.shared.clear()
        XCTAssertTrue(text.contains("Before it"))
        XCTAssertTrue(text.contains("thread chosen, 12 rows in it, 5 threads open"))
    }
}
