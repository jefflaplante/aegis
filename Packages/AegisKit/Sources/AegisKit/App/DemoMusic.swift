import AegisCore
import CoreGraphics
import Foundation
import ImageIO

// The demo's Music page (`--demo`, `--demo-page=8`) and the compact Now
// playing tile on its Home page: the tiles of a music plugin as a gateway
// draws them (`surface.media.v1`: sliders, a progress bar with a playhead,
// round buttons with symbols; `surface.rich.v1`: header details, room
// chips, a speaker beside each room, cover thumbnails on the queue, buttons
// that open sheets, and a column for each tile on a wide pane), so they
// can be seen and dragged without a
// gateway, a speaker or an account. Every artist, track, album and
// playlist is invented, and the covers are drawn here.

enum DemoMusic {
    static let page = HomePage(id: "music", name: "Music")
    static let nowID = "plugin.spot.now"
    static let compactID = "plugin.spot.now_compact"

    /// Where the invented track is when the demo starts, and how long it is.
    static let positionMs = 108_000
    static let durationMs = 235_000

    /// The page's tiles and the Home page's compact one, with the track at
    /// `positionMs` as of `now` and playing.
    static func widgets(now: Date, positionMs: Int = positionMs) -> [SurfaceWidget] {
        let json = "[\(tiles)]"
            .replacingOccurrences(of: "\"@playhead\"", with: playhead(now: now, positionMs: positionMs))
            .replacingOccurrences(of: "\"@progress\"", with: String(format: "%.3f", Double(positionMs) / Double(durationMs)))
        return (try? JSONDecoder().decode([SurfaceWidget].self, from: Data(json.utf8))) ?? []
    }

    /// The two tiles that show the track's position.
    static func playing(now: Date, positionMs: Int) -> [SurfaceWidget] {
        widgets(now: now, positionMs: positionMs).filter { $0.id == nowID || $0.id == compactID }
    }

