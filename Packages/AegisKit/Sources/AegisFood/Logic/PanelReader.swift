import Foundation
import ImageIO
import Vision

/// Reads the text of a label photo on this device. The photo is not sent
/// anywhere and not kept.
public enum PanelReader {
    public enum Failed: Error { case notAnImage }

    public static func read(_ photo: Data) async throws -> [ReadText] {
        try await Task.detached(priority: .userInitiated) { try recognise(photo) }.value
    }

    private static func recognise(_ photo: Data) throws -> [ReadText] {
        guard let source = CGImageSourceCreateWithData(photo as CFData, nil),
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
            var width = properties[kCGImagePropertyPixelWidth] as? Double, var height = properties[kCGImagePropertyPixelHeight] as? Double,
            width > 0
        else { throw Failed.notAnImage }
        let raw = (properties[kCGImagePropertyOrientation] as? UInt32) ?? 1
        let orientation = CGImagePropertyOrientation(rawValue: raw) ?? .up
        if raw >= 5 { swap(&width, &height) }
        let tall = height / width

        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        // Correction turns doses and compound names into words it knows.
        request.usesLanguageCorrection = false
        request.recognitionLanguages = ["en-US"]
        try VNImageRequestHandler(data: photo, orientation: orientation).perform([request])
        return (request.results ?? []).compactMap { seen in
            guard let best = seen.topCandidates(1).first else { return nil }
            // Vision counts from the bottom left, each way from 0 to 1.
            func point(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: (a.x + b.x) / 2, y: (1 - (a.y + b.y) / 2) * tall) }
            return ReadText(
                best.string, confidence: Double(best.confidence), left: point(seen.topLeft, seen.bottomLeft),
                right: point(seen.topRight, seen.bottomRight), height: Double(abs(seen.topLeft.y - seen.bottomLeft.y)) * tall)
        }
    }
}
