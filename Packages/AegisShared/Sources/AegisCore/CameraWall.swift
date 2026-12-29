import CoreGraphics
import Foundation

// The `camera_wall` scene node: several cameras in one mosaic with a large
// lead picture (Conduit's docs/rich-client.md, "Camera wall"). What it
// shows, which camera leads and where each picture goes are decided here,
// away from the views.

/// `{"type": "camera_wall", "cameras": [{"camera": "<id>", "label": "Front
/// door"}], "lead": "<id>", "refresh_seconds": 10}`. Without `cameras` it is
/// every camera of the gateway.
public struct CameraWallSpec: Equatable, Sendable {
    public static let nodeType = "camera_wall"

    public struct Entry: Equatable, Sendable {
        public var camera: String
        public var label: String?

        public init(camera: String, label: String? = nil) {
            self.camera = camera
            self.label = label
        }
    }

    /// Empty: every camera.
    public var cameras: [Entry]
    public var lead: String?
    public var refresh: Double

    public init(cameras: [Entry] = [], lead: String? = nil, refresh: Double = CameraNodeSpec.defaultRefresh) {
        self.cameras = cameras
        self.lead = lead
        self.refresh = refresh
    }

    public init?(_ node: SceneNode) {
        guard node.type == Self.nodeType else { return nil }
        cameras = Self.entries(node)
        lead = node.string("lead").flatMap { CameraID.isValid($0) ? $0 : nil }
        refresh = CameraNodeSpec.bounded(node.number("refresh_seconds"))
    }

    /// A node's `cameras`: each id once, unusable ones left out.
    static func entries(_ node: SceneNode) -> [Entry] {
        var seen = Set<String>()
        return node.objects("cameras").compactMap { item in
            guard let id = item["camera"]?.stringValue, CameraID.isValid(id), seen.insert(id).inserted else { return nil }
            let label = item["label"]?.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return Entry(camera: id, label: label.isEmpty ? nil : label)
        }
    }

    /// The wall a tile consists of, if it is nothing else: such a tile
    /// draws it from edge to edge.
    public static func filling(_ root: SceneNode) -> CameraWallSpec? {
        var node = root
        while node.type == "stack" || node.type == "grid", node.children.count == 1 { node = node.children[0] }
        return CameraWallSpec(node)
    }

    /// The cameras to show, by the gateway's list.
    public func shown(_ known: [String: CameraInfo]) -> [Entry] {
        guard cameras.isEmpty else { return cameras }
        return known.values
            .sorted { ($0.name.lowercased(), $0.id) < ($1.name.lowercased(), $1.id) }
            .map { Entry(camera: $0.id) }
    }
}

/// The wall's places, the large one first, and which camera is in each. A
/// new lead trades places with the old one, so nothing else moves.
public struct CameraWallOrder: Equatable, Sendable {
    /// The least time a lead stays before a newer detection takes over.
    public static let hold: TimeInterval = 30

    public private(set) var ids: [String] = []
    private var since = Date.distantPast
    private var wasPinned = false

    public init() {}

    /// Brings the order up to date.
    /// - Parameters:
    ///   - cameras: the cameras of the wall, in their own order.
    ///   - pinned: the camera that stays large, nil to follow detections.
    public mutating func update(cameras: [String], known: [String: CameraInfo], pinned: String?, now: Date) {
        let old = ids.first
        // Cameras that came or went; the others keep their places.
        if Set(ids) != Set(cameras) || ids.count != cameras.count {
            let kept = ids.filter(cameras.contains)
            ids = kept.isEmpty ? cameras : kept + cameras.filter { !kept.contains($0) }
        }
        guard let first = ids.first else { return }
        let pin = pinned.flatMap { ids.contains($0) ? $0 : nil }
        let wanted = pin ?? Self.latest(ids: cameras, known: known) ?? (old == first ? first : cameras.first ?? first)
        defer { wasPinned = pin != nil }
        let free = old == nil || old != first || pin != nil || wasPinned
        if wanted != first, free || now.timeIntervalSince(since) >= Self.hold, let place = ids.firstIndex(of: wanted) {
            ids.swapAt(0, place)
        }
        if ids.first != old { since = now }
    }

    /// The online camera with the latest detection.
    static func latest(ids: [String], known: [String: CameraInfo]) -> String? {
        var best: (id: String, at: Date)?
        for id in ids {
            guard let info = known[id], info.online, let seen = info.lastDetection else { continue }
            if best == nil || seen.at > best!.at { best = (id, seen.at) }
        }
        return best?.id
    }
}

/// Where a wall's pictures go. Every picture is 16 by 9 or close to it, and
/// no place in the mosaic stays empty.
public enum CameraWallLayout {
    public static let gap: Double = 3
    /// From this width the lead has pictures beside it, not only below.
    public static let wideFrom: Double = 460
    static let shape = 9.0 / 16.0

