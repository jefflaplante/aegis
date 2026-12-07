import Foundation

/// The page an `html` node is shown in. The agent's markup goes inside a
/// document this app writes, so the content policy and the starting styles
/// come first and the markup cannot remove them.
///
/// The policy is the containment that does not depend on the web view's
/// settings. With or without scripts, nothing is fetched from the network:
/// no stylesheets, fonts, frames, or requests of any kind (there is no
/// `connect-src`, so fetch, XHR, WebSocket and beacons are refused), forms
/// cannot be sent and `<base>` cannot redirect relative addresses. Allowed:
/// inline styles; images and fonts carried in the page as `data:` URIs;
/// images named `media:NAME`, which the app answers from the gateway's
/// store; and, only when the node asks for scripts, inline scripts.
///
/// The view that shows the page adds the rest: page scripts are off unless
/// asked for, every navigation after the first load is refused, and there
/// is no bridge from the page to the app (see HTMLNodeView).
public enum HTMLPage {
    /// The address scheme of a picture from the gateway's store.
    public static let mediaScheme = "media"

    public static func policy(scripts: Bool) -> String {
        var parts = [
            "default-src 'none'", "style-src 'unsafe-inline'", "img-src data: \(mediaScheme):",
            "font-src data:", "base-uri 'none'", "form-action 'none'",
        ]
        if scripts { parts.append("script-src 'unsafe-inline'") }
        return parts.joined(separator: "; ")
    }

    /// Smallest and largest height a page is given when it sizes itself.
    public static let minHeight = 16.0
    public static let maxHeight = 4096.0

    /// Run by the app (not the page) to learn how tall the content is.
    public static let measureScript = "Math.ceil(document.body.getBoundingClientRect().height)"

    /// The name of the message the app's own observer posts heights to.
    public static let heightMessage = "aegisHeight"

    /// Installed by the app in a script world of its own, apart from the
    /// page's: reports the content's height whenever it changes (a page
    /// with scripts can grow and shrink).
    public static let heightObserver = """
        (function(){
          function send(){try{window.webkit.messageHandlers.\(heightMessage).postMessage(\(measureScript))}catch(e){}}
          function start(){if(!document.body)return;try{new ResizeObserver(send).observe(document.body)}catch(e){}send()}
          if(document.body){start()}else{document.addEventListener('DOMContentLoaded',start)}
        })();
        """

    public static func clampedHeight(_ measured: Double) -> Double {
        guard measured.isFinite else { return minHeight }
        return min(maxHeight, max(minHeight, measured))
    }

    /// The picture a `media:NAME` address names, or nil when it is not such
    /// an address or the name is not a valid one.
    public static func imageName(from url: URL?) -> String? {
        guard let url, url.scheme?.lowercased() == mediaScheme else { return nil }
        var name = String(url.absoluteString.dropFirst(mediaScheme.count + 1))
        while name.hasPrefix("/") { name.removeFirst() }
        if let cut = name.firstIndex(where: { $0 == "?" || $0 == "#" }) { name = String(name[..<cut]) }
        guard (1...64).contains(name.count),
              name.unicodeScalars.allSatisfy({ allowedNameCharacters.contains($0) }),
              let first = name.unicodeScalars.first, CharacterSet.alphanumerics.contains(first), first.isASCII
        else { return nil }
        return name
    }

    private static let allowedNameCharacters = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789_.-")

    /// Name to media id for a node's `images`, as the gateway filled them in.
    public static func mediaIDs(images: [[String: JSONValue]]) -> [String: String] {
        var out: [String: String] = [:]
        for image in images {
            guard let name = image["name"]?.stringValue, let id = image["media"]?.stringValue,
                  !name.isEmpty, !id.isEmpty else { continue }
            out[name] = id
        }
        return out
    }

    /// The complete document for `markup`. `textScale` is the app's text
    /// size setting (1 = standard). `scrolls` is false for a page that is
    /// given the height of its content: it then shows no scroll bar while
    /// that height is being worked out. `scripts` allows inline scripts.
    public static func document(
        markup: String, textScale: Double = 1, scrolls: Bool = false, scripts: Bool = false
    ) -> String {
        let size = String(format: "%.1f", 13 * max(0.5, min(3, textScale)))
        let overflow = scrolls ? "" : "html{overflow:hidden}"
        return """
        <!doctype html><html><head><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="\(policy(scripts: scripts))">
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
        button,input,select,textarea{font:inherit;color:var(--text);background:var(--panel);border:1px solid var(--line);padding:3px 8px}
        button{cursor:pointer}
        img,svg,video,canvas{max-width:100%}
        </style></head><body>
        \(markup)
        </body></html>
        """
    }
}
