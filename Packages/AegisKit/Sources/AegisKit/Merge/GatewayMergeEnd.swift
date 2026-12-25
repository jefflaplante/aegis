import AegisCore
import AegisFitness
import Foundation
import os

/// Conduit's copy of the data, through its device call endpoint
/// (`POST /api/plugins/<name>/call/<tool>`): the owner's token, the
/// embedded tailnet when it is on and the pinned certificate either way,
/// as for a health upload. It sends nothing twice by itself: whether a
/// call may be repeated is for the merge to say.
actor GatewayMergeEnd: MergeEnd {
    static let log = Logger(subsystem: "dev.aegis.client", category: "merge")
    /// The gateway closes a request after 60 seconds.
    static let timeout: TimeInterval = 65

    /// The last connection failed: a tailnet node that was suspended
    /// still looks up, so the next call gets a fresh one.
    private var fresh = false

    /// The address and token, read for every call: those the app has.
    private let connection: @Sendable () -> (settings: AppSettings, token: String?)

    init(connection: @escaping @Sendable () -> (settings: AppSettings, token: String?) = { (SettingsStore.shared.load(), Keychain.read(.gatewayToken)) }) {
        self.connection = connection
    }

    static func path(_ plugin: MergePlugin, _ tool: String) -> String { "api/plugins/\(plugin.rawValue)/call/\(tool)" }

    func call(_ plugin: MergePlugin, _ tool: String, _ args: Data) async throws -> Data {
        let (settings, stored) = connection()
        guard let url = settings.endpoint.apiURL(Self.path(plugin, tool)),
              let token = stored, !token.isEmpty,
              !settings.endpoint.isCleartextOffDevice else { throw MergeFailure.notConfigured }
        let tailnet = settings.endpoint.useTailnet && TailnetManager.isSupported
        let result: (Data, URLResponse)
        let began = Date()
        do {
            let session = try await HealthSessions.shared.session(for: settings, fresh: fresh && tailnet)
            fresh = false
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.timeoutInterval = Self.timeout
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            result = try await session.upload(for: request, from: args)
        } catch let error as HealthUploadError {
            fresh = true
            throw MergeFailure.unreachable(error.message)
        } catch {
            if Task.isCancelled { throw CancellationError() }
            fresh = true
            throw MergeFailure.unreachable(error.localizedDescription)
        }
        guard let http = result.1 as? HTTPURLResponse else { throw MergeFailure.unreachable("no answer") }
        // Sizes and seconds only: never what was sent.
        Self.log.info("\(plugin.rawValue, privacy: .public) \(tool, privacy: .public) status \(http.statusCode) sent \(args.count) got \(result.0.count) in \(Date().timeIntervalSince(began), format: .fixed(precision: 2))s")
        return try Self.answer(
            status: http.statusCode, data: result.0, retryAfter: http.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init))
    }

    /// What a status and its body mean to a merge.
    static func answer(status: Int, data: Data, retryAfter: TimeInterval? = nil) throws -> Data {
        struct Failure: Decodable { var error: String }
        let reason = (try? JSONDecoder().decode(Failure.self, from: data))?.error
        switch status {
        case 200..<300: return data
        case 400, 422: throw MergeFailure.refused(reason ?? "Conduit refused it (status \(status)).")
        case 401: throw MergeFailure.notAllowed(reason ?? "the access token was not accepted")
        case 403: throw MergeFailure.notAllowed(reason ?? "this needs the owner's access token")
        // Without words: a gateway that does not know the address.
        case 404, 405: throw MergeFailure.missing(reason)
        case 413: throw MergeFailure.tooLarge
        // Its message names the seconds. Not sent again: it would take as
        // long once more.
        case 504: throw MergeFailure.timedOut(reason?.split(separator: " ").lazy.compactMap { Int($0) }.first)
        case 429: throw MergeFailure.busy(min(max(retryAfter ?? 1, 1), 30))
        default: throw MergeFailure.unreachable(reason ?? "status \(status)")
        }
    }
}
