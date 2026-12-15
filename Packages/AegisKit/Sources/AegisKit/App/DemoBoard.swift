import AegisCore
import Foundation

// The demo's Board page (`--demo`, `--demo-page=6`): a split-flap board
// that goes through three invented messages, so the flip can be seen
// without a gateway or a board, and the board plugin's other tiles with
// invented content: Compose (Send writes on the demo board), Up next,
// the assistant's limits and History.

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
        let cells = (0..<rows).map { row in self.row(row < message.lines.count ? message.lines[row] : "") }
        return widget(cells: cells.flatMap { $0 }, caption: message.caption)
    }

    /// The board tile showing `cells` (rows × cols codes).
    static func widget(cells: [Int], caption: String) -> SurfaceWidget {
        let grid = (0..<rows).map { row in
            JSONValue.array((0..<cols).map { col in
                let at = row * cols + col
                return .number(Double(at < cells.count ? cells[at] : FlapCode.blank))
            })
        }
        let board: JSONValue = .object([
            "type": .string(FlapBoardSpec.nodeType), "id": .string("board"),
            "rows": .number(Double(rows)), "cols": .number(Double(cols)), "device": .string("note"),
            "cells": .array(grid), "caption": .string(caption),
        ])
        return SurfaceWidget(
            id: widgetID, title: "On the board", slot: HomeBoard.slot, order: 1, span: 2, page: page.id, root: board)
    }

    static let repeats = ["once": "Once", "daily": "Every day", "weekdays": "Weekdays", "weekends": "Weekends"]

    /// A message as a list row: its lines on one, in the board's letters.
    static func row(_ text: String, subtitle: String, meta: String? = nil, icon: String? = nil) -> JSONValue {
        let title = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces).uppercased() }
            .filter { !$0.isEmpty }.joined(separator: " / ")
        var row: [String: JSONValue] = [
            "id": .string("demo-\(UUID().uuidString.prefix(8))"), "title": .string(title),
            "title_style": .string("mono"), "subtitle": .string(subtitle),
        ]
        if let meta { row["meta"] = .string(meta) }
        if let icon { row["icon"] = .string(icon) }
        return .object(row)
    }

    /// "07:30" as "7:30 AM"; anything else as it is.
    static func clock(_ time: String) -> String {
        let parts = time.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2, (0..<24).contains(parts[0]), (0..<60).contains(parts[1]) else { return time }
        let hour = parts[0] % 12 == 0 ? 12 : parts[0] % 12
        return String(format: "%d:%02d %@", hour, parts[1], parts[0] < 12 ? "AM" : "PM")
    }

    /// `node` with `row` first in the list whose id is `list`.
    static func adding(_ row: JSONValue, toList list: String, in node: JSONValue) -> JSONValue {
        guard case .object(var object) = node else { return node }
        if object["type"] == .string("list"), object["id"] == .string(list) {
            var items: [JSONValue] = []
            if case .array(let old)? = object["items"] { items = old }
            object["items"] = .array([row] + items)
            return .object(object)
        }
        if case .array(let children)? = object["children"] {
            object["children"] = .array(children.map { adding(row, toList: list, in: $0) })
        }
        return .object(object)
    }

    private static let blankRow = "[" + [String](repeating: "0", count: cols).joined(separator: ",") + "]"

    private static let scheduleForm = """
    {"title":"Schedule this message","fields":[
      {"name":"at","label":"Time","kind":"time","default":"07:00"},
      {"name":"repeat","label":"Repeat","kind":"choice","default":"daily","options":[
        {"value":"once","label":"Once"},{"value":"daily","label":"Every day"},
        {"value":"weekdays","label":"Weekdays"},{"value":"weekends","label":"Weekends"}]}]}
    """

    /// The page's other tiles, as the board plugin draws them.
    static let widgets = """
    {"id":"plugin.vesta.compose","title":"Compose","slot":"home","order":2,"page":"board","root":
      {"type":"stack","axis":"v","gap":8,"children":[
        {"type":"flapboard","id":"draft","rows":3,"cols":15,"device":"note","cells":[\(blankRow),\(blankRow),\(blankRow)],
         "compose":{"placeholder":"Write a message: 3 lines of 15","text":"","align":"left","rev":1,"actions":[
           {"id":"send","label":"Send","style":"primary","plugin":{"tool":"send","args":{"text":"{{input.text}}","align":"{{input.align}}"}}},
           {"id":"save","label":"Save","plugin":{"tool":"saved_add","args":{"text":"{{input.text}}","align":"{{input.align}}"}}},
           {"id":"later","label":"Schedule","form":\(scheduleForm),
            "plugin":{"tool":"schedule_add","args":{"text":"{{input.text}}","align":"{{input.align}}","at":"{{form.at}}","repeat":"{{form.repeat}}"}}},
           {"id":"discard","label":"Discard","plugin":{"tool":"draft_set","args":{"text":""}}}]}},
        {"type":"list","id":"saved","empty":"Nothing saved",
         "actions":[{"id":"show","label":"Show now","icon":"eye","tone":"accent","effect":"keep","local":true},
                    {"id":"remove","label":"Remove","icon":"trash","tone":"crit","effect":"remove","local":true}],
         "leading":["show"],"trailing":["remove"],
         "items":[{"id":"s1","title":"BACK IN 10","title_style":"mono","subtitle":"Saved"},
                  {"id":"s2","title":"DO NOT DISTURB","title_style":"mono","subtitle":"Saved"},
                  {"id":"s3","title":"MOVIE NIGHT ♥","title_style":"mono","subtitle":"Saved"}]}]}},
    {"id":"plugin.vesta.next","title":"Up next","slot":"home","order":3,"page":"board","root":
      {"type":"stack","axis":"v","gap":8,"children":[
        {"type":"list","id":"schedule","empty":"Nothing scheduled",
         "actions":[{"id":"show","label":"Show now","icon":"eye","tone":"accent","effect":"keep","local":true},
                    {"id":"retime","label":"Change time","icon":"clock","tone":"info","effect":"keep","local":true,
                     "form":{"title":"Change the time","fields":[{"name":"at","label":"Time","kind":"time","default":"07:00"}]}},
                    {"id":"skip","label":"Skip next","icon":"mute","tone":"warn","effect":"keep","local":true},
                    {"id":"remove","label":"Remove","icon":"trash","tone":"crit","effect":"remove","local":true,"confirm":"Remove this scheduled message?"}],
         "leading":["show"],"trailing":["remove","skip"],"menu":["retime"],
         "items":[{"id":"n1","title":"GOOD MORNING","title_style":"mono","subtitle":"Every day","meta":"7:00 AM","icon":"clock"},
                  {"id":"n2","title":"TRASH DAY","title_style":"mono","subtitle":"Once · Thursday","meta":"6:30 AM","icon":"clock"},
                  {"id":"n3","title":"LIGHTS OUT","title_style":"mono","subtitle":"Weekdays","meta":"10:00 PM","icon":"clock"}]},
        {"type":"action","action_id":"add","label":"Add a scheduled message"}]}},
    {"id":"plugin.vesta.jules","title":"Assistant may post","slot":"home","order":4,"page":"board","root":
      {"type":"stack","axis":"v","gap":8,"children":[
        {"type":"list","id":"limits","items":[
          {"id":"enabled","title":"Assistant may post","meta":"On","icon":"check"},
          {"id":"kind_brief","title":"Morning brief","meta":"On","icon":"check"},
          {"id":"kind_meeting","title":"Next meeting","meta":"On","icon":"check"},
          {"id":"kind_nudge","title":"Journal nudges","meta":"Off","tone":"muted"},
          {"id":"kind_alert","title":"Alerts","meta":"On","icon":"check"},
          {"id":"kind_idle","title":"Idle lines","meta":"Off","tone":"muted"}]},
        {"type":"text","style":"caption","value":"Quiet 10 PM to 7 AM. At most 2 an hour. Never over a held message."}]}},
    {"id":"plugin.vesta.history","title":"History","slot":"home","order":5,"page":"board","root":
      {"type":"list","id":"history","empty":"Nothing yet",
       "actions":[{"id":"show","label":"Show now","icon":"eye","tone":"accent","effect":"keep","local":true}],
       "trailing":["show"],
       "items":[{"id":"h1","title":"GOOD MORNING","title_style":"mono","subtitle":"You · Shown","meta":"7:02 AM","icon":"check"},
                {"id":"h2","title":"STANDUP AT 9:30","title_style":"mono","subtitle":"Assistant · Next meeting · Shown","meta":"9:15 AM","icon":"check"},
                {"id":"h3","title":"STRETCH","title_style":"mono","subtitle":"Assistant · Journal nudges · Refused: nudges are off","meta":"11:40 AM","icon":"trash","tone":"muted"},
                {"id":"h4","title":"DINNER AT 6:30","title_style":"mono","subtitle":"You · Shown","meta":"4:15 PM","icon":"check"}]}}
    """
}

