import AegisCore
import Foundation

// The demo's Board page (`--demo`, `--demo-page=6`): a split-flap board
// that goes through three invented messages, so the flip can be seen
// without a gateway or a board.

enum DemoBoard {
    static let page = HomePage(id: "board", name: "Board")
    static let widgetID = "plugin.vesta.board"
    static let rows = 3
    static let cols = 15
    /// Seconds a message stays up.
    static let dwell: UInt64 = 9

    /// A message as its lines are typed here: capitals, digits and
    /// punctuation as they are, `h` a heart, and `r o y g b v w` the
    /// colored flaps.
    struct Message {
        var lines: [String]
        var caption: String
    }

    static let messages = [
        Message(lines: ["GOOD MORNING", "COFFEE IS ON h", "roygbvw"], caption: "You · since 7:02 AM"),
        Message(lines: ["STANDUP AT 9:30", "ROOM 4", ""], caption: "Assistant · meeting · until 9:30 AM"),
        Message(lines: ["DINNER AT 6:30", "TACOS h", "BRING LIMES"], caption: "You · since 4:15 PM · held until 7:00 PM"),
    ]

    private static let marks: [Character: Int] = ["h": 62, "r": 63, "o": 64, "y": 65, "g": 66, "b": 67, "v": 68, "w": 69]

    /// One line as a row of codes, centered.
    static func row(_ line: String) -> [Int] {
        let codes = line.prefix(cols).map { marks[$0] ?? FlapCode.code(for: $0) ?? FlapCode.blank }
        let lead = (cols - codes.count) / 2
        return [Int](repeating: FlapCode.blank, count: lead) + codes
            + [Int](repeating: FlapCode.blank, count: cols - lead - codes.count)
    }

    static func widget(showing index: Int) -> SurfaceWidget {
        let message = messages[index % messages.count]
        let cells = (0..<rows).map { row in
            JSONValue.array(self.row(row < message.lines.count ? message.lines[row] : "").map { .number(Double($0)) })
        }
        let board: JSONValue = .object([
            "type": .string(FlapBoardSpec.nodeType), "id": .string("board"),
            "rows": .number(Double(rows)), "cols": .number(Double(cols)), "device": .string("note"),
            "cells": .array(cells), "caption": .string(message.caption),
        ])
        return SurfaceWidget(
            id: widgetID, title: "On the board", slot: HomeBoard.slot, order: 1, span: 2, page: page.id, root: board)
    }
}

extension AppModel {
    /// Demo only: the next message every few seconds.
    func startDemoBoard() {
        demoBoardTicker?.cancel()
        demoBoardTicker = Task { @MainActor [weak self] in
            var index = 0
            while !Task.isCancelled {
                do { try await Task.sleep(nanoseconds: DemoBoard.dwell * 1_000_000_000) } catch { return }
                guard let self, self.demoActive else { return }
                index += 1
                _ = self.home.apply(SurfaceOp(scope: HomeBoard.slot, op: "widget.put", rev: self.home.rev + 1, widget: DemoBoard.widget(showing: index)))
            }
        }
    }
}
