import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Scales a camera's picture down for a small screen.
enum CameraThumbnail {
    /// A JPEG no longer than `maxPixel` on its longer side and no heavier
    /// than `byteLimit`, or nil when `data` is not a picture or cannot be
    /// made that small.
    static func jpeg(from data: Data, maxPixel: Int, byteLimit: Int) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        // Smaller and rougher until it fits.
        for (scale, quality) in [(1.0, 0.6), (1.0, 0.4), (0.75, 0.4), (0.5, 0.35)] {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: max(32, Int(Double(maxPixel) * scale)),
            ]
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
            let out = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
            CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
            guard CGImageDestinationFinalize(destination) else { return nil }
            if out.length <= byteLimit { return out as Data }
        }
        return nil
    }
}
