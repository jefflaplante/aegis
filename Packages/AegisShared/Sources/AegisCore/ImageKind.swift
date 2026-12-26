import Foundation

/// The image types the gateway stores and Aegis can draw.
public enum ImageKind: String, Sendable, CaseIterable {
    case png, jpeg, gif, webp, tiff, svg

    public var mediaType: String {
        switch self {
        case .png: return "image/png"
        case .jpeg: return "image/jpeg"
        case .gif: return "image/gif"
        case .webp: return "image/webp"
        case .tiff: return "image/tiff"
        case .svg: return "image/svg+xml"
        }
    }

    public var fileExtension: String {
        switch self {
        case .jpeg: return "jpg"
        default: return rawValue
        }
    }

    public init?(mediaType: String) {
        let base = mediaType.split(separator: ";").first.map { $0.trimmingCharacters(in: .whitespaces).lowercased() } ?? ""
        guard let kind = ImageKind.allCases.first(where: { $0.mediaType == base }) else { return nil }
        self = kind
    }

    /// Names the type from the first bytes, the way the gateway does. Nil
    /// for anything else (HEIC, PDF, text): the caller converts or refuses.
    public static func sniff(_ data: Data) -> ImageKind? {
        let head = [UInt8](data.prefix(16))
        func starts(_ bytes: [UInt8]) -> Bool { head.count >= bytes.count && Array(head.prefix(bytes.count)) == bytes }
        if starts([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) { return .png }
        if starts([0xFF, 0xD8, 0xFF]) { return .jpeg }
        if starts(Array("GIF87a".utf8)) || starts(Array("GIF89a".utf8)) { return .gif }
        if head.count >= 12, Array(head[0..<4]) == Array("RIFF".utf8), Array(head[8..<12]) == Array("WEBP".utf8) { return .webp }
        if starts([0x49, 0x49, 0x2A, 0x00]) || starts([0x4D, 0x4D, 0x00, 0x2A]) { return .tiff }
        return looksLikeSVG(data) ? .svg : nil
    }

    /// An XML document whose root element is `<svg>`, after an optional
    /// byte-order mark, declaration, doctype and comments.
    static func looksLikeSVG(_ data: Data) -> Bool {
        guard var text = String(data: data.prefix(4096), encoding: .utf8)
            ?? String(data: data.prefix(4096), encoding: .isoLatin1) else { return false }
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        var rest = Substring(text)
        while true {
            rest = rest.drop(while: { $0 == " " || $0 == "\t" || $0 == "\r" || $0 == "\n" })
            if rest.hasPrefix("<?") {
                guard let end = rest.range(of: "?>") else { return false }
                rest = rest[end.upperBound...]
            } else if rest.hasPrefix("<!--") {
                guard let end = rest.range(of: "-->") else { return false }
                rest = rest[end.upperBound...]
            } else if rest.hasPrefix("<!") {
                guard let end = rest.firstIndex(of: ">") else { return false }
                rest = rest[rest.index(after: end)...]
            } else {
                guard rest.lowercased().hasPrefix("<svg"), rest.count >= 5 else { return false }
                let next = rest[rest.index(rest.startIndex, offsetBy: 4)]
                return " >\t\r\n/".contains(next)
            }
        }
    }

    /// Drawn by decoding pixels. SVG is drawn as a document; a GIF may
    /// move, so it is drawn the same way to keep its animation.
    public var isRaster: Bool { self != .svg && self != .gif }
}

/// Sizes for images: fitting one inside a bound without enlarging it.
public enum ImageSizing {
    /// The size of a `width` by `height` image scaled down, keeping its
    /// shape, so that neither side exceeds `maxDimension`. Never enlarges.
    public static func fitted(width: Int, height: Int, maxDimension: Int) -> (width: Int, height: Int) {
        guard width > 0, height > 0, maxDimension > 0 else { return (0, 0) }
        let longest = max(width, height)
        guard longest > maxDimension else { return (width, height) }
        let scale = Double(maxDimension) / Double(longest)
        return (max(1, Int((Double(width) * scale).rounded())), max(1, Int((Double(height) * scale).rounded())))
    }

    /// Width over height for laying out an image before its bytes arrive.
    /// Falls back to 4:3 when the gateway could not read the size, and is
    /// clamped so a degenerate image cannot take over the layout.
    public static func aspectRatio(width: Double?, height: Double?) -> Double {
        guard let width, let height, width > 0, height > 0 else { return 4.0 / 3.0 }
        return min(8, max(0.2, width / height))
    }
}

/// Ids in the gateway's media store: 32 lowercase hex characters.
public enum MediaID {
    public static func isValid(_ id: String) -> Bool {
        id.utf8.count == 32 && id.utf8.allSatisfy { ($0 >= 48 && $0 <= 57) || ($0 >= 97 && $0 <= 102) }
    }
}
