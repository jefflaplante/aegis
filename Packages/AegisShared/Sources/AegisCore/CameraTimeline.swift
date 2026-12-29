import Foundation

// What the cameras recognized over a day: the gateway's stored detections
// (Conduit's docs/rich-client.md, "Detections") and the `camera_timeline`
// scene node that shows them, a lane per camera. What is known, what is not
// and where each mark goes are decided here, away from the views.

extension Capability {
    /// This client draws `camera_timeline` nodes and takes `camera_event`
    /// frames.
    public static let camerasEventsV1 = "cameras.events.v1"
}

/// `{"type": "camera_timeline", "cameras": [{"camera": "<id>", "label":
/// "Front door"}], "kinds": ["person"]}`. Without `cameras` it is every
/// camera, without `kinds` every kind.
public struct CameraTimelineSpec: Equatable, Sendable {
    public static let nodeType = "camera_timeline"

    /// Which cameras, as on a wall.
    public var wall: CameraWallSpec
    /// The kinds shown at first.
    public var kinds: Set<CameraDetection.Kind>

    public init(cameras: [CameraWallSpec.Entry] = [], kinds: Set<CameraDetection.Kind> = Set(CameraDetection.Kind.allCases)) {
        wall = CameraWallSpec(cameras: cameras)
        self.kinds = kinds
    }

    public init?(_ node: SceneNode) {
        guard node.type == Self.nodeType else { return nil }
        wall = CameraWallSpec(cameras: CameraWallSpec.entries(node))
        let named = Set(node.strings("kinds").compactMap(CameraDetection.Kind.init(rawValue:)))
        kinds = named.isEmpty ? Set(CameraDetection.Kind.allCases) : named
    }

    /// The timeline a tile consists of, if it is nothing else.
    public static func filling(_ root: SceneNode) -> CameraTimelineSpec? {
        var node = root
        while node.type == "stack" || node.type == "grid", node.children.count == 1 { node = node.children[0] }
        return CameraTimelineSpec(node)
    }
}

/// One detection the gateway stored.
public struct CameraEvent: Decodable, Equatable, Identifiable, Sendable {
    public var id: Int64
    public var camera: String
    /// What it saw, the most telling first; never empty.
    public var kinds: [CameraDetection.Kind]
    public var start: Date
    /// Nil while it is under way.
    public var end: Date?
    /// The gateway stopped listening before it heard the end.
    public var endUnknown: Bool
    /// There is a picture of it.
    public var still: Bool

    public var kind: CameraDetection.Kind { kinds[0] }

    public init(
        id: Int64, camera: String, kinds: [CameraDetection.Kind], start: Date, end: Date?, endUnknown: Bool = false,
        still: Bool = true
    ) {
        self.id = id
        self.camera = camera
        self.kinds = kinds.isEmpty ? [.person] : kinds
        self.start = start
        self.end = end
        self.endUnknown = endUnknown
        self.still = still
    }

    enum CodingKeys: String, CodingKey {
        case id, camera, kind, kinds, start, end, still
        case endUnknown = "end_unknown"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int64.self, forKey: .id)
        camera = try c.decode(String.self, forKey: .camera)
        let first = (try? c.decode(String.self, forKey: .kind)) ?? ""
        let all = [first] + ((try? c.decode([String].self, forKey: .kinds)) ?? [])
        var kinds: [CameraDetection.Kind] = []
        for kind in all.compactMap(CameraDetection.Kind.init(rawValue:)) where !kinds.contains(kind) { kinds.append(kind) }
        // One of kinds this build has no name for is none to it.
        guard !kinds.isEmpty, CameraID.isValid(camera), let start = Date(cameraMillis: try c.decode(Double.self, forKey: .start))
        else { throw DecodingError.dataCorrupted(.init(codingPath: c.codingPath, debugDescription: "not a detection")) }
        self.kinds = kinds
        self.start = start
        end = Date(cameraMillis: try? c.decode(Double.self, forKey: .end)).map { max($0, start) }
        endUnknown = (try? c.decode(Bool.self, forKey: .endUnknown)) ?? false
        still = (try? c.decode(Bool.self, forKey: .still)) ?? false
    }

    /// "Person" or "Person and vehicle".
    public var title: String {
        let names = kinds.map(\.rawValue)
        let line = names.count < 3 ? names.joined(separator: " and ") : names.dropLast().joined(separator: ", ") + " and " + names.last!
        return line.prefix(1).uppercased() + line.dropFirst()
    }

    /// "12 s", "2 min 5 s", "at least 40 s" or "now".
    public func length(now: Date) -> String {
        guard let end else { return "now" }
        let seconds = Int(end.timeIntervalSince(start).rounded())
        let text = seconds < 60 ? "\(max(seconds, 1)) s"
            : seconds < 3600 ? "\(seconds / 60) min" + (seconds % 60 == 0 ? "" : " \(seconds % 60) s")
            : "\(seconds / 3600) h" + (seconds / 60 % 60 == 0 ? "" : " \(seconds / 60 % 60) min")
        return endUnknown ? "at least \(text)" : text
    }
}

