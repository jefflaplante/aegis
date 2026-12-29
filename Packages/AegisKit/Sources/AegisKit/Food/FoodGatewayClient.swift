import AegisCore
import AegisFood
import AegisScene
import Foundation
import os

/// The food log's way to fuel (the Conduit plugin), through the same path
/// as a health upload: the embedded tailnet node when it is on, and the
/// pinned certificate either way (`HealthSessions`).
///
/// No gateway, no token or no answer is `offline`: the food log keeps what
/// it has and sends it later. Only an answer that says no is `refused`.
struct FoodGatewayClient: FoodGateway {
    /// Whose log it carries.
    let person: RecordsPerson
    static let syncPath = "api/plugins/fuel/ingest"
    static let queryPath = "api/plugins/fuel/query"
    static let syncTimeout: TimeInterval = 15
    /// A search or a barcode is waited for by someone looking at the sheet.
    static let queryTimeout: TimeInterval = 10
    static let log = Logger(subsystem: "dev.aegis.client", category: "food")

    func sync(_ body: Data) async throws -> Data {
        try await send(body, path: Self.syncPath, timeout: Self.syncTimeout)
    }

    func query(_ body: Data) async throws -> Data {
        try await send(body, path: Self.queryPath, timeout: Self.queryTimeout)
    }

    private func send(_ body: Data, path: String, timeout: TimeInterval) async throws -> Data {
        let settings = SettingsStore.shared.load()
        guard let url = settings.endpoint.apiURL(path),
              let token = Keychain.read(.gatewayToken), !token.isEmpty,
              !settings.endpoint.isCleartextOffDevice,
              PersonalUploads.state(.food, of: person, settings: settings, token: token) == .allowed else { throw FoodSyncError.offline }

        var result: (Data, URLResponse)
        do {
            let session = try await HealthSessions.shared.session(for: settings, fresh: false)
            result = try await Self.post(body, to: url, token: token, person: person, timeout: timeout, session: session)
        } catch {
            // A suspended tailnet node refuses every connection (see
            // GatewayHealthUploader): one fresh node, then one more try.
            guard settings.endpoint.useTailnet, TailnetManager.isSupported else { throw FoodSyncError.offline }
            do {
                let session = try await HealthSessions.shared.session(for: settings, fresh: true)
                result = try await Self.post(body, to: url, token: token, person: person, timeout: timeout, session: session)
            } catch {
                throw FoodSyncError.offline
            }
        }
        guard let http = result.1 as? HTTPURLResponse else { throw FoodSyncError.offline }
        // Sizes only: never what was sent.
        Self.log.info("\(path, privacy: .public) status \(http.statusCode) bytes \(body.count)")
        return try Self.answer(status: http.statusCode, data: result.0)
    }

    /// What a status and its body mean to the food log. A 4xx or 5xx that
    /// says why (`{"error": "...", "code": "..."}`) is refused in those
    /// words; a 5xx that says nothing is a gateway that is not there.
    static func answer(status: Int, data: Data) throws -> Data {
        if (200..<300).contains(status) { return data }
        struct Failure: Decodable {
            var error: String
            var code: String?
        }
        if let failure = try? JSONDecoder().decode(Failure.self, from: data), !failure.error.isEmpty {
            throw FoodSyncError.refused(String(failure.error.prefix(160)))
        }
        if status >= 500 { throw FoodSyncError.offline }
        throw FoodSyncError.refused("The gateway answered with status \(status).")
    }

    private static func post(
        _ body: Data, to url: URL, token: String, person: RecordsPerson, timeout: TimeInterval, session: URLSession
    ) async throws -> (Data, URLResponse) {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(person.principal, forHTTPHeaderField: PersonalUploads.header)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return try await session.upload(for: request, from: body)
    }
}
