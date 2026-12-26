import AegisCore
@testable import AegisScene
import XCTest

/// A board moves and sounds only where it is being looked at.
@MainActor
final class FlapBoardVisibilityTests: XCTestCase {
    private let blank = [Int](repeating: FlapCode.blank, count: 6)
    private let hello = [8, 5, 12, 12, 15, 0]
    private let world = [23, 15, 18, 12, 4, 0]

    func testFlipsInViewAndSettles() throws {
        var board = FlapBoardState()
        let run = try XCTUnwrap(board.sync(to: hello, inView: true, reduceMotion: false, now: 100))
        XCTAssertEqual(run.from, blank)
        XCTAssertEqual(run.to, hello)
        XCTAssertEqual(board.run, run)
        // The same cells again start nothing.
        XCTAssertNil(board.sync(to: hello, inView: true, reduceMotion: false, now: 100.1))
        XCTAssertEqual(board.run, run)
        board.finish(run)
        XCTAssertNil(board.run)
        XCTAssertEqual(board.shown, hello)
    }

    func testAChangeOutOfViewWaitsAndFlipsOnReturn() throws {
        var board = FlapBoardState()
        let first = try XCTUnwrap(board.sync(to: hello, inView: true, reduceMotion: false, now: 0))
        board.finish(first)

        // Another page, the canvas over it, the app in the background, the
        // window not in use: nothing starts and nothing is to be sounded.
        XCTAssertNil(board.sync(to: world, inView: false, reduceMotion: false, now: 50))
        XCTAssertNil(board.run)
        XCTAssertEqual(board.shown, hello)

        let back = try XCTUnwrap(board.sync(to: world, inView: true, reduceMotion: false, now: 60))
        XCTAssertEqual(back.from, hello)
        XCTAssertEqual(back.to, world)
        XCTAssertEqual(back.start, 60)
    }

    func testLeavingMidFlipEndsItAtItsFinalState() throws {
        var board = FlapBoardState()
        let run = try XCTUnwrap(board.sync(to: hello, inView: true, reduceMotion: false, now: 0))
        let ended = board.leave()
        XCTAssertEqual(ended, run)
        XCTAssertNil(board.run)
        XCTAssertEqual(board.shown, hello)
        // Back with nothing new: the final state, and no second flip.
        XCTAssertNil(board.sync(to: hello, inView: true, reduceMotion: false, now: 1))
        XCTAssertNil(board.run)
        // Leaving again has nothing to stop.
        XCTAssertNil(board.leave())
        // The run that was cut short cannot settle the board later.
        XCTAssertNotNil(board.sync(to: world, inView: true, reduceMotion: false, now: 2))
        board.finish(run)
        XCTAssertNotNil(board.run)
    }

    func testLeavingMidFlipThenAChangeFlipsFromTheFinalState() throws {
        var board = FlapBoardState()
        _ = board.sync(to: hello, inView: true, reduceMotion: false, now: 0)
        _ = board.leave()
        XCTAssertNil(board.sync(to: world, inView: false, reduceMotion: false, now: 1))
        let back = try XCTUnwrap(board.sync(to: world, inView: true, reduceMotion: false, now: 2))
        XCTAssertEqual(back.from, hello)
    }

    func testReduceMotionNeverRuns() {
        var board = FlapBoardState()
        XCTAssertNil(board.sync(to: hello, inView: true, reduceMotion: true, now: 0))
        XCTAssertNil(board.run)
        XCTAssertEqual(board.shown, hello)
    }

    /// Stopping a run ends its clacks at once, those still to come as well.
    func testStopSilencesARunAtOnce() async throws {
        let sound = FlapSound.shared
        let was = sound.enabled
        sound.enabled = true
        defer { sound.enabled = was; sound.stop() }

        let far = [Int](repeating: 30, count: 6)
        let run = FlapRun(from: blank, to: far, start: Date().timeIntervalSinceReferenceDate)
        XCTAssertGreaterThan(run.longest, 15)
        sound.play(run)
        guard sound.soundingRun == run else { throw XCTSkip("No audio output to make players for.") }
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertGreaterThan(sound.clacks, 0)
        // A machine busy with the other tests can sleep through the whole run;
        // then there is nothing left to stop.
        guard Date().timeIntervalSinceReferenceDate < run.end - 0.5 else {
            throw XCTSkip("The run ended before it could be stopped.")
        }

        // Another board's run is not this one: nothing stops.
        sound.stop(FlapRun(from: blank, to: hello, start: 0))
        XCTAssertEqual(sound.soundingRun, run)

        sound.stop(run)
        let heard = sound.clacks
        XCTAssertNil(sound.soundingRun)
        try await Task.sleep(nanoseconds: 400_000_000)
        XCTAssertEqual(sound.clacks, heard)
    }
}
