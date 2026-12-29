import AegisCore
import AegisTraining
import Foundation
import Network
import os

/// Carries the Training pane's sync to the reps plugin on the gateway,
/// over the same path as a health upload: the ingest endpoint, the owner's
/// token, the embedded tailnet when it is on and the pinned certificate
/// either way.
struct GatewayTrainingTransport: SyncTransport {
    /// Whose sessions it carries.
    let person: RecordsPerson
    static let path = "api/plugins/reps/ingest"
    static let log = Logger(subsystem: "dev.aegis.client", category: "training")

    func post(_ body: Data) async throws -> Data {
        do {
            return try await GatewayIngest.post(body, for: .training, of: person, path: Self.path, log: Self.log, tooLargeApart: true).data
        } catch is GatewayIngest.TooLarge {
            throw SyncTransportError.tooLarge
        } catch let error as HealthUploadError {
            switch error {
            case .notConfigured: throw SyncTransportError.notConfigured
            case .refused(let reason): throw SyncTransportError.refused(reason)
            case .notAllowed: throw SyncTransportError.notAllowed
            case .noPlugin: throw SyncTransportError.noPlugin
            case .busy(let retryAfter): throw SyncTransportError.busy(retryAfter: retryAfter)
            case .unreachable(let reason): throw SyncTransportError.unreachable(reason)
            }
        }
    }
}

/// Says when the network comes back, so what is waiting can go.
final class ReachabilityWatch: @unchecked Sendable {
    private let monitor = NWPathMonitor()
    private var wasDown = false

    func start(onReturn: @escaping @Sendable () -> Void) {
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            if path.status == .satisfied {
                if self.wasDown { onReturn() }
                self.wasDown = false
            } else {
                self.wasDown = true
            }
        }
        monitor.start(queue: DispatchQueue(label: "dev.aegis.training.reachability"))
    }

    deinit { monitor.cancel() }
}
