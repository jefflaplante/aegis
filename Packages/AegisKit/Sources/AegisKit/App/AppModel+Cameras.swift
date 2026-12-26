import AegisCore
import AegisScene
import Foundation

/// What camera tiles watch: whether the gateway has cameras and what they
/// are called. Its own object, so a reply streaming in does not redraw
/// every camera on screen.
@MainActor
public final class CameraHub: ObservableObject {
    /// Whether this connection can ask for cameras at all.
    @Published public internal(set) var available = false
    /// The gateway's cameras by id, as last listed.
    @Published public internal(set) var cameras: [String: CameraInfo] = [:]
    /// The camera whose live view is open, if any.
    @Published public internal(set) var live: LiveCamera?

    var listTask: Task<Void, Never>?
    var listedAt: Date?
}

/// A live view that is open.
public struct LiveCamera: Equatable, Identifiable, Sendable {
    public var id: String
    public var title: String
}

extension AppModel {
    /// `gateway_info` arrived or the connection changed: whether cameras
    /// can be asked for now. The gateway lists cameras.v1 for the owner,
    /// and for a household member the owner let see the cameras; it sends
    /// `gateway_info` again when that changes.
    func updateCameraSupport() {
        let available = demoMode || (
            connection == .online && CameraSupport.available(supports: gatewaySupports))
        if cameraHub.available != available { cameraHub.available = available }
        if available { refreshCameraList() }
    }

    /// Reads the camera list (names and whether each is online), at most
    /// once every thirty seconds.
    func refreshCameraList(force: Bool = false) {
        let hub = cameraHub
        if demoMode {
            if hub.cameras.isEmpty { hub.cameras = Dictionary(uniqueKeysWithValues: DemoCameras.list.map { ($0.id, $0) }) }
            return
        }
        guard hub.available, hub.listTask == nil else { return }
        if !force, let at = hub.listedAt, Date().timeIntervalSince(at) < 30 { return }
        guard let api = mediaAPI else { return }
        hub.listTask = Task { [weak self] in
            let list = try? await api.cameras()
            guard let self else { return }
            let hub = self.cameraHub
            hub.listTask = nil
            guard let list else { return }
            hub.listedAt = Date()
            let byID = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            if hub.cameras != byID { hub.cameras = byID }
        }
    }

    /// A JPEG of the camera's current picture, or why there is none.
    func cameraSnapshot(_ id: String) async -> Result<Data, CameraFailure> {
        if demoMode { return .success(DemoCameras.snapshot(id)) }
        guard cameraHub.available else {
            return .failure(connection == .online ? .unsupported : .notConnected)
        }
        guard let api = mediaAPI else { return .failure(.notConnected) }
        let fetching = Perf.begin(.cameraSnapshot)
        do {
            let data = try await api.cameraSnapshot(id: id)
            Perf.end(fetching, size: data.count)
            return .success(data)
        } catch {
            // The tile left the screen while its picture was on the way
            // (the home screen was built again, another page came into
            // view): nothing failed, and nobody reads the result. The
            // task's own state is asked, not the error's kind: a fetch cut
            // short says so in several ways (a URL error, the gateway
            // client's own).
            if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled {
                Perf.end(fetching, measured: false)
                return .failure(.other("Cancelled."))
            }
            Perf.count(.cameraSnapshotFailures)
            Perf.end(fetching, measured: false)
            guard let failure = error as? CameraFailure else {
                return .failure(.other(error.localizedDescription))
            }
            // The list says which cameras are offline; ask again soon.
            if failure == .offline || failure == .unknownCamera { refreshCameraList() }
            return .failure(failure)
        }
    }

    /// The gateway's cameras, asked now (the watch's list).
    func cameraList() async -> Result<[CameraInfo], CameraFailure> {
        if demoMode { return .success(DemoCameras.list) }
        guard cameraHub.available else {
            return .failure(connection == .online ? .unsupported : .notConnected)
        }
        guard let api = mediaAPI else { return .failure(.notConnected) }
        do {
            return .success(try await api.cameras())
        } catch let failure as CameraFailure {
            return .failure(failure)
        } catch {
            return .failure(.other(error.localizedDescription))
        }
    }

    /// One file of a camera's live stream, for the player's proxy.
    func cameraLiveFile(camera: String, file: String, query: String?) async throws -> CameraLiveResponse {
        guard let api = mediaAPI else { throw CameraFailure.notConnected }
        return try await api.cameraLive(id: camera, file: file, query: query)
    }

    /// Opens the live view of a camera.
    public func openCamera(_ spec: CameraNodeSpec) {
        guard !showSettings else { return }
        let name = spec.label ?? cameraHub.cameras[spec.camera]?.name ?? "Camera"
        cameraHub.live = LiveCamera(id: spec.camera, title: name)
    }

    public func closeCamera() {
        cameraHub.live = nil
    }
}
