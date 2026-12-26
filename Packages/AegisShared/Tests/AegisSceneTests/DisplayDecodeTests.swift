@testable import AegisScene
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest

final class DisplayDecodeTests: XCTestCase {
    /// A plain picture of the given size, encoded.
    private func encoded(width: Int, height: Int, as type: UTType = .png, orientation: Int? = nil) throws -> Data {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(red: 0.2, green: 0.5, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try XCTUnwrap(context.makeImage())
        let out = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(out, type.identifier as CFString, 1, nil))
        var properties: [CFString: Any] = [:]
        if let orientation { properties[kCGImagePropertyOrientation] = orientation }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return out as Data
    }

    func testTheSizeIsReadFromTheHeaderUpright() throws {
        let plain = DisplayDecode.naturalSize(try encoded(width: 640, height: 360))
        XCTAssertEqual(plain?.width, 640)
        XCTAssertEqual(plain?.height, 360)
        // A photo taken with the phone held upright is stored on its side.
        let turned = DisplayDecode.naturalSize(try encoded(width: 640, height: 360, as: .jpeg, orientation: 6))
        XCTAssertEqual(turned?.width, 360)
        XCTAssertEqual(turned?.height, 640)
        XCTAssertNil(DisplayDecode.naturalSize(Data("not an image".utf8)))
    }

    func testALargePictureIsDecodedForItsPlaceAndKeepsItsOwnSizeForLayout() async throws {
        let data = try encoded(width: 2400, height: 1200)
        let place = DisplayDecode.Place(width: 300, height: nil, cover: false, scale: 2, cap: 4096)
        let decoded = await DisplayDecode.decode(data, for: place)
        let shown = try XCTUnwrap(decoded)
        // 600 pixels across are needed: the next step up.
        XCTAssertEqual(shown.side, 768)
        XCTAssertEqual(shown.image.width, 768)
        XCTAssertEqual(shown.image.height, 384)
        XCTAssertEqual(shown.naturalWidth, 2400)
        XCTAssertEqual(shown.naturalHeight, 1200)
        XCTAssertEqual(shown.shape, 2)
        // The same place asks nothing more of it.
        XCTAssertEqual(place.side(naturalWidth: shown.naturalWidth, naturalHeight: shown.naturalHeight), shown.side)
    }

    func testASmallPictureIsNotEnlarged() async throws {
        let data = try encoded(width: 48, height: 32)
        let place = DisplayDecode.Place(width: 800, height: nil, cover: false, scale: 2, cap: 4096)
        let decoded = await DisplayDecode.decode(data, for: place)
        let shown = try XCTUnwrap(decoded)
        XCTAssertEqual(shown.image.width, 48)
        XCTAssertEqual(shown.image.height, 32)
    }

    func testTheCapHoldsWhateverThePlace() async throws {
        let data = try encoded(width: 3000, height: 1500)
        let place = DisplayDecode.Place(width: 72, height: 72, cover: true, scale: 3, cap: 256)
        let decoded = await DisplayDecode.decode(data, for: place)
        let shown = try XCTUnwrap(decoded)
        XCTAssertEqual(max(shown.image.width, shown.image.height), 256)
        XCTAssertEqual(shown.naturalWidth, 256, "its size for layout is under the cap too")
    }

    func testWhatIsNotAnImageDecodesToNothing() async {
        let place = DisplayDecode.Place(width: 300, height: nil, cover: false, scale: 2, cap: 4096)
        let shown = await DisplayDecode.decode(Data("<svg/>".utf8), for: place)
        XCTAssertNil(shown)
    }
}
