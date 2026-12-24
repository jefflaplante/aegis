import AegisCore
import AegisFood
import AegisTraining
import Foundation

/// The gateway's ingest and query endpoints, without a gateway: the
/// plugin's configured tool, called as one of the owner's devices, and its
/// `data` back (`{}` when it has none). A refusal is the plugin's words.
public struct LocalEndpoint: Sendable {
    public enum Failure: Error, Equatable {
        case refused(String)
        case failed(String)
    }

    let plugins: LocalPlugins

    public init(plugins: LocalPlugins) {
        self.plugins = plugins
    }

    /// A tool whose answer is its text (an export): the content, as the
    /// owner's device.
    public func call(_ plugin: String, _ tool: String, args: Data) async throws -> String {
        let context = try JSONEncoder().encode(JSONValue.object(["origin": .string("device"), "principal": .string("owner")]))
        let raw = try await plugins.call(plugin, tool, context: context, args: args)
        struct Answer: Decodable {
            var ok: Bool
            var content: String?
            var error: String?
        }
        let answer = try JSONDecoder().decode(Answer.self, from: raw)
        guard answer.ok else { throw Failure.refused(answer.error ?? "\(plugin) did not take it") }
        return answer.content ?? ""
    }

    public func post(_ plugin: String, tool: String, body: Data, origin: String = "device") async throws -> Data {
        let context = try JSONEncoder().encode(JSONValue.object([
            "origin": .string(origin), "principal": .string("owner"), "client": .string("this iPhone"),
        ]))
        let raw: Data
        do {
            raw = try await plugins.call(plugin, tool, context: context, args: body)
        } catch {
            throw Failure.failed("\(error)")
        }
        struct Answer: Decodable {
            var ok: Bool
            var data: JSONValue?
            var error: String?
        }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: raw) else { throw Failure.failed("no answer") }
        guard answer.ok else { throw Failure.refused(answer.error ?? "\(plugin) did not take it") }
        guard let data = answer.data, data != .null else { return Data("{}".utf8) }
        return try JSONEncoder().encode(data)
    }
}

/// The food log's sync with fuel in this app (fuel's entry: ingest `sync`,
/// query `query`).
public struct LocalFoodGateway: FoodGateway {
    let endpoint: LocalEndpoint

    public init(plugins: LocalPlugins) {
        endpoint = LocalEndpoint(plugins: plugins)
    }

    public func sync(_ body: Data) async throws -> Data {
        try await Self.mapped { try await endpoint.post("fuel", tool: "sync", body: body) }
    }

    public func query(_ body: Data) async throws -> Data {
        try await Self.mapped { try await endpoint.post("fuel", tool: "query", body: body) }
    }

    private static func mapped(_ work: () async throws -> Data) async throws -> Data {
        do {
            return try await work()
        } catch LocalEndpoint.Failure.refused(let reason) {
            throw FoodSyncError.refused(String(reason.prefix(160)))
        } catch {
            throw FoodSyncError.offline
        }
    }
}

/// The Training pane's sync with reps in this app (reps' entry: ingest
/// `sync`).
public struct LocalTrainingTransport: SyncTransport {
    let endpoint: LocalEndpoint

    public init(plugins: LocalPlugins) {
        endpoint = LocalEndpoint(plugins: plugins)
    }

    public func post(_ body: Data) async throws -> Data {
        do {
            return try await endpoint.post("reps", tool: "sync", body: body)
        } catch LocalEndpoint.Failure.refused(let reason) {
            throw SyncTransportError.refused(reason)
        } catch {
            throw SyncTransportError.unreachable("the training store in this app did not answer")
        }
    }
}

/// Health sync's uploads to vitals in this app (vitals' entry: ingest
/// `ingest`).
public struct LocalHealthUploader: HealthUploader {
    let endpoint: LocalEndpoint

    public init(plugins: LocalPlugins) {
        endpoint = LocalEndpoint(plugins: plugins)
    }

    public func upload(_ body: Data) async throws -> HealthReceipt {
        let began = Date()
        do {
            let data = try await endpoint.post("vitals", tool: "ingest", body: body)
            guard let ack = try? JSONDecoder().decode(HealthAck.self, from: data) else {
                throw HealthUploadError.unreachable("the answer could not be read")
            }
            return HealthReceipt(ack: ack, connectSeconds: 0, uploadSeconds: Date().timeIntervalSince(began))
        } catch LocalEndpoint.Failure.refused(let reason) {
            throw HealthUploadError.refused(reason)
        } catch let error as HealthUploadError {
            throw error
        } catch {
            throw HealthUploadError.unreachable("the health store in this app did not answer")
        }
    }
}

/// The gateway's timers (an entry's `tick`), without a gateway: each
/// plugin's timer tool, called with origin `timer` at its interval while
/// the app runs. A tool's `next_tick_seconds` brings its next run forward,
/// kept between 5 seconds and the interval, as the gateway does.
@MainActor
public final class LocalTimers {
    public struct Timer: Sendable, Equatable {
        public var plugin: String
        public var tool: String
        public var every: TimeInterval
        public init(plugin: String, tool: String, every: TimeInterval) {
            self.plugin = plugin
            self.tool = tool
            self.every = every
        }
    }

    /// The timers of the entries the plugins' READMEs give.
    nonisolated public static let standard = [
        Timer(plugin: "fuel", tool: "tick", every: 900),
        Timer(plugin: "vitals", tool: "prune", every: 3600),
    ]

    private let plugins: LocalPlugins
    private let timers: [Timer]
    private var tasks: [Task<Void, Never>] = []
    /// A merge has the stores open: nothing runs until it is over.
    public var held = false {
        didSet {
            guard held != oldValue else { return }
            if held { stop() } else { start() }
        }
    }
    /// Told the views a run changed.
    public var onChanged: ((String, [String]) -> Void)?

    public init(plugins: LocalPlugins, timers: [Timer] = LocalTimers.standard) {
        self.plugins = plugins
        self.timers = timers
    }

    public func start() {
        guard tasks.isEmpty, !held else { return }
        for timer in timers {
            tasks.append(Task { [weak self] in
                var wait = timer.every
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
                    guard !Task.isCancelled, let self else { return }
                    wait = await self.run(timer)
                }
            })
        }
    }

    public func stop() {
        tasks.forEach { $0.cancel() }
        tasks = []
    }

    /// One run; the wait before the next.
    func run(_ timer: Timer) async -> TimeInterval {
        struct Answer: Decodable {
            var ok: Bool
            var changed: [String]?
            var next_tick_seconds: Double?
        }
        guard let context = try? JSONEncoder().encode(JSONValue.object(["origin": .string("timer"), "principal": .string("owner")])),
              let raw = try? await plugins.call(timer.plugin, timer.tool, context: context, args: Data("{}".utf8)),
              let answer = try? JSONDecoder().decode(Answer.self, from: raw) else { return timer.every }
        if let changed = answer.changed, !changed.isEmpty { onChanged?(timer.plugin, changed) }
        guard let next = answer.next_tick_seconds, next > 0 else { return timer.every }
        return min(max(next, 5), timer.every)
    }
}
