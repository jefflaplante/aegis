import AegisCore
import Foundation
#if canImport(AegisPlugins)
import AegisPlugins
#endif

/// Why a call to a store did not give an answer, told apart by what is
/// known of it: `unreachable`, `timedOut` and `unreadable` leave open whether the call
/// was done.
public enum MergeFailure: Error, Equatable, Sendable {
    /// The plugin said no, in its own words. Nothing was done.
    case refused(String)
    /// The tools are not there: an older Conduit or plugin, or an entry
    /// without `device_tools`. With Conduit's words, if it had any.
    case missing(String?)
    case notAllowed(String)
    case notConfigured
    case tooLarge
    /// Too many calls: not run, to be sent again after this many seconds.
    case busy(TimeInterval)
    /// No answer: it may have been done all the same.
    case unreachable(String)
    /// Conduit stopped the plugin after this many seconds, its limit for
    /// one call. A write may be done or not.
    case timedOut(Int?)
    /// It answered, in words this version cannot read.
    case unreadable

    /// The call was turned away before it did anything.
    var isRefusal: Bool {
        switch self {
        case .refused, .missing, .notAllowed, .notConfigured, .tooLarge, .busy: return true
        case .unreachable, .timedOut, .unreadable: return false
        }
    }
}

/// One of the two copies, reached by the merge tools' names.
public protocol MergeEnd: Sendable {
    /// A tool's `data`. Throws `MergeFailure`.
    func call(_ plugin: MergePlugin, _ tool: String, _ args: Data) async throws -> Data
}

/// The copy on this iPhone, through the plugins inside the app.
public struct LocalMergeEnd: MergeEnd {
    let endpoint: LocalEndpoint

    public init(plugins: LocalPlugins) {
        endpoint = LocalEndpoint(plugins: plugins)
    }

    public func call(_ plugin: MergePlugin, _ tool: String, _ args: Data) async throws -> Data {
        do {
            return try await endpoint.post(plugin.rawValue, tool: tool, body: args)
        } catch LocalEndpoint.Failure.refused(let reason) {
            throw MergeFailure.refused(reason)
        } catch LocalEndpoint.Failure.failed(let reason) {
            throw MergeFailure.unreachable(reason)
        }
    }
}

/// Sends calls to one end and waits out what passes: a full bucket always,
/// since that call was not run, and a lost answer only for a call that may
/// be repeated.
struct MergeCaller: Sendable {
    let end: MergeEnd
    let pause: @Sendable (TimeInterval) async -> Void
    /// Seconds spent waiting for the bucket before giving up on one call.
    static let patience: TimeInterval = 90
    static let tries = 3

    func data(_ plugin: MergePlugin, _ tool: String, _ args: JSONValue, again: Bool = true) async throws -> Data {
        let body = try JSONEncoder().encode(args)
        var waited: TimeInterval = 0
        var lost = 0
        while true {
            try Task.checkCancellation()
            do {
                return try await end.call(plugin, tool, body)
            } catch MergeFailure.busy(let seconds) where waited < Self.patience {
                waited += max(seconds, 1)
                await pause(max(seconds, 1))
            } catch MergeFailure.unreachable(let reason) {
                lost += 1
                guard again, lost < Self.tries else { throw MergeFailure.unreachable(reason) }
                await pause(TimeInterval(lost))
            }
        }
    }

    func json(_ plugin: MergePlugin, _ tool: String, _ args: JSONValue, again: Bool = true) async throws -> JSONValue {
        try decode(JSONValue.self, try await data(plugin, tool, args, again: again))
    }

    func decode<T: Decodable>(_ type: T.Type, _ data: Data) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            throw MergeFailure.unreadable
        }
    }
}

/// Where standalone's files are, whichever mode the app is in.
public enum StandaloneFiles {
    /// Application Support itself, never the mode's own folder in it.
    public static func support() throws -> URL {
        try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
    }

    public static func root() throws -> URL { try support().appendingPathComponent("Standalone", isDirectory: true) }
    public static func plugins(in root: URL) -> URL { root.appendingPathComponent("Plugins", isDirectory: true) }

    /// Whether there is a standalone copy on this iPhone.
    public static var exist: Bool {
        guard let root = try? root() else { return false }
        return FileManager.default.fileExists(atPath: plugins(in: root).path)
    }
}

/// Standalone's plugins, opened from conduit mode for a merge and nothing
/// else: no timer, tile, sync or Health upload of standalone's is started.
/// Every call names the folder again, so one that something else opened in
/// between (Diagnostics tries the plugins in a folder of its own) is not
/// taken for it.
public final class StandaloneCopy: LocalPlugins, @unchecked Sendable {
    private let root: URL

    public init(root: URL) {
        self.root = root
    }

    struct Missing: Error, CustomStringConvertible {
        var description: String { "This build has no plugins in it." }
    }

    public func call(_ plugin: String, _ tool: String, context: Data, args: Data) async throws -> Data {
        #if canImport(AegisPlugins)
        let folder = StandaloneFiles.plugins(in: root)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try await LocalPluginHost.shared.open(dataRoot: folder, foodsDB: Bundle.main.url(forResource: "foods", withExtension: "db"))
        let ctx = (try? JSONSerialization.jsonObject(with: context)) as? [String: Any] ?? [:]
        return try await LocalPluginHost.shared.call(plugin, tool, context: ctx, args: args)
        #else
        throw Missing()
        #endif
    }

    public func view(_ plugin: String, _ view: String, request: Data) async throws -> Data { throw Missing() }

    /// Closes the stores, once the merge screen is left.
    public func close() async {
        #if canImport(AegisPlugins)
        await LocalPluginHost.shared.close()
        #endif
    }
}
