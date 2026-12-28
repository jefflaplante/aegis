import AegisCore
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Invented cameras for demo mode. The picture is drawn here, with the time
/// on it, so a tile can be seen refreshing without a gateway.
enum DemoCameras {
    private static let names = [
        ("demo-front-door", "Front door"), ("demo-driveway", "Driveway"), ("demo-backyard", "Backyard"),
        ("demo-garage", "Garage"), ("demo-side-gate", "Side gate"), ("demo-porch", "Porch"),
    ]

    /// The cameras, with somebody at one or another of them every minute.
    static func list(now: Date = Date()) -> [CameraInfo] {
        let minute = Int(now.timeIntervalSince1970 / 60)
        return names.enumerated().map { index, camera in
            let ago = (minute - index) % names.count
            let kinds = CameraDetection.Kind.allCases
            let at = Date(timeIntervalSince1970: Double(minute - ago) * 60)
            return CameraInfo(
                id: camera.0, name: camera.1,
                lastDetection: CameraDetection(kind: kinds[index % kinds.count], at: at, active: ago == 0))
        }
    }

    /// A JPEG of a made-up scene with the current time burned in.
    static func snapshot(_ id: String, now: Date = Date()) -> Data {
        let width = 960, height = 540
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return Data() }
        let w = CGFloat(width), h = CGFloat(height)
        // Dusk sky over a dark yard.
        let sky = CGGradient(
            colorsSpace: CGColorSpaceCreateDeviceRGB(),
            colors: [CGColor(red: 0.05, green: 0.09, blue: 0.16, alpha: 1), CGColor(red: 0.28, green: 0.33, blue: 0.42, alpha: 1)] as CFArray,
            locations: [0, 1])
        if let sky {
            context.drawLinearGradient(sky, start: CGPoint(x: 0, y: h), end: CGPoint(x: 0, y: h * 0.35), options: [.drawsAfterEndLocation])
        }
        context.setFillColor(CGColor(red: 0.07, green: 0.10, blue: 0.09, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: w, height: h * 0.38))
        // A path to the door, and a porch light that flickers a little.
        context.setFillColor(CGColor(red: 0.20, green: 0.21, blue: 0.22, alpha: 1))
        context.move(to: CGPoint(x: w * 0.38, y: 0))
        context.addLine(to: CGPoint(x: w * 0.62, y: 0))
        context.addLine(to: CGPoint(x: w * 0.53, y: h * 0.38))
        context.addLine(to: CGPoint(x: w * 0.47, y: h * 0.38))
        context.closePath()
        context.fillPath()
        let second = Int(now.timeIntervalSince1970)
        let glow = 0.75 + 0.25 * CGFloat((second * 7) % 5) / 4
        context.setFillColor(CGColor(red: 1.0, green: 0.86, blue: 0.55, alpha: glow))
        context.fillEllipse(in: CGRect(x: w * 0.78, y: h * 0.62, width: 26, height: 26))
        // Something that moves from picture to picture.
        let x = w * (0.1 + 0.8 * CGFloat(second % 20) / 20)
        context.setFillColor(CGColor(red: 0.55, green: 0.75, blue: 0.95, alpha: 0.9))
        context.fill(CGRect(x: x, y: h * 0.40, width: 18, height: 10))

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let name = names.first { $0.0 == id }?.1 ?? "Camera"
        let text = "\(name.uppercased())  \(formatter.string(from: now))"
        let font = CTFontCreateWithName("Menlo" as CFString, 22, nil)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(red: 1, green: 1, blue: 1, alpha: 0.92),
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        context.textPosition = CGPoint(x: 20, y: h - 40)
        CTLineDraw(line, context)

        guard let image = context.makeImage() else { return Data() }
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out, UTType.jpeg.identifier as CFString, 1, nil) else { return Data() }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? out as Data : Data()
    }
}
