import AegisCore
import AegisScene
import CoreGraphics
import Foundation
import ImageIO

/// Invented content for `--demo`: a conversation, some tool activity, a
/// canvas, home tiles on eight pages (one of home devices, see DemoEntities, and one of their styles, see DemoEntityStyles; a mail-like list on the first; a long reading list that scrolls inside its tile and a fixed-width news tile on Desk; Journal with a hero tile and Health in columns; a music plugin's, see DemoMusic) and three pinned widgets. Nothing here comes from a real system.
enum DemoContent {
    static let conversation: [ChatItem] = [
        ChatItem(role: .user, text: "How is service alpha doing?"),
        ChatItem(role: .assistant, text: "Mostly healthy. The worker pod is restarting and p99 latency is up to 182 ms. I put the details on the canvas and pinned the rollout."),
        ChatItem(role: .user, text: "What changed in the last hour?"),
        ChatItem(role: .assistant, text: "Checking deploys and recent alerts", streaming: true),
    ]

    static let activity: [ToolActivity] = [
        ToolActivity(id: "demo-1", name: "Kubernetes", phase: .done),
        ToolActivity(id: "demo-2", name: "Datadog", phase: .running),
        ToolActivity(id: "demo-3", name: "Canvas", phase: .running),
    ]

    /// An invented activity log matching the demo conversation.
    static func trace(now: Date) -> [TraceEntry] {
        [
            TraceEntry(kind: .request, requestID: "demo-a", title: "Request", detail: "How is service alpha doing?", time: now.addingTimeInterval(-95)),
            TraceEntry(kind: .tool, requestID: "demo-a", title: "Kubernetes", detail: #"{"action":"get","kind":"pods","namespace":"alpha"}"#, output: "api 3/3 Running\nworker 0/1 CrashLoopBackOff\ncache 2/2 Running", duration: 412_000_000, time: now.addingTimeInterval(-93)),
            TraceEntry(kind: .tool, requestID: "demo-a", title: "Canvas", detail: #"{"action":"set","title":"Service alpha","root":{"type":"stack","children":[]}}"#, output: "Canvas set (rev 7). Shown on 1 client.", duration: 8_000_000, time: now.addingTimeInterval(-90)),
            TraceEntry(kind: .summary, requestID: "demo-a", title: "Turn finished", detail: Trace.summary(model: "example-model", promptTokens: 18_420, completionTokens: 512, totalTokens: 18_932, contextWindow: 200_000, requestCost: 0.0631, sessionCost: 0.41), time: now.addingTimeInterval(-88)),
            TraceEntry(kind: .request, requestID: "demo-b", title: "Request", detail: "What changed in the last hour?", time: now.addingTimeInterval(-20)),
            TraceEntry(kind: .tool, requestID: "demo-b", title: "Kubernetes", detail: #"{"action":"rollout_history","name":"worker"}"#, output: "REVISION 41  19:12  image v2.4.1", duration: 380_000_000, time: now.addingTimeInterval(-18)),
            TraceEntry(kind: .tool, requestID: "demo-b", title: "Datadog", detail: #"{"action":"events","query":"service:alpha","from":"-1h"}"#, status: .running, time: now.addingTimeInterval(-6)),
        ]
    }

    /// The saved home screen, with update times set relative to `now` so the
    /// tiles show plausible ages.
    static func home(now: Date) -> SurfaceOp {
        var widgets = (try? JSONDecoder().decode([SurfaceWidget].self, from: Data(homeJSON.utf8))) ?? []
        // The Styles page: every style of the entity node (DemoEntityStyles).
        widgets += (try? JSONDecoder().decode([SurfaceWidget].self, from: Data("[\(DemoEntityStyles.widgets)]".utf8))) ?? []
        // The Journal page: the bujo plugin's tiles (DemoJournal).
        widgets += (try? JSONDecoder().decode([SurfaceWidget].self, from: Data("[\(DemoJournal.widgets)]".utf8))) ?? []
        // The Health page: the vitals plugin's tiles (DemoHealth).
        widgets += (try? JSONDecoder().decode([SurfaceWidget].self, from: Data("[\(DemoHealth.widgets)]".utf8))) ?? []
        // The Board page: a split-flap board that changes (DemoBoard).
        widgets.append(DemoBoard.widget(showing: 0))
        widgets += (try? JSONDecoder().decode([SurfaceWidget].self, from: Data("[\(DemoBoard.widgets)]".utf8))) ?? []
        // The Music page and Home's Now playing tile: a music plugin's
        // tiles, with the track where it is as of `now` (DemoMusic).
        widgets += DemoMusic.widgets(now: now)
        let ages: [String: TimeInterval] = ["weather": 12 * 60, "inbox": 90, "calendar": 40, "markets": 4 * 60, "news": 3 * 3600]
        let formatter = ISO8601DateFormatter()
        let stamped = widgets.map { widget -> SurfaceWidget in
            var tile = widget
            tile.updatedAt = formatter.string(from: now.addingTimeInterval(-(ages[widget.id] ?? 0)))
            return tile
        }
        return SurfaceOp(scope: HomeBoard.slot, op: "snapshot", rev: 12, widgets: stamped, pages: homePages)
    }

    /// Eight home pages, so paging can be seen without a gateway. The
    /// built-in System tile is on none and so on the first page.
    static let homePages = [
        HomePage(id: "main", name: "Home"),
        HomePage(id: "house", name: "House"),
        HomePage(id: "desk", name: "Desk"),
        DemoEntityStyles.page,
        DemoJournal.page,
        DemoHealth.page,
        DemoBoard.page,
        DemoMusic.page,
    ]

    private static let homeJSON = #"""
    [
        {"id": "weather", "slot": "home", "page": "main", "title": "Weather", "refresh": {"every": "30m"}, "root": {"type": "stack", "axis": "v", "gap": 10, "children": [
          {"type": "metric", "label": "Springfield", "value": "11", "unit": "°C", "delta": "Feels 8°, gusts 40 km/h", "icon": "rain"},
          {"type": "grid", "columns": 2, "gap": 10, "children": [
            {"type": "metric", "size": "s", "label": "Humidity", "value": "85%", "icon": "humidity"},
            {"type": "metric", "size": "s", "label": "Wind", "value": "SW 18", "icon": "wind"},
            {"type": "metric", "size": "s", "label": "Sunset", "value": "16:16", "icon": "sunset"}
          ]},
          {"type": "forecast", "days": [
            {"label": "Mon", "icon": "rain", "high": "13°", "low": "7°", "detail": "45%"},
            {"label": "Tue", "icon": "heavy-rain", "high": "11°", "low": "6°", "detail": "89%"},
            {"label": "Wed", "icon": "partly-cloudy-day", "high": "12°", "low": "4°", "detail": "20%"},
            {"label": "Thu", "icon": "clear-day", "high": "10°", "low": "2°"}
          ]}
        ]}},
        {"id": "cameras", "slot": "home", "page": "main", "title": "Cameras", "order": 3, "span": 2, "root":
          {"type": "camera_wall", "refresh_seconds": 2}},
        {"id": "camera-timeline", "slot": "home", "page": "main", "title": "Detections", "order": 4, "span": 2, "root":
          {"type": "camera_timeline"}},
        {"id": "inbox", "slot": "home", "page": "main", "title": "Inbox", "order": 2, "refresh": {"every": "5m"}, "root": {"type": "list",
          "empty": "Inbox zero. Nothing needs you.",
          "actions": [
            {"id": "archive", "label": "Archive", "icon": "archive", "tone": "accent", "effect": "remove"},
            {"id": "trash", "label": "Trash", "icon": "trash", "tone": "crit", "effect": "remove"},
            {"id": "read", "label": "Read", "icon": "envelope-open", "tone": "info", "effect": "set", "set": {"unread": false}, "alt_label": "Unread", "alt_icon": "envelope"},
            {"id": "flag", "label": "Flag", "icon": "flag", "tone": "warn", "effect": "set", "set": {"flagged": true}, "alt_label": "Unflag"},
            {"id": "snooze", "label": "Snooze", "icon": "clock", "tone": "muted", "effect": "keep"},
            {"id": "reply", "label": "Reply", "icon": "reply", "tone": "ok", "effect": "keep"},
            {"id": "mute", "label": "Mute", "icon": "mute", "tone": "muted", "effect": "remove"}
          ],
          "leading": ["read", "reply"],
          "trailing": ["archive", "flag", "snooze"],
          "items": [
            {"id": "m1", "title": "Rex Okafor", "subtitle": "Capacity plan, second draft", "preview": "I moved the storage numbers to the appendix and added the two growth cases we talked about. Can you look before the 11:00 review?", "meta": "09:42", "unread": true, "detail": "## Capacity plan, second draft\n\nI moved the storage numbers to the appendix and added the two growth cases we talked about.\n\n1. **Steady**: 8% a quarter, no new region\n2. **Launch**: 20% in Q2, one new region\n\n> Can you look before the 11:00 review?\n\n| Case | Nodes | Cost |\n|---|---|---|\n| Steady | 42 | Flat |\n| Launch | 58 | +31% |\n\nThe draft is in the [planning folder](https://docs.example.com/capacity)."},
            {"id": "m2", "title": "Acme Billing", "subtitle": "Your March invoice is ready", "preview": "Invoice 2041 for the Acme Cloud team plan is available. The total is $412.00 and it is due on the 28th.", "meta": "09:15", "unread": true, "badge": "Invoice"},
            {"id": "m3", "title": "Mina Castellanos", "subtitle": "Re: change board agenda", "preview": "Works for me. I will bring the rollback notes for the worker deploy and we can decide on the limit then.", "meta": "08:51", "flagged": true},
            {"id": "m4", "title": "Example Status", "subtitle": "Resolved: regional storage latency", "preview": "The incident affecting object storage in the west region has been resolved. A review will follow within five days.", "meta": "08:20", "trailing": ["archive", "mute"], "leading": []},
            {"id": "m5", "title": "Distro Weekly", "subtitle": "Issue 214: the spring update", "preview": "What is new in the spring release, a look at the scheduler changes, and three tools worth a try.", "meta": "07:30", "unread": true, "badge": "News", "trailing": ["trash", "mute"], "leading": ["read"]},
            {"id": "m6", "title": "Jo Lindqvist", "subtitle": "Lunch Thursday?", "preview": "The noodle place by the station reopened. Thursday at 12:30 if you are free.", "meta": "Yesterday"},
            {"id": "m7", "title": "Acme Travel", "subtitle": "Itinerary: Springfield, 14 to 16 May", "preview": "Your booking is confirmed. Train out at 07:12 from platform 4, hotel check-in from 15:00.", "meta": "Yesterday", "badge": "Trip", "detail": "**Outbound** 14 May, 07:12, platform 4\n\n**Return** 16 May, 18:40\n\n- Hotel check-in from 15:00\n- Booking reference `EX-48213`"},
            {"id": "m8", "title": "Build bot", "subtitle": "nightly #1182 passed", "preview": "All 2,318 tests passed in 14 m 02 s. Two tests were slower than last week.", "meta": "Mon", "trailing": [], "leading": ["archive"]},
            {"id": "m9", "title": "Priya Raman", "subtitle": "Notes from the vendor call", "preview": "They can hold the current price through June if we sign by the 20th. Two open questions on support hours are in the doc.", "meta": "Mon", "unread": true},
            {"id": "m10", "title": "Example Library", "subtitle": "Two items are due on Friday", "preview": "Renew online or return them to any branch. Holds on one of the titles mean it cannot be renewed.", "meta": "Sun", "badge": "Due"}
          ]}},
        {"id": "devices", "slot": "home", "page": "house", "title": "Home", "order": 5, "span": 2, "root": {"type": "grid", "columns": 2, "gap": 12, "children": [
          {"type": "entity", "entity": "light.kitchen_ceiling", "label": "Ceiling"},
          {"type": "entity", "entity": "light.hall"},
          {"type": "entity", "entity": "switch.desk_lamp"},
          {"type": "entity", "entity": "climate.hallway"},
          {"type": "entity", "entity": "lock.front_door"},
          {"type": "entity", "entity": "alarm_control_panel.house"},
          {"type": "entity", "entity": "binary_sensor.washer_leak"},
          {"type": "entity", "entity": "sensor.outdoor_temperature"},
          {"type": "entity", "entity": "switch.water_main"},
          {"type": "entity", "entity": "scene.movie_night", "label": "Movies"},
          {"type": "entity", "entity": "script.goodnight"}
        ]}},
        {"id": "house", "slot": "home", "page": "house", "title": "House", "order": 4, "span": 2, "root": {"type": "house"}},
        {"id": "readings", "slot": "home", "page": "house", "title": "Readings", "order": 6, "root": {"type": "stack", "axis": "v", "gap": 10, "children": [
          {"type": "grid", "columns": 2, "gap": 12, "children": [
            {"type": "metric", "label": "Outdoor", "source": {"entity": "sensor.outdoor_temperature"}},
            {"type": "gauge", "label": "Hallway", "min": 10, "max": 30, "unit": "°C", "style": "ring", "source": {"entity": "climate.hallway", "attribute": "temperature"}},
            {"type": "metric", "label": "Attic", "sig_digits": 3, "source": {"entity": "sensor.attic_temperature"}},
            {"type": "metric", "label": "Attic, as reported", "source": {"entity": "sensor.attic_temperature"}}
          ]},
          {"type": "spark", "label": "Desk plug power", "source": {"entity": "sensor.desk_plug_power"}}
        ]}},
        {"id": "todo", "slot": "home", "page": "main", "title": "To do", "order": 15, "root": {"type": "checklist", "items": [
          {"id": "a", "label": "Review the capacity plan", "detail": "before the 11:00 review"},
          {"id": "b", "label": "Renew the staging certificate", "done": true},
          {"id": "c", "label": "Reply to the change board"}
        ]}},
        {"id": "calendar", "slot": "home", "page": "main", "title": "Calendar", "root": {"type": "timeline", "events": [
          {"time": "09:30", "label": "Platform standup, then the quarterly capacity walkthrough"},
          {"time": "11:00", "label": "Capacity review", "detail": "Room 4"},
          {"time": "14:00", "label": "Change board", "tone": "warn", "href": "https://changes.example.com/board"},
          {"time": "16:30", "label": "1:1"}
        ]}},
        {"id": "markets", "slot": "home", "page": "desk", "title": "Markets", "span": 2, "refresh": {"every": "15m"}, "root": {"type": "table", "columns": ["Symbol", "Last", "Day", "State", "Note"], "rows": [
          ["ACME", "$1,182.40", "+1.2%", "pre-market", "Earnings Thursday"],
          ["GLBX", "$64.05", "-0.4%", "closed", ""],
          ["NOVA", "$23.11", "+0.1%", "pre-market", "New high"],
          ["Index A", "5,412.80", "+0.3%", "closed", ""]
        ]}},
        {"id": "news", "slot": "home", "page": "desk", "title": "News", "width": "fixed", "root": {"type": "stack", "axis": "v", "gap": 8, "children": [
          {"type": "link", "label": "Example Cloud reports regional storage latency resolved", "href": "https://news.example.com/cloud-storage-latency", "detail": "Example News, 2 h ago"},
          {"type": "link", "label": "New kernel release lands with scheduler changes", "href": "https://www.example.org/kernel-release"},
          {"type": "link", "label": "Sample Linux distribution ships its spring update", "href": "https://distro.example.net/spring", "detail": "Distro Weekly, yesterday"}
        ]}},
        {"id": "reading", "slot": "home", "page": "desk", "title": "Reading list", "order": 30, "root": {"type": "list", "max_rows": 40, "items": [
            {"id": "r1", "title": "Designing data-intensive systems, ch. 7", "subtitle": "4 min read", "meta": "Mon"},
            {"id": "r2", "title": "The capacity plan, appendix B", "subtitle": "7 min read", "meta": "Tue"},
            {"id": "r3", "title": "Notes on the scheduler rewrite", "subtitle": "10 min read", "meta": "Wed"},
            {"id": "r4", "title": "Postmortem: regional storage latency", "subtitle": "13 min read", "meta": "Thu", "href": "https://news.example.com/regional-storage-latency", "detail": "On Tuesday at 14:02 the storage service in one region began to answer slowly. By 14:09 a third of the reads took longer than a second, and the services in front of it had started to queue.\n\n## What happened\n\nA routine rebalance moved more data than it should have. The limit that keeps it slow was read from a file that had been renamed in the morning, so the job fell back to its built-in default, which was written for much smaller disks.\n\nNothing was lost. Every write that was acknowledged is there, and the reads that failed were tried again by the clients within a minute.\n\n## Why it took forty minutes\n\nThe dashboard for the rebalance showed its *configured* limit and not the one in force. The people on call looked there first, saw the right number and went on to look for the cause elsewhere.\n\n- 14:02 the first slow reads\n- 14:11 the page went out\n- 14:38 the rebalance was found and stopped\n- 14:44 latency was back to normal\n\n## What changes\n\nThe job now refuses to start without a limit it has read, and the dashboard shows the one it is using. A rebalance also stops by itself when reads slow down, which would have ended this one in its first two minutes.\n\nThe last change is a small one. The rename that began all this was reviewed by two people, and neither could have known what read the file: the name now carries a note of who does."},
            {"id": "r5", "title": "A field guide to cache invalidation", "subtitle": "16 min read", "meta": "Fri"},
            {"id": "r6", "title": "Rollout safety checklist", "subtitle": "19 min read", "meta": "Sat"},
            {"id": "r7", "title": "Why queues back up", "subtitle": "5 min read", "meta": "Sun"},
            {"id": "r8", "title": "Kernel release notes, spring", "subtitle": "8 min read", "meta": "Mon"},
            {"id": "r9", "title": "Reading a flame graph", "subtitle": "11 min read", "meta": "Tue"},
            {"id": "r10", "title": "Budgeting error budgets", "subtitle": "14 min read", "meta": "Wed"},
            {"id": "r11", "title": "The worker's memory profile", "subtitle": "17 min read", "meta": "Thu"},
            {"id": "r12", "title": "On-call handbook, section 4", "subtitle": "20 min read", "meta": "Fri"},
            {"id": "r13", "title": "Writing runbooks people use", "subtitle": "6 min read", "meta": "Sat"},
            {"id": "r14", "title": "Load shedding, revisited", "subtitle": "9 min read", "meta": "Sun"},
            {"id": "r15", "title": "Distro Weekly 214", "subtitle": "12 min read", "meta": "Mon"},
            {"id": "r16", "title": "Change board minutes", "subtitle": "15 min read", "meta": "Tue"},
            {"id": "r17", "title": "Vendor contract, support hours", "subtitle": "18 min read", "meta": "Wed"},
            {"id": "r18", "title": "Observability without the noise", "subtitle": "4 min read", "meta": "Thu"}
        ]}}
    ]
    """#

    /// A written report: the canvas used for a long, formatted answer.
    static var report: SurfaceOp? {
        try? JSONDecoder().decode(SurfaceOp.self, from: Data(reportJSON.utf8))
    }

    static let reportReply = "Short version: the **worker** runs out of memory after `v2.4.1`. Two ways out:\n\n1. Roll back, low risk\n2. Raise the limit to `1 Gi`\n\nThe full write-up is on the canvas."

    private static let reportJSON = #"""
    {
      "op": "snapshot", "rev": 8,
      "canvas": {
        "title": "Incident review",
        "root": {"type": "stack", "axis": "v", "gap": 12, "children": [
          {"type": "text", "value": "Worker crash loop", "style": "title", "size": "xl", "align": "center"},
          {"type": "text", "value": "Service alpha, deploy v2.4.1", "style": "caption", "italic": true, "align": "center", "tone": "muted"},
          {"type": "grid", "columns": 2, "gap": 14, "children": [
            {"type": "image", "media": "d0000000000000000000000000000001", "media_type": "image/svg+xml", "w": 320, "h": 160, "alt": "Memory use of the worker", "caption": "SVG: worker memory against its limit"},
            {"type": "image", "media": "d0000000000000000000000000000002", "media_type": "image/png", "w": 320, "h": 160, "alt": "Restarts per minute", "caption": "PNG: restarts per minute"}
          ]},
          {"type": "html", "scripts": true, "images": [{"name": "restarts", "media": "d0000000000000000000000000000002", "media_type": "image/png"}], "value": "<style>.row{display:flex;gap:10px}.card{flex:1;border:1px solid var(--line);background:var(--panel);padding:10px}.card b{display:block;font-size:1.6em}.bad{color:var(--crit)}.good{color:var(--ok)}img{height:44px;display:block}</style><div class=\"row\"><div class=\"card\"><span>Restarts</span><b class=\"bad\">14</b></div><div class=\"card\"><span>p99 latency</span><b>182 ms</b></div><div class=\"card\"><span>From the media store</span><img alt=\"\" src=\"media:restarts\"></div></div><p id=\"s\">HTML block: scripts are off.</p><script>document.getElementById('s').textContent='HTML block: the page script ran. See the runbook link below.'</script><p><a href=\"https://example.com/runbooks/worker\">Runbook</a></p>"},
          {"type": "table", "columns": ["#", "Item", "Why it hurts", "Fix"], "rows": [
            ["1", "Memory limit", "The new build loads a larger cache at start, about 640 Mi cold, and the kernel kills the process before it finishes warming up", "Raise the limit to 1 Gi or roll back; the rollback is the low-risk option"],
            ["2", "No readiness gate", "Traffic reaches a pod that is still loading its cache", "Add a readiness probe on the cache"]
          ]},
          {"type": "grid", "columns": 2, "gap": 14, "children": [
            {"type": "panel", "title": "Polish", "children": [{"type": "kv", "pairs": [
              {"k": "Probe", "v": "one readiness check per pod"}
            ]}]},
            {"type": "panel", "title": "Add / delete", "children": [{"type": "kv", "pairs": [
              {"k": "Add: alert", "v": "page when restarts exceed three in ten minutes, so the next crash loop is caught before latency moves"},
              {"k": "Add: budget", "v": "a memory budget in the release checklist, with the cold-start figure and the limit side by side"},
              {"k": "Delete: retry", "v": "the blanket job retry, which hid the first two crashes from everyone"}
            ]}]}
          ]},
          {"type": "text", "value": "Receipts: review of deploy v2.4.1, service alpha.", "style": "caption", "tone": "muted"},
          {"type": "markdown", "value": "## What happened\n\nThe **worker** pod has been restarting since `19:44`, right after deploy *v2.4.1*. Each restart drops in-flight jobs, which is why p99 latency climbed while the API itself stayed healthy.\n\n## Why\n\n1. The memory limit is `512 Mi`\n2. The new build loads a larger cache at start\n   - about 640 Mi on a cold start\n   - about 410 Mi once warm\n3. The kernel kills the process before it finishes warming up\n\n> Rolling back clears it right away. Raising the limit keeps the release.\n\n## Options\n\n| Option | Effect | Risk |\n|---|---|---|\n| Roll back | Back to v2.4.0 | Low |\n| Raise limit to `1 Gi` | Keeps v2.4.1 | Medium |\n\n```bash\nkubectl rollout undo deploy/worker\n```\n\n---\n\nSee the [runbook](https://example.com/runbooks/worker) for the full procedure."}
        ]}
      },
      "widgets": []
    }
    """#

    // MARK: Demo images (drawn here; nothing is fetched)

    static let demoSVGID = "d0000000000000000000000000000001"
    static let demoPNGID = "d0000000000000000000000000000002"

    /// The bytes behind the demo canvas's image nodes.
    static func media(_ id: String) -> (data: Data, mediaType: String)? {
        switch id {
        case demoSVGID: return (Data(demoSVG.utf8), "image/svg+xml")
        case demoPNGID: return demoPNG.map { ($0, "image/png") }
        default: return DemoMusic.media(id)
        }
    }

    /// A line chart as an SVG, with a script that must never run.
    private static let demoSVG = """
    <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 320 160">
      <script>document.body.innerHTML = 'script ran'</script>
      <rect width="320" height="160" fill="#07121c"/>
      <line x1="0" y1="48" x2="320" y2="48" stroke="#ff6b6b" stroke-width="1.5" stroke-dasharray="6 4"/>
      <text x="8" y="40" fill="#ff6b6b" font-family="Menlo, monospace" font-size="11">limit 512 Mi</text>
      <polyline fill="none" stroke="#4fd8ff" stroke-width="2.5"
        points="0,130 40,124 80,118 120,100 160,92 200,70 240,52 250,140 280,96 310,50 320,140"/>
      <circle cx="240" cy="52" r="4" fill="#ffb547"/><circle cx="310" cy="50" r="4" fill="#ffb547"/>
    </svg>
    """

    /// A bar chart drawn into a bitmap and encoded as PNG.
    static let demoPNG: Data? = {
        let width = 640, height = 320
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.setFillColor(red: 0.03, green: 0.07, blue: 0.11, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let values: [CGFloat] = [1, 1, 2, 1, 3, 5, 8, 6, 9, 11, 10, 12]
        let slot = CGFloat(width) / CGFloat(values.count)
        for (index, value) in values.enumerated() {
            let warm = value >= 8
            context.setFillColor(red: warm ? 1 : 0.31, green: warm ? 0.71 : 0.85, blue: warm ? 0.28 : 1, alpha: 1)
            context.fill(CGRect(x: CGFloat(index) * slot + 8, y: 16, width: slot - 16, height: value / 12 * CGFloat(height - 48)))
        }
        guard let image = context.makeImage() else { return nil }
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, nil)
        return CGImageDestinationFinalize(destination) ? out as Data : nil
    }()

    static var surface: SurfaceOp? {
        try? JSONDecoder().decode(SurfaceOp.self, from: Data(surfaceJSON.utf8))
    }

    private static let surfaceJSON = #"""
    {
      "op": "snapshot", "rev": 7,
      "canvas": {
        "title": "Service alpha",
        "root": {"type": "stack", "axis": "v", "gap": 14, "children": [
          {"type": "grid", "columns": 3, "gap": 16, "children": [
            {"type": "gauge", "id": "cpu", "label": "CPU", "value": 61, "max": 100, "unit": "%", "tone": "ok"},
            {"type": "metric", "id": "p99", "label": "p99 latency", "value": "182", "unit": "ms", "delta": "+38 vs 1h", "trend": "up", "tone": "warn"},
            {"type": "spark", "label": "Requests / s", "values": [610, 640, 600, 690, 670, 740, 720, 790, 760, 830, 842]}
          ]},
          {"type": "chart", "kind": "line", "title": "Latency, last hour",
           "x_labels": ["19:00", "19:15", "19:30", "19:45", "20:00"],
           "series": [
             {"name": "p50", "values": [58, 60, 57, 61, 59, 62, 60, 63, 61, 62, 60]},
             {"name": "p99", "tone": "warn", "values": [118, 116, 124, 121, 131, 128, 148, 153, 165, 174, 182]}
           ]},
          {"type": "grid", "columns": 12, "gap": 16, "children": [
            {"type": "panel", "title": "Workloads", "span": 7, "children": [
              {"type": "status_list", "items": [
                {"label": "api", "state": "ok", "detail": "3/3"},
                {"label": "worker", "state": "crit", "detail": "restarting"},
                {"label": "cache", "state": "warn", "detail": "evictions"},
                {"label": "migrate", "state": "busy", "detail": "job 2/5"}
              ]}
            ]},
            {"type": "panel", "title": "Timeline", "span": 5, "height": 150, "children": [
              {"type": "timeline", "events": [
                {"time": "19:12", "label": "Deploy v2.4.1 started", "tone": "accent"},
                {"time": "19:31", "label": "p99 above 150 ms", "tone": "warn"},
                {"time": "19:44", "label": "worker entered crash loop", "detail": "Out of memory, limit 512 Mi", "tone": "crit"}
              ]}
            ]}
          ]},
          {"type": "markdown", "value": "## What happened\n\nThe **worker** pod has been restarting since `19:44`, right after deploy *v2.4.1*.\n\n1. Memory limit is `512 Mi`\n2. The new build loads a larger cache\n   - about 640 Mi at start\n\n> Rolling back clears it; raising the limit keeps the release.\n\n| Option | Risk |\n|---|---|\n| Roll back | Low |\n| Raise limit | Medium |\n\n```bash\nkubectl rollout undo deploy/worker\n```"},
          {"type": "panel", "title": "Garage", "children": [
            {"type": "entity", "entity": "cover.garage_door"},
            {"type": "entity", "entity": "cover.garage_door", "label": "Door position", "show": "slider"},
            {"type": "entity", "entity": "sensor.water_flow"}
          ]},
          {"type": "action", "action_id": "restart-worker", "label": "Restart worker", "confirm": "restart worker?", "tone": "warn"}
        ]}
      },
      "widgets": [
        {"id": "rollout", "title": "Rollout", "root": {"type": "stack", "axis": "v", "gap": 6, "children": [
          {"type": "progress", "label": "3 of 8 pods", "value": 0.38},
          {"type": "text", "value": "canary healthy", "style": "caption", "tone": "ok"}
        ]}},
        {"id": "on-call", "title": "On call", "root": {"type": "kv", "pairs": [
          {"k": "Primary", "v": "A. Rivera"},
          {"k": "Until", "v": "Mon 09:00"},
          {"k": "Open pages", "v": "1", "tone": "warn"}
        ]}},
        {"id": "error-budget", "title": "Error budget", "root": {"type": "gauge", "label": "30 day", "value": 72, "max": 100, "unit": "%", "style": "bar", "tone": "ok"}}
      ]
    }
    """#
}
