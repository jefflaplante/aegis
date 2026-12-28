import AegisCore
import AegisScene
import CoreGraphics
import Foundation

/// The detections this app has read, by day, kept up to date by the
/// gateway's `camera_event` frames. Its own object, so a detection redraws
/// the timelines and not every camera on screen.
@MainActor
final class CameraEventLog: ObservableObject {
    struct Day: Equatable {
        var log: CameraDayLog
        /// It was read from the gateway since the last connection.
        var fresh = false
        var loading = false
        var failure: CameraFailure?
        /// It was read at least once.
        var known = false
    }

    /// By the start of the day.
    @Published private(set) var days: [Date: Day] = [:]
    /// How many days the gateway keeps, as last heard.
    @Published private(set) var keeps = 30
    /// Raised when what is held may have missed something.
    @Published private(set) var generation = 0

    private var stills: [Int64: CGImage] = [:]
    private var stillOrder: [Int64] = []
    /// Frames that came while a day was being read, to put on top of it.
    private var during: [Date: [CameraEventIn]] = [:]

    private static let maxDays = 6
    private static let maxStills = 60
    /// Pages of a thousand; more in a day are not shown.
    static let maxPages = 5

    func forget() {
        days = [:]
        during = [:]
        stills = [:]
        stillOrder = []
        generation += 1
    }

    func reconnected() {
        for key in days.keys { days[key]?.fresh = false }
        generation += 1
    }

    /// Reads a day unless it is here and fresh.
    func load(_ day: DateInterval, page: (String?) async throws -> CameraEventPage) async {
        let key = day.start
        if let held = days[key], held.fresh || held.loading { return }
        var held = days[key] ?? Day(log: CameraDayLog(day: day))
        held.loading = true
        held.failure = nil
        days[key] = held
        during[key] = []
        let asked = generation
        var log = CameraDayLog(day: day)
        var failure: CameraFailure?
        do {
            var next: String?
            var count = 0
            repeat {
                let page = try await page(next)
                try Task.checkCancellation()
                log.add(page)
                if keeps != page.days { keeps = page.days }
                next = page.next
                count += 1
            } while next != nil && count < Self.maxPages
            log.complete = next == nil
        } catch {
            failure = error as? CameraFailure ?? .other(error.localizedDescription)
        }
        let frames = during.removeValue(forKey: key) ?? []
        // Another gateway's, or the app forgot it meanwhile.
        guard var now = days[key] else { return }
        now.loading = false
        if Task.isCancelled {
            days[key] = now
            return
        }
        now.failure = failure
        if failure == nil {
            for frame in frames { Self.apply(frame, to: &log, now: Date()) }
            now.log = log
            now.known = true
            now.fresh = asked == generation
        }
        days[key] = now
        trim(keeping: key)
    }

    private func trim(keeping key: Date) {
        let old = days.keys.filter { $0 != key && days[$0]?.loading == false }.sorted()
        for key in old.prefix(max(0, days.count - Self.maxDays)) { days[key] = nil }
    }

    func take(_ frame: CameraEventIn, now: Date = Date()) {
        for key in days.keys {
            if days[key]?.loading == true { during[key]?.append(frame) }
            guard var day = days[key], day.known else { continue }
            Self.apply(frame, to: &day.log, now: now)
            if day != days[key] { days[key] = day }
        }
    }

    private static func apply(_ frame: CameraEventIn, to log: inout CameraDayLog, now: Date) {
        if let event = frame.detection { log.put(event) }
        if let on = frame.listening, log.day.contains(now) { log.listen(on, at: now) }
    }

    func still(_ id: Int64) -> CGImage? { stills[id] }

    func keep(_ image: CGImage, for id: Int64) {
        if stills.updateValue(image, forKey: id) == nil { stillOrder.append(id) }
        while stillOrder.count > Self.maxStills { stills[stillOrder.removeFirst()] = nil }
    }
}

extension AppModel {
    /// A `camera_event` frame.
    func handleCameraEvent(_ frame: CameraEventIn) {
        guard !demoMode else { return }
        cameraHub.events.take(frame)
        // The wall's large picture follows it without waiting for the list.
        guard let event = frame.detection, var info = cameraHub.cameras[event.camera],
              event.start >= info.lastDetection?.at ?? .distantPast else { return }
        info.lastDetection = CameraDetection(kind: event.kind, at: event.start, active: event.end == nil)
        if cameraHub.cameras[event.camera] != info { cameraHub.cameras[event.camera] = info }
    }

    func loadCameraDay(_ day: DateInterval) async {
        guard cameraHub.keepsEvents else { return }
        let events = cameraHub.events
        if demoMode {
            await events.load(day) { _ in DemoCameras.events(day) }
            return
        }
        guard let api = mediaAPI else { return }
        // A task of its own: one view that goes away does not end the
        // reading another one waits for.
        await Task { await events.load(day) { try await api.cameraEvents(in: day, before: $0) } }.value
    }

    /// Reads a day, and again after a failure, until the task ends. Frames
    /// keep it up to date from then on.
    func followCameraDay(_ day: DateInterval) async {
        refreshCameraList()
        while !Task.isCancelled {
            await loadCameraDay(day)
            try? await Task.sleep(nanoseconds: 30_000_000_000)
        }
    }

    /// The picture taken when `event` began, at 1280 pixels at most.
    func cameraStill(_ event: CameraEvent) async -> Result<CGImage, CameraFailure> {
        if let held = cameraHub.events.still(event.id) { return .success(held) }
        do {
            let data: Data
            if demoMode {
                data = DemoCameras.snapshot(event.camera, now: event.start)
            } else if let api = mediaAPI {
                data = try await api.cameraStill(event: event.id, width: 1280)
            } else {
                return .failure(.notConnected)
            }
            let image = await Task.detached(priority: .userInitiated) { ImagePrep.decode(data, maxSide: 1280) }.value
            guard let image else { return .failure(.other("The picture could not be read.")) }
            cameraHub.events.keep(image, for: event.id)
            return .success(image)
        } catch {
            return .failure(error as? CameraFailure ?? .other(error.localizedDescription))
        }
    }
}