/// The gateway's answer to `GET /api/cameras/detections`.
public struct CameraEventPage: Sendable {
    public var events: [CameraEvent]
    /// Where the next, older page starts; nil on the last one.
    public var next: String?
    /// When the gateway was listening.
    public var watched: [DateInterval]
    public var listening: Bool
    /// How many days it keeps.
    public var days: Int

    public init(events: [CameraEvent], next: String? = nil, watched: [DateInterval], listening: Bool, days: Int = 30) {
        self.events = events
        self.next = next
        self.watched = watched
        self.listening = listening
        self.days = days
    }

    public init(from data: Data) throws {
        struct Span: Decodable { var from: Double; var to: Double }
        struct Body: Decodable {
            var detections: [Lenient]?
            var next: String?
            var watched: [Span]?
            var listening: Bool?
            var days: Int?
        }
        /// One detection that cannot be read is not a failed list.
        struct Lenient: Decodable {
            var event: CameraEvent?
            init(from decoder: Decoder) throws { event = try? CameraEvent(from: decoder) }
        }
        let body = try JSONDecoder().decode(Body.self, from: data)
        events = (body.detections ?? []).compactMap(\.event)
        next = body.next.flatMap { $0.isEmpty ? nil : $0 }
        watched = (body.watched ?? []).filter { $0.to >= $0.from }.map {
            DateInterval(start: Date(timeIntervalSince1970: $0.from / 1000), end: Date(timeIntervalSince1970: $0.to / 1000))
        }
        listening = body.listening ?? false
        days = body.days ?? 30
    }
}

/// A `camera_event` frame: a detection that is new or changed, or the
/// gateway began or stopped listening for them.
public struct CameraEventIn: Decodable, Equatable, Sendable {
    public var detection: CameraEvent?
    public var listening: Bool?

    enum CodingKeys: String, CodingKey { case detection, listening }

    public init(detection: CameraEvent? = nil, listening: Bool? = nil) {
        self.detection = detection
        self.listening = listening
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        detection = try? c.decode(CameraEvent.self, forKey: .detection)
        listening = try? c.decode(Bool.self, forKey: .listening)
    }
}

/// One day of detections, and what is known about it.
public struct CameraDayLog: Equatable, Sendable {
    public let day: DateInterval
    /// Newest first.
    public private(set) var events: [CameraEvent] = []
    /// When the gateway was listening; the last one goes on while it is.
    public private(set) var watched: [DateInterval] = []
    public private(set) var listening = false
    /// Every detection of the day is here, not only the latest.
    public var complete = true

    public init(day: DateInterval) { self.day = day }

    /// The day `date` is in, midnight to midnight (23 or 25 hours twice a
    /// year).
    public static func day(of date: Date, calendar: Calendar = .current) -> DateInterval {
        calendar.dateInterval(of: .day, for: date) ?? DateInterval(start: date, duration: 86_400)
    }

    public mutating func add(_ page: CameraEventPage) {
        for event in page.events { put(event) }
        watched = page.watched.sorted { $0.start < $1.start }
        listening = page.listening
    }

    /// Adds a detection, or brings the one with its id up to date.
    public mutating func put(_ event: CameraEvent) {
        let ended = event.end ?? .distantFuture
        if let old = events.firstIndex(where: { $0.id == event.id }) { events.remove(at: old) }
        guard event.start < day.end, ended >= day.start else { return }
        let place = events.firstIndex { ($0.start, $0.id) < (event.start, event.id) } ?? events.endIndex
        events.insert(event, at: place)
    }

    /// The gateway began or stopped listening.
    public mutating func listen(_ on: Bool, at now: Date) {
        guard on != listening else { return }
        listening = on
        if on {
            watched.append(DateInterval(start: now, end: now))
        } else if let last = watched.indices.last {
            watched[last] = DateInterval(start: watched[last].start, end: max(watched[last].start, now))
        }
    }