    /// The frame of each place, the lead's first, and the height of all.
    public static func frames(count: Int, width: Double) -> (frames: [CGRect], height: Double) {
        guard count > 0, width > 0 else { return ([], 0) }
        var out: [CGRect] = []
        var y = 0.0
        func row(_ n: Int) {
            let w = (width - gap * Double(n - 1)) / Double(n), h = (w * shape).rounded()
            for i in 0..<n { out.append(CGRect(x: Double(i) * (w + gap), y: y, width: w, height: h)) }
            y += h + gap
        }
        /// The lead with `beside` pictures stacked at its right.
        func block(_ beside: Int) {
            let columns = Double(beside + 1)
            let w = (width - gap * Double(beside)) / columns, h = (w * shape).rounded()
            let height = h * Double(beside) + gap * Double(beside - 1)
            out.append(CGRect(x: 0, y: y, width: width - w - gap, height: height))
            for i in 0..<beside {
                let top: Double = y + Double(i) * (h + gap)
                out.append(CGRect(x: width - w, y: top, width: w, height: h))
            }
            y += height + gap
        }
        if width >= wideFrom {
            switch count {
            case 1: row(1)
            case 2: row(2)
            case 4: block(3)
            default:
                block(2)
                rest(count - 3, twosFirst: false).forEach(row)
            }
        } else {
            row(1)
            rest(count - 1, twosFirst: true).forEach(row)
        }
        return (out, y - gap)
    }

    /// Rows of three, and of two where three do not come out even.
    static func rest(_ count: Int, twosFirst: Bool) -> [Int] {
        guard count > 0 else { return [] }
        guard count > 1 else { return [1] }
        let twos = count % 3 == 0 ? 0 : count % 3 == 2 ? 1 : 2
        let threes = (count - twos * 2) / 3
        let two = Array(repeating: 2, count: twos), three = Array(repeating: 3, count: threes)
        return twosFirst ? two + three : three + two
    }
}

/// How a camera's picture is shown. A picture is never covered: what is
/// wrong is said in a small tag beside it.
public enum CameraStanding: Equatable, Sendable {
    /// No picture yet, and nothing has gone wrong.
    case loading
    /// No picture, and why.
    case missing(CameraFailure)
    case showing
    /// A picture that has not been replaced for a while.
    case notUpdating
    /// The camera system calls the camera disconnected.
    case offline(since: Date?)

    /// From this age a picture is called old.
    public static let oldAfter: TimeInterval = 120

    /// - Parameters:
    ///   - takenAt: the picture's time; nil without one.
    ///   - state: what the gateway said with it ("ok", "offline", a cause).
    ///   - info: the camera in the gateway's list, read at `listedAt`.
    ///   - failure: why the last request brought no picture.
    ///   - interval: the seconds between two pictures.
    public static func of(
        takenAt: Date?, state: String?, info: CameraInfo?, listedAt: Date?, failure: CameraFailure?,
        interval: Double, now: Date
    ) -> CameraStanding {
        // A picture newer than the list says more about the camera.
        let backSince = state == "ok" && failure == nil && takenAt.map { taken in listedAt.map { taken > $0 } ?? true } == true
        // A gateway older than picture states answers "offline" for any
        // server error; the list knows better.
        let listed = info.map { !$0.online }
        if !backSince, state == "offline" || (listed ?? (failure == .offline)) {
            return takenAt == nil ? .missing(.offline) : .offline(since: info?.offlineSince)
        }
        guard let takenAt else {
            guard let failure else { return .loading }
            return failure == .offline ? .missing(.upstream) : .missing(failure)
        }
        // A tile that refreshes every few minutes is not late in between.
        return now.timeIntervalSince(takenAt) > max(oldAfter, interval + 60) ? .notUpdating : .showing
    }

    public var tag: String? {
        switch self {
        case .offline: return "Offline"
        case .notUpdating: return "Not updating"
        default: return nil
        }
    }
}

/// A picture's age, as short as it can be said.
public enum CameraAge {
    /// "4 s", "3 min", "2 h", "5 d".
    public static func text(_ age: TimeInterval) -> String {
        let (count, unit) = parts(age)
        return "\(count) \(unit)"
    }

    /// "4 seconds", as VoiceOver should say it.
    public static func spoken(_ age: TimeInterval) -> String {
        let (count, unit) = parts(age)
        let word = ["s": "second", "min": "minute", "h": "hour", "d": "day"][unit] ?? unit
        return "\(count) \(word)\(count == 1 ? "" : "s")"
    }

    private static func parts(_ age: TimeInterval) -> (Int, String) {
        // A clock set back makes no picture come from the future.
        let age = max(0, age.isFinite ? age : 0)
        if age < 60 { return (Int(age), "s") }
        if age < 3600 { return (Int(age / 60), "min") }
        if age < 86_400 { return (Int(age / 3600), "h") }
        return (Int(age / 86_400), "d")
    }
}
