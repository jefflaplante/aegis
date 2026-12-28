import Foundation

/// The way of a camera's picture from its thumbnail to its place in the open
/// view, and back. At 0 it lies exactly where the thumbnail is, cut to its
/// shape; at 1 it is whole and in its place.
public struct CameraFlightPath: Equatable, Sendable {
    /// The thumbnail, and the size of its cut corners.
    public var from: CGRect
    public var cut: CGFloat
    /// The whole picture in the open view.
    public var to: CGRect

    public init(from: CGRect, cut: CGFloat, to: CGRect) {
        self.from = from
        self.cut = cut
        self.to = to
    }

    /// Nothing to fly from or to.
    public var isEmpty: Bool { from.width < 1 || from.height < 1 || to.width < 1 || to.height < 1 }

    private func mix(_ a: CGFloat, _ b: CGFloat, _ part: CGFloat) -> CGFloat { a + (b - a) * part }

    /// What can be seen of the picture.
    public func rect(_ part: CGFloat) -> CGRect {
        CGRect(
            x: mix(from.minX, to.minX, part), y: mix(from.minY, to.minY, part),
            width: mix(from.width, to.width, part), height: mix(from.height, to.height, part))
    }

    /// How large the picture is drawn, 1 being its size in the open view. A
    /// thumbnail is filled by its picture, which is cut at two sides.
    public func scale(_ part: CGFloat) -> CGFloat {
        guard !isEmpty else { return 1 }
        return mix(max(from.width / to.width, from.height / to.height), 1, part)
    }

    public func corner(_ part: CGFloat) -> CGFloat { mix(cut, 0, part) }

    /// The four corners of `rect`, clockwise from the top left.
    public static func corners(_ rect: CGRect) -> [CGPoint] {
        [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY),
         CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.maxY)]
    }

    /// The lines from the thumbnail's corners towards the open picture's.
    /// They run ahead of the picture.
    public func lines(_ part: CGFloat) -> [(CGPoint, CGPoint)] {
        let ahead = min(1, part * 1.5)
        return zip(Self.corners(from), Self.corners(to)).map { a, b in
            (a, CGPoint(x: mix(a.x, b.x, ahead), y: mix(a.y, b.y, ahead)))
        }
    }
}

/// Where cameras' pictures are on the screen, so an open view can come out of
/// one and go back to it.
public struct CameraPlaces: Sendable {
    public struct Place: Equatable, Sendable {
        public var camera: String
        public var frame: CGRect
        public var cut: CGFloat
        /// It can be seen: not on another page or scrolled away.
        public var seen: Bool

        public init(camera: String, frame: CGRect, cut: CGFloat, seen: Bool) {
            self.camera = camera
            self.frame = frame
            self.cut = cut
            self.seen = seen
        }
    }

    private var places: [UUID: Place] = [:]

    public init() {}

    public subscript(id: UUID) -> Place? {
        get { places[id] }
        set { places[id] = newValue }
    }

    /// The picture to go back to: the one it came from, if that still shows
    /// this camera, else the largest of this camera. Nil when none is to be
    /// seen within `window`.
    public func home(for camera: String, preferring id: UUID?, in window: CGRect) -> Place? {
        func fits(_ place: Place) -> Bool {
            guard place.seen, place.camera == camera, place.frame.width > 1, place.frame.height > 1 else { return false }
            let inside = place.frame.intersection(window)
            return !inside.isNull && inside.width * inside.height > place.frame.width * place.frame.height * 0.5
        }
        if let id, let place = places[id], fits(place) { return place }
        return places.values.filter(fits).max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
    }
}
