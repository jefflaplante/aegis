import AegisPluginsC
import Foundation

/// The plugins linked into the app (fuel, reps, vitals), called without a
/// gateway. Each call runs on a queue of its own, never on the main thread:
/// a call blocks until the plugin has answered, and a write waits for the
/// plugin's other writes. Answers are protocol 1's JSON, as a gateway
/// would pass them on: a CallResult from `call`, a ViewResult from `view`.
public actor LocalPluginHost {
    public static let shared = LocalPluginHost()

    public enum Failure: Error, CustomStringConvertible {
        case notOpen
        case open(String)
        case store(String)
        public var description: String {
            switch self {
            case .notOpen: return "the plugins are not open"
            case .open(let why): return "the plugins did not open: \(why)"
            case .store(let why): return why
            }
        }
    }

    /// Where calls run. Concurrent: the plugins run reads in parallel and
    /// put their own writes in line.
    private let queue = DispatchQueue(label: "aegis.plugins", qos: .userInitiated, attributes: .concurrent)
    private var opened = false
    /// The folder the stores are open in.
    private var openRoot = ""
    /// The time zone the plugins were told.
    private var zone = ""

    /// Go cannot find out the phone's zone on iOS, and it changes on a trip.
    private func tellZone() {
        let now = TimeZone.autoupdatingCurrent
        guard now.identifier != zone else { return }
        zone = now.identifier
        plugins_set_zone(zone, Int32(now.secondsFromGMT()))
    }

    public init() {}

    /// Opens each plugin's store under `dataRoot` (one folder per plugin).
    /// `foodsDB` is the read-only reference food database in the bundle.
    /// Opening the same folder again is a no-op; another one closes the
    /// first.
    public func open(dataRoot: URL, foodsDB: URL?) async throws {
        let root = dataRoot.path
        if opened {
            if openRoot == root { return }
            await close()
        }
        tellZone()
        let foods = foodsDB?.path ?? ""
        let error: String? = await run {
            guard let out = plugins_open(root, foods) else { return nil }
            defer { plugin_free(out) }
            return String(cString: out)
        }
        if let error { throw Failure.open(error) }
        opened = true
        openRoot = root
    }

    public var isOpen: Bool { opened }

    /// Closes the stores. A call after it fails until `open` runs again.
    public func close() async {
        guard opened else { return }
        await run { plugins_close() }
        opened = false
    }

    /// A plugin's manifest, as JSON.
    public func manifest(_ plugin: String) async throws -> Data {
        guard opened else { throw Failure.notOpen }
        return await run { Self.take(plugin_manifest(plugin)) }
    }

    /// Runs a tool. `context` is the call's CallContext (its origin at
    /// least), `args` the arguments as JSON. The answer is a CallResult.
    public func call(_ plugin: String, _ tool: String, context: [String: Any], args: Data? = nil) async throws -> Data {
        guard opened else { throw Failure.notOpen }
        tellZone()
        let ctx = String(decoding: try JSONSerialization.data(withJSONObject: context), as: UTF8.self)
        let argText = args.map { String(decoding: $0, as: UTF8.self) } ?? ""
        return await run { Self.take(plugin_call(plugin, tool, ctx, argText)) }
    }

    /// Draws a view. `request` is the ViewRequest as JSON (its view is set
    /// from `view`). The answer is a ViewResult.
    public func view(_ plugin: String, _ view: String, request: Data) async throws -> Data {
        guard opened else { throw Failure.notOpen }
        tellZone()
        let req = String(decoding: request, as: UTF8.self)
        return await run { Self.take(plugin_view(plugin, view, req)) }
    }

    /// A consistent copy of each open store, in `<dest>/<plugin>/<plugin>.db`.
    public func snapshot(to dest: URL) async throws -> [String: [String: Int]] {
        guard opened else { throw Failure.notOpen }
        let path = dest.path
        return try Self.counts(await run { Self.take(plugins_snapshot(path)) })
    }

    /// How many rows each table of the open stores has.
    public func counts() async throws -> [String: [String: Int]] {
        guard opened else { throw Failure.notOpen }
        return try Self.counts(await run { Self.take(plugins_counts()) })
    }

    /// Tries stores under another folder: whole, and the plugins open and
    /// answer from them. The open stores are not touched.
    public func check(_ root: URL, foodsDB: URL?) async throws -> [String: [String: Int]] {
        let path = root.path, foods = foodsDB?.path ?? ""
        return try Self.counts(await run { Self.take(plugins_check(path, foods)) })
    }

    private struct Counted: Decodable {
        var ok: Bool
        var error: String?
        var counts: [String: [String: Int]]?
    }

    private static func counts(_ answer: Data) throws -> [String: [String: Int]] {
        let said = try JSONDecoder().decode(Counted.self, from: answer)
        guard said.ok, let counts = said.counts else { throw Failure.store(said.error ?? "no answer") }
        return counts
    }

    private nonisolated func run<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { done in
            queue.async { done.resume(returning: work()) }
        }
    }

    private static func take(_ out: UnsafeMutablePointer<CChar>?) -> Data {
        guard let out else { return Data(#"{"ok":false,"error":"no answer"}"#.utf8) }
        defer { plugin_free(out) }
        return Data(bytes: out, count: strlen(out))
    }
}
