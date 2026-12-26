import AegisDesign
import AegisScene
import Foundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers

/// A photo for the coach.
enum CoachPhoto {
    /// Enough to read a label by, at about a cent.
    static let longEdge = 1568
    /// What coach_store.go takes.
    static let most = 2 << 20

    /// The photo as it is sent: upright, scaled down, a JPEG with nothing
    /// in it but the picture (no place, no time, no camera).
    static func ready(_ data: Data) -> Data? {
        guard let image = image(data, longEdge: longEdge) else { return nil }
        for quality in [0.85, 0.6, 0.35] {
            let out = NSMutableData()
            guard let to = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
            CGImageDestinationAddImage(to, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
            guard CGImageDestinationFinalize(to) else { return nil }
            if out.length <= most { return out as Data }
        }
        return nil
    }

    static func image(_ data: Data, longEdge: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: longEdge,
        ] as CFDictionary)
    }
}

/// A sent or waiting photo, small.
struct CoachPhotoView: View {
    let load: () -> Data?
    var height: CGFloat = 120
    @State private var image: CGImage?

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 1).resizable().scaledToFit()
            } else {
                Image(systemName: "photo").foregroundStyle(Theme.dim)
            }
        }
        .frame(height: height)
        .clipShape(ChamferedRect(cut: 6))
        .accessibilityElement()
        .accessibilityLabel("Photo of a label")
        .task { image = load().flatMap { CoachPhoto.image($0, longEdge: 480) } }
    }
}
