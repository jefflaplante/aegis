import XCTest
@testable import AegisCore

final class FlapComposeTests: XCTestCase {
    private func node(_ json: String) throws -> SceneNode {
        try XCTUnwrap(SceneNode(try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))))
    }

    private func object<T: Encodable>(_ frame: T) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(frame)) as? [String: Any])
    }

    private let board = """
    {"type":"flapboard","id":"draft","rows":3,"cols":15,"device":"note",
     "cells":[[0,0,0,0,0,0,0,0,0,0,0,0,0,0,0],[0,0,0,0,0,0,0,0,0,0,0,0,0,0,0],[0,0,0,0,0,0,0,0,0,0,0,0,0,0,0]],
     "compose":{"placeholder":"Write a message","text":"rain at 4\\nbring a coat","align":"center","rev":7,"actions":[
       {"id":"send","label":"Send","style":"primary","plugin":{"tool":"send","args":{"text":"{{input.text}}","align":"{{input.align}}"}}},
       {"id":"later","label":"Schedule","form":{"title":"Schedule this message","fields":[
          {"name":"at","label":"Time","kind":"time","default":"07:00"},
          {"name":"repeat","label":"Repeat","kind":"choice","default":"daily","options":[{"value":"once","label":"Once"},{"value":"daily","label":"Every day"}]}]},
        "plugin":{"tool":"schedule_add","args":{"text":"{{input.text}}","at":"{{form.at}}","repeat":"{{form.repeat}}"}}},
       {"id":"discard","label":"Discard","confirm":"Discard this draft?","plugin":{"tool":"draft_set","args":{"text":""}}},
       {"id":"odd","label":"Odd","form":{"fields":[{"name":"day","label":"Day","kind":"date"}]},"plugin":{"tool":"x","args":{"d":"{{form.day}}"}}},
       {"id":"fifth","label":"Fifth","plugin":{"tool":"x","args":{}}}]}}
    """

    func testReadsTheComposeField() throws {
        let compose = try XCTUnwrap(FlapComposeSpec(try node(board)))
        XCTAssertEqual(compose.placeholder, "Write a message")
        XCTAssertEqual(compose.text, "rain at 4\nbring a coat")
        XCTAssertEqual(compose.align, .center)
        XCTAssertEqual(compose.rev, 7)
        // Four at most.
        XCTAssertEqual(compose.actions.map(\.id), ["send", "later", "discard", "odd"])
        XCTAssertTrue(compose.actions[0].primary)
        XCTAssertTrue(compose.actions[0].usesText)
        XCTAssertNil(compose.actions[0].form)
        XCTAssertEqual(compose.actions[1].form?.fields.map(\.name), ["at", "repeat"])
        XCTAssertEqual(compose.actions[2].confirm, "Discard this draft?")
        XCTAssertFalse(compose.actions[2].usesText)
        // A form with a kind this build does not know cannot be filled in.
        XCTAssertTrue(compose.actions[3].unusable)
        XCTAssertFalse(compose.actions[1].unusable)

        // A board without the field, and one whose field has no action.
        XCTAssertNil(FlapComposeSpec(try node(#"{"type":"flapboard","rows":1,"cols":1,"cells":[[0]]}"#)))
        XCTAssertNil(FlapComposeSpec(try node(#"{"type":"flapboard","id":"b","rows":1,"cols":1,"cells":[[0]],"compose":{"actions":[]}}"#)))
    }

    func testCleansWhatIsSent() {
        XCTAssertEqual(FlapComposeSpec.clean(" dinner\tat 7 \r\nbring wine\n\n"), "dinner at 7\nbring wine")
        XCTAssertEqual(FlapComposeSpec.clean("\nsecond row"), "\nsecond row")
        XCTAssertNil(FlapComposeSpec.clean(""))
        XCTAssertNil(FlapComposeSpec.clean(" \n \n"))
        // The gateway counts two characters for every line break.
        XCTAssertNotNil(FlapComposeSpec.clean(String(repeating: "x", count: 249) + "\n" + String(repeating: "y", count: 249)))
        XCTAssertNil(FlapComposeSpec.clean(String(repeating: "x", count: 249) + "\n" + String(repeating: "y", count: 250)))
    }

    func testTheForm() throws {
        let form = try XCTUnwrap(try XCTUnwrap(FlapComposeSpec(try node(board))).actions[1].form)
        XCTAssertEqual(form.title, "Schedule this message")
        XCTAssertEqual(form.start, ["at": "07:00", "repeat": "daily"])
        XCTAssertEqual(form.clean(["at": "18:30", "repeat": "once"]), ["at": "18:30", "repeat": "once"])
        XCTAssertNil(form.clean(["at": "24:00", "repeat": "once"]))
        XCTAssertNil(form.clean(["at": "7:00", "repeat": "once"]))
        XCTAssertNil(form.clean(["at": "18:30", "repeat": "hourly"]))
        XCTAssertNil(form.clean(["at": "18:30"]))

        let text = ActionForm(fields: [
            .init(name: "note", label: "Note", kind: .text, optional: true),
            .init(name: "name", label: "Name", kind: .text),
            .init(name: "at", label: "Time", kind: .time, initial: "noon"),
        ])
        // A default the field would not take is not where it starts.
        XCTAssertEqual(text.start, ["note": "", "name": "", "at": "12:00"])
        XCTAssertNil(text.clean(text.start))
        XCTAssertEqual(text.clean(["name": " Rex\t", "at": "06:05"]), ["note": "", "name": "Rex", "at": "06:05"])

        XCTAssertEqual(ActionForm.minutes("00:00"), 0)
        XCTAssertEqual(ActionForm.minutes("23:59"), 1439)
        XCTAssertNil(ActionForm.minutes("23:60"))
        XCTAssertNil(ActionForm.minutes("ab:cd"))
        XCTAssertEqual(ActionForm.time(minutes: 425), "07:05")
        XCTAssertEqual(ActionForm.time(minutes: 1440), "00:00")

        // No form, no fields, a choice without options, a duplicate name.
        let decode = { (json: String) in try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8)) }
        XCTAssertNil(ActionForm(nil))
        XCTAssertNil(ActionForm(try decode(#"{"fields":[]}"#)))
        XCTAssertNil(ActionForm(try decode(#"{"fields":[{"name":"a","label":"A","kind":"choice"}]}"#)))
        XCTAssertNil(ActionForm(try decode(#"{"fields":[{"name":"a","label":"A","kind":"text"},{"name":"a","label":"B","kind":"text"}]}"#)))
    }

    func testFrames() throws {
        var outbox = ListOutbox()
        let frame = outbox.board(
            opID: "op-1", widgetID: "plugin.vesta.compose", nodeID: "draft", action: "later", label: "Schedule",
            text: "trash day", align: .center, form: ["at": "06:30", "repeat": "weekdays"])
        let sent = try object(frame)
        XCTAssertEqual(sent["type"] as? String, "surface_board_action")
        XCTAssertEqual(sent["scope"] as? String, "home")
        XCTAssertEqual(sent["widget_id"] as? String, "plugin.vesta.compose")
        XCTAssertEqual(sent["node_id"] as? String, "draft")
        XCTAssertEqual(sent["action"] as? String, "later")
        XCTAssertEqual(sent["text"] as? String, "trash day")
        XCTAssertEqual(sent["align"] as? String, "center")
        XCTAssertEqual(sent["form"] as? [String: String], ["at": "06:30", "repeat": "weekdays"])
        XCTAssertEqual(sent["op_id"] as? String, "op-1")

        // It waits like a compose line, and is sent again as itself.
        XCTAssertEqual(outbox.boardSending(widgetID: "plugin.vesta.compose", nodeID: "draft"), "later")
        XCTAssertNil(outbox.boardSending(widgetID: "plugin.vesta.compose", nodeID: "other"))
        XCTAssertEqual(outbox.unanswered(), [.board(frame)])
        let state = outbox.states(widgetID: "plugin.vesta.compose", nodeID: "draft", gateway: [:])
        XCTAssertEqual(state[ListInput.composeItemID]?.pending, "later")

        // An action that takes no text sends none.
        let discard = try object(outbox.board(
            opID: "op-2", widgetID: "w", nodeID: "draft", action: "discard", label: "Discard", text: nil, align: .left))
        XCTAssertNil(discard["text"])
        XCTAssertNil(discard["form"])

        // A row action and a button carry a form's values.
        let key = ListRowKey(widgetID: "plugin.vesta.next", nodeID: "schedule", itemID: "i1")
        let move = outbox.begin(
            opID: "op-3", key: key, action: ListAction(id: "retime", label: "Change time"), itemTitle: "LUNCH",
            form: ["at": "12:30"])
        XCTAssertEqual(try object(move)["form"] as? [String: String], ["at": "12:30"])
        XCTAssertNil(try object(SurfaceItemActionOut(key: key, action: "skip", opID: "op-4"))["form"])
        let tap = SurfaceEventOut(
            sessionKey: nil, requestID: "act_1", actionID: "quiet", widgetID: "plugin.vesta.jules",
            form: ["from": "22:00", "to": "07:00"])
        XCTAssertEqual(try object(tap)["form"] as? [String: String], ["from": "22:00", "to": "07:00"])
        XCTAssertNil(try object(SurfaceEventOut(sessionKey: nil, requestID: "act_2", actionID: "clear", widgetID: "w"))["form"])
    }

    func testListFormsAndMonoTitles() throws {
        let spec = try XCTUnwrap(ListSpec(try node("""
        {"type":"list","id":"schedule","trailing":["retime","odd","skip"],
         "actions":[{"id":"retime","label":"Change time","form":{"fields":[{"name":"at","label":"Time","kind":"time"}]},
                     "plugin":{"tool":"schedule_edit","args":{"id":"{{item.ref}}","at":"{{form.at}}"}}},
                    {"id":"odd","label":"Odd","form":{"fields":[{"name":"d","label":"Day","kind":"date"}]},
                     "plugin":{"tool":"x","args":{"d":"{{form.d}}"}}},
                    {"id":"skip","label":"Skip","plugin":{"tool":"schedule_skip","args":{"id":"{{item.ref}}"}}}],
         "items":[{"id":"i1","ref":"ab12cd34","title":"GOOD MORNING","title_style":"mono"},
                  {"id":"i2","ref":"ab12cd35","title":"Plain"}]}
        """)))
        // The action whose form cannot be shown is not offered.
        XCTAssertEqual(spec.actions.map(\.id), ["retime", "skip"])
        XCTAssertEqual(spec.actions[0].form?.fields.first?.kind, .time)
        XCTAssertNil(spec.actions[1].form)
        XCTAssertEqual(spec.actions(for: spec.items[0], edge: .trailing).map(\.id), ["retime", "skip"])
        XCTAssertTrue(spec.items[0].mono)
        XCTAssertFalse(spec.items[1].mono)
    }
}
