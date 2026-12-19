import Foundation

/// What a music plugin's Now playing tile says is playing, read from its
/// scene: the track's title and artist, the cover, and the transport
/// button (Pause while playing, Play while paused). Nil for a tile that
/// shows no track.
public struct NowPlaying: Equatable, Sendable {
    public var widgetID: String
    public var title: String
    public var subtitle: String?
    /// The cover's media id and type, as the tile's image node has them.
    public var cover: [String: JSONValue]?
    /// The tile's play or pause button: pressing it sends the same action.
    public var toggleActionID: String
    public var playing: Bool

    public init?(_ widget: SurfaceWidget) {
        let title = widget.title ?? ""
        guard RidgelineTile.isNowPlaying(id: widget.id, title: title),
              let root = SceneNode(widget.root) else { return nil }
        var nodes: [SceneNode] = []
        func walk(_ node: SceneNode) {
            nodes.append(node)
            node.children.forEach(walk)
        }
        walk(root)
        let texts = nodes.filter { $0.type == "text" }
        guard let track = texts.first(where: { $0.string("style") == "title" })?.string("value"),
              !track.isEmpty else { return nil }
        // spot's toggle is action_id "pause" (transport pause) while playing
        // and "play" (transport resume) while paused.
        let toggle = nodes.first { node in
            node.type == "action" && ["play", "pause"].contains(node.string("action_id") ?? "")
        }
        guard let toggle, let actionID = toggle.string("action_id") else { return nil }
        let transport = toggle.raw["plugin"]?.objectValue?["args"]?.objectValue?["action"]?.stringValue ?? actionID
        self.widgetID = widget.id
        self.title = track
        subtitle = texts.first { $0.string("tone") == "muted" && $0.string("style") == nil }?.string("value")
        cover = nodes.first { $0.type == "image" && $0.string("media") != nil }?.raw
        toggleActionID = actionID
        // The button pauses while music plays.
        playing = transport == "pause"
    }

    /// The first Now playing tile among `widgets` that shows a track.
    public static func find(in widgets: [SurfaceWidget]) -> NowPlaying? {
        widgets.lazy.filter { $0.hidden != true }.compactMap(NowPlaying.init).first
    }
}
