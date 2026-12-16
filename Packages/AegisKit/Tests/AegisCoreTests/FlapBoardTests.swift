import XCTest
@testable import AegisCore

final class FlapBoardTests: XCTestCase {
    private func node(_ json: String) throws -> SceneNode {
        try XCTUnwrap(SceneNode(try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))))
    }

    func testTheCapabilityIsDeclaredForOwnersAndMembers() {
        XCTAssertEqual(Capability.surfaceFlapV1, "surface.flap.v1")
        XCTAssertTrue(Capability.declared.contains(Capability.surfaceFlapV1))
    }

    /// The same table as Conduit's surface/flapboard_legacy.go.
    func testTheCodeTable() {
        let all = String((0..<FlapCode.count).map { FlapCode.character($0) })
        XCTAssertEqual(all, " ABCDEFGHIJKLMNOPQRSTUVWXYZ1234567890!@#$()*- +&=;: '\"%,.  /? \u{2665}\u{25A0}\u{25A0}\u{25A0}\u{25A0}\u{25A0}\u{25A0}\u{25A0} \u{25A0}")
        XCTAssertEqual(FlapCode.face(62, device: .note), .heart)
        XCTAssertEqual(FlapCode.face(62, device: .flagship), .glyph("\u{00B0}"))
        XCTAssertEqual(FlapCode.face(63), .fill(.red))
        XCTAssertEqual(FlapCode.face(69), .fill(.white))
        XCTAssertEqual(FlapCode.face(70), .blank)
        XCTAssertEqual(FlapCode.face(71), .fill(.white))
        for unused in [45, 51, 57, 58, 61, -1, 72, 500] {
            XCTAssertEqual(FlapCode.face(unused), .blank, "code \(unused)")
        }
        XCTAssertEqual(FlapCode.code(for: "A"), 1)
        XCTAssertEqual(FlapCode.code(for: "z"), 26)
        XCTAssertEqual(FlapCode.code(for: "0"), 36)
        XCTAssertEqual(FlapCode.code(for: "9"), 35)
        XCTAssertEqual(FlapCode.code(for: "*"), 43)
        XCTAssertEqual(FlapCode.code(for: "?"), 60)
        XCTAssertEqual(FlapCode.code(for: " "), 0)
        XCTAssertNil(FlapCode.code(for: "~"))
        // Every glyph reads back as its own code.
        for code in 1...60 {
            if case .glyph(let glyph) = FlapCode.face(code) {
                XCTAssertEqual(FlapCode.code(for: glyph), code)
            }
        }
    }

    func testANodeIsRead() throws {
        let spec = try XCTUnwrap(FlapBoardSpec(node(#"""
            {"type": "flapboard", "id": "b", "rows": 2, "cols": 3, "device": "flagship",
             "cells": [[8, 9, 0], [63, 62, 60]], "caption": " You · since 9:41 AM ", "detail": "More."}
            """#)))
        XCTAssertEqual(spec.rows, 2)
        XCTAssertEqual(spec.cols, 3)
        XCTAssertEqual(spec.cells, [8, 9, 0, 63, 62, 60])
        XCTAssertEqual(spec.device, .flagship)
        XCTAssertEqual(spec.caption, "You · since 9:41 AM")
        XCTAssertEqual(spec.detail, "More.")
        XCTAssertEqual(spec.lines, ["HI", "\u{25A0}\u{00B0}?"])
        XCTAssertEqual(spec.spoken, "HI, \u{25A0}\u{00B0}?")
    }

    /// A gateway validates a board. One that did not is still drawn.
    func testAMalformedNodeIsReadLeniently() throws {
        let spec = try XCTUnwrap(FlapBoardSpec(node(#"""
            {"type": "flapboard", "rows": 2, "cols": 3, "device": "tv", "caption": "  ",
             "cells": [[8, 99, -4, 5, 5], "x"]}
            """#)))
        XCTAssertEqual(spec.cells, [8, 0, 0, 0, 0, 0])
        XCTAssertEqual(spec.device, .note)
        XCTAssertNil(spec.caption)
        XCTAssertEqual(spec.spoken, "H")
        XCTAssertEqual(try XCTUnwrap(FlapBoardSpec(node(#"{"type": "flapboard", "rows": 1, "cols": 2}"#))).spoken, "Blank")

        for bad in [
            #"{"type": "flapboard", "cols": 3, "cells": []}"#,
            #"{"type": "flapboard", "rows": 0, "cols": 3}"#,
            #"{"type": "flapboard", "rows": 7, "cols": 3}"#,
            #"{"type": "flapboard", "rows": 1, "cols": 23}"#,
            #"{"type": "flapboard", "rows": 1.5, "cols": 3}"#,
            #"{"type": "text", "rows": 1, "cols": 3}"#,
        ] {
            XCTAssertNil(FlapBoardSpec(try node(bad)), bad)
        }
    }

    func testACellStepsUpThroughTheCodesAndStops() {
        // A (1) to D (4): three flaps. Blank to blank: none. ? (60) to A:
        // up through the colors and round, 13 flaps.
        let run = FlapRun(from: [1, 0, 60], to: [4, 0, 1], start: 100)
        XCTAssertEqual(run.steps(0), 3)
        XCTAssertEqual(run.steps(1), 0)
        XCTAssertEqual(run.steps(2), 13)
        XCTAssertEqual(run.longest, 13)
        XCTAssertEqual(run.duration, 13 * FlapRun.step, accuracy: 1e-9)
        XCTAssertEqual(run.end, 100 + 13 * FlapRun.step, accuracy: 1e-9)

        // Before the start nothing has moved.
        XCTAssertEqual(run.cell(0, at: 99), FlapRun.Cell(code: 1, previous: 1, fraction: 0, moving: true))
        XCTAssertEqual(run.cell(1, at: 99), FlapRun.Cell(code: 0, previous: 0, fraction: 0, moving: false))

        // Half way down the first flap: B is being uncovered as A falls.
        let first = run.cell(0, at: 100 + FlapRun.step * 0.5)
        XCTAssertEqual(first.code, 2)
        XCTAssertEqual(first.previous, 1)
        XCTAssertEqual(first.fraction, 0.5, accuracy: 1e-9)
        XCTAssertTrue(first.moving)

        // The third flap: D over C.
        let third = run.cell(0, at: 100 + FlapRun.step * 2.25)
        XCTAssertEqual(third.code, 4)
        XCTAssertEqual(third.previous, 3)
        XCTAssertEqual(third.fraction, 0.25, accuracy: 1e-9)

        // Done, while the third cell is still going.
        XCTAssertEqual(run.cell(0, at: 100 + FlapRun.step * 3.01), FlapRun.Cell(code: 4, previous: 4, fraction: 0, moving: false))
        XCTAssertTrue(run.cell(2, at: 100 + FlapRun.step * 3.01).moving)
        // It wraps after the last code.
        XCTAssertEqual(run.cell(2, at: 100 + FlapRun.step * 11.5).code, 0)
        XCTAssertEqual(run.cell(2, at: 100 + FlapRun.step * 11.5).previous, 71)
        XCTAssertEqual(run.cell(2, at: 100 + FlapRun.step * 12.5).code, 1)
        // And everything is settled at the end and long after.
        XCTAssertEqual(run.codes(at: run.end + 0.001), [4, 0, 1])
        XCTAssertEqual(run.codes(at: run.end + 1_000_000), [4, 0, 1])
    }

    func testEveryCellGoesThroughEachCodeInOrder() {
        let run = FlapRun(from: [50], to: [49], start: 0)
        XCTAssertEqual(run.steps(0), 71)
        var seen: [Int] = []
        for step in 0..<71 {
            seen.append(run.cell(0, at: (Double(step) + 0.5) * FlapRun.step).code)
        }
        XCTAssertEqual(seen, (1...71).map { (50 + $0) % 72 })
    }

    /// A change in the middle of a run starts from what the cells are
    /// turning to, not from where the run began.
    func testAChangeMidRunStartsFromWhereTheCellsAre() {
        let run = FlapRun(from: [1, 1], to: [10, 2], start: 0)
        let now = FlapRun.step * 4.5
        XCTAssertEqual(run.codes(at: now), [6, 2])
        let next = FlapRun(from: run.codes(at: now), to: [1, 2], start: now)
        XCTAssertEqual(next.steps(0), 67)
        XCTAssertEqual(next.steps(1), 0)
    }

    func testBoardsOfDifferentSizesArePadded() {
        let run = FlapRun(from: [1], to: [1, 2, 3], start: 0)
        XCTAssertEqual(run.from, [1, 0, 0])
        XCTAssertEqual(run.longest, 3)
        XCTAssertEqual(FlapRun(from: [], to: [], start: 0).longest, 0)
    }

    func testTheRattleThinsOutAsCellsStop() {
        let run = FlapRun(from: [0, 0, 0, 0], to: [1, 2, 2, 5], start: 0)
        XCTAssertEqual((0..<6).map(run.moving(atStep:)), [4, 3, 1, 1, 1, 0])
        XCTAssertEqual([0, 1, 3, 4, 14, 15, 45, 132].map(FlapClack.voices(moving:)), [0, 1, 1, 2, 2, 3, 3, 3])
    }

    func testTheClackIsAShortQuietSound() {
        for variant in 0..<FlapClack.variants {
            let samples = FlapClack.samples(variant: variant)
            let seconds = Double(samples.count) / Double(FlapClack.sampleRate)
            XCTAssertLessThan(seconds, FlapRun.step, "a clack is over before the next flap")
            let peak = samples.map { abs(Int($0)) }.max() ?? 0
            XCTAssertGreaterThan(peak, Int(Int16.max) / 20)
            XCTAssertLessThan(peak, Int(Int16.max) * 3 / 4)
            // It starts and ends at rest, so it does not click.
            XCTAssertEqual(samples.first, 0)
            XCTAssertEqual(samples.last, 0)
            // The same on every launch.
            XCTAssertEqual(samples, FlapClack.samples(variant: variant))
            let wav = FlapClack.wav(variant: variant)
            XCTAssertEqual(wav.count, 44 + samples.count * 2)
            XCTAssertEqual(String(decoding: wav.prefix(4), as: UTF8.self), "RIFF")
        }
        XCTAssertNotEqual(FlapClack.samples(variant: 0), FlapClack.samples(variant: 1))
    }
}
