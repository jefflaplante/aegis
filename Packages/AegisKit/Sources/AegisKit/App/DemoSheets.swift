import AegisCore
import Foundation

/// Invented sheets for `--demo-sheet`: a plugin's sheet needs a gateway to
/// draw it, and the demo has none.
enum DemoSheets {
    static func widget(_ name: String) -> SurfaceWidget? {
        let json: String
        switch name {
        case "short": json = short
        case "recipe": json = recipe
        case "cook": json = cook
        default: json = mail
        }
        return try? JSONDecoder().decode(SurfaceWidget.self, from: Data(json.utf8))
    }

    /// A conversation, as the mailbox plugin draws one.
    private static let mail = """
        {"id": "plugin.mailbox.thread.0a1b2c3d4e5f", "slot": "home", "title": "Mail", "root": {"type": "stack", "axis": "v", "gap": 14, "children": [
          {"type": "text", "style": "title", "size": "l", "value": "Capacity review: the numbers for Thursday"},
          {"type": "stack", "axis": "v", "gap": 6, "children": [
            {"type": "text", "style": "mono", "size": "s", "value": "Sam Rivera <sam@acme.example>, Tuesday 09:12"},
            {"type": "text", "style": "body", "size": "s", "value": "Hi all,\\n\\nThe draft for Thursday is ready. Storage grew by a fifth this quarter, nearly all of it in the two regions we expected, and the forecast has us at the planning line in the second week of March. I would rather order now than explain later why we waited, but I want to hear from the people who run it first.\\n\\nThree things I need from you before the meeting: whether the old cluster can really be drained by the end of January, what the new disks do to the rebuild time, and who is on call the weekend we move."},
            {"type": "text", "style": "caption", "value": "Attached: capacity-q1.pdf"}
          ]},
          {"type": "divider"},
          {"type": "stack", "axis": "v", "gap": 6, "children": [
            {"type": "text", "style": "mono", "size": "s", "value": "Ines Okafor <ines@acme.example>, Tuesday 11:40"},
            {"type": "text", "style": "body", "size": "s", "value": "Draining by the end of January works if we start on the 8th. The rebuild time roughly halves: we measured it on the test cluster last week, and I will bring the graph.\\n\\nI can take the weekend, as long as somebody else has the Friday evening."}
          ]},
          {"type": "divider"},
          {"type": "stack", "axis": "v", "gap": 6, "children": [
            {"type": "text", "style": "mono", "size": "s", "value": "Sam Rivera <sam@acme.example>, Tuesday 12:05"},
            {"type": "text", "style": "body", "size": "s", "value": "Perfect, thank you both. I have put it on the agenda as the first item, with twenty minutes for it. Bring the graph."}
          ]},
          {"type": "stack", "axis": "h", "gap": 8, "children": [
            {"type": "action", "action_id": "archive", "label": "Archive"},
            {"type": "action", "action_id": "trash", "label": "Trash", "tone": "crit"}
          ]}
        ]}}
        """

    /// A collection of a journal with three records.
    private static let short = """
        {"id": "plugin.bujo.collection.0a1b2c3d4e5f", "slot": "home", "title": "Books to read", "detail": "3 records", "root": {"type": "list", "id": "records", "items": [
          {"id": "b1", "title": "The Left Hand of Darkness", "subtitle": "Ursula K. Le Guin", "meta": "Dec 2"},
          {"id": "b2", "title": "A Pattern Language", "subtitle": "Christopher Alexander", "meta": "Dec 9"},
          {"id": "b3", "title": "The Peregrine", "subtitle": "J. A. Baker", "meta": "Dec 20"}
        ]}}
        """
}

extension AppModel {
    /// Opens an invented plugin's sheet over the demo: `mail`, `short`, `recipe` or `cook`.
    func openDemoSheet(_ name: String) {
        guard demoMode, let widget = DemoSheets.widget(name) else { return }
        var next = home
        next.hold(sheet: widget, itemStates: nil)
        home = next
        openSheet = OpenSheet(
            origin: .button(widgetID: "demo", actionID: name), requestID: "demo-sheet", title: widget.title ?? "", sheetID: widget.id)
    }
}