    private static func playhead(now: Date, positionMs: Int) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return #"{"position_ms": \#(positionMs), "duration_ms": \#(durationMs), "playing": true, "as_of": "\#(formatter.string(from: now))"}"#
    }

    private static let tiles = #"""
    {"id": "plugin.spot.now", "slot": "home", "page": "music", "column": 1, "detail": "2 rooms", "title": "Now playing", "order": 1, "root": {"type": "stack", "axis": "v", "gap": 12, "children": [
      {"type": "stack", "axis": "h", "gap": 12, "children": [
        {"type": "image", "media": "d00000000000000000000000000000a1", "media_type": "image/png", "w": 240, "h": 240, "width": 112, "height": 112, "fit": "cover", "alt": "Cover of Tin Roof Weather"},
        {"type": "stack", "axis": "v", "gap": 5, "grow": 1, "children": [
          {"type": "text", "style": "title", "value": "Paper Lanterns"},
          {"type": "text", "tone": "muted", "value": "Odalie Quince · Tin Roof Weather"},
          {"type": "stack", "axis": "h", "gap": 6, "children": [
            {"type": "text", "style": "chip", "tone": "accent", "value": "KITCHEN"},
            {"type": "text", "style": "chip", "tone": "accent", "value": "LIVING ROOM"}
          ]},
          {"type": "text", "style": "caption", "tone": "info", "value": "Jules: from “Saturday cooking”"}
        ]}
      ]},
      {"type": "progress", "value": "@progress", "playhead": "@playhead"},
      {"type": "stack", "axis": "h", "gap": 12, "children": [
        {"type": "action", "action_id": "like", "label": "Like", "icon": "heart", "style": "round", "plugin": {"tool": "like", "args": {"on": true}}},
        {"type": "action", "action_id": "previous", "label": "Previous", "icon": "previous", "style": "round", "plugin": {"tool": "transport", "args": {"action": "previous"}}},
        {"type": "action", "action_id": "pause", "label": "Pause", "icon": "pause", "style": "round", "on": true, "plugin": {"tool": "transport", "args": {"action": "pause"}}},
        {"type": "action", "action_id": "next", "label": "Next", "icon": "next", "style": "round", "plugin": {"tool": "transport", "args": {"action": "next"}}},
        {"type": "action", "action_id": "add", "label": "Add to playlist", "icon": "playlist-add", "style": "round", "plugin": {"tool": "playlist", "args": {"action": "add_current"}}}
      ]},
      {"type": "stack", "axis": "h", "gap": 10, "children": [
        {"type": "action", "action_id": "mute", "label": "Mute", "icon": "speaker", "style": "round", "tone": "muted", "plugin": {"tool": "volume", "args": {"mute": true}}},
        {"type": "slider", "id": "vol-group", "label": "Volume, Kitchen and Living Room", "value": 31, "min": 0, "max": 100, "step": 1, "tone": "accent", "plugin": {"tool": "volume", "args": {"group": true, "level": "{{input.value}}"}}}
      ]}
    ]}},
    {"id": "plugin.spot.music", "slot": "home", "page": "music", "column": 2, "detail": "On Kitchen + Living Room", "title": "Your music", "order": 2, "root": {"type": "stack", "axis": "v", "gap": 12, "children": [
      {"type": "grid", "columns": 3, "gap": 10, "children": [
        {"type": "stack", "axis": "v", "gap": 2, "children": [
          {"type": "action", "action_id": "pick-p-1", "label": "Slow mornings", "plugin": {"tool": "play", "args": {"uri": "spotify:playlist:demo1", "replace": true}}, "image": {"media": "d00000000000000000000000000000b1", "media_type": "image/png", "w": 240, "h": 240, "alt": "Cover of Slow mornings"}},
          {"type": "text", "style": "caption", "tone": "muted", "value": "Playlist"}
        ]},
        {"type": "stack", "axis": "v", "gap": 2, "children": [
          {"type": "action", "action_id": "pick-a-1", "label": "Depot Street", "plugin": {"tool": "play", "args": {"uri": "spotify:album:demo1", "replace": true}}, "image": {"media": "d00000000000000000000000000000b3", "media_type": "image/png", "w": 240, "h": 240, "alt": "Cover of Depot Street"}},
          {"type": "text", "style": "caption", "tone": "muted", "value": "Bram Okonjo-Vale"}
        ]},
        {"type": "stack", "axis": "v", "gap": 2, "children": [
          {"type": "action", "action_id": "pick-p-2", "label": "Cooking, loud", "plugin": {"tool": "play", "args": {"uri": "spotify:playlist:demo2", "replace": true}}, "image": {"media": "d00000000000000000000000000000a1", "media_type": "image/png", "w": 240, "h": 240, "alt": "Cover of Cooking, loud"}},
          {"type": "text", "style": "caption", "tone": "muted", "value": "Playlist"}
        ]},
        {"type": "stack", "axis": "v", "gap": 2, "children": [
          {"type": "action", "action_id": "pick-a-2", "label": "Kettle Song", "plugin": {"tool": "play", "args": {"uri": "spotify:album:demo2", "replace": true}}, "image": {"media": "d00000000000000000000000000000b2", "media_type": "image/png", "w": 240, "h": 240, "alt": "Cover of Kettle Song"}},
          {"type": "text", "style": "caption", "tone": "muted", "value": "Hollow Pines Radio Club"}
        ]},
        {"type": "stack", "axis": "v", "gap": 2, "children": [
          {"type": "action", "action_id": "pick-p-3", "label": "Late shift", "plugin": {"tool": "play", "args": {"uri": "spotify:playlist:demo3", "replace": true}}, "image": {"media": "d00000000000000000000000000000b5", "media_type": "image/png", "w": 240, "h": 240, "alt": "Cover of Late shift"}},
          {"type": "text", "style": "caption", "tone": "muted", "value": "Playlist"}
        ]},
        {"type": "stack", "axis": "v", "gap": 2, "children": [
          {"type": "action", "action_id": "pick-a-3", "label": "Second Stove", "plugin": {"tool": "play", "args": {"uri": "spotify:album:demo3", "replace": true}}, "image": {"media": "d00000000000000000000000000000b4", "media_type": "image/png", "w": 240, "h": 240, "alt": "Cover of Second Stove"}},
          {"type": "text", "style": "caption", "tone": "muted", "value": "Suri Vandermeer"}
        ]}
      ]},
      {"type": "stack", "axis": "h", "gap": 10, "children": [
        {"type": "action", "action_id": "more", "label": "More…", "sheet": {"view": "library", "args": {"from": "music"}}},
        {"type": "action", "action_id": "aim-music", "label": "Plays on Kitchen + Living Room", "icon": "speaker", "grow": 1, "sheet": {"view": "target_sheet", "args": {"from": "aim-music"}}}
      ]}
    ]}},
    {"id": "plugin.spot.find", "slot": "home", "page": "music", "column": 3, "detail": "“hollow pines”", "title": "Find music", "order": 3, "root": {"type": "stack", "axis": "v", "gap": 10, "children": [
      {"type": "list", "id": "search", "items": [], "compose": {"placeholder": "Artist, album, playlist or track", "plugin": {"tool": "find", "args": {"q": "{{input.text}}"}}}},
      {"type": "stack", "axis": "h", "gap": 8, "children": [
        {"type": "action", "action_id": "again-okonjo", "label": "okonjo", "plugin": {"tool": "find", "args": {"q": "okonjo"}}},
        {"type": "action", "action_id": "again-stove", "label": "second stove", "plugin": {"tool": "find", "args": {"q": "second stove"}}},
        {"type": "action", "action_id": "clear", "label": "Clear", "tone": "muted", "plugin": {"tool": "find", "args": {"clear": true}}}
      ]},
      {"type": "text", "style": "label", "value": "Artists"},
      {"type": "list", "id": "found-artists", "max_rows": 1, "items": [
        {"id": "a-1", "ref": "spotify:artist:demo1", "title": "Hollow Pines Radio Club", "subtitle": "Artist", "image": {"media": "d00000000000000000000000000000b2", "media_type": "image/png", "w": 240, "h": 240, "alt": "Picture of Hollow Pines Radio Club"}, "sheet": {"view": "artist", "args": {"id": "demo1", "name": "Hollow Pines Radio Club"}}}
      ], "actions": [
          {"id": "play", "label": "Play", "icon": "check", "tone": "accent", "effect": "keep", "plugin": {"tool": "play", "args": {"uri": "{{item.ref}}", "replace": true}}},
          {"id": "next", "label": "Play next", "icon": "pin", "effect": "keep", "plugin": {"tool": "queue", "args": {"action": "add", "uri": "{{item.ref}}", "next": true}}},
          {"id": "queue", "label": "Add to queue", "icon": "clock", "effect": "keep", "plugin": {"tool": "queue", "args": {"action": "add", "uri": "{{item.ref}}"}}},
          {"id": "on", "label": "Play on…", "icon": "reply", "effect": "keep", "options": [{"label": "Kitchen", "args": {"room": "Kitchen"}}, {"label": "Den", "args": {"room": "Den"}}, {"label": "Office", "args": {"room": "Office"}}], "plugin": {"tool": "play", "args": {"uri": "{{item.ref}}", "replace": true}}}
        ], "leading": ["play", "next"], "menu": ["next", "queue", "on"]},
      {"type": "text", "style": "label", "value": "Albums"},
      {"type": "list", "id": "found-albums", "max_rows": 2, "items": [
        {"id": "b-1", "ref": "spotify:album:demo2", "title": "Kettle Song", "subtitle": "Album · Hollow Pines Radio Club", "tap": "play", "image": {"media": "d00000000000000000000000000000b2", "media_type": "image/png", "w": 240, "h": 240, "alt": "Cover of Kettle Song"}},
        {"id": "b-2", "ref": "spotify:album:demo4", "title": "Halfway Lighthouse", "subtitle": "Album · Hollow Pines Radio Club", "tap": "play", "image": {"media": "d00000000000000000000000000000b1", "media_type": "image/png", "w": 240, "h": 240, "alt": "Cover of Halfway Lighthouse"}}
      ], "actions": [
          {"id": "play", "label": "Play", "icon": "check", "tone": "accent", "effect": "keep", "plugin": {"tool": "play", "args": {"uri": "{{item.ref}}", "replace": true}}},
          {"id": "next", "label": "Play next", "icon": "pin", "effect": "keep", "plugin": {"tool": "queue", "args": {"action": "add", "uri": "{{item.ref}}", "next": true}}},
          {"id": "queue", "label": "Add to queue", "icon": "clock", "effect": "keep", "plugin": {"tool": "queue", "args": {"action": "add", "uri": "{{item.ref}}"}}},
          {"id": "on", "label": "Play on…", "icon": "reply", "effect": "keep", "options": [{"label": "Kitchen", "args": {"room": "Kitchen"}}, {"label": "Den", "args": {"room": "Den"}}, {"label": "Office", "args": {"room": "Office"}}], "plugin": {"tool": "play", "args": {"uri": "{{item.ref}}", "replace": true}}}
        ], "leading": ["play", "next"], "menu": ["next", "queue", "on"]},
      {"type": "text", "style": "label", "value": "Playlists"},
      {"type": "list", "id": "found-playlists", "max_rows": 1, "items": [
        {"id": "p-1", "ref": "spotify:playlist:demo4", "title": "Hollow Pines essentials", "subtitle": "Playlist · Tide Tables · 42 tracks", "tap": "play", "image": {"media": "d00000000000000000000000000000a1", "media_type": "image/png", "w": 240, "h": 240, "alt": "Cover of Hollow Pines essentials"}}
      ], "actions": [
          {"id": "play", "label": "Play", "icon": "check", "tone": "accent", "effect": "keep", "plugin": {"tool": "play", "args": {"uri": "{{item.ref}}", "replace": true}}},
          {"id": "next", "label": "Play next", "icon": "pin", "effect": "keep", "plugin": {"tool": "queue", "args": {"action": "add", "uri": "{{item.ref}}", "next": true}}},
          {"id": "queue", "label": "Add to queue", "icon": "clock", "effect": "keep", "plugin": {"tool": "queue", "args": {"action": "add", "uri": "{{item.ref}}"}}},
          {"id": "on", "label": "Play on…", "icon": "reply", "effect": "keep", "options": [{"label": "Kitchen", "args": {"room": "Kitchen"}}, {"label": "Den", "args": {"room": "Den"}}, {"label": "Office", "args": {"room": "Office"}}], "plugin": {"tool": "play", "args": {"uri": "{{item.ref}}", "replace": true}}}
        ], "leading": ["play", "next"], "menu": ["next", "queue", "on"]},
      {"type": "text", "style": "label", "value": "Tracks"},
      {"type": "list", "id": "found-tracks", "max_rows": 2, "items": [
        {"id": "t-1", "ref": "spotify:track:demo1", "title": "Kettle Song", "subtitle": "Hollow Pines Radio Club", "meta": "4:08", "tap": "play", "image": {"media": "d00000000000000000000000000000b2", "media_type": "image/png", "w": 240, "h": 240, "alt": "Cover of Kettle Song"}},
        {"id": "t-2", "ref": "spotify:track:demo2", "title": "Halfway Lighthouse", "subtitle": "Hollow Pines Radio Club", "meta": "3:31", "tap": "play", "image": {"media": "d00000000000000000000000000000b1", "media_type": "image/png", "w": 240, "h": 240, "alt": "Cover of Halfway Lighthouse"}}
      ], "actions": [
          {"id": "play", "label": "Play", "icon": "check", "tone": "accent", "effect": "keep", "plugin": {"tool": "play", "args": {"uri": "{{item.ref}}", "replace": true}}},
          {"id": "next", "label": "Play next", "icon": "pin", "effect": "keep", "plugin": {"tool": "queue", "args": {"action": "add", "uri": "{{item.ref}}", "next": true}}},
          {"id": "queue", "label": "Add to queue", "icon": "clock", "effect": "keep", "plugin": {"tool": "queue", "args": {"action": "add", "uri": "{{item.ref}}"}}},
          {"id": "on", "label": "Play on…", "icon": "reply", "effect": "keep", "options": [{"label": "Kitchen", "args": {"room": "Kitchen"}}, {"label": "Den", "args": {"room": "Den"}}, {"label": "Office", "args": {"room": "Office"}}], "plugin": {"tool": "play", "args": {"uri": "{{item.ref}}", "replace": true}}}
        ], "leading": ["play", "next"], "menu": ["next", "queue", "on"]}
    ]}},
    {"id": "plugin.spot.rooms", "slot": "home", "page": "music", "column": 2, "detail": "6 speakers", "title": "Rooms", "order": 4, "root": {"type": "stack", "axis": "v", "gap": 8, "children": [
      {"type": "stack", "axis": "v", "gap": 2, "children": [
        {"type": "stack", "axis": "h", "gap": 8, "align": "center", "children": [
          {"type": "icon", "name": "speaker", "size": "s", "tone": "accent"},
          {"type": "text", "weight": "medium", "value": "Kitchen"},
          {"type": "text", "style": "caption", "tone": "accent", "grow": 1, "value": "· with Living Room"},
          {"type": "text", "style": "label", "tone": "ok", "value": "Playing"}
        ]},
        {"type": "text", "style": "caption", "tone": "muted", "value": "Paper Lanterns · Odalie Quince"},
        {"type": "slider", "id": "vol-kitchen", "label": "Kitchen volume", "value": 34, "tone": "accent", "plugin": {"tool": "volume", "args": {"room": "Kitchen", "level": "{{input.value}}"}}}
      ]},
      {"type": "divider"},
      {"type": "stack", "axis": "v", "gap": 2, "children": [
        {"type": "stack", "axis": "h", "gap": 8, "align": "center", "children": [
          {"type": "icon", "name": "speaker", "size": "s", "tone": "accent"},
          {"type": "text", "weight": "medium", "value": "Living Room"},
          {"type": "text", "style": "caption", "tone": "accent", "grow": 1, "value": "· with Kitchen"},
          {"type": "text", "style": "label", "tone": "ok", "value": "Playing"}
        ]},
        {"type": "text", "style": "caption", "tone": "muted", "value": "Paper Lanterns · Odalie Quince"},
        {"type": "slider", "id": "vol-living-room", "label": "Living Room volume", "value": 28, "tone": "accent", "plugin": {"tool": "volume", "args": {"room": "Living Room", "level": "{{input.value}}"}}}
      ]},
      {"type": "divider"},
      {"type": "stack", "axis": "v", "gap": 2, "children": [
        {"type": "stack", "axis": "h", "gap": 8, "align": "center", "children": [
          {"type": "icon", "name": "speaker", "size": "s", "tone": "accent"},
          {"type": "text", "weight": "medium", "grow": 1, "value": "Den"},
          {"type": "text", "style": "label", "tone": "ok", "value": "Playing"}
        ]},
        {"type": "text", "style": "caption", "tone": "muted", "value": "TV"},
        {"type": "slider", "id": "vol-den", "label": "Den volume", "value": 22, "tone": "accent", "plugin": {"tool": "volume", "args": {"room": "Den", "level": "{{input.value}}"}}}
      ]},
      {"type": "divider"},
      {"type": "stack", "axis": "v", "gap": 2, "children": [
        {"type": "stack", "axis": "h", "gap": 8, "align": "center", "children": [
          {"type": "icon", "name": "speaker", "size": "s", "tone": "muted"},
          {"type": "text", "weight": "medium", "grow": 1, "value": "Office"},
          {"type": "text", "style": "label", "tone": "warn", "value": "Paused"}
        ]},
        {"type": "text", "style": "caption", "tone": "muted", "value": "Low Tide Arithmetic · The Lamplight Cartographers"},
        {"type": "slider", "id": "vol-office", "label": "Office volume", "value": 20, "tone": "muted", "plugin": {"tool": "volume", "args": {"room": "Office", "level": "{{input.value}}"}}}
      ]},
      {"type": "divider"},
      {"type": "stack", "axis": "v", "gap": 2, "children": [
        {"type": "stack", "axis": "h", "gap": 8, "align": "center", "children": [
          {"type": "icon", "name": "speaker", "size": "s", "tone": "accent"},
          {"type": "text", "weight": "medium", "grow": 1, "value": "Patio"},
          {"type": "text", "style": "label", "tone": "ok", "value": "Playing"}
        ]},
        {"type": "text", "style": "caption", "tone": "muted", "value": "Harbor Lights · The Night Ferry"},
        {"type": "slider", "id": "vol-patio", "label": "Patio volume", "value": 15, "tone": "accent", "plugin": {"tool": "volume", "args": {"room": "Patio", "level": "{{input.value}}"}}}
      ]},
      {"type": "divider"},
      {"type": "stack", "axis": "v", "gap": 2, "children": [
        {"type": "stack", "axis": "h", "gap": 8, "align": "center", "children": [
          {"type": "icon", "name": "speaker-mute", "size": "s", "tone": "muted"},
          {"type": "text", "weight": "medium", "grow": 1, "value": "Bedroom"},
          {"type": "text", "style": "label", "tone": "muted", "value": "Idle"}
        ]},
        {"type": "text", "style": "caption", "tone": "muted", "value": "Nothing playing · muted"},
        {"type": "slider", "id": "vol-bedroom", "label": "Bedroom volume", "value": 12, "tone": "muted", "plugin": {"tool": "volume", "args": {"room": "Bedroom", "level": "{{input.value}}"}}}
      ]},
      {"type": "stack", "axis": "h", "gap": 8, "children": [
        {"type": "action", "action_id": "move", "label": "Move music…", "icon": "move", "tone": "accent", "grow": 1, "sheet": {"view": "rooms_sheet", "args": {"mode": "move"}}},
        {"type": "action", "action_id": "group", "label": "Group…", "icon": "group", "grow": 1, "sheet": {"view": "rooms_sheet", "args": {"mode": "group"}}}
      ]},
      {"type": "text", "style": "label", "value": "Other speakers"},
      {"type": "kv", "pairs": [
        {"k": "Phone", "v": "Spotify Connect · active 2 min ago"},
        {"k": "Mac", "v": "Spotify Connect · active now"}
      ]}
    ]}},
    {"id": "plugin.spot.next", "slot": "home", "page": "music", "column": 3, "detail": "Kitchen group", "title": "Up next", "order": 5, "root": {"type": "stack", "axis": "v", "gap": 10, "children": [
      {"type": "list", "id": "queue", "empty": "Nothing queued.", "items": [
        {"id": "q1", "title": "Marmalade Skies Over Depot Street", "subtitle": "Bram Okonjo-Vale", "meta": "3:42", "image": {"media": "d00000000000000000000000000000b3", "media_type": "image/png", "w": 240, "h": 240, "alt": "Cover of Depot Street"}},
        {"id": "q2", "title": "Kettle Song", "subtitle": "Hollow Pines Radio Club", "meta": "4:08", "image": {"media": "d00000000000000000000000000000b2", "media_type": "image/png", "w": 240, "h": 240, "alt": "Cover of Kettle Song"}, "preview": "Jules: you kept this one on through dinner last week"},
        {"id": "q3", "title": "Low Tide Arithmetic", "subtitle": "The Lamplight Cartographers", "meta": "5:17"},
        {"id": "q4", "title": "Second Stove", "subtitle": "Suri Vandermeer", "meta": "2:56", "image": {"media": "d00000000000000000000000000000b4", "media_type": "image/png", "w": 240, "h": 240, "alt": "Cover of Second Stove"}, "preview": "Jules: same tempo as the last two, a little brighter"}
      ]},
      {"type": "text", "style": "caption", "tone": "muted", "value": "14 more · 58 min left"}
    ]}},
    {"id": "plugin.spot.foryou", "slot": "home", "page": "music", "column": 3, "detail": "Made 6:00 AM", "title": "For you", "order": 6, "root": {"type": "grid", "columns": 2, "gap": 12, "children": [
      {"type": "stack", "axis": "v", "gap": 4, "children": [
        {"type": "image", "media": "d00000000000000000000000000000b1", "media_type": "image/png", "w": 240, "h": 240, "alt": "Cover of Daily"},
        {"type": "text", "weight": "medium", "value": "Daily"},
        {"type": "text", "style": "caption", "tone": "muted", "value": "30 tracks"}
      ]},
      {"type": "stack", "axis": "v", "gap": 4, "children": [
        {"type": "image", "media": "d00000000000000000000000000000b2", "media_type": "image/png", "w": 240, "h": 240, "alt": "Cover of Fresh"},
        {"type": "text", "weight": "medium", "value": "Fresh"},
        {"type": "text", "style": "caption", "tone": "muted", "value": "New this week · 24 tracks"}
      ]},
      {"type": "stack", "axis": "v", "gap": 4, "children": [
        {"type": "image", "media": "d00000000000000000000000000000b3", "media_type": "image/png", "w": 240, "h": 240, "alt": "Cover of Saturday cooking"},
        {"type": "text", "weight": "medium", "value": "Saturday cooking"},
        {"type": "text", "style": "caption", "tone": "info", "value": "Jules’s draft · 18 tracks"}
      ]},
      {"type": "stack", "axis": "v", "gap": 4, "children": [
        {"type": "image", "media": "d00000000000000000000000000000b4", "media_type": "image/png", "w": 240, "h": 240, "alt": "Cover of Deeper: Odalie Quince"},
        {"type": "text", "weight": "medium", "value": "Deeper: Odalie Quince"},
        {"type": "text", "style": "caption", "tone": "muted", "value": "Past the singles · 20 tracks"}
      ]}
    ]}},
    {"id": "plugin.spot.recent", "slot": "home", "page": "music", "column": 1, "detail": "From spot's history", "title": "Recently", "order": 7, "root": {"type": "list", "id": "history", "empty": "Nothing played yet.", "items": [
      {"id": "h1", "title": "Northbound Ferries", "subtitle": "Kestrel & Wren Motel", "meta": "6:52 PM", "preview": "Kitchen, Living Room · 3 plays"},
      {"id": "h2", "title": "Borrowed Umbrella", "subtitle": "Odalie Quince", "meta": "6:48 PM", "preview": "Kitchen", "badge": "NEVER", "tone": "warn"},
      {"id": "h3", "title": "Glasshouse Minutes", "subtitle": "Bram Okonjo-Vale", "meta": "6:44 PM", "preview": "Office"},
      {"id": "h4", "title": "Halfway Lighthouse", "subtitle": "Hollow Pines Radio Club", "meta": "6:39 PM"}
    ]}},
    {"id": "plugin.spot.limits", "slot": "home", "page": "music", "column": 2, "title": "Jules and music", "order": 8, "root": {"type": "stack", "axis": "v", "gap": 10, "children": [
      {"type": "stack", "axis": "h", "gap": 8, "children": [
        {"type": "text", "grow": 1, "value": "Loudest Jules may set"},
        {"type": "text", "style": "mono", "tone": "accent", "align": "end", "value": "40"}
      ]},
      {"type": "stack", "axis": "h", "gap": 8, "children": [
        {"type": "text", "grow": 1, "value": "Quiet hours"},
        {"type": "text", "style": "mono", "tone": "accent", "align": "end", "value": "10 PM–7 AM"}
      ]},
      {"type": "stack", "axis": "h", "gap": 8, "children": [
        {"type": "text", "grow": 1, "value": "Rooms Jules may use"},
        {"type": "text", "style": "mono", "tone": "accent", "align": "end", "value": "all"}
      ]},
      {"type": "divider"},
      {"type": "text", "style": "label", "value": "What Jules did"},
      {"type": "timeline", "events": [
        {"time": "6:41 PM", "label": "Queued 3 tracks in Kitchen", "detail": "From the draft “Saturday cooking”"},
        {"time": "6:40 PM", "label": "Volume in Living Room held at 40", "detail": "Asked for 55 · capped at the loudest Jules may set", "tone": "warn"},
        {"time": "5:58 PM", "label": "Saved the draft “Saturday cooking”", "detail": "18 tracks"},
        {"time": "6:00 AM", "label": "Rebuilt Daily and Fresh"}
      ]}
    ]}},
    {"id": "plugin.spot.now_compact", "slot": "home", "page": "main", "title": "Now playing", "order": 4, "root": {"type": "stack", "axis": "v", "gap": 8, "children": [
      {"type": "stack", "axis": "h", "gap": 10, "children": [
        {"type": "image", "media": "d00000000000000000000000000000a1", "media_type": "image/png", "w": 240, "h": 240, "width": 52, "height": 52, "fit": "cover", "alt": "Cover of Tin Roof Weather"},
        {"type": "stack", "axis": "v", "gap": 3, "grow": 1, "children": [
          {"type": "text", "weight": "medium", "value": "Paper Lanterns"},
          {"type": "text", "style": "caption", "tone": "muted", "value": "Odalie Quince"}
        ]},
        {"type": "action", "action_id": "pause", "label": "Pause", "icon": "pause", "style": "round", "on": true, "plugin": {"tool": "transport", "args": {"action": "pause"}}},
        {"type": "action", "action_id": "next", "label": "Next", "icon": "next", "style": "round", "plugin": {"tool": "transport", "args": {"action": "next"}}}
      ]},
      {"type": "progress", "value": "@progress", "playhead": "@playhead"}
    ]}}
    """#

    // MARK: Covers

    /// The ids of the invented covers, and the two colours each runs between.
    private static let palettes: [String: (from: (CGFloat, CGFloat, CGFloat), to: (CGFloat, CGFloat, CGFloat))] = [
        "d00000000000000000000000000000a1": ((0.96, 0.62, 0.22), (0.45, 0.12, 0.38)),
        "d00000000000000000000000000000b1": ((0.20, 0.72, 0.86), (0.08, 0.16, 0.42)),
        "d00000000000000000000000000000b2": ((0.48, 0.86, 0.52), (0.05, 0.30, 0.34)),
        "d00000000000000000000000000000b3": ((0.98, 0.78, 0.36), (0.70, 0.22, 0.16)),
        "d00000000000000000000000000000b4": ((0.74, 0.52, 0.94), (0.16, 0.10, 0.40)),
        "d00000000000000000000000000000b5": ((0.94, 0.42, 0.56), (0.20, 0.08, 0.30)),
    ]

    private static let covers: [String: Data] = {
        var out: [String: Data] = [:]
        for (index, id) in palettes.keys.sorted().enumerated() {
            if let palette = palettes[id], let data = cover(from: palette.from, to: palette.to, rings: 3 + index) {
                out[id] = data
            }
        }
        return out
    }()

    /// The bytes behind the demo's cover images.
    static func media(_ id: String) -> (data: Data, mediaType: String)? {
        covers[id].map { ($0, "image/png") }
    }

    /// A square cover: one colour running into another, with rings on it.
    private static func cover(
        from: (CGFloat, CGFloat, CGFloat), to: (CGFloat, CGFloat, CGFloat), rings: Int
    ) -> Data? {
        let side = 240
        let space = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
            space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
            let gradient = CGGradient(
                colorSpace: space, colorComponents: [from.0, from.1, from.2, 1, to.0, to.1, to.2, 1],
                locations: [0, 1], count: 2)
        else { return nil }
        context.drawLinearGradient(
            gradient, start: CGPoint(x: 0, y: side), end: CGPoint(x: side, y: 0), options: [])
        context.setLineWidth(3)
        let center = CGPoint(x: CGFloat(side) * 0.62, y: CGFloat(side) * 0.4)
        for ring in 1...max(1, rings) {
            let radius = CGFloat(ring) * CGFloat(side) / CGFloat(rings + 1) * 0.62
            context.setStrokeColor(red: 1, green: 1, blue: 1, alpha: 0.5 - 0.06 * CGFloat(ring))
            context.strokeEllipse(in: CGRect(
                x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        }
        context.setFillColor(red: 1, green: 1, blue: 1, alpha: 0.85)
        context.fillEllipse(in: CGRect(x: center.x - 7, y: center.y - 7, width: 14, height: 14))
        guard let image = context.makeImage() else { return nil }
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? out as Data : nil
    }
}

extension AppModel {
    /// Demo only: when the invented track ends it starts again, so the
    /// bar is never left standing at its end.
    func startDemoMusic() {
        demoMusicTicker?.cancel()
        demoMusicTicker = Task { @MainActor [weak self] in
            var from = DemoMusic.positionMs
            while !Task.isCancelled {
                let wait = UInt64(max(1, DemoMusic.durationMs - from + 1000)) * 1_000_000
                do { try await Task.sleep(nanoseconds: wait) } catch { return }
                guard let self, self.demoActive else { return }
                from = 0
                for widget in DemoMusic.playing(now: Date(), positionMs: 0) {
                    _ = self.home.apply(SurfaceOp(
                        scope: HomeBoard.slot, op: "widget.put", rev: self.home.rev + 1, widget: widget))
                }
            }
        }
    }
}
