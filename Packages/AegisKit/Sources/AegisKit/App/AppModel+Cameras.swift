import AegisCore
import AegisScene
import CoreGraphics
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
    /// Whether the camera system answers the gateway, as last heard.
    @Published public internal(set) var console = CameraConsole()
    /// Whether the list was ever read.
    @Published public internal(set) var listed = false
    /// Whether the gateway stores what the cameras recognize and lets this
    /// connection see it.
    @Published public internal(set) var keepsEvents = false
    /// Whether a live view can be asked for in the camera's own resolution.
    @Published public internal(set) var servesHigh = false
    /// Whether the gateway plays what the cameras recorded.
    @Published public internal(set) var servesFootage = false
    /// What there is of it, as last read.
    @Published public internal(set) var footage: CameraFootage?
    var footageTask: Task<Void, Never>?
    var footageAt: Date?
    /// Cameras whose full size this device does not decode.
    var tooLarge: Set<String> = []
    /// Whether recorded video can be asked for now.
    var plays: Bool { servesFootage && footage?.trouble == nil }
    /// What they recognized, by day.
    let events = CameraEventLog()
    /// The width in pixels of each camera's standard stream, once seen.
    var standardWidths: [String: Double] = [:]
    /// The camera whose live view is open, if any.
    @Published public internal(set) var live: LiveCamera?

    /// The thumbnail it was opened from.
    var liveFrom: UUID?
    /// Where the cameras' thumbnails are.
    let probes = CameraProbes()

    var listTask: Task<Void, Never>?
    var listedAt: Date?
    /// The last picture of each camera. Kept here and not by the views, so
    /// a tile that is built again, or a camera that changes places on a
    /// wall, shows its picture at once.
    private var shots: [String: CameraShot] = [:]
    /// The gateway and token the pictures came with: another one's cameras
    /// are not shown to whoever uses the app next.
    private var source: Int?

    /// More cameras than any wall shows.
    private static let maxShots = 64

    func shot(_ id: String) -> CameraShot {
        if let shot = shots[id] { return shot }
        if shots.count >= Self.maxShots, let oldest = shots.min(by: { ($0.value.takenAt ?? .distantPast) < ($1.value.takenAt ?? .distantPast) }) {
            shots[oldest.key] = nil
        }
        let shot = CameraShot()
        shots[id] = shot
        return shot
    }

    func belongs(to source: Int) {
        guard self.source != source else { return }
        defer { self.source = source }
        guard self.source != nil else { return }
        shots = [:]
        events.forget()
        cameras = [:]
        footage = nil
        footageAt = nil
        tooLarge = []
        standardWidths = [:]
        console = CameraConsole()
        listed = false
        listedAt = nil
    }
}

/// A camera's last picture and how the last request for a newer one went.
@MainActor
final class CameraShot: ObservableObject {
    @Published private(set) var image: CGImage?
    /// Width over height of the camera's picture (what is drawn may have
    /// fewer pixels: it is decoded for the tile's size).
    @Published private(set) var shape: CGFloat?
    @Published private(set) var takenAt: Date?
    @Published private(set) var state: String?
    @Published private(set) var failure: CameraFailure?
    /// `image` without its color, for a camera that is offline. Made when
    /// first asked for, so nothing is computed again at every redraw.
    var gray: CGImage? {
        if grayed == nil, let image {
            let context = CGContext(
                data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
            context?.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            grayed = context?.makeImage()
        }
        return grayed ?? image
    }
    private var grayed: CGImage?
    private var stamp: Int64 = 0
    /// The width in pixels it was decoded for.
    private var pixels: Double = 0

    /// Whether `picture` needs no decoding: it is the one shown, at the
    /// size it is needed in or larger.
    func has(_ picture: CameraPicture, pixels: Double) -> Bool {
        image != nil && picture.stamp != 0 && picture.stamp == stamp && pixels <= self.pixels * 1.1
    }

    func show(_ decoded: DisplayImage, of picture: CameraPicture, pixels: Double) {
        guard image == nil || picture.stamp == 0 || picture.stamp >= stamp else { return }
        grayed = nil
        image = decoded.image
        shape = decoded.shape
        stamp = picture.stamp
        takenAt = picture.takenAt
        self.pixels = pixels
        note(picture.state)
    }

    /// The gateway answered with the picture that is shown already.
    func note(_ state: String) {
        if self.state != state { self.state = state }
        if failure != nil { failure = nil }
    }

    func fail(_ reason: CameraFailure) {
        if failure != reason { failure = reason }
    }

    /// Whether the last request brought nothing new.
    var late: Bool { failure != nil || (state ?? "ok") != "ok" }
}

/// A live view that is open.
public struct LiveCamera: Equatable, Identifiable, Sendable {
    public var id: String
    public var title: String
    /// The detection it was opened at, if any.
    public var event: CameraEvent?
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
        let keeps = demoMode || (available && gatewaySupports?.contains(Capability.camerasEventsV1) == true)
        if cameraHub.keepsEvents != keeps { cameraHub.keepsEvents = keeps }
        let high = available && !demoMode && gatewaySupports?.contains(Capability.camerasQualityV1) == true
        if cameraHub.servesHigh != high { cameraHub.servesHigh = high }
        let plays = available && !demoMode && gatewaySupports?.contains(Capability.camerasFootageV1) == true
        if cameraHub.servesFootage != plays { cameraHub.servesFootage = plays }
        if available {
            var source = Hasher()
            source.combine(demoMode)
            // The configured address: the route to it may change.
            source.combine(mediaAPI.map { _ in settings.endpoint.baseURL })
            source.combine(mediaAPI?.token)
            cameraHub.belongs(to: source.finalize())
            // Frames are not repeated: what came while the connection was
            // down has to be asked for.
            if keeps { cameraHub.events.reconnected() }
            refreshCameraList()
            if plays { refreshCameraFootage() }
        }
    }

