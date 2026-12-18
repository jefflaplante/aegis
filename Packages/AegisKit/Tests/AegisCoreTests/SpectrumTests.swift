import AegisCore
import XCTest

final class SpectrumTests: XCTestCase {
    func testBandsAreEvenInPitch() {
        let shape = SpectrumBands(count: 4, low: 100, high: 1600)
        let edges = shape.edges
        XCTAssertEqual(edges.count, 5)
        for (got, want) in zip(edges, [100.0, 200, 400, 800, 1600]) { XCTAssertEqual(got, want, accuracy: 1e-6) }
    }

    func testToneLightsItsOwnBand() {
        // 2048-point FFT at 44.1 kHz; a loud bin at 440 Hz.
        let binWidth = 44_100.0 / 2048
        var magnitudes = [Float](repeating: 0, count: 1024)
        magnitudes[Int((440 / binWidth).rounded())] = 0.5
        let shape = SpectrumBands(count: 16)
        let bands = shape.bands(magnitudes: magnitudes, binWidth: binWidth)
        let loudest = bands.indices.max { bands[$0] < bands[$1] }!
        let edges = shape.edges
        XCTAssertTrue(edges[loudest] <= 440 + binWidth && 440 - binWidth <= edges[loudest + 1])
        XCTAssertEqual(bands.filter { $0 > 0 }.count, 1)
    }

    func testLevelsClampToFloorAndCeiling() {
        let shape = SpectrumBands(floorDB: -60, ceilingDB: 0)
        XCTAssertEqual(shape.level(1), 1)
        XCTAssertEqual(shape.level(0.001), 0, accuracy: 1e-6) // -60 dB
        XCTAssertEqual(shape.level(0), 0)
        XCTAssertEqual(shape.level(.nan), 0)
        XCTAssertEqual(shape.level(0.0316), 0.5, accuracy: 0.01) // -30 dB
    }

    func testSmootherRisesFastFallsSlow() {
        var s = SpectrumSmoother(count: 1, attack: 0.5, release: 0.1)
        XCTAssertEqual(s.feed([1])[0], 0.5, accuracy: 1e-6)
        XCTAssertEqual(s.feed([0])[0], 0.45, accuracy: 1e-6)
    }

    func testHistoryKeepsOldestFirst() {
        var h = SpectrumHistory(rows: 3, bands: 2)
        h.push([1, 1])
        h.push([2, 2])
        h.push([3, 3])
        h.push([4, 4])
        XCTAssertEqual(h.ordered(), [2, 2, 3, 3, 4, 4])
        XCTAssertEqual(h.newest, [4, 4])
        XCTAssertEqual(h.pushed, 4)
    }

    func testSyntheticIsRepeatableAndInRange() {
        let a = SyntheticSpectrum.bands(count: 64, time: 12.5)
        XCTAssertEqual(a, SyntheticSpectrum.bands(count: 64, time: 12.5))
        XCTAssertTrue(a.allSatisfy { $0 >= 0 && $0 <= 1 })
        let calm = SyntheticSpectrum.bands(count: 64, time: 12.5, energy: 0)
        XCTAssertLessThan(calm.max()!, a.max()!)
    }
}

final class RidgelineTileTests: XCTestCase {
    func testRidgelineShowsOnlyWhenAddedOrPlaced() {
        XCTAssertFalse(HomeBoard.tiles(widgets: []).contains { $0.id == RidgelineTile.id })
        let added = HomeBoard.tiles(widgets: [], added: [RidgelineTile.id])
        XCTAssertEqual(added.last?.id, RidgelineTile.id)
        XCTAssertEqual(added.last?.builtIn, true)
        XCTAssertNil(added.last?.widget)
        // Placed on another page by the gateway: there without being added here.
        let placed = SurfaceWidget(id: RidgelineTile.id, slot: "home", page: "music", root: .null)
        let tile = HomeBoard.tiles(widgets: [placed]).first { $0.id == RidgelineTile.id }
        XCTAssertEqual(tile?.page, "music")
        XCTAssertNil(tile?.widget)
        // Closed while added: away.
        XCTAssertFalse(
            HomeBoard.tiles(widgets: [], dismissedBuiltIns: [RidgelineTile.id], added: [RidgelineTile.id])
                .contains { $0.id == RidgelineTile.id })
    }
}
