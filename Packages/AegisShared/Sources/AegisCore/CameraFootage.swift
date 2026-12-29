import Foundation

// Recorded video: what the gateway says there is, and the stretch of time a
// timeline shows. Decided here, away from the views (Conduit's
// docs/rich-client.md, "Recorded video").

extension Capability {
    /// The gateway plays what the cameras recorded.
    public static let camerasFootageV1 = "cameras.footage.v1"
}

/// The gateway's answer to `GET /api/cameras/footage`.
public struct CameraFootage: Equatable, Sendable {
    public struct Camera: Equatable, Sendable {
        /// The oldest recording; nil when there is none.
        public var from: Date?
        /// It records all the time, not only when something happens.
        public var always: Bool
        /// Times without video that somebody came upon.
        public var gaps: [DateInterval]

        public init(from: Date?, always: Bool = true, gaps: [DateInterval] = []) {
            self.from = from
            self.always = always
            self.gaps = gaps
        }

        /// The parts of `range` up to `now` known to have no video.
        public func missing(in range: DateInterval, now: Date) -> [DateInterval] {
            let end = min(range.end, now)
            guard end > range.start else { return [] }
            guard let from else { return [DateInterval(start: range.start, end: end)] }
            var out: [DateInterval] = []
            if from > range.start { out.append(DateInterval(start: range.start, end: min(from, end))) }
            for gap in gaps where gap.end > range.start && gap.start < end {
                out.append(DateInterval(start: max(gap.start, range.start), end: min(gap.end, end)))
            }
            return out
        }
    }

    public var state: String
    public var cameras: [String: Camera]
    public var longestClip: TimeInterval
    /// How far apart the small pictures of a day are; nil from a gateway
    /// without them.
    public var strip: TimeInterval?

    public init(state: String = "ok", cameras: [String: Camera] = [:], longestClip: TimeInterval = 300, strip: TimeInterval? = nil) {
        self.strip = strip
        self.state = state
        self.cameras = cameras
        self.longestClip = longestClip
    }

    public init(from data: Data) throws {
        struct Gap: Decodable { var from: Double; var to: Double }
        struct Entry: Decodable { var id: String; var from: Double?; var always: Bool?; var gaps: [Gap]? }
        struct Body: Decodable { var state: String?; var cameras: [Entry]?; var max_clip_ms: Double?; var strip_ms: Double? }
        let body = try JSONDecoder().decode(Body.self, from: data)
        state = body.state ?? "ok"
        strip = body.strip_ms.flatMap { $0 >= 60_000 ? $0 / 1000 : nil }
        longestClip = (body.max_clip_ms ?? 300_000) / 1000
        cameras = Dictionary((body.cameras ?? []).filter { CameraID.isValid($0.id) }.map { entry in
            (entry.id, Camera(
                from: entry.from.flatMap { $0 > 0 ? Date(cameraMillis: $0) : nil }, always: entry.always ?? true,
                gaps: (entry.gaps ?? []).filter { $0.to > $0.from }.map {
                    DateInterval(start: Date(timeIntervalSince1970: $0.from / 1000), end: Date(timeIntervalSince1970: $0.to / 1000))
                }))
        }, uniquingKeysWith: { first, _ in first })
    }

    /// Why there is no recorded video now; nil while there is.
    public var trouble: String? {
        switch state {
        case "ok": return nil
        case "refused": return "The camera system does not accept the gateway's sign-in for recorded video."
        case "no_right": return "The gateway's user has no right to see recordings in the camera system."
        case "unreadable": return "The camera system answers in a way this gateway does not know."
        default: return "The camera system does not answer for recorded video."
        }
    }
}

/// A stream of recorded video the gateway started.
public struct CameraPlayInfo: Decodable, Equatable, Sendable {
    public var session: String
    /// The first moment it shows: later than asked where nothing was
    /// recorded.
    public var start: Date
    /// Where `start` is in the stream, which begins at the keyframe before.
    public var skip: TimeInterval
    public var width: Int
    public var height: Int
    public var audio: Bool

    enum CodingKeys: String, CodingKey { case session, start, skip, width, height, audio }

