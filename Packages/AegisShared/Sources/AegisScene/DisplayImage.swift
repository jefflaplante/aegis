import AegisCore
import CoreGraphics
import Foundation
import ImageIO

/// A picture decoded for the place it is drawn in: no more pixels than the
/// place shows (`DrawnImageSize`), and decoded away from the main thread,
/// where a large photo used to hold up the interface while it was read.
public struct DisplayImage: @unchecked Sendable {
    public let image: CGImage
    /// The picture's own size in pixels, upright, under the cap it was
    /// decoded with. What is drawn may have fewer.
    let naturalWidth: Int
    let naturalHeight: Int
    /// The long side it was decoded at.
    let side: Int

    /// Width over height.
    public var shape: CGFloat { CGFloat(naturalWidth) / CGFloat(max(1, naturalHeight)) }
}

public enum DisplayDecode {
    /// Where a picture is drawn: the box in points (no height: the picture
    /// takes the width on offer, never more than its own pixels), whether
    /// it fills the box, the display's pixels per point, and the most
    /// pixels a side to decode whatever the place.
    public struct Place: Equatable, Sendable {
        var width: Double
        var height: Double?
        var cover = false
        var scale: Double
        var cap: Int

        public init(width: Double, height: Double? = nil, cover: Bool = false, scale: Double, cap: Int) {
            self.width = width
            self.height = height
            self.cover = cover
            self.scale = scale
            self.cap = cap
        }

        /// The long side to decode a picture of this size at.
        func side(naturalWidth: Int, naturalHeight: Int) -> Int {
            DrawnImageSize.decodeSide(
                naturalWidth: naturalWidth, naturalHeight: naturalHeight, boxWidth: width, boxHeight: height,
                cover: cover, scale: scale, cap: cap)
        }
    }

    /// Decodes `data` for `place`, off the main thread. Nil when it is not
    /// an image ImageIO reads.
    public static func decode(_ data: Data, for place: Place) async -> DisplayImage? {
        await Task.detached(priority: .userInitiated) { decodeNow(data, for: place) }.value
    }

    /// The same, on the calling thread.
    static func decodeNow(_ data: Data, for place: Place) -> DisplayImage? {
        let decoding = Perf.begin(.imageDecode)
        defer { Perf.end(decoding, size: data.count) }
        let size = naturalSize(data)
        // A size the header does not give: the cap, as before.
        let natural = size.map { ImageSizing.fitted(width: $0.width, height: $0.height, maxDimension: place.cap) }
        guard let natural else {
            guard let image = ImagePrep.decode(data, maxSide: place.cap) else { return nil }
            // Named by what the place asks of these pixels, so the view
            // does not take it for a picture that needs decoding again.
            return DisplayImage(
                image: image, naturalWidth: image.width, naturalHeight: image.height,
                side: place.side(naturalWidth: image.width, naturalHeight: image.height))
        }
        let side = place.side(naturalWidth: natural.width, naturalHeight: natural.height)
        guard let image = ImagePrep.decode(data, maxSide: side) else { return nil }
        return DisplayImage(image: image, naturalWidth: natural.width, naturalHeight: natural.height, side: side)
    }

    /// The picture's size in pixels as it is drawn (turned upright), read
    /// from its header without decoding it.
    static func naturalSize(_ data: Data) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
              width > 0, height > 0 else { return nil }
        // Orientations 5 to 8 lie on their side.
        let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        return orientation >= 5 && orientation <= 8 ? (height, width) : (width, height)
    }
}
