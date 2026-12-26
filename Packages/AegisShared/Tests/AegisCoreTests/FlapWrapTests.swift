import XCTest
@testable import AegisCore

/// The wrap is vesta's: every vector its tests generate must lay out the
/// same here (Fixtures/wrap_vectors.json is a copy of vesta's
/// testdata/wrap_vectors.json).
final class FlapWrapTests: XCTestCase {
    struct Vector: Decodable {
        var name: String
        var text: String
        var align: String
        var device: String
        var cells: [[Int]]
        var used: Int
        var lines: Int
        var fits: Bool
    }

    func testVestaVectors() throws {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "wrap_vectors", withExtension: "json", subdirectory: "Fixtures"))
        let vectors = try JSONDecoder().decode([Vector].self, from: Data(contentsOf: url))
        XCTAssertGreaterThan(vectors.count, 100)
        for vector in vectors {
            let align = try XCTUnwrap(FlapAlign(rawValue: vector.align), vector.name)
            let layout = FlapWrap.layOut(vector.text, device: vector.device, align: align)
            let what = "\(vector.name) (\(vector.device), \(vector.align)): \(vector.text.debugDescription)"
            XCTAssertEqual(layout.cells, vector.cells, what)
            XCTAssertEqual(layout.used, vector.used, what)
            XCTAssertEqual(layout.lines, vector.lines, what)
            XCTAssertEqual(layout.fits, vector.fits, what)
        }
    }

    func testRealLineBreaksAndSize() {
        // The field holds real line breaks; they read as the two characters do.
        let typed = FlapWrap.layOut("taco <3\nnight", device: "note", align: .center)
        XCTAssertEqual(typed, FlapWrap.layOut("taco <3\\nnight", device: "note", align: .center))
        XCTAssertEqual(typed.lines, 2)
        XCTAssertEqual(typed.used, 11)
        XCTAssertEqual(typed.capacity, 45)
        XCTAssertEqual(typed.cells[0].filter { $0 != 0 }, [20, 1, 3, 15, 62])
        XCTAssertEqual(FlapWrap.dimensions(device: "flagship").cols, 22)
        XCTAssertEqual(FlapWrap.dimensions(device: "other").rows, 6)
        XCTAssertFalse(FlapWrap.layOut("one two three four five six seven eight nine ten eleven", device: "note", align: .left).fits)
    }

    func testEscapes() {
        XCTAssertEqual(FlapWrap.codes("{red}{RED}{63}{0}{71}{72}{}{x}"), [63, 63, 63, 0, 71, 0, 33, 28, 0, 0, 0, 0, 24, 0])
        XCTAssertEqual(FlapWrap.codes("<3 {<3} {deg} \u{00B0}"), [62, 0, 62, 0, 62, 0, 62])
        XCTAssertEqual(FlapWrap.codes("aZ09 \u{131}\u{17F}\u{E9}"), [1, 26, 36, 35, 0, 9, 19, 0])
    }
}