    public init(session: String, start: Date, skip: TimeInterval = 0, width: Int = 0, height: Int = 0, audio: Bool = false) {
        self.session = session
        self.start = start
        self.skip = skip
        self.width = width
        self.height = height
        self.audio = audio
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        session = try c.decode(String.self, forKey: .session)
        guard CameraID.isValid(session), let start = Date(cameraMillis: try c.decode(Double.self, forKey: .start)) else {
            throw DecodingError.dataCorrupted(.init(codingPath: c.codingPath, debugDescription: "not a stream"))
        }
        self.start = start
        skip = min(max((try? c.decode(Double.self, forKey: .skip)) ?? 0, 0), 60)
        width = (try? c.decode(Int.self, forKey: .width)) ?? 0
        height = (try? c.decode(Int.self, forKey: .height)) ?? 0
        audio = (try? c.decode(Bool.self, forKey: .audio)) ?? false
    }
}

/// The stretch of a day a timeline shows: all of it, or closer up to a few
/// minutes.
public struct CameraTimeWindow: Equatable, Sendable {
    public let day: DateInterval
    public private(set) var range: DateInterval

    /// The shortest stretch.
    public static let closest: TimeInterval = 60
    /// The stretches the buttons go through, after the whole day.
    public static let steps: [TimeInterval] = [6 * 3600, 3600, 900, 180]

    public init(day: DateInterval) {
        self.day = day
        range = day
    }

    public var whole: Bool { range.duration >= day.duration - 1 }

    /// Shows `length` of the day with `date` at `part` (0 to 1) of it.
    public mutating func show(_ length: TimeInterval, with date: Date, at part: Double = 0.5) {
        let length = min(max(length, Self.closest), day.duration)
        let start = date.addingTimeInterval(-length * part)
        range = DateInterval(start: min(max(start, day.start), day.end.addingTimeInterval(-length)), duration: length)
    }

    /// Closer by `factor`, `date` staying where it is.
    public mutating func zoom(by factor: Double, at date: Date) {
        guard factor > 0, range.duration > 0 else { return }
        let part = min(max(date.timeIntervalSince(range.start) / range.duration, 0), 1)
        show(range.duration / factor, with: min(max(date, range.start), range.end), at: part)
    }

    /// The next closer step, or the next wider one.
    public mutating func step(closer: Bool, about date: Date) {
        let next = closer ? Self.steps.first { $0 < range.duration - 1 }
            : Self.steps.last { $0 > range.duration + 1 } ?? day.duration
        guard let next else { return }
        // What is in view stays in view.
        show(next, with: range.contains(date) || !closer ? date : range.start.addingTimeInterval(range.duration / 2))
    }

    public mutating func move(by seconds: TimeInterval) {
        show(range.duration, with: range.start.addingTimeInterval(seconds), at: 0)
    }

    /// Follows a playhead that leaves the stretch.
    public mutating func follow(_ date: Date) {
        guard !whole, day.contains(date) else { return }
        if date < range.start || date > range.end {
            show(range.duration, with: date, at: 0.5)
        } else if date > range.end.addingTimeInterval(-range.duration * 0.05) {
            show(range.duration, with: date, at: 0.2)
        }
    }

    /// "24 h", "1 h", "15 min".
    public var name: String {
        let seconds = range.duration
        if seconds >= 3600 * 1.5 { return "\(Int((seconds / 3600).rounded())) h" }
        if seconds >= 3540 { return "1 h" }
        return "\(max(Int((seconds / 60).rounded()), 1)) min"
    }

    public struct Tick: Equatable, Sendable {
        public var date: Date
        /// It has its time written under it.
        public var named: Bool
    }

    /// The seconds between two written times, so that they are at least
    /// `apart` points from each other on a bar `width` wide.
    public func tickStep(width: Double, apart: Double) -> TimeInterval {
        let perSecond = max(width, 1) / max(range.duration, 1)
        return [10, 30, 60, 120, 300, 600, 900, 1800, 3600, 7200, 10800, 14400, 21600, 43200].first { $0 * perSecond >= apart } ?? 86400
    }

