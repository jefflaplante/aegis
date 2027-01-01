import Foundation

/// What a shared programme looks like before it is opened in the app: the
/// page Quick Look draws when the file is tapped in Messages, Mail or
/// Files. Messages opens no file it cannot preview, so without this a tap
/// there does nothing.
public enum ProgrammePage {
    /// The page of `data`, or the reason there is none to show.
    public static func html(of data: Data) -> String {
        do { return html(of: try SharedProgramme(data: data)) } catch {
            let failure = error as? SharedProgramme.Failure ?? .unreadable
            return page(title: "Programme", body: "<p>\(escaped(failure.message))</p>")
        }
    }

    public static func html(of programme: SharedProgramme) -> String {
        let names = Dictionary(programme.exercises.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
        let routines: String = programme.routines.map { routine -> String in
            let days = Schedule.weekdays.filter { programme.days[$0] == routine.id }.map(Schedule.dayName).joined(separator: ", ")
            let rows: String = routine.items.map { item -> String in
                "<tr><td>\(escaped(names[item.exerciseID] ?? ""))</td><td class=\"n\">\(escaped(item.summary))</td></tr>"
            }.joined()
            return "<section><h2>\(escaped(routine.name))</h2>\(days.isEmpty ? "" : "<p class=\"d\">\(escaped(days))</p>")<table>\(rows)</table></section>"
        }.joined()
        return page(
            title: programme.name,
            body: "<p class=\"how\">To add it to your training, tap the share button here and choose <b>Aegis</b> or <b>Aegis Health</b>.</p>" + routines)
    }

    /// The text in the page is someone else's: none of it is markup, and
    /// the page may load and run nothing.
    static func escaped(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }

    private static func page(title: String, body: String) -> String {
        """
        <!DOCTYPE html><html><head><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'">
        <meta name="viewport" content="width=device-width, initial-scale=1"><meta name="color-scheme" content="light dark">
        <style>
        body { font: -apple-system-body; margin: 20px; overflow-wrap: anywhere; }
        h1 { font: -apple-system-title1; font-weight: 700; margin: 0 0 12px; }
        h2 { font: -apple-system-headline; margin: 0; }
        section { margin-top: 24px; }
        .how { padding: 12px 14px; border-radius: 12px; background: rgba(127, 127, 127, .16); }
        .d { margin: 2px 0 0; opacity: .65; }
        table { width: 100%; border-collapse: collapse; margin-top: 6px; }
        td { padding: 8px 0; border-top: 1px solid rgba(127, 127, 127, .3); vertical-align: top; }
        .n { text-align: right; padding-left: 12px; opacity: .75; }
        </style></head><body><h1>\(escaped(title))</h1>\(body)</body></html>
        """
    }
}
