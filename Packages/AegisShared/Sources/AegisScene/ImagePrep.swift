import AegisCore
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Decoding images for display and getting them ready to upload. Uses
/// ImageIO only, so it is the same on the Mac, iPhone and iPad.
public enum ImagePrep {
    public enum Failure: LocalizedError {
        case unreadable
        case tooLarge(Int)

        public var errorDescription: String? {
            switch self {
            case .unreadable: return "That file is not an image \(HostApp.name) can read."
            case .tooLarge(let megabytes): return "That image is larger than \(megabytes) MB."
            }
        }
    }

    /// An image ready to send, with a small preview for the conversation.
    public struct Prepared: Sendable {
        public var data: Data
        public var mediaType: String
        public var fileExtension: String
        /// PNG, at most `thumbnailSide` on its long side. Nil for an SVG.
        public var thumbnail: Data?
    }

    /// Long side of what is uploaded. Models read nothing finer, and a
    /// phone photo shrinks from several megabytes to a few hundred KB.
    static let uploadSide = 2048
    static let thumbnailSide = 192

    /// Gets a picked or dropped file ready to upload.
    ///
    /// - SVG goes as it is: it is text, and the agent reads it as a file.
    /// - A GIF goes as it is, to keep its animation.
    /// - Everything else ImageIO can read (PNG, JPEG, TIFF, WebP, HEIC,
    ///   BMP, ...) is turned upright, scaled down to `uploadSide` and
    ///   re-encoded: PNG when it has transparency, JPEG otherwise. That is
    ///   also what makes a TIFF or HEIC something the model can look at.
    public static func prepare(_ data: Data, maxBytes: Int) throws -> Prepared {
        let megabytes = max(1, maxBytes / (1 << 20))
        let kind = ImageKind.sniff(data)
        if kind == .svg {
            guard data.count <= maxBytes else { throw Failure.tooLarge(megabytes) }
            return Prepared(data: data, mediaType: ImageKind.svg.mediaType, fileExtension: "svg", thumbnail: nil)
        }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0 else {
            throw Failure.unreadable
        }
        let preview = scaled(source, maxSide: thumbnailSide).flatMap { encode($0, as: .png) }
        if kind == .gif {
            guard data.count <= maxBytes else { throw Failure.tooLarge(megabytes) }
            return Prepared(data: data, mediaType: ImageKind.gif.mediaType, fileExtension: "gif", thumbnail: preview)
        }
        guard let image = scaled(source, maxSide: uploadSide) else { throw Failure.unreadable }
        let opaque: Bool
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: opaque = true
        default: opaque = false
        }
        guard let encoded = encode(image, as: opaque ? .jpeg : .png) else { throw Failure.unreadable }
        guard encoded.count <= maxBytes else { throw Failure.tooLarge(megabytes) }
        return opaque
            ? Prepared(data: encoded, mediaType: ImageKind.jpeg.mediaType, fileExtension: "jpg", thumbnail: preview)
            : Prepared(data: encoded, mediaType: ImageKind.png.mediaType, fileExtension: "png", thumbnail: preview)
    }

    /// Decodes pixels for drawing, upright, no larger than `maxSide`.
    public static func decode(_ data: Data, maxSide: Int = 4096) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0 else {
            return nil
        }
        return scaled(source, maxSide: maxSide)
    }

    /// The first frame, turned upright per its orientation tag and scaled
    /// down so its long side is at most `maxSide`. Never enlarged.
    private static func scaled(_ source: CGImageSource, maxSide: Int) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSide,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    private static func encode(_ image: CGImage, as type: UTType) -> Data? {
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out, type.identifier as CFString, 1, nil) else { return nil }
        let properties: [CFString: Any] = type == .jpeg ? [kCGImageDestinationLossyCompressionQuality: 0.85] : [:]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return out as Data
    }
}