    /// The marks under the bar. Times are whole on the clock of `calendar`,
    /// also on a day of 23 hours.
    public func ticks(width: Double, apart: Double, calendar: Calendar = .current) -> [Tick] {
        let step = tickStep(width: width, apart: apart)
        // Small marks only where they do not run together.
        var small: TimeInterval = [30: 10, 60: 10, 120: 60, 300: 60, 600: 60, 900: 300, 1800: 300, 3600: 600].first { $0.key == Int(step) }
            .map { TimeInterval($0.value) } ?? (step > 3600 ? 3600 : step)
        if small < step, small * max(width, 1) / max(range.duration, 1) < 4.5 { small = step }
        var out: [Tick] = []
        // From the hour before: the hours of a clock are not all equally
        // far from midnight.
        var hour = calendar.dateInterval(of: .hour, for: range.start)?.start ?? range.start
        while hour < range.end {
            let number = calendar.component(.hour, from: hour)
            if small >= 3600 {
                if hour >= range.start { out.append(Tick(date: hour, named: number % max(Int(step / 3600), 1) == 0)) }
            } else {
                for second in stride(from: 0, to: 3600, by: small) {
                    let at = hour.addingTimeInterval(second)
                    if at >= range.start, at < range.end { out.append(Tick(date: at, named: second.truncatingRemainder(dividingBy: step) == 0)) }
                }
            }
            hour = hour.addingTimeInterval(3600)
        }
        return out
    }
}

extension CameraFootage {
    /// The size of recorded video to ask for. A camera whose full size the
    /// device does not decode has `tooLarge`; a phone takes the full size
    /// only for a picture that is enlarged.
    public static func quality(needsHigh: Bool, enlarged: Bool, phone: Bool, tooLarge: Bool) -> String {
        needsHigh && !tooLarge && (!phone || enlarged) ? "high" : "medium"
    }

    /// The widest H.264 picture Apple's decoders take.
    public static let widest = 4096
}

/// The part of a recording to save, as it is chosen on the timeline: a start
/// and an end that keep within the longest clip and within one stretch of
/// recorded video.
public struct CameraClipRange: Equatable, Sendable {
    public enum Part: Sendable { case start, end, whole }
    /// Why a handle goes no further.
    public enum Stop: Sendable { case longest, recorded }

    public private(set) var start: Date
    public private(set) var end: Date
    public let longest: TimeInterval
    /// The recorded video around it.
    public private(set) var within: DateInterval
    /// Where that stretch ends once all of it is recorded.
    private let limit: Date
    /// Nothing can be fetched yet of the last seconds.
    private static let delay: TimeInterval = 15
    public static let shortest: TimeInterval = 2
    /// The video before and after a detection.
    public static let around: TimeInterval = 5

    /// Around the detection that is shown at `date`, or around `date`. Nil
    /// where too little was recorded.
    public init?(around date: Date, event: CameraEvent?, longest: TimeInterval, day: DateInterval, missing: [DateInterval], now: Date) {
        let last = min(day.end, now.addingTimeInterval(-Self.delay))
        guard last > day.start else { return nil }
        let date = min(max(date, day.start), last)
        // At the edge of a gap the video is on the other side of it.
        let from = missing.filter { $0.start <= date && $0.end > day.start }.map(\.end).max() ?? day.start
        let to = missing.filter { $0.start > max(date, from) }.map(\.start).min() ?? day.end
        guard min(to, last).timeIntervalSince(max(from, day.start)) >= Self.shortest else { return nil }
        within = DateInterval(start: max(from, day.start), end: min(to, last))
        limit = min(to, day.end)
        self.longest = max(longest, Self.shortest)
        var a = date.addingTimeInterval(-15), b = date.addingTimeInterval(15)
        if let event {
            let first = event.start.addingTimeInterval(-Self.around), final = (event.end ?? now).addingTimeInterval(Self.around)
            // A longer one is not saved whole: then it is what is shown of it.
            if final.timeIntervalSince(first) <= self.longest { (a, b) = (first, final) }
        }
        // What is not recorded yet is made up for before it.
        if b > within.end, within.end < limit { a = min(a, within.end.addingTimeInterval(-30)) }
        a = min(max(a, within.start), within.end.addingTimeInterval(-Self.shortest))
        start = a
        end = min(max(b, a.addingTimeInterval(Self.shortest)), within.end, a.addingTimeInterval(self.longest))
    }

    public var length: TimeInterval { end.timeIntervalSince(start) }
    public var interval: DateInterval { DateInterval(start: start, end: end) }

