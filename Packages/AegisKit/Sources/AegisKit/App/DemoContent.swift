import AegisCore
import Foundation

/// Invented content for `--demo`: a conversation, some tool activity, a
/// canvas, home tiles and three pinned widgets. Nothing here comes from a real system.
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
        let widgets = (try? JSONDecoder().decode([SurfaceWidget].self, from: Data(homeJSON.utf8))) ?? []
        let ages: [String: TimeInterval] = ["weather": 12 * 60, "calendar": 40, "markets": 4 * 60, "news": 3 * 3600]
        let formatter = ISO8601DateFormatter()
        let stamped = widgets.map { widget -> SurfaceWidget in
            var tile = widget
            tile.updatedAt = formatter.string(from: now.addingTimeInterval(-(ages[widget.id] ?? 0)))
            return tile
        }
        return SurfaceOp(scope: HomeBoard.slot, op: "snapshot", rev: 12, widgets: stamped)
    }

    private static let homeJSON = #"""
    [
        {"id": "weather", "slot": "home", "title": "Weather", "refresh": {"every": "30m"}, "root": {"type": "stack", "axis": "v", "gap": 8, "children": [
          {"type": "metric", "label": "Springfield", "value": "11", "unit": "°C", "delta": "light rain"},
          {"type": "kv", "pairs": [
            {"k": "Today", "v": "13° / 7°"},
            {"k": "Tomorrow", "v": "10° / 4°, clearing"},
            {"k": "Wind", "v": "18 km/h SW"}
          ]}
        ]}},
        {"id": "calendar", "slot": "home", "title": "Calendar", "root": {"type": "timeline", "events": [
          {"time": "09:30", "label": "Platform standup, then the quarterly capacity walkthrough"},
          {"time": "11:00", "label": "Capacity review", "detail": "Room 4"},
          {"time": "14:00", "label": "Change board", "tone": "warn"},
          {"time": "16:30", "label": "1:1"}
        ]}},
        {"id": "markets", "slot": "home", "title": "Markets", "span": 2, "refresh": {"every": "15m"}, "root": {"type": "table", "columns": ["Symbol", "Last", "Day", "State", "Note"], "rows": [
          ["ACME", "$1,182.40", "+1.2%", "pre-market", "Earnings Thursday"],
          ["GLBX", "$64.05", "-0.4%", "closed", ""],
          ["NOVA", "$23.11", "+0.1%", "pre-market", "New high"],
          ["Index A", "5,412.80", "+0.3%", "closed", ""]
        ]}},
        {"id": "news", "slot": "home", "title": "News", "root": {"type": "stack", "axis": "v", "gap": 8, "children": [
          {"type": "text", "value": "Example Cloud reports regional storage latency resolved", "style": "body"},
          {"type": "text", "value": "New kernel release lands with scheduler changes", "style": "body"},
          {"type": "text", "value": "Sample Linux distribution ships its spring update", "style": "body", "tone": "muted"}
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
          {"type": "markdown", "value": "## What happened\n\nThe **worker** pod has been restarting since `19:44`, right after deploy *v2.4.1*. Each restart drops in-flight jobs, which is why p99 latency climbed while the API itself stayed healthy.\n\n## Why\n\n1. The memory limit is `512 Mi`\n2. The new build loads a larger cache at start\n   - about 640 Mi on a cold start\n   - about 410 Mi once warm\n3. The kernel kills the process before it finishes warming up\n\n> Rolling back clears it right away. Raising the limit keeps the release.\n\n## Options\n\n| Option | Effect | Risk |\n|---|---|---|\n| Roll back | Back to v2.4.0 | Low |\n| Raise limit to `1 Gi` | Keeps v2.4.1 | Medium |\n\n```bash\nkubectl rollout undo deploy/worker\n```\n\n---\n\nSee the [runbook](https://example.com/runbooks/worker) for the full procedure."}
        ]}
      },
      "widgets": []
    }
    """#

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