extension AppModel {
    /// Demo only: a button under the Compose tile's field. Send puts what
    /// was typed on the demo board, which then stops going through its
    /// own messages. Save adds it to the saved messages under the field
    /// and Schedule to Up next, on this device only.
    func demoBoardAction(_ action: String, cells: [Int], text: String, form: [String: String]) {
        guard demoActive else { return }
        switch action {
        case "send":
            demoBoardTicker?.cancel()
            demoBoardTicker = nil
            demoPut(DemoBoard.widget(cells: cells, caption: "You · just now"))
        case "save":
            demoAddRow(DemoBoard.row(text, subtitle: "Saved"), toList: "saved", in: "plugin.vesta.compose")
        case "later":
            let row = DemoBoard.row(
                text, subtitle: DemoBoard.repeats[form["repeat"] ?? ""] ?? "Once",
                meta: DemoBoard.clock(form["at"] ?? ""), icon: "clock")
            demoAddRow(row, toList: "schedule", in: "plugin.vesta.next")
        default:
            break
        }
    }

    private func demoPut(_ widget: SurfaceWidget) {
        _ = home.apply(SurfaceOp(scope: HomeBoard.slot, op: "widget.put", rev: home.rev + 1, widget: widget))
    }

    /// Adds a row to the top of the list called `list` in a demo tile.
    private func demoAddRow(_ row: JSONValue, toList list: String, in widgetID: String) {
        guard var widget = home.widgets.first(where: { $0.id == widgetID }) else { return }
        widget.root = DemoBoard.adding(row, toList: list, in: widget.root)
        demoPut(widget)
    }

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