    /// Reads what was recorded, at most once every `maxAge` seconds.
    func refreshCameraFootage(maxAge: TimeInterval = 60) {
        let hub = cameraHub
        guard hub.servesFootage, hub.footageTask == nil, let api = mediaAPI else { return }
        if let at = hub.footageAt, Date().timeIntervalSince(at) < maxAge { return }
        hub.footageTask = Task { [weak self] in
            let footage = try? await api.cameraFootage()
            guard let self else { return }
            let hub = self.cameraHub
            hub.footageTask = nil
            guard let footage else { return }
            hub.footageAt = Date()
            if hub.footage != footage { hub.footage = footage }
        }
    }

    /// Reads the camera list (names and whether each is online), at most
    /// once every `maxAge` seconds. A camera wall asks every few seconds: the
    /// list carries the detections its large picture follows.
    func refreshCameraList(maxAge: TimeInterval = 30) {
        let hub = cameraHub
        if demoMode {
            if hub.cameras.isEmpty || maxAge < 30 {
                hub.cameras = Dictionary(uniqueKeysWithValues: DemoCameras.list().map { ($0.id, $0) })
            }
            if !hub.listed { hub.listed = true }
            return
        }
        guard hub.available, hub.listTask == nil else { return }
        if let at = hub.listedAt, Date().timeIntervalSince(at) < maxAge { return }
        guard let api = mediaAPI else { return }
        hub.listTask = Task { [weak self] in
            let list = try? await api.cameraListing()
            guard let self else { return }
            let hub = self.cameraHub
            hub.listTask = nil
            guard let list else { return }
            hub.listedAt = Date()
            if !hub.listed { hub.listed = true }
            if hub.console != list.console { hub.console = list.console }
            let byID = Dictionary(list.cameras.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            if hub.cameras != byID { hub.cameras = byID }
        }
    }

    /// A JPEG of the camera's current picture, or why there is none.
    func cameraSnapshot(_ id: String) async -> Result<Data, CameraFailure> {
        await cameraPicture(id, width: nil, anyAge: false).map(\.data)
    }

    /// The camera's picture with its age, for a tile that shows both: the
    /// gateway then sends its last one rather than an error.
    /// - Parameter width: the width to scale it to, nil for its own size.
    func cameraPicture(_ id: String, width: Int?, anyAge: Bool = true, sharp: Bool = false) async -> Result<CameraPicture, CameraFailure> {
        if demoMode { return .success(CameraPicture(data: DemoCameras.snapshot(id), takenAt: Date())) }
        guard cameraHub.available else {
            return .failure(connection == .online ? .unsupported : .notConnected)
        }
        guard let api = mediaAPI else { return .failure(.notConnected) }
        let fetching = Perf.begin(.cameraSnapshot)
        do {
            let picture = try await api.cameraPicture(id: id, width: width, anyAge: anyAge, sharp: sharp)
            Perf.end(fetching, size: picture.data.count)
            return .success(picture)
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
        if demoMode { return .success(DemoCameras.list()) }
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
    func cameraLiveFile(camera: String, quality: CameraQuality, file: String, query: String?) async throws -> CameraLiveResponse {
        guard let api = mediaAPI else { throw CameraFailure.notConnected }
        return try await api.cameraLive(id: camera, quality: quality, file: file, query: query)
    }

    /// Opens the live view of a camera, out of the thumbnail `from`.
    public func openCamera(_ spec: CameraNodeSpec, at event: CameraEvent? = nil, from: UUID? = nil) {
        guard !showSettings else { return }
        let name = spec.label ?? cameraHub.cameras[spec.camera]?.name ?? "Camera"
        cameraHub.liveFrom = from
        cameraHub.live = LiveCamera(id: spec.camera, title: name, event: event)
    }

    public func closeCamera() {
        cameraHub.live = nil
    }
}
