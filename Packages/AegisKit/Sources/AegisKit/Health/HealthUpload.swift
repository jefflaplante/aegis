import AegisCore
import AegisScene
import Foundation
import os

/// Posts health batches to the gateway's ingest endpoint for the vitals
/// plugin, through the same path as the rest of the app: the embedded
/// tailnet node when it is on, and the pinned certificate either way.
///
/// It makes its own session, because a background wake starts the app
/// without a window and so without the conversation's connection.
struct GatewayHealthUploader: HealthUploader {
    /// Whose readings it carries.
    let person: RecordsPerson
    static let path = "api/plugins/vitals/ingest"
    static let log = Logger(subsystem: "dev.aegis.client", category: "health")

    func upload(_ body: Data) async throws -> HealthReceipt {
        let answer = try await GatewayIngest.post(body, for: .health, of: person, path: Self.path, log: Self.log)
        guard let ack = try? JSONDecoder().decode(HealthAck.self, from: answer.data) else {
            throw HealthUploadError.unreachable("the answer could not be read")
        }
        return HealthReceipt(ack: ack, connectSeconds: answer.connectSeconds, uploadSeconds: answer.uploadSeconds)
    }
}

/// One post to a plugin's ingest endpoint (`POST /api/plugins/<name>/ingest`)
/// with this device's token, for whichever part of the app has something to
/// hand a plugin: health figures, training records. The failures are the
/// endpoint's own, told apart by whether sending the same body again could
/// help.
enum GatewayIngest {
    struct Answer {
        var data: Data
        var connectSeconds: Double
        var uploadSeconds: Double
    }

    /// `person` is whose records these are. They go only while the address
    /// and token in use, read here once, are that person's.
    static func post(
        _ body: Data, for plugin: DataPlugin, of person: RecordsPerson, path: String, log: Logger, tooLargeApart: Bool = false
    ) async throws -> Answer {
        let settings = SettingsStore.shared.load()
        guard let url = settings.endpoint.apiURL(path),
              let token = Keychain.read(.gatewayToken), !token.isEmpty,
              !settings.endpoint.isCleartextOffDevice else { throw HealthUploadError.notConfigured }
        switch PersonalUploads.state(plugin, of: person, settings: settings, token: token) {
        case .allowed: break
        case .notOffered: throw HealthUploadError.notConfigured
        case .unknown: throw HealthUploadError.unreachable(PersonalUploads.waiting)
        }

        let began = Date()
        var session = try await HealthSessions.shared.session(for: settings, fresh: false)
        var connect = Date().timeIntervalSince(began)
        var sent = Date()
        var result: (Data, URLResponse)
        do {
            result = try await Self.post(body, to: url, token: token, person: person, session: session)
        } catch {
            // A node that was suspended still looks up, but its loopback
            // proxy refuses every connection (see AppModel+Revive). One
            // fresh node, then one more try.
            guard settings.endpoint.useTailnet, TailnetManager.isSupported else {
                throw HealthUploadError.unreachable(error.localizedDescription)
            }
            let again = Date()
            session = try await HealthSessions.shared.session(for: settings, fresh: true)
            connect += Date().timeIntervalSince(again)
            sent = Date()
            do {
                result = try await Self.post(body, to: url, token: token, person: person, session: session)
            } catch {
                throw HealthUploadError.unreachable(error.localizedDescription)
            }
        }
        let upload = Date().timeIntervalSince(sent)
        guard let http = result.1 as? HTTPURLResponse else { throw HealthUploadError.unreachable("no answer") }
        // Seconds and sizes only: never what was sent.
        log.info("upload status \(http.statusCode) bytes \(body.count) node \(connect, format: .fixed(precision: 2))s post \(upload, format: .fixed(precision: 2))s")
        switch http.statusCode {
        case 200:
            return Answer(data: result.0, connectSeconds: connect, uploadSeconds: upload)
        case 413 where tooLargeApart:
            throw TooLarge()
        case 400, 413, 422:
            throw HealthUploadError.refused(Self.reason(result.0) ?? "status \(http.statusCode)")
        case 401, 403:
            throw HealthUploadError.notAllowed
        case 404:
            throw HealthUploadError.noPlugin
        case 429:
            let wait = http.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init) ?? 2
            throw HealthUploadError.busy(retryAfter: min(max(wait, 1), 30))
        default:
            throw HealthUploadError.unreachable(Self.reason(result.0) ?? "status \(http.statusCode)")
        }
    }

    /// The body is over what the gateway takes in one post (413), for a
    /// caller that can send less at a time.
    struct TooLarge: Error {}

    private static func post(_ body: Data, to url: URL, token: String, person: RecordsPerson, session: URLSession) async throws -> (Data, URLResponse) {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(person.principal, forHTTPHeaderField: PersonalUploads.header)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return try await session.upload(for: request, from: body)
    }

    /// The gateway's `{"error": "..."}`, shortened. It names a field and
    /// a rule, not a reading.
    private static func reason(_ data: Data) -> String? {
        struct Failure: Decodable { var error: String }
        guard let failure = try? JSONDecoder().decode(Failure.self, from: data) else { return nil }
        return String(failure.error.prefix(160))
    }
}

/// The session uploads go through, kept while the settings it was made
/// for stay the same.
actor HealthSessions {
    static let shared = HealthSessions()

    private var made: (endpoint: Endpoint, tailnet: TailnetSettings, session: URLSession)?

    func session(for settings: AppSettings, fresh: Bool) async throws -> URLSession {
        if !fresh, let made, made.endpoint == settings.endpoint, made.tailnet == settings.tailnet {
            return made.session
        }
        made?.session.invalidateAndCancel()
        made = nil
        var configuration = URLSessionConfiguration.ephemeral
        if settings.endpoint.useTailnet {
            do {
                if fresh { await TailnetManager.shared.restart() }
                configuration = try await TailnetManager.shared.start(
                    hostName: settings.tailnet.hostName,
                    controlURL: settings.tailnet.controlURL,
                    authKey: Keychain.read(.tailnetAuthKey))
            } catch {
                throw HealthUploadError.unreachable(error.localizedDescription)
            }
        }
        let trust = CertificateTrust(pin: CertificateFingerprint.normalize(settings.endpoint.pinnedFingerprint))
        let session = URLSession(configuration: configuration, delegate: trust, delegateQueue: nil)
        made = (settings.endpoint, settings.tailnet, session)
        return session
    }
}