    /// More has been recorded since.
    public mutating func grow(now: Date) {
        within.end = max(within.end, min(limit, now.addingTimeInterval(-Self.delay)))
    }

    /// The moment to look at while `part` is moved.
    public func moment(_ part: Part) -> Date { part == .end ? end : start }

    /// Moves a handle, or all of it by its start, as far as it goes.
    public mutating func move(_ part: Part, to date: Date) {
        switch part {
        case .start:
            start = min(max(date, within.start, end.addingTimeInterval(-longest)), end.addingTimeInterval(-Self.shortest))
        case .end:
            end = max(min(date, within.end, start.addingTimeInterval(longest)), start.addingTimeInterval(Self.shortest))
        case .whole:
            let length = self.length
            start = max(min(date, within.end.addingTimeInterval(-length)), within.start)
            end = start.addingTimeInterval(length)
        }
    }

    /// Sets a handle at a moment. The other one goes along where the moment is
    /// beyond it or too far from it.
    public mutating func mark(_ part: Part, at date: Date) {
        guard part != .whole else { return move(.whole, to: date) }
        let date = min(max(date, within.start), within.end), length = self.length
        if part == .start {
            start = min(date, within.end.addingTimeInterval(-Self.shortest))
            if end.timeIntervalSince(start) < Self.shortest { end = min(start.addingTimeInterval(length), within.end) }
            end = min(end, start.addingTimeInterval(longest))
        } else {
            end = max(date, within.start.addingTimeInterval(Self.shortest))
            if end.timeIntervalSince(start) < Self.shortest { start = max(end.addingTimeInterval(-length), within.start) }
            start = max(start, end.addingTimeInterval(-longest))
        }
    }

    /// What holds `part` where it is, outwards.
    public func stop(_ part: Part) -> Stop? {
        if part != .end, start.timeIntervalSince(within.start) < 0.01 { return .recorded }
        if part != .start, within.end.timeIntervalSince(end) < 0.01 { return .recorded }
        return part != .whole && length > longest - 0.01 ? .longest : nil
    }

    /// The nearest of `marks` at most `reach` away, or `date`.
    public static func snap(_ date: Date, to marks: [Date], reach: TimeInterval) -> Date {
        marks.filter { abs($0.timeIntervalSince(date)) <= reach }
            .min { abs($0.timeIntervalSince(date)) < abs($1.timeIntervalSince(date)) } ?? date
    }

    /// The part under a finger at `x`. The handles lie outside of what they
    /// hold, so that they stay apart however short it is.
    public static func part(at x: Double, start: Double, end: Double, handle: Double) -> Part? {
        let inside = min(8, (end - start) / 4)
        if x >= start - handle + inside, x <= start + inside { return .start }
        if x >= end - inside, x <= end + handle - inside { return .end }
        return x > start && x < end ? .whole : nil
    }

    /// The stretch of the day to choose it in.
    public func window(day: DateInterval) -> CameraTimeWindow {
        var window = CameraTimeWindow(day: day)
        window.show(max(length * 4, 180), with: start.addingTimeInterval(length / 2))
        return window
    }
}

/// Which small pictures of a stretch of time to fetch, and in which order.
public enum CameraStrip {
    /// Every `step` in `range` that has video by `now`: first eight steps
    /// apart, then four, two and one, so all of it is covered early. The
    /// latest first, where somebody looks first.
    public static func dates(in range: DateInterval, step: TimeInterval, missing: [DateInterval], now: Date) -> [Date] {
        guard step > 0 else { return [] }
        let first = Int((range.start.timeIntervalSince1970 / step).rounded(.down))
        let last = Int((min(range.end, now.addingTimeInterval(-30)).timeIntervalSince1970 / step).rounded(.down))
        guard last >= first, last - first < 1000 else { return [] }
        var out: [Date] = []
        for every in [8, 4, 2, 1] {
            for slot in (first...last).reversed() where slot % every == 0 && (every == 8 || slot % (every * 2) != 0) {
                let date = Date(timeIntervalSince1970: Double(slot) * step)
                if !missing.contains(where: { $0.start <= date && date < $0.end }) { out.append(date) }
            }
        }
        return out
    }
}
