import Foundation

/// The page an `html` node is shown in. The agent's markup goes inside a
/// document this app writes, so the content policy and the starting styles
/// come first and the markup cannot remove them.
///
/// The policy is the containment that does not depend on the web view's
/// settings: nothing is fetched (no scripts, stylesheets, fonts, images,
/// frames or requests from anywhere), forms cannot be sent and `<base>`
/// cannot redirect relative addresses. Inline styles, and images and fonts
/// carried in the page as `data:` URIs, are all that is allowed. The view
/// that shows the page also turns page scripts off and refuses every
/// navigation (see HTMLNodeView).
public enum HTMLPage {
    public static let policy =
        "default-src 'none'; style-src 'unsafe-inline'; img-src data:; font-src data:; "
        + "base-uri 'none'; form-action 'none'"

    /// Smallest and largest height a page is given when it sizes itself.
    public static let minHeight = 16.0
    public static let maxHeight = 4096.0

    /// Run by the app (not the page) to learn how tall the content is.
    public static let measureScript = "Math.ceil(document.body.getBoundingClientRect().height)"

    public static func clampedHeight(_ measured: Double) -> Double {
        guard measured.isFinite else { return minHeight }
        return min(maxHeight, max(minHeight, measured))
    }

    /// The complete document for `markup`. `textScale` is the app's text
    /// size setting (1 = standard). `scrolls` is false for a page that is
    /// given the height of its content: it then shows no scroll bar while
    /// that height is being worked out.
    public static func document(markup: String, textScale: Double = 1, scrolls: Bool = false) -> String {
        let size = String(format: "%.1f", 13 * max(0.5, min(3, textScale)))
        let overflow = scrolls ? "" : "html{overflow:hidden}"
        return """
        <!doctype html><html><head><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="\(policy)">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <style>
        :root{color-scheme:dark;--text:#D9ECF7;--dim:#6F8799;--faint:#66809A;--accent:#5BE1FF;--info:#93A9FF;--ok:#4FF2B8;--warn:#FFB85C;--crit:#FF5A78;--line:#1D3346;--panel:#0A111B}
        html,body{margin:0;padding:0;background:transparent}\(overflow)
        body{display:flow-root;color:var(--text);font:\(size)px/1.45 -apple-system,system-ui,sans-serif;overflow-wrap:anywhere;-webkit-text-size-adjust:100%}
        h1,h2,h3,h4{margin:.8em 0 .4em;line-height:1.2}h1:first-child,h2:first-child,h3:first-child,p:first-child{margin-top:0}
        p,ul,ol,pre,table,blockquote{margin:0 0 .7em}
        a{color:var(--accent)}
        hr{border:0;border-top:1px solid var(--line)}
        table{border-collapse:collapse}th,td{border-bottom:1px solid var(--line);padding:4px 10px 4px 0;text-align:left;vertical-align:top}
        th{color:var(--dim);font-weight:600}
        code,pre{font-family:ui-monospace,Menlo,monospace;font-size:.92em}
        pre{background:var(--panel);border:1px solid var(--line);padding:8px;overflow:auto}
        blockquote{border-left:2px solid var(--line);padding-left:10px;color:var(--dim)}
        img,svg,video{max-width:100%}
        </style></head><body>
        \(markup)
        </body></html>
        """
    }
}
