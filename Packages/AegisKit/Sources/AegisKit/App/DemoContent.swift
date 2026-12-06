import AegisCore
import Foundation

/// Invented content for `--demo`: a conversation, some tool activity, a
/// canvas and three widgets. Nothing here comes from a real system.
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
          {"type": "grid", "columns": 2, "gap": 16, "children": [
            {"type": "panel", "title": "Workloads", "children": [
              {"type": "status_list", "items": [
                {"label": "api", "state": "ok", "detail": "3/3"},
                {"label": "worker", "state": "crit", "detail": "restarting"},
                {"label": "cache", "state": "warn", "detail": "evictions"},
                {"label": "migrate", "state": "busy", "detail": "job 2/5"}
              ]}
            ]},
            {"type": "panel", "title": "Timeline", "children": [
              {"type": "timeline", "events": [
                {"time": "19:12", "label": "Deploy v2.4.1 started", "tone": "accent"},
                {"time": "19:31", "label": "p99 above 150 ms", "tone": "warn"},
                {"time": "19:44", "label": "worker entered crash loop", "detail": "Out of memory, limit 512 Mi", "tone": "crit"}
              ]}
            ]}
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
