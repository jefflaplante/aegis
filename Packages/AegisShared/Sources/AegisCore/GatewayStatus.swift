import Foundation

/// What Conduit's `GET /api/status` reports: the build, the host it runs
/// on, its activity, and health checks the gateway has already judged.
/// Every field is optional: an older or non-Linux gateway sends fewer.
public struct GatewayStatus: Decodable, Equatable, Sendable {
    public struct Build: Decodable, Equatable, Sendable {
        public var version: String?
        public var gitCommit: String?
        public var buildDate: String?
        public var goVersion: String?
    }

    public struct Host: Decodable, Equatable, Sendable {
        public var hostname: String?
        public var os: String?
        public var arch: String?
        public var kernel: String?
        public var cpus: Int?
        public var uptimeSeconds: Int?
        public var load1: Double?
        public var load5: Double?
        public var load15: Double?
        public var memTotalBytes: Double?
        public var memAvailableBytes: Double?
        public var diskTotalBytes: Double?
        public var diskFreeBytes: Double?
    }

    /// One health heuristic: `state` is ok, warn or crit.
    public struct Check: Decodable, Equatable, Sendable, Identifiable {
        public var name: String
        public var state: String
        public var detail: String?
        public var id: String { name }
    }

    public struct Process: Decodable, Equatable, Sendable {
        public var memoryBytes: Double?
        public var goroutines: Int?
    }

    public struct Sessions: Decodable, Equatable, Sendable {
        public var active: Int?
        public var processing: Int?
        public var total: Int?
    }

    public struct Requests: Decodable, Equatable, Sendable {
        public var completed: Int?
        public var failed: Int?
        public var queueDepth: Int?
    }

    public struct TokenWindow: Decodable, Equatable, Sendable {
        public var requests: Int?
        public var inputTokens: Int?
        public var outputTokens: Int?
        public var cacheReadTokens: Int?
        public var errors: Int?
    }

    public struct Tokens: Decodable, Equatable, Sendable {
        public var hour: TokenWindow?
        public var day: TokenWindow?
    }

    public var status: String?
    public var build: Build?
    public var tools: [String]?
    public var uptimeSeconds: Int?
    public var host: Host?
    public var checks: [Check]?
    public var process: Process?
    public var sessions: Sessions?
    public var requests: Requests?
    public var tokens: Tokens?

    public static func decode(_ data: Data) throws -> GatewayStatus {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(GatewayStatus.self, from: data)
    }

    // MARK: Lines for people

    /// "1d 20h", "3h 12m", "4m", "45s".
    public static func duration(_ seconds: Int?) -> String? {
        guard let seconds, seconds >= 0 else { return nil }
        let days = seconds / 86_400
        let hours = seconds % 86_400 / 3_600
        let minutes = seconds % 3_600 / 60
        if days > 0 { return "\(days)d \(hours)h" }
        if hours > 0 { return "\(hours)h \(minutes)m" }
        if minutes > 0 { return "\(minutes)m" }
        return "\(seconds)s"
    }

    /// "1.6 GiB", in binary units like the gateway's own check lines.
    public static func bytes(_ count: Double?) -> String? {
        guard let count, count >= 0 else { return nil }
        if count < 1024 { return "\(Int(count)) B" }
        var value = count
        var unit = "B"
        for next in ["KiB", "MiB", "GiB", "TiB", "PiB"] {
            value /= 1024
            unit = next
            if value < 1024 { break }
        }
        return String(format: "%.1f %@", value, unit)
    }

    /// "12.4k", "3.1M": token counts are read at a glance, not to the unit.
    public static func count(_ value: Int?) -> String? {
        guard let value, value >= 0 else { return nil }
        if value < 1_000 { return "\(value)" }
        if value < 1_000_000 { return String(format: "%.1fk", Double(value) / 1_000) }
        return String(format: "%.1fM", Double(value) / 1_000_000)
    }

    /// "0.04 · 0.10 · 0.09 on 4 CPUs".
    public var loadLine: String? {
        guard let host, let one = host.load1, let five = host.load5, let fifteen = host.load15 else { return nil }
        let loads = String(format: "%.2f · %.2f · %.2f", one, five, fifteen)
        guard let cpus = host.cpus, cpus > 0 else { return loads }
        return "\(loads) on \(cpus) CPU\(cpus == 1 ? "" : "s")"
    }

    /// "5.6 GiB of 7.2 GiB available".
    public var memoryLine: String? {
        guard let total = Self.bytes(host?.memTotalBytes), (host?.memTotalBytes ?? 0) > 0,
              let free = Self.bytes(host?.memAvailableBytes)
        else { return nil }
        return "\(free) of \(total) available"
    }

    /// "12.0 GiB of 96.0 GiB free".
    public var diskLine: String? {
        guard let total = Self.bytes(host?.diskTotalBytes), (host?.diskTotalBytes ?? 0) > 0,
              let free = Self.bytes(host?.diskFreeBytes)
        else { return nil }
        return "\(free) of \(total) free"
    }

    /// "14 calls · 120.5k in · 8.2k out" for the last hour.
    public var tokensHourLine: String? {
        guard let hour = tokens?.hour, let calls = hour.requests else { return nil }
        if calls == 0 { return "no AI calls" }
        var parts = ["\(calls) call\(calls == 1 ? "" : "s")"]
        if let input = Self.count(hour.inputTokens) { parts.append("\(input) in") }
        if let output = Self.count(hour.outputTokens) { parts.append("\(output) out") }
        if let errors = hour.errors, errors > 0 { parts.append("\(errors) failed") }
        return parts.joined(separator: " · ")
    }
}