    /// The parts of the day up to `now` in which the gateway did not
    /// listen, and so cannot say what happened. Short ones, a reconnect,
    /// are left out.
    public func gaps(now: Date, shortest: TimeInterval = 60) -> [DateInterval] {
        let end = min(day.end, now)
        guard end > day.start else { return [] }
        var out: [DateInterval] = [], at = day.start
        for (i, span) in watched.enumerated() {
            let until = listening && i == watched.count - 1 ? end : min(span.end, end)
            if span.start > at { out.append(DateInterval(start: at, end: min(span.start, end))) }
            at = max(at, until)
            if at >= end { break }
        }
        if at < end { out.append(DateInterval(start: at, end: end)) }
        return out.filter { $0.duration >= shortest }
    }

    public func events(cameras: Set<String>, kinds: Set<CameraDetection.Kind>) -> [CameraEvent] {
        events.filter { cameras.contains($0.camera) && !kinds.isDisjoint(with: $0.kinds) }
    }

    /// The detection next to `id` among `events` (newest first): the one
    /// after it in time, or before it. Nil at either end.
    public static func neighbor(of id: Int64, in events: [CameraEvent], later: Bool) -> CameraEvent? {
        guard let at = events.firstIndex(where: { $0.id == id }) else { return nil }
        let next = later ? at - 1 : at + 1
        return events.indices.contains(next) ? events[next] : nil
    }
}

/// Where a day's detections go on a bar that is `width` wide.
public struct CameraLane: Equatable, Sendable {
    public struct Mark: Equatable, Sendable {
        public var x: Double
        public var width: Double
        public var kind: CameraDetection.Kind
        /// There is room for the kind's icon over it.
        public var icon: Bool
    }

    public static let thinnest = 3.0

    public let range: DateInterval
    public let width: Double

    public init(range: DateInterval, width: Double) {
        self.range = range
        self.width = max(width, 1)
    }

    public func x(_ date: Date) -> Double {
        let part = date.timeIntervalSince(range.start) / max(range.duration, 1)
        return min(max(part, 0), 1) * width
    }

    public func date(_ x: Double) -> Date {
        range.start.addingTimeInterval(min(max(x / width, 0), 1) * range.duration)
    }

    /// The marks of `events`, each kind's own color. Several of a kind
    /// that would touch become one; icons keep `iconWidth` apart.
    public func marks(_ events: [CameraEvent], kinds: Set<CameraDetection.Kind>, now: Date, iconWidth: Double) -> [Mark] {
        var out: [Mark] = []
        var lastOf: [CameraDetection.Kind: Int] = [:]
        for event in events.sorted(by: { $0.start < $1.start }) {
            guard let kind = event.kinds.first(where: kinds.contains) else { continue }
            let from = min(x(event.start), width - Self.thinnest)
            let to = max(x(event.end ?? now), from + Self.thinnest)
            if let i = lastOf[kind], from <= out[i].x + out[i].width + 1 {
                out[i].width = max(out[i].width, to - out[i].x)
                continue
            }
            lastOf[kind] = out.count
            out.append(Mark(x: from, width: to - from, kind: kind, icon: false))
        }
        var free = -Double.infinity
        for i in out.indices {
            let middle = out[i].x + out[i].width / 2
            guard middle - iconWidth / 2 >= free else { continue }
            out[i].icon = true
            free = middle + iconWidth / 2 + 1
        }
        return out
    }

    /// The detection a tap at `x` means: the one there, else the nearest
    /// within `reach`.
    public func event(at x: Double, in events: [CameraEvent], now: Date, reach: Double) -> CameraEvent? {
        func away(_ event: CameraEvent) -> Double {
            let from = self.x(event.start), to = max(self.x(event.end ?? now), from + Self.thinnest)
            return x < from ? from - x : x > to ? x - to : 0
        }
        // Of two under the finger the shorter one: it is the harder to hit.
        return events.map { (event: $0, away: away($0), long: ($0.end ?? now).timeIntervalSince($0.start)) }
            .filter { $0.away <= reach }
            .min { ($0.away, $0.long) < ($1.away, $1.long) }?.event
    }

    /// The hours to write under the bar, at most as many as have room.
    public func hours(calendar: Calendar = .current, apart: Double) -> [Date] {
        let perHour = width / max(range.duration / 3600, 1)
        let step = [1, 2, 3, 4, 6, 12].first { Double($0) * perHour >= apart } ?? 24
        var out: [Date] = []
        var at = calendar.dateInterval(of: .hour, for: range.start)?.start ?? range.start
        while at < range.end {
            if at >= range.start, calendar.component(.hour, from: at) % step == 0, out.last != at { out.append(at) }
            at = at.addingTimeInterval(3600)
        }
        return out
    }
}
