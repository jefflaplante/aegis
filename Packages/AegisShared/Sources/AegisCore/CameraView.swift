import Foundation

// The camera view: how large the picture is drawn, which stream that needs,
// and how the screen is divided. Decided here, away from the views.

extension Capability {
    /// The gateway serves a live view in the quality its path names.
    public static let camerasQualityV1 = "cameras.quality.v1"
}

/// What the gateway is asked for.
public enum CameraQuality: String, Equatable, Sendable {
    /// Whatever the gateway starts with (medium unless its owner chose
    /// another).
    case standard
    /// The camera's own resolution.
    case high

    /// The part of the live route's path that names it.
    public var path: String? { self == .high ? "high" : nil }
}

/// How large the picture is drawn in the room there is. A scale of 1 fits
/// it whole into the room.
public struct CameraZoom: Equatable, Sendable {
    public enum Mode: Equatable, Sendable {
        case fit
        /// One pixel of the video on one pixel of the screen.
        case native
        case free(Double)
    }

    /// The video in pixels.
    public var video: CGSize
    /// The room in points.
    public var room: CGSize
    /// Pixels to a point of the screen.
    public var density: Double

    public init(video: CGSize, room: CGSize, density: Double) {
        self.video = video.width > 0 && video.height > 0 ? video : CGSize(width: 16, height: 9)
        self.room = CGSize(width: max(room.width, 1), height: max(room.height, 1))
        self.density = max(density, 1)
    }

    /// The whole picture as large as the room allows, in points.
    public var fitted: CGSize {
        let scale = min(room.width / video.width, room.height / video.height)
        return CGSize(width: video.width * scale, height: video.height * scale)
    }

    /// The scale of 100%. Below 1 when the video has fewer pixels than the
    /// room.
    public var native: Double { Double(video.width) / density / Double(fitted.width) }

    /// From the smaller of whole and 100% up to twice 100%, and at least
    /// four times whole.
    public var range: ClosedRange<Double> { min(1, native)...max(4, native * 2) }

    public func scale(_ mode: Mode) -> Double {
        switch mode {
        case .fit: return 1
        case .native: return native
        case .free(let scale): return min(max(scale, range.lowerBound), range.upperBound)
        }
    }

    public func size(_ scale: Double) -> CGSize {
        CGSize(width: fitted.width * scale, height: fitted.height * scale)
    }

    /// How far off center the picture may be so that no more of the room is
    /// empty than has to be.
    public func clamped(_ offset: CGSize, scale: Double) -> CGSize {
        let size = size(scale)
        let x = max(0, (size.width - room.width) / 2), y = max(0, (size.height - room.height) / 2)
        return CGSize(width: min(max(offset.width, -x), x), height: min(max(offset.height, -y), y))
    }

    /// The scale and offset after a zoom by `factor` that keeps what is at
    /// `anchor` (points from the middle of the room) in its place.
    public func zoomed(by factor: Double, at anchor: CGPoint, scale: Double, offset: CGSize) -> (scale: Double, offset: CGSize) {
        let next = self.scale(.free(scale * factor)), ratio = next / scale
        let moved = CGSize(
            width: anchor.x - (anchor.x - offset.width) * ratio,
            height: anchor.y - (anchor.y - offset.height) * ratio)
        return (next, clamped(moved, scale: next))
    }

    /// What the standard stream has until it is known: "medium" of most
    /// cameras.
    public static let usualStandard: Double = 1280

    /// Whether the picture is drawn with more pixels than `standard` (the
    /// standard stream's width) has.
    public func needsHigh(_ scale: Double, standard: Double) -> Bool {
        standard > 0 && Double(fitted.width) * scale * density > standard * 1.05
    }

    /// The percentage of the video's own size.
    public func percent(_ scale: Double) -> Int { Int((scale / native * 100).rounded()) }
}

/// How the camera view divides the window.
public enum CameraViewLayout: Equatable, Sendable {
    /// The picture over the whole window, the detections beside it.
    case wide
    /// The picture on top, the detections under it.
    case stacked
    /// A phone on its side: the picture and one bar.
    case bare

    public init(_ size: CGSize) {
        if size.height < 480, size.width > size.height {
            self = .bare
        } else if size.height > size.width {
            self = .stacked
        } else {
            self = .wide
        }
    }
}

/// What the large picture shows.
public enum CameraStage: Equatable, Sendable {
    case live
    /// The still of a detection, where there is no recorded video.
    case detection(CameraEvent)
    /// Recorded video, from a detection or from any moment.
    case recording(CameraEvent?)

    public var event: CameraEvent? {
        switch self {
        case .live: return nil
        case .detection(let event): return event
        case .recording(let event): return event
        }
    }

    public var isRecording: Bool {
        if case .recording = self { return true }
        return false
    }

    /// The detection to go to from `date` in recorded video: the next one
    /// that begins later, or the last one that began before. Going back, one
    /// that began only just now is the one that is being watched.
    public static func next(from date: Date, in events: [CameraEvent], later: Bool) -> CameraEvent? {
        later ? events.last { $0.start > date.addingTimeInterval(4) } : events.first { $0.start < date.addingTimeInterval(-4) }
    }

    /// The detection before this one in time, or the one after it; after
    /// the latest comes live, and before live the latest. Nil where there
    /// is none.
    public func next(in events: [CameraEvent], later: Bool) -> CameraStage? {
        guard let event else { return later ? nil : events.first.map(CameraStage.detection) }
        if let next = CameraDayLog.neighbor(of: event.id, in: events, later: later) { return .detection(next) }
        if events.contains(where: { $0.id == event.id }) { return later ? .live : nil }
        // It is not among them (another day, or its kind is hidden): the
        // nearest one in time.
        if later { return events.last { $0.start > event.start }.map(CameraStage.detection) ?? .live }
        return events.first { $0.start < event.start }.map(CameraStage.detection)
    }
}
