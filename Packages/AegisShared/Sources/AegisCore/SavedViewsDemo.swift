import Foundation

/// Invented saved views for the demo (`--demo`, "Try the demo"), so the saved-view
/// list can be seen and used without a gateway. Kept in AegisCore, beside
/// the list they feed, so the tests can check that every demo view opens.
/// Nothing here comes from a real system.
public enum SavedViewsDemo {
    /// The list as a gateway would send it, sorted by name. The tile view is
    /// there to show that only canvas views are offered.
    public static let views: [SavedView] = [
        SavedView(name: "capacity", kind: "canvas", description: "Cluster capacity by node pool"),
        SavedView(name: "on-call", kind: "canvas", description: "This week's rota and open pages"),
        SavedView(name: "service-alpha", kind: "canvas", description: "Service alpha health at a glance"),
        SavedView(name: "water", kind: "tile", description: "Water use today"),
    ]

    /// The canvas a demo view opens, as the gateway would set it.
    public static func canvas(for name: String) -> SurfaceCanvas? {
        guard let json = scenes[name],
              let canvas = try? JSONDecoder().decode(SurfaceCanvas.self, from: Data(json.utf8)),
              canvas.root != nil
        else { return nil }
        return canvas
    }

    private static let scenes: [String: String] = [
        "capacity": #"""
        {"title": "Capacity", "root": {"type": "stack", "axis": "v", "gap": 14, "children": [
          {"type": "grid", "columns": 3, "gap": 16, "children": [
            {"type": "gauge", "id": "cpu", "label": "CPU requested", "value": 68, "max": 100, "unit": "%", "tone": "ok"},
            {"type": "gauge", "id": "memory", "label": "Memory requested", "value": 81, "max": 100, "unit": "%", "tone": "warn"},
            {"type": "metric", "id": "nodes", "label": "Nodes", "value": "42", "delta": "+2 this week", "trend": "up"}
          ]},
          {"type": "table", "id": "pools", "columns": ["Pool", "Nodes", "CPU", "Memory"], "rows": [
            ["general", "24", "64%", "77%"],
            ["batch", "12", "81%", "88%"],
            ["edge", "6", "39%", "52%"]
          ]}
        ]}}
        """#,
        "on-call": #"""
        {"title": "On call", "root": {"type": "stack", "axis": "v", "gap": 14, "children": [
          {"type": "kv", "id": "rota", "pairs": [
            {"k": "Primary", "v": "A. Rivera"},
            {"k": "Secondary", "v": "J. Doe"},
            {"k": "Hand-over", "v": "Mon 09:00"}
          ]},
          {"type": "status_list", "id": "pages", "items": [
            {"label": "Disk 85% on db-2", "state": "warn", "detail": "acknowledged"},
            {"label": "Worker crash loop", "state": "crit", "detail": "open"}
          ]}
        ]}}
        """#,
        "service-alpha": #"""
        {"title": "Service alpha", "root": {"type": "stack", "axis": "v", "gap": 14, "children": [
          {"type": "grid", "columns": 3, "gap": 16, "children": [
            {"type": "metric", "id": "p99", "label": "p99 latency", "value": "141", "unit": "ms", "tone": "ok"},
            {"type": "metric", "id": "errors", "label": "Error rate", "value": "0.4", "unit": "%"},
            {"type": "spark", "id": "rps", "label": "Requests / s", "values": [610, 640, 600, 690, 670, 740, 720, 790]}
          ]},
          {"type": "status_list", "id": "workloads", "items": [
            {"label": "api", "state": "ok", "detail": "3/3"},
            {"label": "worker", "state": "ok", "detail": "2/2"},
            {"label": "cache", "state": "warn", "detail": "evictions"}
          ]}
        ]}}
        """#,
    ]
}
