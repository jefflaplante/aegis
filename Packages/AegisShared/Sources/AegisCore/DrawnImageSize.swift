import Foundation

/// How many pixels of a picture are worth decoding for the place it is
/// drawn in. A photo of several thousand pixels a side shown in a tile a
/// few hundred points wide costs memory and time for detail no screen
/// shows.
public enum DrawnImageSize {
    /// Sizes are rounded up to a multiple of this, so a window being
    /// resized asks for a new decode now and then, not at every point.
    public static let step = 256

    /// The long side, in pixels, to decode a `naturalWidth` by
    /// `naturalHeight` picture at.
    ///
    /// - `boxWidth`, `boxHeight`: the place in points. Without a height
    ///   the picture takes the width on offer, one pixel to a point at
    ///   most (it is never drawn larger than its own pixels).
    /// - `cover`: the picture fills the box and is cropped; otherwise it
    ///   fits inside it.
    /// - `scale`: pixels per point on the display.
    /// - `cap`: never more than this.
    ///
    /// Never more than the picture has. With no size to go by (nothing
    /// measured yet) the answer is the picture's own size under the cap.
    public static func decodeSide(
        naturalWidth: Int, naturalHeight: Int, boxWidth: Double, boxHeight: Double? = nil, cover: Bool = false,
        scale: Double, cap: Int
    ) -> Int {
        guard naturalWidth > 0, naturalHeight > 0 else { return max(1, cap) }
        let longest = max(1, min(max(naturalWidth, naturalHeight), cap))
        guard boxWidth > 0, scale > 0 else { return longest }
        let across = boxWidth / Double(naturalWidth)
        // Points drawn per pixel of the picture.
        let drawn: Double
        if let boxHeight, boxHeight > 0 {
            let down = boxHeight / Double(naturalHeight)
            drawn = cover ? max(across, down) : min(across, down)
        } else {
            drawn = min(1, across)
        }
        let needed = (Double(max(naturalWidth, naturalHeight)) * drawn * scale).rounded(.up)
        guard needed < Double(longest) else { return longest }
        let stepped = (Int(needed) + step - 1) / step * step
        return max(1, min(longest, stepped))
    }
}
